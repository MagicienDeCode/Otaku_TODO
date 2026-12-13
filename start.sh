#!/bin/bash
# Starts or stops OTAKU, launching the app in place by its absolute path
# (<project>/build/OTAKU.app). Nothing is copied to /Applications, so no sudo is needed.
#
#   ./start.sh            start OTAKU
#   ./start.sh --restart  quit a running OTAKU first, then start
#   ./start.sh --stop     quit a running OTAKU (pending changes are saved first)
#   ./start.sh --status   say whether OTAKU is running
#   ./start.sh --paths    show which conf.yaml, data and picture folders OTAKU uses
#
# OTAKU_* environment variables (e.g. OTAKU_DATA_DIR for a scratch data folder) are passed
# through to the app.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd -P)"
APP="$ROOT/build/OTAKU.app"
PROCESS="OTAKU"

MODE="start"
while [[ $# -gt 0 ]]; do
    case "$1" in
        --restart) MODE="restart" ;;
        --stop) MODE="stop" ;;
        --status) MODE="status" ;;
        --paths) MODE="paths" ;;
        -h|--help) sed -n '2,12p' "$0"; exit 0 ;;
        *) echo "Unknown option: $1 (see --help)" >&2; exit 2 ;;
    esac
    shift
done

fail() { echo "error: $*" >&2; exit 1; }
running_pid() { pgrep -x "$PROCESS" | head -n 1; }

stop_app() {
    if ! pgrep -xq "$PROCESS"; then
        echo "OTAKU is not running."
        return 0
    fi
    # The app treats SIGTERM like Quit: it saves pending changes and its position.
    pkill -TERM -x "$PROCESS" || true
    for _ in $(seq 1 50); do
        if ! pgrep -xq "$PROCESS"; then
            echo "OTAKU stopped."
            return 0
        fi
        sleep 0.1
    done
    fail "OTAKU didn't quit within 5 seconds. Use Quit from the menu bar checkmark."
}

start_app() {
    if pid="$(running_pid)" && [[ -n "$pid" ]]; then
        echo "OTAKU is already running (pid $pid). Use --restart to restart it."
        return 0
    fi

    [[ -d "$APP" ]] || fail "$APP not found. Run ./install.sh (or ./build.sh) first."
    codesign --verify --strict "$APP" 2>/dev/null || fail "$APP has an invalid signature. Rebuild with ./build.sh."

    local env_args=()
    while IFS= read -r name; do
        env_args+=(--env "$name=${!name}")
    done < <(compgen -e | grep '^OTAKU_' || true)

    # Launch this exact bundle by absolute path.
    open ${env_args[@]+"${env_args[@]}"} -a "$APP"

    for _ in $(seq 1 50); do
        if pid="$(running_pid)" && [[ -n "$pid" ]]; then
            echo "OTAKU is running (pid $pid) from $APP"
            echo "Hover over the head on your desktop to open the card; the menu bar checkmark has more options."
            return 0
        fi
        sleep 0.1
    done
    fail "OTAKU didn't start. Check Console.app for messages from OTAKU."
}

case "$MODE" in
    paths)
        [[ -d "$APP" ]] || fail "$APP not found. Run ./install.sh first."
        "$APP/Contents/MacOS/OTAKU" --print-paths
        ;;
    start) start_app ;;
    stop) stop_app ;;
    restart) stop_app; start_app ;;
    status)
        if pid="$(running_pid)" && [[ -n "$pid" ]]; then
            echo "OTAKU is running (pid $pid): $(ps -o comm= -p "$pid")"
        else
            echo "OTAKU is not running."
        fi
        ;;
esac
