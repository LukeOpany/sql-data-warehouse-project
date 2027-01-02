-- Run the full script in one session after Gold validation.
-- Product = one current product number (including size/colour variants).
-- All-period results retain undated lines. Only temporary tables are written.
USE DataWarehouse;
GO
SET NOCOUNT ON;
DROP TABLE IF EXISTS #pp_lines, #pp_products, #pp_rank, #pp_curve;

SELECT f.product_key, f.order_number, f.order_date, f.customer_key, c.country,
       f.quantity, f.sales_amount,
       CASE WHEN f.quantity IS NULL OR f.quantity<=0 OR f.price IS NULL OR f.price<=0
                  OR f.sales_amount IS NULL OR f.sales_amount<=0 OR f.sales_amount<>f.quantity*f.price
            THEN 1 ELSE 0 END AS flagged
INTO #pp_lines FROM gold.fact_sales f
LEFT JOIN gold.dim_customers c ON c.customer_key=f.customer_key;

-- Aggregate before joining the catalogue so an unsold product has zero lines.
;WITH sold AS (
    SELECT product_key, COUNT_BIG(*) AS sales_lines, COUNT(DISTINCT order_number) AS orders,
           COUNT(DISTINCT customer_key) AS buyers, SUM(CAST(quantity AS bigint)) AS units,
           CAST(SUM(sales_amount) AS decimal(28,4)) AS revenue,
           COUNT(*)-COUNT(sales_amount) AS missing_amounts, SUM(flagged) AS flagged_lines,
           COUNT(*)-COUNT(order_date) AS undated_lines,
           MIN(order_date) AS first_sale, MAX(order_date) AS last_sale
    FROM #pp_lines GROUP BY product_key
)
SELECT p.product_key,p.product_number,p.product_name,p.category,p.subcategory,p.category_id,p.cost,
       COALESCE(s.sales_lines,0) AS sales_lines, COALESCE(s.orders,0) AS orders,
       COALESCE(s.buyers,0) AS buyers, COALESCE(s.units,0) AS units,
       CASE WHEN s.sales_lines IS NULL THEN 0 ELSE s.revenue END AS revenue,
       s.first_sale,s.last_sale,COALESCE(s.missing_amounts,0) AS missing_amounts,
       COALESCE(s.flagged_lines,0) AS flagged_lines,COALESCE(s.undated_lines,0) AS undated_lines
INTO #pp_products FROM gold.dim_products p LEFT JOIN sold s ON s.product_key=p.product_key;

IF NOT EXISTS (SELECT 1 FROM #pp_lines)
   OR EXISTS (SELECT product_number FROM #pp_products GROUP BY product_number HAVING COUNT(*)>1)
   OR EXISTS (SELECT product_key FROM #pp_products GROUP BY product_key HAVING COUNT(*)>1)
   OR EXISTS (
       SELECT COUNT_BIG(*),SUM(CAST(quantity AS bigint)),SUM(sales_amount),COUNT(*)-COUNT(sales_amount)
       FROM gold.fact_sales
       EXCEPT SELECT SUM(sales_lines),SUM(units),SUM(revenue),SUM(missing_amounts) FROM #pp_products
   )
    THROW 50420, 'Check Gold keys and product reconciliation before interpreting the results.', 1;

DECLARE @total decimal(28,4)=(SELECT SUM(revenue) FROM #pp_products);
SELECT *, RANK() OVER (ORDER BY revenue DESC) AS revenue_rank,
       RANK() OVER (ORDER BY units DESC) AS volume_rank,
       RANK() OVER (PARTITION BY category ORDER BY revenue DESC) AS category_rank,
       ROW_NUMBER() OVER (ORDER BY revenue DESC,product_number) AS position_no,
       CAST(100.0*revenue/NULLIF(@total,0) AS decimal(10,3)) AS revenue_pct
INTO #pp_rank FROM #pp_products WHERE sales_lines>0;

-- 1. Catalogue coverage, revenue and quality baseline.
SELECT COUNT(*) AS catalogue, COUNT(CASE WHEN sales_lines>0 THEN 1 END) AS sold,
       COUNT(CASE WHEN sales_lines=0 THEN 1 END) AS unsold,
       SUM(sales_lines) AS sales_lines,SUM(units) AS units,SUM(revenue) AS recorded_sales,
       SUM(missing_amounts) AS missing_amounts,SUM(flagged_lines) AS exceptions,SUM(undated_lines) AS undated
FROM #pp_products;

-- 2. Compare portfolio breadth, sales penetration and revenue by category.
SELECT category,COUNT(*) AS catalogue,COUNT(CASE WHEN sales_lines>0 THEN 1 END) AS sold,
       COUNT(CASE WHEN sales_lines=0 THEN 1 END) AS unsold,
       CAST(100.0*COUNT(CASE WHEN sales_lines>0 THEN 1 END)/COUNT(*) AS decimal(6,2)) AS sold_pct,
       SUM(units) AS units,SUM(revenue) AS revenue,
       CAST(100.0*SUM(revenue)/NULLIF(@total,0) AS decimal(10,2)) AS revenue_pct
FROM #pp_products GROUP BY category ORDER BY revenue DESC,category;

-- 3. Revenue leaders. Rank includes ties; price proxy uses only unflagged lines in query 12.
SELECT revenue_rank,product_number,product_name,units,orders,buyers,revenue,revenue_pct,flagged_lines
FROM #pp_rank WHERE revenue_rank<=10 ORDER BY revenue_rank,product_number;

-- 4. Unit leaders and their revenue ranks.
SELECT volume_rank,product_number,product_name,units,buyers,revenue,revenue_rank,flagged_lines
FROM #pp_rank WHERE volume_rank<=10 ORDER BY volume_rank,product_number;

-- 5. Top three by recorded sales within each selling category.
SELECT category,category_rank,product_number,product_name,units,revenue
FROM #pp_rank WHERE category_rank<=3 ORDER BY category,category_rank,product_number;

-- 6. Subcategory contribution, retaining groups with no orders.
SELECT category,subcategory,COUNT(*) AS catalogue,COUNT(CASE WHEN sales_lines>0 THEN 1 END) AS sold,
       SUM(units) AS units,SUM(revenue) AS revenue
FROM #pp_products GROUP BY category,subcategory ORDER BY revenue DESC,category,subcategory;

-- 7. Concentration. Exact top-N ties are resolved by product number.
SELECT position_no, SUM(revenue) OVER (ORDER BY position_no ROWS UNBOUNDED PRECEDING) AS running_sales
INTO #pp_curve FROM #pp_rank;
SELECT position_no AS products, running_sales,
       CAST(100.0*running_sales/NULLIF(@total,0) AS decimal(10,2)) AS cumulative_pct
FROM #pp_curve WHERE position_no IN (1,5,10,20)
   OR position_no=(SELECT MIN(position_no) FROM #pp_curve WHERE running_sales>=0.8*@total)
ORDER BY position_no;

-- 8. Lowest positive sales among sold products. Dates show observed activity, not availability.
SELECT TOP (10) product_number,product_name,category,units,orders,revenue,first_sale,last_sale,flagged_lines
FROM #pp_rank WHERE revenue>0 ORDER BY revenue,product_number;

-- 9. Products with no sales lines. Keep unmatched ERP category codes visible.
SELECT category,subcategory,category_id,product_number,product_name,cost
FROM #pp_products WHERE sales_lines=0 ORDER BY category,subcategory,product_number;

-- 10. Highest-revenue product in each customer country, including ties and unknown country.
;WITH markets AS (
    SELECT country,product_key,SUM(sales_amount) AS revenue,SUM(quantity) AS units,
           RANK() OVER (PARTITION BY country ORDER BY SUM(sales_amount) DESC) AS market_rank
    FROM #pp_lines GROUP BY country,product_key
)
SELECT m.country,p.product_number,p.product_name,m.units,m.revenue
FROM markets m JOIN #pp_products p ON p.product_key=m.product_key
WHERE m.market_rank=1 ORDER BY m.revenue DESC,p.product_number;

-- 11. Monthly leaders, excluding partial boundary months and undated lines.
;WITH months AS (
    SELECT DATEFROMPARTS(YEAR(order_date),MONTH(order_date),1) AS month_start,product_key,sales_amount
    FROM #pp_lines WHERE order_date IS NOT NULL
), leaders AS (
    SELECT month_start,product_key,SUM(sales_amount) AS revenue,
           RANK() OVER (PARTITION BY month_start ORDER BY SUM(sales_amount) DESC) AS monthly_rank
    FROM months GROUP BY month_start,product_key
)
SELECT l.month_start,p.product_number,p.product_name,l.revenue
FROM leaders l JOIN #pp_products p ON p.product_key=l.product_key
WHERE l.monthly_rank=1 AND l.month_start>=(SELECT MIN(order_date) FROM #pp_lines)
  AND EOMONTH(l.month_start)<=(SELECT MAX(order_date) FROM #pp_lines)
ORDER BY l.month_start,p.product_number;

-- 12. Sensitivity: compare rankings after excluding financially flagged lines.
;WITH clean AS (
    SELECT product_key,SUM(sales_amount) AS clean_sales,
           CAST(SUM(sales_amount)/NULLIF(SUM(CAST(quantity AS bigint)),0) AS decimal(19,2)) AS sales_per_unit,
           RANK() OVER (ORDER BY SUM(sales_amount) DESC) AS clean_rank,
           RANK() OVER (ORDER BY SUM(quantity) DESC) AS clean_volume_rank
    FROM #pp_lines WHERE flagged=0 GROUP BY product_key
)
SELECT r.product_number,r.product_name,r.flagged_lines,r.revenue_rank,c.clean_rank,
       r.volume_rank,c.clean_volume_rank,r.revenue,c.clean_sales,c.sales_per_unit
FROM #pp_rank r LEFT JOIN clean c ON c.product_key=r.product_key
WHERE r.flagged_lines>0 OR r.revenue_rank<=10 OR r.volume_rank<=10 OR c.clean_rank<=10 OR c.clean_volume_rank<=10
ORDER BY r.revenue_rank,r.product_number;

DROP TABLE #pp_lines, #pp_products, #pp_rank, #pp_curve;
SET NOCOUNT OFF;
