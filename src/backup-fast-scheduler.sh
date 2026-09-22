#!/usr/bin/env bash
set -Eeuo pipefail

# Accelerated schedule used only by CI. Standard cron cannot schedule seconds.
jitter_seconds=${JITTER_SECONDS:-2}
declare -a schedule=(
  'hourly incr 10'
  'daily full 60'
  'weekly full 120'
  'monthly full 180'
)

started=$(date +%s)
for entry in "${schedule[@]}"; do
  read -r backup_class backup_type due_seconds <<<"$entry"
  elapsed=$(( $(date +%s) - started ))
  wait_seconds=$((due_seconds - elapsed))
  (( wait_seconds > 0 )) && sleep "$wait_seconds"

  if (( jitter_seconds > 0 )); then
    sleep "$((RANDOM % (jitter_seconds + 1)))"
  fi

  echo "Running accelerated $backup_class backup."
  /usr/local/bin/backup-runner.sh "$backup_type" "$backup_class"
done

echo "Accelerated backup schedule completed."
