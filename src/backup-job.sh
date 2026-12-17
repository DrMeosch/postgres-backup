#!/usr/bin/env bash
set -Eeuo pipefail

# Entry point of every scheduled job: runs backup-runner.sh with its output on
# the container log, prefixed with the job and run time, and appended unchanged
# to /data/log/cron-<type>.log.

job=${1:?usage: backup-job.sh JOB incr|full}
backup_type=${2:?usage: backup-job.sh JOB incr|full}
[[ "$job" =~ ^[a-z0-9-]+$ ]] || { echo "Invalid job name: $job" >&2; exit 2; }
case "$backup_type" in
  incr|full) ;;
  *) echo "Unsupported backup type: $backup_type" >&2; exit 2 ;;
esac

run=$(date -u +%Y%m%dT%H%M%SZ)

# cronn signals the whole process group when it stops. The tee and sed pair
# ignores SIGTERM and ends at EOF, so the last lines of an interrupted backup
# still reach the log file and the container log.
exec > >(trap '' TERM; tee -a "/data/log/cron-$backup_type.log" | sed -u "s/^/[$job $run] /") 2>&1

exec /usr/local/bin/backup-runner.sh "$backup_type"
