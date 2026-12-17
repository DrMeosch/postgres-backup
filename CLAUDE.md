# Project instructions

This repository builds and operates a PostgreSQL physical-backup service based
on pgBackRest. The backup container mounts a PostgreSQL data directory, WAL
socket, pgBackRest repository, spool directory, and log directory. It performs
backups through pgBackRest and never creates logical per-database backups.

`src/docker-compose.yml` is a self-contained development/test stack containing
PostgreSQL and the backup container. The production-oriented deployment is
documented in `README.md`: PostgreSQL runs on the host, while the backup-only
container mounts the host data directory, Unix socket, and an NFS-backed
repository.

## Operating model

- PostgreSQL uses the `main` pgBackRest stanza.
- The schedule is hourly incremental backups at minute 10, daily full backups
  at 02:00 UTC, weekly full backups at 03:00 UTC on Sunday, and monthly full
  backups at 04:00 UTC on the first day of the month.
- Retention is 395 full backups and the WAL required for those backups. This
  approximates a 13-month GFS window because the schedule creates full backups
  daily.
- The backup runner serializes jobs with a lock under
  `/data/pgbackrest/status` and records success/failure timestamps there.
- The container healthcheck fails when no backup has succeeded for 26 hours.
- `BACKUP_ALERT_WEBHOOK`, when set, receives failure notifications as a form
  field named `text`.

Do not change schedule, retention, repository paths, or restore behavior without
considering storage growth, WAL retention, recovery objectives, and the
production deployment described in `README.md`.

## Authentication and identity

`PGPASSWORD` is required at container startup; the Compose files set it from
`POSTGRES_PASSWORD`. The entrypoint writes it to `/var/lib/postgresql/.pgpass`
with mode `0600`, owned by `postgres`, and sets `PGPASSFILE` for pgBackRest
and PostgreSQL client commands. Scheduled jobs must work when cronn does not provide `PGPASSWORD`; do not reintroduce commands
that overwrite `PGPASSFILE` or set an empty `PGPASSWORD`.

The backup process normally runs as the `postgres` user. In the host-PostgreSQL
deployment, `POSTGRES_UID` and `POSTGRES_GID` align the container user with the
mounted data and repository ownership. Host PostgreSQL must permit password
authentication on the mounted Unix socket; do not weaken authentication to
make a container test pass.

Never commit passwords, webhook URLs, private keys, generated repositories, or
database data. Use environment variables or the deployment system’s secret
mechanism. Do not print credentials in diagnostics or logs.

## Source layout

- `src/Dockerfile`: image containing PostgreSQL client tools, pgBackRest, cronn
  (pinned release, checksum verified), and the operational scripts.
- `src/backup-entrypoint.sh`: prepares permissions and `.pgpass`, waits for
  PostgreSQL, creates/checks the stanza, performs startup catch-up, and runs
  cronn as `postgres` in the foreground under `tini`. It forwards stop signals
  to the running step and exits non-zero if cronn exits on its own.
- `src/test-entrypoint.sh`: stubbed checks of that behavior (`make
  entrypoint-test`); it needs Docker but not PostgreSQL.
- `src/backup-runner.sh`: runs full/incremental backups, serializes jobs, and
  records status.
- `src/backup-catchup.sh`: runs a startup full backup only when today has no
  full backup.
- `src/backup-fast-scheduler.sh`: accelerated CI/PITR schedule; it is not the
  production scheduler.
- `src/restore-test.sh`: restores into disposable `/tmp` paths and verifies a
  separate PostgreSQL instance; it must never target the live data directory.
- `src/backup-jobs.yml`: UTC schedule read by cronn. Each job runs through
  `src/backup-job.sh`, which prefixes the output for the container log and
  appends it to `/data/log/cron-*.log`.
- `src/pgbackrest.conf`: repository, compression, async archive, logging, and
  retention configuration.
- `Makefile`: supported build, stack, backup, archive, and restore operations.
- `README.md`: deployment, host PostgreSQL, NFS, restore, and troubleshooting
  documentation.

## Change guidelines

- Keep shell scripts Bash scripts using `set -Eeuo pipefail`; validate external
  inputs at the boundary and preserve useful command failures.
- Keep scheduled and manual backup paths behaviorally consistent. If a command
  runs as root, explicitly transition to `postgres`; if it runs as `postgres`,
  do not assume root-only permissions.
- Preserve `.pgpass` ownership and `0600` permissions. Pass `PGPASSFILE`
  explicitly across `runuser` boundaries where authentication is needed.
- Keep repository and WAL operations idempotent and safe to retry. Do not add
  destructive cleanup of Docker volumes, PostgreSQL data, or backup archives
  to normal workflows.
- Restore tests may remove only their validated disposable paths below `/tmp`.
- Keep comments concise and explain why a non-obvious operational choice is
  required.
- Update `README.md` when schedule, environment variables, deployment mounts,
  retention, restore behavior, or operator commands change.

## Validation

Before handing off a change:

```sh
# Syntax and whitespace checks for script/config changes
bash -n src/*.sh
git diff --check

# Compose rendering and image build; POSTGRES_PASSWORD must be set
make test POSTGRES_PASSWORD="$POSTGRES_PASSWORD"
```

## Docker workflows

The Make targets wrap the local Compose stack, but direct Docker commands are
also valid when diagnosing container behavior. The normal lifecycle is:

```sh
docker compose -f src/docker-compose.yml config
docker compose -f src/docker-compose.yml build
docker compose -f src/docker-compose.yml up -d
docker compose -f src/docker-compose.yml ps
docker compose -f src/docker-compose.yml logs -f --tail=100 backup
docker compose -f src/docker-compose.yml down
```

Use `docker exec` for checks inside the running backup container, for example:

```sh
docker exec postgres-backup pgbackrest --stanza=main info
docker exec postgres-backup pgbackrest --stanza=main check
docker exec postgres-backup tail -n 100 /data/log/cron-incr.log
```

Keep the password in the environment or secret-management system; do not put
it in Docker command arguments, committed Compose files, or diagnostic output.
Recreate the backup container after changing the image, entrypoint, cron file,
or environment:

```sh
docker compose -f src/docker-compose.yml build backup
docker compose -f src/docker-compose.yml up -d --force-recreate backup
```

The `amd64`, `arm64`, and `manifests` Make targets use Docker Buildx and QEMU
for multi-architecture image publication. They require explicit registry and
version variables and should only be used when publishing is part of the
requested change. Do not run volume deletion (`down -v`, `make clean`) during
normal verification.

For changes affecting runtime behavior, also use the narrowest relevant
commands from the Makefile:

```sh
make up POSTGRES_PASSWORD="$POSTGRES_PASSWORD"
make db-check POSTGRES_PASSWORD="$POSTGRES_PASSWORD"
make backup-check POSTGRES_PASSWORD="$POSTGRES_PASSWORD"
make backup-incr POSTGRES_PASSWORD="$POSTGRES_PASSWORD"
make restore-test POSTGRES_PASSWORD="$POSTGRES_PASSWORD"
make entrypoint-test POSTGRES_PASSWORD="$POSTGRES_PASSWORD"
```

Use `make pitr-test PITR_TARGET='...'` or `make backup-fast` only when testing
PITR and accelerated scheduling.

Inspect the complete diff, check for secrets, and report checks that could not
be run. Do not create commits, branches, releases, or pushes unless explicitly
requested.
