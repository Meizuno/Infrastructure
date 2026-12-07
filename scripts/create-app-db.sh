#!/usr/bin/env bash
# Creates one app's login role and database on the RUNNING cluster — what
# postgres/init/01-init.sh does, but that only runs on a fresh volume.
#
#   ./scripts/create-app-db.sh <database> <role> <PASSWORD_VARIABLE>
#   ./scripts/create-app-db.sh advisor advisor_user ADVISOR_DB_PASSWORD
#
# The password is read from .env by its variable name, so it never appears on
# a command line or in shell history, and is passed to psql as a variable.
# Idempotent: an existing role or database is left as it is.
set -euo pipefail

cd "$(dirname "$0")/.."

if [[ $# -ne 3 ]]; then
  echo "usage: $0 <database> <role> <PASSWORD_VARIABLE>" >&2
  exit 2
fi
db="$1" role="$2" var="$3"

for name in "$db" "$role"; do
  if [[ ! "$name" =~ ^[a-z_][a-z0-9_]*$ ]]; then
    echo "not a plain lowercase identifier: $name" >&2
    exit 2
  fi
done

password="$(grep -E "^${var}=" .env | tail -n1 | cut -d= -f2-)"
if [[ -z "$password" ]]; then
  echo "$var is not set in .env (./scripts/secrets.sh edit, then decrypt)" >&2
  exit 1
fi
superuser="$(grep -E '^POSTGRES_SUPERUSER=' .env | tail -n1 | cut -d= -f2-)"

psql_admin() {
  docker compose exec -T postgres psql -v ON_ERROR_STOP=1 -U "$superuser" -d "$superuser" "$@"
}

# The role, with its password as a psql variable (:'pass' quotes it).
psql_admin -v role="$role" -v pass="$password" <<'SQL'
SELECT format('CREATE ROLE %I LOGIN PASSWORD %L', :'role', :'pass')
WHERE NOT EXISTS (SELECT FROM pg_roles WHERE rolname = :'role') \gexec
SQL

if ! psql_admin -tA -c "SELECT 1 FROM pg_database WHERE datname = '${db}'" | grep -q 1; then
  psql_admin -c "CREATE DATABASE \"${db}\" OWNER \"${role}\""
  echo "created database: ${db} (owner ${role})"
else
  echo "database ${db} already exists"
fi

# Confine the role to its own database, as postgres/init does.
psql_admin -c "REVOKE CONNECT ON DATABASE \"${db}\" FROM PUBLIC"
psql_admin -c "GRANT CONNECT ON DATABASE \"${db}\" TO \"${role}\""
