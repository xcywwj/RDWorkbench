#!/usr/bin/env bash
#
# install-openidea.sh — install the OpenIDEA web server (v0.1.61, macOS arm64)
# for RDWorkbench's `ide.open` tool.
#
# What it installs (default prefix):
#   ~/Library/Caches/RDWorkbench/openidea/runtime/   (构建缓存；build.sh 会把它内置进 RDWorkbench.app)
#     bin/openidea-server        release binary, SHA-256 verified
#     web/dist/                  frontend built from the pinned source tag
#     VERSION                    first line is the version, then provenance
#     README.md                  copy of tools/openidea/README.md
#     LICENSE, NOTICE            Apache-2.0 notice shipped with the project
#
# Sources (pinned):
#   server: https://github.com/l0ng-ai/openidea/releases/download/v0.1.61/
#           openidea-server-macos-aarch64.gz (+ .sha256)
#   dist:   built locally from git tag v0.1.61 (commit 2ecabf4…) because the
#           release's OpenIDEA_aarch64.app.tar.gz only contains the Tauri app;
#           the web frontend is embedded in its binary, not shipped as dist/.
#
# The script is idempotent: a second run with the same version is a no-op
# unless --force is given. Re-running after an upgrade (bump the constants
# below) reinstalls bin/ and web/ and leaves other files in the prefix alone.
#
set -euo pipefail

# ---------------------------------------------------------------------------
# Pinned release facts
# ---------------------------------------------------------------------------
OPENIDEA_VERSION="0.1.61"
OPENIDEA_TAG="v0.1.61"
OPENIDEA_SOURCE_COMMIT="2ecabf4af72cdefcf5dbc08b31f436fc262ad26e"
OPENIDEA_REPO_URL="https://github.com/l0ng-ai/openidea.git"
OPENIDEA_RELEASE_URL="https://github.com/l0ng-ai/openidea/releases/download/${OPENIDEA_TAG}"
OPENIDEA_SERVER_ASSET="openidea-server-macos-aarch64.gz"
OPENIDEA_SERVER_SHA256="8bf85a64051f3d0865de019e2407c0ec3a0d13ac14bc476ed5c962ca17c2e804"
OPENIDEA_PNPM_VERSION="12.30.1"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DEFAULT_INSTALL_DIR="${HOME}/Library/Caches/RDWorkbench/openidea/runtime"
DEFAULT_CACHE_DIR="${HOME}/Library/Caches/RDWorkbench/openidea"

INSTALL_DIR="${OPENIDEA_INSTALL_DIR:-$DEFAULT_INSTALL_DIR}"
CACHE_DIR="${OPENIDEA_CACHE_DIR:-$DEFAULT_CACHE_DIR}"
DIST_DIR_OVERRIDE="${OPENIDEA_DIST_DIR:-}"
FORCE=0
REBUILD_DIST=0

usage() {
  cat <<EOF
Usage: $(basename "$0") [options]

Installs OpenIDEA ${OPENIDEA_VERSION} web server (macOS arm64) for RDWorkbench.

Options:
  --install-dir DIR   Install prefix (default: ${DEFAULT_INSTALL_DIR})
  --cache-dir DIR     Download/build cache (default: ${DEFAULT_CACHE_DIR})
  --dist-dir DIR      Use an already-built frontend dist/ instead of building
                      from source (must contain index.html and boot.js)
  --rebuild-dist      Ignore the cached built dist/ and rebuild it
  --force             Reinstall even if the same version is already present
  -h, --help          Show this help

Environment: OPENIDEA_INSTALL_DIR, OPENIDEA_CACHE_DIR, OPENIDEA_DIST_DIR
Requirements: macOS arm64, curl, git, node/npx (tested with node 24.14.1),
              network access to github.com and the npm registry.
EOF
}

log()  { printf '[openidea] %s\n' "$*"; }
die()  { printf '[openidea] ERROR: %s\n' "$*" >&2; exit 1; }

while [ $# -gt 0 ]; do
  case "$1" in
    --install-dir) [ $# -ge 2 ] || die "--install-dir needs a value"; INSTALL_DIR="$2"; shift 2 ;;
    --cache-dir)   [ $# -ge 2 ] || die "--cache-dir needs a value";   CACHE_DIR="$2";   shift 2 ;;
    --dist-dir)    [ $# -ge 2 ] || die "--dist-dir needs a value";    DIST_DIR_OVERRIDE="$2"; shift 2 ;;
    --rebuild-dist) REBUILD_DIST=1; shift ;;
    --force)       FORCE=1; shift ;;
    -h|--help)     usage; exit 0 ;;
    *) die "unknown argument: $1 (try --help)" ;;
  esac
done

[ "$(uname -s)" = "Darwin" ] || die "this pinned build is macOS-only (got $(uname -s))"
[ "$(uname -m)" = "arm64" ]  || die "this pinned build is macOS arm64 only (got $(uname -m))"
command -v curl >/dev/null 2>&1 || die "curl is required"
command -v shasum >/dev/null 2>&1 || die "shasum is required"
[ -f "$SCRIPT_DIR/README.md" ] || log "warning: $SCRIPT_DIR/README.md not found; it will not be copied"

# ---------------------------------------------------------------------------
# Idempotence: same version already installed → nothing to do
# ---------------------------------------------------------------------------
already_installed() {
  [ -x "$INSTALL_DIR/bin/openidea-server" ] || return 1
  [ -f "$INSTALL_DIR/web/dist/index.html" ] || return 1
  [ -f "$INSTALL_DIR/VERSION" ] || return 1
  [ "$(head -n 1 "$INSTALL_DIR/VERSION" 2>/dev/null || true)" = "$OPENIDEA_VERSION" ] || return 1
  "$INSTALL_DIR/bin/openidea-server" --version 2>/dev/null | grep -q " ${OPENIDEA_VERSION} " || return 1
  return 0
}

if [ "$FORCE" -eq 0 ] && [ -z "$DIST_DIR_OVERRIDE" ] && already_installed; then
  log "OpenIDEA ${OPENIDEA_VERSION} already installed at: ${INSTALL_DIR}"
  log "Use --force to reinstall, or --dist-dir DIR to replace with a local dist."
  exit 0
fi

mkdir -p "$CACHE_DIR/downloads"
WORK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/openidea-install.XXXXXX")"
STAGE=""
cleanup() {
  rm -rf "$WORK_DIR"
  if [ -n "$STAGE" ] && [ -d "$STAGE" ]; then rm -rf "$STAGE"; fi
}
trap cleanup EXIT

# ---------------------------------------------------------------------------
# 1. Server binary: download + verify SHA-256 against the pinned value
# ---------------------------------------------------------------------------
DL_DIR="$CACHE_DIR/downloads"
GZ="$DL_DIR/$OPENIDEA_SERVER_ASSET"
SHA_FILE="$DL_DIR/${OPENIDEA_SERVER_ASSET}.sha256"
RELEASE_SHA_URL="${OPENIDEA_RELEASE_URL}/${OPENIDEA_SERVER_ASSET}.sha256"

log "Fetching checksum ${RELEASE_SHA_URL}"
curl -fsSL --retry 3 -o "$SHA_FILE" "$RELEASE_SHA_URL"
PUBLISHED_SHA="$(awk 'NR==1 {print tolower($1)}' "$SHA_FILE")"
[ "$PUBLISHED_SHA" = "$OPENIDEA_SERVER_SHA256" ] \
  || die "release .sha256 (${PUBLISHED_SHA}) does not match the pinned hash in this script (${OPENIDEA_SERVER_SHA256})"

sha_ok() {
  [ -f "$1" ] || return 1
  printf '%s  %s\n' "$OPENIDEA_SERVER_SHA256" "$1" | shasum -a 256 -c - >/dev/null 2>&1
}

if sha_ok "$GZ"; then
  log "Using cached server archive (sha256 matches)"
else
  log "Downloading ${OPENIDEA_SERVER_ASSET} (~66 MB) ..."
  curl -fsSL --retry 3 -o "${GZ}.part" "${OPENIDEA_RELEASE_URL}/${OPENIDEA_SERVER_ASSET}"
  mv -f "${GZ}.part" "$GZ"
  sha_ok "$GZ" || die "SHA-256 verification failed for ${GZ}"
  log "SHA-256 verified: ${OPENIDEA_SERVER_SHA256}"
fi

mkdir -p "$WORK_DIR/bin"
gzip -dc "$GZ" > "$WORK_DIR/bin/openidea-server"
chmod 755 "$WORK_DIR/bin/openidea-server"
"$WORK_DIR/bin/openidea-server" --version | grep -q "${OPENIDEA_VERSION}" \
  || die "decompressed binary does not report version ${OPENIDEA_VERSION}"
# A downloaded copy may carry a quarantine flag; curl does not set one, but make sure.
xattr -d com.apple.quarantine "$WORK_DIR/bin/openidea-server" 2>/dev/null || true

# ---------------------------------------------------------------------------
# 2. Frontend dist/
# ---------------------------------------------------------------------------
DIST_ORIGIN=""
if [ -n "$DIST_DIR_OVERRIDE" ]; then
  [ -f "$DIST_DIR_OVERRIDE/index.html" ] || die "--dist-dir $DIST_DIR_OVERRIDE has no index.html"
  [ -f "$DIST_DIR_OVERRIDE/boot.js" ] || die "--dist-dir $DIST_DIR_OVERRIDE has no boot.js"
  log "Using caller-provided frontend dist: ${DIST_DIR_OVERRIDE}"
  cp -R "$DIST_DIR_OVERRIDE" "$WORK_DIR/dist"
  DIST_ORIGIN="caller-supplied dist dir (${DIST_DIR_OVERRIDE})"
else
  for tool in git npx; do
    command -v "$tool" >/dev/null 2>&1 || die "$tool is required to build the frontend dist (or pass --dist-dir DIR)"
  done
  SRC_DIR="$CACHE_DIR/src/openidea"
  BUILD_MARKER="$SRC_DIR/.rdworkbench-dist-commit"
  BUILD_LOG="$CACHE_DIR/build.log"
  PNPM=(npx --yes "pnpm@${OPENIDEA_PNPM_VERSION}")

  dist_is_cached() {
    [ "$REBUILD_DIST" -eq 0 ] || return 1
    [ -d "$SRC_DIR/.git" ] || return 1
    [ -f "$SRC_DIR/dist/index.html" ] || return 1
    [ -f "$BUILD_MARKER" ] || return 1
    [ "$(cat "$BUILD_MARKER" 2>/dev/null || true)" = "$OPENIDEA_SOURCE_COMMIT" ] || return 1
    [ "$(git -C "$SRC_DIR" rev-parse HEAD 2>/dev/null || true)" = "$OPENIDEA_SOURCE_COMMIT" ] || return 1
  }

  if dist_is_cached; then
    log "Reusing cached frontend dist built from ${OPENIDEA_TAG} (${SRC_DIR}/dist)"
  else
    log "Frontend dist not cached; building from ${OPENIDEA_REPO_URL} @ ${OPENIDEA_TAG} ..."
    if [ ! -d "$SRC_DIR/.git" ]; then
      rm -rf "$SRC_DIR"
      mkdir -p "$(dirname "$SRC_DIR")"
      git clone --quiet --depth 1 --branch "$OPENIDEA_TAG" "$OPENIDEA_REPO_URL" "$SRC_DIR" \
        || die "git clone of ${OPENIDEA_REPO_URL} tag ${OPENIDEA_TAG} failed"
    else
      git -C "$SRC_DIR" checkout --quiet --force "$OPENIDEA_TAG" 2>/dev/null \
        || git -C "$SRC_DIR" fetch --quiet --depth 1 origin "refs/tags/${OPENIDEA_TAG}" \
        && git -C "$SRC_DIR" checkout --quiet --force "$OPENIDEA_TAG"
    fi
    ACTUAL_COMMIT="$(git -C "$SRC_DIR" rev-parse HEAD)"
    [ "$ACTUAL_COMMIT" = "$OPENIDEA_SOURCE_COMMIT" ] \
      || die "source checkout is ${ACTUAL_COMMIT}, expected ${OPENIDEA_SOURCE_COMMIT} for ${OPENIDEA_TAG}"

    log "Running pnpm install + pnpm build (log: ${BUILD_LOG}); this takes a couple of minutes ..."
    if ! ( cd "$SRC_DIR" \
           && "${PNPM[@]}" install --frozen-lockfile \
           && "${PNPM[@]}" build ) >"$BUILD_LOG" 2>&1; then
      tail -n 30 "$BUILD_LOG" >&2 || true
      die "frontend build failed (full log: ${BUILD_LOG})"
    fi
    [ -f "$SRC_DIR/dist/index.html" ] || die "frontend build produced no dist/index.html"
    printf '%s\n' "$OPENIDEA_SOURCE_COMMIT" > "$BUILD_MARKER"
    log "Frontend build finished"
  fi
  cp -R "$SRC_DIR/dist" "$WORK_DIR/dist"
  DIST_ORIGIN="built from source tag ${OPENIDEA_TAG} (commit ${OPENIDEA_SOURCE_COMMIT})"
fi

# ---------------------------------------------------------------------------
# 3. Stage and swap into the install prefix (bin/, web/dist/, metadata)
# ---------------------------------------------------------------------------
mkdir -p "$INSTALL_DIR"
STAGE="$(mktemp -d "$INSTALL_DIR/.staging.XXXXXX")"
mkdir -p "$STAGE/bin" "$STAGE/web"
cp "$WORK_DIR/bin/openidea-server" "$STAGE/bin/openidea-server"
chmod 755 "$STAGE/bin/openidea-server"
cp -R "$WORK_DIR/dist" "$STAGE/web/dist"
[ -f "$SCRIPT_DIR/README.md" ] && cp "$SCRIPT_DIR/README.md" "$STAGE/README.md"

# License / notice: shipped with the source checkout when available.
for f in LICENSE NOTICE; do
  if [ -f "$CACHE_DIR/src/openidea/$f" ]; then
    cp "$CACHE_DIR/src/openidea/$f" "$STAGE/$f"
  fi
done

DIST_FILES="$(find "$STAGE/web/dist" -type f | wc -l | tr -d ' ')"
DIST_KB="$(du -sk "$STAGE/web/dist" | awk '{print $1}')"
NODE_VERSION="$(node --version 2>/dev/null || echo unknown)"
cat > "$STAGE/VERSION" <<EOF
${OPENIDEA_VERSION}
tag=${OPENIDEA_TAG}
source-commit=${OPENIDEA_SOURCE_COMMIT}
arch=macos-aarch64
server-asset=${OPENIDEA_SERVER_ASSET}
server-sha256=${OPENIDEA_SERVER_SHA256}
dist-origin=${DIST_ORIGIN}
dist-files=${DIST_FILES}
dist-kb=${DIST_KB}
pnpm-version=${OPENIDEA_PNPM_VERSION}
node-version=${NODE_VERSION}
installed-at=$(date -u +%Y-%m-%dT%H:%M:%SZ)
EOF

# Move old bin/ and web/ aside, move the new ones in, then drop the old ones.
BACKUP="$INSTALL_DIR/.backup.$$"
mkdir -p "$BACKUP"
[ -e "$INSTALL_DIR/bin" ] && mv "$INSTALL_DIR/bin" "$BACKUP/bin"
[ -e "$INSTALL_DIR/web" ] && mv "$INSTALL_DIR/web" "$BACKUP/web"
mv "$STAGE/bin" "$INSTALL_DIR/bin"
mv "$STAGE/web" "$INSTALL_DIR/web"
mv -f "$STAGE/README.md" "$INSTALL_DIR/README.md" 2>/dev/null || true
mv -f "$STAGE/VERSION" "$INSTALL_DIR/VERSION"
[ -f "$STAGE/LICENSE" ] && mv -f "$STAGE/LICENSE" "$INSTALL_DIR/LICENSE"
[ -f "$STAGE/NOTICE" ] && mv -f "$STAGE/NOTICE" "$INSTALL_DIR/NOTICE"
rm -rf "$BACKUP" "$STAGE"
STAGE=""

# ---------------------------------------------------------------------------
# 4. Final sanity check
# ---------------------------------------------------------------------------
already_installed || die "installation finished but verification failed for ${INSTALL_DIR}"
log "Installed OpenIDEA ${OPENIDEA_VERSION} at: ${INSTALL_DIR}"
log "  binary : ${INSTALL_DIR}/bin/openidea-server"
log "  dist   : ${INSTALL_DIR}/web/dist"
log "  version: ${INSTALL_DIR}/VERSION"
log "Next: start with"
log "  \"${INSTALL_DIR}/bin/openidea-server\" --web --host 127.0.0.1 --port 55432 \\"
log "      --project <project-dir> --web-dir \"${INSTALL_DIR}/web/dist\" \\"
log "      --token <random> --home <per-project home dir>"
