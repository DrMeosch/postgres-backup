#!/usr/bin/env bash
set -Eeuo pipefail

run_as_postgres() {
  if [[ "$(id -u)" == 0 ]]; then
    runuser -u postgres -- env PGPASSWORD="${PGPASSWORD:-}" "$@"
  else
    env PGPASSWORD="${PGPASSWORD:-}" "$@"
  fi
}

backup_info=$(run_as_postgres pgbackrest --stanza=main info)
today=$(date -u +%F)
latest_full_date=$(awk '
  /^[[:space:]]+full backup:/ { in_full=1; next }
  /^[[:space:]]+(full|diff|incr) backup:/ { in_full=0 }
  in_full && /timestamp start\/stop:/ { latest=$3 }
  END { print latest }
' <<<"$backup_info")

if [[ "$latest_full_date" == "$today" ]]; then
  echo "A full backup already exists for $today; no catch-up backup required."
  exit 0
fi

if [[ -n "$latest_full_date" ]]; then
  echo "Latest full backup is from $latest_full_date; running today's catch-up full backup."
else
  echo "No full backup exists; running the initial full backup."
fi

/usr/local/bin/backup-runner.sh full startup-catchup
