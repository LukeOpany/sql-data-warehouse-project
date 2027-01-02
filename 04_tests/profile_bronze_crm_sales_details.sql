USE DataWarehouse;
GO
-- Run the whole file together. Only session-local temporary tables are written.
SET NOCOUNT ON;
DROP TABLE IF EXISTS #sales_profile;
SELECT s.*, NULLIF(TRIM(sls_ord_num),'') AS order_no,
       NULLIF(TRIM(sls_prd_key),'') AS product_key,
       CASE WHEN LEN(sls_order_dt)=8 THEN TRY_CONVERT(date,CONVERT(varchar(12),sls_order_dt),112) END AS ordered,
       CASE WHEN LEN(sls_ship_dt)=8 THEN TRY_CONVERT(date,CONVERT(varchar(12),sls_ship_dt),112) END AS shipped,
       CASE WHEN LEN(sls_due_dt)=8 THEN TRY_CONVERT(date,CONVERT(varchar(12),sls_due_dt),112) END AS due,
       CONVERT(bigint,sls_quantity)*sls_price AS extended_price
INTO #sales_profile
FROM bronze.crm_sales_details AS s;

-- 1. Count sales lines, orders, customers and products.
SELECT COUNT(*) AS line_count, COUNT(DISTINCT order_no) AS orders,
       COUNT(DISTINCT sls_cust_id) AS customers, COUNT(DISTINCT product_key) AS products
FROM #sales_profile;

-- 2. Check missing, padded and unexpected identifiers.
SELECT COUNT(*)-COUNT(order_no) AS missing_orders, COUNT(*)-COUNT(product_key) AS missing_products,
       COUNT(*)-COUNT(sls_cust_id) AS missing_customers,
       COUNT(CASE WHEN DATALENGTH(order_no)<>DATALENGTH(sls_ord_num)
                    OR DATALENGTH(product_key)<>DATALENGTH(sls_prd_key) THEN 1 END) AS padded_keys,
       COUNT(CASE WHEN order_no NOT LIKE 'SO[0-9][0-9][0-9][0-9][0-9]' THEN 1 END) AS unusual_orders
FROM #sales_profile;

-- 3. Test the candidate line identifier. Review repeats before deduplicating.
SELECT order_no, product_key, COUNT(*) AS occurrences
FROM #sales_profile GROUP BY order_no, product_key HAVING COUNT(*)>1;

-- 4. Check for conflicting customers or valid order dates within one order.
SELECT order_no, COUNT(DISTINCT sls_cust_id) AS customers, COUNT(DISTINCT ordered) AS order_dates
FROM #sales_profile GROUP BY order_no
HAVING COUNT(DISTINCT sls_cust_id)>1 OR COUNT(DISTINCT ordered)>1;

-- 5. Profile all three date fields with strict YYYYMMDD parsing.
SELECT d.field_name, MIN(d.dt) AS earliest, MAX(d.dt) AS latest,
       COUNT(*)-COUNT(d.raw_value) AS missing,
       COUNT(CASE WHEN d.raw_value=0 THEN 1 END) AS zeros,
       COUNT(CASE WHEN d.raw_value<>0 AND d.dt IS NULL THEN 1 END) AS malformed,
       COUNT(CASE WHEN d.dt>CAST(GETDATE() AS date) THEN 1 END) AS future_dates
FROM #sales_profile
CROSS APPLY (VALUES ('order',sls_order_dt,ordered),('ship',sls_ship_dt,shipped),('due',sls_due_dt,due)) d(field_name,raw_value,dt)
GROUP BY d.field_name;

-- 6. Inspect invalid dates and look for an order date on another line of the same order.
;WITH dates AS (
    SELECT order_no, COUNT(DISTINCT ordered) AS known_dates, MIN(ordered) AS first_known
    FROM #sales_profile GROUP BY order_no
)
SELECT s.order_no, product_key, sls_order_dt, sls_ship_dt, sls_due_dt,
       CASE WHEN known_dates=1 THEN first_known END AS sibling_order_date
FROM #sales_profile AS s LEFT JOIN dates AS d ON s.order_no=d.order_no
WHERE ordered IS NULL OR shipped IS NULL OR due IS NULL
ORDER BY s.order_no, product_key;

-- 7. Separate impossible sequences from late shipments.
SELECT COUNT(CASE WHEN ordered>shipped THEN 1 END) AS shipped_before_order,
       COUNT(CASE WHEN ordered>due THEN 1 END) AS due_before_order,
       COUNT(CASE WHEN shipped>due THEN 1 END) AS shipped_late
FROM #sales_profile;

-- 8. Profile numeric fields separately.
SELECT v.field_name, MIN(v.amount) AS minimum, MAX(v.amount) AS maximum,
       COUNT(*)-COUNT(v.amount) AS missing, COUNT(CASE WHEN v.amount=0 THEN 1 END) AS zeros,
       COUNT(CASE WHEN v.amount<0 THEN 1 END) AS negatives
FROM #sales_profile
CROSS APPLY (VALUES ('quantity',sls_quantity),('price',sls_price),('sales',sls_sales)) v(field_name,amount)
GROUP BY v.field_name;

-- 9. Classify each line once. Preview the draft Silver calculation for this extract.
DROP TABLE IF EXISTS #sales_review;
SELECT s.*,
       CASE WHEN sls_quantity IS NULL OR sls_quantity<=0 THEN 'Review quantity'
            WHEN (sls_price IS NULL OR sls_price<=0) AND (sls_sales IS NULL OR sls_sales<=0) THEN 'Review both'
            WHEN sls_price IS NULL OR sls_price<=0 THEN 'Missing/nonpositive price'
            WHEN sls_sales IS NULL OR sls_sales<=0 THEN 'Missing/nonpositive sales'
            WHEN sls_sales<>extended_price THEN 'Positive values disagree'
            ELSE 'Consistent' END AS issue,
       CASE WHEN sls_sales IS NULL OR sls_sales<=0 OR sls_sales<>ABS(CONVERT(bigint,sls_price))*sls_quantity
            THEN ABS(CONVERT(bigint,sls_price))*sls_quantity ELSE sls_sales END AS draft_sales,
       CASE WHEN sls_price IS NULL OR sls_price<=0
            THEN CONVERT(bigint,sls_sales)/NULLIF(sls_quantity,0) ELSE sls_price END AS draft_price
INTO #sales_review FROM #sales_profile AS s;
SELECT issue, COUNT(*) AS line_count FROM #sales_review GROUP BY issue ORDER BY issue;

-- 10. Inspect the source and proposed amounts side by side.
SELECT order_no, product_key, issue, sls_quantity, sls_price, sls_sales, extended_price, draft_price, draft_sales
FROM #sales_review WHERE issue<>'Consistent' ORDER BY issue, order_no, product_key;

-- 11. Reconcile totals and detect unresolved or truncated calculations.
SELECT SUM(CONVERT(bigint,sls_sales)) AS raw_sales, SUM(draft_sales) AS proposed_sales,
       SUM(draft_sales)-SUM(CONVERT(bigint,sls_sales)) AS change_in_sales,
       COUNT(CASE WHEN draft_price IS NULL OR draft_sales IS NULL OR sls_quantity IS NULL
                   OR draft_price<=0 OR draft_sales<=0 OR sls_quantity<=0
                   OR draft_sales<>draft_price*sls_quantity THEN 1 END) AS unresolved_lines,
       COUNT(CASE WHEN ordered IS NULL THEN 1 END) AS undated_lines,
       SUM(CASE WHEN ordered IS NULL THEN draft_sales ELSE 0 END) AS undated_sales
FROM #sales_review;

-- 12. Check both CRM lookups after selecting latest records. Keep ties visible.
DROP TABLE IF EXISTS #sales_links;
;WITH customers AS (
    SELECT cst_id, TRIM(cst_key) AS customer_key,
           DENSE_RANK() OVER (PARTITION BY cst_id ORDER BY cst_create_date DESC) AS recency
    FROM bronze.crm_cust_info WHERE cst_id IS NOT NULL
), products AS (
    SELECT SUBSTRING(TRIM(prd_key),7,50) AS product_key, REPLACE(LEFT(TRIM(prd_key),5),'-','_') AS category_id,
           DENSE_RANK() OVER (PARTITION BY TRIM(prd_key) ORDER BY prd_start_dt DESC) AS recency
    FROM bronze.crm_prd_info
), locations AS (
    SELECT REPLACE(TRIM(cid),'-','') AS customer_key, COUNT(*) AS hits,
           COUNT(NULLIF(TRIM(cntry),'')) AS countries FROM bronze.erp_loc_a101 GROUP BY REPLACE(TRIM(cid),'-','')
), people AS (
    SELECT CASE WHEN TRIM(cid) LIKE 'NAS%' THEN SUBSTRING(TRIM(cid),4,50) ELSE TRIM(cid) END AS customer_key
    FROM bronze.erp_cust_az12
), cust AS (
    SELECT cst_id, COUNT(*) AS customer_hits, MAX(l.hits) AS location_hits, MAX(l.countries) AS countries,
           MAX(a.hits) AS demographic_hits
    FROM customers AS c LEFT JOIN locations AS l ON c.customer_key=l.customer_key
    LEFT JOIN (SELECT customer_key,COUNT(*) AS hits FROM people GROUP BY customer_key) AS a
        ON a.customer_key=c.customer_key
    WHERE recency=1 GROUP BY cst_id
), prod AS (
    SELECT product_key, COUNT(*) AS product_hits, MAX(e.hits) AS category_hits, MAX(e.labels) AS labels
    FROM products AS p LEFT JOIN (SELECT TRIM(id) AS id, COUNT(*) AS hits, COUNT(NULLIF(TRIM(cat),'')) AS labels
        FROM bronze.erp_px_cat_g1v2 GROUP BY TRIM(id)) AS e ON p.category_id=e.id
    WHERE recency=1 GROUP BY product_key
)
SELECT customer_hits, product_hits, location_hits, countries, demographic_hits, category_hits, labels
INTO #sales_links
FROM #sales_profile AS s LEFT JOIN cust AS c ON s.sls_cust_id=c.cst_id
LEFT JOIN prod AS p ON s.product_key=p.product_key;

SELECT COUNT(*) AS sales_lines, COUNT(*)-COUNT(customer_hits) AS missing_customer,
       COUNT(*)-COUNT(product_hits) AS missing_product,
       COUNT(CASE WHEN customer_hits>1 OR product_hits>1 THEN 1 END) AS ambiguous_crm
FROM #sales_links;

-- 13. Count sales lines affected by missing ERP rows, empty labels or multiple matches.
SELECT COUNT(*)-COUNT(location_hits) AS missing_location,
       COUNT(CASE WHEN countries=0 THEN 1 END) AS blank_country,
       COUNT(*)-COUNT(demographic_hits) AS missing_demographics,
       COUNT(*)-COUNT(category_hits) AS missing_category,
       COUNT(CASE WHEN labels=0 THEN 1 END) AS blank_category,
       COUNT(CASE WHEN location_hits>1 OR demographic_hits>1 OR category_hits>1 THEN 1 END) AS ambiguous_erp
FROM #sales_links;

-- 14. Preview monthly reporting. Keep undated sales in a separate NULL group.
SELECT DATEFROMPARTS(YEAR(ordered), MONTH(ordered), 1) AS order_month,
       COUNT(*) AS sales_lines, COUNT(DISTINCT order_no) AS orders, SUM(draft_sales) AS proposed_sales
FROM #sales_review
GROUP BY DATEFROMPARTS(YEAR(ordered), MONTH(ordered), 1)
ORDER BY order_month;

-- 15. Preview date recovery only when the same order has one customer and one valid date.
;WITH evidence AS (
    SELECT order_no, MIN(ordered) AS candidate
    FROM #sales_review
    WHERE order_no IS NOT NULL
    GROUP BY order_no
    HAVING COUNT(DISTINCT sls_cust_id)=1 AND COUNT(sls_cust_id)=COUNT(*)
       AND COUNT(DISTINCT ordered)=1
), recovery AS (
    SELECT r.order_no, r.draft_sales,
           CASE WHEN e.candidate IS NOT NULL AND e.candidate<=r.shipped
                     AND e.candidate<=r.due AND e.candidate<=CAST(GETDATE() AS date)
                THEN 'Same-order candidate' ELSE 'Keep undated' END AS decision
    FROM #sales_review AS r LEFT JOIN evidence AS e ON r.order_no=e.order_no
    WHERE r.ordered IS NULL
)
SELECT decision, COUNT(*) AS sales_lines, COUNT(DISTINCT order_no) AS orders,
       SUM(draft_sales) AS proposed_sales
FROM recovery GROUP BY decision;

DROP TABLE #sales_links, #sales_review, #sales_profile;
SET NOCOUNT OFF;
