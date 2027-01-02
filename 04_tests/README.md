# Rebuild verification

Run from the repository root with Python 3.9+, Docker Desktop running and the six local CSVs described in the [walkthrough](../README.md#build-the-warehouse). The verifier needs the Linux AMD64 SQL Server 2022 image locally. If needed, run `docker pull --platform linux/amd64 mcr.microsoft.com/mssql/server:2022-latest` first. Check the SQL Server licence terms before running. The test sets `ACCEPT_EULA=Y`.

```bash
python3 04_tests/verify_rebuild.py
```

The [verifier](verify_rebuild.py) starts a disposable container with a random local login, no network, published ports or host mounts. It copies only the six CSVs and appends a missing final CRLF inside the test instance. It does not read your project password or use the running warehouse.

It installs the database and Bronze objects, imports the files, runs the six profiles, builds Silver and Gold, runs both quality suites and executes the four analysis scripts. It prints the quality summaries. The analysis step checks execution and embedded assertions, not every published figure. Run the individual scripts for detailed result sets.

A missing input, SQL error or mandatory quality failure stops the run. Review rows are nonblocking. The script stops the disposable container in a finally block and Docker removes it. After an abrupt machine shutdown, check the printed container ID before stopping any leftover instance.

## Sample regression checks

After Gold validation the verifier runs [sample_baseline.sql](sample_baseline.sql). It compares customer, product, sales line and distinct order counts, recorded revenue, undated lines and missing amounts against the published sample. A mismatch prints the expected and actual values and stops the test.

For a different extract, run `python3 04_tests/verify_rebuild.py --skip-baseline`. The layer checks and analyses still run.

## Manual release checks

- Run `zsh -n 00_setup/mac-docker/start.command` and `docker compose -f 00_setup/mac-docker/docker-compose.yml config --quiet` with the local configuration in place.
- Compare the sample counts and exceptions to the [data catalogue](../02_docs/data_catalog.md). Investigate a changed extract before updating baselines.
- Review `git diff --cached --stat` before publishing. Keep local credentials, dataset copies, personal notes and database files out of the commit.
