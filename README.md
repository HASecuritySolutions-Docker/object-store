# object-store

**object-store**: an unmodified build of MinIO™ object storage, release `RELEASE.2025-10-15T17-29-55Z`
(upstream commit `9e49d5e7a648f00e26f2246f4dc28e6b07f8c84a`), compiled from the upstream source at
https://github.com/minio/minio. No source changes have been made.

MinIO is licensed under the GNU Affero General Public License v3.0 or later (see `LICENSE`, `NOTICE` and
`CREDITS`). The complete corresponding source for each published image is the upstream commit above, together with
the Dockerfile and build scripts in this repository. The upstream source and all Go module dependencies are
attached to each GitHub Release.

This image is built and published by H&A Security Solutions, LLC d/b/a Tellaro. It is not affiliated with, endorsed
by or supported by MinIO, Inc. MinIO is a trademark of MinIO, Inc. Upstream MinIO is archived. Provided without
warranty, as stated in the AGPL.

## Image

`hasecuritysolutions/object-store:<version>` for `linux/amd64` and `linux/arm64`.

| | |
|---|---|
| Base | `scratch` (no operating-system packages) |
| Binaries | `/usr/bin/minio` (unmodified upstream build), `/usr/bin/healthcheck` (probe, from `healthcheck/`) |
| Entrypoint / default command | `/usr/bin/minio` / `server /data --console-address :9001` |
| Ports | 9000 (S3 API), 9001 (console) |
| Data | `/data` (a volume) |
| User | `65532:65532` (non-root) |
| Health check | `/usr/bin/healthcheck` requests `http://127.0.0.1:9000/minio/health/live` (or `$HEALTHCHECK_URL`) and fails unless it returns 200 |
| Licences | `/licenses/` (`LICENSE`, `NOTICE`, `CREDITS`, `SOURCE.txt`, `LICENSE-BUILD-FILES`, CA bundle copyright) |

Because the entrypoint is the `minio` binary, pass only its arguments as the command, for example
`server /data --console-address ":9001"`.

The container runs as UID/GID 65532. A bind-mounted data directory must be writable by that user
(`chown -R 65532:65532 <dir>`), or run the container with `--user` set to the directory's owner.

The image has no shell or curl. Use the built-in health check, or `["CMD", "/usr/bin/healthcheck"]` in Compose.

If MinIO serves TLS or listens on a port other than 9000, the default health check fails: set `HEALTHCHECK_URL` on the
container, for example `HEALTHCHECK_URL=https://localhost:9443/minio/health/live`. HTTPS certificates are always
verified (there is no option to skip verification): the certificate must chain to the image's CA bundle, or point
`SSL_CERT_FILE` / `SSL_CERT_DIR` at the CA that signed it, and must be valid for the host name in the URL.

## Versions

Git tags are `v<YYYY.MM.DD>-r<N>`: the date of the MinIO release and a build revision, for example `v2025.10.15-r1`
for `RELEASE.2025-10-15T17-29-55Z`. The image tag is the git tag without the `v` (`2025.10.15-r1`). Each image tag
is published once and never overwritten; a rebuild of the same MinIO release (new Go patch release, CA bundle,
build change) gets the next `-r<N>`. There is no `latest` tag.

## Building

```sh
docker build --build-arg VCS_REF="$(git rev-parse HEAD)" -t object-store .
```

The build fetches the pinned upstream commit, fails if the release tag no longer points at it, and compiles with
`CGO_ENABLED=0` and the version information that upstream's Makefile sets for releases. The toolchain is Go 1.26.11
(`golang:1.26.11-bookworm`, pinned by digest); upstream's `go.mod` names Go 1.24, which is end of life, and a newer
toolchain does not change any MinIO source, `go.mod` or `go.sum`. `SOURCE.txt` records the
pins and the exact build command.

To run the same smoke test as CI against a local image (version, health, and an S3 round trip as the default user
and as `--user 0:0` with a bind-mounted data folder):

```sh
scripts/smoke-test.sh object-store
```

## Corresponding source

```sh
scripts/source-bundle.sh dist
```

writes the upstream source archive, an archive of every Go module zip from `go mod download`, and `SHA256SUMS`.
CI attaches these to the GitHub Release for each `v*` tag before the image is pushed. Release assets stay published
for as long as any image built from them is available.

## Security patches

- **Unmodified rebuild:** a new Go patch release, a newer CA bundle or a change to the build files only. Update the
  pins (`Dockerfile`, `SOURCE.txt`, this README) and release it as the next `-r<N>` of the same MinIO release.
- **Modification:** any change to MinIO source, `go.mod` or `go.sum`, including bumping a vulnerable dependency to
  clear a scanner finding. This is no longer an unmodified build. Tell Legal the same day and follow the patch
  sequence in §4 of Legal's MinIO memo (patched source public before or with the image, a non-MinIO name for the
  image and binary, and the AGPL §13 source offer). Don't let the paperwork delay the fix.

## Release checklist

Before the first tag:

- [ ] The Docker Hub repository `hasecuritysolutions/object-store` exists, and its description is the source paragraph
      at the top of this README (the "complete corresponding source" directions, next to the image).
- [ ] Docker Hub immutable tags are turned on for the repository.
- [ ] A GitHub tag ruleset restricts creating, updating and deleting `v*` tags to admins.
- [ ] The `DOCKERHUB_USERNAME` and `DOCKERHUB_TOKEN` repository secrets are set.

Each release:

- [ ] The commit to tag has been merged to `main` (CI refuses tags that are not on `main`).
- [ ] Tag `v<YYYY.MM.DD>-r<N>` matching the MinIO release date and the next unused `N`.
- [ ] CI refuses to overwrite an existing image tag or GitHub Release. If a release run fails after creating the
      Release, don't delete or reuse it: fix the cause and tag the next `-r<N>`.

## Licence

The image as a whole, and MinIO, are licensed under the GNU Affero General Public License v3.0 or later
(`LICENSE`). The files written for this repository (`Dockerfile`, `healthcheck/`, `scripts/`, `.github/` and this
README) are also available under the MIT licence in `LICENSE-BUILD-FILES`.
