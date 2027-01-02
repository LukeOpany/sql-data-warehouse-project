-- Only for the six reference files documented in README.md.
USE DataWarehouse;
GO
SET NOCOUNT ON;
DECLARE @metrics TABLE (metric varchar(40), expected decimal(24,4), actual decimal(24,4));
INSERT @metrics
SELECT 'Customers', 18484, COUNT_BIG(*) FROM gold.dim_customers
UNION ALL SELECT 'Products', 295, COUNT_BIG(*) FROM gold.dim_products
UNION ALL SELECT 'Sales lines', 60398, COUNT_BIG(*) FROM gold.fact_sales
UNION ALL SELECT 'Orders', 27659, COUNT_BIG(DISTINCT order_number) FROM gold.fact_sales
UNION ALL SELECT 'Recorded sales', 29355502, SUM(sales_amount) FROM gold.fact_sales
UNION ALL SELECT 'Undated lines', 19, COUNT_BIG(*) FROM gold.fact_sales WHERE order_date IS NULL
UNION ALL SELECT 'Missing amounts', 8, COUNT_BIG(*) FROM gold.fact_sales WHERE sales_amount IS NULL;

SELECT metric, expected, actual FROM @metrics WHERE actual IS NULL OR expected <> actual;
IF @@ROWCOUNT > 0
    THROW 50500, 'Gold differs from the published sample. Check the input hashes and transformations.', 1;
GO
