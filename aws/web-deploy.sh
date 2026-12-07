#!/usr/bin/env bash
# Publish a Darpan web front end to its S3 + CloudFront site on Darpan's own AWS (DAR-OPS-032).
#
#   aws/web-deploy.sh <site> [options]        (run from anywhere; bash 3.2 safe for macOS)
#
# Sites (one aws/darpan-web.yaml stack each, named darpan-web-<site>, in us-east-2):
#   app-uat    darpan-ui        vite mode firebase     UAT project
#   app        darpan-ui        vite mode production   prod project
#   admin-uat  darpan-admin-ui  vite mode firebase     UAT project
#   admin      darpan-admin-ui  vite mode production   prod project
#   crm        prebuilt files only (--dist)            prod project
#
# How a publish works
#   1. Builds the app at a git ref in a throwaway worktree (never your working tree, so another session's
#      uncommitted edits cannot ship). Every site runs type-check first, UAT too (Firebase's UAT build skipped it).
#      The mode's .env file is copied in only when it is untracked (.env.production is gitignored);
#      .env.*.local files never are, since they can hold dev passwords.
#   2. Checks the built JavaScript names the backend the mode's VITE_DARPAN_API_BASE_URL points at, and prints it.
#   3. Without --yes it stops there (exit 6). With --yes it uploads: assets/ first (content-hashed, cached a year,
#      old files kept so open tabs can still load their lazy chunks), then other files, then index.html last
#      (no-cache), so no page ever references a file that is not up yet. Then it invalidates CloudFront and
#      checks the live index.html serves the new entry chunk.
#   Rollback: re-run with --ref <previous ref>, or restore index.html's previous version (the bucket is versioned).
#
# No secrets and no client names belong in this file: the repo is public.
set -euo pipefail

REGION=us-east-2
SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
REPO_ROOT=$(cd "$SCRIPT_DIR/.." && pwd)
WRAPPER_ROOT=$(cd "$REPO_ROOT/.." && pwd)

usage() {
  cat <<'EOF'
Usage: aws/web-deploy.sh <app-uat|app|admin-uat|admin|crm> [options]

  --ref <git-ref>   app repo ref to build. UAT sites default to origin/main; prod sites need it.
  --dist <dir>      skip the build and publish this directory as it is (required for crm).
  --yes             upload and invalidate. Without it: build + check, print the plan, stop.
  -h, --help

Env: DARPAN_UI_DIR, DARPAN_ADMIN_UI_DIR override the app checkouts (default: siblings of this repo).
Exit: 0 published · 2 usage · 3 wrong account / no credentials / no stack · 4 build or check failed
      6 plan shown, re-run with --yes · 7 live site does not serve the new build
EOF
}

die() { local code=$1; shift; echo "web-deploy: $*" >&2; exit "$code"; }
log() { echo "==> $*"; }

[ $# -ge 1 ] || { usage; exit 2; }
case "$1" in -h|--help) usage; exit 0 ;; esac
SITE=$1; shift

case "$SITE" in
  app-uat)   APP_DIR=${DARPAN_UI_DIR:-$WRAPPER_ROOT/darpan-ui};             MODE=firebase;   ENVNAME=uat ;;
  app)       APP_DIR=${DARPAN_UI_DIR:-$WRAPPER_ROOT/darpan-ui};             MODE=production; ENVNAME=prod ;;
  admin-uat) APP_DIR=${DARPAN_ADMIN_UI_DIR:-$WRAPPER_ROOT/darpan-admin-ui}; MODE=firebase;   ENVNAME=uat ;;
  admin)     APP_DIR=${DARPAN_ADMIN_UI_DIR:-$WRAPPER_ROOT/darpan-admin-ui}; MODE=production; ENVNAME=prod ;;
  crm)       APP_DIR=;                                                       MODE=;           ENVNAME=prod ;;
  *) usage; exit 2 ;;
esac
STACK=darpan-web-$SITE

REF=; DIST=; YES=0
while [ $# -gt 0 ]; do
  case "$1" in
    --ref) REF=${2:?--ref needs a value}; shift 2 ;;
    --dist) DIST=${2:?--dist needs a directory}; shift 2 ;;
    --yes) YES=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) die 2 "unknown option: $1" ;;
  esac
done
if [ -n "$DIST" ]; then
  [ -z "$REF" ] || die 2 "--dist and --ref exclude each other"
  [ -f "$DIST/index.html" ] || die 2 "--dist $DIST has no index.html"
  DIST=$(cd "$DIST" && pwd)
else
  [ -n "$APP_DIR" ] || die 2 "$SITE has no build here: pass --dist <dir>"
  [ -d "$APP_DIR/.git" ] || die 2 "no git checkout at $APP_DIR"
  if [ -z "$REF" ]; then
    [ "$ENVNAME" = uat ] || die 2 "$SITE (prod) needs --ref"
    REF=origin/main
  fi
fi

# --- 1. build ----------------------------------------------------------------------------------------------
WORK=
cleanup() {
  if [ -n "$WORK" ] && [ -d "$WORK" ]; then
    # Unlink the node_modules symlink before removing the worktree, so nothing follows it into the real one.
    [ -L "$WORK/src/node_modules" ] && unlink "$WORK/src/node_modules"
    git -C "$APP_DIR" worktree remove --force "$WORK/src" >/dev/null 2>&1 || true
    rm -rf "$WORK"
  fi
}
trap cleanup EXIT

if [ -z "$DIST" ]; then
  case "$REF" in origin/*) log "fetching origin in $(basename "$APP_DIR")"; git -C "$APP_DIR" fetch --quiet origin ;; esac
  SHA=$(git -C "$APP_DIR" rev-parse --verify "$REF^{commit}") || die 2 "unknown ref $REF in $APP_DIR"
  WORK=$(mktemp -d "${TMPDIR:-/tmp}/darpan-web-$SITE.XXXXXX")
  log "building $SITE from $(basename "$APP_DIR") $REF (${SHA:0:7}), vite mode $MODE"
  git -C "$APP_DIR" worktree add --quiet --detach "$WORK/src" "$SHA"
  [ -d "$APP_DIR/node_modules" ] || die 4 "run npm ci in $APP_DIR first"
  ln -s "$APP_DIR/node_modules" "$WORK/src/node_modules"
  for f in .env ".env.$MODE"; do
    if [ -f "$APP_DIR/$f" ] && ! git -C "$APP_DIR" ls-files --error-unmatch "$f" >/dev/null 2>&1; then
      cp "$APP_DIR/$f" "$WORK/src/$f"; log "copied untracked $f"
    fi
  done
  [ -f "$WORK/src/.env.$MODE" ] || die 4 ".env.$MODE missing at $REF and in $APP_DIR"
  (cd "$WORK/src" && npm run --silent type-check) || die 4 "type-check failed at ${SHA:0:7}"
  (cd "$WORK/src" && npx vite build --mode "$MODE" --outDir "$WORK/dist" --emptyOutDir --logLevel warn) \
    || die 4 "vite build failed"
  DIST=$WORK/dist

  # --- 2. check the build points where its mode says --------------------------------------------------------
  API=$(sed -n 's/^VITE_DARPAN_API_BASE_URL=//p' "$WORK/src/.env.$MODE" | tail -1 | tr -d "\"'\r")
  [ -n "$API" ] || die 4 ".env.$MODE sets no VITE_DARPAN_API_BASE_URL"
  grep -rqF "$API" "$DIST/assets" || die 4 "built JavaScript does not contain $API: the mode's env did not load"
  log "build calls backend $API (the site's ConnectSrc must allow it)"
fi
ENTRY=$(grep -o 'assets/index-[A-Za-z0-9_-]*\.js' "$DIST/index.html" | head -1)
[ -n "$ENTRY" ] || ENTRY=index.html
log "entry $ENTRY · $(find "$DIST" -type f | wc -l | tr -d ' ') files"

if [ "$YES" != 1 ]; then
  echo "Plan: publish to stack $STACK ($ENVNAME project). Re-run with --yes to upload."
  exit 6
fi

# --- 3. upload ---------------------------------------------------------------------------------------------
ACCOUNTS_FILE=${DARPAN_AWS_ACCOUNTS_FILE:-$SCRIPT_DIR/accounts.env}
if [ -f "$ACCOUNTS_FILE" ]; then . "$ACCOUNTS_FILE"; fi
case "$ENVNAME" in
  uat)  PROFILE=darpan;      ACCOUNT=${DARPAN_UAT_ACCOUNT:-} ;;
  prod) PROFILE=darpan-prod; ACCOUNT=${DARPAN_PROD_ACCOUNT:-} ;;
esac
[ -n "$ACCOUNT" ] || die 3 "no expected account for $ENVNAME in $ACCOUNTS_FILE (gitignored)"
export AWS_PROFILE=$PROFILE AWS_REGION=$REGION AWS_PAGER=""
ACTUAL=$(aws sts get-caller-identity --query Account --output text 2>/dev/null) \
  || die 3 "no credentials for profile $PROFILE: run aws login --profile $PROFILE"
[ "$ACTUAL" = "$ACCOUNT" ] || die 3 "profile $PROFILE is account $ACTUAL, expected $ACCOUNT"

out() { aws cloudformation describe-stacks --stack-name "$STACK" \
  --query "Stacks[0].Outputs[?OutputKey=='$1'].OutputValue" --output text; }
BUCKET=$(out BucketName 2>/dev/null) || die 3 "stack $STACK not found in $ENVNAME: create it from aws/darpan-web.yaml"
DIST_ID=$(out DistributionId); URL=$(out Url)

log "uploading to s3://$BUCKET"
if [ -d "$DIST/assets" ]; then
  aws s3 sync "$DIST/assets" "s3://$BUCKET/assets" --only-show-errors \
    --cache-control 'public, max-age=31536000, immutable'
fi
aws s3 sync "$DIST" "s3://$BUCKET" --only-show-errors --exclude 'assets/*' --exclude index.html \
  --cache-control 'no-cache'
aws s3 cp "$DIST/index.html" "s3://$BUCKET/index.html" --only-show-errors \
  --cache-control 'no-cache' --content-type 'text/html; charset=utf-8'

log "invalidating CloudFront $DIST_ID"
INV=$(aws cloudfront create-invalidation --distribution-id "$DIST_ID" --paths '/*' --query Invalidation.Id --output text)
aws cloudfront wait invalidation-completed --distribution-id "$DIST_ID" --id "$INV"

# --- 4. check the live site --------------------------------------------------------------------------------
# Resolve the host with dig and pin curl to it: a resolver that looked the name up before its CNAME existed
# keeps answering "no such host" for the zone's negative-cache TTL (an hour on drpn.ai), failing a good deploy.
HOST=${URL#https://}
PIN=()
IP=$(dig +short "$HOST" 2>/dev/null | grep -E '^[0-9.]+$' | head -1 || true)
[ -n "$IP" ] && PIN=(--resolve "$HOST:443:$IP")
LIVE=$(curl -fsS ${PIN[@]+"${PIN[@]}"} "$URL/" | grep -o 'assets/index-[A-Za-z0-9_-]*\.js' | head -1 || true)
if [ "$ENTRY" != index.html ] && [ "$LIVE" != "$ENTRY" ]; then
  die 7 "$URL serves ${LIVE:-nothing} but this build's entry is $ENTRY"
fi
DEEP=$(curl -fsS ${PIN[@]+"${PIN[@]}"} -o /dev/null -w '%{http_code}' "$URL/a/deep/route" || true)
[ "$DEEP" = 200 ] || die 7 "$URL/a/deep/route answered $DEEP: the SPA rewrite is not working"
log "live: $URL serves $ENTRY (deep routes 200). Next: a browser look."
