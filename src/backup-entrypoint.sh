#!/usr/bin/env bash
set -Eeuo pipefail

# As PID 1 this script would ignore SIGTERM and never reap the processes that
# backup jobs leave behind, so run it under tini. Under an init that is
# already present (for example `docker run --init`) this is skipped.
if [[ "$$" == 1 ]]; then
  exec tini -- "$0" "$@"
fi

# A stop during the startup steps or while cronn runs must reach the running
# backup. Each step runs in the background and is waited for, because bash only
# handles a trapped signal once the foreground command has finished.
child=
child_target=
stopping=false
# shellcheck disable=SC2329 # invoked through the trap below
on_stop() {
  trap '' TERM INT
  stopping=true
  if [[ -n "$child" ]]; then
    kill -TERM -- "$child_target" 2>/dev/null || kill -TERM "$child" 2>/dev/null || true
  fi
}
trap on_stop TERM INT

# wait_for_child sets child_status to the exit status of the current child.
wait_for_child() {
  child_status=0
  while :; do
    wait "$child" && child_status=0 || child_status=$?
    kill -0 "$child" 2>/dev/null || break
  done
  child=
  child_target=
}

# run_step runs a startup command in its own process group, so a stop signals
# everything it started (pgBackRest included) and the step ends before this
# script exits with 143. No backup status is recorded for an interrupted step.
run_step() {
  if [[ "$stopping" == true ]]; then
    exit 143
  fi
  local group
  setsid "$@" &
  child=$!
  child_target=-$child
  group=$child
  wait_for_child
  # The step's own process can end first (a stop kills it at once) while the
  # backup it started is still shutting down, so wait for the whole group.
  while kill -0 -- "-$group" 2>/dev/null; do
    sleep 0.2
  done
  if [[ "$stopping" == true ]]; then
    echo "Stopped by signal during startup." >&2
    exit 143
  fi
  return "$child_status"
}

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

# Compose passes unset dashboard settings as empty strings, and an empty value
# would override cronn's own default.
for name in CRONN_WEB_ENABLED CRONN_WEB_ADDRESS CRONN_WEB_BASE_URL CRONN_WEB_PASSWORD_HASH; do
  [[ -n "${!name:-}" ]] || unset "$name"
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

until run_step runuser -u postgres -- pg_isready \
  --host=/var/run/postgresql \
  --port=5432 \
  --username=postgres \
  >/dev/null 2>&1; do
  run_step sleep 2
done

echo "PostgreSQL is available."

archive_info_missing=false
if [[ ! -f /data/pgbackrest/archive/main/archive.info \
  && ! -f /data/pgbackrest/archive/main/archive.info.copy ]]; then
  archive_info_missing=true
fi

if [[ "$archive_info_missing" == true ]]; then
  echo "Creating pgBackRest stanza..."

  run_step runuser -u postgres -- env PGPASSWORD="${PGPASSWORD}" pgbackrest \
    --stanza=main \
    stanza-create

fi

run_step /usr/local/bin/backup-catchup.sh

# The catch-up runs as root and creates the lock and status files; the scheduled
# jobs run as postgres and must be able to write them.
run_step mkdir -p /data/pgbackrest/status
run_step chown -R postgres:postgres /data/pgbackrest/status

echo "Checking pgBackRest configuration..."

run_step runuser -u postgres -- env PGPASSWORD="${PGPASSWORD}" pgbackrest \
  --stanza=main \
  check

echo "Available backups:"

run_step runuser -u postgres -- env PGPASSWORD="${PGPASSWORD}" pgbackrest \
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

if [[ "$stopping" == true ]]; then
  exit 143
fi

# cronn handles SIGTERM itself (it stops running jobs, then exits), so only
# cronn is signalled here, not its process group.
"${cronn_cmd[@]}" &
child=$!
child_target=$child
# A stop that arrived before child was set had nothing to forward to.
if [[ "$stopping" == true ]]; then
  kill -TERM "$child" 2>/dev/null || true
fi
wait_for_child
cronn_status=$child_status

if [[ "$stopping" == true ]]; then
  exit "$cronn_status"
fi

# cronn exits 0 when it cannot load its job file, which would leave a container
# that runs but never schedules a backup. Treat any exit not caused by a stop
# as a failure so the container stops and is restarted or reported.
echo "cronn exited unexpectedly with status $cronn_status; no backups are scheduled." >&2
exit "$((cronn_status == 0 ? 1 : cronn_status))"
