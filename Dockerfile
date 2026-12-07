# syntax=docker/dockerfile:1
#
# object-store: an unmodified build of MinIO(TM) from upstream source.
# Written from scratch for this repository (see LICENSE-BUILD-FILES). It does not
# download any prebuilt MinIO binary and does not change any upstream file.
#
# Build:  docker build --build-arg VCS_REF="$(git rev-parse HEAD)" -t object-store .

# ---- Pins (single source of truth; scripts/source-bundle.sh reads these) -------
ARG MINIO_RELEASE=RELEASE.2025-10-15T17-29-55Z
ARG MINIO_COMMIT=9e49d5e7a648f00e26f2246f4dc28e6b07f8c84a
ARG MINIO_REPO=https://github.com/minio/minio.git
# go.mod at the pinned commit: "go 1.24.0", "toolchain go1.24.8". Go 1.24 is end of
# life, so we build with the latest supported release (1.26.x) to get the standard
# library's security fixes. A newer toolchain is not a source modification: go.mod
# and go.sum are unchanged (GOTOOLCHAIN=local, -mod=readonly).
ARG GO_VERSION=1.26.11
ARG GO_IMAGE=golang:1.26.11-bookworm@sha256:ea47ee45f1284d60f9cc09cb2c3bb4f508c256b640bd8bb30342ff13d1adcb52

# ---- Build stage: compile MinIO on the build platform, cross-compile to target ----
FROM --platform=$BUILDPLATFORM ${GO_IMAGE} AS build
ARG MINIO_RELEASE
ARG MINIO_COMMIT
ARG MINIO_REPO
ARG GO_VERSION
ARG TARGETOS
ARG TARGETARCH

SHELL ["/bin/bash", "-o", "pipefail", "-c"]

ENV CGO_ENABLED=0 \
    GOTOOLCHAIN=local \
    GOFLAGS=-mod=readonly

# Fail early if the base image's toolchain is not the one recorded in SOURCE.txt.
RUN test "$(go env GOVERSION)" = "go${GO_VERSION}" \
    || { echo "expected go${GO_VERSION}, got $(go env GOVERSION)" >&2; exit 1; }

# Fetch exactly the pinned commit and check that the release tag still points at it.
WORKDIR /src
RUN set -eu; \
    tag_commit="$(git ls-remote "${MINIO_REPO}" "refs/tags/${MINIO_RELEASE}" | cut -f1)"; \
    if [ "${tag_commit}" != "${MINIO_COMMIT}" ]; then \
      echo "tag ${MINIO_RELEASE} resolves to '${tag_commit}', expected ${MINIO_COMMIT}" >&2; exit 1; \
    fi; \
    git init -q .; \
    git remote add origin "${MINIO_REPO}"; \
    git fetch -q --depth 1 origin "${MINIO_COMMIT}"; \
    git -c advice.detachedHead=false checkout -q FETCH_HEAD; \
    test "$(git rev-parse HEAD)" = "${MINIO_COMMIT}"; \
    test -z "$(git status --porcelain)"

RUN --mount=type=cache,target=/go/pkg/mod \
    go mod download && go mod verify

# Version information the way upstream's Makefile sets it for releases:
# MINIO_RELEASE=RELEASE go run buildscripts/gen-ldflags.go <release time>
# (the release time is the tag with ':' restored, e.g. 2025-10-15T17:29:55Z).
# hadolint ignore=DL3062
RUN --mount=type=cache,target=/go/pkg/mod \
    --mount=type=cache,target=/root/.cache/go-build \
    set -eu; \
    stamp="${MINIO_RELEASE#RELEASE.}"; \
    if ! echo "${MINIO_RELEASE}" | grep -Eq '^RELEASE\.[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}-[0-9]{2}-[0-9]{2}Z$'; then \
      echo "MINIO_RELEASE '${MINIO_RELEASE}' is not RELEASE.YYYY-MM-DDTHH-MM-SSZ" >&2; exit 1; \
    fi; \
    version="$(echo "${stamp}" | sed -E 's/^([0-9]{4}-[0-9]{2}-[0-9]{2})T([0-9]{2})-([0-9]{2})-([0-9]{2})Z$/\1T\2:\3:\4Z/')"; \
    ldflags="$(GOOS='' GOARCH='' MINIO_RELEASE=RELEASE go run buildscripts/gen-ldflags.go "${version}")"; \
    echo "ldflags: ${ldflags}"; \
    GOOS="${TARGETOS}" GOARCH="${TARGETARCH}" \
      go build -tags kqueue -trimpath -ldflags "${ldflags}" -o /out/usr/bin/minio .; \
    test -z "$(git status --porcelain)"

# Our own healthcheck helper (no curl or shell in the final image).
WORKDIR /healthcheck
COPY healthcheck/ ./
RUN --mount=type=cache,target=/root/.cache/go-build \
    GOOS="${TARGETOS}" GOARCH="${TARGETARCH}" \
      go build -trimpath -ldflags "-s -w" -o /out/usr/bin/healthcheck .

# Root filesystem for the final image: licences, CA bundle, users, writable dirs.
COPY LICENSE NOTICE CREDITS SOURCE.txt /out/licenses/
COPY LICENSE-BUILD-FILES /out/licenses/LICENSE-BUILD-FILES
RUN set -eu; \
    mkdir -p /out/etc/ssl/certs /out/licenses/ca-certificates; \
    cp /etc/ssl/certs/ca-certificates.crt /out/etc/ssl/certs/ca-certificates.crt; \
    cp /usr/share/doc/ca-certificates/copyright /out/licenses/ca-certificates/copyright; \
    { echo; echo "CA certificate bundle (/etc/ssl/certs/ca-certificates.crt) from Debian package:"; \
      echo "  $(dpkg-query -W -f='${Package} ${Version}' ca-certificates)"; \
      echo "  source: https://sources.debian.org/src/ca-certificates/$(dpkg-query -W -f='${Version}' ca-certificates)/"; \
      echo "  licence: /licenses/ca-certificates/copyright"; } >> /out/licenses/SOURCE.txt; \
    printf 'root:x:0:0:root:/root:/sbin/nologin\nnonroot:x:65532:65532:nonroot:/home/nonroot:/sbin/nologin\n' > /out/etc/passwd; \
    printf 'root:x:0:\nnonroot:x:65532:\n' > /out/etc/group; \
    mkdir -p /out/data /out/home/nonroot/.minio/certs/CAs /out/tmp; \
    chown -R 65532:65532 /out/data /out/home/nonroot; \
    chmod 1777 /out/tmp

# ---- Final image -------------------------------------------------------------------
FROM scratch
ARG MINIO_RELEASE
ARG MINIO_COMMIT
ARG VCS_REF=unknown

# Ownership is preserved from the build stage: /data and /home/nonroot belong to
# 65532. MinIO creates $HOME/.minio/certs/CAs at start-up and exits if it cannot;
# the directories exist already, so the server also starts under any other --user.
COPY --from=build /out/ /

ENV HOME=/home/nonroot

LABEL org.opencontainers.image.title="object-store" \
      org.opencontainers.image.description="Unmodified build of MinIO(TM) ${MINIO_RELEASE} from upstream source. Not affiliated with or endorsed by MinIO, Inc." \
      org.opencontainers.image.source="https://github.com/HASecuritySolutions-Docker/object-store" \
      org.opencontainers.image.revision="${VCS_REF}" \
      org.opencontainers.image.version="${MINIO_RELEASE}" \
      org.opencontainers.image.licenses="AGPL-3.0-or-later" \
      org.opencontainers.image.vendor="H&A Security Solutions, LLC d/b/a Tellaro" \
      io.tellaro.upstream.source="https://github.com/minio/minio" \
      io.tellaro.upstream.revision="${MINIO_COMMIT}"

USER 65532:65532
EXPOSE 9000 9001
VOLUME ["/data"]

HEALTHCHECK --interval=30s --timeout=10s --start-period=20s --retries=5 \
    CMD ["/usr/bin/healthcheck"]

ENTRYPOINT ["/usr/bin/minio"]
CMD ["server", "/data", "--console-address", ":9001"]
