#!/usr/bin/env bash
# Checks the entrypoint's process handling in a built image, without
# PostgreSQL: pg_isready and pgbackrest are replaced by stubs.
#
#   test-entrypoint.sh IMAGE
#
# 1. A stop during the startup catch-up backup reaches the backup, waits for
#    it, exits 143 and records neither a success nor a failure.
# 2. cronn exiting on its own (for example because the job file is invalid;
#    cronn then exits 0) stops the container with a non-zero status.
# 3. A stop while cronn runs ends the container with status 0.
set -Eeuo pipefail

image=${1:?usage: test-entrypoint.sh IMAGE}
prefix=${TEST_CONTAINER_PREFIX:-pgbackup-entrypoint-test}
containers=()

cleanup() {
  if ((${#containers[@]})); then
    docker rm -f "${containers[@]}" >/dev/null 2>&1 || true
  fi
}
trap cleanup EXIT

fail() {
  echo "FAIL: $*" >&2
  local name
  for name in "${containers[@]}"; do
    echo "--- log of $name" >&2
    docker logs "$name" >&2 2>&1 || true
  done
  exit 1
}

# start NAME [SETUP]: run the entrypoint with stubbed tools. SETUP is shell
# code run before the entrypoint starts. $STUB_FULL_TODAY says whether the
# stubbed `pgbackrest info` reports a full backup made today.
start() {
  local name=$prefix-$1 setup=${2:-}
  containers+=("$name")
  docker rm -f "$name" >/dev/null 2>&1 || true
  docker run -d --name "$name" \
    -e PGPASSWORD=entrypoint-test-password \
    -e STUB_FULL_TODAY="${STUB_FULL_TODAY:-no}" \
    --entrypoint sh "$image" -c '
set -e
mkdir /stub
cat >/stub/pg_isready <<"EOF"
#!/bin/sh
exit 0
EOF
cat >/stub/pgbackrest <<"EOF"
#!/bin/sh
case " $* " in
  *" backup "*)
    echo "stub pgbackrest: backup running"
    trap "echo stub pgbackrest: terminated; exit 63" TERM
    sleep 600 &
    wait
    ;;
  *" info "*)
    if [ "$STUB_FULL_TODAY" = yes ]; then
      echo "        full backup: 20000101-000000F"
      echo "            timestamp start/stop: $(date -u +%F) 00:00:00+00 / $(date -u +%F) 00:00:05+00"
    fi
    ;;
esac
exit 0
EOF
chmod 0755 /stub/pg_isready /stub/pgbackrest
export PATH=/stub:$PATH
'"$setup"'
exec /usr/local/bin/backup-entrypoint.sh' >/dev/null
}

wait_for_log() {
  local name=$1 pattern=$2
  for _ in $(seq 1 60); do
    if docker logs "$name" 2>&1 | grep -q -- "$pattern"; then
      return 0
    fi
    sleep 1
  done
  docker logs "$name" >&2 || true
  fail "$name never logged: $pattern"
}

stop_seconds() {
  local began=$SECONDS
  docker stop --time 30 "$1" >/dev/null
  echo "$((SECONDS - began))"
}

exit_code() {
  docker inspect --format '{{.State.ExitCode}}' "$1"
}

echo "1. stop during the startup catch-up backup"
name=$prefix-catchup
STUB_FULL_TODAY=no start catchup
wait_for_log "$name" "stub pgbackrest: backup running"
seconds=$(stop_seconds "$name")
[[ "$(exit_code "$name")" == 143 ]] || fail "exit code $(exit_code "$name"), want 143"
((seconds < 10)) || fail "stop took ${seconds}s, want under 10s"
logs=$(docker logs "$name" 2>&1)
grep -q "stub pgbackrest: terminated" <<<"$logs" || fail "pgBackRest was not signalled"
grep -q "Interrupted by SIGTERM; no status recorded" <<<"$logs" || fail "runner did not report the interruption"
if docker cp "$name:/data/pgbackrest/status" - | tar -t | grep -q 'last-\(success\|failure\)'; then
  fail "an interrupted backup recorded a status"
fi
if grep -q "Starting cronn" <<<"$logs"; then
  fail "cronn started after the interrupted catch-up"
fi
echo "ok: exit 143 after ${seconds}s, nothing recorded"

echo "2. cronn exits on its own"
name=$prefix-badconfig
STUB_FULL_TODAY=yes start badconfig "printf 'jobs: [oops\\n' >/etc/pgbackrest/backup-jobs.yml"
status=$(docker wait "$name")
[[ "$status" != 0 ]] || fail "container exited 0 although cronn could not start"
grep -q "cronn exited unexpectedly" <<<"$(docker logs "$name" 2>&1)" || fail "no explanation in the log"
echo "ok: container exited with status $status"

echo "3. stop while cronn runs"
name=$prefix-running
STUB_FULL_TODAY=yes start running
wait_for_log "$name" "INFO  first:"
seconds=$(stop_seconds "$name")
[[ "$(exit_code "$name")" == 0 ]] || fail "exit code $(exit_code "$name"), want 0"
((seconds < 10)) || fail "stop took ${seconds}s, want under 10s"
echo "ok: clean stop after ${seconds}s"
