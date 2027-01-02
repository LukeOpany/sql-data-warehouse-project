-- Run together after Gold validation. Only session-local objects are written.
USE DataWarehouse;
GO
SET NOCOUNT ON;
DROP TABLE IF EXISTS #st_lines, #st_months, #st_years, #st_changes;
SELECT f.order_date, DATEFROMPARTS(YEAR(f.order_date),MONTH(f.order_date),1) AS m,
       f.order_number,f.customer_key,f.quantity,f.sales_amount,p.category,c.country,
       CASE WHEN f.sales_amount IS NULL OR f.sales_amount<=0 OR f.quantity IS NULL OR f.quantity<=0
              OR f.price IS NULL OR f.price<=0 OR f.sales_amount<>f.quantity*f.price
            THEN 1 ELSE 0 END AS flagged
INTO #st_lines FROM gold.fact_sales f
LEFT JOIN gold.dim_products p ON p.product_key=f.product_key
LEFT JOIN gold.dim_customers c ON c.customer_key=f.customer_key;

DECLARE @first date=(SELECT MIN(order_date) FROM #st_lines),
        @last date=(SELECT MAX(order_date) FROM #st_lines);
IF @first IS NULL OR EXISTS (
    SELECT COUNT_BIG(*),COUNT_BIG(sales_amount),SUM(sales_amount) FROM gold.fact_sales
    EXCEPT SELECT COUNT_BIG(*),COUNT_BIG(sales_amount),SUM(sales_amount) FROM #st_lines
)
    THROW 50430, 'Check dated records and Gold join coverage.', 1;

-- 1. Distinguish partial boundaries and undated revenue from the comparison window.
SELECT CASE WHEN m IS NULL THEN 'Undated' WHEN m<@first OR EOMONTH(m)>@last THEN 'Boundary'
            ELSE 'Interior' END AS coverage,
       MIN(order_date) AS first_date,MAX(order_date) AS last_date,COUNT(*) AS lines,
       SUM(sales_amount) AS revenue,COUNT(*)-COUNT(sales_amount) AS missing,SUM(flagged) AS flagged
FROM #st_lines GROUP BY CASE WHEN m IS NULL THEN 'Undated' WHEN m<@first OR EOMONTH(m)>@last
                            THEN 'Boundary' ELSE 'Interior' END;

-- Calendar spine: preserve missing months as gaps rather than pretending sales were zero.
;WITH calendar AS (
    SELECT DATEFROMPARTS(YEAR(@first),MONTH(@first),1) AS m
    UNION ALL SELECT DATEADD(month,1,m) FROM calendar WHERE EOMONTH(m)<@last
)
SELECT d.m, COUNT(DISTINCT l.order_date) AS observed_days,COUNT(DISTINCT order_number) AS orders,
       COUNT(DISTINCT customer_key) AS buyers,SUM(quantity) AS units,
       CAST(SUM(sales_amount) AS decimal(24,4)) AS revenue,
       COUNT(l.order_date)-COUNT(sales_amount) AS missing, SUM(flagged) AS flagged,
       CAST(SUM(sales_amount)/NULLIF(COUNT(DISTINCT order_number),0) AS decimal(19,4)) AS aov
INTO #st_months FROM calendar d LEFT JOIN #st_lines l ON d.m=l.m
WHERE d.m>=@first AND EOMONTH(d.m)<=@last GROUP BY d.m OPTION (MAXRECURSION 0);

-- 2. Month-over-month and year-over-year comparisons. Suppress rates involving NULL amounts.
SELECT *, LAG(revenue) OVER (ORDER BY m) AS prior_month,
       LAG(revenue,12) OVER (ORDER BY m) AS prior_year,
       LAG(missing) OVER (ORDER BY m) AS prior_missing,
       LAG(missing,12) OVER (ORDER BY m) AS year_missing
INTO #st_changes FROM #st_months;
SELECT m,observed_days,orders,buyers,units,revenue,aov,missing,flagged,
       CASE WHEN missing+prior_missing=0 THEN CAST(100.0*(revenue-prior_month)/NULLIF(prior_month,0) AS decimal(12,2)) END AS mom_pct,
       CASE WHEN missing+year_missing=0 THEN CAST(100.0*(revenue-prior_year)/NULLIF(prior_year,0) AS decimal(12,2)) END AS yoy_pct
FROM #st_changes ORDER BY m;

-- 3. Cumulative and year-to-date recorded revenue, starting at the first interior month.
SELECT m,SUM(revenue) OVER (ORDER BY m ROWS UNBOUNDED PRECEDING) AS cumulative,
       SUM(revenue) OVER (PARTITION BY YEAR(m) ORDER BY m ROWS UNBOUNDED PRECEDING) AS ytd,
       SUM(missing) OVER (PARTITION BY YEAR(m) ORDER BY m ROWS UNBOUNDED PRECEDING) AS ytd_missing
FROM #st_months ORDER BY m;

-- 4. Trailing windows require observations in every month. Flag missing amounts separately.
SELECT m,
       CASE WHEN COUNT(revenue) OVER (ORDER BY m ROWS 2 PRECEDING)=3
            THEN CAST(AVG(revenue) OVER (ORDER BY m ROWS 2 PRECEDING) AS decimal(19,2)) END AS avg_3m,
       SUM(missing) OVER (ORDER BY m ROWS 2 PRECEDING) AS missing_3m,
       CASE WHEN COUNT(revenue) OVER (ORDER BY m ROWS 11 PRECEDING)=12
            THEN SUM(revenue) OVER (ORDER BY m ROWS 11 PRECEDING) END AS total_12m,
       SUM(missing) OVER (ORDER BY m ROWS 11 PRECEDING) AS missing_12m
FROM #st_months ORDER BY m;

-- 5. Calendar quarters with three observed months. Compare adjacent quarters only.
;WITH q AS (
    SELECT DATEFROMPARTS(YEAR(m),3*DATEPART(quarter,m)-2,1) AS q_start,
           CAST(SUM(revenue) AS decimal(24,4)) AS revenue,SUM(missing) AS missing
    FROM #st_months GROUP BY DATEFROMPARTS(YEAR(m),3*DATEPART(quarter,m)-2,1)
    HAVING COUNT(revenue)=3
)
SELECT a.q_start,a.revenue,a.missing,
       CASE WHEN a.missing+b.missing=0 THEN CAST(100.0*(a.revenue-b.revenue)/NULLIF(b.revenue,0) AS decimal(12,2)) END AS qoq_pct
FROM q a LEFT JOIN q b ON b.q_start=DATEADD(quarter,-1,a.q_start) ORDER BY a.q_start;

-- 6. Full calendar years. Count distinct buyers and orders at annual grain.
SELECT YEAR(l.m) AS yr,COUNT(DISTINCT l.order_number) AS orders,COUNT(DISTINCT l.customer_key) AS buyers,
       SUM(l.quantity) AS units,CAST(SUM(l.sales_amount) AS decimal(24,4)) AS revenue,
       CAST(SUM(l.sales_amount)/NULLIF(COUNT(DISTINCT l.order_number),0) AS decimal(19,6)) AS aov,
       COUNT(*)-COUNT(l.sales_amount) AS missing,SUM(l.flagged) AS flagged
INTO #st_years FROM #st_lines l JOIN #st_months d ON d.m=l.m
GROUP BY YEAR(l.m) HAVING COUNT(DISTINCT l.m)=12;
SELECT a.*,CAST(100.0*(a.revenue-b.revenue)/NULLIF(b.revenue,0) AS decimal(12,2)) AS recorded_yoy_pct,
       CAST(100.0*(a.orders-b.orders)/NULLIF(b.orders,0) AS decimal(12,2)) AS order_growth_pct,
       CAST(100.0*(a.aov-b.aov)/NULLIF(b.aov,0) AS decimal(12,2)) AS aov_growth_pct
FROM #st_years a LEFT JOIN #st_years b ON b.yr=a.yr-1 ORDER BY a.yr;

-- 7. Bridge recorded revenue changes using last year's AOV, then this year's order count.
SELECT a.yr,a.revenue-b.revenue AS change,
       ROUND((a.orders-b.orders)*b.aov,2) AS order_effect,
       ROUND(a.orders*(a.aov-b.aov),2) AS aov_effect
FROM #st_years a JOIN #st_years b ON b.yr=a.yr-1 ORDER BY a.yr;

-- 8. Seasonality screen: 100 = that year's average month. Equal weight per year.
;WITH idx AS (
    SELECT d.m,d.missing,1200.0*d.revenue/NULLIF(y.revenue,0) AS monthly_index
    FROM #st_months d JOIN #st_years y ON y.yr=YEAR(d.m)
)
SELECT MONTH(m) AS month_no,COUNT(monthly_index) AS years_observed,
       CAST(AVG(monthly_index) AS decimal(10,2)) AS mean_index,
       CAST(MIN(monthly_index) AS decimal(10,2)) AS low_index,
       CAST(MAX(monthly_index) AS decimal(10,2)) AS high_index,SUM(missing) AS missing
FROM idx GROUP BY MONTH(m) ORDER BY month_no;

-- 9. Category and country contributions. Each breakdown reconciles independently.
;WITH segments AS (
    SELECT y.yr,v.dimension_name,v.segment,CAST(SUM(l.sales_amount) AS decimal(24,4)) AS revenue,
           COUNT(*)-COUNT(l.sales_amount) AS missing
    FROM #st_lines l JOIN #st_years y ON y.yr=YEAR(l.m)
    CROSS APPLY (VALUES ('Category',l.category),('Country',l.country)) v(dimension_name,segment)
    GROUP BY y.yr,v.dimension_name,v.segment
)
SELECT a.yr,a.dimension_name,a.segment,a.revenue,a.missing,
       CAST(100.0*a.revenue/NULLIF(y.revenue,0) AS decimal(10,2)) AS share_pct,
       a.revenue-b.revenue AS change_vs_prior_year
FROM segments a JOIN #st_years y ON y.yr=a.yr
LEFT JOIN segments b ON b.yr=a.yr-1 AND b.dimension_name=a.dimension_name AND b.segment=a.segment
ORDER BY a.yr,a.dimension_name,a.revenue DESC;

-- 10. Monthly peaks and troughs for each full year, retaining ties.
;WITH ranks AS (
    SELECT d.m,d.revenue,d.missing,RANK() OVER (PARTITION BY y.yr ORDER BY d.revenue DESC) AS peak,
           RANK() OVER (PARTITION BY y.yr ORDER BY d.revenue) AS trough
    FROM #st_months d JOIN #st_years y ON y.yr=YEAR(d.m) WHERE d.revenue IS NOT NULL
)
SELECT m,revenue,missing,peak,trough FROM ranks WHERE peak=1 OR trough=1 ORDER BY m;

-- 11. Sensitivity: exclude flagged lines and re-evaluate annual growth.
;WITH clean AS (
    SELECT y.yr,CAST(SUM(l.sales_amount) AS decimal(24,4)) AS revenue
    FROM #st_lines l JOIN #st_years y ON y.yr=YEAR(l.m)
    WHERE l.flagged=0 GROUP BY y.yr
)
SELECT a.yr,a.revenue AS unflagged_sales,
       CAST(100.0*(a.revenue-b.revenue)/NULLIF(b.revenue,0) AS decimal(12,2)) AS unflagged_yoy_pct
FROM clean a LEFT JOIN clean b ON b.yr=a.yr-1 ORDER BY a.yr;

-- 12. Separate orders containing a bike from other orders to explain the AOV change.
-- Keep the entire dated basket together, including accessories and clothing.
;WITH baskets AS (
    SELECT y.yr,l.order_number, MAX(CASE WHEN l.category='Bikes' THEN 1 ELSE 0 END) AS has_bike,
           SUM(l.sales_amount) AS basket_sales,COUNT(*)-COUNT(l.sales_amount) AS missing
    FROM #st_lines l JOIN #st_years y ON y.yr=YEAR(l.m)
    GROUP BY y.yr,l.order_number
)
SELECT yr,has_bike,COUNT(*) AS orders,
       CAST(100.0*COUNT(*)/SUM(COUNT(*)) OVER (PARTITION BY yr) AS decimal(6,2)) AS order_share_pct,
       SUM(basket_sales) AS revenue,CAST(SUM(basket_sales)/COUNT(*) AS decimal(19,2)) AS aov,
       SUM(missing) AS missing
FROM baskets GROUP BY yr,has_bike ORDER BY yr,has_bike DESC;

DROP TABLE #st_lines, #st_months, #st_years, #st_changes;
SET NOCOUNT OFF;
