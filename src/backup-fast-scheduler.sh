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
record_pitr_target() {
  local backup_class=$1
  local target

  target=$(runuser -u postgres -- env \
    PGHOST=/var/run/postgresql PGPORT=5432 PGUSER=postgres \
    PGPASSWORD="${PGPASSWORD:-}" \
    psql -At -d postgres -c \
    "select to_char(clock_timestamp(), 'YYYY-MM-DD HH24:MI:SS.USOF');")

  runuser -u postgres -- env \
    PGHOST=/var/run/postgresql PGPORT=5432 PGUSER=postgres \
    PGPASSWORD="${PGPASSWORD:-}" \
    psql -v ON_ERROR_STOP=1 -d postgres -c \
    "create table if not exists pgbackrest_ci_pitr_marker (created_at timestamptz not null); \
     insert into pgbackrest_ci_pitr_marker values (clock_timestamp()); \
     select pg_switch_wal();" >/dev/null

  printf '%s\n' "$target" > "/var/lib/pgbackrest/status/last-pitr-target-$backup_class"
  echo "PITR target for $backup_class: $target"
}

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
  record_pitr_target "$backup_class"
done

echo "Accelerated backup schedule completed."
