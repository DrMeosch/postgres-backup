#!/usr/bin/env bash
set -Eeuo pipefail

backup_type=${1:?usage: backup-runner.sh incr|full [initial]}
case "$backup_type" in
  incr|full) ;;
  *) echo "Unsupported backup type: $backup_type" >&2; exit 2 ;;
esac

status_dir=/var/lib/pgbackrest/status
mkdir -p "$status_dir"
exec 9>/var/run/pgbackrest-backup.lock

if ! flock -n 9; then
  echo "A pgBackRest job is already running; skipping $backup_type backup."
  exit 0
fi

started=$(date -u +%s)
echo "Starting $backup_type backup at $(date -u --iso-8601=seconds)."

pgbackrest_cmd=(pgbackrest --stanza=main --type="$backup_type" backup)
run_backup() {
  if [[ "$(id -u)" == 0 ]]; then
    runuser -u postgres -- env PGPASSWORD="${PGPASSWORD:-}" "${pgbackrest_cmd[@]}"
  else
    env PGPASSWORD="${PGPASSWORD:-}" "${pgbackrest_cmd[@]}"
  fi
}

if run_backup; then
  printf '%s\n' "$started" > "$status_dir/last-success-$backup_type"
  printf '%s\n' "$started" > "$status_dir/last-success"
  echo "Completed $backup_type backup at $(date -u --iso-8601=seconds)."
else
  printf '%s\n' "$started" > "$status_dir/last-failure-$backup_type"
  message="pgBackRest $backup_type backup failed on $(hostname) at $(date -u --iso-8601=seconds)"
  echo "$message" >&2
  if [[ -n "${BACKUP_ALERT_WEBHOOK:-}" ]]; then
    curl --fail --silent --show-error --max-time 10 \
      --data-urlencode "text=$message" \
      "$BACKUP_ALERT_WEBHOOK" >/dev/null || echo "Backup alert failed" >&2
  fi
  exit 1
fi
