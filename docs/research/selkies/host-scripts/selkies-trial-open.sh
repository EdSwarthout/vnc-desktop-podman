#!/usr/bin/env bash
set -euo pipefail

SELKIES_PORT=${SELKIES_PORT:-8901}
NOVNC_PORT=${NOVNC_PORT:-6081}
SELKIES_USER=${SELKIES_USER:-$(id -un)}
COMPARE=0

usage() {
    cat <<'EOF'
Usage: selkies-trial-open.sh [--compare] [SELKIES_PORT]

Open the Phase 0 Selkies trial URL in the default browser on the host.

Options:
  --compare   Also open noVNC side by side for comparison
  -h, --help  Show this help

Environment:
  SELKIES_PORT  Host port mapped to container 6081 (default: 8901)
  NOVNC_PORT    Host port mapped to container 6080 (default: 6081)
  SELKIES_USER  Basic auth username (default: current user)
EOF
}

while [ $# -gt 0 ]; do
    case $1 in
        --compare)
            COMPARE=1
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            if [[ $1 =~ ^[0-9]+$ ]]; then
                SELKIES_PORT=$1
            else
                echo "selkies-trial-open.sh: unknown argument: $1" >&2
                usage >&2
                exit 2
            fi
            ;;
    esac
    shift
done

selkies_url="https://127.0.0.1:${SELKIES_PORT}/"
lan_url="https://$(hostname):${SELKIES_PORT}/"
novnc_url="http://127.0.0.1:${NOVNC_PORT}/vnc.html"

echo "Selkies URL: ${selkies_url}"
echo "LAN URL:     ${lan_url}"
echo "Login user:  ${SELKIES_USER}"
echo "Password:    stored in container ~/.config/vnc-desktop/selkies-pass (mode 600)"

if [ "$COMPARE" -eq 1 ]; then
    echo "noVNC URL:   ${novnc_url}"
fi

if ! command -v xdg-open >/dev/null 2>&1; then
    echo "selkies-trial-open.sh: xdg-open not found; open the URL(s) above manually." >&2
    exit 0
fi

xdg-open "$selkies_url" >/dev/null 2>&1 &
if [ "$COMPARE" -eq 1 ]; then
    xdg-open "$novnc_url" >/dev/null 2>&1 &
fi
