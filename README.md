# darpan-docker-config

Docker build and runtime configuration for the Darpan backend, extracted from
`drpn-ai/darpan` (`docker/` directory) on 2026-07-03.

## Layout

Everything lives under `docker/` so standard CI job templates (`docker build -f docker/Dockerfile .`)
work against this repo without per-job path overrides.

| Path | Purpose |
|---|---|
| `docker/Dockerfile` | Dev/UAT/CI image build (components default to `main`) |
| `docker/prod/Dockerfile` | Production image build — product components pinned to release tags |
| `docker/entrypoint.sh`, `docker/prod/entrypoint.sh` | Container entrypoints; export required JVM flags (Spark `--add-opens`, dynamic agent loading) and enforce the fail-fast secret gate |
| `docker/MoquiProductionConf.xml` | Moqui production runtime conf baked into the image |
| `docker/log4j2-json.xml` | JSON log output config for containerized runs |
| `docker/buildGradle.patch` | Build patch applied during image build |
| `docker/compose.local.yml` | Local harness (Postgres + darpan image) — NOT for production |
| `docker/.env.local.example` | Template for the git-ignored `.env.local` used by the local compose harness |

## Build notes

- Build from the REPO ROOT so the Dockerfiles' `COPY docker/...` context paths resolve:
  - UAT/CI: `docker build -f docker/Dockerfile .`
  - prod: `docker build -f docker/prod/Dockerfile .`
- Config files (`MoquiProductionConf.xml`, `buildGradle.patch`, entrypoints, `log4j2-json.xml`) are
  COPY'd from this repo's build context. They are NOT taken from the cloned darpan component — its
  embedded `docker/` directory was removed 2026-07-04 (`drpn-ai/darpan` 1af89e7).
- The prod Dockerfile refuses an unpinned base (`REQUIRE_PINNED_BASE` defaults to `1`): pass
  `--build-arg BASE_IMAGE=maarg-base-os@sha256:<d>` (or `darpan-base:22.04`, which Darpan's AWS builds make
  from the digest-pinned `aws/base.Dockerfile`), or opt out with `--build-arg REQUIRE_PINNED_BASE=`. Both
  Dockerfiles pin the `eclipse-temurin:21-jdk` stage by digest.
- Every cloned repo is public, so builds need no GitHub credential. The `GIT_USERNAME`/`GIT_PASSWORD` build
  args are gone (an unused `--build-arg` only warns). A private fork override can still pass
  `--secret id=netrc,src=<file>`; never a build arg.
- `.env.local` holds real secrets (JWT key, DB credentials) and is git-ignored — copy `.env.local.example` and fill it in locally.

## Component pins

The two Dockerfiles clone the same component set. UAT tracks branch heads; prod pins product
components to release tags. Values below are the `ARG` defaults in each file.

| Component | Repo | `docker/Dockerfile` (UAT/CI) | `docker/prod/Dockerfile` |
|---|---|---|---|
| moqui-framework | `drpn-ai/moqui-framework` (fork) | `master` | `master` (moves; pass `MOQUI_FRAMEWORK_REF=<sha>` for a reproducible build) |
| moqui-runtime | `moqui/moqui-runtime` | `726c3ef7` (full SHA in the file; upstream master, 4.0.0 + 4.0.1 security) | same |
| moqui-sftp | `moqui/moqui-sftp` | `v1.0.3` | `v1.0.3` |
| darpan | `drpn-ai/darpan` | `main` | `v3.3.2` |
| darpan-hotwax | `drpn-ai/darpan-hotwax` | `main` | `v1.2.0` |
| shopify-darpan | `drpn-ai/shopify-darpan` | `main` | `v0.10.0` |
| netsuite-darpan | `drpn-ai/netsuite-darpan` | `main` | `v0.6.0` |
| database-darpan | `drpn-ai/database-darpan` | `main` | `v0.4.0` |
| moqui-gql | `drpn-ai/moqui-gql` | `main` | `v1.1.0` |
| darpan-agent | `drpn-ai/darpan-agent` | `main` | `v0.4.0` |
| moqui-rules | `drpn-ai/moqui-rules` | `main` | `main` (no tag yet; pin its first tag at the release that ships DAR-BE-318) |

Pins move together. A darpan tag's seed data can name services or record fields that exist only in
a matching component tag, so when `DARPAN_REF` moves, check `DARPAN_HOTWAX_REF`,
`SHOPIFY_DARPAN_REF`, and the others in the same change. The comments above the `ARG` block in
`docker/prod/Dockerfile` record why each pairing exists.

## Edit both Dockerfiles

`docker/Dockerfile` and `docker/prod/Dockerfile` are separate files with no shared include. A change
to the component list, the framework ref, config `COPY` lines, JVM flags, the SameSite guard, or the
build patch must be made in both, or the UAT image stops testing what prod runs. The same applies to
`docker/entrypoint.sh` and `docker/prod/entrypoint.sh`. Compare them with
`diff docker/Dockerfile docker/prod/Dockerfile` before committing. `docker/check-dockerfile-parity.sh`
(run in CI on every push) fails when the two files clone or jar-build different components.

## UAT CORS and cookie posture (temporary)

- `docker/Dockerfile` prepends `*` to `Moqui_WEBAPP_ALLOW_ORIGINS`. `docker/prod/Dockerfile` ships an
  exact origin list. Both entrypoints write `Moqui_WEBAPP_ALLOW_ORIGINS` (or
  `WEBAPP_ALLOW_ORIGINS`) into `webapp_allow_origins` in `MoquiProductionConf.xml` at boot.
- The `*` dates from 2026-07-02: the UAT ingress rewrites `Access-Control-Allow-Origin` to `*`, so
  darpan-ui on UAT uses header auth (`VITE_DARPAN_COOKIE_AUTH=false`) instead of the HttpOnly cookie.
- Both Dockerfiles replace the framework `web.xml` `__SAME_SITE_LAX__` marker with
  `__SAME_SITE_NONE__`, so framework cookies are `SameSite=None` in both images. The darpan login
  cookie sets its own SameSite per request.
- Reverting is tracked as DAR-OPS-001. Order matters: remove `*` here (and redeploy) before or with
  the ingress fix, and only then switch UAT darpan-ui to cookie auth. The full sequence is in
  darpan-ui `docs/auth-and-cors-by-environment.md`.
- Both images run as the non-root uid/gid 1000 (`USER 1000:1000`; prod since DAR-OPS-002, UAT since DAR-OPS-027).
  Ownership is set in the step that creates each file, and a build-time guard fails the build if anything under
  `/moqui-framework` or `/moqui-deploy` is left root-owned. A mounted volume must let uid 1000 write (AWS EFS access
  points map 1000:1000; a volume with root-owned files from the 2026-07-02 root-posture images needs a one-time
  `chown -R 1000:1000`, `fsGroup: 1000`, or `runAsUser: 0`).

## Provenance

Files were copied verbatim from the `docker/` directory of the darpan Moqui
component. In-file comments may still reference `docker/`-relative paths from
the original embedded location.
