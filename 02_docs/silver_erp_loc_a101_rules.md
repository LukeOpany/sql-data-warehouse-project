# ERP customer location cleaning rules for Silver

Run the [location profile](../04_tests/profile_bronze_erp_loc_a101.sql) in one SQL Server session after loading Bronze. The counts below are baselines for this extract. The script previews the existing Silver procedure using temporary tables.

## Customer keys

Keep one row per customer in `silver.erp_loc_a101`. All 18,484 source IDs follow the pattern `AW-` plus eight digits. Remove the hyphen with `REPLACE(cid, '-', '')` so `AW-00011000` joins to `AW00011000`. Keep the key as text to preserve leading zeros.

Queries 1–3 found no missing IDs, malformed keys or collisions. Review unexpected formats before removing hyphens on future loads. Investigate repeated normalized keys and conflicting countries before joining. Do not choose a country arbitrarily.

## Country labels

Trim surrounding spaces before applying the following rules. Keep Bronze unchanged.

| Source value | Silver label | Customers |
| --- | --- | ---: |
| United States (3,391), USA (2,591), US (1,500) | United States | 7,482 |
| Australia | Australia | 3,591 |
| United Kingdom | United Kingdom | 1,913 |
| France | France | 1,810 |
| Germany (1,214), DE (566) | Germany | 1,780 |
| Canada | Canada | 1,571 |
| NULL (332) or spaces only (5) | n/a | 337 |

Queries 4–6 show six known countries. Preserve other nonblank names after trimming and review new spellings or codes on refresh. Keep unknown countries in their own reporting group. Do not infer a location from other customers.

## Integration and acceptance checks

- Queries 7–9 compare location keys with the latest CRM record per non-null customer ID and with ERP demographics after removing the leading NAS prefix. Both comparisons gave 18,484 matches and no unmatched rows on either side.
- Queries 10–12 join sales to CRM by customer ID and CRM to location by normalized customer key. Use left joins. Distinguish absent matches from matched records with missing country values. All 60,398 sales lines have a location match.
- The unknown-country group contains 337 customers, 337 orders and 871 lines with 226,820 in recorded sales. The other 59,527 lines total 29,128,682. Both groups together reconcile to 29,355,502 before and after the joins. These Bronze sums exclude eight NULL amounts in the known-country group. Repeat the reconciliation with cleaned amounts after loading Silver.
- Query 13 previews 18,484 rows, 18,484 unique keys, zero malformed keys, six known countries and 337 rows marked `n/a`. Verify these counts against Silver for this extract. Check that no blank labels or US, USA or DE aliases remain.
