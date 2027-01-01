USE DataWarehouse;
GO

-- 1. Inspect customer records
SELECT TOP 10 *
FROM bronze.crm_cust_info
ORDER BY cst_id;

-- 2. Establish customer record counts
SELECT
    COUNT(*) AS total_rows,
    COUNT(cst_id) AS non_null_ids,
    COUNT(DISTINCT cst_id) AS unique_ids,
    COUNT(*) - COUNT(cst_id) AS missing_ids,
    COUNT(cst_id) - COUNT(DISTINCT cst_id) AS duplicate_excess_rows
FROM bronze.crm_cust_info;

-- 3. Identify duplicate customer IDs
SELECT
    cst_id,
    COUNT(*) AS occurrence_count,
    COUNT(*) - 1 AS excess_rows
FROM bronze.crm_cust_info
WHERE cst_id IS NOT NULL
GROUP BY cst_id
HAVING COUNT(*) > 1
ORDER BY occurrence_count DESC, cst_id;

-- 4. Compare records sharing an ID, newest first
SELECT *
FROM bronze.crm_cust_info
WHERE cst_id IN (
    SELECT cst_id
    FROM bronze.crm_cust_info
    WHERE cst_id IS NOT NULL
    GROUP BY cst_id
    HAVING COUNT(*) > 1
)
ORDER BY cst_id, cst_create_date DESC;

-- 5. Check for missing values across all columns
SELECT
    COUNT(*) AS total_rows,
    COUNT(*) - COUNT(cst_id) AS missing_ids,
    COUNT(*) - COUNT(NULLIF(TRIM(cst_key), '')) AS missing_keys,
    COUNT(*) - COUNT(NULLIF(TRIM(cst_firstname), '')) AS missing_firstnames,
    COUNT(*) - COUNT(NULLIF(TRIM(cst_lastname), '')) AS missing_lastnames,
    COUNT(*) - COUNT(NULLIF(TRIM(cst_marital_status), '')) AS missing_marital_status,
    COUNT(*) - COUNT(NULLIF(TRIM(cst_gndr), '')) AS missing_gender,
    COUNT(*) - COUNT(cst_create_date) AS missing_creation_dates
FROM bronze.crm_cust_info;

-- 6. Check for leading and trailing spaces
SELECT
    COUNT(CASE
        WHEN DATALENGTH(cst_firstname) <>
             DATALENGTH(TRIM(cst_firstname))
        THEN 1 END) AS firstname_spaces,

    COUNT(CASE
        WHEN DATALENGTH(cst_lastname) <>
             DATALENGTH(TRIM(cst_lastname))
        THEN 1 END) AS lastname_spaces,

    COUNT(CASE
        WHEN DATALENGTH(cst_key) <>
             DATALENGTH(TRIM(cst_key))
        THEN 1 END) AS customer_key_spaces

FROM bronze.crm_cust_info;

-- 7. Inspect records with unwanted spaces
SELECT TOP 20
    cst_id,
    CONCAT('[', cst_firstname, ']') AS original_firstname,
    TRIM(cst_firstname) AS cleaned_firstname,
    CONCAT('[', cst_lastname, ']') AS original_lastname,
    TRIM(cst_lastname) AS cleaned_lastname
FROM bronze.crm_cust_info
WHERE DATALENGTH(cst_firstname) <>
      DATALENGTH(TRIM(cst_firstname))
   OR DATALENGTH(cst_lastname) <>
      DATALENGTH(TRIM(cst_lastname))
ORDER BY cst_id;

-- 8. Check gender consistency
SELECT
    cst_gndr,
    COUNT(*) AS record_count,
    ROUND(100.0 * COUNT(*) / SUM(COUNT(*)) OVER (), 2)
        AS percentage
FROM bronze.crm_cust_info
GROUP BY cst_gndr
ORDER BY record_count DESC;

-- 9. Check marital status consistency
SELECT
    cst_marital_status,
    COUNT(*) AS record_count,
    ROUND(100.0 * COUNT(*) / SUM(COUNT(*)) OVER (), 2)
        AS percentage
FROM bronze.crm_cust_info
GROUP BY cst_marital_status
ORDER BY record_count DESC;

-- 10. Identify duplicate customer keys
SELECT
    cst_key,
    COUNT(*) AS occurrence_count
FROM bronze.crm_cust_info
WHERE cst_key IS NOT NULL
GROUP BY cst_key
HAVING COUNT(*) > 1
ORDER BY occurrence_count DESC;

-- 11. Identify customer IDs linked to multiple keys
SELECT
    cst_id,
    COUNT(DISTINCT cst_key) AS distinct_keys
FROM bronze.crm_cust_info
WHERE cst_id IS NOT NULL
GROUP BY cst_id
HAVING COUNT(DISTINCT cst_key) > 1;

-- 12. Identify customer keys linked to multiple IDs
SELECT
    cst_key,
    COUNT(DISTINCT cst_id) AS distinct_ids
FROM bronze.crm_cust_info
WHERE cst_key IS NOT NULL
  AND cst_id IS NOT NULL
GROUP BY cst_key
HAVING COUNT(DISTINCT cst_id) > 1;

-- 13. Check customer creation date range
SELECT
    MIN(cst_create_date) AS earliest_date,
    MAX(cst_create_date) AS latest_date,
    COUNT(DISTINCT cst_create_date) AS distinct_dates,
    COUNT(*) - COUNT(cst_create_date) AS missing_dates
FROM bronze.crm_cust_info;

-- 14. Identify future and missing creation dates
SELECT
    cst_id,
    cst_key,
    cst_create_date
FROM bronze.crm_cust_info
WHERE cst_create_date > CAST(GETDATE() AS DATE)
   OR cst_create_date IS NULL;

-- 15. Check monthly customer creation distribution
SELECT
    YEAR(cst_create_date) AS creation_year,
    MONTH(cst_create_date) AS creation_month,
    COUNT(*) AS record_count
FROM bronze.crm_cust_info
WHERE cst_create_date IS NOT NULL
GROUP BY
    YEAR(cst_create_date),
    MONTH(cst_create_date)
ORDER BY
    creation_year,
    creation_month;