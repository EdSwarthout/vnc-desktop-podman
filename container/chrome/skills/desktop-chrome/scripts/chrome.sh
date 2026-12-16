#!/bin/bash
# chrome.sh: drive Chrome on this desktop from a shell in the instance (the desktop-chrome
# skill). The inside counterpart of d_chrome and d_devtools (chrome/env.rc): same profile,
# port and daemon options, so both can be used on one browser.
set -euo pipefail

usage() {
    cat <<'EOU'
Usage: chrome.sh start [URL...]        Start Chrome on the desktop (or open URLs in it)
       chrome.sh COMMAND [ARGS...]     Run a chrome-devtools command on it, starting Chrome
                                       if needed: list_pages, take_snapshot PAGE, ...
       chrome.sh --help                This help (chrome-devtools --help lists the commands)

Environment: CHROME_BIN (default google-chrome; google-chrome-canary), CHROME_PORT
(default 9222; use another one, such as 9223, for a second browser).
EOU
}

bin=${CHROME_BIN:-google-chrome} port=${CHROME_PORT:-9222}
url=http://127.0.0.1:$port
profile=chrome-automation
[ "$bin" = google-chrome ] || profile=$bin-automation
export DISPLAY=${DISPLAY:-:1}

up() { curl -sf -m 5 -o /dev/null "$url/json/version"; }

launch() {
    # Detached, so it outlives the command that started it. Without ambient capabilities,
    # like the desktop's own processes (d_exec -s).
    setsid setpriv --inh-caps=-all --ambient-caps=-all "$bin" \
        --remote-debugging-port="$port" --user-data-dir="$HOME/.config/$profile" \
        --no-first-run --no-default-browser-check "$@" </dev/null >/dev/null 2>&1 &
}

start() {
    if up; then
        [ $# -eq 0 ] || launch "$@"
        return 0
    fi
    command -v "$bin" >/dev/null || { echo "chrome.sh: no $bin in this image" >&2; return 1; }
    launch "$@"
    for _ in $(seq 30); do
        if up; then return 0; fi
        sleep 1
    done
    echo "chrome.sh: $bin's DevTools port $port doesn't answer (is the desktop on $DISPLAY up?)" >&2
    return 1
}

case ${1:-} in
    ''|-h|--help) usage; exit 0 ;;
    start) shift; start "$@"; echo "$bin is on the desktop, DevTools port $url"; exit 0 ;;
esac

command -v chrome-devtools >/dev/null \
    || { echo "chrome.sh: no chrome-devtools here (it's in the image of d_target=devtools)" >&2; exit 1; }
case ${1:-} in
    stop|status) exec chrome-devtools "$@" ;;   # the daemon, not the browser
esac
start
# The chrome-devtools daemon must attach to this browser: by default it starts a headless
# one of its own. The options it runs with are kept where d_devtools keeps them.
opts=(--browserUrl "$url" --no-usage-statistics --no-performance-crux --filesystemRoot="$HOME")
want=$(printf '%s\n' "${opts[@]}")
state=/tmp/d_devtools.opts
if ! chrome-devtools status 2>&1 | grep -q "is running" \
    || [ "$(cat "$state" 2>/dev/null)" != "$want" ]; then
    chrome-devtools stop >/dev/null 2>&1 || true
    if ! err=$(chrome-devtools start "${opts[@]}" 2>&1); then
        echo "chrome.sh: couldn't start the chrome-devtools daemon${err:+: $err}" >&2
        exit 1
    fi
    printf '%s\n' "$want" > "$state"
fi
exec chrome-devtools "$@"
