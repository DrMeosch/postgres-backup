FROM postgres:18-bookworm

RUN apt-get update \
    && apt-get install -y --no-install-recommends \
        pgbackrest \
        cron \
        curl \
        make \
        tzdata \
        util-linux \
        ca-certificates \
    && rm -rf /var/lib/apt/lists/*

COPY src/backup-entrypoint.sh /usr/local/bin/backup-entrypoint.sh
COPY src/backup-cron /etc/pgbackrest/backup-cron
COPY Makefile /opt/pgbackrest/Makefile
COPY src/backup-runner.sh src/backup-catchup.sh src/backup-fast-scheduler.sh src/backup-healthcheck.sh src/restore-test.sh /usr/local/bin/

RUN chmod 0755 /usr/local/bin/backup-entrypoint.sh \
        /usr/local/bin/backup-runner.sh \
        /usr/local/bin/backup-catchup.sh \
        /usr/local/bin/backup-fast-scheduler.sh \
        /usr/local/bin/backup-healthcheck.sh \
        /usr/local/bin/restore-test.sh

WORKDIR /opt/pgbackrest
