-- Run together after the Silver load and Gold deployment, outside a refresh.
-- FAIL blocks acceptance. REVIEW identifies source exceptions; counts may overlap.
-- Only session-local tables are written. NULL order months remain a separate group.
USE DataWarehouse;
GO
SET NOCOUNT ON;
DROP TABLE IF EXISTS #g_customers, #g_products, #g_fact, #g_latest, #g_report, #g_months;
DECLARE @checks TABLE (area varchar(30), test varchar(90), severity varchar(6), affected bigint);
DECLARE @sizes TABLE (entity varchar(30), expected bigint, actual bigint);

SELECT * INTO #g_customers FROM gold.dim_customers;
SELECT * INTO #g_products FROM gold.dim_products;
SELECT * INTO #g_fact FROM gold.fact_sales;

-- 1. Derive latest versions independently of Gold's open-end filter.
SELECT p.* INTO #g_latest
FROM silver.crm_prd_info p
JOIN (SELECT prd_key, MAX(prd_start_dt) AS latest_start
      FROM silver.crm_prd_info GROUP BY prd_key) v
  ON v.prd_key=p.prd_key AND v.latest_start=p.prd_start_dt;

INSERT @sizes
SELECT 'dim_customers', COUNT_BIG(*), (SELECT COUNT_BIG(*) FROM #g_customers) FROM silver.crm_cust_info
UNION ALL SELECT 'dim_products', COUNT_BIG(DISTINCT prd_key), (SELECT COUNT_BIG(*) FROM #g_products) FROM silver.crm_prd_info
UNION ALL SELECT 'fact_sales', COUNT_BIG(*), (SELECT COUNT_BIG(*) FROM #g_fact) FROM silver.crm_sales_details;

INSERT @checks
SELECT 'Coverage',entity+' empty or row count differs','FAIL',CASE WHEN actual=0 OR actual<>expected THEN 1 ELSE 0 END
FROM @sizes;

-- 2. Check both join keys and business numbers, including the CRM identifier contract.
INSERT @checks
SELECT 'Customers','Missing or inconsistent customer identifiers','FAIL',COUNT_BIG(*) FROM #g_customers
WHERE customer_key IS NULL OR customer_id IS NULL OR customer_key<>customer_id OR NULLIF(TRIM(customer_number),'') IS NULL
UNION ALL SELECT 'Customers','Duplicate customer keys','FAIL',COUNT_BIG(*) FROM
    (SELECT customer_key FROM #g_customers GROUP BY customer_key HAVING COUNT(*)>1) d
UNION ALL SELECT 'Customers','Duplicate customer numbers','FAIL',COUNT_BIG(*) FROM
    (SELECT customer_number FROM #g_customers GROUP BY customer_number HAVING COUNT(*)>1) d
UNION ALL SELECT 'Products','Missing or inconsistent product identifiers','FAIL',COUNT_BIG(*) FROM #g_products
WHERE product_key IS NULL OR product_id IS NULL OR product_key<>product_id OR NULLIF(TRIM(product_number),'') IS NULL
UNION ALL SELECT 'Products','Duplicate product keys','FAIL',COUNT_BIG(*) FROM
    (SELECT product_key FROM #g_products GROUP BY product_key HAVING COUNT(*)>1) d
UNION ALL SELECT 'Products','Duplicate product numbers','FAIL',COUNT_BIG(*) FROM
    (SELECT product_number FROM #g_products GROUP BY product_number HAVING COUNT(*)>1) d;

-- 3. Compare all dimension attributes to Silver. EXCEPT treats two NULLs as equal.
-- Count and uniqueness checks above also catch extra or repeated dimension rows.
INSERT @checks
SELECT 'Customers','Missing or changed customer attributes','FAIL',COUNT_BIG(*) FROM (
    SELECT c.cst_id,c.cst_key,c.cst_firstname,c.cst_lastname,ISNULL(l.cntry,'n/a'),c.cst_marital_status,
           CASE WHEN c.cst_gndr IN ('Male','Female') THEN c.cst_gndr ELSE ISNULL(a.gen,'n/a') END,
           a.bdate,c.cst_create_date
    FROM silver.crm_cust_info c
    LEFT JOIN silver.erp_cust_az12 a ON a.cid=c.cst_key
    LEFT JOIN silver.erp_loc_a101 l ON l.cid=c.cst_key
    EXCEPT SELECT customer_id,customer_number,first_name,last_name,country,marital_status,gender,birthdate,create_date
    FROM #g_customers
) d(id,k,fn,ln,country,ms,g,b,dt)
UNION ALL SELECT 'Customers','Invalid country or gender label','FAIL',COUNT_BIG(*) FROM #g_customers
WHERE NULLIF(TRIM(country),'') IS NULL OR country IN ('US','USA','DE') OR gender IS NULL OR gender NOT IN ('Male','Female','n/a')
UNION ALL SELECT 'Customers','Unknown country','REVIEW',COUNT_BIG(*) FROM #g_customers WHERE country='n/a'
UNION ALL SELECT 'Customers','Unknown gender after fallback','REVIEW',COUNT_BIG(*) FROM #g_customers WHERE gender='n/a'
UNION ALL SELECT 'Products','Missing or changed latest product attributes','FAIL',COUNT_BIG(*) FROM (
    SELECT p.prd_id,p.prd_key,p.prd_nm,p.cat_id,ISNULL(e.cat,'n/a'),ISNULL(e.subcat,'n/a'),
           ISNULL(e.maintenance,'n/a'),p.prd_cost,p.prd_line,p.prd_start_dt
    FROM #g_latest p LEFT JOIN silver.erp_px_cat_g1v2 e ON e.id=p.cat_id
    EXCEPT SELECT product_id,product_number,product_name,category_id,category,subcategory,maintenance,cost,product_line,start_date
    FROM #g_products
) d(id,k,n,category_id,category,subcat,m,c,line,dt)
UNION ALL SELECT 'Products','Latest Silver versions with closed end dates','FAIL',COUNT_BIG(*) FROM #g_latest WHERE prd_end_dt IS NOT NULL
UNION ALL SELECT 'Products','Unmapped category','REVIEW',COUNT_BIG(*) FROM #g_products WHERE category='n/a'
UNION ALL SELECT 'Products','Missing current cost','REVIEW',COUNT_BIG(*) FROM #g_products WHERE cost IS NULL;

-- 4. Each line must match exactly one customer and one product. Preserve unmatched lines for diagnosis.
SELECT f.*, c.customer_number, c.country, p.product_number, p.category
INTO #g_report FROM #g_fact f
LEFT JOIN #g_customers c ON c.customer_key=f.customer_key
LEFT JOIN #g_products p ON p.product_key=f.product_key;

INSERT @checks
SELECT 'Sales','Missing order number','FAIL',COUNT_BIG(*) FROM #g_fact WHERE NULLIF(TRIM(order_number),'') IS NULL
UNION ALL SELECT 'Sales','Unmatched customer','FAIL',COUNT_BIG(*) FROM #g_report WHERE customer_number IS NULL
UNION ALL SELECT 'Sales','Unmatched product','FAIL',COUNT_BIG(*) FROM #g_report WHERE product_number IS NULL
UNION ALL SELECT 'Sales','Repeated order/product pairs','REVIEW',COUNT_BIG(*) FROM
    (SELECT order_number FROM #g_fact GROUP BY order_number,product_key HAVING COUNT(*)>1) d
UNION ALL SELECT 'Sales','Undated lines','REVIEW',COUNT_BIG(*) FROM #g_fact WHERE order_date IS NULL
UNION ALL SELECT 'Sales','Future or inconsistent order dates','REVIEW',COUNT_BIG(*) FROM #g_fact
WHERE order_date>CAST(GETDATE() AS date) OR order_date>shipping_date OR order_date>due_date
UNION ALL SELECT 'Sales','Financial exceptions','REVIEW',COUNT_BIG(*) FROM #g_fact
WHERE sales_amount IS NULL OR price IS NULL OR quantity IS NULL OR sales_amount<=0 OR price<=0 OR quantity<=0
   OR sales_amount<>quantity*price
UNION ALL SELECT 'Sales','Unknown country','REVIEW',COUNT_BIG(*) FROM #g_report WHERE country='n/a'
UNION ALL SELECT 'Sales','Unmapped category','REVIEW',COUNT_BIG(*) FROM #g_report WHERE category='n/a';

-- 5. Compare every line and its multiplicity using the original Silver identifiers.
-- No invented line ID, DISTINCT or date-range filter can hide a lost sale.
;WITH lines AS (
    SELECT sls_ord_num AS ord, sls_prd_key AS prod, sls_cust_id AS cust,
           sls_order_dt AS od, sls_ship_dt AS sd, sls_due_dt AS dd,
           sls_sales AS amount, sls_quantity AS qty, sls_price AS unit_price, 1 AS delta
    FROM silver.crm_sales_details
    UNION ALL
    SELECT order_number,product_number,customer_key,order_date,shipping_date,due_date,
           sales_amount,quantity,price,-1 FROM #g_report
)
INSERT @checks SELECT 'Sales','Line groups differing from Silver','FAIL',COUNT_BIG(*) FROM (
    SELECT ord FROM lines GROUP BY ord,prod,cust,od,sd,dd,amount,qty,unit_price HAVING SUM(delta)<>0
) d;

-- 6. Reconcile counts, quantity and recorded amounts. Missing amounts remain unknown.
DECLARE @totals TABLE (stage varchar(20), sales_lines bigint, orders bigint, units bigint,
    missing_amounts bigint, recorded decimal(38,4), dated decimal(38,4), undated decimal(38,4));
;WITH stages AS (
    SELECT '1 Silver' AS stage,sls_ord_num AS ord,sls_quantity AS qty,sls_sales AS amount,sls_order_dt AS dt FROM silver.crm_sales_details
    UNION ALL SELECT '2 Gold fact',order_number,quantity,sales_amount,order_date FROM #g_fact
    UNION ALL SELECT '3 Gold joins',order_number,quantity,sales_amount,order_date FROM #g_report
)
INSERT @totals
SELECT stage,COUNT_BIG(*),COUNT_BIG(DISTINCT ord),SUM(CAST(qty AS bigint)),COUNT_BIG(*)-COUNT_BIG(amount),
       SUM(amount),SUM(CASE WHEN dt IS NOT NULL THEN amount ELSE 0 END),SUM(CASE WHEN dt IS NULL THEN amount ELSE 0 END)
FROM stages GROUP BY stage;
INSERT @checks SELECT 'Reporting','Stage counts, quantity or revenue differ','FAIL',
    CASE WHEN (SELECT COUNT(*) FROM @totals)=3 AND COUNT(*)=1 THEN 0 ELSE 1 END
FROM (SELECT DISTINCT sales_lines,orders,units,missing_amounts,recorded,dated,undated FROM @totals) d;

-- 7. Rebuild the business report independently from Silver, including unknowns.
;WITH reporting AS (
    SELECT 'Silver' AS stage, s.sls_order_dt AS dt, ISNULL(e.cat,'n/a') AS category,
           ISNULL(l.cntry,'n/a') AS country,s.sls_ord_num AS ord,s.sls_sales AS amount
    FROM silver.crm_sales_details s
    LEFT JOIN silver.crm_cust_info c ON c.cst_id=s.sls_cust_id
    LEFT JOIN silver.erp_loc_a101 l ON l.cid=c.cst_key
    LEFT JOIN #g_latest p ON p.prd_key=s.sls_prd_key
    LEFT JOIN silver.erp_px_cat_g1v2 e ON e.id=p.cat_id
    UNION ALL
    SELECT 'Gold',order_date,category,country,order_number,sales_amount FROM #g_report
)
SELECT stage, DATEFROMPARTS(YEAR(dt),MONTH(dt),1) AS order_month, category,country,
       COUNT_BIG(*) AS sales_lines,COUNT_BIG(DISTINCT ord) AS orders,
       COUNT_BIG(*)-COUNT_BIG(amount) AS missing_amounts,SUM(amount) AS recorded
INTO #g_months FROM reporting
GROUP BY stage,DATEFROMPARTS(YEAR(dt),MONTH(dt),1),category,country;

INSERT @checks SELECT 'Reporting','Monthly category/country groups differing from Silver','FAIL',COUNT_BIG(*) FROM (
    SELECT order_month,category,country FROM #g_months
    GROUP BY order_month,category,country
    HAVING COUNT(*)<>2 OR MIN(sales_lines)<>MAX(sales_lines) OR MIN(orders)<>MAX(orders)
        OR MIN(missing_amounts)<>MAX(missing_amounts) OR MIN(recorded)<>MAX(recorded)
        OR COUNT(recorded)=1
) d;

-- 8. Summary and drill-downs. Fail automation only on mandatory checks.
SELECT COUNT(*) AS checks_run, SUM(CASE WHEN affected=0 THEN 1 ELSE 0 END) AS passed,
       SUM(CASE WHEN affected>0 AND severity='REVIEW' THEN 1 ELSE 0 END) AS review_checks,
       SUM(CASE WHEN affected>0 AND severity='FAIL' THEN 1 ELSE 0 END) AS failed FROM @checks;
SELECT * FROM @sizes ORDER BY entity;
SELECT CASE WHEN affected=0 THEN 'PASS' ELSE severity END AS status,area,test,affected
FROM @checks ORDER BY CASE WHEN affected=0 THEN 2 WHEN severity='FAIL' THEN 0 ELSE 1 END,area,test;
SELECT * FROM @totals ORDER BY stage;
SELECT stage,COUNT(*) AS reporting_groups,SUM(sales_lines) AS lines,SUM(recorded) AS recorded
FROM #g_months GROUP BY stage;
SELECT product_number,product_name,category_id,category,cost FROM #g_products
WHERE category='n/a' OR cost IS NULL ORDER BY product_number;
SELECT TOP (50) order_number,customer_key,product_key,order_date,sales_amount FROM #g_report
WHERE product_number IS NULL OR customer_number IS NULL OR order_date IS NULL OR sales_amount IS NULL
ORDER BY order_number,product_key;

DROP TABLE #g_customers, #g_products, #g_fact, #g_latest, #g_report, #g_months;
SET NOCOUNT OFF;
IF EXISTS (SELECT 1 FROM @checks WHERE severity='FAIL' AND affected>0)
    THROW 50301, 'Gold validation failed. Inspect FAIL rows in the results.', 1;
GO
