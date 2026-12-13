#!/bin/bash
# Builds OTAKU.app with Apple's Command Line Tools only (no Xcode, no downloads).
#
#   ./build.sh                 test, build, bundle, sign  → build/OTAKU.app
#   ./build.sh --snapshot DIR  …also render UI screenshots (offscreen, sample data) into DIR
#   ./build.sh --ui-test       …also drive the real widget through the editing flow
#                              (temporary data; shows the widget on screen for a moment)
#
# Everything is built and checked in build/work first (deleted afterwards). The live build/OTAKU.app is replaced
# only after all checks pass; if OTAKU is running from it, it is quit gracefully and restarted.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd -P)"
BUILD="$ROOT/build"
APP="$BUILD/OTAKU.app"          # the app OTAKU runs from (launched by absolute path)
WORK="$BUILD/work"              # intermediates and the new, not-yet-live bundle
NEW_APP="$WORK/OTAKU.app"
TARGET="arm64-apple-macos27.0"
SWIFTFLAGS=(-O -swift-version 5 -target "$TARGET" -module-cache-path "$WORK/module-cache")

UI_TEST=0
SNAPSHOT_DIR=""
while [[ $# -gt 0 ]]; do
    case "$1" in
        --ui-test) UI_TEST=1 ;;
        --snapshot) SNAPSHOT_DIR="${2:?--snapshot needs a directory}"; shift ;;
        -h|--help) sed -n '2,10p' "$0"; exit 0 ;;
        *) echo "Unknown option: $1" >&2; exit 2 ;;
    esac
    shift
done

step() { printf '\n==> %s\n' "$*"; }
fail() { echo "error: $*" >&2; exit 1; }

command -v swiftc >/dev/null || fail "swiftc not found. Install the Command Line Tools: xcode-select --install"
for tool in sips iconutil codesign plutil; do
    command -v "$tool" >/dev/null || fail "$tool not found"
done
[[ "$(uname -m)" == "arm64" ]] || fail "OTAKU requires an Apple Silicon Mac"
[[ -f "$ROOT/public/hachiware.png" ]] || fail "public/hachiware.png is missing"
[[ -f "$ROOT/conf.yaml" ]] || echo "note: no conf.yaml; OTAKU will use data/ and public/ next to build/"

cd "$ROOT"
# Never delete the live bundle here: a running OTAKU crashes if its bundle disappears.
rm -rf "$WORK"
mkdir -p "$WORK"
# build/work (intermediates, compiler cache with absolute paths) is removed when the script
# ends, whether it succeeds or fails; only build/OTAKU.app is kept.
cleanup() { rm -rf "$WORK" "${TEST_DATA:-}"; }
trap cleanup EXIT

CORE=(Sources/Core/*.swift)
APP_SOURCES=(Sources/App/*.swift)

step "Building tests"
swiftc "${SWIFTFLAGS[@]}" "${CORE[@]}" Tests/main.swift -o "$WORK/otaku-tests"

step "Running tests (temporary data folder)"
TEST_DATA="$(mktemp -d "${TMPDIR:-/tmp}/otaku-test.XXXXXX")"
OTAKU_DATA_DIR="$TEST_DATA/data" OTAKU_TEST_DIR="$TEST_DATA" OTAKU_PUBLIC_DIR="$ROOT/public" \
    OTAKU_PROJECT_CONF="$ROOT/conf.yaml" "$WORK/otaku-tests"

step "Building app"
swiftc "${SWIFTFLAGS[@]}" "${CORE[@]}" "${APP_SOURCES[@]}" \
    -framework AppKit -framework ServiceManagement -framework UniformTypeIdentifiers \
    -o "$WORK/OTAKU"

step "Making app icon"
swiftc "${SWIFTFLAGS[@]}" "${CORE[@]}" Tools/icontool/main.swift -o "$WORK/icontool"
"$WORK/icontool" "$ROOT/public/hachiware.png" "$WORK/icon-1024.png"
ICONSET="$WORK/AppIcon.iconset"
mkdir -p "$ICONSET"
for size in 16 32 128 256 512; do
    sips -z "$size" "$size" "$WORK/icon-1024.png" --out "$ICONSET/icon_${size}x${size}.png" >/dev/null
    double=$((size * 2))
    sips -z "$double" "$double" "$WORK/icon-1024.png" --out "$ICONSET/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$WORK/AppIcon.icns"

step "Assembling bundle"
mkdir -p "$NEW_APP/Contents/MacOS" "$NEW_APP/Contents/Resources"
cp Resources/Info.plist "$NEW_APP/Contents/Info.plist"
plutil -lint "$NEW_APP/Contents/Info.plist" >/dev/null
cp "$WORK/OTAKU" "$NEW_APP/Contents/MacOS/OTAKU"
cp public/hachiware.png "$NEW_APP/Contents/Resources/hachiware.png"   # fallback character
cp "$WORK/AppIcon.icns" "$NEW_APP/Contents/Resources/AppIcon.icns"
printf 'APPL????' > "$NEW_APP/Contents/PkgInfo"

step "Signing (ad-hoc)"
codesign --force --sign - --timestamp=none "$NEW_APP"
codesign --verify --strict --verbose=1 "$NEW_APP"

if [[ -n "$SNAPSHOT_DIR" ]]; then
    step "Rendering UI snapshots into $SNAPSHOT_DIR"
    "$NEW_APP/Contents/MacOS/OTAKU" --snapshot "$SNAPSHOT_DIR"
fi

if [[ "$UI_TEST" == 1 ]]; then
    step "Running UI self-test"
    "$NEW_APP/Contents/MacOS/OTAKU" --ui-selftest
fi

step "Updating $APP"
WAS_RUNNING=0
for pid in $(pgrep -x OTAKU || true); do
    case "$(ps -o comm= -p "$pid")" in "$APP"/*) WAS_RUNNING=1 ;; esac
done
if [[ "$WAS_RUNNING" == 1 ]]; then
    "$ROOT/start.sh" --stop        # graceful: the app saves pending changes first
fi
rm -rf "$APP.old"
if [[ -d "$APP" ]]; then mv "$APP" "$APP.old"; fi
mv "$NEW_APP" "$APP"
rm -rf "$APP.old"
if [[ "$WAS_RUNNING" == 1 ]]; then
    "$ROOT/start.sh"
fi

step "Done: $APP"
