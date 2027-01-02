-- Run all sections together after Gold validation. Only session-local tables are written.
USE DataWarehouse;
GO
SET NOCOUNT ON;
DROP TABLE IF EXISTS #cb_lines, #cb_orders, #cb_buyers, #cb_timeline;

SELECT f.customer_key, f.order_number, f.order_date, f.quantity, f.sales_amount,
       c.country, p.category,
       CASE WHEN f.sales_amount IS NULL OR f.sales_amount<=0 OR f.quantity IS NULL OR f.quantity<=0
              OR f.price IS NULL OR f.price<=0 OR f.sales_amount<>f.quantity*f.price THEN 1 ELSE 0 END AS flagged
INTO #cb_lines
FROM gold.fact_sales f
LEFT JOIN gold.dim_customers c ON f.customer_key=c.customer_key
LEFT JOIN gold.dim_products p ON f.product_key=p.product_key;

IF EXISTS (SELECT 1 FROM #cb_lines WHERE customer_key IS NULL OR country IS NULL OR category IS NULL
                                      OR NULLIF(TRIM(order_number),'') IS NULL)
   OR EXISTS (SELECT order_number FROM #cb_lines GROUP BY order_number
              HAVING COUNT(DISTINCT customer_key)>1 OR COUNT(DISTINCT order_date)>1)
    THROW 50410, 'Check Gold relationships, order ownership and order dates.', 1;

-- One purchase per order. Only fully dated orders enter timing calculations.
SELECT order_number, customer_key, country, COUNT(*) AS line_count,
       SUM(quantity) AS units, SUM(sales_amount) AS spend,
       COUNT(*)-COUNT(sales_amount) AS missing_amounts, SUM(flagged) AS flagged_lines,
       CASE WHEN COUNT(order_date)=COUNT(*) THEN MIN(order_date) END AS purchase_date,
       MAX(CASE WHEN category='Bikes' THEN 1 ELSE 0 END) AS bike,
       MAX(CASE WHEN category='Accessories' THEN 1 ELSE 0 END) AS accessory,
       MAX(CASE WHEN category='Clothing' THEN 1 ELSE 0 END) AS clothing
INTO #cb_orders FROM #cb_lines GROUP BY order_number,customer_key,country;

SELECT customer_key, country, COUNT(*) AS purchases, SUM(units) AS units,
       CAST(SUM(spend) AS decimal(24,4)) AS spend, SUM(missing_amounts) AS missing_amounts,
       SUM(flagged_lines) AS flagged_lines, COUNT(*)-COUNT(purchase_date) AS incomplete_orders,
       MIN(purchase_date) AS first_purchase, MAX(purchase_date) AS last_purchase
INTO #cb_buyers FROM #cb_orders GROUP BY customer_key,country;

IF NOT EXISTS (SELECT 1 FROM #cb_buyers) OR EXISTS (
    SELECT COUNT(*),COUNT(DISTINCT order_number),COUNT(DISTINCT customer_key),SUM(quantity),SUM(sales_amount)
    FROM gold.fact_sales
    EXCEPT
    SELECT (SELECT SUM(line_count) FROM #cb_orders),SUM(purchases),COUNT(*),SUM(units),SUM(spend)
    FROM #cb_buyers
)
    THROW 50411, 'Customer rollup does not reconcile with Gold.', 1;

-- 1. All-period KPIs and data coverage. Ratios use recorded sales, including partial orders.
SELECT COUNT(*) AS buyers, (SELECT COUNT(*) FROM gold.dim_customers)-COUNT(*) AS nonbuyers,
       SUM(purchases) AS orders, SUM(units) AS units, SUM(spend) AS recorded_sales,
       COUNT(CASE WHEN purchases>=2 THEN 1 END) AS repeat_buyers,
       CAST(100.0*COUNT(CASE WHEN purchases>=2 THEN 1 END)/COUNT(*) AS decimal(6,2)) AS repeat_pct,
       CAST(AVG(1.0*purchases) AS decimal(10,2)) AS orders_per_buyer,
       CAST(SUM(spend)/SUM(purchases) AS decimal(19,2)) AS avg_order_value,
       CAST(SUM(spend)/COUNT(*) AS decimal(19,2)) AS spend_per_buyer,
       SUM(missing_amounts) AS missing_amounts, SUM(flagged_lines) AS flagged_lines,
       SUM(incomplete_orders) AS incomplete_orders, COUNT(CASE WHEN incomplete_orders>0 THEN 1 END) AS excluded_buyers
FROM #cb_buyers;

-- 2. One-time versus repeat buyers. Each buyer belongs to exactly one segment.
SELECT CASE WHEN purchases=1 THEN 'One order' ELSE 'Repeat' END AS segment,
       COUNT(*) AS buyers, SUM(purchases) AS orders, SUM(spend) AS recorded_sales,
       CAST(100.0*SUM(spend)/NULLIF(SUM(SUM(spend)) OVER (),0) AS decimal(7,2)) AS sales_pct,
       CAST(SUM(spend)/COUNT(*) AS decimal(19,2)) AS spend_per_buyer,
       CAST(SUM(spend)/SUM(purchases) AS decimal(19,2)) AS avg_order_value
FROM #cb_buyers GROUP BY CASE WHEN purchases=1 THEN 'One order' ELSE 'Repeat' END;

-- 3. Exact purchase frequency and basket size.
SELECT purchases AS orders_per_buyer, COUNT(*) AS buyers, SUM(spend) AS recorded_sales,
       CAST(1.0*SUM(units)/SUM(purchases) AS decimal(12,2)) AS units_per_order
FROM #cb_buyers GROUP BY purchases ORDER BY purchases;

-- 4. Spending quartiles (Q1 lowest). Break equal spend ties by customer key.
;WITH ranked AS (
    SELECT *, NTILE(4) OVER (ORDER BY spend,customer_key) AS quartile FROM #cb_buyers
)
SELECT quartile, COUNT(*) AS buyers, MIN(spend) AS min_spend, MAX(spend) AS max_spend,
       SUM(spend) AS recorded_sales,
       CAST(100.0*SUM(spend)/NULLIF(SUM(SUM(spend)) OVER (),0) AS decimal(7,2)) AS sales_pct,
       CAST(AVG(1.0*purchases) AS decimal(10,2)) AS orders_per_buyer
FROM ranked GROUP BY quartile ORDER BY quartile;

-- 5. Compare markets without losing customers with unknown location.
SELECT country, COUNT(*) AS buyers, SUM(purchases) AS orders, SUM(spend) AS recorded_sales,
       CAST(100.0*COUNT(CASE WHEN purchases>=2 THEN 1 END)/COUNT(*) AS decimal(6,2)) AS repeat_pct,
       CAST(AVG(1.0*purchases) AS decimal(10,2)) AS orders_per_buyer,
       CAST(SUM(spend)/SUM(purchases) AS decimal(19,2)) AS avg_order_value,
       CAST(SUM(spend)/COUNT(*) AS decimal(19,2)) AS spend_per_buyer
FROM #cb_buyers GROUP BY country ORDER BY recorded_sales DESC;

-- Timing sections exclude customers with any incomplete order. Use extract end, not today's date.
DECLARE @as_of date=(SELECT MAX(order_date) FROM #cb_lines);
;WITH sequenced AS (
    SELECT o.customer_key,o.purchase_date,
           ROW_NUMBER() OVER (PARTITION BY o.customer_key ORDER BY o.purchase_date,o.order_number) AS seq
    FROM #cb_orders o JOIN #cb_buyers b ON b.customer_key=o.customer_key
    WHERE b.incomplete_orders=0
)
SELECT b.customer_key,b.first_purchase,b.last_purchase,
       DATEDIFF(day,b.first_purchase,s.purchase_date) AS days_to_second,
       DATEDIFF(day,b.last_purchase,@as_of) AS days_since_last
INTO #cb_timeline FROM #cb_buyers b
LEFT JOIN sequenced s ON s.customer_key=b.customer_key AND s.seq=2
WHERE b.incomplete_orders=0;

-- 6. First-to-second purchase gap, one observation per repeat buyer.
SELECT TOP (1) COUNT(*) OVER () AS repeat_buyers,
       CAST(AVG(1.0*days_to_second) OVER () AS decimal(10,1)) AS mean_days,
       PERCENTILE_CONT(0.5) WITHIN GROUP (ORDER BY days_to_second) OVER () AS median_days,
       COUNT(CASE WHEN days_to_second=0 THEN 1 END) OVER () AS same_day
FROM #cb_timeline WHERE days_to_second IS NOT NULL;

-- 7. Compare first-observed purchase years with a full 90-day follow-up opportunity.
SELECT YEAR(first_purchase) AS first_year, COUNT(*) AS eligible_buyers,
       COUNT(CASE WHEN days_to_second<=90 THEN 1 END) AS repeated_in_90_days,
       CAST(100.0*COUNT(CASE WHEN days_to_second<=90 THEN 1 END)/COUNT(*) AS decimal(6,2)) AS repeat_90d_pct
FROM #cb_timeline WHERE first_purchase<=DATEADD(day,-90,@as_of)
GROUP BY GROUPING SETS ((YEAR(first_purchase)),()) ORDER BY first_year;

-- 8. Recency bands describe observed activity only, not churn.
SELECT @as_of AS as_of_date, COUNT(*) AS dated_buyers,
       COUNT(CASE WHEN days_since_last<=90 THEN 1 END) AS days_0_90,
       COUNT(CASE WHEN days_since_last BETWEEN 91 AND 180 THEN 1 END) AS days_91_180,
       COUNT(CASE WHEN days_since_last>180 THEN 1 END) AS days_181_plus
FROM #cb_timeline;

-- 9. Same-order attachment rates among bike orders. Both add-ons can occur together.
SELECT country, COUNT(*) AS bike_orders, SUM(accessory) AS with_accessories,
       CAST(100.0*SUM(accessory)/COUNT(*) AS decimal(6,2)) AS accessory_pct,
       SUM(clothing) AS with_clothing, CAST(100.0*SUM(clothing)/COUNT(*) AS decimal(6,2)) AS clothing_pct
FROM #cb_orders WHERE bike=1
GROUP BY GROUPING SETS ((country),()) ORDER BY bike_orders DESC;

-- 10. Sensitivity check: exclude entire orders with any flagged line, without rewriting sales.
SELECT COUNT(*) AS unflagged_orders, SUM(spend) AS recorded_sales,
       CAST(SUM(spend)/COUNT(*) AS decimal(19,2)) AS avg_order_value
FROM #cb_orders WHERE flagged_lines=0;

-- 11. Compare countries within the same entry year and follow-up window.
-- The final year can be partial. Only buyers with 90 days of observation qualify.
SELECT YEAR(t.first_purchase) AS first_year,b.country,COUNT(*) AS eligible_buyers,
       COUNT(CASE WHEN t.days_to_second<=90 THEN 1 END) AS repeat_buyers,
       CAST(100.0*COUNT(CASE WHEN t.days_to_second<=90 THEN 1 END)/COUNT(*) AS decimal(6,2)) AS repeat_90d_pct
FROM #cb_timeline t JOIN #cb_buyers b ON b.customer_key=t.customer_key
WHERE t.first_purchase<=DATEADD(day,-90,@as_of)
GROUP BY YEAR(t.first_purchase),b.country ORDER BY first_year,eligible_buyers DESC;

DROP TABLE #cb_lines, #cb_orders, #cb_buyers, #cb_timeline;
SET NOCOUNT OFF;
