#!/bin/zsh
# Double-click this file on a Mac. It starts SQL Server in Docker for the Data Warehouse project.
# SQL Server reads the CSV copies under /sql/dwh_project/01_datasets in Docker.
CONTAINER="sql-dwh-project"
PKG="dwh_project"

cd "$(dirname "$0")"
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

# Put the package files where the scripts look.
docker exec -u root "$TARGET" mkdir -p "/sql/$PKG"
docker cp "$PKG_DIR/01_datasets" "$TARGET:/sql/$PKG/" 2>/dev/null || for d in "$PKG_DIR/01_datasets"; do docker cp "$d" "$TARGET:/sql/$PKG/"; done
docker exec -u root "$TARGET" chown -R mssql:root /sql

# BULK INSERT can skip a final row ending in an empty field without CRLF.
# Add a terminator only to unterminated copies inside the container.
docker exec -u mssql "$TARGET" sh -c '
set -eu
for file in /sql/dwh_project/01_datasets/source_*/*.csv; do
    [ -s "$file" ] || exit 1
    if [ -n "$(tail -c 1 "$file")" ]; then
        printf "\r\n" >> "$file"
    fi
done
' || { echo "Could not prepare CSV line endings."; exit 1; }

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
