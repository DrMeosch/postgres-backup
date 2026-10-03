# Modify these according to your needs
TAG       = ${REGISTRY}:${VER}
DOCKERFILE = src/Dockerfile
DOCKERDIR = .

.PHONY: qemu docker-multiarch-builder docker-multiarch arm64 amd64 manifests all test compose-config build up down ps logs backup-incr backup-full backup-catchup backup-fast backup-info backup-check db-check generate-wal list restore restore-pitr run stop clean restore-test pitr-test

COMPOSE = docker compose -f src/docker-compose.yml

docker-multiarch: qemu docker-multiarch-builder amd64 arm64

arm64: qemu docker-multiarch-builder
	docker buildx build --cache-to type=local,dest=/tmp/.buildx-cache-arm64-new,mode=max --cache-from type=local,src=/tmp/.buildx-cache-arm64 --load --platform linux/arm64 -t ${TAG}-arm64 --build-arg REGISTRY=${REGISTRY} -f ${DOCKERFILE} ${DOCKERDIR}

amd64: qemu docker-multiarch-builder
	docker buildx build --cache-to type=local,dest=/tmp/.buildx-cache-amd64-new,mode=max --cache-from type=local,src=/tmp/.buildx-cache-amd64 --load --platform linux/amd64 -t ${TAG}-amd64 --build-arg REGISTRY=${REGISTRY} -f ${DOCKERFILE} ${DOCKERDIR}

qemu:	/proc/sys/fs/binfmt_misc/qemu-m68k
/proc/sys/fs/binfmt_misc/qemu-m68k:
	docker run --rm --privileged multiarch/qemu-user-static --reset -p yes

docker-multiarch-builder: qemu
	if ! docker buildx ls | grep -w docker-multiarch > /dev/null; then docker buildx create --name docker-multiarch --use && docker buildx inspect --builder docker-multiarch --bootstrap; fi

manifests:
	docker manifest create ${TAG} --amend ${TAG}-amd64 --amend ${TAG}-arm64
	docker manifest create ${REGISTRY}:latest --amend ${TAG}-amd64 --amend ${TAG}-arm64

all: arm64 amd64

test: compose-config build

compose-config:
	POSTGRES_PASSWORD="${POSTGRES_PASSWORD}" ${COMPOSE} config >/dev/null

build:
	${COMPOSE} build

up:
	POSTGRES_PASSWORD="${POSTGRES_PASSWORD}" ${COMPOSE} up -d --build

down:
	${COMPOSE} down

ps:
	POSTGRES_PASSWORD="${POSTGRES_PASSWORD}" ${COMPOSE} ps

logs:
	POSTGRES_PASSWORD="${POSTGRES_PASSWORD}" ${COMPOSE} logs -f --tail=100 backup

backup-incr:
	POSTGRES_PASSWORD="${POSTGRES_PASSWORD}" ${COMPOSE} exec backup /usr/local/bin/backup-runner.sh incr

backup-full:
	POSTGRES_PASSWORD="${POSTGRES_PASSWORD}" ${COMPOSE} exec backup /usr/local/bin/backup-runner.sh full

backup-catchup:
	POSTGRES_PASSWORD="${POSTGRES_PASSWORD}" ${COMPOSE} exec backup /usr/local/bin/backup-catchup.sh

backup-fast:
	POSTGRES_PASSWORD="${POSTGRES_PASSWORD}" ${COMPOSE} exec backup /usr/local/bin/backup-fast-scheduler.sh

backup-info:
	POSTGRES_PASSWORD="${POSTGRES_PASSWORD}" ${COMPOSE} exec backup runuser -u postgres -- env PGPASSWORD="${POSTGRES_PASSWORD}" pgbackrest --stanza=main info

backup-check:
	POSTGRES_PASSWORD="${POSTGRES_PASSWORD}" ${COMPOSE} exec backup runuser -u postgres -- env PGPASSWORD="${POSTGRES_PASSWORD}" pgbackrest --stanza=main check

db-check:
	POSTGRES_PASSWORD="${POSTGRES_PASSWORD}" ${COMPOSE} exec -T postgres pg_isready -U postgres -d postgres -h /var/run/postgresql

generate-wal:
	POSTGRES_PASSWORD="${POSTGRES_PASSWORD}" ${COMPOSE} exec -T postgres psql -U postgres -d postgres -v ON_ERROR_STOP=1 -c 'select pg_switch_wal();'

list:
	runuser -u postgres -- env PGPASSWORD="$${PGPASSWORD:-}" pgbackrest --stanza=main info

restore:
	RESTORE_SET="${RESTORE_SET}" RESTORE_DB_EXCLUDE="${RESTORE_DB_EXCLUDE}" \
	  /usr/local/bin/restore-test.sh immediate

restore-pitr:
	@test -n "${PITR_TARGET}" || (echo 'Set PITR_TARGET' >&2; exit 2)
	PITR_TARGET="${PITR_TARGET}" RESTORE_SET="${RESTORE_SET}" \
	RESTORE_DB_EXCLUDE="${RESTORE_DB_EXCLUDE}" \
	  /usr/local/bin/restore-test.sh pitr

restore-test:
	POSTGRES_PASSWORD="${POSTGRES_PASSWORD}" ${COMPOSE} run --rm --entrypoint /usr/local/bin/restore-test.sh backup immediate

pitr-test:
	@test -n "${PITR_TARGET}" || (echo 'Set PITR_TARGET, e.g. 2026-09-22 12:00:00+00' >&2; exit 2)
	POSTGRES_PASSWORD="${POSTGRES_PASSWORD}" ${COMPOSE} run --rm -e PITR_TARGET="${PITR_TARGET}" --entrypoint /usr/local/bin/restore-test.sh backup pitr

run:
	(devcontainer up --workspace-folder .)
	$(MAKE) shell

stop:
	(docker ps -q --filter 'label=devcontainer.local_folder' | xargs -r docker stop)

clean:
	(docker compose -f src/docker-compose.yml down -v)

shell:
	devcontainer exec --workspace-folder . bash
