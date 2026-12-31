-- Create missing Bronze tables without replacing existing data.
USE [DataWarehouse];
GO

IF DB_NAME() <> N'DataWarehouse' OR SCHEMA_ID(N'bronze') IS NULL
    THROW 50001, 'Check the DataWarehouse database and bronze schema.', 1;

IF OBJECT_ID(N'bronze.crm_cust_info', N'U') IS NULL
BEGIN
    CREATE TABLE bronze.crm_cust_info (
        cst_id              INT NULL,
        cst_key             NVARCHAR(50) NULL,
        cst_firstname       NVARCHAR(50) NULL,
        cst_lastname        NVARCHAR(50) NULL,
        cst_marital_status  NVARCHAR(50) NULL,
        cst_gndr            NVARCHAR(50) NULL,
        cst_create_date     DATE NULL
    );
END;

IF OBJECT_ID(N'bronze.crm_prd_info', N'U') IS NULL
BEGIN
    CREATE TABLE bronze.crm_prd_info (
        prd_id       INT NULL,
        prd_key      NVARCHAR(50) NULL,
        prd_nm       NVARCHAR(50) NULL,
        prd_cost     INT NULL,
        prd_line     NVARCHAR(50) NULL,
        prd_start_dt DATETIME NULL,
        prd_end_dt   DATETIME NULL
    );
END;

IF OBJECT_ID(N'bronze.crm_sales_details', N'U') IS NULL
BEGIN
    CREATE TABLE bronze.crm_sales_details (
        sls_ord_num  NVARCHAR(50) NULL,
        sls_prd_key  NVARCHAR(50) NULL,
        sls_cust_id  INT NULL,
        sls_order_dt INT NULL,
        sls_ship_dt  INT NULL,
        sls_due_dt   INT NULL,
        sls_sales    INT NULL,
        sls_quantity INT NULL,
        sls_price    INT NULL
    );
END;

IF OBJECT_ID(N'bronze.erp_loc_a101', N'U') IS NULL
BEGIN
    CREATE TABLE bronze.erp_loc_a101 (
        cid    NVARCHAR(50) NULL,
        cntry  NVARCHAR(50) NULL
    );
END;

IF OBJECT_ID(N'bronze.erp_cust_az12', N'U') IS NULL
BEGIN
    CREATE TABLE bronze.erp_cust_az12 (
        cid    NVARCHAR(50) NULL,
        bdate  DATE NULL,
        gen    NVARCHAR(50) NULL
    );
END;

IF OBJECT_ID(N'bronze.erp_px_cat_g1v2', N'U') IS NULL
BEGIN
    CREATE TABLE bronze.erp_px_cat_g1v2 (
        id           NVARCHAR(50) NULL,
        cat          NVARCHAR(50) NULL,
        subcat       NVARCHAR(50) NULL,
        maintenance  NVARCHAR(50) NULL
    );
END;

SELECT SCHEMA_NAME(t.schema_id) AS schema_name,
       t.name AS table_name, COUNT(*) AS column_count
FROM sys.tables AS t
JOIN sys.columns AS c ON c.object_id = t.object_id
WHERE t.schema_id = SCHEMA_ID(N'bronze')
GROUP BY t.schema_id, t.name
ORDER BY t.name;
GO
