#!/usr/bin/env bash
set -euo pipefail

CONTAINER=${CONTAINER:-u26-desktops-6901}
LINES=${LINES:-30}

if [ "${1:-}" = "-h" ] || [ "${1:-}" = "--help" ]; then
    cat <<'EOF'
Usage: selkies-trial-logs.sh

Stream /tmp/selkies-trial/selkies.log from the Phase 0 trial container.

Environment:
  CONTAINER  Container name (default: u26-desktops-6901)
  LINES      Number of trailing lines to show first (default: 30)
EOF
    exit 0
fi

if [ $# -gt 0 ]; then
    echo "selkies-trial-logs.sh: unexpected argument: $1" >&2
    exit 2
fi

exec podman exec "$CONTAINER" tail -n "$LINES" -f /tmp/selkies-trial/selkies.log
