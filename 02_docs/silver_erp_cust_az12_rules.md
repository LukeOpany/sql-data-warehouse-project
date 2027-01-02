# ERP customer cleaning rules for Silver

Run the [ERP customer profile](../04_tests/profile_bronze_erp_cust_az12.sql) in one session after loading Bronze. The checks below use the SQL Server date of 2027-01-02. Counts describe this extract and should be recalculated on refresh.

## Silver transformations

Keep one row per normalized customer key in `silver.erp_cust_az12`. Preserve the raw source in Bronze.

| Field | Evidence | Rule |
| --- | --- | --- |
| `cid` | 11,042 keys start with NAS and 7,442 already use the CRM format. None have outer spaces. | Trim outer spaces and remove NAS only at the start. For example, NASAW00011000 becomes AW00011000. Preserve leading zeros. |
| `bdate` | All dates are populated. The 16 future dates also fall after CRM registration. No other birth date follows registration. | Replace future dates with NULL. Preserve valid dates. Flag other dates after registration for review if they appear. |
| `gen` | 1,472 NULLs and four whitespace-only values. All populated codes are recognized. | Trim and uppercase before mapping F or FEMALE to Female and M or MALE to Male. Map missing or unrecognized values to n/a and report new codes. |

Queries 1–6 found 18,484 unique keys matching AW followed by eight digits. Check for missing keys, format changes and collisions after normalization. Investigate exceptions before joining to CRM. Never discard a row solely because two raw keys normalize to the same value.

Queries 7–9 found 22 birth dates more than 100 years before the check date. This is a review threshold only. Retain these dates unless better evidence is available. Do not guess replacement years for future dates.

## CRM integration in Gold

Queries 10–13 compare normalized ERP values with the latest CRM record per non-null customer ID. Keep each source's value in its own Silver table. The existing Gold rule uses CRM first and falls back to ERP when CRM has no known value.

| Outcome | Customers | Reporting action |
| --- | ---: | --- |
| Both sources agree | 12,397 | Use the shared value |
| Only CRM has a value | 1,461 | Use CRM |
| Only ERP has a value | 4,554 | Use ERP |
| Known values disagree | 57 | Use CRM under the existing precedence rule and flag for review |
| Neither source has a value | 15 | Keep n/a |

CRM precedence is a reporting decision. It does not establish which source is correct in the 57 conflicts.

## Acceptance checks for this extract

- Query 14 previews 18,484 Silver rows and unique keys, 16 NULL birth dates and no future dates. Expect 8,612 Male, 8,396 Female and 1,476 n/a.
- Verify one ERP match for each of the 18,484 latest CRM customers and zero unmatched keys in either direction. Check for tied CRM latest dates before relying on the join.
- After applying the Gold fallback, expect 9,341 Male, 9,128 Female and 15 n/a. Verify that the customer count remains 18,484.
