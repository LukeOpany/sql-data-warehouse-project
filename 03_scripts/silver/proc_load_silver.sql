-- Install this script in DataWarehouse. Run either command separately.
-- EXEC silver.load_silver @preview = 1;  -- test all inserts, then roll back
-- EXEC silver.load_silver;               -- replace all six tables atomically
USE [DataWarehouse];
GO

CREATE OR ALTER PROCEDURE silver.load_silver
    @preview BIT = 0
AS
BEGIN
    SET NOCOUNT ON;
    IF DB_NAME() <> N'DataWarehouse' OR @@TRANCOUNT <> 0 OR @preview IS NULL
        THROW 50100, 'Run in DataWarehouse outside a transaction with preview 0 or 1.', 1;

    SET XACT_ABORT ON;
    DECLARE @today DATE = CAST(GETDATE() AS DATE);
    DECLARE @counts TABLE (table_name SYSNAME, rows_loaded BIGINT);

    BEGIN TRY
        BEGIN TRANSACTION;

        -- Stop before ranking ambiguous or undated customer records.
        IF EXISTS (SELECT 1 FROM bronze.crm_cust_info WHERE cst_id IS NOT NULL
                   AND (cst_create_date IS NULL OR cst_create_date > @today))
            THROW 50101, 'Review missing or future customer creation dates.', 1;

        TRUNCATE TABLE silver.crm_cust_info;
        -- Keep ties visible so the primary key rejects ambiguous latest versions.
        ;WITH ranked AS (
            SELECT *, DENSE_RANK() OVER (
                PARTITION BY cst_id ORDER BY cst_create_date DESC
            ) AS recency
            FROM bronze.crm_cust_info WHERE cst_id IS NOT NULL
        )
        INSERT INTO silver.crm_cust_info
            (cst_id, cst_key, cst_firstname, cst_lastname, cst_marital_status, cst_gndr, cst_create_date)
        SELECT cst_id, NULLIF(TRIM(cst_key), ''), NULLIF(TRIM(cst_firstname), ''),
               NULLIF(TRIM(cst_lastname), ''),
               CASE UPPER(TRIM(cst_marital_status))
                   WHEN 'S' THEN 'Single' WHEN 'M' THEN 'Married' ELSE 'n/a' END,
               CASE UPPER(TRIM(cst_gndr))
                   WHEN 'F' THEN 'Female' WHEN 'M' THEN 'Male' ELSE 'n/a' END,
               cst_create_date
        FROM ranked WHERE recency = 1;
        INSERT INTO @counts VALUES ('crm_cust_info', @@ROWCOUNT);

        -- Keep CO_PE as supplied. Never infer an ERP code from a product name.
        IF EXISTS (SELECT 1 FROM bronze.crm_prd_info
                   WHERE prd_key IS NULL OR TRIM(prd_key) NOT LIKE '[A-Z][A-Z]-[A-Z][A-Z]-%'
                      OR prd_start_dt IS NULL)
            THROW 50102, 'Review malformed product keys or missing version dates.', 1;

        TRUNCATE TABLE silver.crm_prd_info;
        ;WITH versions AS (
            SELECT *, TRIM(prd_key) AS full_key, CAST(prd_start_dt AS DATE) AS start_date
            FROM bronze.crm_prd_info
        )
        INSERT INTO silver.crm_prd_info
            (prd_id, cat_id, prd_key, prd_nm, prd_cost, prd_line, prd_start_dt, prd_end_dt)
        SELECT prd_id, REPLACE(LEFT(full_key, 5), '-', '_'),
               NULLIF(TRIM(SUBSTRING(full_key, 7, 50)), ''), NULLIF(TRIM(prd_nm), ''), prd_cost,
               CASE UPPER(TRIM(prd_line))
                   WHEN 'M' THEN 'Mountain' WHEN 'R' THEN 'Road'
                   WHEN 'S' THEN 'Other Sales' WHEN 'T' THEN 'Touring' ELSE 'n/a' END,
               start_date,
               DATEADD(day, -1, LEAD(start_date) OVER (PARTITION BY full_key ORDER BY start_date))
        FROM versions;
        INSERT INTO @counts VALUES ('crm_prd_info', @@ROWCOUNT);

        -- No date inference or unapproved corrections for returns, discounts or missing amounts.
        TRUNCATE TABLE silver.crm_sales_details;
        INSERT INTO silver.crm_sales_details
            (sls_ord_num, sls_prd_key, sls_cust_id, sls_order_dt, sls_ship_dt, sls_due_dt,
             sls_sales, sls_quantity, sls_price)
        SELECT NULLIF(TRIM(sls_ord_num), ''), NULLIF(TRIM(sls_prd_key), ''), sls_cust_id,
               CASE WHEN sls_order_dt BETWEEN 10000101 AND 99991231
                    THEN TRY_CONVERT(DATE, CONVERT(VARCHAR(12), sls_order_dt), 112) END,
               CASE WHEN sls_ship_dt BETWEEN 10000101 AND 99991231
                    THEN TRY_CONVERT(DATE, CONVERT(VARCHAR(12), sls_ship_dt), 112) END,
               CASE WHEN sls_due_dt BETWEEN 10000101 AND 99991231
                    THEN TRY_CONVERT(DATE, CONVERT(VARCHAR(12), sls_due_dt), 112) END,
               sls_sales, sls_quantity, sls_price
        FROM bronze.crm_sales_details;
        INSERT INTO @counts VALUES ('crm_sales_details', @@ROWCOUNT);

        TRUNCATE TABLE silver.erp_cust_az12;
        INSERT INTO silver.erp_cust_az12 (cid, bdate, gen)
        SELECT NULLIF(TRIM(CASE WHEN LEFT(k.id, 3) = 'NAS' THEN SUBSTRING(k.id, 4, 50)
                                ELSE k.id END), ''),
               CASE WHEN bdate <= @today THEN bdate END,
               CASE WHEN UPPER(TRIM(gen)) IN ('F', 'FEMALE') THEN 'Female'
                    WHEN UPPER(TRIM(gen)) IN ('M', 'MALE') THEN 'Male' ELSE 'n/a' END
        FROM bronze.erp_cust_az12
        CROSS APPLY (VALUES (TRIM(cid))) AS k(id);
        INSERT INTO @counts VALUES ('erp_cust_az12', @@ROWCOUNT);

        IF EXISTS (SELECT 1 FROM bronze.erp_loc_a101
                   WHERE cid IS NULL OR TRIM(cid) NOT LIKE 'AW-[0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]')
            THROW 50103, 'Review unexpected ERP location key formats.', 1;

        TRUNCATE TABLE silver.erp_loc_a101;
        INSERT INTO silver.erp_loc_a101 (cid, cntry)
        SELECT REPLACE(TRIM(cid), '-', ''),
               CASE WHEN UPPER(TRIM(cntry)) = 'DE' THEN 'Germany'
                    WHEN UPPER(TRIM(cntry)) IN ('US', 'USA') THEN 'United States'
                    ELSE COALESCE(NULLIF(TRIM(cntry), ''), 'n/a') END
        FROM bronze.erp_loc_a101;
        INSERT INTO @counts VALUES ('erp_loc_a101', @@ROWCOUNT);

        IF EXISTS (SELECT 1 FROM bronze.erp_px_cat_g1v2
                   WHERE id IS NULL OR TRIM(id) COLLATE Latin1_General_100_BIN2 NOT LIKE '[A-Z][A-Z][_][A-Z][A-Z]')
            THROW 50104, 'Review malformed ERP category IDs.', 1;

        TRUNCATE TABLE silver.erp_px_cat_g1v2;
        INSERT INTO silver.erp_px_cat_g1v2 (id, cat, subcat, maintenance)
        SELECT TRIM(id), NULLIF(TRIM(cat), ''), NULLIF(TRIM(subcat), ''), TRIM(maintenance)
        FROM bronze.erp_px_cat_g1v2;
        INSERT INTO @counts VALUES ('erp_px_cat_g1v2', @@ROWCOUNT);

        IF EXISTS (SELECT 1 FROM @counts WHERE rows_loaded = 0)
            THROW 50105, 'Empty Silver table. Check all six Bronze inputs.', 1;

        DECLARE @sales_rows BIGINT, @sales_total DECIMAL(38,4), @missing_amounts BIGINT;
        SELECT @sales_rows = COUNT_BIG(*), @sales_total = SUM(sls_sales),
               @missing_amounts = COUNT_BIG(*) - COUNT_BIG(sls_sales)
        FROM silver.crm_sales_details;
        IF EXISTS (
            SELECT COUNT_BIG(*), SUM(CONVERT(DECIMAL(19,4), sls_sales)),
                   COUNT_BIG(*) - COUNT_BIG(sls_sales)
            FROM bronze.crm_sales_details
            EXCEPT SELECT @sales_rows, @sales_total, @missing_amounts
        )
            THROW 50106, 'Sales count, amount or missing values changed during the load.', 1;

        -- Snapshot exceptions inside the transaction so previews and loads report the same checks.
        DECLARE @review TABLE (issue NVARCHAR(80), affected BIGINT);
        INSERT INTO @review
        SELECT 'Sales: undated orders', COUNT_BIG(*) FROM silver.crm_sales_details WHERE sls_order_dt IS NULL
        UNION ALL SELECT 'Sales: future or inconsistent order dates', COUNT_BIG(*) FROM silver.crm_sales_details
            WHERE sls_order_dt > @today OR sls_order_dt > sls_ship_dt OR sls_order_dt > sls_due_dt
        UNION ALL SELECT 'Sales: unresolved amounts or quantities', COUNT_BIG(*) FROM silver.crm_sales_details
            WHERE sls_quantity IS NULL OR sls_quantity <= 0 OR sls_price IS NULL OR sls_price <= 0
               OR sls_sales IS NULL OR sls_sales <= 0 OR sls_sales <> sls_quantity * sls_price
        UNION ALL SELECT 'Products: missing cost', COUNT_BIG(*) FROM silver.crm_prd_info WHERE prd_cost IS NULL
        UNION ALL SELECT 'Products: nonpositive cost', COUNT_BIG(*) FROM silver.crm_prd_info WHERE prd_cost <= 0
        UNION ALL SELECT 'Current products: unmatched ERP category', COUNT_BIG(*) FROM silver.crm_prd_info AS p
            WHERE p.prd_end_dt IS NULL AND NOT EXISTS (SELECT 1 FROM silver.erp_px_cat_g1v2 AS e WHERE e.id = p.cat_id)
        UNION ALL SELECT 'Customers: conflicting known genders', COUNT_BIG(*)
            FROM silver.crm_cust_info AS c JOIN silver.erp_cust_az12 AS e ON c.cst_key = e.cid
            WHERE c.cst_gndr <> 'n/a' AND e.gen <> 'n/a' AND c.cst_gndr <> e.gen
        UNION ALL SELECT 'Customers: birth after registration', COUNT_BIG(*)
            FROM silver.crm_cust_info AS c JOIN silver.erp_cust_az12 AS e ON c.cst_key = e.cid
            WHERE e.bdate > c.cst_create_date
        UNION ALL SELECT 'ERP: unknown birth date', COUNT_BIG(*) FROM silver.erp_cust_az12 WHERE bdate IS NULL
        UNION ALL SELECT 'ERP: unknown country', COUNT_BIG(*) FROM silver.erp_loc_a101 WHERE cntry = 'n/a'
        UNION ALL SELECT 'ERP: unrecognized gender code', COUNT_BIG(*) FROM bronze.erp_cust_az12
            WHERE NULLIF(UPPER(TRIM(gen)), '') NOT IN ('M', 'F', 'MALE', 'FEMALE')
        UNION ALL SELECT 'ERP: birth date over 100 years ago', COUNT_BIG(*) FROM silver.erp_cust_az12
            WHERE bdate < DATEADD(year, -100, @today)
        UNION ALL SELECT 'Products: unrecognized line code', COUNT_BIG(*) FROM bronze.crm_prd_info
            WHERE NULLIF(UPPER(TRIM(prd_line)), '') NOT IN ('M', 'R', 'S', 'T');

        IF @preview = 1
            ROLLBACK TRANSACTION;
        ELSE
            COMMIT TRANSACTION;

        SELECT CASE WHEN @preview = 1 THEN 'Preview rolled back' ELSE 'Committed' END AS outcome,
               table_name, rows_loaded FROM @counts ORDER BY table_name;
        SELECT issue, affected FROM @review ORDER BY issue;
        SELECT @sales_rows AS sales_lines, @sales_total AS recorded_sales,
               @missing_amounts AS missing_sales_amounts;
    END TRY
    BEGIN CATCH
        IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;
END;
GO
