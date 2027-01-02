# Warehouse architecture

One SQL Server 2022 database, `DataWarehouse`, contains three schemas. The goal is to compare monthly sales by product category and customer country across the CRM and ERP sources.

```mermaid
flowchart LR
    C["CRM · 3 CSVs"] --> B
    E["ERP · 3 CSVs"] --> B
    subgraph DW["DataWarehouse · SQL Server 2022"]
        B["Bronze<br/>6 source tables"] -->|"Clean and validate"| S["Silver<br/>6 cleaned tables"]
        S -->|"Latest attributes"| G["Gold<br/>2 dimensions + 1 fact view"]
    end
    G --> A["Sales trends, customer behaviour<br/>and product performance"]
```

## What changes at each boundary?

| Stage | Responsibility | Validation |
| --- | --- | --- |
| Local files | The macOS launcher copies six CSVs into the container under `/sql/dwh_project/01_datasets`. | Verify exact names, CRLF records and read access. |
| [Bronze](../03_scripts/bronze/proc_load_bronze.sql) | Bulk load typed source values. Keep source duplicates and missing values for investigation. | Reject empty loads and run the six [source profiles](../04_tests/). |
| [Silver](../03_scripts/silver/proc_load_silver.sql) | Select current customer records, retain product versions, normalize keys and labels, parse dates and preserve disputed amounts. | [Silver checks](../04_tests/quality_checks_silver.sql) compare the results with Bronze. |
| [Gold](../03_scripts/gold/ddl_gold.sql) | Present the latest customer and product attributes alongside sales lines through views. | [Gold checks](../04_tests/quality_checks_gold.sql) reconcile lines, totals and the monthly report. |

## Refresh behaviour

- The database and table scripts create missing objects. Use a migration for an existing table whose definition must change.
- Each loader replaces its own six tables in a transaction. A failed Silver load rolls back Silver only. Bronze may already contain a newer extract. Correct the failure and rerun Silver before publishing new results.
- Silver preview mode performs the work and rolls it back. The regular load commits. Gold reflects the committed Silver tables without a separate refresh.
- This is a full refresh of the latest extract. Earlier reports can change when customer locations or product versions change. Archive extracts separately if historical reproducibility is required.
- Docker stores database files in a named volume. The CSV copies are outside that volume. Recopy them after container replacement.

See the [source lineage](data_lineage.md), [dimensional model](data_model.md) and [project walkthrough](../README.md).

## Reference illustrations

[High-level architecture](data_architecture.png) and [ETL methods](ETL.png) show the broader options from Baraa Khatib Salkini's teaching materials. This implementation uses full batch loads and SQL reporting views. Streaming, machine learning and BI dashboards are outside this build.
