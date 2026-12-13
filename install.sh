#!/bin/bash
# Builds OTAKU and runs it in place from <project>/build/OTAKU.app, launched by absolute path.
# Nothing is copied to /Applications, so no sudo is needed.
#
#   ./install.sh             build and test (build.sh), then (re)start OTAKU
#   ./install.sh --no-build  just (re)start the existing build
#   ./install.sh --no-start  build and test only
#
# Your tasks and characters (data_dir in conf.yaml, default ./data) are not touched.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd -P)"
APP="$ROOT/build/OTAKU.app"

BUILD=1
START=1
while [[ $# -gt 0 ]]; do
    case "$1" in
        --no-build) BUILD=0 ;;
        --no-start) START=0 ;;
        -h|--help) sed -n '2,9p' "$0"; exit 0 ;;
        *) echo "Unknown option: $1 (see --help)" >&2; exit 2 ;;
    esac
    shift
done

step() { printf '\n==> %s\n' "$*"; }
fail() { echo "error: $*" >&2; exit 1; }

# Build first: a running OTAKU keeps working while the new bundle is built and tested in
# build/work; build.sh swaps it in (quitting and restarting OTAKU gracefully) only on success.
if [[ "$BUILD" == 1 ]]; then
    "$ROOT/build.sh"
fi

[[ -d "$APP" ]] || fail "$APP not found. Run ./build.sh first (or drop --no-build)."
codesign --verify --strict "$APP" || fail "$APP has an invalid signature. Rebuild with ./build.sh."

if [[ "$START" == 0 ]]; then
    echo
    echo "Built $APP. Start it with ./start.sh"
    exit 0
fi

step "Starting OTAKU from $APP"
if [[ "$BUILD" == 1 ]] && pgrep -xq OTAKU; then
    "$ROOT/start.sh" --status   # build.sh already restarted it with the new build
elif [[ "$BUILD" == 1 ]]; then
    "$ROOT/start.sh"
else
    "$ROOT/start.sh" --restart
fi

cat <<EOF

OTAKU runs from $APP
Keep the project folder where it is: Launch at Login points at this path.
On first launch OTAKU asks to open at login; if macOS needs approval, allow it in
System Settings → General → Login Items.
EOF
