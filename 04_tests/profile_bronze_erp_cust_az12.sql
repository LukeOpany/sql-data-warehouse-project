USE DataWarehouse;
GO
-- Run together. Temporary tables exist only in this session.
SET NOCOUNT ON;
DECLARE @today date = CAST(GETDATE() AS date);
DROP TABLE IF EXISTS #az, #az_crm, #az_pairs;

SELECT cid, bdate, gen, k.raw_key,
       NULLIF(TRIM(CASE WHEN LEFT(k.raw_key,3)='NAS' THEN SUBSTRING(k.raw_key,4,50)
                        ELSE k.raw_key END),'') AS customer_key,
       CASE WHEN UPPER(TRIM(gen)) IN ('F','FEMALE') THEN 'Female'
            WHEN UPPER(TRIM(gen)) IN ('M','MALE') THEN 'Male'
            ELSE 'n/a' END AS erp_gender
INTO #az
FROM bronze.erp_cust_az12
CROSS APPLY (VALUES(NULLIF(TRIM(cid),''))) k(raw_key);

-- 1. Baseline completeness and raw key uniqueness.
SELECT COUNT(*) AS erp_rows, COUNT(DISTINCT raw_key) AS distinct_trimmed_keys,
       COUNT(*)-COUNT(raw_key) AS missing_keys, COUNT(*)-COUNT(bdate) AS missing_birthdates,
       COUNT(*)-COUNT(NULLIF(TRIM(gen),'')) AS missing_gender
FROM #az;

-- 2. Count prefixes and outer spaces before removing a leading NAS.
SELECT LEFT(raw_key,3) AS prefix, COUNT(*) AS records,
       COUNT(CASE WHEN DATALENGTH(cid)<>DATALENGTH(TRIM(cid)) THEN 1 END) AS padded_keys
FROM #az GROUP BY LEFT(raw_key,3);

-- 3. Check the observed CRM format AW plus eight digits.
SELECT COUNT(DISTINCT customer_key) AS distinct_keys,
       COUNT(CASE WHEN customer_key IS NULL OR LEN(customer_key)<>10
                  OR LEFT(customer_key,2)<>'AW' OR SUBSTRING(customer_key,3,8) LIKE '%[^0-9]%'
                  THEN 1 END) AS invalid_keys
FROM #az;

-- 4. Find duplicate keys or collisions introduced by removing NAS.
SELECT customer_key, COUNT(*) AS records, COUNT(DISTINCT raw_key) AS source_keys,
       COUNT(DISTINCT bdate) AS birthdates, COUNT(DISTINCT NULLIF(erp_gender,'n/a')) AS known_genders
FROM #az GROUP BY customer_key HAVING COUNT(*)>1;

-- 5. Reproduce the latest CRM selection and check its join keys and date ties.
;WITH ranked AS (
    SELECT cst_id, NULLIF(TRIM(cst_key),'') AS customer_key, cst_create_date,
           CASE UPPER(TRIM(cst_gndr)) WHEN 'M' THEN 'Male' WHEN 'F' THEN 'Female' ELSE 'n/a' END AS crm_gender,
           DENSE_RANK() OVER (PARTITION BY cst_id ORDER BY cst_create_date DESC) AS recency
    FROM bronze.crm_cust_info WHERE cst_id IS NOT NULL
)
SELECT * INTO #az_crm FROM ranked WHERE recency=1;
SELECT COUNT(*) AS latest_rows, COUNT(DISTINCT cst_id) AS customers,
       COUNT(DISTINCT customer_key) AS crm_keys, COUNT(*)-COUNT(customer_key) AS missing_keys
FROM #az_crm;

-- 6. Check both directions of the customer relationship.
SELECT c.cst_id, c.customer_key AS crm_key, a.customer_key AS erp_key,
       c.cst_create_date, a.bdate, c.crm_gender, a.erp_gender
INTO #az_pairs
FROM #az_crm AS c FULL JOIN #az AS a ON a.customer_key=c.customer_key;
SELECT COUNT(CASE WHEN cst_id IS NULL THEN 1 END) AS erp_only,
       COUNT(CASE WHEN cst_id IS NOT NULL AND erp_key IS NULL THEN 1 END) AS crm_only,
       COUNT(CASE WHEN cst_id IS NOT NULL AND erp_key IS NOT NULL THEN 1 END) AS matched
FROM #az_pairs;

-- 7. Profile dates against the server date. Older than 100 is a review flag only.
SELECT @today AS checked_on, MIN(bdate) AS earliest, MAX(bdate) AS latest,
       MAX(CASE WHEN bdate<=@today THEN bdate END) AS latest_nonfuture,
       COUNT(CASE WHEN bdate>@today THEN 1 END) AS future_dates,
       COUNT(CASE WHEN bdate<DATEADD(year,-100,@today) THEN 1 END) AS over_100
FROM #az;

-- 8. List future dates and their frequency without exposing customer identifiers.
SELECT bdate, COUNT(*) AS records FROM #az WHERE bdate>@today GROUP BY bdate ORDER BY bdate;

-- 9. Check whether birth follows CRM registration. Separate future dates to avoid double counting.
SELECT COUNT(CASE WHEN bdate>cst_create_date AND bdate<=@today THEN 1 END) AS nonfuture_after_signup,
       COUNT(CASE WHEN bdate>cst_create_date AND bdate>@today THEN 1 END) AS future_after_signup
FROM #az_pairs WHERE cst_id IS NOT NULL AND erp_key IS NOT NULL;

-- 10. Brackets reveal padding and distinguish NULL from blanks.
SELECT CONCAT('[',COALESCE(gen,'<NULL>'),']') AS raw_gender, erp_gender, COUNT(*) AS records
FROM #az GROUP BY CONCAT('[',COALESCE(gen,'<NULL>'),']'), erp_gender ORDER BY raw_gender;

-- 11. Count standardized values and flag unexpected nonblank codes.
SELECT erp_gender, COUNT(*) AS records,
       COUNT(CASE WHEN erp_gender='n/a' AND NULLIF(TRIM(gen),'') IS NOT NULL THEN 1 END) AS unexpected
FROM #az GROUP BY erp_gender;

-- 12. Compare known values and measure ERP fallback coverage.
;WITH comparison AS (
    SELECT CASE WHEN crm_gender='n/a' AND erp_gender='n/a' THEN 'Both unknown'
                WHEN crm_gender='n/a' THEN 'ERP fallback'
                WHEN erp_gender='n/a' THEN 'CRM only'
                WHEN crm_gender=erp_gender THEN 'Agree' ELSE 'Conflict' END AS outcome
    FROM #az_pairs WHERE cst_id IS NOT NULL AND erp_key IS NOT NULL
)
SELECT outcome, COUNT(*) AS customers FROM comparison GROUP BY outcome ORDER BY outcome;

-- 13. Preview Gold precedence without changing either Silver source.
SELECT COALESCE(NULLIF(crm_gender,'n/a'),erp_gender,'n/a') AS reporting_gender,
       COUNT(*) AS customers
FROM #az_pairs WHERE cst_id IS NOT NULL
GROUP BY COALESCE(NULLIF(crm_gender,'n/a'),erp_gender,'n/a');

-- 14. Reconcile the proposed Silver output after nulling future dates.
SELECT COUNT(*) AS silver_rows, COUNT(DISTINCT customer_key) AS unique_keys,
       COUNT(*)-COUNT(CASE WHEN bdate<=@today THEN bdate END) AS null_birthdates,
       COUNT(CASE WHEN erp_gender='n/a' THEN 1 END) AS unknown_gender
FROM #az;
DROP TABLE #az_pairs, #az_crm, #az;
SET NOCOUNT OFF;
