# ERP product category cleaning rules for Silver

Run the [category profile](../04_tests/profile_bronze_erp_px_cat_g1v2.sql) together in one session after loading Bronze. The profile uses temporary tables. These results describe the current extract.

## Silver rules and checks

Keep one row per ERP subcategory ID. The existing Silver procedure copies all four fields unchanged. This extract passes the checks below, so no value changes are required. The profile previews trimming and uppercasing IDs. The loader does not perform those steps.

| Field | Rule | Expected result |
| --- | --- | --- |
| id | Require two uppercase letters, a literal underscore and two uppercase letters. Check uniqueness again after trimming and uppercasing. Investigate malformed or colliding keys before joining. | 37 rows and 37 unique IDs |
| cat | Preserve the ERP name. Check that each prefix maps to one parent and each parent has one prefix. | AC Accessories (12), BI Bikes (3), CL Clothing (8), CO Components (14) |
| subcat | Preserve punctuation and internal spaces. Review names reused across IDs or parents. Join by ID. | 37 distinct subcategories |
| maintenance | Preserve Yes and No. Flag new or missing values for review. Never default unknown values to No. | 20 Yes and 17 No |

Queries 1–7 found no missing fields, outer spaces, tabs or line breaks. On refresh, review unexpected characters and trim outer spaces before loading if needed. Keep the original Bronze values.

## CRM integration and the pedal exception

Queries 8–12 select the latest version per full CRM product key. All 295 extracted product keys are unique. Although both systems have 37 category IDs, only 36 IDs are shared. Exactly 288 products match once and seven have no match.

All seven exceptions use CRM code CO_PE and have Pedal in their names. The only unused ERP ID is CO_PD, labelled Components / Pedals. This supports a possible mapping but does not establish that the codes are equivalent.

Keep CO_PD in ERP and CO_PE in CRM. Preserve all products with a left join. Report missing category matches explicitly. If the mapping is confirmed, document it in the CRM transformation and retest for exactly 295 single matches. No affected product has sales in this extract.

## Sales reconciliation

Queries 13–14 use exact category matches and latest product attributes. Both before and after the joins, expect 60,398 sales lines and a raw sum of 29,355,502, excluding eight NULL amounts. All lines match a product and category.

| Category | Sales lines | Raw sales |
| --- | ---: | ---: |
| Accessories | 36,092 | 700,013 |
| Bikes | 15,205 | 28,316,272 |
| Clothing | 9,101 | 339,217 |
| Components | 0 | 0 |

Components has no sales lines, so the sales-driven query returns only three groups. Retain all four categories in Silver. Repeat the before-and-after check using cleaned sales amounts once Silver is loaded.
