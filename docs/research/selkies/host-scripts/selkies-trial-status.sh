#!/usr/bin/env bash
set -euo pipefail

CONTAINER=${CONTAINER:-u26-desktops-6901}
SELKIES_PORT=${SELKIES_PORT:-8901}
SELKIES_USER=${SELKIES_USER:-$(id -un)}
WATCH=0
INTERVAL=2

usage() {
    cat <<'EOF'
Usage: selkies-trial-status.sh [--watch [SECONDS]]

Check status, TLS reachability, active sessions, live CPU/RSS footprint,
encoder telemetry, and logs for the Phase 0 Selkies trial running in a container.

Options:
  --watch [SECONDS]  Poll real-time CPU%, RSS, sessions, and encoder stats
                     every SECONDS (default: 2)
  -h, --help         Show this help

Environment:
  CONTAINER     Container name (default: u26-desktops-6901)
  SELKIES_PORT  Host port mapped to container 6081 (default: 8901)
  SELKIES_USER  Basic auth username (default: current user)
EOF
}

while [ $# -gt 0 ]; do
    case $1 in
        --watch)
            WATCH=1
            if [ $# -ge 2 ] && [[ $2 =~ ^[0-9]+(\.[0-9]+)?$ ]]; then
                INTERVAL=$2
                shift
            fi
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            echo "selkies-trial-status.sh: unknown argument: $1" >&2
            usage >&2
            exit 2
            ;;
    esac
    shift
done

find_pass_file() {
    local src dst home_src=''
    while IFS=$'\t' read -r src dst; do
        case $dst in
            /home/*)
                home_src=$src
                break
                ;;
        esac
    done < <(podman container inspect \
        -f '{{range .Mounts}}{{.Source}}{{"\t"}}{{.Destination}}{{"\n"}}{{end}}' \
        "$CONTAINER" 2>/dev/null || true)

    if [ -n "$home_src" ] && [ -s "${home_src}/.config/vnc-desktop/selkies-pass" ]; then
        printf '%s\n' "${home_src}/.config/vnc-desktop/selkies-pass"
    fi
}

query_api() {
    local pass_file=$1 path=$2
    local url="https://127.0.0.1:${SELKIES_PORT}${path}"
    [ -n "$pass_file" ] || return 1
    {
        printf 'user = "%s:%s"\n' "$SELKIES_USER" "$(<"$pass_file")"
    } | curl -sSk --max-time 3 -K - "$url" 2>/dev/null
}

print_ps_avg() {
    podman exec "$CONTAINER" \
        ps -eo pid,pcpu,pmem,rss,comm 2>/dev/null \
        | awk 'NR==1 || $5 ~ /^(selkies|Xtigervnc|websockify|cupsd)$/' || true
}

# Sample instantaneous CPU% over a 1s window via /proc/<pid>/stat deltas
# alongside lifetime average CPU% and RSS.
print_ps_live() {
    local sample_secs=${1:-1}
    podman exec -i "$CONTAINER" python3 - "$sample_secs" <<'PY' 2>/dev/null || print_ps_avg
import os, sys, time

interval = float(sys.argv[1])
targets = {"selkies", "Xtigervnc", "websockify", "cupsd"}
clk = os.sysconf("SC_CLK_TCK")
page_kb = os.sysconf("SC_PAGE_SIZE") // 1024

def snap():
    out = {}
    for name in os.listdir("/proc"):
        if not name.isdigit():
            continue
        try:
            with open(f"/proc/{name}/comm") as f:
                comm = f.read().strip()
            if comm not in targets:
                continue
            with open(f"/proc/{name}/stat") as f:
                rest = f.read().rsplit(")", 1)[1].split()
            ticks = int(rest[11]) + int(rest[12])  # utime + stime
            rss_kb = int(rest[21]) * page_kb
            out[int(name)] = (comm, ticks, rss_kb)
        except (OSError, IndexError, ValueError):
            continue
    return time.monotonic(), out

t1, s1 = snap()
time.sleep(interval)
t2, s2 = snap()
dt = max(t2 - t1, 1e-6)

print(f"{'PID':>7} {'CPU%':>6} {'RSS(KB)':>9}  COMMAND")
for pid in sorted(s2):
    comm, ticks2, rss_kb = s2[pid]
    if pid in s1:
        cpu = 100.0 * (ticks2 - s1[pid][1]) / (clk * dt)
    else:
        cpu = 0.0
    print(f"{pid:>7} {cpu:>5.1f}% {rss_kb:>9}  {comm}")
PY
}

print_diag_summary() {
    local pass_file=$1 diag_json
    [ -n "$pass_file" ] || return 0
    diag_json=$(query_api "$pass_file" "/api/diagnostics" || true)
    [ -n "$diag_json" ] && command -v jq >/dev/null 2>&1 || return 0
    printf '%s' "$diag_json" | jq -r '
        (.transport.displays // .server.transport.displays // [])[] |
        "Display \(.display): \(.stream_info.capture)/\(.stream_info.encoder) (hw=\(.stream_info.hardware), \(.stream_info.codec))  \(.stream_stats.encoded_fps // 0) fps  encode=\(.stream_stats.encode_ms // 0) ms  \(.stream_stats.video_mbps // 0) Mbps"
    ' 2>/dev/null || true
}

pass_file=$(find_pass_file || true)

if [ "$WATCH" -eq 1 ]; then
    echo "Watching ${CONTAINER} (Selkies https://127.0.0.1:${SELKIES_PORT}/) every ${INTERVAL}s (Ctrl-C to stop)"
    sample=1
    # Ensure total loop period roughly matches INTERVAL when >= 1s
    sleep_after=0
    awk "BEGIN { exit !($INTERVAL > 1) }" && sleep_after=$(awk "BEGIN { printf \"%.2f\", $INTERVAL - 1 }") || sample=$INTERVAL
    while true; do
        printf '\n=== %s ===\n' "$(date +%H:%M:%S)"
        if [ -n "$pass_file" ]; then
            sessions_json=$(query_api "$pass_file" "/api/sessions" || true)
            if [ -n "$sessions_json" ] && command -v jq >/dev/null 2>&1; then
                count=$(printf '%s' "$sessions_json" | jq '
                    if type=="object" and (.sessions|type=="array") then (.sessions|length)
                    elif type=="array" then length
                    else 0 end
                ' 2>/dev/null || echo "?")
                echo "Active Selkies sessions: ${count}"
            elif [ -n "$sessions_json" ]; then
                echo "Sessions response: ${sessions_json}"
            else
                echo "Active Selkies sessions: unavailable"
            fi
            print_diag_summary "$pass_file"
        else
            echo "Active Selkies sessions: (selkies-pass not found on host mount)"
        fi
        print_ps_live "$sample"
        if awk "BEGIN { exit !($sleep_after > 0) }"; then
            sleep "$sleep_after"
        fi
    done
fi

url="https://127.0.0.1:${SELKIES_PORT}/"
echo "=== 1. HOST TLS & REACHABILITY (${url}) ==="
if trusted_code=$(curl -sS --max-time 3 -o /dev/null -w '%{http_code}' "$url" 2>/dev/null); then
    echo "CA-trusted TLS: OK (HTTP ${trusted_code}; expected 401 unauthenticated)"
else
    insecure_code=$(curl -sSk --max-time 3 -o /dev/null -w '%{http_code}' "$url" 2>/dev/null || echo "unreachable")
    echo "CA-trusted TLS: failed (self-signed or untrusted CA); with -k: HTTP ${insecure_code}"
fi

echo "=== 2. ACTIVE SESSIONS ==="
if [ -n "$pass_file" ]; then
    echo "Using credential file: ${pass_file}"
    sessions_json=$(query_api "$pass_file" "/api/sessions" || true)
    if [ -n "$sessions_json" ]; then
        if command -v jq >/dev/null 2>&1; then
            printf '%s\n' "$sessions_json" | jq .
        else
            printf '%s\n' "$sessions_json"
        fi
    else
        echo "(could not query /api/sessions)"
    fi
else
    echo "(could not locate selkies-pass via podman inspect mounts for ${CONTAINER})"
fi

echo "=== 3. PROCESS CPU/RSS (${CONTAINER}) ==="
echo "(1s live CPU% sample)"
print_ps_live 1
echo "(lifetime avg ps)"
print_ps_avg

echo "=== 4. ENCODER DIAGNOSTICS ==="
if [ -n "$pass_file" ]; then
    print_diag_summary "$pass_file"
    diag_json=$(query_api "$pass_file" "/api/diagnostics" || true)
    if [ -n "$diag_json" ] && command -v jq >/dev/null 2>&1; then
        printf '%s' "$diag_json" | jq '.server.gpu.hardware_probe' 2>/dev/null || true
    fi
else
    echo "(unavailable without selkies-pass)"
fi

echo "=== 5. SELKIES LOG TAIL (last 15 lines) ==="
podman exec "$CONTAINER" tail -n 15 /tmp/selkies-trial/selkies.log 2>/dev/null \
    || echo "(no /tmp/selkies-trial/selkies.log in ${CONTAINER})"
