# SQL Server 2022 on macOS

Use this guide to start a local SQL Server instance and verify a connection from VS Code. A fresh checkout supports the connection test without any datasets. If you have the six sample CSVs, follow step 4 to check that SQL Server can read them.

## 1. Prepare the local configuration

Start Docker Desktop and install Microsoft’s **SQL Server (mssql)** extension in VS Code. The [Compose file](docker-compose.yml) requests a Linux AMD64 image. Apple silicon Macs need Docker Desktop to run AMD64 containers.

From the repository root, run these commands in Terminal. Run all subsequent Terminal commands from this same folder.

```bash
cd 00_setup/mac-docker
cp -n .env.example .env
chmod 600 .env
```

The copy keeps any existing password file intact. Edit the local `.env` in VS Code. Set `MSSQL_SA_PASSWORD` to a strong, unique password for a new instance or the current `sa` password for an existing database volume. Leave the value in [.env.example](.env.example) empty.

```bash
git check-ignore -v .env
docker compose config --quiet
```

Git should report the `.env` ignore rule. Compose should finish silently. This checks configuration syntax. Step 3 tests the login.

## 2. Start SQL Server

```bash
docker compose up -d sql
docker compose ps
```

Look for `sql-dwh-project` running on `127.0.0.1:1433`. SQL Server may still be starting inside the container. Check its latest messages with `docker compose logs --tail 30 sql` and look for readiness to accept client connections.

## 3. Verify the connection in VS Code

Open the SQL Server sidebar and choose **Add Connection**. Enter the following settings for this local instance.

| Setting | Value |
| --- | --- |
| Server and port | `127.0.0.1` and `1433` |
| Authentication | SQL Login |
| User and password | `sa` and the value from your local `.env` |
| Database | `master` |
| Encrypt | Mandatory |
| Trust server certificate | Enabled for this local self-signed certificate only |

Connect, right-click the connection and choose **New Query**. Run the following with **Execute Query (MSSQL)**.

```sql
SELECT DB_NAME() AS current_database, SUSER_SNAME() AS logged_in_user;
```

One row showing `master` and `sa` confirms that VS Code can query SQL Server. No warehouse tables are needed for this test.

## 4. Verify the sample files if available

The [startup script](start.command) expects the following folders at the repository root. Keep the capitalization shown here.

```text
01_datasets/
├── source_crm/
│   ├── cust_info.csv
│   ├── prd_info.csv
│   └── sales_details.csv
└── source_erp/
    ├── CUST_AZ12.csv
    ├── LOC_A101.csv
    └── PX_CAT_G1V2.csv
```

Run the script only when the files are present. It starts the Compose service, checks the login and copies the source files. Press a key at the closing prompt, then verify the copy independently.

```bash
./start.command
docker exec -u mssql sql-dwh-project sh -c 'sha256sum /sql/dwh_project/01_datasets/*/*.csv'
```

Expect six filenames with checksums and no read errors. Copying files makes them accessible for a later import. It does not create tables or load rows.

Use CSVs with a header and CRLF record separators. The launcher adds the final CRLF to an unterminated container copy, so its checksum can differ from the original. It leaves the local files untouched.

Continue with the [warehouse walkthrough](../../README.md#build-the-warehouse). The [initialization script](../../03_scripts/init_database.sql) creates missing objects and preserves existing data. Running the Bronze or Silver load procedure replaces the corresponding layer in a transaction.

## Troubleshooting

| Symptom | What to check |
| --- | --- |
| Docker cannot connect to the daemon | Open Docker Desktop and wait for `docker info` to succeed. |
| Port 1433 is already in use | Run `docker ps --filter publish=1433` to identify the container before changing anything. |
| Login timeout during startup | Check the SQL logs for readiness, then retry. The launcher retries automatically. |
| Login failed for user `sa` | Confirm the current SQL password in VS Code and `.env`. Editing the file alone cannot reset an existing SQL login. After correcting the file, run `docker compose up -d sql` again. |
| No such file or directory under `/sql/dwh_project` | Run `ls -R ../../01_datasets` on the Mac. If all six files are present, rerun step 4. |

## Stop and resume

Run `docker compose stop sql` to stop the service and `docker compose start sql` to resume it. The named volume stores database files at `/var/opt/mssql`. The CSV copies live outside that volume, so repeat step 4 after container replacement. Avoid `docker compose down -v` if you want to keep the database volume.
