# CRM customer cleaning rules for Silver

The [Bronze customer profile](../04_tests/profile_bronze_crm_cust_info.sql) ran on 2027-01-01. Keep Bronze unchanged. Silver should contain one row per non-null customer ID so a sale matches at most one CRM customer.

## Findings and rules

| Field | Bronze findings | Silver rule |
| --- | --- | --- |
| Customer ID | 18,494 rows, 4 missing IDs and 18,484 distinct non-null IDs | Exclude the 4 rows without an ID. For each remaining ID, keep the row with the latest creation date. |
| Customer key | No missing keys or outer spaces. Five keys repeat, each with the same ID. No conflicting mappings in either direction among populated pairs. | Preserve the key for ERP joins. Check uniqueness after selecting one row per ID. |
| Names | 8 missing first names and 7 missing last names. The source CSV has outer spaces in 17 first names and 22 last names. | Apply `TRIM` to both names. Preserve internal spaces and leave unknown names null. |
| Gender | M 7,068, F 6,848, missing 4,578 | Trim and uppercase the code. Map M to Male, F to Female and all other values to `n/a`. Keep these customers. |
| Marital status | M 10,013, S 8,474, missing 7 | Trim and uppercase the code. Map M to Married, S to Single and all other values to `n/a`. |
| Creation date | 114 distinct dates from 2025-10-06 through 2026-01-27. All 4 missing dates occur on rows without IDs. No future dates. | Preserve the source date. Flag future dates or missing dates on populated IDs for review before ranking. |

ID 29466 appears three times. IDs 29433, 29449, 29473 and 29483 appear twice each. Each group has a single newest row with more complete information. Use the latest date as a selection rule for this extract. If conflicting rows tie for latest date in a later load, flag them for review before choosing a record.

## Monthly creation dates

Query 15 counts dated Bronze rows, including repeated IDs.

| Month | Rows |
| --- | ---: |
| October 2025 | 4,196 |
| November 2025 | 30 |
| December 2025 | 126 |
| January 2026 | 14,138 |

October and January cover partial months. Verify the January spike with the source owner before interpreting it as customer growth. Keep the records during review.

## Expected Silver checks

A read-only preview gives 18,494 − 4 missing IDs − 6 excess rows = **18,484 customers**. After loading Silver, verify that row count, distinct ID count and distinct key count all equal 18,484 for this extract. Expect no missing names or creation dates, no outer spaces in names, 4,569 gender values of `n/a` and no marital status values of `n/a`.
