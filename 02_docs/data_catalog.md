# Gold data catalogue

Use these three SQL Server views in `DataWarehouse` to analyse sales by order month, product category and customer country. They read the latest Silver load. Refreshing Silver can change how earlier sales are classified.

| View | What one row represents | Rows in the validated extract |
| --- | --- | ---: |
| [gold.fact_sales](#goldfact_sales) | One sales order line | 60,398 |
| [gold.dim_customers](#golddim_customers) | One CRM customer, enriched with ERP data | 18,484 |
| [gold.dim_products](#golddim_products) | The latest version of one product number, including size and colour variants | 295 |

[Gold view definitions](../03_scripts/gold/ddl_gold.sql) · [Silver transformations](../03_scripts/silver/proc_load_silver.sql) · [Gold quality checks](../04_tests/quality_checks_gold.sql)

## Joining and counting sales

Start with the fact view. Each line should match one customer and one product. These are logical relationships validated by the quality checks. SQL Server does not enforce foreign keys on these views.

```sql
USE DataWarehouse;
GO
SELECT DATEFROMPARTS(YEAR(f.order_date), MONTH(f.order_date), 1) AS order_month,
       p.category, c.country,
       COUNT(*) AS sales_lines,
       COUNT(DISTINCT f.order_number) AS orders,
       SUM(f.sales_amount) AS recorded_sales,
       COUNT(*) - COUNT(f.sales_amount) AS missing_amounts
FROM gold.fact_sales AS f
LEFT JOIN gold.dim_products AS p ON p.product_key = f.product_key
LEFT JOIN gold.dim_customers AS c ON c.customer_key = f.customer_key
GROUP BY DATEFROMPARTS(YEAR(f.order_date), MONTH(f.order_date), 1),
         p.category, c.country
ORDER BY order_month, p.category, c.country;
```

- A NULL month keeps undated lines visible. A NULL dimension label after these joins indicates a missing match. The label `n/a` means the dimension exists but the attribute is unknown.
- Count distinct orders or customers at the reporting level you need. An order containing a bike and a helmet counts in both categories. Recalculate the overall count instead of adding category counts.
- Sum `sales_amount` for recorded revenue. The source does not specify currency. SQL Server ignores NULL amounts in the sum. Report missing amounts alongside revenue.

## Field definitions

The **Nullable** column reflects SQL Server view metadata. SQL Server can mark a calculated label nullable even when the view supplies `n/a` as a fallback. Source names below refer to Silver unless otherwise noted.

### gold.fact_sales

Source: `silver.crm_sales_details`. The view matches `sls_cust_id` to the customer ID and `sls_prd_key` to the current product number. Left joins retain sales without a match. There is no source line number or guaranteed unique line key.

| Column | SQL type | Nullable | Source and meaning |
| --- | --- | --- | --- |
| `order_number` | NVARCHAR(50) | No | `sls_ord_num`. Identifies an order and can repeat across lines. |
| `product_key` | INT | Yes | Matched `dim_products.product_key`. NULL if the product lookup fails. |
| `customer_key` | INT | Yes | Matched `dim_customers.customer_key`. NULL if the customer lookup fails. |
| `order_date` | DATE | Yes | `sls_order_dt`. Basis for monthly reporting. Invalid or missing source dates remain NULL. |
| `shipping_date` | DATE | Yes | `sls_ship_dt`. Recorded shipment date. |
| `due_date` | DATE | Yes | `sls_due_dt`. Source due date. Its business meaning needs confirmation before use as a payment or delivery deadline. |
| `sales_amount` | DECIMAL(19,4) | Yes | `sls_sales`. Recorded line amount. Unresolved discrepancies are preserved. |
| `quantity` | INT | Yes | `sls_quantity`. Units on this line. |
| `price` | DECIMAL(19,4) | Yes | `sls_price`. Recorded unit price. Multiplying by quantity can differ from the recorded amount. |

### gold.dim_customers

Source: `silver.crm_cust_info` (CRM). The latest dated record per customer ID supplies the profile. The customer number joins to normalized `cid` in `silver.erp_cust_az12` (demographics) and `silver.erp_loc_a101` (location).

| Column | SQL type | Nullable | Source and meaning |
| --- | --- | --- | --- |
| `customer_key` | INT | No | CRM `cst_id` reused as the reporting join key. |
| `customer_id` | INT | No | Same CRM `cst_id`, exposed for source reconciliation. |
| `customer_number` | NVARCHAR(50) | No | CRM `cst_key`. Alphanumeric identifier used for ERP lookups. Preserve leading zeros. |
| `first_name` | NVARCHAR(50) | Yes | CRM `cst_firstname`, trimmed. |
| `last_name` | NVARCHAR(50) | Yes | CRM `cst_lastname`, trimmed. |
| `country` | NVARCHAR(50) | Yes | Location `cntry`. Current customer country, independent of shipping destination. Unknown values use `n/a`. |
| `marital_status` | NVARCHAR(50) | No | CRM `cst_marital_status`. Single, Married or `n/a`. |
| `gender` | NVARCHAR(50) | Yes | CRM `cst_gndr` takes precedence. If unknown, use demographics `gen`, then `n/a`. |
| `birthdate` | DATE | Yes | Demographics `bdate`. Future dates become NULL in Silver. |
| `create_date` | DATE | Yes | CRM `cst_create_date`. Use the earliest observed order date for purchase cohorts. |

### gold.dim_products

Source: `silver.crm_prd_info` (CRM), filtered to `prd_end_dt IS NULL`. The view looks up `cat_id` against `silver.erp_px_cat_g1v2.id` (ERP). It retains unmatched products. An open version identifies the latest known record and does not establish inventory availability.

| Column | SQL type | Nullable | Source and meaning |
| --- | --- | --- | --- |
| `product_key` | INT | No | CRM `prd_id` reused as the reporting join key. A newer version can change this key. |
| `product_id` | INT | No | Same CRM `prd_id`, identifying the selected product version. |
| `product_number` | NVARCHAR(50) | No | CRM `prd_key` after removing the category prefix. Identifies the product across versions. |
| `product_name` | NVARCHAR(50) | No | CRM `prd_nm`. Display name, often including colour or size. |
| `category_id` | NVARCHAR(50) | No | CRM `cat_id`. Code extracted from the source product key for the ERP subcategory lookup. |
| `category` | NVARCHAR(50) | Yes | ERP `cat`. Bikes, Accessories, Clothing, Components or `n/a`. |
| `subcategory` | NVARCHAR(50) | Yes | ERP `subcat`, such as Road Bikes. Unmatched codes use `n/a`. |
| `maintenance` | NVARCHAR(50) | Yes | ERP `maintenance` flag for the subcategory. Yes, No or `n/a`. |
| `cost` | DECIMAL(19,4) | Yes | CRM `prd_cost`. Latest known version's cost. Missing costs remain NULL. Historical margins require cost at the time of sale. |
| `product_line` | NVARCHAR(50) | No | CRM `prd_line`. Mountain, Road, Other Sales, Touring or `n/a`. |
| `start_date` | DATE | No | CRM `prd_start_dt`. Start of the selected version. Earlier sales can precede this date. |

## Validated extract and reporting limits

These figures describe the current extract. Rerun the Gold checks after each refresh.

| Check | Result | Reporting implication |
| --- | --- | --- |
| Sales population | 60,398 lines across 27,659 orders | Joining both dimensions preserves all lines and 29,355,502 in recorded sales. |
| Order dates | 29 Dec 2010 to 28 Jan 2014, plus 19 undated lines | Dated sales total 29,350,580. The remaining 4,922 belongs in the undated group. Both boundary months are partial. |
| Financial exceptions | 35 flagged lines, including eight missing amounts | Review exceptions before adjusting revenue. The warehouse keeps the source amounts. |
| Customer attributes | 337 unknown countries and 15 unknown gender values after fallback | Retain the unknown-country group covering 871 sales lines. |
| Product attributes | Seven unmatched pedal variants and two missing costs | Keep CRM code `CO_PE` until the proposed ERP mapping to `CO_PD` is confirmed. The seven variants have no sales lines in this extract. |

## Analysis guides

- [Monthly sales](monthly_sales_analysis.md) covers order month, product category and country.
- [Customer behaviour](customer_behaviour.md) defines repeat purchases, average order value and cohorts.
- [Product performance](product_performance.md) covers product rankings and catalogue coverage.
- [Sales trends](sales_trends.md) explains growth comparisons and partial periods.
