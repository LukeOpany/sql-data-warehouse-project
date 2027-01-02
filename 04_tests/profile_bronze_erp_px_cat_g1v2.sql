USE DataWarehouse;
GO
-- Run together in one session. Only local temporary tables are written.
SET NOCOUNT ON;
DROP TABLE IF EXISTS #px, #px_products, #px_sales;
SELECT UPPER(TRIM(id)) AS category_id, TRIM(cat) AS category,
       TRIM(subcat) AS subcategory, TRIM(maintenance) AS flag
INTO #px FROM bronze.erp_px_cat_g1v2;

-- 1. Establish lookup size and hierarchy.
SELECT COUNT(*) AS lookup_rows, COUNT(DISTINCT category_id) AS ids,
       COUNT(DISTINCT category) AS categories, COUNT(DISTINCT subcategory) AS subcategories
FROM #px;

-- 2. Check each source field for missing values, outer spaces and control characters.
SELECT v.field_name, COUNT(*)-COUNT(NULLIF(TRIM(v.val),'')) AS missing,
       COUNT(CASE WHEN DATALENGTH(v.val)<>DATALENGTH(TRIM(v.val)) THEN 1 END) AS padded,
       COUNT(CASE WHEN CHARINDEX(CHAR(13),v.val)>0 OR CHARINDEX(CHAR(10),v.val)>0
                    OR CHARINDEX(CHAR(9),v.val)>0 THEN 1 END) AS control_chars
FROM bronze.erp_px_cat_g1v2
CROSS APPLY (VALUES ('id',id),('cat',cat),('subcat',subcat),('maintenance',maintenance)) v(field_name,val)
GROUP BY v.field_name;

-- 3. Verify the uppercase AA_BB pattern with a literal underscore.
SELECT id FROM bronze.erp_px_cat_g1v2
WHERE id IS NULL OR id COLLATE Latin1_General_100_BIN2 NOT LIKE '[A-Z][A-Z][_][A-Z][A-Z]';

-- 4. Look for duplicate normalized keys and conflicting attributes.
SELECT category_id, COUNT(*) AS records, COUNT(DISTINCT category) AS categories,
       COUNT(DISTINCT subcategory) AS subcategories, COUNT(DISTINCT flag) AS flags
FROM #px GROUP BY category_id HAVING COUNT(*)>1;

-- 5. Check the prefix to category mapping in both directions.
SELECT LEFT(category_id,2) AS prefix, category, COUNT(*) AS lookup_rows,
       COUNT(DISTINCT subcategory) AS subcategories
FROM #px GROUP BY LEFT(category_id,2), category ORDER BY prefix, category;

-- 6. Find subcategory names reused across IDs or parent categories.
SELECT subcategory, COUNT(DISTINCT category_id) AS ids, COUNT(DISTINCT category) AS parents
FROM #px GROUP BY subcategory
HAVING COUNT(DISTINCT category_id)>1 OR COUNT(DISTINCT category)>1;

-- 7. Review maintenance values and their frequencies.
SELECT flag COLLATE Latin1_General_100_BIN2 AS maintenance_value, COUNT(*) AS records
FROM #px GROUP BY flag COLLATE Latin1_General_100_BIN2;

-- 8. Check latest CRM product selection before joining. Preserve ties for detection.
;WITH ranked AS (
    SELECT prd_id, prd_nm, REPLACE(LEFT(TRIM(prd_key),5),'-','_') AS category_id,
           SUBSTRING(TRIM(prd_key),7,50) AS product_key,
           DENSE_RANK() OVER (PARTITION BY TRIM(prd_key) ORDER BY prd_start_dt DESC) AS recency
    FROM bronze.crm_prd_info
)
SELECT prd_id, prd_nm, category_id, product_key INTO #px_products FROM ranked WHERE recency=1;
SELECT COUNT(*) AS latest_rows, COUNT(DISTINCT product_key) AS product_keys,
       COUNT(DISTINCT category_id) AS crm_category_ids FROM #px_products;

-- 9. Count exact ERP matches for each latest product.
;WITH hits AS (
    SELECT p.prd_id, COUNT(e.category_id) AS matches
    FROM #px_products AS p LEFT JOIN #px AS e ON p.category_id=e.category_id
    GROUP BY p.prd_id
)
SELECT matches, COUNT(*) AS products FROM hits GROUP BY matches;

-- 10. Identify unmatched products and quantify their sales without multiplying lines.
;WITH sales AS (
    SELECT TRIM(sls_prd_key) AS product_key, COUNT(*) AS sales_lines
    FROM bronze.crm_sales_details GROUP BY TRIM(sls_prd_key)
)
SELECT p.category_id, p.product_key, p.prd_nm, COALESCE(s.sales_lines,0) AS sales_lines
FROM #px_products AS p LEFT JOIN sales AS s ON p.product_key=s.product_key
WHERE NOT EXISTS (SELECT 1 FROM #px AS e WHERE e.category_id=p.category_id)
ORDER BY p.product_key;

-- 11. Find ERP entries unused by the latest CRM products.
SELECT e.* FROM #px AS e
WHERE NOT EXISTS (SELECT 1 FROM #px_products AS p WHERE p.category_id=e.category_id)
ORDER BY e.category_id;

-- 12. Test the proposed pedal crosswalk without applying it.
SELECT p.category_id AS crm_id, e.category_id AS candidate_id, e.category, e.subcategory,
       COUNT(*) AS candidates, COUNT(CASE WHEN p.prd_nm LIKE '%Pedal%' THEN 1 END) AS pedal_names
FROM #px_products AS p LEFT JOIN #px AS e ON e.category_id='CO_PD'
WHERE p.category_id='CO_PE'
GROUP BY p.category_id, e.category_id, e.category, e.subcategory;

-- 13. Reconcile raw sales through exact joins only. SUM excludes NULL amounts.
SELECT p.prd_id, e.category_id, e.category, CONVERT(bigint,s.sls_sales) AS amount
INTO #px_sales FROM bronze.crm_sales_details AS s
LEFT JOIN #px_products AS p ON TRIM(s.sls_prd_key)=p.product_key
LEFT JOIN #px AS e ON p.category_id=e.category_id;
SELECT 'Before' AS stage, COUNT(*) AS sales_lines, SUM(CONVERT(bigint,sls_sales)) AS raw_sales,
       COUNT(*)-COUNT(sls_sales) AS missing_amounts FROM bronze.crm_sales_details
UNION ALL
SELECT 'After', COUNT(*), SUM(amount), COUNT(*)-COUNT(amount) FROM #px_sales;

-- 14. Preview category reporting and expose missing matches.
SELECT CASE WHEN prd_id IS NULL THEN 'Missing product'
            WHEN category_id IS NULL THEN 'Missing category' ELSE category END AS reporting_group,
       COUNT(*) AS sales_lines, SUM(amount) AS raw_sales
FROM #px_sales GROUP BY CASE WHEN prd_id IS NULL THEN 'Missing product'
            WHEN category_id IS NULL THEN 'Missing category' ELSE category END
ORDER BY sales_lines DESC;
DROP TABLE #px_sales, #px_products, #px;
SET NOCOUNT OFF;
