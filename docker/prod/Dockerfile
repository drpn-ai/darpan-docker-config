# syntax=docker/dockerfile:1.6
#
# Audit Wave 5 hardening (mirrors ../Dockerfile):
#  - W5 #36 / 2026-06-11 #24: BASE_IMAGE default still names the latest tag for compatibility; CI/prod
#    MUST override with a digest-pinned reference (`maarg-base-os@sha256:<d>`) for reproducible builds.
#    A digest REQUIRES the `@` separator (a `:sha256:...` tag form is an invalid Docker reference), so
#    BASE_IMAGE is a full reference. REQUIRE_PINNED_BASE defaults to 1 (DAR-OPS-004): the build FAILS unless
#    BASE_IMAGE is digest-pinned or is darpan-base:22.04 (Darpan's AWS builds make it in the same build from
#    aws/base.Dockerfile, which pins ubuntu:22.04 by digest). Opt out with `--build-arg REQUIRE_PINNED_BASE=`.
#  - W5 #37 / DAR-OPS-004: every cloned repo is public, so no credential is needed. The GIT_USERNAME /
#    GIT_PASSWORD build-arg fallback is gone; an optional BuildKit `--secret id=netrc` still works for a
#    private fork override and never lands in layer history.
#  - W5 #38: Product refs pinned to tags (darpan v1.0.3 / darpan-hotwax v0.3.0 / shopify-darpan
#    v0.3.0 / netsuite-darpan v0.2.0).
#    moqui-framework / moqui-runtime / moqui-sftp are pinned in-file to stable immutable refs
#    matching the dev baseline (see the ARG block); build args remain available but no override
#    is required for a reproducible build.
ARG BASE_IMAGE=600735190428.dkr.ecr.us-east-1.amazonaws.com/maarg-base-os:OS-22.04-latest

# JDK 21 provider stage. maarg-base-os ships JDK 11 as the default `java`, but Moqui 4, the upstream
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

ARG BASE_IMAGE
ARG REQUIRE_PINNED_BASE=1
RUN set -e; \
    if [ -n "$REQUIRE_PINNED_BASE" ]; then \
        case "$BASE_IMAGE" in \
            *@sha256:*|darpan-base:22.04) ;; \
            *) echo "ERROR: BASE_IMAGE must be digest-pinned (e.g. .../maarg-base-os@sha256:<digest>) or darpan-base:22.04 (got '$BASE_IMAGE'). Pass --build-arg REQUIRE_PINNED_BASE= to build from a tag anyway." >&2; \
               exit 1 ;; \
        esac; \
    fi

# moqui-framework: pinned to the drpn-ai FORK, branch master. That branch is upstream v4.0.0 +
# PR #705 (embed-bitronix), the merge this stack requires, since Bitronix is the default JTA TM and
# moqui-atomikos is retired — PLUS the login self-deadlock fix, merged to the fork's mainline as
# 8cde954b. Without that fix a login deadlocks against itself: getLoginKey issued the FK-child
# UserLoginKey insert under requireNewTransaction, which SUSPENDS a caller already holding an X lock
# on the parent USER_ACCOUNT row, so the insert waits on its own caller until
# innodb_lock_wait_timeout. That is a PRODUCTION defect, which is why this pin moves here and not
# only in the dev/UAT image. Upstream has neither the fix nor any tag containing Bitronix (the
# v4.0.0 tag predates that merge by 6 commits).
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
# RETIREMENT: when the fix is merged upstream, repoint this ARG, docker/Dockerfile, and the darpan
# component's .github/workflows/ci.yml framework clone at an upstream ref that contains it, and drop
# the fork. All three must move together, or CI stops testing what production actually runs.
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
# darpan history was reset 2026-07-03 (repo detached from the hotwax fork network); pre-reset tags
# no longer exist on the remote. v1.0.0 is the first post-reset tag — never fall back to v1.x/v2.x
# pre-reset refs.
# darpan v3.4.0: peak periods and sync pulse (DAR-BE-328); one Keep decision in Spark after every read (DAR-BE-318).
# It moves with darpan-hotwax v1.3.0, netsuite-darpan v0.7.0, shopify-darpan v0.11.0, darpan-agent v0.5.0 and moqui-rules
# v0.2.0: the system extractors no longer filter at the read, so no image may mix 3.4.0 core with older system repos.
# 3.4.1 (DAR-BE-338, hotfix): automations keep their own filters again. Moves only DARPAN_REF; the 3.4.0 note stands
# for the rest.
# 3.4.2 (DAR-BE-341, DAR-BE-339, hotfix): Run now reads both sides in the run's tenant; every unmatched exchange is
# looked up. Moves only DARPAN_REF.
# 3.4.3 (DAR-UI-138, DAR-BE-344, hotfix): per-user pinned queries (save#TenantQueryPins); moves NETSUITE_DARPAN_REF to
# v0.7.1 with it: SALES_LINES reads LINE_SUM / LINE_ITEMS as order sub-selects, which the Malbon and Gorjana R4/R1
# conclusion packs read. The other pins stay at their 3.4.0 tags.
# 3.4.4 (backend hotfix: DAR-BE-351 regular runs look up every missing row, DAR-BE-347, DAR-BE-348 audit priorities,
# DAR-BE-350, DAR-BE-252, DAR-BE-340, DAR-OPS-015): moves MOQUI_GQL_REF to v1.1.1 (audit priority in the schema, which
# darpan 3.4.4's report and findings serve), DARPAN_AGENT_REF to v0.5.1 (send#AgentTurn takes the statement darpan
# 3.4.4 sends) and DATABASE_DARPAN_REF to v0.4.1 (PostgreSQL driver 42.7.15). The other pins stay.
# 3.4.5 (backend hotfix: DAR-BE-353 each statement lists only the causes it can reach, DAR-BE-354 Shopify orders aged so
# the brain's 24 h grace reaches them): moves DARPAN_HOTWAX_REF to v1.3.1 with it (a HotWax orders run side can keep
# exchange orders, DAR-BE-345; the returns read reads by the return's Shopify order id, DAR-BE-352). darpan 3.4.5's
# upgrade data carries v1.3.1's OMS_GQL connector row. The other pins stay.
# 3.4.6 (backend + app hotfix: DAR-BE-015 run errors go to Darpan, DAR-BE-358 Unexplained CSV, DAR-BE-360 payment
# status, DAR-BE-357, DAR-BE-355): moves DARPAN_HOTWAX_REF to v1.3.2 (HotWax order reads take changedSince, which
# darpan 3.4.6's audit re-check passes, DAR-BE-356) and SHOPIFY_DARPAN_REF to v0.11.1 (the completed-returns read
# carries the order's status, total and dates, DAR-BE-359). The other pins stay.
# 3.4.9 (backend + app 4.4.11: DAR-BE-361 acknowledge findings + feedback to Darpan, DAR-BE-369 Re-check all): moves
# DARPAN_REF only. The other pins stay.
# 3.5.1 (DAR-BE-377: the sync pulse reads Shopify orders upstream; DAR-BE-378: errors never reach client chat rooms):
# moves DARPAN_REF only. The other pins stay.
# 3.6.0 (the DAR-OPS-029 code-health sweep, contract 7): moves EVERY component pin with it. The sweep changed each
# component's services or entities against darpan 3.6.0 (NsRestletConfig dropped, NetSuite inventory path deleted, OMS
# lookups fail closed, Shopify erasure, database query fence, GraphQL cost walk), so no image may mix 3.6.0 core with an
# older component tag. moqui-rules moves to v0.2.1 (OC242); moqui-jexl is unchanged. Steve Madden takes 3.6.0 from its own
# sm-v3.6.0 tag (the Jenkins variant, cut off docker-config v3.6.0 when SM rolls, after one clean prod morning), never
# from this file on main.
# 3.6.1 (hotfix on 3.6, contract 7 unchanged: the post-3.6.0 work on main, DAR-BE-417/418/419/420/402/404/400/414a/399/
# 409/413 and the DAR-OPS-030 CI): moves EVERY component pin except moqui-jexl. DAR-BE-417 must ship as one set (darpan's
# live re-check with database-darpan, darpan-hotwax and moqui-gql), DAR-BE-418's Keep extract identity is read by
# darpan-hotwax and netsuite-darpan, DAR-BE-420's connection bin spans hotwax, shopify and database. darpan-agent v0.5.3
# carries CI changes only. Steve Madden takes it from its own sm-v3.6.1 tag at its roll, and needs fork master >= 30c6d701
# before darpan 3.6.1 (DAR-BE-402's exact record keys), never from this file on main.
# 3.6.2 (patch on 3.6, contract 7 unchanged: DRP-161, DAR-BE-392, DAR-UI-169, DAR-BE-426/428/429/430/432/433, DRP-170,
# DRP-172, DAR-BE-434): moves DARPAN_REF, SHOPIFY_DARPAN_REF (v0.13.2: DRP-172 returnStatus, DAR-BE-434 isCancelled) and
# DARPAN_HOTWAX_REF (v1.5.2: DAR-BE-434 isCancelled, its OMS_ORDERS_GQL_V1 definition row reaches the database by the
# boot load of every darpan-seed file). Every other pin stays on its 3.6.1 tag.
# 3.6.3 (patch on 3.6, contract 7 with four GraphQL API key methods: DAR-BE-430, DAR-BE-435, DAR-BE-438, DAR-BE-439,
# DAR-BE-440, DAR-BE-161, DAR-DOCS-010, DRP-173, DRP-174): moves DARPAN_REF, SHOPIFY_DARPAN_REF (v0.13.3: DAR-BE-440),
# MOQUI_GQL_REF (v1.1.4: the API key outputs darpan 3.6.3's facade reads, so the two move together) and DARPAN_AGENT_REF
# (v0.5.4: DAR-BE-161, DRP-173). Framework master (upstream 4.0.1 merge) and runtime 726c3ef7 come from DAR-BE-435
# above. Every other pin stays on its 3.6.1 or 3.6.2 tag.
# 3.6.6 (patch on 3.6, contract 7 unchanged: DAR-BE-453, DAR-UI-174): moves DARPAN_REF, DARPAN_HOTWAX_REF (v1.5.4: every
# order read carries billToCustomer, salesChannelEnumId and shipGroups), SHOPIFY_DARPAN_REF (v0.13.5: shippingLine.title
# and app.name) and NETSUITE_DARPAN_REF (v0.9.3: the ADDRESSEE column) together: darpan 3.6.6's cards read those fields.
# Every other pin stays on its 3.6.4 tag.
# 3.6.7 (patch on 3.6.6, cut before 3.6.6 reached prod: a conclusion lookup's name is no field of a side's read, DAR-BE-453)
# moves only DARPAN_REF; never deploy 3.6.6 alone.
# 3.6.8 (patch on 3.6.7 with app 4.5.11: a store sale's ship method is No shipping; a sales order line carries its order's
# total, DAR-BE-453) moves only DARPAN_REF.
# 3.6.9 (patch on 3.6.8: an order line's item type, DAR-BE-454; DRP-179/191/192/193 fixes; STRAY_PERIOD_FINDINGS cleanup,
# DAR-BE-443) moves DARPAN_HOTWAX_REF v1.5.5 and SHOPIFY_DARPAN_REF v0.13.6 with it (see the component block below).
# 3.6.10 (3.6.9 plus DAR-BE-454's drift-check fix, an automation with an extract option reads in sync; 3.6.9 never had
# an image) moves only DARPAN_REF; the 3.6.9 component pins below stay.
# 3.7.2 (hotfix, contract 7 unchanged: DAR-BE-460 a peak-held audit's blank date opens the held morning) moves only
# DARPAN_REF; the 3.7.1 pins below stay. Cut from UAT's build uat-main-202612081124-e864bca (darpan eb8cf9e5).
# 3.7.1 (hotfix, contract 7 plus list#TenantMembers: DAR-BE-458 query webhook delivery and the auditReport source,
# DAR-BE-459 new-device and CLI sign-in emails, DAR-UI-181 schedule recipients, DAR-BE-457 line-id fields, DAR-BE-444 a)
# moves DARPAN_REF with DARPAN_HOTWAX_REF v1.6.1, SHOPIFY_DARPAN_REF v0.14.1 and DARPAN_AGENT_REF v0.6.1; the other pins
# stay. Cut from UAT's build uat-main-202612081004-d018c04: framework master was e3f4ea3f, as for 3.7.0; database-darpan
# and moqui-rules ran their licence-only heads there (15b3e1b, b4949a8), the same code as v0.4.3 and v0.2.2.
# 3.7.0 (minor, contract 7 plus two admin methods: DAR-BE-455 HotWax open-order snapshots, DAR-BE-456/DAR-ADMIN-020 Shopify
# API 2026-10 and the version board, DAR-UI-176 the agent on a run, DRP-196 and the Linear fixes) moves DARPAN_REF with
# DARPAN_HOTWAX_REF v1.6.0, SHOPIFY_DARPAN_REF v0.14.0, NETSUITE_DARPAN_REF v0.10.0 and DARPAN_AGENT_REF v0.6.0 (see the
# component blocks below). Cut from UAT's build uat-main-202612050821-6f553c0: framework master was e3f4ea3f (DRP-194);
# for a byte-identical image pass --build-arg MOQUI_FRAMEWORK_REF=e3f4ea3fe9a066f8ccc4124e065e263563ac1d85 if master has moved.
# 3.9.0 (minor, facade contract 8: deny#CliLogin removed, DAR-UI-185; DAR-UI-184 Insight/Routine, DAR-BE-461 sign-in email
# tables, DAR-BE-311/312 data-as-config, DAR-BE-177 slice A, DAR-BE-035 Shopify product variants) moves DARPAN_REF with
# DARPAN_HOTWAX_REF v1.8.0, SHOPIFY_DARPAN_REF v0.16.0, NETSUITE_DARPAN_REF v0.12.0 and DARPAN_AGENT_REF v0.8.0. Cut from
# main with no UAT build (UAT's database stopped; Aditi 2026-12-10 "cut and push to prod directly"); app v4.8.0 with it.
# 3.9.1 (hotfix on 3.9.0, contract 8 unchanged: DAR-BE-463 an insight schedule held to some weekdays, afterRunDay;
# app v4.8.1 with DRP-232 and DRP-233) moves only DARPAN_REF; the 3.9.0 component pins below stay.
# 3.9.2 (hotfix on 3.9.1, contract 8 unchanged: DAR-BE-465 insights read every finding whole, records and the finding
# document; app v4.8.2 with DRP-234) moves DARPAN_REF and DARPAN_AGENT_REF v0.8.1; the 3.9.0 component pins stay.
# 3.9.4 (hotfix on 3.9.3, contract 8 unchanged: DRP-236 Re-check all at most 100 orders a run; DAR-BE-467 the feedback
# agent reads a finding's feedback note) moves DARPAN_REF and DARPAN_AGENT_REF v0.8.2; the other pins stay.
# 3.9.5 (hotfix on 3.9.4, contract 8 unchanged: DAR-BE-476 an audit re-checks its ended periods' open findings each
# morning, as far back as set; DAR-BE-474 a fix line names a list's items) moves only DARPAN_REF; the other pins stay.
# 3.10.0 (contract 9: get#ServerInfo drops serverInfo.sqlReadOnlyConfigured, DAR-ADMIN-017; app v4.8.8, admin app e0fe73a)
# moves DARPAN_REF, DARPAN_HOTWAX_REF v1.9.0 (see below) and DARPAN_AGENT_REF v0.8.3 (run triage says 'is set' / 'is blank',
# DAR-OPS-034); the other pins stay.
ARG DARPAN_REF=v3.10.0
# darpan v3.3.1 (hotfix, tagged off main: v3.3.0 + a run's reads ask for its conclusion tree's fields, DAR-CLIENT-006)
# moves only DARPAN_REF; the 3.3.0 note stands for the rest.
# darpan v3.3.0 (minor, facade contract 4: 33 methods added; emails, settings, jobs, retention, mascot words and the
# agent's config are edited in production, DAR-BE-303..307/313/315) moves DARPAN_AGENT_REF to v0.4.0 with it: the agent
# calls core DarpanSettings, AgentConfig and AdminAuditSupport, and darpan's contract reads the agent's admin services,
# so neither tag builds a valid image with the other's previous tag. darpan-hotwax, shopify-darpan, netsuite-darpan,
# database-darpan and moqui-gql have no commits since 3.2.1 and keep their tags.
# darpan v3.2.1 (hotfix: the two-factor policy guard needs the setter's second way back in, DAR-BE-302) moves only
# DARPAN_REF; the 3.2.0 note stands for the rest.
# darpan v3.2.0 (minor, facade contract 4: two methods added) moves three pins below: darpan (admin CLI browser
# sign-in DAR-BE-295, Darpan admin role DAR-BE-296, two-factor for everyone + reminders DAR-BE-297, passkey-only
# sign-in DAR-BE-301, themed emails DAR-BE-298), darpan-hotwax v1.2.0 (exchange orders in itemQuantity, DAR-BE-300)
# and darpan-agent v0.3.0 (write#EmailSmile, DAR-BE-298). shopify-darpan, netsuite-darpan, database-darpan and
# moqui-gql have no commits since 3.1.0 and keep their 3.1.0 tags.
# darpan v2.1.12 moves alone: an audit can play the month that just ended (DAR-BE-178).
# darpan v3.0.2 (hotfix on 3.0; no darpan v3.0.1: that number is docker-config's agent-only hotfix) moves
# darpan-hotwax v1.0.1, shopify-darpan v0.9.1, netsuite-darpan v0.5.1 and darpan-agent v0.1.2 with it: the NetSuite ->
# HotWax ship-group count (DAR-BE-245, darpan entity field + hotwax lookup + netsuite LINKED_LOCATIONS template) and
# itemQuantity on HotWax and Shopify orders (DAR-BE-251). database-darpan and moqui-gql have no commits; unchanged.
# darpan v3.0.0 (major: facade contract 3 -> 4) moves EVERY component pin below. Its OMS source config drops
# ordersPath/returnsPageSize (OMS reads are GraphQL only, DAR-BE-052, darpan-hotwax v1.0.0); audit findings are
# open or fixed only, so moqui-gql v1.0.0's audit types drop pending/pendingUntil/graceDays (DAR-BE-206) and v0.1.1
# cannot serve it; the agent tools (DAR-BE-159) and CLI reads (DAR-CLI-003) land in darpan-agent v0.1.0,
# shopify-darpan v0.9.0, netsuite-darpan v0.5.0 and darpan-hotwax v1.0.0; database-darpan v0.3.0 verifies the
# server's identity (DAR-BE-082). Spark 4.2.1 + Drools 10.2.0 (DAR-BE-185/184) ship with darpan v3.0.0.
# darpan-hotwax/shopify-darpan tags below v0.3.0 predate the JDK 21 / Moqui 4 / Gradle 9 migration
# and still declare the removed :runtime:component:moqui-atomikos project — they cannot build on
# this stack. v0.5.0 tags == the component mains cut with darpan v1.2.0 (the seeded connector
# registry rows reference healthCheckServiceName probes, pairLookupServiceName, and the Shopify
# exchange-state/sweep lookups, all introduced in v0.5.0 — move these pins together with
# DARPAN_REF).
# darpan v1.4.0 seeds the OMS_TRANSFER_ORDERS connector registry row, whose extractServiceName and
# remoteSendServiceName both name extract#HotWaxOmsTransferOrders — a service that exists only in
# darpan-hotwax v0.7.0. A v1.4.0/v0.6.0 pairing seeds a connector row pointing at a service the
# image does not contain, so DARPAN_HOTWAX_REF moves with DARPAN_REF.
# netsuite-darpan stays at v0.2.0 — no commits in this range. darpan-hotwax stays at v0.8.0 for
# the same reason across 1.5.0..1.5.1.
# darpan v1.5.1 seeds the SHOPIFY_RETURN_REFS rules-board pill $.records[*].returnWorkflowStatus,
# a field emitted only by shopify-darpan v0.6.1. Pinning v1.5.1 against v0.6.0 gives a pill whose
# field is absent from the extract, so every exclusion rule on it matches nothing and reports
# excludedCount 0 — indistinguishable from a feature that was never deployed. SHOPIFY_DARPAN_REF
# moves with DARPAN_REF.
# darpan v2.0.0 moves ALL THREE connector pins. Its upgrade data seeds six connector rows whose
# extractServiceName exists only in the new connector tags: OMS_GQL, OMS_RETURNS_GQL,
# OMS_ORDER_ITEMS and OMS_ORDER_LINE_UNITS (extract#HotWaxOmsGql{Orders,Returns},
# extract#HotWaxOmsOrder{Items,LineUnits}, darpan-hotwax v0.9.0), SHOPIFY_ORDER_LINE_UNITS
# (extract#ShopifyOrderLineUnits, shopify-darpan v0.7.0) and NETSUITE_SUITEQL
# (extract#NetSuiteOrders, netsuite-darpan v0.3.0). The connectors also read darpan 2.0's
# filter verdict (DAR-BE-054 removed firstMatchingRule), so the pairing holds in both directions:
# neither the old connectors against v2.0.0 nor the new connectors against v1.5.1 is a valid image.
# darpan v2.1.0 moves ALL THREE again: each connector tag calls ExcludedRecordsSidecar.discard, which
# darpan v2.0.0 lacks, and darpan 2.1 seeds OMS_ORDER_ITEMS_GQL (extract#HotWaxOmsGqlOrderItems,
# darpan-hotwax v0.10.0) and the NETSUITE diagnostics probe (netsuite-darpan v0.4.0).
# darpan v2.1.1 moves ALL FIVE together (DAR-BE-135): every connector's config create path now
# mints its id and checks tenant ownership against darpan 2.1.1's guards; darpan-hotwax v0.10.1 adds
# the OMS orders page retry (DAR-BE-142); shopify-darpan v0.8.1 serves the completedReturns option
# darpan 2.1.1's connector row declares (DAR-BE-137).
# darpan v2.1.2 moves all three again: darpan 2.1.2 seeds the SHOPIFY paymentTransactionIds and OMS_GQL
# paymentRefNums fields its "all in" rules read, which only shopify-darpan v0.8.2 and darpan-hotwax v0.10.2
# emit (DAR-BE-153); its gorjana R21 reads netsuite-darpan v0.4.2's ITEM_AMOUNT column macro (DAR-BE-149).
# darpan v2.1.3 moves darpan-hotwax v0.10.3 with it: darpan 2.1.3 seeds the OMS_GQL salesChannelEnumId pill, which
# only darpan-hotwax v0.10.3's GraphQL order read can select (DAR-BE-153, Steve Madden's POS exclusion).
# darpan v2.1.4 moves shopify-darpan v0.8.3 with it: a voided AUTHORIZATION no longer counts in paymentTransactionIds,
# which darpan's "all in" / "contains all" rules read (DAR-BE-153, 19 cancelled orders on Steve Madden's first run).
# darpan v2.1.5 moves all three: shopify-darpan v0.8.4 emits transactionIds (every successful transaction id, which a
# HotWax OPP refnum must be among, DAR-BE-153); darpan's OMS_PRODUCTS_GQL connector row names darpan-hotwax v0.10.4's
# extract#HotWaxOmsGqlProducts and gorjana R22 reads netsuite-darpan v0.4.3's ACTIVE_ITEMS template (DAR-BE-157).
# darpan v2.1.6 moves shopify-darpan v0.8.5 with it: the Shopify bulk read streams to disk instead of holding a month in
# heap (DAR-BE-162, Steve Madden run 100766 OOMed a 2 GB JVM); darpan 2.1.6 adds retry from the failed step (DAR-BE-163).
# darpan v2.1.7 moves alone: a key on more than one record is a finding, never a failed compare (DAR-BE-165).
# darpan v2.1.8 moves alone: the compare reads each JSON extract's records one per line, so a month fits the heap (DAR-BE-166).
# darpan v2.1.9 moves alone: rule batches are released once run and matched pairs come 2,000 at a time (DAR-BE-166).
# darpan v2.1.10 moves alone: a conclusion tree saves on a compare scope with no scopeMode (DAR-BE-168).
# darpan v2.1.11 moves alone: an audit's first play runs (DAR-BE-172); a lookup can attach every record under a key (DAR-BE-174).
# darpan v3.6.9 moves darpan-hotwax v1.5.5 and shopify-darpan v0.13.6 with it (DAR-BE-454): darpan's order lines read the
# productTypeId and isGiftCard/requiresShipping the two components' reads now carry; shopify-darpan v0.13.6 also reads
# completed returns by key (DRP-191). Move the three together.
# darpan v3.7.1 moves darpan-hotwax v1.6.1 (OMS_NETSUITE_RECON_REPORT_POST_V1, the destination darpan 3.7.1's query webhook
# posts to; completedLineIds, DAR-BE-457) and shopify-darpan v0.14.1 (closedLineIds) with it; netsuite-darpan stays.
# darpan v3.7.0 moves darpan-hotwax v1.6.0, netsuite-darpan v0.10.0 and shopify-darpan v0.14.0 with it: DAR-BE-455's
# read by change keeps its change marks on darpan's executions, reads them from darpan-hotwax's HotWaxOmsOpenOrderSnapshot,
# and netsuite-darpan's read by change asks darpan-hotwax for them (basisUnusable); shopify-darpan v0.14.0 carries API
# 2026-10 and SHOPIFY_API_2026_10, whose moved connections every older build refuses. Move the four together.
# darpan v3.5.3 moves darpan-hotwax v1.4.1 and netsuite-darpan v0.8.1 with it (DAR-BE-320): netsuite-darpan's audit read by change
# calls darpan-hotwax's read#HotWaxOmsChangedOrderIds, so the two move together; shopify-darpan stays at v0.12.0.
# darpan v3.5.0 moves darpan-hotwax v1.4.0, shopify-darpan v0.12.0 and netsuite-darpan v0.8.0 with it: they carry the ID
# index's sources and drop the live lookup's read rows (DAR-BE-374); darpan 3.5.0's index reads nothing without them.
# darpan v3.4.13 moves darpan-hotwax v1.3.5, shopify-darpan v0.11.3 and netsuite-darpan v0.7.2 with it: they carry the
# order lookup's product reads and links (DAR-CLI-008 part 3), and darpan's lookup#Order finds nothing without them.
# darpan v3.9.0 moves darpan-hotwax v1.8.0, shopify-darpan v0.16.0 and netsuite-darpan v0.12.0 with it (DAR-BE-177 slice
# A): the Shopify and HotWax tenant filter rows and config-version ECAs left darpan core for their components, and
# netsuite-darpan's connector row carries the SuiteQL template fields and lifecycle columns darpan no longer hard-codes
# (DAR-BE-311). An older component under darpan 3.9.0 leaves those tables unfiltered. Move the four together.
# darpan v3.10.0 moves darpan-hotwax v1.9.0 with it (DAR-BE-308 T3/T4): darpan-hotwax's OmsGqlSharedPacer implements darpan's
# darpan.datasource.PacedTurn (absent before 3.10.0) and its definitions declare limits.sharedPacing and read by change,
# which only darpan 3.10.0 reads. Move the two together.
ARG DARPAN_HOTWAX_REF=v1.9.0
ARG SHOPIFY_DARPAN_REF=v0.16.0
ARG NETSUITE_DARPAN_REF=v0.12.0
# Added for v1.5.0. This image did not carry database-darpan before, while the UAT Dockerfile did.
# v1.5.0's upgrade data seeds an enabled DATABASE SourceSystemConnector row whose extractService
# names reconciliation.DatabaseExtractionServices.extract#DatabaseRecords — a service that lives
# only in this component. Without it prod would offer a database source that fails at extraction.
# v0.2.1 (darpan v2.0.0): list/delete source services as XML actions with an explicit tenant
# condition beside DAR-BE-076's entity filter; same service names and parameters. No commits for
# darpan v2.1.0; it compiles against it unchanged.
# v0.2.2 (darpan v2.1.1): another tenant's database source answers exactly like a missing one (DAR-BE-135).
# No commits for darpan v2.1.2; it compiles against it unchanged.
ARG DATABASE_DARPAN_REF=v0.4.4
# moqui-gql v0.1.0 (first tag, with darpan v2.1.0): darpan 2.1's audit report, finding and findings roots
# need it, and the report it serves has no extendedThru. Moves with DARPAN_REF.
# v0.1.1 (darpan v2.1.1): tenant admins mint API keys for their own tenant (DAR-BE-136); public API
# paths refuse cookies (DAR-DOCS-005).
# No commits for darpan v2.1.2; v0.1.1 serves it unchanged.
# v1.1.2 (darpan v3.6.0): the cost walk costs each fragment once and stops at a step budget (OC211, DoS), and a
# connection is costed from every edges and node it reaches (OC243).
# v1.1.3 (darpan v3.6.1): API key mint, disable and rotate re-check access live (DAR-BE-417; ships with darpan 3.6.1).
ARG MOQUI_GQL_REF=v1.2.0
# darpan-agent (DAR-BE-159): the embedded Claude agent. Off unless DARPAN_AGENT_ENABLED=true AND a tenant has
# agentEnabled=Y; it reads ANTHROPIC_API_KEY from the container env at run time (never baked into the image). Like
# moqui-gql it compileOnly-depends on darpan, so it is built by its own jar task below.
# v0.1.0 (first tag, with darpan v3.0.0, which carries the agent entities; darpan v2.1.12 does not, so the two
# move together).
# v0.1.1 (DAR-BE-244): with no key, the agent authenticates by AWS workload identity federation (adds the AWS SDK
# sts module, URLConnection client only). Pairs with darpan v3.0.0 unchanged.
# v0.1.2 (darpan v3.0.2): write#AuditRunWords, Claude Haiku's headline and fix lines for the run update (DAR-BE-207).
# v0.4.0 (darpan v3.3.0): the agent's prompts, role models, prices, texts and per-tenant caps are data, and its budgets,
# timeouts and thresholds are settings (DAR-BE-307, DAR-BE-304). Moves with DARPAN_REF.
# v0.5.0 (darpan v3.4.0): audit read review raises read-economy tickets (DAR-BE-320). Moves with DARPAN_REF.
# v0.5.2 (darpan v3.6.0): one-shot writers record their spend on the tenant ledger (OC186); pastes mask every secret
# shape darpan's shared redactor does, PEM blocks, URL credentials, secret params and Cookie headers included (OC233, OC244).
# v0.5.3 (darpan v3.6.1): CI runs the component's tests (DAR-OPS-030); no runtime change.
# v0.6.0 (darpan v3.7.0): run-scoped agent turns (DAR-UI-176) read darpan 3.7.0's AgentConversation run columns and
# get#AgentRunRecord; ADD_CHECK carries fixOwner (DRP-176), which darpan 3.7.0 accepts. Moves with DARPAN_REF.
# v0.6.1 (darpan v3.7.1): Haiku briefs for the new-device and CLI sign-in emails' smile line (DAR-BE-459). Moves with
# DARPAN_REF.
# v0.8.0 (darpan v3.9.0): the insight agent says insight, never query (DAR-UI-184). Moves with DARPAN_REF.
# v0.8.1 (darpan v3.9.2): the insight author names a finding's codes, records and finding document (DAR-BE-465).
# v0.8.2 (darpan v3.9.4): FeedbackTriageWriter, triage#Feedback for a finding's feedback note (DAR-BE-467). Moves with
# DARPAN_REF.
ARG DARPAN_AGENT_REF=v0.8.3
# moqui-rules (DAR-BE-318): the rules.* entities and services darpan calls, and the ValueChecks class Keep in Spark's
# LIKE/normalized UDFs load at run time. darpan main depends on it compileOnly, so a darpan ref with DAR-BE-318 does
# not even configure without it. Nothing depends on it in the build graph, so it has its own jar task below.
# v0.2.0 (first tag, darpan v3.4.0): rules.* entities, bulk convert#Facts. Moves with DARPAN_REF.
# v0.2.1 (darpan v3.6.0): a fact's number is read bounded (FactConverter.numberOf; OC242, DoS).
# v0.2.2 (darpan v3.6.1): the decisions' halt timer stops when Moqui stops (DAR-BE-414a).
ARG MOQUI_RULES_REF=v0.2.2
# moqui-jexl (DAR-BE-334): tenant queries' sandbox, read step and deliveries. A darpan ref with DAR-BE-334 declares
# depends-on moqui-jexl, so it does not start without it; older darpan refs only load it. Own jar task below.
ARG MOQUI_JEXL_REF=v0.2.3

WORKDIR /

# Every repo below is public (DAR-OPS-004), so the clones need no credential. The optional BuildKit secret
# (`--secret id=netrc,src=<file>`) is only for a private fork override; it lives for this RUN alone and the
# file is removed in the same layer. aws/deploy.sh also anchors its cache-bust ARG on this mount line.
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
# build with `docker build -f docker/prod/Dockerfile .`). This repo is the sole home of the
# Docker config; the darpan component's embedded docker/ directory was removed 2026-07-04
# (1af89e7), so nothing may be copied out of the cloned component anymore.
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

# Create WAR file. Build the moqui-gql engine jar FIRST: it contributes a GqlToolFactory loaded at
# ECF init and vendors graphql-java into its lib/; nothing depends on it in the build graph, so
# addRuntime alone would not build it and the server would fail to load the component at startup.
#
# Dependencies come through a BuildKit cache kept by prod builds on the host (DAR-OPS-011): Maven
# Central blocks an IP that re-downloads the whole graph on each build (429). The image keeps its own
# complete GRADLE_USER_HOME, since the entrypoint's upgrade-data load runs gradlew at start, so the cache
# only seeds it and is refreshed from it. gradle-cache-prune.init.gradle (this step only) drops seeded
# files unused for a day, so old versions do not pile up in the image; --no-daemon lets that cleanup
# finish before the copy-back. An empty cache (CodeBuild, a first build, --no-cache) works as before.
# Its own cache id: a UAT build of unreviewed code must not be able to plant an artifact a prod build trusts.
COPY docker/gradle-cache-prune.init.gradle /tmp/gradle-cache-prune.init.gradle
RUN --mount=type=cache,id=darpan-gradle-prod,target=/gradle-cache,sharing=locked \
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

# Extract WAR file.
WORKDIR /moqui-deploy
COPY --chown=1000:1000 docker/prod/entrypoint.sh /moqui-deploy/entrypoint.sh
# P1 Observability: copy the JSON log4j2 config so the prod JVM emits structured JSON to STDOUT.
# entrypoint.sh activates it with -Dlog4j2.configurationFile. Local dev-stack.sh does NOT set this property
# so developers keep the readable PatternLayout.
COPY --chown=1000:1000 docker/log4j2-json.xml /moqui-deploy/log4j2-json.xml

RUN chmod +x entrypoint.sh
RUN jar -xvf /moqui-framework/moqui-plus-runtime.war && chown -R 1000:1000 /moqui-deploy

# DAR-OPS-021: no deployment configuration lives in this image. Every runtime value comes from the container
# environment (Darpan prod: the task's Environment and Secrets in aws/darpan-prod.yaml). Do not add ENV lines for
# deployment values here; the only ENVs above are the image's own toolchain (JAVA_HOME, PATH, GRADLE_USER_HOME).
#   required (entrypoint.sh fails fast): Moqui_DB_HOST, Moqui_DB_USER, Moqui_DB_PASSWORD, Moqui_DB_NAME,
#                                        entity_ds_crypt_pass, JWT_KEY, JAVA_OPTS
#   optional: Moqui_HOST, TIME_ZONE, Moqui_WEBAPP_ALLOW_ORIGINS (unset keeps MoquiProductionConf.xml's app.drpn.ai),
#             entity_ds_crypt_pass_old, DARPAN_LOAD_UPGRADE_DATA, DARPAN_UPGRADE_DATA_*, DARPAN_APP_BASE_URL,
#             DARPAN_AGENT_ENABLED, ANTHROPIC_*, scheduled_job_check_time
# First-time full DB load (ops runbook; the entrypoint never runs it). darpan-seed-initial/darpan-seed must be INSIDE
# -Ptypes: loadProduction forwards only -Ptypes.
#   ./gradlew loadProduction -Ptypes=seed,seed-initial,install,ext-seed,ext,darpan-seed-initial,darpan-seed

# Audit 2026-06-26 MACH P0 #1: guarantee the healthcheck probe tool exists regardless of base-image
# contents (idempotent — no-op when curl is already present).
RUN command -v curl >/dev/null 2>&1 || (apt-get update && apt-get install -y --no-install-recommends curl && rm -rf /var/lib/apt/lists/*)

# DAR-OPS-002: run as the non-root moqui user (uid/gid 1000), reinstated after the 2026-07-02 TEMP root posture.
# Everything the container writes at run time is under two trees owned by 1000:1000:
#   /moqui-framework  entrypoint `sed -i` on runtime/conf/MoquiProductionConf.xml (needs the conf DIRECTORY writable),
#                     the boot's gradlew upgrade-data load (GRADLE_USER_HOME .gradle, build/ dirs, runtime/log, txlog, db)
#   /moqui-deploy     the server's live Moqui runtime (MoquiStart uses ./runtime: log, txlog, db, sessions,
#                     datamanager) and execwartmp/
# plus /tmp (Spark scratch, the Anthropic identity token file). Port 8080 needs no root.
# Mounted volumes must let uid 1000 write: AWS prod/UAT mount EFS through an access point that maps every write to
# 1000:1000. A volume holding root-owned files from the root-posture images (a Kubernetes persistent volume, e.g.)
# needs a one-time chown -R 1000:1000, fsGroup: 1000, or runAsUser: 0 on that deployment, or new run directories fail
# with AccessDeniedException. uid 1000 is reused if the base image already has it (USER is numeric for that reason).
# Ownership is set in the step that creates each file (clone, COPY --chown, the Gradle build, the WAR extract): a
# chown -R here would copy both trees into a new layer and nearly double the image (2.3 GB -> 4.2 GB measured). The
# guard fails the build if a later edit leaves anything there root-owned.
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
