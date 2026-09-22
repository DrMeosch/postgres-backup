#!/usr/bin/env bash
set -Eeuo pipefail

export PGHOST=/var/run/postgresql
export PGPORT=5432
export PGUSER=postgres

echo "Preparing backup directories..."

mkdir -p \
  /var/lib/pgbackrest \
  /var/spool/pgbackrest \
  /var/log/pgbackrest \
  /etc/cron.d

chown -R postgres:postgres \
  /var/lib/pgbackrest \
  /var/spool/pgbackrest \
  /var/log/pgbackrest

echo "Waiting for PostgreSQL..."

until runuser -u postgres -- pg_isready \
  --host=/var/run/postgresql \
  --port=5432 \
  --username=postgres \
  >/dev/null 2>&1; do
  sleep 2
done

echo "PostgreSQL is available."

if ! runuser -u postgres -- env PGPASSWORD="${PGPASSWORD}" pgbackrest \
  --stanza=main \
  info >/dev/null 2>&1; then
  echo "Creating pgBackRest stanza..."

  runuser -u postgres -- env PGPASSWORD="${PGPASSWORD}" pgbackrest \
    --stanza=main \
    stanza-create

  echo "Running initial full backup..."

  /usr/local/bin/backup-runner.sh full initial
fi

echo "Checking pgBackRest configuration..."

runuser -u postgres -- env PGPASSWORD="${PGPASSWORD}" pgbackrest \
  --stanza=main \
  check

echo "Installing cron schedule..."

cp /etc/pgbackrest/backup-cron /etc/cron.d/pgbackrest
chmod 0644 /etc/cron.d/pgbackrest

echo "Available backups:"

runuser -u postgres -- env PGPASSWORD="${PGPASSWORD}" pgbackrest \
  --stanza=main \
  info

echo "Starting cron..."

exec cron -f
