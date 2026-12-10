# syntax=docker/dockerfile:1.6
#
# Audit Wave 5 hardening:
#  - W5 #36 / 2026-06-11 #24: base image was a mutable `:latest` tag (non-reproducible). Operators
#    MUST override BASE_IMAGE in CI/prod with a digest-pinned reference (`maarg-base-os@sha256:<d>`).
#    A digest REQUIRES the `@` separator — a `:sha256:...` tag form is an invalid Docker reference —
#    so BASE_IMAGE is a full reference, not a bare tag/digest value. Set
#    `--build-arg REQUIRE_PINNED_BASE=1` in CI/prod to FAIL the build unless BASE_IMAGE is
#    digest-pinned. The default names the latest tag for dev convenience.
#  - W5 #37 / DAR-OPS-004: every cloned repo is public, so no credential is needed. The GIT_USERNAME /
#    GIT_PASSWORD build-arg fallback is gone; an optional BuildKit `--secret id=netrc` still works for a
#    private fork override and never lands in an image layer.
#  - W5 #38: Moqui framework / runtime / sftp refs are pinned in-file to stable immutable refs
#    matching the dev baseline (see the ARG block); no build-arg override is required. Product
#    components (darpan / darpan-hotwax / shopify-darpan / netsuite-darpan / database-darpan / darpan-agent) default
#    to `main` on this UAT-track image by design; `prod/Dockerfile` pins them to release tags.
ARG BASE_IMAGE=public.ecr.aws/j6s7y7u4/hotwax/ubuntu:22.04

# JDK 21 provider stage. The default base ships no JDK 21 (maarg-base-os had JDK 11), but Moqui 4, the upstream
# framework's Gradle 9 (refuses to RUN on < JVM 17), and Spark 4.2 all require JDK 21. Copy a
# self-contained Temurin 21 (Ubuntu/glibc — ABI-compatible with the 22.04 base) instead of depending
# on the base image's apt sources. eclipse-temurin:21-jdk is the same JDK image docker/simple uses.
# DAR-OPS-004: pinned by digest (the multi-arch index: arm64 for Darpan's builds, amd64 elsewhere). Resolved
# 2026-12-08 = Temurin 21.0.13.1+2 (DAR-OPS-022: the 2026-11-17 out-of-band fixes, CVE-2026-114938 "Java4Shell" and
# CVE-2026-114939..114946; was 21.0.13+9 @ 0a3f3298). Same index as eclipse-temurin:21.0.13.1_2-jdk, Ubuntu 26.04 like
# the previous pin, whose self-contained JDK tree was checked running on the 22.04 base (this one: on its first UAT
# build). Move it on purpose:
#   docker buildx imagetools inspect eclipse-temurin:21-jdk   (the top-level Digest)
FROM eclipse-temurin:21-jdk@sha256:c861c938f5ca89b5f2c22ac53d1dc270a1b029bace4fbccb6aa7966d569656d0 AS jdk21

FROM ${BASE_IMAGE}

# Audit 2026-06-11 #24 (+ self-review): the default BASE_IMAGE is a mutable tag, so a CI/prod build
# that forgets a digest pin silently produces a non-reproducible image. Set REQUIRE_PINNED_BASE=1 in
# CI/prod to fail the build unless BASE_IMAGE is digest-pinned (contains `@sha256:`). A digest needs
# the `@` separator, which is why BASE_IMAGE is a full reference.
ARG BASE_IMAGE
ARG REQUIRE_PINNED_BASE=
RUN set -e; \
    if [ -n "$REQUIRE_PINNED_BASE" ] && ! printf '%s' "$BASE_IMAGE" | grep -q '@sha256:'; then \
        echo "ERROR: BASE_IMAGE must be digest-pinned (e.g. .../maarg-base-os@sha256:<digest>) for CI/prod builds (got '$BASE_IMAGE')." >&2; \
        exit 1; \
    fi

# moqui-framework: pinned to the drpn-ai FORK, branch master. That branch is upstream v4.0.0 +
# PR #705 (embed-bitronix), the merge this stack requires, since Bitronix is the default JTA TM and
# moqui-atomikos is retired — PLUS the login self-deadlock fix, merged to the fork's mainline as
# 8cde954b. Without that fix a login deadlocks against itself: getLoginKey issued the FK-child
# UserLoginKey insert under requireNewTransaction, which SUSPENDS a caller already holding an X lock
# on the parent USER_ACCOUNT row, so the insert waits on its own caller until
# innodb_lock_wait_timeout. Upstream has neither the fix nor any tag containing Bitronix (the v4.0.0
# tag predates that merge by 6 commits).
#
# Why the fork's master and not a tag: the RUN below does
# `git fetch --depth 1 origin "$MOQUI_FRAMEWORK_REF"`, which needs a ref the remote can resolve. GitHub
# serves a FULL 40-character commit SHA that way (checked 2026-11-13); an abbreviated one fails with
# "couldn't find remote ref". This replaced tag v4.0.0-drpn.1 on 2026-08-18 — that tag
# dereferences to c618faf1 and so PREDATES the getLoginKey fix; anything still pinned to it ships
# the deadlock.
#
# TRADE-OFF, and it is a real one: master MOVES. This build is no longer reproducible — a rebuild
# later resolves to whatever the fork's master is at that moment, including upstream commits merged
# in since, and a force-push to the fork is followed silently. For a byte-identical rebuild, pass an
# immutable full SHA: `--build-arg MOQUI_FRAMEWORK_REF=<40-char sha>` (8cde954b, the merge that carried
# the fix, or any later master commit; the short form will not fetch).
#
# RETIREMENT: when the fix is merged upstream, repoint this ARG, docker/prod/Dockerfile, and the
# darpan component's .github/workflows/ci.yml framework clone at an upstream ref that contains it,
# and drop the fork. All three must move together, or CI stops testing what production actually
# runs. (This file builds the dev/UAT/CI image; docker/prod/Dockerfile builds production. Both are
# pinned to the same framework tag on purpose.)
#
# moqui-runtime is pinned to a full upstream master SHA (DAR-BE-435, 2026-12-01): 4.0.0 plus the
# security commits that pair with the framework fork's upstream 4.0.1 merge (transition authz-action on
# the Tools screens, same-origin login redirects, signed-in-only preference endpoints). No upstream tag
# carries them yet, so it is fetched by SHA like the framework (a full 40-char SHA; the short form will
# not fetch). Move it to the 4.0.1 tag once upstream cuts one. CI's getRuntime clones runtime master
# (addons.xml), which holds this commit. moqui-sftp v1.0.3 is the latest upstream tag. Those two are
# immutable refs; MOQUI_FRAMEWORK_REF above is NOT — see the trade-off note.
ARG MOQUI_FRAMEWORK_REF=master
ARG MOQUI_RUNTIME_REF=726c3ef75779e2f7b4a7449766af4585e838bda1
# moqui-atomikos retired: Moqui 4 embeds Bitronix as the default JTA TM; no separate Atomikos component needed.
ARG MOQUI_SFTP_REF=v1.0.3
ARG DARPAN_REF=main
ARG DARPAN_HOTWAX_REF=main
ARG SHOPIFY_DARPAN_REF=main
ARG NETSUITE_DARPAN_REF=main
ARG DATABASE_DARPAN_REF=main
# darpan-agent (DAR-BE-159): the embedded Claude agent. Off unless DARPAN_AGENT_ENABLED=true AND a tenant has
# agentEnabled=Y; it reads ANTHROPIC_API_KEY from the container env at run time (never baked into the image). Like
# moqui-gql it compileOnly-depends on darpan, so it is built by its own jar task below.
ARG DARPAN_AGENT_REF=main
ARG MOQUI_GQL_REF=main
# moqui-rules (DAR-BE-318): the rules.* entities and services darpan calls; nothing depends on it, so it has its own jar task below.
ARG MOQUI_RULES_REF=main
# moqui-jexl (DAR-BE-334): tenant queries' sandbox, read step and deliveries; darpan depends on it, built by its own jar task below.
ARG MOQUI_JEXL_REF=v0.2.3

WORKDIR /

# Every repo below is public (DAR-OPS-004), so the clones need no credential. The optional BuildKit secret
# (`--secret id=netrc,src=<file>`) is only for a private fork override; it lives for this RUN alone and the
# file is removed in the same layer (never a build arg: those persist in `docker history`). aws/deploy.sh
# also anchors its cache-bust ARG on this mount line.
RUN --mount=type=secret,id=netrc,target=/root/.netrc.secret,required=false \
    set -e; \
    if [ -s /root/.netrc.secret ]; then \
        cp /root/.netrc.secret /root/.netrc; \
        chmod 600 /root/.netrc; \
    fi; \
    git init /moqui-framework && git -C /moqui-framework remote add origin https://github.com/drpn-ai/moqui-framework.git && git -C /moqui-framework fetch --depth 1 origin "$MOQUI_FRAMEWORK_REF" && git -C /moqui-framework checkout --detach FETCH_HEAD; \
    git init /moqui-framework/runtime && git -C /moqui-framework/runtime remote add origin https://github.com/moqui/moqui-runtime.git && git -C /moqui-framework/runtime fetch --depth 1 origin "$MOQUI_RUNTIME_REF" && git -C /moqui-framework/runtime checkout --detach FETCH_HEAD; \
    git clone --depth 1 -b "$MOQUI_SFTP_REF"      https://github.com/moqui/moqui-sftp.git       /moqui-framework/runtime/component/moqui-sftp; \
    git clone --depth 1 -b "$DARPAN_REF"          https://github.com/drpn-ai/darpan.git          /moqui-framework/runtime/component/darpan; \
    git clone --depth 1 -b "$DARPAN_HOTWAX_REF"   https://github.com/drpn-ai/darpan-hotwax.git  /moqui-framework/runtime/component/darpan-hotwax; \
    git clone --depth 1 -b "$SHOPIFY_DARPAN_REF"  https://github.com/drpn-ai/shopify-darpan.git /moqui-framework/runtime/component/shopify-darpan; \
    git clone --depth 1 -b "$NETSUITE_DARPAN_REF" https://github.com/drpn-ai/netsuite-darpan.git /moqui-framework/runtime/component/netsuite-darpan; \
    git clone --depth 1 -b "$DATABASE_DARPAN_REF" https://github.com/drpn-ai/database-darpan.git /moqui-framework/runtime/component/database-darpan; \
    git clone --depth 1 -b "$DARPAN_AGENT_REF"    https://github.com/drpn-ai/darpan-agent.git   /moqui-framework/runtime/component/darpan-agent; \
    git clone --depth 1 -b "$MOQUI_GQL_REF"       https://github.com/drpn-ai/moqui-gql.git      /moqui-framework/runtime/component/moqui-gql; \
    git clone --depth 1 -b "$MOQUI_RULES_REF"     https://github.com/drpn-ai/moqui-rules.git    /moqui-framework/runtime/component/moqui-rules; \
    git clone --depth 1 -b "$MOQUI_JEXL_REF"      https://github.com/drpn-ai/moqui-jexl.git     /moqui-framework/runtime/component/moqui-jexl; \
    rm -f /root/.netrc; \
    chown -R 1000:1000 /moqui-framework

WORKDIR /moqui-framework

# Fix 2026-06-27: GRADLE_USER_HOME must land inside /moqui-framework/ (owned by uid 1000, DAR-OPS-002)
# so the non-root moqui user can write the Gradle distribution during the boot's upgrade-data load.
ENV GRADLE_USER_HOME=/moqui-framework/.gradle

# Make Temurin 21 the default JDK for BOTH the build (Gradle 9 needs JVM 17+; the addRuntime step
# below fails on the base image's default JDK 11) and the runtime (`exec java` MoquiStart + the
# entrypoint's gradlew upgrade-data load — Moqui 4 needs JDK 21). Overrides the base image's JDK 11.
COPY --from=jdk21 /opt/java/openjdk /opt/java/openjdk
ENV JAVA_HOME=/opt/java/openjdk
ENV PATH="/opt/java/openjdk/bin:${PATH}"

# Fail the build immediately if the active java is not JDK 21 (e.g. base-image PATH drift
# re-exposing its bundled JDK 11). Everything downstream (Gradle 9, Moqui 4, Spark 4.2) requires 21.
RUN java -version 2>&1 | grep -q 'version "21' \
    || { echo "ERROR: active java is not JDK 21:" >&2; java -version >&2; exit 1; }

# Copy production configuration from the BUILD CONTEXT (repo root of darpan-docker-config —
# build with `docker build -f docker/Dockerfile .`). This repo is the sole home of the Docker
# config; the darpan component's embedded docker/ directory was removed 2026-07-04 (1af89e7),
# so nothing may be copied out of the cloned component anymore.
COPY --chown=1000:1000 docker/MoquiProductionConf.xml runtime/conf/
# Guard the SameSite swap: if the upstream framework ever drops the LAX marker, this would silently
# no-op and downgrade cookie policy. Fail the docker build instead.
RUN grep -q '__SAME_SITE_LAX__' framework/src/main/webapp/WEB-INF/web.xml \
    && sed -i 's/__SAME_SITE_LAX__/__SAME_SITE_NONE__/g' framework/src/main/webapp/WEB-INF/web.xml \
    && chown 1000:1000 framework/src/main/webapp/WEB-INF/web.xml
# Guard the framework build.gradle patch (adds the Spark --add-exports for JDK 17/21 and flips the
# run/load tasks to append-form jvmArgs). The patch is coupled to the framework build.gradle structure
# at MOQUI_FRAMEWORK_REF; if that ref is bumped and upstream build.gradle drifts, a bare `git apply`
# fails with a cryptic "patch does not apply" at a line number. Dry-run first, fail loudly with a
# regeneration hint, then apply for real.
COPY docker/buildGradle.patch /tmp/buildGradle.patch
RUN git apply --check /tmp/buildGradle.patch 2>/dev/null \
    || { echo "ERROR: buildGradle.patch no longer applies to moqui-framework @ ${MOQUI_FRAMEWORK_REF}." >&2; \
         echo "       Upstream build.gradle has drifted from what the patch targets. Regenerate it:" >&2; \
         echo "       check out moqui-framework at that ref, re-apply the Spark --add-exports +" >&2; \
         echo "       append-form jvmArgs edits, then 'git diff build.gradle' >" >&2; \
         echo "       docker/buildGradle.patch in darpan-docker-config, and rebuild." >&2; \
         exit 1; }; \
    git apply /tmp/buildGradle.patch && rm -f /tmp/buildGradle.patch && chown 1000:1000 build.gradle

#Create war file. Build the moqui-gql engine jar FIRST: it contributes a GqlToolFactory loaded at
# ECF init and vendors graphql-java into its lib/. Nothing depends on it in the build graph (it
# compileOnly-depends on darpan, not vice-versa), so addRuntime alone would not build it and the
# server would fail to load the component at startup.
#
# Dependencies come through a BuildKit cache kept by UAT builds on the host (DAR-OPS-011): Maven
# Central blocks an IP that re-downloads the whole graph on each build (429). The image keeps its own
# complete GRADLE_USER_HOME, since the entrypoint's upgrade-data load runs gradlew at start, so the cache
# only seeds it and is refreshed from it. gradle-cache-prune.init.gradle (this step only) drops seeded
# files unused for a day, so old versions do not pile up in the image; --no-daemon lets that cleanup
# finish before the copy-back. An empty cache (CodeBuild, a first build, --no-cache) works as before.
COPY docker/gradle-cache-prune.init.gradle /tmp/gradle-cache-prune.init.gradle
RUN --mount=type=cache,id=darpan-gradle,target=/gradle-cache,sharing=locked \
    set -e; \
    mkdir -p "$GRADLE_USER_HOME/caches" "$GRADLE_USER_HOME/init.d"; \
    if [ -d /gradle-cache/modules-2 ] && [ -d /gradle-cache/journal-1 ]; then \
        cp -a /gradle-cache/modules-2 /gradle-cache/journal-1 "$GRADLE_USER_HOME/caches/"; \
    fi; \
    mv /tmp/gradle-cache-prune.init.gradle "$GRADLE_USER_HOME/init.d/gradle-cache-prune.gradle"; \
    ./gradlew --no-daemon :runtime:component:moqui-gql:jar :runtime:component:darpan-agent:jar :runtime:component:moqui-rules:jar :runtime:component:moqui-jexl:jar addRuntime; \
    rm -f "$GRADLE_USER_HOME/init.d/gradle-cache-prune.gradle"; \
    rm -rf /gradle-cache/modules-2 /gradle-cache/journal-1; \
    cp -a "$GRADLE_USER_HOME/caches/modules-2" "$GRADLE_USER_HOME/caches/journal-1" /gradle-cache/; \
    find /moqui-framework \( ! -user 1000 -o ! -group 1000 \) -exec chown -h 1000:1000 {} +

#Extract war file.
WORKDIR /moqui-deploy
COPY --chown=1000:1000 docker/entrypoint.sh /moqui-deploy/entrypoint.sh

RUN chmod +x entrypoint.sh
RUN jar -xvf /moqui-framework/moqui-plus-runtime.war && chown -R 1000:1000 /moqui-deploy

# DB_LOAD is the ops-runbook command for a first-time full DB load (entrypoint.sh does NOT run it).
# darpan-seed-initial/darpan-seed must be INSIDE -Ptypes — loadProduction only forwards -Ptypes; a
# -Praw flag is read by no gradle task (silent no-op). Loader flags go as MoquiStart args instead,
# e.g.: java -jar moqui-plus-runtime.war load conf=$CONF_FILE types=darpan-seed dummy-fks
ENV DB_LOAD="./gradlew loadProduction -Ptypes=seed,seed-initial,install,ext-seed,ext,darpan-seed-initial,darpan-seed"
# Audit 2026-06-27 MACH P1 #1: replaced hardcoded -Xms512m/-Xmx4096m with cgroup-aware JDK 21
# container support. JDK 21 respects cgroup v1/v2 memory limits by default (UseContainerSupport=true).
# -XX:MaxRAMPercentage=75.0 caps the heap at 75 % of the container's cgroup limit (leaves headroom for
# Metaspace, thread stacks, NIO direct buffers, and the OS). -XX:InitialRAMPercentage=25.0 avoids
# over-eager reservation at start. Override the entire JAVA_OPTS env var at runtime to change these.
ENV JAVA_OPTS="-XX:InitialRAMPercentage=25.0 -XX:MaxRAMPercentage=75.0 -XX:MaxHeapSize=6g"
ENV CONF_FILE="/moqui-framework/runtime/conf/MoquiProductionConf.xml"
ENV SLEEP="sleep 2"
ENV JWT_KEY=
ENV MOQUI_HOST=
ENV Moqui_DB_HOST=
ENV Moqui_DB_USER=
ENV Moqui_DB_PASSWORD=
ENV Moqui_DB_NAME=
# DAR-OPS-001: an explicit list, no '*'. The 2026-07-02 wildcard was for the old HotWax UAT ingress, which stamped
# Access-Control-Allow-Origin: *; UAT now runs behind Darpan's own AWS load balancer, which does not. With '*' Moqui echoes
# any Origin with credentials, so any website could ride a UAT session. The entrypoint drops a '*' entry too.
ENV Moqui_WEBAPP_ALLOW_ORIGINS="darpan-app-uat.hotwax.io,darpan-app.hotwax.io,darpan-uat.hotwax.io,darpan.hotwax.io,hotwax-darpan-dev.web.app,hotwax-darpan-dev.firebaseapp.com,hc-darpan-uat.web.app,hc-darpan-uat.firebaseapp.com,hc-darpan.web.app,hc-darpan.firebaseapp.com,app-uat.drpn.ai,app.drpn.ai"
ENV WEBAPP_ALLOW_ORIGINS=
ENV ELASTICSEARCH_HOST=
ENV TIME_ZONE=

# Audit 2026-06-26 MACH P0 #1: guarantee the healthcheck probe tool exists regardless of base-image
# contents (idempotent — no-op when curl is already present).
RUN command -v curl >/dev/null 2>&1 || (apt-get update && apt-get install -y --no-install-recommends curl && rm -rf /var/lib/apt/lists/*)

# DAR-OPS-002 / DAR-OPS-027: run as the non-root moqui user (uid/gid 1000), as docker/prod/Dockerfile does since the
# 2026-07-02 TEMP root posture ended (it was for the old HotWax k8s UAT volume; UAT is now Darpan's own AWS, whose EFS
# access point maps every write to 1000:1000, like prod's).
# Everything the container writes at run time is under two trees owned by 1000:1000:
#   /moqui-framework  entrypoint `sed -i` on runtime/conf/MoquiProductionConf.xml (needs the conf DIRECTORY writable),
#                     the boot's gradlew upgrade-data load (GRADLE_USER_HOME .gradle, build/ dirs, runtime/log, txlog, db)
#   /moqui-deploy     the server's live Moqui runtime (MoquiStart uses ./runtime: log, txlog, db, sessions,
#                     datamanager) and execwartmp/
# plus /tmp (Spark scratch, the Anthropic identity token file). Port 8080 needs no root.
# Mounted volumes must let uid 1000 write. A volume holding root-owned files from the root-posture images (a Kubernetes
# persistent volume, e.g.) needs a one-time chown -R 1000:1000, fsGroup: 1000, or runAsUser: 0 on that deployment, or new
# run directories fail with AccessDeniedException. uid 1000 is reused if the base image already has it (USER is numeric
# for that reason).
# Ownership is set in the step that creates each file (clone, COPY --chown, the Gradle build, the WAR extract): a
# chown -R here would copy both trees into a new layer and nearly double the image (2.3 GB -> 4.2 GB measured on prod).
# The guard fails the build if a later edit leaves anything there root-owned.
RUN set -e; \
    getent group 1000 >/dev/null || groupadd --gid 1000 moqui; \
    getent passwd 1000 >/dev/null || useradd --uid 1000 --gid 1000 --create-home --home-dir /home/moqui --shell /usr/sbin/nologin moqui; \
    bad=$(find /moqui-framework /moqui-deploy \( ! -user 1000 -o ! -group 1000 \) -print -quit); \
    if [ -n "$bad" ]; then echo "ERROR: $bad is not owned by 1000:1000; set ownership in the step that creates it" >&2; exit 1; fi
USER 1000:1000

EXPOSE 8080

# /status is bound to 127.0.0.1 (IP-allowlisted) and excluded from server-stats, so in-container health
# polling is cheap and side-effect-free. start-period covers JVM boot + the per-boot upgrade-data load.
HEALTHCHECK --interval=30s --timeout=10s --start-period=300s --retries=3 \
    CMD curl -fsS http://127.0.0.1:8080/status || exit 1

# Audit 2026-06-26 MACH P0 #1: exec-form ENTRYPOINT so ./entrypoint.sh runs as PID 1 (no `/bin/sh -c`
# wrapper); the script's trailing `exec java` then becomes PID 1 and receives SIGTERM directly for an
# orderly Moqui shutdown + Bitronix XA flush. Dropped the dead `&& bash` (unreachable — `tail -F` never
# returned; PID-1 java now holds the container open and `docker stop` works as intended).
ENTRYPOINT ["./entrypoint.sh"]
