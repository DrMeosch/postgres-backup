# PostgreSQL backup solution

This project runs pgBackRest against a PostgreSQL physical cluster. It creates:

- hourly incremental backups;
- daily full backups at 02:00 UTC;
- weekly full backups at 03:00 UTC on Sunday;
- monthly full backups at 04:00 UTC on the first day of the month.

The database cluster is backed up as a whole. Physical backups cannot omit an
individual database. `RESTORE_DB_EXCLUDE` can exclude databases during a
restore test, but use separate logical backups if databases must be excluded
from the stored backup itself.

## Authentication

Set `POSTGRES_PASSWORD` before starting the test Compose stack:

```sh
export POSTGRES_PASSWORD='use-a-secret-value'
docker compose -f src/docker-compose.yml up -d
```

Alternatively, copy `src/.env.example` to `src/.env`, which Compose reads
automatically, and set a throwaway password there. `src/.env` is ignored by
Git.

The password is used for PostgreSQL authentication. In production, provide it
through the deployment system or a secret file rather than committing it.

## Retention

The policy follows a GFS-style target of at least 7 daily, 4 weekly, and 12
monthly recovery points. Because pgBackRest counts all full backups together,
and this schedule creates full backups every day, `repo1-retention-full=395`
keeps approximately 13 months of full backup sets. `repo1-retention-archive=395`
keeps the WAL required for those retained sets. Adjust these values to match
the available storage and required recovery window.

## Restore and PITR verification

Run an isolated restore and start the restored cluster:

```sh
make restore-test POSTGRES_PASSWORD="$POSTGRES_PASSWORD"
```

To test point-in-time recovery, choose a timestamp for which WAL should exist:

```sh
make pitr-test POSTGRES_PASSWORD="$POSTGRES_PASSWORD" \
  PITR_TARGET='2026-09-22 12:00:00+00'
```

Restore-time database exclusions may be supplied as a comma-separated list:

```sh
RESTORE_DB_EXCLUDE=analytics,staging make restore-test \
  POSTGRES_PASSWORD="$POSTGRES_PASSWORD"
```

The restore test uses disposable directories under `/tmp` in the backup
container and does not replace the running PostgreSQL data directory.

## Monitoring and alerts

Every scheduled job is serialized with a lock, records its last success or
failure in the repository volume, and exits non-zero on failure. The backup
service healthcheck fails if no backup has succeeded for 26 hours.

Set `BACKUP_ALERT_WEBHOOK` to an HTTP endpoint accepting a form field named
`text` to receive failure notifications. Logs are also sent to the container
output.

The repository and WAL archive should be placed on storage independent of the
database host in production. The test Compose file uses local Docker volumes
only to make the setup self-contained.

## Production host PostgreSQL deployment

For a host-installed PostgreSQL server, add the following service to the
production Compose file. It starts only the backup container; it does not
start PostgreSQL or publish a database service. The host PostgreSQL data
directory and Unix-socket directory are mounted read-only, while the NFS
repository directory, `BACKUP_REPO_DIR` on the host, is mounted into the
container as `/data`.

Prepare the NFS mount and directories on the host, setting `BACKUP_REPO_DIR` to
the host path where the NFS share is mounted:

```sh
export BACKUP_REPO_DIR=/mnt/postgres-backups
mkdir -p "$BACKUP_REPO_DIR"/{pgbackrest,spool,log}
```

Set the host-specific values before starting the service:

```sh
export BACKUP_IMAGE_ORG=your-github-org
export BACKUP_IMAGE_NAME=postgres-backup
export BACKUP_IMAGE_TAG=latest
export POSTGRES_PASSWORD='use-a-secret-value'
export POSTGRES_DATA_DIR=/var/lib/postgresql/16/main
export POSTGRES_SOCKET_DIR=/var/run/postgresql
export POSTGRES_UID=$(stat -c '%u' /var/lib/postgresql/16/main)
export POSTGRES_GID=$(stat -c '%g' /var/lib/postgresql/16/main)
```
```
services:
  postgres-backup:
    image: ghcr.io/${BACKUP_IMAGE_ORG:?BACKUP_IMAGE_ORG must be set}/${BACKUP_IMAGE_NAME:-postgres-backup}:${BACKUP_IMAGE_TAG:-latest}
    container_name: postgres-backup
    restart: unless-stopped

    # PostgreSQL is running on the host. Host networking is useful for
    # localhost TCP checks, while the Unix socket is mounted explicitly below.
    network_mode: host

    environment:
      TZ: ${TZ:-UTC}
      PGHOST: ${PGHOST:-/var/run/postgresql}
      PGPORT: ${PGPORT:-5432}
      PGUSER: ${PGUSER:-postgres}
      PGPASSWORD: ${POSTGRES_PASSWORD:?POSTGRES_PASSWORD must be set}
      POSTGRES_UID: ${POSTGRES_UID:?POSTGRES_UID must be set}
      POSTGRES_GID: ${POSTGRES_GID:?POSTGRES_GID must be set}
      # pgBackRest must see the same absolute path PostgreSQL reports.
      PGBACKREST_PG1_PATH: ${POSTGRES_DATA_DIR:?POSTGRES_DATA_DIR must be set}
      BACKUP_ALERT_WEBHOOK: ${BACKUP_ALERT_WEBHOOK:-}

    entrypoint:
      - /usr/local/bin/backup-entrypoint.sh

    healthcheck:
      test: ["CMD", "/usr/local/bin/backup-healthcheck.sh"]
      interval: 5m
      timeout: 10s
      retries: 3
      start_period: 90m

    volumes:
      # Set POSTGRES_DATA_DIR to the host's actual PostgreSQL data directory.
      - ${POSTGRES_DATA_DIR:?POSTGRES_DATA_DIR must be set}:${POSTGRES_DATA_DIR}:ro
      - ${POSTGRES_SOCKET_DIR:-/var/run/postgresql}:/var/run/postgresql:ro

      # The NFS mount must already exist on the host.
      - ${BACKUP_REPO_DIR:?BACKUP_REPO_DIR must be set}:/data

      - ./pgbackrest.conf:/etc/pgbackrest/pgbackrest.conf:ro
```

The host PostgreSQL installation must also have pgBackRest installed and a
host-side pgBackRest configuration. Its `archive_command` must execute
pgBackRest on the host, for example:

```ini
archive_mode = on
archive_command = 'pgbackrest --stanza=main archive-push %p'
```

The host configuration must use the same stanza name and repository path,
`$BACKUP_REPO_DIR/pgbackrest`, and must have permission to write to the NFS
repository. The container uses `/data/pgbackrest` for the same repository. The
container cannot provide `archive-push` to a PostgreSQL process running outside
Docker.

The host PostgreSQL socket must allow password authentication for the
`postgres` role. Add a rule before the default local `peer` rules in the host
`pg_hba.conf`:

```conf
local   all   postgres   scram-sha-256
```

Ensure the role has a password matching `POSTGRES_PASSWORD`, then reload
PostgreSQL:

```sh
sudo -u postgres psql -c "alter role postgres password 'use-a-secret-value';"
sudo systemctl reload postgresql
```

Verify the mounted socket connection from the backup container:

```sh
docker exec -it postgres-backup psql \
  -h /var/run/postgresql -U postgres -d postgres -W -c 'select 1;'
```

Do not rely on peer authentication unless the container's `postgres` UID is
deliberately configured to match the host PostgreSQL UID. Verify the host's
NFS ownership and PostgreSQL role password before deployment.

The production image includes this repository's `Makefile` for interactive
backup operations. Open a shell in the backup container, then run:

```sh
docker exec -it postgres-backup bash
make list
make restore
```

`make restore` restores the latest backup into a disposable PostgreSQL instance
under `/tmp` and verifies a SQL connection. It does not touch the host
PostgreSQL data directory. To select a backup set or exclude databases during
the restore:

```sh
RESTORE_SET=20260922-090548F make restore
RESTORE_DB_EXCLUDE=analytics,staging make restore
```

To verify point-in-time recovery in the separate instance:

```sh
PITR_TARGET='2026-09-22 12:00:00+00' make restore-pitr
```

## Test commands

With `POSTGRES_PASSWORD` set in the environment or in `src/.env`, useful
commands include:

```sh
make up                 # build and start the test stack
make ps                 # show service status
make logs               # follow backup logs
make db-check           # check PostgreSQL readiness
make backup-info        # list backup sets and WAL range
make backup-check       # validate stanza and WAL archiving
make backup-incr        # run an incremental backup now
make backup-full        # run a full backup now
make backup-catchup     # run a full backup only if today's full is missing
make generate-wal       # force a WAL switch
make restore-test       # restore and start a disposable copy
make backup-fast        # run the accelerated CI schedule locally
```

For PITR verification, provide a target timestamp:

```sh
make pitr-test PITR_TARGET='2026-09-22 09:05:50+00'
```
