# Naming conventions

Use lowercase English names with underscores for schemas, objects, columns and SQL files. Qualify permanent objects with their schema. The database is `DataWarehouse`. Keep CSV filenames in their original case because SQL Server reads them on Linux.

## From a filename to a table

Bronze and Silver share table names. The source prefix and lowercase filename stem identify the dataset. Changing the schema changes its processing stage.

| CSV under 01_datasets | Table name in both layers |
| --- | --- |
| source_crm/cust_info.csv | crm_cust_info |
| source_crm/prd_info.csv | crm_prd_info |
| source_crm/sales_details.csv | crm_sales_details |
| source_erp/CUST_AZ12.csv | erp_cust_az12 |
| source_erp/LOC_A101.csv | erp_loc_a101 |
| source_erp/PX_CAT_G1V2.csv | erp_px_cat_g1v2 |

Keep source abbreviations such as `cst_`, `prd_` and `sls_` in Bronze and Silver. Silver adds derived fields such as `cat_id` and the load timestamp `dwh_create_date`. Use business names in Gold, such as `sales_amount` for `sls_sales`.

## Reporting objects and keys

- Prefix dimension views with `dim_` and fact views with `fact_`. Use the plural names `gold.dim_customers`, `gold.dim_products` and `gold.fact_sales`.
- Use `customer_key` and `product_key` for reporting joins. They reuse the CRM customer ID and current product version ID. The `_id` aliases expose the same values for reconciliation.
- Use `customer_number` for the CRM key that connects to ERP and `product_number` for the code shared across product versions. Preserve leading zeros. The suffix alone does not establish uniqueness. Multiple sales lines can share an `order_number`.
- Named unique and check constraints use `UQ_` and `CK_`, as in `UQ_product_version` and `CK_product_dates`. Local temporary tables start with `#`.

## Files and execution

| Pattern | Example | Purpose |
| --- | --- | --- |
| ddl_&lt;layer&gt;.sql | ddl_gold.sql | Define tables or views |
| proc_load_&lt;layer&gt;.sql | proc_load_silver.sql | Install the procedure, here silver.load_silver |
| profile_bronze_&lt;table&gt;.sql | profile_bronze_crm_prd_info.sql | Profile one source |
| silver_&lt;table&gt;_rules.md | silver_crm_prd_info_rules.md | Record the corresponding cleaning decisions |
| quality_checks_&lt;layer&gt;.sql | quality_checks_gold.sql | Validate a deployed layer |
| analysis/&lt;topic&gt;.sql | analysis/customer_behaviour.sql | Answer business questions |

The two load procedures are `bronze.load_bronze` and `silver.load_silver`. Gold views read Silver directly. See the [data catalogue](data_catalog.md) for the full reporting vocabulary.
