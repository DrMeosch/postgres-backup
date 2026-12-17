#!/usr/bin/env bash
set -Eeuo pipefail

postgres_profile=/var/lib/postgresql/.bash_profile
if [[ "$(id -u)" != 0 && -r "$postgres_profile" ]]; then
  # Cron does not start a login shell, so load the credentials written by the entrypoint.
  # shellcheck source=/dev/null
  source "$postgres_profile"
fi

backup_type=${1:?usage: backup-runner.sh incr|full [initial]}
backup_class=${2:-$backup_type}
case "$backup_type" in
  incr|full) ;;
  *) echo "Unsupported backup type: $backup_type" >&2; exit 2 ;;
esac

status_dir=/data/pgbackrest/status
mkdir -p "$status_dir"
exec 9>"$status_dir/pgbackrest-backup.lock"

if ! flock -n 9; then
  echo "A pgBackRest job is already running; skipping $backup_type backup."
  exit 0
fi

started=$(date -u +%s)
echo "Starting $backup_type backup at $(date -u --iso-8601=seconds)."

export PGPASSFILE=${PGPASSFILE:-/var/lib/postgresql/.pgpass}

pgbackrest_cmd=(pgbackrest --stanza=main --type="$backup_type" backup)
run_pgbackrest() {
  local -a command=("$@")

  if [[ "$(id -u)" == 0 ]]; then
    if [[ -n "${PGPASSWORD:-}" ]]; then
      runuser -u postgres -- env PGPASSFILE="$PGPASSFILE" PGPASSWORD="$PGPASSWORD" "${command[@]}"
    else
      runuser -u postgres -- env PGPASSFILE="$PGPASSFILE" "${command[@]}"
    fi
  else
    if [[ -n "${PGPASSWORD:-}" ]]; then
      env PGPASSFILE="$PGPASSFILE" PGPASSWORD="$PGPASSWORD" "${command[@]}"
    else
      env PGPASSFILE="$PGPASSFILE" "${command[@]}"
    fi
  fi
}

run_backup() {
  run_pgbackrest "${pgbackrest_cmd[@]}"
}

latest_backup_label() {
  local info_command=(pgbackrest --stanza=main info)
  run_pgbackrest "${info_command[@]}" |
    awk '/^[[:space:]]+(full|diff|incr) backup:/ { label=$3 } END { print label }'
}

# A stop signals the whole process group, so pgBackRest ends as well. Waiting
# for it before exiting keeps it from outliving this script. An interrupted
# backup is neither a success nor a failure: no status is recorded and no
# alert is sent.
trap 'echo "Interrupted by SIGTERM; no status recorded." >&2; exit 143' TERM

if run_backup; then
  label=$(latest_backup_label)
  printf '%s\n' "$started" > "$status_dir/last-success-$backup_type"
  printf '%s\n' "$started" > "$status_dir/last-success-$backup_class"
  printf '%s\n' "$label" > "$status_dir/last-success-label-$backup_class"
  printf '%s\n' "$started" > "$status_dir/last-success"
  echo "Completed $backup_type backup at $(date -u --iso-8601=seconds)."
else
  printf '%s\n' "$started" > "$status_dir/last-failure-$backup_type"
  printf '%s\n' "$started" > "$status_dir/last-failure-$backup_class"
  message="pgBackRest $backup_type backup failed on $(hostname) at $(date -u --iso-8601=seconds)"
  echo "$message" >&2
  if [[ -n "${BACKUP_ALERT_WEBHOOK:-}" ]]; then
    curl --fail --silent --show-error --max-time 10 \
      --data-urlencode "text=$message" \
      "$BACKUP_ALERT_WEBHOOK" >/dev/null || echo "Backup alert failed" >&2
  fi
  exit 1
fi
