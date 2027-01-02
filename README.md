# SQL Data Warehouse for Sales Analysis

**How do monthly sales vary by product category and customer country?** This SQL Server project connects six CRM and ERP extracts, validates every sales line and builds a star schema for reporting.

The sample covers **60,398 sales lines across 27,659 orders**. December 2013 led with 1,874,128 in recorded sales, up 5.25% from November. Over that month, bike sales grew 13.04% in Australia and fell 8.53% in the United States.

[Requirements](02_docs/requirements.md) · [Architecture](02_docs/architecture.md) · [Data lineage](02_docs/data_lineage.md) · [Star schema](02_docs/data_model.md) · [Data catalogue](02_docs/data_catalog.md) · [Naming conventions](02_docs/naming_conventions.md)

## Findings

| Business question | Result for this extract | Reproduce |
| --- | --- | --- |
| [Where did revenue come from?](02_docs/monthly_sales_analysis.md) | Bikes generated 96.46% of dated sales. Australia led bike revenue while the US led overall. | [Monthly sales](03_scripts/analysis/monthly_sales.sql) |
| [How often did customers return?](02_docs/customer_behaviour.md) | Repeat buyers represented 37.14% of buyers and 77.02% of recorded sales. | [Customer behaviour](03_scripts/analysis/customer_behaviour.sql) |
| [Which products mattered most?](02_docs/product_performance.md) | 35 variants accounted for 80.84% of sales. Six Mountain-200 variants took the top six revenue positions. | [Product performance](03_scripts/analysis/product_performance.sql) |
| [What drove annual growth?](02_docs/sales_trends.md) | Recorded sales rose 179.76% in 2013. Orders grew 551.18% while average order value fell 57.04%. | [Sales trends](03_scripts/analysis/sales_trends.sql) |

Amounts use source units. The files do not specify a currency. The reports use current customer and product attributes. Historical profit cannot be inferred from current costs.

## Architecture

```mermaid
flowchart LR
    A["CRM + ERP<br/>6 CSVs"] --> B["Bronze<br/>Source tables"]
    B --> C["Silver<br/>Cleaned tables"]
    C --> D["Gold<br/>3 reporting views"]
    D --> E["4 SQL analyses"]
```

Bronze and Silver each use a transactional full refresh. Gold views read Silver directly. Silver keeps 397 product versions. Gold selects 295 current products and 18,484 customers. Joining sales by current product number preserves 18,410 sales lines that predate the earliest recorded version of their product.

## Build the warehouse

### 1. Prepare SQL Server and the inputs

Use Docker Desktop, SQL Server 2022 and a SQL client that understands `GO`, such as VS Code with Microsoft's MSSQL extension. Follow the [macOS Docker guide](00_setup/mac-docker/README.md) to configure a local password, start the service and verify the connection. Keep `.env` local.

**Download the [reference ZIP](https://github.com/DataWithBaraa/sql-data-warehouse-project/archive/aabd4928845a6a7c6f96de2e4b0832d6d2e07ab7.zip)** and extract it outside this repository. Copy only the [01_datasets folder](https://github.com/DataWithBaraa/sql-data-warehouse-project/tree/aabd4928845a6a7c6f96de2e4b0832d6d2e07ab7/01_datasets) into the project root. Keep existing inputs separate if you already have a different extract.

From the project root on macOS, run `shasum -a 256 -c 02_docs/sample.sha256`. Expect six `OK` results. A mismatch can indicate a different extract or changed line endings.

A checkout alone supports the connection test and documentation. For a full rebuild, place the original sample files under `01_datasets/` at the repository root. File names are case-sensitive inside Docker. Use headers and CRLF record separators.

| Relative CSV path | Rows | Transformation rules |
| --- | ---: | --- |
| source_crm/cust_info.csv | 18,494 | [Customers](02_docs/silver_crm_cust_info_rules.md) |
| source_crm/prd_info.csv | 397 | [Products](02_docs/silver_crm_prd_info_rules.md) |
| source_crm/sales_details.csv | 60,398 | [Sales](02_docs/silver_crm_sales_details_rules.md) |
| source_erp/CUST_AZ12.csv | 18,484 | [Demographics](02_docs/silver_erp_cust_az12_rules.md) |
| source_erp/LOC_A101.csv | 18,484 | [Locations](02_docs/silver_erp_loc_a101_rules.md) |
| source_erp/PX_CAT_G1V2.csv | 37 | [Categories](02_docs/silver_erp_px_cat_g1v2_rules.md) |

Run `./start.command` from `00_setup/mac-docker` after configuring Docker. The launcher copies the inputs to `/sql/dwh_project/01_datasets` inside the container. Repeat this after replacing the container or changing the local CSVs.

### 2. Run the SQL in order

Open each linked SQL file in **SQL** language mode and run the whole file with **Execute Query (MSSQL)**. Stop on errors. Installing a procedure and executing it are separate steps. The load commands replace the target layer's contents.

| Step | File or action | Expected outcome |
| --- | --- | --- |
| 1 | [Initialize](03_scripts/init_database.sql) | Create missing database and schemas. |
| 2 | [Bronze DDL](03_scripts/bronze/ddl_bronze.sql) then [Bronze procedure](03_scripts/bronze/proc_load_bronze.sql) | Create six source tables and install the loader. |
| 3 | Run `EXEC DataWarehouse.bronze.load_bronze;` | Import all six container files. |
| 4 | Run the six `profile_bronze_*.sql` scripts in [04_tests](04_tests/). | Review source exceptions against the rules above. |
| 5 | [Silver DDL](03_scripts/silver/ddl_silver.sql) then [Silver procedure](03_scripts/silver/proc_load_silver.sql) | Create six cleaned tables and install the loader. |
| 6 | Optionally run `EXEC DataWarehouse.silver.load_silver @preview = 1;`. Then run `EXEC DataWarehouse.silver.load_silver;`. | Preview rolls back. The second command commits the refreshed tables. |
| 7 | [Silver checks](04_tests/quality_checks_silver.sql) | Compare Silver with Bronze before deploying Gold. |
| 8 | [Gold views](03_scripts/gold/ddl_gold.sql) then [Gold checks](04_tests/quality_checks_gold.sql) | Validate keys, sales lines, totals and monthly reporting groups. |
| 9 | Run the four analysis files linked above, one file per execution. | Review the results against the findings. |

### 3. Reconcile the results

The sample produced 45 Silver checks (34 passed, 11 for review) and 29 Gold checks (22 passed, 7 for review). Both suites had zero failures. A failed check raises a SQL error. Review counts describe checks and can overlap.

| Sales coverage | Lines | Recorded sales |
| --- | ---: | ---: |
| Valid order dates | 60,379 | 29,350,580 |
| Unknown order dates | 19 | 4,922 |
| **Total** | **60,398** | **29,355,502** |

Eight amounts are missing and excluded from sums. The 35 financial exceptions remain available for review. Unknown countries account for 871 lines and 226,820 in recorded sales, more than the US lead over Australia. Treat the country ranking as provisional. The first and last months are partial.

For the disposable end-to-end test, see [rebuild verification](04_tests/README.md).

## Credits and licence

This project adapts Baraa Khatib Salkini’s [SQL data warehouse project](https://github.com/DataWithBaraa/sql-data-warehouse-project), sample data and teaching diagrams. See the [MIT licence](LICENSE).
