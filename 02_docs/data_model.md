# Gold dimensional model

The reporting model answers a line-level question. For each sale, which customer and current product does it reference? The two dimension views supply the attributes used to group recorded sales.

```mermaid
erDiagram
    dim_customers ||--o{ fact_sales : places
    dim_products ||--o{ fact_sales : appears_in
    dim_customers {
        int customer_key PK
        int customer_id
        string customer_number UK
        string first_name
        string last_name
        string country
        string marital_status
        string gender
        date birthdate
        date create_date
    }
    fact_sales {
        string order_number
        int product_key FK
        int customer_key FK
        date order_date
        date shipping_date
        date due_date
        decimal sales_amount
        int quantity
        decimal price
    }
    dim_products {
        int product_key PK
        int product_id
        string product_number UK
        string product_name
        string category_id
        string category
        string subcategory
        string maintenance
        decimal cost
        string product_line
        date start_date
    }
```

The key labels describe expected relationships. [Gold validation](../04_tests/quality_checks_gold.sql) tests them because SQL Server views do not enforce these constraints. A failed lookup retains the sale with a NULL join key for investigation.

| View | Row definition | Validated rows |
| --- | --- | ---: |
| gold.dim_customers | Latest CRM customer with ERP attributes | 18,484 |
| gold.dim_products | One open version per product number | 295 |
| gold.fact_sales | One order line, including lines without dates | 60,398 |

## Design decisions

- **Keys.** Customer and product keys reuse CRM IDs. Product numbers identify variants across versions. A new version may change the integer product key.
- **Time.** The extract contains 18,410 sales before the first recorded version of their product. Reporting uses the latest product attributes for all sales. Current costs cannot establish historical profit.
- **Orders.** The source has no line number. Count distinct order numbers for orders, sum quantities for units and sum recorded sales amounts for revenue. One order may span categories, so recalculate order counts at each level.
- **Missing values.** Retain NULL dates and amounts. Keep unknown countries and categories under `n/a`. Report missing amounts separately.

See the [catalogue](data_catalog.md) for SQL types and a working query. The [original teaching diagram](data_model.png) by Baraa Khatib Salkini repeats country, omits create_date and shows a price-times-quantity calculation. The implemented [views](../03_scripts/gold/ddl_gold.sql) preserve the recorded amount instead.
