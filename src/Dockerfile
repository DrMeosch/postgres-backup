FROM postgres:16-bookworm@sha256:13549a9e842d6c688c77087e518976f54fa998fb961eeb642e9f86ff0af27caa

# renovate: datasource=github-releases depName=umputun/cronn extractVersion=^v(?<version>.+)$
ARG CRONN_VERSION=1.18.1

RUN apt-get update \
    && apt-get install -y --no-install-recommends \
        pgbackrest \
        curl \
        make \
        tini \
        tzdata \
        util-linux \
        ca-certificates \
    && rm -rf /var/lib/apt/lists/*

# Install cronn from its GitHub release, verified against the checksums
# published with that release.
RUN set -eux; \
    case "$(dpkg --print-architecture)" in \
        amd64) cronn_arch=x86_64 ;; \
        arm64) cronn_arch=arm64 ;; \
        *) echo "Unsupported architecture for cronn" >&2; exit 1 ;; \
    esac; \
    release="https://github.com/umputun/cronn/releases/download/v${CRONN_VERSION}"; \
    archive="cronn_v${CRONN_VERSION}_linux_${cronn_arch}.tar.gz"; \
    tmp=$(mktemp -d); \
    curl --fail --silent --show-error --location --output "$tmp/$archive" "$release/$archive"; \
    curl --fail --silent --show-error --location --output "$tmp/checksums.txt" \
        "$release/cronn_${CRONN_VERSION}_checksums.txt"; \
    (cd "$tmp" && grep " ${archive}\$" checksums.txt | sha256sum --check --strict -); \
    tar -xzf "$tmp/$archive" -C /usr/local/bin --no-same-owner cronn; \
    rm -rf "$tmp"; \
    cronn --version

COPY src/backup-entrypoint.sh /usr/local/bin/backup-entrypoint.sh
COPY src/backup-jobs.yml /etc/pgbackrest/backup-jobs.yml
COPY Makefile /opt/pgbackrest/Makefile
COPY src/backup-runner.sh src/backup-job.sh src/backup-catchup.sh src/backup-fast-scheduler.sh src/backup-healthcheck.sh src/restore-test.sh /usr/local/bin/

RUN chmod 0755 /usr/local/bin/backup-entrypoint.sh \
        /usr/local/bin/backup-runner.sh \
        /usr/local/bin/backup-job.sh \
        /usr/local/bin/backup-catchup.sh \
        /usr/local/bin/backup-fast-scheduler.sh \
        /usr/local/bin/backup-healthcheck.sh \
        /usr/local/bin/restore-test.sh

WORKDIR /opt/pgbackrest
