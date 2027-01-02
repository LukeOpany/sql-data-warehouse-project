"""Rebuild the warehouse from local CSVs in a disposable, isolated SQL Server."""
import argparse
import os
from pathlib import Path
import secrets
import subprocess
import time

ROOT = Path(__file__).resolve().parents[1]
IMAGE = "mcr.microsoft.com/mssql/server:2022-latest"
DATA = "/sql/dwh_project/01_datasets"
FILES = (
    "source_crm/cust_info.csv", "source_crm/prd_info.csv", "source_crm/sales_details.csv",
    "source_erp/CUST_AZ12.csv", "source_erp/LOC_A101.csv", "source_erp/PX_CAT_G1V2.csv",
)
SQL = ('export SQLCMDPASSWORD="$MSSQL_SA_PASSWORD"; '
       'exec /opt/mssql-tools18/bin/sqlcmd -S 127.0.0.1,1433 -C -U sa -b -l 5 -t 120 -W')


def docker(*args, data=None, env=None, check=True):
    return subprocess.run(["docker", *args], input=data, env=env, check=check,
                          stdout=subprocess.PIPE, stderr=subprocess.STDOUT)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--skip-baseline", action="store_true",
                        help="Skip published sample totals for a different extract")
    args = parser.parse_args()
    for name in FILES:
        path = ROOT / "01_datasets" / name
        if not path.is_file():
            raise SystemExit(f"Missing {path}. See 00_setup/mac-docker/README.md.")
        raw = path.read_bytes()
        if b"\r\n" not in raw or b"\n" in raw.replace(b"\r\n", b""):
            raise SystemExit(f"Expected CRLF records in {name}")

    env = dict(os.environ, MSSQL_SA_PASSWORD="Test9!" + secrets.token_hex(20))
    result = docker("run", "--pull=never", "--rm", "-d", "--network=none",
                    "--platform=linux/amd64", "-e", "ACCEPT_EULA=Y", "-e", "MSSQL_SA_PASSWORD",
                    "-e", "MSSQL_MEMORY_LIMIT_MB=1536", IMAGE, env=env)
    cid = result.stdout.decode().strip().splitlines()[-1]
    print("Isolated SQL Server", cid[:12], flush=True)
    try:
        def query(sql, check=True):
            return docker("exec", "-i", cid, "sh", "-c", SQL,
                          data=sql.encode(), check=check)

        for _ in range(30):
            if query("SELECT 1;\n", check=False).returncode == 0:
                break
            time.sleep(2)
        else:
            raise SystemExit("SQL Server did not become ready. Check Docker resources.")

        docker("exec", "-u", "root", cid, "sh", "-ec",
               'mkdir -p "$1"; chown mssql:root "$1"', "sh", DATA)
        for name in FILES:
            raw = (ROOT / "01_datasets" / name).read_bytes()
            if not raw.endswith(b"\r\n"):
                raw += b"\r\n"
            docker("exec", "-i", cid, "sh", "-ec",
                   'mkdir -p "$(dirname "$1")"; cat > "$1"', "sh", f"{DATA}/{name}", data=raw)

        def run(path, extra=""):
            print("Checking", path, flush=True)
            script = (ROOT / path).read_text(encoding="utf-8-sig")
            output = query(script + "\n" + extra + "\n")
            if Path(path).name.startswith("quality_checks_"):
                lines = output.stdout.decode(errors="replace").splitlines()
                index = next(i for i, line in enumerate(lines) if "checks_run" in line)
                print(lines[index], lines[index+2], flush=True)

        run("03_scripts/init_database.sql")
        run("03_scripts/bronze/ddl_bronze.sql")
        run("03_scripts/bronze/proc_load_bronze.sql", "EXEC bronze.load_bronze;")
        for path in sorted((ROOT / "04_tests").glob("profile_bronze_*.sql")):
            run(path.relative_to(ROOT))
        run("03_scripts/silver/ddl_silver.sql")
        run("03_scripts/silver/proc_load_silver.sql", "EXEC silver.load_silver;")
        run("04_tests/quality_checks_silver.sql")
        run("03_scripts/gold/ddl_gold.sql")
        run("04_tests/quality_checks_gold.sql")
        if not args.skip_baseline:
            run("04_tests/sample_baseline.sql")
        for path in sorted((ROOT / "03_scripts/analysis").glob("*.sql")):
            run(path.relative_to(ROOT))
        print("Clean rebuild passed. Review exceptions separately.")
    finally:
        docker("stop", "-t", "10", cid)


if __name__ == "__main__":
    try:
        main()
    except subprocess.CalledProcessError as error:
        raise SystemExit(error.stdout.decode(errors="replace")[-1500:]) from None
