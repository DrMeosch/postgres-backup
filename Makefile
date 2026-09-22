# Modify these according to your needs
TAG       = ${REGISTRY}:${VER}
DOCKERFILE = src/Dockerfile
DOCKERDIR = src

.PHONY: qemu docker-multiarch-builder docker-multiarch arm64 amd64 manifests all test run stop clean restore-test pitr-test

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

test:
	POSTGRES_PASSWORD="${POSTGRES_PASSWORD}" docker compose -f src/docker-compose.yml config >/dev/null
	docker compose -f src/docker-compose.yml build

restore-test:
	POSTGRES_PASSWORD="${POSTGRES_PASSWORD}" docker compose -f src/docker-compose.yml run --rm backup /usr/local/bin/restore-test.sh immediate

pitr-test:
	@test -n "${PITR_TARGET}" || (echo 'Set PITR_TARGET, e.g. 2026-09-22 12:00:00+00' >&2; exit 2)
	POSTGRES_PASSWORD="${POSTGRES_PASSWORD}" docker compose -f src/docker-compose.yml run --rm backup /usr/local/bin/restore-test.sh pitr

run:
	(devcontainer up --workspace-folder .)

stop:
	(docker ps -q --filter 'label=devcontainer.local_folder' | xargs -r docker stop)

clean:
	(docker compose rm -f --stop app)

shell:
	devcontainer exec --workspace-folder . bash
