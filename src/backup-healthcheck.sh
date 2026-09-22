#!/usr/bin/env bash
set -Eeuo pipefail

status_file=/var/lib/pgbackrest/status/last-success
[[ -s "$status_file" ]] || { echo "No successful backup recorded" >&2; exit 1; }

last=$(<"$status_file")
now=$(date -u +%s)
if ! [[ "$last" =~ ^[0-9]+$ ]] || (( now - last > 26 * 3600 )); then
  echo "Last successful backup is older than 26 hours" >&2
  exit 1
fi

echo "Backup status is current"
