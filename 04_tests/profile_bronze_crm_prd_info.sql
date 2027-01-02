USE DataWarehouse;
GO

-- 1. Inspect product records in ID order
SELECT TOP (10) *
FROM bronze.crm_prd_info
ORDER BY prd_id;

-- 2. Compare row IDs with product keys
SELECT
    COUNT(*) AS total_rows,
    COUNT(DISTINCT prd_id) AS distinct_ids,
    COUNT(*) - COUNT(prd_id) AS missing_ids,
    COUNT(prd_id) - COUNT(DISTINCT prd_id) AS excess_id_rows,
    COUNT(DISTINCT NULLIF(TRIM(prd_key), '')) AS distinct_keys,
    COUNT(*) - COUNT(NULLIF(TRIM(prd_key), '')) AS missing_keys
FROM bronze.crm_prd_info;

-- 3. Check whether repeated keys have different start dates
SELECT
    TRIM(prd_key) AS product_key,
    COUNT(*) AS row_count,
    COUNT(DISTINCT prd_start_dt) AS distinct_starts,
    MIN(prd_start_dt) AS first_start,
    MAX(prd_start_dt) AS latest_start
FROM bronze.crm_prd_info
WHERE NULLIF(TRIM(prd_key), '') IS NOT NULL
GROUP BY TRIM(prd_key)
HAVING COUNT(*) > 1
ORDER BY row_count DESC, product_key;

-- 4. Compare costs and dates for one repeated helmet key
SELECT prd_id, prd_key, prd_nm, prd_cost, prd_start_dt, prd_end_dt
FROM bronze.crm_prd_info
WHERE TRIM(prd_key) = 'AC-HE-HL-U509-R'
ORDER BY prd_start_dt, prd_id;

-- 5. Split each CRM key and look up its ERP category
WITH products AS (
    SELECT DISTINCT
        prd_key,
        REPLACE(LEFT(TRIM(prd_key), 5), '-', '_') AS category_id,
        SUBSTRING(TRIM(prd_key), 7, 50) AS product_key
    FROM bronze.crm_prd_info
)
SELECT p.prd_key, p.category_id, p.product_key, c.cat, c.subcat,
       CASE WHEN c.id IS NULL THEN 'Unmatched' ELSE 'Matched' END AS category_status
FROM products AS p
LEFT JOIN bronze.erp_px_cat_g1v2 AS c ON p.category_id = c.id
ORDER BY CASE WHEN c.id IS NULL THEN 0 ELSE 1 END, p.prd_key;

-- 6. Find sales keys without a product and products without sales
WITH products AS (
    SELECT DISTINCT SUBSTRING(TRIM(prd_key), 7, 50) AS product_key
    FROM bronze.crm_prd_info
), sales AS (
    SELECT TRIM(sls_prd_key) AS sales_key, COUNT(*) AS sales_rows
    FROM bronze.crm_sales_details
    GROUP BY TRIM(sls_prd_key)
)
SELECT p.product_key, s.sales_key, COALESCE(s.sales_rows, 0) AS sales_rows,
       CASE WHEN s.sales_rows IS NULL THEN 'Product without sales'
            ELSE 'Sale without product' END AS issue
FROM products AS p
FULL OUTER JOIN sales AS s ON p.product_key = s.sales_key
WHERE p.product_key IS NULL OR s.sales_key IS NULL
ORDER BY issue DESC, p.product_key, s.sales_key;

-- 5a. Investigate unmatched categories and look for a possible ERP match.
-- The source labels use "Pedal" in CRM and "Pedals" in ERP.
WITH products AS (
    SELECT DISTINCT prd_key, prd_nm,
        REPLACE(LEFT(TRIM(prd_key), 5), '-', '_') AS category_id,
        SUBSTRING(TRIM(prd_key), 7, 50) AS product_key
    FROM bronze.crm_prd_info
)
SELECT p.prd_key, p.prd_nm, p.category_id AS crm_category_id,
       candidate.id AS possible_erp_id, candidate.cat, candidate.subcat,
       (SELECT COUNT(*) FROM bronze.crm_sales_details AS s
        WHERE TRIM(s.sls_prd_key) = p.product_key) AS sales_rows
FROM products AS p
LEFT JOIN bronze.erp_px_cat_g1v2 AS c ON p.category_id = c.id
LEFT JOIN bronze.erp_px_cat_g1v2 AS candidate
    ON p.prd_nm LIKE '%Pedal%' AND candidate.subcat = 'Pedals'
WHERE c.id IS NULL
ORDER BY p.prd_key;

-- 7. Check product names for missing values and extra spaces
SELECT
    COUNT(*) AS total_rows,
    COUNT(*) - COUNT(NULLIF(TRIM(prd_nm), '')) AS missing_names,
    COUNT(CASE WHEN DATALENGTH(prd_nm) <> DATALENGTH(TRIM(prd_nm))
               THEN 1 END) AS names_with_outer_spaces,
    COUNT(CASE WHEN TRIM(prd_nm) LIKE '%  %' THEN 1 END) AS names_with_repeated_spaces
FROM bronze.crm_prd_info;

-- 8. Profile product costs across all product versions
SELECT
    COUNT(*) AS total_rows,
    COUNT(*) - COUNT(prd_cost) AS missing_costs,
    COUNT(CASE WHEN prd_cost = 0 THEN 1 END) AS zero_costs,
    COUNT(CASE WHEN prd_cost < 0 THEN 1 END) AS negative_costs,
    MIN(prd_cost) AS minimum_cost,
    MAX(prd_cost) AS maximum_cost
FROM bronze.crm_prd_info;

-- 9. Show raw line codes in brackets so spaces are visible
SELECT CONCAT('[', COALESCE(prd_line, '<NULL>'), ']') AS raw_line,
       COUNT(*) AS product_rows
FROM bronze.crm_prd_info
GROUP BY CONCAT('[', COALESCE(prd_line, '<NULL>'), ']')
ORDER BY raw_line;

-- 10. Preview the line labels proposed in the Silver script
;WITH codes AS (
    SELECT NULLIF(UPPER(TRIM(prd_line)), '') AS code
    FROM bronze.crm_prd_info
)
SELECT code, CASE code
    WHEN 'M' THEN 'Mountain'
    WHEN 'R' THEN 'Road'
    WHEN 'S' THEN 'Other Sales'
    WHEN 'T' THEN 'Touring'
    ELSE 'n/a' END AS proposed_label,
    COUNT(*) AS product_rows
FROM codes
GROUP BY code
ORDER BY code;

-- 11. List records with missing or nonpositive costs
SELECT prd_id, prd_key, prd_nm, prd_cost
FROM bronze.crm_prd_info
WHERE prd_cost IS NULL OR prd_cost <= 0
ORDER BY prd_id;

-- 12. Check the expected AA-BB-product format before splitting keys
SELECT prd_id, prd_key
FROM bronze.crm_prd_info
WHERE prd_key IS NULL
   OR TRIM(prd_key) NOT LIKE '[A-Z][A-Z]-[A-Z][A-Z]-%'
   OR NULLIF(TRIM(SUBSTRING(TRIM(prd_key), 7, 50)), '') IS NULL
   OR DATALENGTH(prd_key) <> DATALENGTH(TRIM(prd_key));

-- 13. Flag sales keys shared by different full CRM keys
SELECT SUBSTRING(TRIM(prd_key), 7, 50) AS sales_key,
       COUNT(DISTINCT TRIM(prd_key)) AS full_keys
FROM bronze.crm_prd_info
GROUP BY SUBSTRING(TRIM(prd_key), 7, 50)
HAVING COUNT(DISTINCT TRIM(prd_key)) > 1;

-- 14. Check date range and chronology. An open end may be valid.
SELECT MIN(prd_start_dt) AS earliest_start, MAX(prd_start_dt) AS latest_start,
       COUNT(*) - COUNT(prd_start_dt) AS missing_starts,
       COUNT(*) - COUNT(prd_end_dt) AS open_ends,
       COUNT(CASE WHEN prd_end_dt < prd_start_dt THEN 1 END) AS reversed_dates,
       COUNT(CASE WHEN CAST(prd_start_dt AS date) > CAST(GETDATE() AS date)
                  THEN 1 END) AS future_starts
FROM bronze.crm_prd_info;

-- 15. Find ambiguous versions at Silver's daily granularity
SELECT TRIM(prd_key) AS product_key, CAST(prd_start_dt AS date) AS start_date,
       COUNT(*) AS versions
FROM bronze.crm_prd_info
GROUP BY TRIM(prd_key), CAST(prd_start_dt AS date)
HAVING COUNT(*) > 1;

-- 16. Check for exactly one open version per key, on the latest start
SELECT TRIM(prd_key) AS product_key,
       COUNT(*) - COUNT(prd_end_dt) AS open_versions,
       MAX(prd_start_dt) AS latest_start,
       MAX(CASE WHEN prd_end_dt IS NULL THEN prd_start_dt END) AS open_start
FROM bronze.crm_prd_info
GROUP BY TRIM(prd_key)
HAVING COUNT(*) - COUNT(prd_end_dt) <> 1
    OR MAX(CASE WHEN prd_end_dt IS NULL THEN prd_start_dt END) <> MAX(prd_start_dt);

-- 17. Compare source dates with the next version. Classify reversed dates first.
;WITH history AS (
    SELECT CAST(prd_start_dt AS date) AS start_date, CAST(prd_end_dt AS date) AS end_date,
           LEAD(CAST(prd_start_dt AS date)) OVER
               (PARTITION BY TRIM(prd_key) ORDER BY prd_start_dt, prd_id) AS next_start
    FROM bronze.crm_prd_info
), checks AS (
    SELECT CASE
        WHEN start_date IS NULL THEN 'Missing start'
        WHEN end_date < start_date THEN 'End before start'
        WHEN next_start IS NULL AND end_date IS NULL THEN 'Latest open'
        WHEN next_start IS NULL THEN 'Latest closed'
        WHEN end_date IS NULL OR end_date >= next_start THEN 'Overlap'
        WHEN end_date < DATEADD(day, -1, next_start) THEN 'Gap'
        ELSE 'Continuous' END AS date_status
    FROM history
)
SELECT date_status, COUNT(*) AS product_rows
FROM checks GROUP BY date_status ORDER BY date_status;

-- 18. Preview inclusive end dates assuming continuous versions.
-- Review checks 14-17 before adopting this rule. No Bronze data is changed.
;WITH history AS (
    SELECT prd_id, prd_key, CAST(prd_start_dt AS date) AS start_date,
           CAST(prd_end_dt AS date) AS source_end,
           LEAD(CAST(prd_start_dt AS date)) OVER
               (PARTITION BY TRIM(prd_key) ORDER BY prd_start_dt, prd_id) AS next_start
    FROM bronze.crm_prd_info
)
SELECT prd_id, prd_key, start_date, source_end, next_start,
       DATEADD(day, -1, next_start) AS proposed_end
FROM history
WHERE next_start IS NOT NULL
ORDER BY prd_key, start_date, prd_id;

-- 19. Test sales coverage assuming each last version remains open.
-- Group identical key/date pairs first, then count the original sales rows.
;WITH versions AS (
    SELECT SUBSTRING(TRIM(prd_key), 7, 50) AS sales_key,
           CAST(prd_start_dt AS date) AS start_date,
           LEAD(CAST(prd_start_dt AS date)) OVER
               (PARTITION BY TRIM(prd_key) ORDER BY prd_start_dt, prd_id) AS next_start
    FROM bronze.crm_prd_info
), orders AS (
    SELECT TRIM(sls_prd_key) AS sales_key,
           TRY_CONVERT(date, CONVERT(varchar(20), sls_order_dt), 112) AS order_date,
           COUNT(*) AS sales_rows
    FROM bronze.crm_sales_details
    GROUP BY TRIM(sls_prd_key), sls_order_dt
), coverage AS (
    SELECT o.sales_rows, o.order_date,
        (SELECT COUNT(*) FROM versions AS v
         WHERE v.sales_key = o.sales_key AND o.order_date >= v.start_date
           AND (o.order_date < v.next_start OR v.next_start IS NULL)) AS matches
    FROM orders AS o
)
SELECT SUM(sales_rows) AS total_sales_rows,
       SUM(CASE WHEN order_date IS NULL THEN sales_rows ELSE 0 END) AS invalid_order_date,
       SUM(CASE WHEN order_date IS NOT NULL AND matches = 0 THEN sales_rows ELSE 0 END) AS no_version,
       SUM(CASE WHEN matches = 1 THEN sales_rows ELSE 0 END) AS one_version,
       SUM(CASE WHEN matches > 1 THEN sales_rows ELSE 0 END) AS multiple_versions
FROM coverage;

-- 20. Reconcile query 19 against the first known start for each sales key.
-- With continuous versions and an open final version, coverage starts here.
;WITH first_versions AS (
    SELECT SUBSTRING(TRIM(prd_key), 7, 50) AS product_key,
           MIN(CAST(prd_start_dt AS date)) AS first_start
    FROM bronze.crm_prd_info
    GROUP BY SUBSTRING(TRIM(prd_key), 7, 50)
), classified AS (
    SELECT s.sls_prd_key, d.order_date, p.first_start,
           CASE WHEN d.order_date IS NULL THEN 'Invalid order date'
                WHEN p.product_key IS NULL THEN 'Missing product'
                WHEN p.first_start IS NULL THEN 'Missing start'
                WHEN d.order_date < p.first_start THEN 'Before first version'
                ELSE 'Within coverage' END AS reason
    FROM bronze.crm_sales_details AS s
    CROSS APPLY (VALUES (TRY_CONVERT(date, CONVERT(varchar(20), s.sls_order_dt), 112))) AS d(order_date)
    LEFT JOIN first_versions AS p ON TRIM(s.sls_prd_key) = p.product_key
)
SELECT reason, COUNT(*) AS sales_rows, COUNT(DISTINCT sls_prd_key) AS product_keys,
       MIN(order_date) AS earliest_order, MAX(order_date) AS latest_order,
       MAX(DATEDIFF(day, order_date, first_start)) AS max_days_before_start
FROM classified
GROUP BY reason;

-- 21. Show which product start dates account for the early sales.
;WITH first_versions AS (
    SELECT SUBSTRING(TRIM(prd_key), 7, 50) AS product_key,
           MIN(CAST(prd_start_dt AS date)) AS first_start
    FROM bronze.crm_prd_info
    GROUP BY SUBSTRING(TRIM(prd_key), 7, 50)
)
SELECT p.first_start, COUNT(*) AS early_sales_rows,
       COUNT(DISTINCT p.product_key) AS product_keys,
       MIN(d.order_date) AS earliest_order, MAX(d.order_date) AS latest_order
FROM bronze.crm_sales_details AS s
CROSS APPLY (VALUES (TRY_CONVERT(date, CONVERT(varchar(20), s.sls_order_dt), 112))) AS d(order_date)
JOIN first_versions AS p ON TRIM(s.sls_prd_key) = p.product_key
WHERE d.order_date < p.first_start
GROUP BY p.first_start
ORDER BY p.first_start;

-- 22. Test latest-product reporting without using order dates.
-- Keep tied latest rows visible so ambiguous matches are counted.
;WITH ranked AS (
    SELECT SUBSTRING(TRIM(prd_key), 7, 50) AS product_key,
           DENSE_RANK() OVER (PARTITION BY TRIM(prd_key) ORDER BY prd_start_dt DESC) AS recency
    FROM bronze.crm_prd_info
), latest AS (
    SELECT product_key, COUNT(*) AS matches
    FROM ranked WHERE recency = 1
    GROUP BY product_key
)
SELECT COUNT(*) AS sales_rows,
       COUNT(CASE WHEN p.matches IS NULL THEN 1 END) AS missing_product,
       COUNT(CASE WHEN p.matches = 1 THEN 1 END) AS one_product,
       COUNT(CASE WHEN p.matches > 1 THEN 1 END) AS ambiguous_product
FROM bronze.crm_sales_details AS s
LEFT JOIN latest AS p ON TRIM(s.sls_prd_key) = p.product_key;

-- 23. Separate parseable future dates from genuine historical coverage.
-- Query 19 accepts these because the final product version is open.
SELECT s.sls_order_dt, d.order_date, COUNT(*) AS sales_rows
FROM bronze.crm_sales_details AS s
CROSS APPLY (VALUES (TRY_CONVERT(date, CONVERT(varchar(20), s.sls_order_dt), 112))) AS d(order_date)
WHERE d.order_date > CAST(GETDATE() AS date)
GROUP BY s.sls_order_dt, d.order_date
ORDER BY d.order_date;
