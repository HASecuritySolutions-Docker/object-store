#!/usr/bin/env bash
# Smoke test for a locally built object-store image:
#
#   1. `minio --version` reports the pinned release.
#   2. Default user (65532), data in the image's /data volume: the health check
#      passes, and an S3 client can create a bucket, write an object and read it back.
#   3. `--user 0:0` with a bind-mounted host data folder (how maintenance runs it):
#      the health check passes, an object is written, and it lands in the folder.
#
# S3 calls use the amazon/aws-cli image (pinned by digest below) on a private
# Docker network. Everything the script creates is removed on exit.
#
# Usage: scripts/smoke-test.sh IMAGE   (e.g. object-store:ci)
#
# Written for this repository; licensed under the MIT licence in LICENSE-BUILD-FILES.
set -euo pipefail

if [ "$#" -ne 1 ]; then
  echo "usage: $0 IMAGE" >&2
  exit 2
fi
image="$1"

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
aws_image="amazon/aws-cli:2.43.3@sha256:60216609894490414bd7b7e59738bd5fccbc885d131dd2d862c704766307c25d"

run_id="os-smoke-$$-${RANDOM}"
network="${run_id}"
data_dir="$(mktemp -d)"
access_key="smoke-user"
secret_key="$(openssl rand -hex 16)"
containers=()

cleanup() {
  local rc=$?
  set +e
  for c in "${containers[@]}"; do
    if [ "${rc}" -ne 0 ]; then
      echo "--- logs: ${c}" >&2
      docker logs "${c}" >&2 2>&1
    fi
    docker rm -f "${c}" >/dev/null 2>&1
  done
  docker network rm "${network}" >/dev/null 2>&1
  # Files written by the --user 0:0 run belong to root; remove them as root.
  docker run --rm --user 0:0 --volume "${data_dir}:/d" --entrypoint /bin/sh "${aws_image}" \
    -c 'rm -rf /d/* /d/.[!.]*' >/dev/null 2>&1
  rmdir "${data_dir}" 2>/dev/null
  exit "${rc}"
}
trap cleanup EXIT

fail() {
  echo "smoke-test: FAIL: $*" >&2
  exit 1
}

# aws CLI against the named server container on the test network. Extra docker
# options (e.g. -i) go before "--".
aws_s3() {
  local server="$1"
  shift
  local docker_opts=()
  while [ "$#" -gt 0 ] && [ "$1" != "--" ]; do
    docker_opts+=("$1")
    shift
  done
  shift
  docker run --rm "${docker_opts[@]}" --network "${network}" \
    --env AWS_ACCESS_KEY_ID="${access_key}" \
    --env AWS_SECRET_ACCESS_KEY="${secret_key}" \
    --env AWS_DEFAULT_REGION=us-east-1 \
    "${aws_image}" --endpoint-url "http://${server}:9000" "$@"
}

wait_healthy() {
  local name="$1"
  for _ in $(seq 1 30); do
    if docker exec "${name}" /usr/bin/healthcheck; then
      echo "smoke-test: ${name} healthy"
      return 0
    fi
    sleep 2
  done
  fail "${name} did not become healthy"
}

# Create a bucket, write an object from stdin, read it back and compare.
s3_round_trip() {
  local server="$1" bucket="$2" payload got
  payload="object-store smoke test ${run_id}"
  aws_s3 "${server}" -- s3 mb "s3://${bucket}"
  printf '%s' "${payload}" | aws_s3 "${server}" -i -- s3 cp - "s3://${bucket}/hello.txt"
  got="$(aws_s3 "${server}" -- s3 cp "s3://${bucket}/hello.txt" -)"
  [ "${got}" = "${payload}" ] || fail "${server}: read back '${got}', expected '${payload}'"
  echo "smoke-test: ${server}: s3 mb/cp round trip ok"
}

# 1. Version
minio_release="$(sed -n 's/^ARG MINIO_RELEASE=//p' "${repo_root}/Dockerfile" | head -n 1)"
version_out="$(docker run --rm "${image}" --version)"
echo "${version_out}"
grep -q "minio version ${minio_release} " <<<"${version_out}" \
  || fail "--version does not report ${minio_release}"

docker network create "${network}" >/dev/null

# 2. Default user, image volume
server="${run_id}-default"
containers+=("${server}")
docker run -d --name "${server}" --network "${network}" \
  --env MINIO_ROOT_USER="${access_key}" --env MINIO_ROOT_PASSWORD="${secret_key}" \
  "${image}" >/dev/null
wait_healthy "${server}"
s3_round_trip "${server}" smoke-default

# 3. Root, bind-mounted host folder
server="${run_id}-root"
containers+=("${server}")
docker run -d --name "${server}" --network "${network}" --user 0:0 \
  --volume "${data_dir}:/data" \
  --env MINIO_ROOT_USER="${access_key}" --env MINIO_ROOT_PASSWORD="${secret_key}" \
  "${image}" >/dev/null
wait_healthy "${server}"
s3_round_trip "${server}" smoke-root
[ -e "${data_dir}/smoke-root/hello.txt/xl.meta" ] \
  || fail "object not found in the bind-mounted data folder"
echo "smoke-test: object stored in bind-mounted folder"

echo "smoke-test: PASS"
