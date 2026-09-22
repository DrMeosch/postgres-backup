FROM postgres:16-bookworm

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

COPY backup-entrypoint.sh /usr/local/bin/backup-entrypoint.sh
COPY backup-cron /etc/pgbackrest/backup-cron
COPY Makefile /opt/pgbackrest/Makefile
COPY backup-runner.sh backup-catchup.sh backup-fast-scheduler.sh backup-healthcheck.sh restore-test.sh /usr/local/bin/

RUN chmod 0755 /usr/local/bin/backup-entrypoint.sh \
        /usr/local/bin/backup-runner.sh \
        /usr/local/bin/backup-catchup.sh \
        /usr/local/bin/backup-fast-scheduler.sh \
        /usr/local/bin/backup-healthcheck.sh \
        /usr/local/bin/restore-test.sh

WORKDIR /opt/pgbackrest
