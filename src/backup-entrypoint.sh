#!/usr/bin/env bash
set -Eeuo pipefail

export PGHOST=/var/run/postgresql
export PGPORT=5432
export PGUSER=postgres
export PGPASSFILE=/var/lib/postgresql/.pgpass

if [[ "$(id -u)" == 0 && -n "${POSTGRES_UID:-}" ]]; then
  [[ "$POSTGRES_UID" =~ ^[0-9]+$ ]] || { echo "POSTGRES_UID must be numeric" >&2; exit 2; }
  current_uid=$(id -u postgres)
  if [[ "$current_uid" != "$POSTGRES_UID" ]]; then
    usermod -u "$POSTGRES_UID" postgres
  fi
fi

if [[ "$(id -u)" == 0 && -n "${POSTGRES_GID:-}" ]]; then
  [[ "$POSTGRES_GID" =~ ^[0-9]+$ ]] || { echo "POSTGRES_GID must be numeric" >&2; exit 2; }
  current_gid=$(id -g postgres)
  if [[ "$current_gid" != "$POSTGRES_GID" ]]; then
    groupmod -g "$POSTGRES_GID" postgres
  fi
fi

if [[ "$(id -u)" == 0 ]]; then
  [[ -n "${PGPASSWORD:-}" ]] || {
    echo "PGPASSWORD must be set to create /var/lib/postgresql/.pgpass" >&2
    exit 2
  }

  pgpass_password=${PGPASSWORD//\\/\\\\}
  pgpass_password=${pgpass_password//:/\\:}
  pgpass_tmp=$(mktemp /var/lib/postgresql/.pgpass.XXXXXX)
  printf '*:*:*:%s\n' "$pgpass_password" >"$pgpass_tmp"
  chown postgres:postgres "$pgpass_tmp"
  chmod 600 "$pgpass_tmp"
  mv -f "$pgpass_tmp" /var/lib/postgresql/.pgpass

  postgres_home=$(getent passwd postgres | cut -d: -f6)
  postgres_profile="$postgres_home/.bash_profile"
  touch "$postgres_profile"
  sed -i '/^[[:space:]]*export PGPASSWORD=/d' "$postgres_profile"
  printf -v pgpassword_export 'export PGPASSWORD=%q\n' "$PGPASSWORD"
  printf '%s' "$pgpassword_export" >>"$postgres_profile"
  chown postgres:postgres "$postgres_profile"
  chmod 600 "$postgres_profile"
fi

echo "Preparing backup directories..."

mkdir -p \
  /data/pgbackrest \
  /data/spool \
  /data/log \
  /etc/cron.d

chown -R postgres:postgres \
  /data/pgbackrest \
  /data/spool \
  /data/log

echo "Waiting for PostgreSQL..."

until runuser -u postgres -- pg_isready \
  --host=/var/run/postgresql \
  --port=5432 \
  --username=postgres \
  >/dev/null 2>&1; do
  sleep 2
done

echo "PostgreSQL is available."

archive_info_missing=false
if [[ ! -f /data/pgbackrest/archive/main/archive.info \
  && ! -f /data/pgbackrest/archive/main/archive.info.copy ]]; then
  archive_info_missing=true
fi

if [[ "$archive_info_missing" == true ]]; then
  echo "Creating pgBackRest stanza..."

  runuser -u postgres -- env PGPASSWORD="${PGPASSWORD}" pgbackrest \
    --stanza=main \
    stanza-create

fi

/usr/local/bin/backup-catchup.sh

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
