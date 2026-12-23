# SQL Data Warehouse for Sales Analysis

I’m building a SQL Server warehouse to answer a question that spans two systems: **How do monthly sales vary by product category and customer country?**

**Project status** — I verified the local SQL Server setup on macOS and confirmed that SQL Server’s operating system account can read all six source files. Creating the warehouse and loading the data are the next steps.

## Why combine the sources?

The CRM records each sale with a customer ID and a product key. The ERP holds the country and category information needed to group those sales. If a lookup matches multiple records, a report can count the same sale twice. I plan to compare row counts and sales totals before and after joining the sources.

## Source data

These counts come from the local CSV files and exclude headers. The sample files are not yet included in this repository.

| System | File | Contents | Rows |
| --- | --- | --- | ---: |
| CRM | `sales_details.csv` | Order details, dates, quantities and sales | 60,398 |
| CRM | `cust_info.csv` | Customer IDs, keys and profile details | 18,494 |
| CRM | `prd_info.csv` | Product keys, costs and effective dates | 397 |
| ERP | `CUST_AZ12.csv` | Customer birth dates and gender | 18,484 |
| ERP | `LOC_A101.csv` | Customer countries | 18,484 |
| ERP | `PX_CAT_G1V2.csv` | Product categories and subcategories | 37 |

The CRM customer file has 10 more rows than the ERP location file. Checking for repeated or missing customer keys will help explain that difference.

## Planned warehouse design

| Layer | Purpose |
| --- | --- |
| Bronze | Load each CSV into a separate table and preserve the original values. |
| Silver | Standardize dates and customer keys, resolve duplicates and flag invalid sales amounts. |
| Gold | Connect sales records to customer and product details for reporting. |

The planned reporting model uses `gold.fact_sales` for sales transactions, `gold.dim_customers` for customer attributes and `gold.dim_products` for product attributes. The scope covers the latest source extract.

## Run SQL Server locally on macOS

See the [macOS setup and troubleshooting guide](00_setup/mac-docker/README.md) for VS Code connection settings, CSV verification and recovery steps.

Start Docker Desktop. From the project root, run the following commands for a new setup.

```bash
cd 00_setup/mac-docker
cp -n .env.example .env
chmod 600 .env
```

Open `.env` locally and set `MSSQL_SA_PASSWORD` to a strong password. Keep the [example file](00_setup/mac-docker/.env.example) blank. If you reuse an existing database volume, enter its current `sa` password. Editing `.env` alone does not change that login.

```bash
docker compose config --quiet
docker compose up -d sql
docker compose ps
```

The [Compose configuration](00_setup/mac-docker/docker-compose.yml) runs SQL Server 2022 on `127.0.0.1,1433`. Once SQL Server is ready, connect to `master` in VS Code using the Microsoft MSSQL extension, SQL Login and the `sa` credentials above. Run this read-only T-SQL check.

```sql
SELECT DB_NAME() AS current_database, SUSER_SNAME() AS logged_in_user;
```

Expect one row showing `master` and `sa`. This verifies the connection. The [startup script](00_setup/mac-docker/start.command) also copies CSVs into the container and requires a local `01_datasets/` folder at the project root. Use the Compose commands above for a checkout without datasets.

## Credits and license

This learning project builds on Baraa Khatib Salkini’s SQL data warehouse project and sample data. I adapted the macOS startup script to target this project’s SQL Server service and read credentials from the container environment. The original copyright notice is preserved in the [MIT license](LICENSE).
