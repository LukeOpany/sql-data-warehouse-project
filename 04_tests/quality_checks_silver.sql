-- Run the whole file after silver.load_silver, against the same Bronze snapshot.
-- FAIL = violated load contract; REVIEW = preserved source issue or business decision.
-- Counts are independent and can overlap. Only session-local objects are written.
USE DataWarehouse;
GO
SET NOCOUNT ON;
DECLARE @today date = CAST(GETDATE() AS date);
DECLARE @checks TABLE (area varchar(30), test varchar(90), severity varchar(6), affected bigint);
DECLARE @counts TABLE (entity sysname, expected bigint, actual bigint);
DROP TABLE IF EXISTS #qc_sales, #qc_joined;

-- 1. Expected counts come from Bronze, allowing for CRM customer deduplication.
INSERT @counts
SELECT 'crm_cust_info', COUNT_BIG(DISTINCT cst_id), (SELECT COUNT_BIG(*) FROM silver.crm_cust_info)
FROM bronze.crm_cust_info WHERE cst_id IS NOT NULL
UNION ALL SELECT 'crm_prd_info', COUNT_BIG(*), (SELECT COUNT_BIG(*) FROM silver.crm_prd_info) FROM bronze.crm_prd_info
UNION ALL SELECT 'crm_sales_details', COUNT_BIG(*), (SELECT COUNT_BIG(*) FROM silver.crm_sales_details) FROM bronze.crm_sales_details
UNION ALL SELECT 'erp_cust_az12', COUNT_BIG(*), (SELECT COUNT_BIG(*) FROM silver.erp_cust_az12) FROM bronze.erp_cust_az12
UNION ALL SELECT 'erp_loc_a101', COUNT_BIG(*), (SELECT COUNT_BIG(*) FROM silver.erp_loc_a101) FROM bronze.erp_loc_a101
UNION ALL SELECT 'erp_px_cat_g1v2', COUNT_BIG(*), (SELECT COUNT_BIG(*) FROM silver.erp_px_cat_g1v2) FROM bronze.erp_px_cat_g1v2;
INSERT @checks SELECT 'Load', 'Empty or mismatched tables', 'FAIL', COUNT_BIG(*) FROM @counts
WHERE actual=0 OR expected<>actual;

-- 2. Compare every retained customer with the latest source record. Count ties separately.
;WITH ranked AS (
    SELECT *, RANK() OVER (PARTITION BY cst_id ORDER BY cst_create_date DESC) AS r
    FROM bronze.crm_cust_info WHERE cst_id IS NOT NULL
)
INSERT @checks
SELECT 'CRM customers','Latest records missing or changed','FAIL',COUNT_BIG(*) FROM (
    SELECT cst_id, TRIM(cst_key), NULLIF(TRIM(cst_firstname),''), NULLIF(TRIM(cst_lastname),''),
           CASE UPPER(TRIM(cst_marital_status)) WHEN 'S' THEN 'Single' WHEN 'M' THEN 'Married' ELSE 'n/a' END,
           CASE UPPER(TRIM(cst_gndr)) WHEN 'M' THEN 'Male' WHEN 'F' THEN 'Female' ELSE 'n/a' END, cst_create_date
    FROM ranked WHERE r=1
    EXCEPT SELECT cst_id,cst_key,cst_firstname,cst_lastname,cst_marital_status,cst_gndr,cst_create_date
    FROM silver.crm_cust_info
) d(id,k,fn,ln,ms,g,dt)
UNION ALL SELECT 'CRM customers','Tied latest customer IDs','FAIL',COUNT_BIG(*) FROM
    (SELECT cst_id FROM ranked WHERE r=1 GROUP BY cst_id HAVING COUNT(*)>1) t
UNION ALL SELECT 'CRM customers','Invalid key, date or standardized codes','FAIL',COUNT_BIG(*)
FROM silver.crm_cust_info WHERE cst_id IS NULL OR NULLIF(TRIM(cst_key),'') IS NULL
   OR cst_create_date IS NULL OR cst_create_date>@today
   OR cst_gndr NOT IN ('Male','Female','n/a') OR cst_marital_status NOT IN ('Single','Married','n/a')
UNION ALL SELECT 'CRM customers','Missing names','REVIEW',COUNT_BIG(*) FROM silver.crm_cust_info
WHERE NULLIF(TRIM(cst_firstname),'') IS NULL OR NULLIF(TRIM(cst_lastname),'') IS NULL;

-- 3. Check product identity, price preservation and dates independently of source end dates.
INSERT @checks
SELECT 'Products','Source versions missing or changed','FAIL',COUNT_BIG(*) FROM (
    SELECT prd_id, REPLACE(LEFT(TRIM(prd_key),5),'-','_'), TRIM(SUBSTRING(TRIM(prd_key),7,50)),
           TRIM(prd_nm), prd_cost, CAST(prd_start_dt AS date),
           CASE UPPER(TRIM(prd_line)) WHEN 'M' THEN 'Mountain' WHEN 'R' THEN 'Road'
                WHEN 'S' THEN 'Other Sales' WHEN 'T' THEN 'Touring' ELSE 'n/a' END
    FROM bronze.crm_prd_info
    EXCEPT SELECT prd_id,cat_id,prd_key,prd_nm,prd_cost,prd_start_dt,prd_line FROM silver.crm_prd_info
) d(id,cat,k,n,c,dt,line)
UNION ALL SELECT 'Products','Invalid key, name or date range','FAIL',COUNT_BIG(*) FROM silver.crm_prd_info
WHERE NULLIF(TRIM(prd_key),'') IS NULL OR NULLIF(TRIM(prd_nm),'') IS NULL
   OR cat_id NOT LIKE '[A-Z][A-Z][_][A-Z][A-Z]' OR prd_start_dt IS NULL OR prd_end_dt<prd_start_dt
UNION ALL SELECT 'Products','Keys without exactly one open version or with multiple categories','FAIL',COUNT_BIG(*)
FROM (SELECT prd_key FROM silver.crm_prd_info GROUP BY prd_key
      HAVING COUNT(*)-COUNT(prd_end_dt)<>1 OR COUNT(DISTINCT cat_id)>1) t
UNION ALL SELECT 'Products','Gaps, overlaps or duplicate starts','FAIL',COUNT_BIG(*) FROM (
    SELECT prd_start_dt, LAG(prd_end_dt) OVER (PARTITION BY prd_key ORDER BY prd_start_dt,prd_id) AS prior_end,
           ROW_NUMBER() OVER (PARTITION BY prd_key ORDER BY prd_start_dt,prd_id) AS seq
    FROM silver.crm_prd_info
) t WHERE seq>1 AND (prior_end IS NULL OR DATEDIFF(day,prior_end,prd_start_dt)<>1)
UNION ALL SELECT 'Products','Missing cost','REVIEW',COUNT_BIG(*) FROM silver.crm_prd_info WHERE prd_cost IS NULL
UNION ALL SELECT 'Products','Nonpositive cost','REVIEW',COUNT_BIG(*) FROM silver.crm_prd_info WHERE prd_cost<=0
UNION ALL SELECT 'Products','Unknown product line','REVIEW',COUNT_BIG(*) FROM silver.crm_prd_info WHERE prd_line='n/a'
UNION ALL SELECT 'Products','Current products without ERP category','REVIEW',COUNT_BIG(*) FROM silver.crm_prd_info p
WHERE prd_end_dt IS NULL AND NOT EXISTS (SELECT 1 FROM silver.erp_px_cat_g1v2 e WHERE e.id=p.cat_id);

-- 4. Compare sales as multisets: grouping preserves duplicate multiplicity, including NULLs.
-- Use eight-character strings so short inputs like 5489 cannot become real dates.
;WITH expected AS (
    SELECT TRIM(sls_ord_num) AS ord, TRIM(sls_prd_key) AS prod, sls_cust_id AS cust,
           CASE WHEN LEN(sls_order_dt)=8 THEN TRY_CONVERT(date,CONVERT(varchar(12),sls_order_dt),112) END AS od,
           CASE WHEN LEN(sls_ship_dt)=8 THEN TRY_CONVERT(date,CONVERT(varchar(12),sls_ship_dt),112) END AS sd,
           CASE WHEN LEN(sls_due_dt)=8 THEN TRY_CONVERT(date,CONVERT(varchar(12),sls_due_dt),112) END AS dd,
           sls_sales AS amount, sls_quantity AS qty, sls_price AS price, 1 AS delta
    FROM bronze.crm_sales_details
    UNION ALL
    SELECT sls_ord_num,sls_prd_key,sls_cust_id,sls_order_dt,sls_ship_dt,sls_due_dt,sls_sales,sls_quantity,sls_price,-1
    FROM silver.crm_sales_details
)
INSERT @checks SELECT 'Sales','Unmatched source or target row groups','FAIL',COUNT_BIG(*) FROM (
    SELECT ord FROM expected GROUP BY ord,prod,cust,od,sd,dd,amount,qty,price HAVING SUM(delta)<>0
) t;

-- 5. Keep uncertain dates and amounts visible for review. Never infer a correction here.
SELECT *, CASE WHEN sls_quantity IS NULL OR sls_quantity<=0 THEN 'Quantity'
               WHEN sls_price IS NULL OR sls_price<=0 THEN 'Price'
               WHEN sls_sales IS NULL OR sls_sales<=0 THEN 'Sales amount'
               WHEN sls_sales<>sls_quantity*sls_price THEN 'Amount mismatch' END AS amount_issue
INTO #qc_sales FROM silver.crm_sales_details;
INSERT @checks
SELECT 'Sales','Missing order or product key','FAIL',COUNT_BIG(*) FROM #qc_sales
WHERE NULLIF(TRIM(sls_ord_num),'') IS NULL OR NULLIF(TRIM(sls_prd_key),'') IS NULL
UNION ALL SELECT 'Sales','Repeated order/product pairs','REVIEW',COUNT_BIG(*) FROM
    (SELECT sls_ord_num FROM #qc_sales GROUP BY sls_ord_num,sls_prd_key HAVING COUNT(*)>1) t
UNION ALL SELECT 'Sales','Orders with conflicting customers or dates','REVIEW',COUNT_BIG(*) FROM
    (SELECT sls_ord_num FROM #qc_sales GROUP BY sls_ord_num
     HAVING COUNT(DISTINCT sls_cust_id)>1 OR COUNT(DISTINCT sls_order_dt)>1) t
UNION ALL SELECT 'Sales','Undated lines','REVIEW',COUNT_BIG(*) FROM #qc_sales WHERE sls_order_dt IS NULL
UNION ALL SELECT 'Sales','Missing ship or due date','REVIEW',COUNT_BIG(*) FROM #qc_sales WHERE sls_ship_dt IS NULL OR sls_due_dt IS NULL
UNION ALL SELECT 'Sales','Future order or invalid chronology','REVIEW',COUNT_BIG(*) FROM #qc_sales
WHERE sls_order_dt>@today OR sls_order_dt>sls_ship_dt OR sls_order_dt>sls_due_dt
UNION ALL SELECT 'Sales','Late shipments','REVIEW',COUNT_BIG(*) FROM #qc_sales WHERE sls_ship_dt>sls_due_dt
UNION ALL SELECT 'Sales','Financial exceptions','REVIEW',COUNT_BIG(*) FROM #qc_sales WHERE amount_issue IS NOT NULL;

-- 6. ERP customer normalization and CRM agreement. Match using the latest CRM customer.
INSERT @checks
SELECT 'ERP customers','Missing or changed normalized records','FAIL',COUNT_BIG(*) FROM (
    SELECT TRIM(CASE WHEN LEFT(TRIM(cid),3)='NAS' THEN SUBSTRING(TRIM(cid),4,50) ELSE cid END),
           CASE WHEN bdate<=@today THEN bdate END,
           CASE WHEN UPPER(TRIM(gen)) IN ('F','FEMALE') THEN 'Female'
                WHEN UPPER(TRIM(gen)) IN ('M','MALE') THEN 'Male' ELSE 'n/a' END
    FROM bronze.erp_cust_az12
    EXCEPT SELECT cid,bdate,gen FROM silver.erp_cust_az12
) d(k,b,g)
UNION ALL SELECT 'ERP customers','Invalid key, future birth or invalid gender','FAIL',COUNT_BIG(*) FROM silver.erp_cust_az12
WHERE cid NOT LIKE 'AW[0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]' OR bdate>@today OR gen NOT IN ('Male','Female','n/a')
UNION ALL SELECT 'ERP customers','Missing birth dates','REVIEW',COUNT_BIG(*) FROM silver.erp_cust_az12 WHERE bdate IS NULL
UNION ALL SELECT 'ERP customers','Birth dates over 100 years ago','REVIEW',COUNT_BIG(*) FROM silver.erp_cust_az12
WHERE bdate<DATEADD(year,-100,@today)
UNION ALL SELECT 'ERP customers','Birth after registration','REVIEW',COUNT_BIG(*) FROM silver.erp_cust_az12 e
JOIN silver.crm_cust_info c ON e.cid=c.cst_key WHERE e.bdate>c.cst_create_date
UNION ALL SELECT 'ERP customers','Conflicting known genders','REVIEW',COUNT_BIG(*) FROM silver.erp_cust_az12 e
JOIN silver.crm_cust_info c ON e.cid=c.cst_key WHERE e.gen<>'n/a' AND c.cst_gndr<>'n/a' AND e.gen<>c.cst_gndr
UNION ALL SELECT 'ERP customers','Unknown after CRM-first fallback','REVIEW',COUNT_BIG(*) FROM silver.crm_cust_info c
LEFT JOIN silver.erp_cust_az12 e ON e.cid=c.cst_key WHERE c.cst_gndr='n/a' AND COALESCE(e.gen,'n/a')='n/a';

-- 7. Country mappings and coverage in both directions.
INSERT @checks
SELECT 'Locations','Missing or changed normalized records','FAIL',COUNT_BIG(*) FROM (
    SELECT REPLACE(TRIM(cid),'-',''), CASE WHEN UPPER(TRIM(cntry))='DE' THEN 'Germany'
           WHEN UPPER(TRIM(cntry)) IN ('US','USA') THEN 'United States'
           ELSE COALESCE(NULLIF(TRIM(cntry),''),'n/a') END FROM bronze.erp_loc_a101
    EXCEPT SELECT cid,cntry FROM silver.erp_loc_a101
) d(k,c)
UNION ALL SELECT 'Locations','Invalid key or unclean country','FAIL',COUNT_BIG(*) FROM silver.erp_loc_a101
WHERE cid NOT LIKE 'AW[0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]' OR NULLIF(TRIM(cntry),'') IS NULL OR cntry IN ('DE','US','USA')
UNION ALL SELECT 'Locations','Unknown country','REVIEW',COUNT_BIG(*) FROM silver.erp_loc_a101 WHERE cntry='n/a'
UNION ALL SELECT 'Integration','CRM and ERP customer key differences','FAIL',COUNT_BIG(*)
FROM silver.crm_cust_info c FULL JOIN silver.erp_cust_az12 e ON e.cid=c.cst_key WHERE e.cid IS NULL OR c.cst_key IS NULL
UNION ALL SELECT 'Integration','CRM and location key differences','FAIL',COUNT_BIG(*)
FROM silver.crm_cust_info c FULL JOIN silver.erp_loc_a101 l ON l.cid=c.cst_key WHERE l.cid IS NULL OR c.cst_key IS NULL;

-- 8. ERP hierarchy and maintenance flags.
INSERT @checks
SELECT 'Categories','Missing or changed category records','FAIL',COUNT_BIG(*) FROM (
    SELECT TRIM(id),TRIM(cat),TRIM(subcat),TRIM(maintenance) FROM bronze.erp_px_cat_g1v2
    EXCEPT SELECT id,cat,subcat,maintenance FROM silver.erp_px_cat_g1v2
) d(k,c,s,m)
UNION ALL SELECT 'Categories','Invalid code, label or maintenance flag','FAIL',COUNT_BIG(*) FROM silver.erp_px_cat_g1v2
WHERE id COLLATE Latin1_General_100_BIN2 NOT LIKE '[A-Z][A-Z][_][A-Z][A-Z]'
   OR NULLIF(TRIM(cat),'') IS NULL OR NULLIF(TRIM(subcat),'') IS NULL
   OR maintenance COLLATE Latin1_General_100_BIN2 NOT IN ('Yes','No')
UNION ALL SELECT 'Categories','Prefixes with multiple parents','FAIL',COUNT_BIG(*) FROM
    (SELECT LEFT(id,2) AS prefix FROM silver.erp_px_cat_g1v2 GROUP BY LEFT(id,2) HAVING COUNT(DISTINCT cat)>1) t
UNION ALL SELECT 'Categories','Parents with multiple prefixes','FAIL',COUNT_BIG(*) FROM
    (SELECT cat FROM silver.erp_px_cat_g1v2 GROUP BY cat HAVING COUNT(DISTINCT LEFT(id,2))>1) t
UNION ALL SELECT 'Categories','Repeated subcategory names','REVIEW',COUNT_BIG(*) FROM
    (SELECT subcat FROM silver.erp_px_cat_g1v2 GROUP BY subcat HAVING COUNT(*)>1) t;

-- 9. Check text cleanliness explicitly because SQL equality can ignore trailing spaces.
;WITH fields AS (
    SELECT v.val FROM silver.crm_cust_info CROSS APPLY (VALUES(cst_key),(cst_firstname),(cst_lastname),(cst_gndr),(cst_marital_status)) v(val)
    UNION ALL SELECT v.val FROM silver.crm_prd_info CROSS APPLY (VALUES(prd_key),(cat_id),(prd_nm),(prd_line)) v(val)
    UNION ALL SELECT v.val FROM #qc_sales CROSS APPLY (VALUES(sls_ord_num),(sls_prd_key)) v(val)
    UNION ALL SELECT v.val FROM silver.erp_cust_az12 CROSS APPLY (VALUES(cid),(gen)) v(val)
    UNION ALL SELECT v.val FROM silver.erp_loc_a101 CROSS APPLY (VALUES(cid),(cntry)) v(val)
    UNION ALL SELECT v.val FROM silver.erp_px_cat_g1v2 CROSS APPLY (VALUES(id),(cat),(subcat),(maintenance)) v(val)
)
INSERT @checks SELECT 'Text','Padded fields or control characters','FAIL',COUNT_BIG(*) FROM fields
WHERE DATALENGTH(val)<>DATALENGTH(TRIM(val)) OR CHARINDEX(CHAR(9),val)>0
   OR CHARINDEX(CHAR(10),val)>0 OR CHARINDEX(CHAR(13),val)>0;

-- 10. Simulate Gold left joins to latest products. Do not filter sales by version dates.
SELECT s.sls_sales, s.sls_order_dt, c.cst_id, p.prd_id, l.cntry, e.id AS category_id
INTO #qc_joined FROM #qc_sales s
LEFT JOIN silver.crm_cust_info c ON c.cst_id=s.sls_cust_id
LEFT JOIN silver.erp_cust_az12 a ON a.cid=c.cst_key
LEFT JOIN silver.erp_loc_a101 l ON l.cid=c.cst_key
LEFT JOIN silver.crm_prd_info p ON p.prd_key=s.sls_prd_key AND p.prd_end_dt IS NULL
LEFT JOIN silver.erp_px_cat_g1v2 e ON e.id=p.cat_id;

DECLARE @totals TABLE (stage varchar(20), lines bigint, missing_amounts bigint,
                       recorded decimal(38,4), dated decimal(38,4), undated decimal(38,4));
INSERT @totals
SELECT '1 Bronze',COUNT_BIG(*),COUNT_BIG(*)-COUNT_BIG(sls_sales),SUM(CONVERT(decimal(19,4),sls_sales)),NULL,NULL
FROM bronze.crm_sales_details
UNION ALL SELECT '2 Silver',COUNT_BIG(*),COUNT_BIG(*)-COUNT_BIG(sls_sales),SUM(sls_sales),
    SUM(CASE WHEN sls_order_dt IS NOT NULL THEN sls_sales ELSE 0 END),
    SUM(CASE WHEN sls_order_dt IS NULL THEN sls_sales ELSE 0 END) FROM #qc_sales
UNION ALL SELECT '3 Reporting joins',COUNT_BIG(*),COUNT_BIG(*)-COUNT_BIG(sls_sales),SUM(sls_sales),
    SUM(CASE WHEN sls_order_dt IS NOT NULL THEN sls_sales ELSE 0 END),
    SUM(CASE WHEN sls_order_dt IS NULL THEN sls_sales ELSE 0 END) FROM #qc_joined;

INSERT @checks
SELECT 'Integration','Sales without customer or current product','FAIL',COUNT_BIG(*) FROM #qc_joined WHERE cst_id IS NULL OR prd_id IS NULL
UNION ALL SELECT 'Integration','Sales without category','REVIEW',COUNT_BIG(*) FROM #qc_joined WHERE category_id IS NULL
UNION ALL SELECT 'Integration','Sales with unknown country','REVIEW',COUNT_BIG(*) FROM #qc_joined WHERE cntry='n/a'
UNION ALL SELECT 'Integration','Sales count, missing amounts or totals differ','FAIL',
    CASE WHEN MIN(lines)<>MAX(lines) OR MIN(missing_amounts)<>MAX(missing_amounts)
           OR COUNT(recorded)<>3 OR MIN(recorded)<>MAX(recorded) THEN 1 ELSE 0 END FROM @totals
UNION ALL SELECT 'Integration','Dated plus undated totals differ','FAIL',COUNT_BIG(*) FROM @totals
WHERE stage<>'1 Bronze' AND CAST(dated AS decimal(36,4))+CAST(undated AS decimal(36,4))<>recorded;

-- Results: status, counts, checks, reconciliation and drill-downs.
SELECT COUNT(*) AS checks_run,
       SUM(CASE WHEN affected=0 THEN 1 ELSE 0 END) AS passed,
       SUM(CASE WHEN affected>0 AND severity='REVIEW' THEN 1 ELSE 0 END) AS review_checks,
       SUM(CASE WHEN affected>0 AND severity='FAIL' THEN 1 ELSE 0 END) AS failed
FROM @checks;
SELECT * FROM @counts ORDER BY entity;
SELECT CASE WHEN affected=0 THEN 'PASS' ELSE severity END AS status,area,test,affected
FROM @checks ORDER BY CASE WHEN affected=0 THEN 2 WHEN severity='FAIL' THEN 0 ELSE 1 END,area,test;
SELECT * FROM @totals ORDER BY stage;
SELECT sls_ord_num,sls_prd_key,sls_order_dt,sls_sales,sls_quantity,sls_price,amount_issue
FROM #qc_sales WHERE amount_issue IS NOT NULL OR sls_order_dt IS NULL ORDER BY sls_ord_num,sls_prd_key;
SELECT p.cat_id,p.prd_key,p.prd_nm FROM silver.crm_prd_info p
WHERE p.prd_end_dt IS NULL AND NOT EXISTS (SELECT 1 FROM silver.erp_px_cat_g1v2 e WHERE e.id=p.cat_id)
ORDER BY p.cat_id,p.prd_key;

DROP TABLE #qc_sales, #qc_joined;
SET NOCOUNT OFF;
IF EXISTS (SELECT 1 FROM @checks WHERE severity='FAIL' AND affected>0)
    THROW 50200, 'Silver validation failed. Inspect FAIL rows in the results.', 1;
GO
