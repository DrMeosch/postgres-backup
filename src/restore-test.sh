#!/usr/bin/env bash
set -Eeuo pipefail

mode=${1:-immediate}
target=${RESTORE_TEST_PATH:-/tmp/pgbackrest-restore}
socket_dir=${RESTORE_TEST_SOCKET:-/tmp/pgbackrest-restore-socket}
port=${RESTORE_TEST_PORT:-55432}

case "$mode" in
  immediate)
    restore_args=(--type=immediate --target-action=promote)
    ;;
  pitr)
    [[ -n "${PITR_TARGET:-}" ]] || { echo 'PITR_TARGET is required for pitr mode' >&2; exit 2; }
    restore_args=(--type=time --target="$PITR_TARGET" --target-action=promote)
    ;;
  *) echo "usage: restore-test.sh immediate|pitr" >&2; exit 2 ;;
esac

if [[ -n "${RESTORE_SET:-}" ]]; then
  restore_args+=(--set="$RESTORE_SET")
fi

[[ "$target" == /tmp/* && "$target" != /tmp/ ]] || {
  echo 'RESTORE_TEST_PATH must be a disposable directory below /tmp' >&2
  exit 2
}
[[ "$socket_dir" == /tmp/* && "$socket_dir" != /tmp/ ]] || {
  echo 'RESTORE_TEST_SOCKET must be a directory below /tmp' >&2
  exit 2
}

rm -rf "$target" "$socket_dir"
mkdir -p "$target" "$socket_dir"
chown postgres:postgres "$target" "$socket_dir"

exclude_args=()
if [[ -n "${RESTORE_DB_EXCLUDE:-}" ]]; then
  IFS=',' read -ra excluded <<< "$RESTORE_DB_EXCLUDE"
  for database in "${excluded[@]}"; do
    [[ -n "$database" ]] && exclude_args+=("--db-exclude=$database")
  done
fi

run_as_postgres() {
  if [[ "$(id -u)" == 0 ]]; then
    runuser -u postgres -- env PGPASSWORD="${PGPASSWORD:-}" "$@"
  else
    "$@"
  fi
}

run_as_postgres pgbackrest --stanza=main --pg1-path="$target" \
  "${restore_args[@]}" "${exclude_args[@]}" restore

run_as_postgres pg_ctl -D "$target" -o "-k $socket_dir -p $port" -w start
cleanup() { run_as_postgres pg_ctl -D "$target" -m fast -w stop >/dev/null 2>&1 || true; }
trap cleanup EXIT

run_as_postgres env PGHOST="$socket_dir" PGPORT="$port" PGUSER=postgres \
  PGPASSWORD="${PGPASSWORD:-}" psql -d postgres -v ON_ERROR_STOP=1 \
  -c 'select current_database(), current_timestamp;' >/dev/null

echo "Restore verification succeeded ($mode)."
