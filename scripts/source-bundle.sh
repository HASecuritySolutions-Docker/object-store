#!/usr/bin/env bash
# Produce the corresponding-source archives for one object-store release:
#
#   minio-<release>-src.tar.gz    upstream MinIO source at the pinned commit
#   minio-<release>-gomod.tar.gz  every Go module zip from `go mod download`
#                                 (the contents of $GOMODCACHE/cache/download)
#   SHA256SUMS
#
# The pins (release tag, commit, Go image) are read from the Dockerfile, so the
# bundle always matches what the image is built from. Go runs inside the same
# pinned golang image the Dockerfile uses; only git, docker, tar, gzip and
# sha256sum are needed on the host.
#
# To build offline from the archives (go.sum still verifies every module):
#   tar -xzf minio-<release>-src.tar.gz && mkdir gomod && tar -xzf minio-<release>-gomod.tar.gz -C gomod
#   cd minio-<release> && GOPROXY="file://$PWD/../gomod/download" GOSUMDB=off go build ...
#
# Usage: scripts/source-bundle.sh [OUTPUT_DIR]   (default: ./dist)
#
# Written for this repository; licensed under the MIT licence in LICENSE-BUILD-FILES.
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
out_dir="${1:-${repo_root}/dist}"

dockerfile_arg() {
  local value
  value="$(sed -n "s/^ARG $1=//p" "${repo_root}/Dockerfile" | head -n 1)"
  if [ -z "${value}" ]; then
    echo "source-bundle: ARG $1 not found in Dockerfile" >&2
    exit 1
  fi
  printf '%s' "${value}"
}

minio_release="$(dockerfile_arg MINIO_RELEASE)"
minio_commit="$(dockerfile_arg MINIO_COMMIT)"
minio_repo="$(dockerfile_arg MINIO_REPO)"
go_image="$(dockerfile_arg GO_IMAGE)"

work="$(mktemp -d)"
cleanup() {
  # The Go module cache is read-only by design; make it removable first.
  chmod -R u+w "${work}" 2>/dev/null || true
  rm -rf "${work}"
}
trap cleanup EXIT

echo "source-bundle: ${minio_release} @ ${minio_commit}"

tag_commit="$(git ls-remote "${minio_repo}" "refs/tags/${minio_release}" | cut -f1)"
if [ "${tag_commit}" != "${minio_commit}" ]; then
  echo "source-bundle: tag ${minio_release} resolves to '${tag_commit}', expected ${minio_commit}" >&2
  exit 1
fi

mkdir -p "${work}/src" "${work}/gomod" "${out_dir}"
git -C "${work}/src" init -q
git -C "${work}/src" fetch -q --depth 1 "${minio_repo}" "${minio_commit}"
git -C "${work}/src" -c advice.detachedHead=false checkout -q FETCH_HEAD
if [ "$(git -C "${work}/src" rev-parse HEAD)" != "${minio_commit}" ]; then
  echo "source-bundle: fetched commit does not match ${minio_commit}" >&2
  exit 1
fi

src_archive="minio-${minio_release}-src.tar.gz"
mod_archive="minio-${minio_release}-gomod.tar.gz"

git -C "${work}/src" archive --format=tar --prefix="minio-${minio_release}/" "${minio_commit}" \
  | gzip -n -9 > "${out_dir}/${src_archive}"

docker run --rm \
  --user "$(id -u):$(id -g)" \
  --env HOME=/tmp \
  --env GOCACHE=/tmp/go-build \
  --env GOMODCACHE=/work/gomod \
  --env GOTOOLCHAIN=local \
  --env GOFLAGS=-mod=readonly \
  --volume "${work}:/work" \
  --workdir /work/src \
  "${go_image}" \
  sh -c 'go mod download && go mod verify'

# Deterministic archive: sorted names, fixed owner and mtime.
tar -C "${work}/gomod/cache" \
  --sort=name --owner=0 --group=0 --numeric-owner --mtime='2025-10-15 17:29:55Z' \
  -cf - download \
  | gzip -n -9 > "${out_dir}/${mod_archive}"

(cd "${out_dir}" && sha256sum "${src_archive}" "${mod_archive}" > SHA256SUMS)

echo "source-bundle: wrote to ${out_dir}"
(cd "${out_dir}" && ls -l "${src_archive}" "${mod_archive}" SHA256SUMS)
