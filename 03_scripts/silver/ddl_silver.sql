-- Create missing Silver tables only. Use a separate migration for existing tables.
USE [DataWarehouse];
GO

IF DB_NAME() <> N'DataWarehouse' OR SCHEMA_ID(N'silver') IS NULL
    THROW 50001, 'Check the DataWarehouse database and silver schema.', 1;

SET XACT_ABORT ON;
BEGIN TRANSACTION;

IF OBJECT_ID(N'silver.crm_cust_info', N'U') IS NULL
BEGIN
    CREATE TABLE silver.crm_cust_info (
        cst_id             INT NOT NULL PRIMARY KEY,
        cst_key            NVARCHAR(50) NOT NULL UNIQUE,
        cst_firstname      NVARCHAR(50) NULL,
        cst_lastname       NVARCHAR(50) NULL,
        cst_marital_status NVARCHAR(50) NOT NULL,
        cst_gndr           NVARCHAR(50) NOT NULL,
        cst_create_date    DATE NULL,
        dwh_create_date    DATETIME2 NOT NULL DEFAULT SYSDATETIME()
    );
END;

-- Preserve versions. Seven CO_PE products lack an exact ERP category match.
IF OBJECT_ID(N'silver.crm_prd_info', N'U') IS NULL
BEGIN
    CREATE TABLE silver.crm_prd_info (
        prd_id          INT NOT NULL PRIMARY KEY,
        cat_id          NVARCHAR(50) NOT NULL,
        prd_key         NVARCHAR(50) NOT NULL,
        prd_nm          NVARCHAR(50) NOT NULL,
        prd_cost        DECIMAL(19,4) NULL,
        prd_line        NVARCHAR(50) NOT NULL,
        prd_start_dt    DATE NOT NULL,
        prd_end_dt      DATE NULL,
        dwh_create_date DATETIME2 NOT NULL DEFAULT SYSDATETIME(),
        CONSTRAINT UQ_product_version UNIQUE (prd_key, prd_start_dt),
        -- SQL Server permits just one (key, NULL) pair, limiting open versions.
        CONSTRAINT UQ_product_end UNIQUE (prd_key, prd_end_dt),
        CONSTRAINT CK_product_dates CHECK (prd_end_dt IS NULL OR prd_end_dt >= prd_start_dt)
    );
END;

-- No source line number. Repeated order/product pairs require review, not rejection.
-- Preserve unresolved dates and amounts. Perform decimal arithmetic in the loader.
IF OBJECT_ID(N'silver.crm_sales_details', N'U') IS NULL
BEGIN
    CREATE TABLE silver.crm_sales_details (
        sls_ord_num     NVARCHAR(50) NOT NULL,
        sls_prd_key     NVARCHAR(50) NOT NULL,
        sls_cust_id     INT NOT NULL,
        sls_order_dt    DATE NULL,
        sls_ship_dt     DATE NULL,
        sls_due_dt      DATE NULL,
        sls_sales       DECIMAL(19,4) NULL,
        sls_quantity    INT NULL,
        sls_price       DECIMAL(19,4) NULL,
        dwh_create_date DATETIME2 NOT NULL DEFAULT SYSDATETIME()
    );
END;

IF OBJECT_ID(N'silver.erp_loc_a101', N'U') IS NULL
BEGIN
    CREATE TABLE silver.erp_loc_a101 (
        cid             NVARCHAR(50) NOT NULL PRIMARY KEY,
        cntry           NVARCHAR(50) NOT NULL,
        dwh_create_date DATETIME2 NOT NULL DEFAULT SYSDATETIME()
    );
END;

IF OBJECT_ID(N'silver.erp_cust_az12', N'U') IS NULL
BEGIN
    CREATE TABLE silver.erp_cust_az12 (
        cid             NVARCHAR(50) NOT NULL PRIMARY KEY,
        bdate           DATE NULL,
        gen             NVARCHAR(50) NOT NULL,
        dwh_create_date DATETIME2 NOT NULL DEFAULT SYSDATETIME()
    );
END;

IF OBJECT_ID(N'silver.erp_px_cat_g1v2', N'U') IS NULL
BEGIN
    CREATE TABLE silver.erp_px_cat_g1v2 (
        id              NVARCHAR(50) NOT NULL PRIMARY KEY,
        cat             NVARCHAR(50) NOT NULL,
        subcat          NVARCHAR(50) NOT NULL,
        maintenance     NVARCHAR(50) NOT NULL CHECK (maintenance IN (N'Yes', N'No')),
        dwh_create_date DATETIME2 NOT NULL DEFAULT SYSDATETIME()
    );
END;

COMMIT TRANSACTION;

SELECT SCHEMA_NAME(t.schema_id) AS schema_name, t.name AS table_name,
       COUNT(*) AS column_count
FROM sys.tables AS t
JOIN sys.columns AS c ON c.object_id = t.object_id
WHERE t.schema_id = SCHEMA_ID(N'silver')
GROUP BY t.schema_id, t.name
ORDER BY t.name;
GO
