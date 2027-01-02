#!/bin/zsh
# Double-click this file on a Mac. It starts SQL Server in Docker for the Data Warehouse project.
# SQL Server reads the CSV copies under /sql/dwh_project/01_datasets in Docker.
CONTAINER="sql-dwh-project"
PKG="dwh_project"

cd "$(dirname "$0")" || exit 1
PKG_DIR="$(cd ../.. && pwd)"
PATH="/Applications/Docker.app/Contents/Resources/bin:/usr/local/bin:$PATH"
pause() { echo; read -k 1 -s "?Press any key to close."; echo; }

if ! docker info >/dev/null 2>&1; then
  echo "Docker Desktop is not running. Start Docker Desktop, wait for the whale icon, then double-click this file again."
  pause; exit 1
fi

# Start the SQL Server container for this project
echo "Starting SQL Server..."

docker compose up -d sql || {
  echo "Failed to start SQL Server."
  echo "Check Docker Desktop and your .env configuration."
  pause
  exit 1
}

TARGET="$CONTAINER"

sql() {
  docker compose exec -T sql sh -c '
    export SQLCMDPASSWORD="$MSSQL_SA_PASSWORD"

    exec /opt/mssql-tools18/bin/sqlcmd \
      -S localhost \
      -U sa \
      -C \
      -b \
      -l 5 \
      -h -1 \
      -Q "$1"
  ' sh "$1"
}
printf "Waiting for SQL Server "
for i in {1..120}; do sql "SELECT 1" >/dev/null && break; printf "."; sleep 2; done; echo
if ! sql "SELECT 1" >/dev/null; then
  echo "SQL Server did not answer. Open Docker Desktop, click the container $TARGET and read its log. The usual reason: Rosetta is off (section Mac: Docker in the guide)."
  pause; exit 1
fi

# Check all six local files before replacing any container copies.
files=(
    source_crm/cust_info.csv source_crm/prd_info.csv source_crm/sales_details.csv
    source_erp/CUST_AZ12.csv source_erp/LOC_A101.csv source_erp/PX_CAT_G1V2.csv
)
for file in "${files[@]}"; do
    [[ -s "$PKG_DIR/01_datasets/$file" ]] || {
        echo "Missing or empty CSV: 01_datasets/$file"
        exit 1
    }
done
dest="/sql/$PKG/01_datasets"
docker exec -u root "$TARGET" mkdir -p "$dest/source_crm" "$dest/source_erp" || exit 1
for file in "${files[@]}"; do
    docker cp "$PKG_DIR/01_datasets/$file" "$TARGET:$dest/$file" || exit 1
    docker exec -u root "$TARGET" chown mssql:root "$dest/$file" || exit 1
done

# BULK INSERT can skip a final row ending in an empty field without CRLF.
# Add a terminator only to unterminated copies inside the container.
docker exec -u mssql "$TARGET" sh -c '
set -eu
for name in "$@"; do
    file="/sql/dwh_project/01_datasets/$name"
    [ -s "$file" ] || exit 1
    if [ -n "$(tail -c 1 "$file")" ]; then
        printf "\r\n" >> "$file"
    fi
done
' sh "${files[@]}" || { echo "Could not prepare CSV line endings."; exit 1; }

print -r -- 'Ready. CSV files are under /sql/dwh_project/01_datasets/'
echo "Run 03_scripts/init_database.sql first, then build the warehouse like in the project."
echo "----------------------------------------"
echo "SQL Server connection details"
echo "----------------------------------------"
echo "Server: localhost"
echo "Port: 1433"
echo "User: sa"
echo "Password: Use the password in your local .env file."
echo "----------------------------------------"
pause
