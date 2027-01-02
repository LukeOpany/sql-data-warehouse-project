# CRM product cleaning rules for Silver

Keep one row per product version in `silver.crm_prd_info`. Use one latest version per product in Gold for the project's latest-dataset reporting scope. Preserve the source rows in Bronze.

The [Bronze product profile](../04_tests/profile_bronze_crm_prd_info.sql) supplies the counts below. These are expectations for this extract, pending validation after the Silver load.

## Product identity and attributes

| Field | Bronze finding | Silver rule |
| --- | --- | --- |
| Product ID | All 397 IDs are populated and unique. There are 295 full keys, of which 77 repeat. | Retain all 397 versions. Flag missing or repeated IDs and tied start dates within a key for review. |
| Category ID | All keys follow the expected format. | Trim the full key, take its first five characters and replace the hyphen with an underscore. For example, `AC-HE-HL-U509-R` gives `AC_HE`. |
| Product key | No two distinct full keys share an extracted sales key. | Take the trimmed key from character seven onward, giving `HL-U509-R` in the example. Flag malformed keys or collisions before joining sales. |
| Product name | No missing names or extra spaces found. | Trim outer spaces and preserve spelling and punctuation. |
| Product cost | IDs 210 and 211 have missing costs. Recorded costs range from 1 to 2,171. | Preserve both unknown costs as NULL. Flag zero or negative costs for review. |
| Product line | 380 codes have trailing spaces and 17 are missing. | Trim and uppercase codes. Map M to Mountain (112), R to Road (162), S to Other Sales (54) and T to Touring (52). Use `n/a` for missing or unrecognised codes and review new codes. |

**Implementation gap.** The current Silver procedure uses `ISNULL(prd_cost, 0)`. Change that expression to `prd_cost` before loading Silver so an unknown cost does not inflate calculated margins.

### Unresolved category mapping

Seven pedal products use `CO_PE`, which has no exact ERP match. ERP lists Components / Pedals under `CO_PD`. Preserve `CO_PE` until the mapping is confirmed. Keep the products through a left join and report the unmatched category. None of these seven products has sales in this extract. Retain all 165 products without sales.

## Version dates

All start dates are present and unique within each product key. Of 397 source rows, 200 end before they start and 197 have open ends. For 98 keys, the latest source row has no open end.

1. Preserve the recorded start date at day precision. Review missing or tied starts before deriving intervals.
2. Within each full CRM key, order versions by start date. Use `LEAD` to find the next start and subtract one day for the inclusive end date.
3. Leave the final version open. Expect 102 derived end dates and 295 open versions, exactly one per product. Verify that no interval ends before its start or overlaps another version.

This rule assumes continuous coverage from the first known start. An open end identifies the latest known version and does not establish that the product is still sold.

## Sales coverage and reporting

Queries 19–23 test the proposed rules against 60,398 sales rows. A date-range lookup places 41,970 rows inside the derived intervals. Another 18,410 rows across 119 products predate the first recorded version, and 18 order dates fail conversion or are missing. The source does not explain the early sales.

Keep every sale and preserve the product start dates. In Gold, select the open version and left join sales by extracted product key. Query 22 matched every sale exactly once in this preview. After loading, verify 295 distinct dimension products and 60,398 sales rows with no missing or duplicate product matches.

Reporting uses the latest product attributes. Do not infer historical costs from this lookup. Validate order dates separately before grouping revenue by month. The 41,970 in-range rows include one malformed value, `5489`, which SQL Server parsed as 5489-01-01. Require eight digits, a valid calendar date and a check for future dates. Flag exceptions without inventing an order month.
