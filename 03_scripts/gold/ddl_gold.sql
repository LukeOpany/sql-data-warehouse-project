-- Install all three reporting views together. No Silver data is modified.
-- Keys reuse CRM identifiers in this latest-snapshot model. A new product
-- version can change product_key; product_number identifies the product across versions.
USE [DataWarehouse];
GO
SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
SET XACT_ABORT ON;

IF DB_NAME() <> N'DataWarehouse' OR SCHEMA_ID(N'gold') IS NULL OR @@TRANCOUNT <> 0
    THROW 50300, 'Run in DataWarehouse with the gold schema and no open transaction.', 1;

BEGIN TRY
    BEGIN TRANSACTION;

    -- Each view definition needs its own batch. Keep all three in one transaction.
    -- One row per CRM customer. ERP supplies missing gender and location data.
    EXEC sys.sp_executesql N'
    CREATE OR ALTER VIEW gold.dim_customers AS
    SELECT
        c.cst_id AS customer_key,
        c.cst_id AS customer_id,
        c.cst_key AS customer_number,
        c.cst_firstname AS first_name,
        c.cst_lastname AS last_name,
        COALESCE(l.cntry, ''n/a'') AS country,
        c.cst_marital_status AS marital_status,
        COALESCE(NULLIF(c.cst_gndr, ''n/a''), a.gen, ''n/a'') AS gender,
        a.bdate AS birthdate,
        c.cst_create_date AS create_date
    FROM silver.crm_cust_info AS c
    LEFT JOIN silver.erp_cust_az12 AS a ON a.cid = c.cst_key
    LEFT JOIN silver.erp_loc_a101 AS l ON l.cid = c.cst_key;';

    -- One open version per product number. Keep unmatched CO_PE and unknown costs.
    EXEC sys.sp_executesql N'
    CREATE OR ALTER VIEW gold.dim_products AS
    SELECT
        p.prd_id AS product_key,
        p.prd_id AS product_id,
        p.prd_key AS product_number,
        p.prd_nm AS product_name,
        p.cat_id AS category_id,
        COALESCE(e.cat, ''n/a'') AS category,
        COALESCE(e.subcat, ''n/a'') AS subcategory,
        COALESCE(e.maintenance, ''n/a'') AS maintenance,
        p.prd_cost AS cost,
        p.prd_line AS product_line,
        p.prd_start_dt AS start_date
    FROM silver.crm_prd_info AS p
    LEFT JOIN silver.erp_px_cat_g1v2 AS e ON e.id = p.cat_id
    WHERE p.prd_end_dt IS NULL;';

    -- One row per Silver sales line. No historical date filter or amount imputation.
    -- A missing dimension match leaves a NULL key for integrity checks.
    EXEC sys.sp_executesql N'
    CREATE OR ALTER VIEW gold.fact_sales AS
    SELECT
        s.sls_ord_num AS order_number,
        p.product_key,
        c.customer_key,
        s.sls_order_dt AS order_date,
        s.sls_ship_dt AS shipping_date,
        s.sls_due_dt AS due_date,
        s.sls_sales AS sales_amount,
        s.sls_quantity AS quantity,
        s.sls_price AS price
    FROM silver.crm_sales_details AS s
    LEFT JOIN gold.dim_products AS p ON p.product_number = s.sls_prd_key
    LEFT JOIN gold.dim_customers AS c ON c.customer_id = s.sls_cust_id;';

    COMMIT TRANSACTION;
END TRY
BEGIN CATCH
    IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
    THROW;
END CATCH;
GO

SELECT (SELECT COUNT_BIG(*) FROM gold.dim_customers) AS customers,
       (SELECT COUNT_BIG(*) FROM gold.dim_products) AS products,
       COUNT_BIG(*) AS sales_lines, COUNT_BIG(DISTINCT order_number) AS orders,
       SUM(sales_amount) AS recorded_sales,
       COUNT_BIG(*) - COUNT_BIG(sales_amount) AS missing_amounts,
       COUNT_BIG(*) - COUNT_BIG(order_date) AS undated_lines,
       COUNT_BIG(CASE WHEN product_key IS NULL OR customer_key IS NULL THEN 1 END) AS unmatched_lines
FROM gold.fact_sales;
GO
