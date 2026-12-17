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
  /data/log

chown -R postgres:postgres \
  /data/pgbackrest \
  /data/spool \
  /data/log

# cronn reads every CRONN_* variable, so only the dashboard settings below are
# supported; drop anything else rather than let a stray variable change the
# scheduler (for example by resuming interrupted jobs).
for name in $(compgen -e CRONN_); do
  case "$name" in
    CRONN_WEB_ENABLED|CRONN_WEB_ADDRESS|CRONN_WEB_BASE_URL|CRONN_WEB_PASSWORD_HASH)
      [[ -n "${!name}" ]] || unset "$name"
      ;;
    *)
      echo "Ignoring unsupported variable $name" >&2
      unset "$name"
      ;;
  esac
done

case "${CRONN_WEB_ENABLED:-false}" in
  true)
    # shellcheck disable=SC2016 # the dollar signs are literal regex characters
    bcrypt_hash_re='^\$2[aby]\$[0-9]{2}\$[./A-Za-z0-9]{53}$'
    [[ "${CRONN_WEB_PASSWORD_HASH:-}" =~ $bcrypt_hash_re ]] || {
      echo "CRONN_WEB_PASSWORD_HASH must be a bcrypt hash when CRONN_WEB_ENABLED=true" >&2
      exit 2
    }
    # Host networking exposes every interface, so default to loopback only.
    export CRONN_WEB_ADDRESS=${CRONN_WEB_ADDRESS:-127.0.0.1:8080}
    # Job history is disposable and stays off the NFS-backed /data, where
    # SQLite locking is unreliable.
    export CRONN_WEB_DB_PATH=/var/lib/cronn/cronn.db
    mkdir -p /var/lib/cronn
    chown postgres:postgres /var/lib/cronn
    echo "Web dashboard enabled on $CRONN_WEB_ADDRESS"
    ;;
  false)
    unset CRONN_WEB_ENABLED CRONN_WEB_ADDRESS CRONN_WEB_BASE_URL CRONN_WEB_PASSWORD_HASH
    ;;
  *)
    echo "CRONN_WEB_ENABLED must be true or false" >&2
    exit 2
    ;;
esac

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

echo "Available backups:"

runuser -u postgres -- env PGPASSWORD="${PGPASSWORD}" pgbackrest \
  --stanza=main \
  info

echo "Starting cronn..."

# Jobs inherit this environment, including TZ, so they label backups like the
# manual commands do; the schedule itself is pinned to UTC in backup-jobs.yml.
# PGPASSWORD is dropped so that, as under cron, jobs authenticate through
# .pgpass and the profile the runner loads.
cronn_cmd=(
  env -u PGPASSWORD
  HOME="$(getent passwd postgres | cut -d: -f6)"
  /usr/local/bin/cronn
  --file=/etc/pgbackrest/backup-jobs.yml
  --dedup
  --log.enabled
  # A dashboard user must not be able to run arbitrary commands as postgres.
  --web.disable-command-edit
)
if [[ "$(id -u)" == 0 ]]; then
  cronn_cmd=(setpriv --reuid=postgres --regid=postgres --init-groups "${cronn_cmd[@]}")
fi

# tini is PID 1: it forwards SIGTERM to cronn and reaps the processes that
# jobs leave behind, which cronn does not. Without it a stop waits for
# defunct pgBackRest helpers until cronn's 5 second kill timeout.
exec tini -- "${cronn_cmd[@]}"
