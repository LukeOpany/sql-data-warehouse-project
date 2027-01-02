# From a sales line to the monthly report

Start with a CRM sale. Its amount and date come from the sales file. Its category and customer country require separate lookups. The diagram follows each CSV through the table of the same name in Bronze and Silver.

```mermaid
flowchart LR
    subgraph CS["CSV inputs"]
        A["cust_info.csv"]
        B["CUST_AZ12.csv"]
        C["LOC_A101.csv"]
        D["sales_details.csv"]
        E["prd_info.csv"]
        F["PX_CAT_G1V2.csv"]
    end
    subgraph BS["Bronze to Silver · same table name"]
        AC["crm_cust_info"]
        BC["erp_cust_az12"]
        CC["erp_loc_a101"]
        DC["crm_sales_details"]
        EC["crm_prd_info"]
        FC["erp_px_cat_g1v2"]
    end
    A --> AC
    B --> BC
    C --> CC
    D --> DC
    E --> EC
    F --> FC
    AC --> CU["gold.dim_customers"]
    BC --> CU
    CC --> CU
    DC --> SA["gold.fact_sales"]
    EC --> PR["gold.dim_products"]
    FC --> PR
    CU -->|customer_key| SA
    PR -->|product_key| SA
    SA --> R["Monthly sales"]
    CU -->|country| R
    PR -->|category| R
```

## Join paths and transformations

| Input and rules | What changes in Silver | Gold destination |
| --- | --- | --- |
| [CRM sales](silver_crm_sales_details_rules.md) | Parse YYYYMMDD dates, preserve each line and recorded amounts. | fact_sales.order_date, sales_amount, quantity and price |
| [CRM customers](silver_crm_cust_info_rules.md) | Ignore NULL IDs and keep the latest record per cst_id. | dim_customers.customer_key and customer_number |
| [ERP customers](silver_erp_cust_az12_rules.md) | Remove leading NAS from cid and clear future birth dates. | dim_customers.birthdate and fallback gender |
| [ERP locations](silver_erp_loc_a101_rules.md) | Remove the ID hyphen and combine country aliases. | dim_customers.country |
| [CRM products](silver_crm_prd_info_rules.md) | Split the full key, normalize line codes and derive version end dates. | dim_products.product_number and category_id |
| [ERP categories](silver_erp_px_cat_g1v2_rules.md) | Retain one lookup row per ID and validate the hierarchy. | dim_products.category, subcategory and maintenance |

**Customer example.** The sale's `sls_cust_id` matches CRM `cst_id`. CRM key `AW00011000`, ERP demographic ID `NASAW00011000` and location ID `AW-00011000` all resolve to the same customer number. Country comes from the location row. A known CRM gender takes priority.

**Product example.** CRM key `AC-HE-HL-U509-R` yields `HL-U509-R` for the sales lookup and `AC_HE` for the ERP lookup. The customer sees Accessories / Helmets. Seven pedal variants have code `CO_PE`, which remains unmatched until the proposed `CO_PD` mapping is confirmed.

## Where totals can change

1. Check the [Silver tests](../04_tests/quality_checks_silver.sql) before joining. Repeated IDs could multiply sales. Retain only the open product version for Gold.
2. Check the [Gold tests](../04_tests/quality_checks_gold.sql) after joining. Preserve 60,398 sales lines, eight missing amounts and 29,355,502 in recorded sales for this extract.
3. The [monthly report](../03_scripts/analysis/monthly_sales.sql) separates 4,922 on 19 undated lines from 29,350,580 in dated sales. It keeps 871 sales lines with unknown country in their own group.

The [source flow](data_flow.png) and [integration illustration](data_integration.png) are conceptual references from Baraa Khatib Salkini. Use the mappings above for the actual joins.
