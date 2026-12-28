#!/usr/bin/env bash
set -euo pipefail

SELKIES_CLIENT_DIR=${SELKIES_CLIENT_DIR:-${HOME}/.local/opt/selkies-client}
SELKIES_CLIENT_BIN=${SELKIES_CLIENT_BIN:-${HOME}/.local/bin/selkies-client}
SELKIES_CLIENT_TAG=${SELKIES_CLIENT_TAG:-}
SELKIES_PORT=${SELKIES_PORT:-8903}
SELKIES_USER=${SELKIES_USER:-$(id -un)}
SELKIES_GRAB_SHORTCUT=${SELKIES_GRAB_SHORTCUT:-Ctrl+Alt+G}

_TMPDIR=''
_STAGEDIR=''
cleanup() {
    [ -n "$_TMPDIR" ] && rm -rf "$_TMPDIR"
    [ -n "$_STAGEDIR" ] && rm -rf "$_STAGEDIR"
    return 0
}
trap cleanup EXIT

usage() {
    cat <<'EOF'
Usage: selkies-client-trial.sh [ACTION] [OPTIONS] [PORT|URL] [-- CLIENT_ARGS...]

Install and launch Selkies' native Rust client (selkies-client) on Linux to test
windowed Super+PgUp/Super+PgDown capture (Ctrl+Alt+G), hardware decoding, and
optional seamless mode against a running Selkies server.

Actions:
  --install, --update       Download, SHA-256 verify, and install selkies-client
  --decoders                Show video decoders supported on this machine
  --fingerprint [PORT|FILE] Print the SHA-256 TLS fingerprint (sha256:...)
  --connect [PORT|URL]      Connect to a Selkies server (default action)
  --uninstall               Remove the installed client (keeps ~/.config/selkies-client)
  -h, --help                Show this help

Connect options:
  --user <name>             HTTP Basic username (default: $SELKIES_USER)
  --cert <pem-path>         Pin a trusted local server certificate file
  --grab-shortcut <spec>    Keyboard grab chord (default: Ctrl+Alt+G)
  --seamless                Show remote windows as host desktop windows
  --fullscreen              Start directly in borderless fullscreen
  --transport <mode>        automatic|webtransport|webrtc|websockets

Environment:
  SELKIES_CLIENT_DIR        Install root (default: ~/.local/opt/selkies-client)
  SELKIES_CLIENT_BIN        Symlink path (default: ~/.local/bin/selkies-client)
  SELKIES_CLIENT_TAG        Pin a specific GitHub release tag (default: latest with client)
  SELKIES_PORT              Default localhost port (default: 8903)
  SELKIES_USER              Default Basic auth username (default: current user)
  SELKIES_GRAB_SHORTCUT     Default grab/release chord (default: Ctrl+Alt+G)

Security:
  Passwords are never passed on the command line. Enter your password in the
  selkies-client window (or store it in its encrypted vault).
EOF
}

need_cmd() {
    local cmd=$1
    command -v "$cmd" >/dev/null 2>&1 || {
        echo "selkies-client-trial.sh: missing required command: $cmd" >&2
        exit 1
    }
}

client_arch() {
    local m
    m=$(uname -m)
    case $m in
        x86_64|aarch64) printf '%s\n' "$m" ;;
        *)
            echo "selkies-client-trial.sh: unsupported architecture: $m (supported: x86_64, aarch64)" >&2
            exit 1
            ;;
    esac
}

cert_file_fingerprint() {
    local file=$1 fp
    need_cmd openssl
    fp=$(openssl x509 -noout -fingerprint -sha256 -in "$file" | sed 's/^[^=]*=//')
    if [ -z "$fp" ]; then
        echo "selkies-client-trial.sh: failed to read SHA-256 fingerprint from $file" >&2
        exit 1
    fi
    printf 'sha256:%s\n' "$fp"
}

live_port_fingerprint() {
    local port=$1 fp
    need_cmd openssl
    fp=$(openssl s_client -connect "127.0.0.1:${port}" -servername localhost </dev/null 2>/dev/null \
        | openssl x509 -noout -fingerprint -sha256 2>/dev/null \
        | sed 's/^[^=]*=//' || true)
    [ -n "$fp" ] || return 1
    printf 'sha256:%s\n' "$fp"
}

resolve_release() {
    local arch=$1 api_url json pattern entry
    pattern="^selkies-client-.*-${arch}-linux-gnu\\.tar\\.gz$"
    need_cmd curl
    need_cmd jq

    if [ -n "$SELKIES_CLIENT_TAG" ]; then
        api_url="https://api.github.com/repos/selkies-project/selkies/releases/tags/${SELKIES_CLIENT_TAG}"
        json=$(curl -fsSL -H 'Accept: application/vnd.github+json' "$api_url")
        entry=$(printf '%s' "$json" | jq -r --arg pat "$pattern" '
            . as $r
            | ($r.assets | map(select(.name | test($pat))) | .[0]) as $tar
            | ($r.assets | map(select(.name == "SHA256SUMS")) | .[0]) as $sum
            | if $tar and $sum then
                [$r.tag_name, $tar.name, $tar.browser_download_url, $sum.browser_download_url] | @tsv
              else empty end
        ')
    else
        api_url='https://api.github.com/repos/selkies-project/selkies/releases?per_page=20'
        json=$(curl -fsSL -H 'Accept: application/vnd.github+json' "$api_url")
        entry=$(printf '%s' "$json" | jq -r --arg pat "$pattern" '
            sort_by(.published_at) | reverse
            | map(
                . as $r
                | ($r.assets | map(select(.name | test($pat))) | .[0]) as $tar
                | ($r.assets | map(select(.name == "SHA256SUMS")) | .[0]) as $sum
                | select($tar and $sum)
                | [$r.tag_name, $tar.name, $tar.browser_download_url, $sum.browser_download_url] | @tsv
            ) | .[0] // empty
        ')
    fi

    if [ -z "$entry" ]; then
        echo "selkies-client-trial.sh: no release found with selkies-client tarball for ${arch} and SHA256SUMS" >&2
        exit 1
    fi
    printf '%s\n' "$entry"
}

do_install() {
    local arch entry tag asset tar_url sum_url parent bin_dir old_dir
    need_cmd curl
    need_cmd jq
    need_cmd tar
    need_cmd sha256sum

    arch=$(client_arch)
    echo "Resolving latest selkies-client release for ${arch}..."
    entry=$(resolve_release "$arch")
    IFS=$'\t' read -r tag asset tar_url sum_url <<< "$entry"

    echo "Selected release: ${tag} (${asset})"
    _TMPDIR=$(mktemp -d)
    curl -fsSL -o "${_TMPDIR}/SHA256SUMS" "$sum_url"
    curl -fsSL -o "${_TMPDIR}/${asset}" "$tar_url"

    if ! awk -v f="$asset" '$2 == f || $2 == "*" f { found=1 } END { exit !found }' "${_TMPDIR}/SHA256SUMS"; then
        echo "selkies-client-trial.sh: ${asset} not listed in SHA256SUMS; aborting" >&2
        exit 1
    fi

    echo "Verifying SHA-256 checksum..."
    ( cd "$_TMPDIR" && sha256sum --check --ignore-missing SHA256SUMS )

    parent=$(dirname "$SELKIES_CLIENT_DIR")
    mkdir -p "$parent"
    _STAGEDIR="${SELKIES_CLIENT_DIR}.new.$$"
    rm -rf "$_STAGEDIR"
    mkdir -p "$_STAGEDIR"
    tar --strip-components=1 -xzf "${_TMPDIR}/${asset}" -C "$_STAGEDIR"
    if [ ! -x "${_STAGEDIR}/bin/selkies-client" ]; then
        echo "selkies-client-trial.sh: unexpected tarball layout (missing bin/selkies-client)" >&2
        exit 1
    fi
    printf '%s\n' "$tag" > "${_STAGEDIR}/.tag"

    old_dir=''
    if [ -e "$SELKIES_CLIENT_DIR" ]; then
        old_dir="${SELKIES_CLIENT_DIR}.old.$$"
        mv "$SELKIES_CLIENT_DIR" "$old_dir"
    fi
    mv "$_STAGEDIR" "$SELKIES_CLIENT_DIR"
    _STAGEDIR=''
    [ -n "$old_dir" ] && rm -rf "$old_dir"

    bin_dir=$(dirname "$SELKIES_CLIENT_BIN")
    mkdir -p "$bin_dir"
    ln -sfn "${SELKIES_CLIENT_DIR}/bin/selkies-client" "$SELKIES_CLIENT_BIN"

    echo "Installed tag:    ${tag}"
    echo "Install dir:      ${SELKIES_CLIENT_DIR}"
    echo "Executable link:  ${SELKIES_CLIENT_BIN}"
    "$SELKIES_CLIENT_BIN" --version
    echo "--- Decoders ---"
    "$SELKIES_CLIENT_BIN" --decoders || true
}

do_decoders() {
    if [ ! -x "$SELKIES_CLIENT_BIN" ]; then
        echo "selkies-client-trial.sh: not installed at ${SELKIES_CLIENT_BIN}; run with --install first" >&2
        exit 1
    fi
    exec "$SELKIES_CLIENT_BIN" --decoders
}

do_fingerprint() {
    local target=${1:-$SELKIES_PORT}
    if [ -f "$target" ]; then
        cert_file_fingerprint "$target"
    elif [[ $target =~ ^[0-9]+$ ]]; then
        if ! live_port_fingerprint "$target"; then
            echo "selkies-client-trial.sh: could not read TLS certificate from 127.0.0.1:${target}" >&2
            exit 1
        fi
    else
        echo "selkies-client-trial.sh: expected a port number or certificate file path, got: $target" >&2
        exit 2
    fi
}

do_uninstall() {
    local target
    if [ -L "$SELKIES_CLIENT_BIN" ]; then
        target=$(readlink "$SELKIES_CLIENT_BIN" || true)
        case $target in
            "${SELKIES_CLIENT_DIR}"/*)
                rm -f "$SELKIES_CLIENT_BIN"
                echo "Removed symlink: ${SELKIES_CLIENT_BIN}"
                ;;
            *)
                echo "Kept ${SELKIES_CLIENT_BIN} (points to ${target}, outside ${SELKIES_CLIENT_DIR})"
                ;;
        esac
    fi
    if [ -e "$SELKIES_CLIENT_DIR" ]; then
        rm -rf "$SELKIES_CLIENT_DIR"
        echo "Removed directory: ${SELKIES_CLIENT_DIR}"
    fi
    echo "Note: ~/.config/selkies-client (saved hosts vault) was left intact."
}

ACTION=''
TARGET=''
USER_NAME=$SELKIES_USER
CERT_FILE=''
GRAB_SHORTCUT=$SELKIES_GRAB_SHORTCUT
EXTRA_ARGS=()

while [ $# -gt 0 ]; do
    case $1 in
        --install|--update)
            ACTION=install
            ;;
        --decoders)
            ACTION=decoders
            ;;
        --fingerprint)
            ACTION=fingerprint
            ;;
        --connect)
            ACTION=connect
            ;;
        --uninstall)
            ACTION=uninstall
            ;;
        --user)
            shift
            [ $# -gt 0 ] || { echo "selkies-client-trial.sh: --user requires a value" >&2; exit 2; }
            USER_NAME=$1
            ;;
        --cert)
            shift
            [ $# -gt 0 ] || { echo "selkies-client-trial.sh: --cert requires a path" >&2; exit 2; }
            CERT_FILE=$1
            ;;
        --grab-shortcut)
            shift
            [ $# -gt 0 ] || { echo "selkies-client-trial.sh: --grab-shortcut requires a value" >&2; exit 2; }
            GRAB_SHORTCUT=$1
            ;;
        --transport)
            shift
            [ $# -gt 0 ] || { echo "selkies-client-trial.sh: --transport requires a value" >&2; exit 2; }
            EXTRA_ARGS+=(--transport "$1")
            ;;
        --seamless|--fullscreen)
            EXTRA_ARGS+=("$1")
            ;;
        --password|--password=*)
            echo "selkies-client-trial.sh: refusing --password on argv; enter it in the client UI" >&2
            exit 2
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        --)
            shift
            for arg in "$@"; do
                case $arg in
                    --password|--password=*)
                        echo "selkies-client-trial.sh: refusing --password on argv; enter it in the client UI" >&2
                        exit 2
                        ;;
                esac
                EXTRA_ARGS+=("$arg")
            done
            break
            ;;
        -*)
            echo "selkies-client-trial.sh: unknown option: $1" >&2
            usage >&2
            exit 2
            ;;
        *)
            if [ -z "$TARGET" ]; then
                TARGET=$1
            else
                echo "selkies-client-trial.sh: unexpected argument: $1" >&2
                usage >&2
                exit 2
            fi
            ;;
    esac
    shift
done

ACTION=${ACTION:-connect}

case $ACTION in
    install)
        do_install
        ;;
    decoders)
        do_decoders
        ;;
    fingerprint)
        do_fingerprint "${TARGET:-$SELKIES_PORT}"
        ;;
    uninstall)
        do_uninstall
        ;;
    connect)
        if [ ! -x "$SELKIES_CLIENT_BIN" ]; then
            echo "selkies-client not found at ${SELKIES_CLIENT_BIN}; installing first..."
            do_install
        fi
        TARGET=${TARGET:-$SELKIES_PORT}
        if [[ $TARGET =~ ^[0-9]+$ ]]; then
            URL="https://127.0.0.1:${TARGET}/"
        else
            URL=$TARGET
        fi
        if [ -n "$CERT_FILE" ]; then
            if [ ! -f "$CERT_FILE" ]; then
                echo "selkies-client-trial.sh: certificate file not found: $CERT_FILE" >&2
                exit 1
            fi
            FP=$(cert_file_fingerprint "$CERT_FILE")
            EXTRA_ARGS+=(--fingerprint "$FP")
            echo "Pinning local cert: ${CERT_FILE} (${FP})"
        elif [[ $URL =~ ^https?://127\.0\.0\.1:([0-9]+)(/.*)?$ ]] && command -v openssl >/dev/null 2>&1; then
            if FP=$(live_port_fingerprint "${BASH_REMATCH[1]}"); then
                echo "Live server TLS fingerprint (verify in TOFU prompt): ${FP}"
            fi
        fi
        echo "Connecting: ${URL} (user: ${USER_NAME})"
        echo "Shortcuts:  ${GRAB_SHORTCUT} toggles keyboard/pointer grab (Super+PgUp/PgDn, Alt+Tab)"
        echo "            Ctrl+Shift+M opens controls  |  Ctrl+Shift+F toggles fullscreen"
        exec "$SELKIES_CLIENT_BIN" \
            --connect "$URL" \
            --username "$USER_NAME" \
            --grab-shortcut "$GRAB_SHORTCUT" \
            "${EXTRA_ARGS[@]}"
        ;;
esac
