USE DataWarehouse;
GO
-- Run the complete file in one session. Only temporary tables are written.
SET NOCOUNT ON;
DROP TABLE IF EXISTS #loc_profile, #loc_crm, #loc_sales;

-- Preview the existing Silver transformation without changing Bronze.
SELECT cid, cntry, REPLACE(cid, '-', '') AS customer_key,
       CASE WHEN TRIM(cntry) = 'DE' THEN 'Germany'
            WHEN TRIM(cntry) IN ('US','USA') THEN 'United States'
            WHEN NULLIF(TRIM(cntry),'') IS NULL THEN 'n/a'
            ELSE TRIM(cntry) END AS country
INTO #loc_profile
FROM bronze.erp_loc_a101;

-- 1. Count source records, distinct IDs and absent IDs.
SELECT COUNT(*) AS location_rows, COUNT(DISTINCT cid) AS distinct_ids,
       COUNT(*)-COUNT(NULLIF(TRIM(cid),'')) AS missing_ids
FROM #loc_profile;

-- 2. Validate the observed AW- plus eight digits format before stripping hyphens.
SELECT cid, customer_key
FROM #loc_profile
WHERE cid IS NULL OR DATALENGTH(cid)<>DATALENGTH(TRIM(cid))
   OR cid NOT LIKE 'AW-[0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]';

-- 3. Find repeated normalized IDs, key collisions and conflicting country labels.
SELECT customer_key, COUNT(*) AS records, COUNT(DISTINCT cid) AS raw_ids,
       COUNT(DISTINCT country) AS country_labels
FROM #loc_profile GROUP BY customer_key HAVING COUNT(*)>1;

-- 4. Distinguish NULLs, space-only values and padded country names.
SELECT COUNT(*)-COUNT(cntry) AS null_country,
       COUNT(CASE WHEN TRIM(cntry)='' THEN 1 END) AS blank_country,
       COUNT(CASE WHEN TRIM(cntry)<>'' AND DATALENGTH(cntry)<>DATALENGTH(TRIM(cntry))
                  THEN 1 END) AS padded_names
FROM #loc_profile;

-- 5. Show each raw spelling beside its proposed Silver label.
SELECT CONCAT('[',COALESCE(cntry,'<NULL>'),']') AS raw_country, country,
       COUNT(*) AS records
FROM #loc_profile
GROUP BY CONCAT('[',COALESCE(cntry,'<NULL>'),']'), country
ORDER BY country, raw_country;

-- 6. Reconcile customer counts after combining aliases.
SELECT country, COUNT(*) AS records, COUNT(DISTINCT customer_key) AS customers
FROM #loc_profile GROUP BY country ORDER BY records DESC;

-- 7. Check latest CRM customer keys before joining. Keep date ties visible.
;WITH ranked AS (
    SELECT cst_id, TRIM(cst_key) AS customer_key,
           DENSE_RANK() OVER (PARTITION BY cst_id ORDER BY cst_create_date DESC) AS recency
    FROM bronze.crm_cust_info WHERE cst_id IS NOT NULL
)
SELECT cst_id, customer_key INTO #loc_crm FROM ranked WHERE recency=1;
SELECT COUNT(*) AS latest_rows, COUNT(DISTINCT cst_id) AS customers,
       COUNT(DISTINCT NULLIF(customer_key,'')) AS distinct_keys
FROM #loc_crm;

-- 8. Detect missing CRM or location records in either direction.
SELECT COUNT(CASE WHEN c.cst_id IS NULL THEN 1 END) AS location_only,
       COUNT(CASE WHEN l.country IS NULL THEN 1 END) AS crm_only,
       COUNT(CASE WHEN c.cst_id IS NOT NULL AND l.country IS NOT NULL THEN 1 END) AS matched
FROM #loc_crm AS c FULL JOIN #loc_profile AS l ON c.customer_key=l.customer_key;

-- 9. Compare location keys with the other ERP customer extract.
;WITH demographics AS (
    SELECT CASE WHEN LEFT(TRIM(cid),3)='NAS' THEN SUBSTRING(TRIM(cid),4,50)
                ELSE TRIM(cid) END AS customer_key, 1 AS present
    FROM bronze.erp_cust_az12
)
SELECT COUNT(CASE WHEN d.present IS NULL THEN 1 END) AS location_only,
       COUNT(CASE WHEN l.country IS NULL THEN 1 END) AS demographics_only,
       COUNT(CASE WHEN d.present=1 AND l.country IS NOT NULL THEN 1 END) AS matched
FROM #loc_profile AS l FULL JOIN demographics AS d ON l.customer_key=d.customer_key;

-- 10. Reconcile lines and raw amounts before and after both left joins.
-- Amounts exclude NULLs and have not been corrected for pricing issues.
SELECT s.sls_ord_num, s.sls_cust_id, CONVERT(bigint,s.sls_sales) AS raw_amount,
       l.country, CASE WHEN c.cst_id IS NULL THEN 'No CRM match'
                       WHEN l.country IS NULL THEN 'No location match'
                       WHEN l.country='n/a' THEN 'Unknown country'
                       ELSE 'Known country' END AS coverage
INTO #loc_sales
FROM bronze.crm_sales_details AS s
LEFT JOIN #loc_crm AS c ON s.sls_cust_id=c.cst_id
LEFT JOIN #loc_profile AS l ON c.customer_key=l.customer_key;
SELECT 'Before' AS stage, COUNT(*) AS sales_lines, SUM(CONVERT(bigint,sls_sales)) AS raw_sales
FROM bronze.crm_sales_details
UNION ALL
SELECT 'After', COUNT(*), SUM(raw_amount) FROM #loc_sales;

-- 11. Separate unknown countries from missing links and quantify affected sales.
SELECT coverage, COUNT(DISTINCT sls_cust_id) AS customers, COUNT(DISTINCT sls_ord_num) AS orders,
       COUNT(*) AS sales_lines, SUM(raw_amount) AS raw_sales,
       COUNT(*)-COUNT(raw_amount) AS missing_amounts
FROM #loc_sales GROUP BY coverage;

-- 12. Preview country reporting, keeping unknown and unmatched groups visible.
SELECT country, coverage, COUNT(*) AS sales_lines, SUM(raw_amount) AS raw_sales
FROM #loc_sales GROUP BY country, coverage ORDER BY sales_lines DESC;

-- 13. Reconcile Silver keys and country completeness.
SELECT COUNT(*) AS silver_rows, COUNT(DISTINCT customer_key) AS distinct_keys,
       COUNT(CASE WHEN LEN(customer_key)<>10 OR LEFT(customer_key,2)<>'AW'
                       OR SUBSTRING(customer_key,3,50) LIKE '%[^0-9]%'
                       OR customer_key IS NULL THEN 1 END) AS invalid_keys,
       COUNT(DISTINCT NULLIF(country,'n/a')) AS known_countries,
       COUNT(CASE WHEN country='n/a' THEN 1 END) AS unknown_countries,
       COUNT(CASE WHEN NULLIF(TRIM(country),'') IS NULL OR country IN ('DE','US','USA')
                  THEN 1 END) AS unclean_labels
FROM #loc_profile;
DROP TABLE #loc_sales, #loc_crm, #loc_profile;
SET NOCOUNT OFF;
