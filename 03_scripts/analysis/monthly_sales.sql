-- Run together after Gold validation. Only session-local tables are written.
USE DataWarehouse;
GO
SET NOCOUNT ON;
DROP TABLE IF EXISTS #sales_base, #monthly;
SELECT f.order_date, DATEFROMPARTS(YEAR(f.order_date), MONTH(f.order_date), 1) AS order_month,
       COALESCE(p.category,'n/a') AS category, COALESCE(c.country,'n/a') AS country,
       f.order_number, f.customer_key, f.quantity, f.sales_amount,
       CASE WHEN f.quantity IS NULL OR f.quantity<=0 OR f.price IS NULL OR f.price<=0
                  OR f.sales_amount IS NULL OR f.sales_amount<=0 OR f.sales_amount<>f.quantity*f.price
            THEN 1 ELSE 0 END AS financial_exception
INTO #sales_base
FROM gold.fact_sales f
LEFT JOIN gold.dim_customers c ON c.customer_key=f.customer_key
LEFT JOIN gold.dim_products p ON p.product_key=f.product_key;

-- 1. Confirm the reporting population and isolate undated lines.
IF EXISTS (
    SELECT COUNT_BIG(*),COUNT_BIG(sales_amount),SUM(sales_amount) FROM gold.fact_sales
    EXCEPT SELECT COUNT_BIG(*),COUNT_BIG(sales_amount),SUM(sales_amount) FROM #sales_base
)
    THROW 50400, 'Gold joins changed sales coverage. Run quality_checks_gold.sql.', 1;

SELECT CASE WHEN order_date IS NULL THEN 'Undated' ELSE 'Dated' END AS coverage,
       MIN(order_date) AS first_order, MAX(order_date) AS last_order,
       COUNT(*) AS sales_lines, COUNT(DISTINCT order_number) AS orders,
       SUM(quantity) AS units, SUM(sales_amount) AS recorded_sales,
       COUNT(*)-COUNT(sales_amount) AS missing_amounts, SUM(financial_exception) AS flagged_lines
FROM #sales_base GROUP BY CASE WHEN order_date IS NULL THEN 'Undated' ELSE 'Dated' END;

-- 2. Monthly trend. Count distinct orders and customers directly at this grain.
SELECT order_month, COUNT(DISTINCT order_date) AS observed_days, DAY(EOMONTH(order_month)) AS calendar_days,
       COUNT(DISTINCT order_number) AS orders, COUNT(DISTINCT customer_key) AS customers,
       SUM(quantity) AS units, SUM(sales_amount) AS recorded_sales,
       COUNT(*)-COUNT(sales_amount) AS missing_amounts, SUM(financial_exception) AS flagged_lines
FROM #sales_base WHERE order_month IS NOT NULL
GROUP BY order_month ORDER BY order_month;

-- 3. Observed combinations only. Compare with the preceding calendar month, never skip gaps.
SELECT order_month, category, country, COUNT(*) AS sales_lines,
       COUNT(DISTINCT order_number) AS orders, COUNT(DISTINCT customer_key) AS customers,
       SUM(quantity) AS units, SUM(sales_amount) AS recorded_sales,
       COUNT(*)-COUNT(sales_amount) AS missing_amounts, SUM(financial_exception) AS flagged_lines
INTO #monthly FROM #sales_base WHERE order_month IS NOT NULL
GROUP BY order_month, category, country;

DECLARE @first date=(SELECT MIN(order_date) FROM #sales_base),
        @last date=(SELECT MAX(order_date) FROM #sales_base);
SELECT m.*, prev.recorded_sales AS prior_month_sales,
       CASE WHEN prev.order_month>=@first AND EOMONTH(m.order_month)<=@last
                 AND m.missing_amounts=0 AND prev.missing_amounts=0
            THEN CAST(100.0*(CAST(m.recorded_sales AS decimal(28,4))/
                 NULLIF(CAST(prev.recorded_sales AS decimal(28,4)),0)-1) AS decimal(19,2)) END AS change_pct
FROM #monthly m LEFT JOIN #monthly prev
    ON prev.order_month=DATEADD(month,-1,m.order_month)
   AND prev.category=m.category AND prev.country=m.country
ORDER BY m.order_month,m.category,m.recorded_sales DESC,m.country;

-- 4. Category and country totals over dated lines. Components has no recorded sales.
SELECT category,country,SUM(sales_lines) AS sales_lines,SUM(units) AS units,
       SUM(recorded_sales) AS recorded_sales,SUM(missing_amounts) AS missing_amounts
FROM #monthly GROUP BY GROUPING SETS ((category,country),(category),(country),())
ORDER BY category,country;

-- 5. Monthly subtotals. Recount orders and customers to avoid counting across categories twice.
SELECT order_month, CASE WHEN GROUPING(category)=0 THEN 'Category' ELSE 'Country' END AS breakdown,
       COALESCE(category,country) AS segment, SUM(sales_amount) AS recorded_sales,
       COUNT(DISTINCT order_number) AS orders, COUNT(DISTINCT customer_key) AS customers,
       COUNT(*)-COUNT(sales_amount) AS missing_amounts
FROM #sales_base WHERE order_month IS NOT NULL
GROUP BY GROUPING SETS ((order_month,category),(order_month,country))
ORDER BY order_month,breakdown,recorded_sales DESC;

DROP TABLE #monthly, #sales_base;
SET NOCOUNT OFF;
