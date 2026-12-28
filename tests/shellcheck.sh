#!/bin/bash
# Run shellcheck on every shell script in the repo (0 warnings expected). CI runs this, and
# so should you after editing a script: bash tests/shellcheck.sh
# A new shell script goes in one of the two lists below.
set -euo pipefail
cd "$(dirname "$0")/.."

bash_scripts=(
    env.rc
    chrome/env.rc
    container/sshd/env.rc
    container/sshd/sshd-start.sh
    container/user-files/env.rc
    container/nvidia/env.rc
    container/grok/env.rc
    container/nested-mix/env.rc
    container/desktops/env.rc
    container/gnomewl/env.rc
    container/selkies/env.rc
    container/selkies/selkies-start.sh
    container/pod/env.rc
    container/desktops/vnc-session
    container/desktops/vnc-switch-desktop
    container/start.sh
    container/vnc-pkg
    container/vnc-podman-sock
    container/vncserver-wrapper
    container/nested-subids
    container/cli-installers/env.rc
    container/cli-installers/install_*
    container/vnc-wayland
    container/archlinux/neatvnc-rebuild
    container/chrome/install_chrome_devtools
    container/chrome/skills/desktop-chrome/scripts/chrome.sh
    container/gnomewl/selkies-gnomewl
    container/gnomewl/vnc-session
    container/hyprland/vnc-session
    tests/tests.sh
    tests/screenshot.sh
    tests/lock.sh
    tests/hotkeys.sh
    tests/nvidia.sh
    tests/test_env.sh
    tests/wayvnc_pointer.sh
    tests/shellcheck.sh
    tests/doc_paths.sh
    docs/research/selkies/host-scripts/selkies-client-trial.sh
    docs/research/selkies/host-scripts/selkies-trial-logs.sh
    docs/research/selkies/host-scripts/selkies-trial-open.sh
    docs/research/selkies/host-scripts/selkies-trial-status.sh
)
sh_scripts=(
    container/opencode/setup-opencode.sh
    container/codex/setup-chatgpt.sh
    container/grok/setup-cursor.sh
    container/sshd/sshd-setup
    container/sshd/session-env.sh
)

shellcheck -s bash "${bash_scripts[@]}"
shellcheck -s sh "${sh_scripts[@]}"

# Guard against new shell scripts that weren't added to bash_scripts or sh_scripts.
declare -A registered=()
for s in "${bash_scripts[@]}" "${sh_scripts[@]}"; do
    registered[$s]=1
done
unregistered=0
while IFS= read -r f; do
    f=${f#./}
    [ -z "${registered[$f]:-}" ] || continue
    case $f in
        *.sh|*.rc) is_sh=1 ;;
        *)
            is_sh=0
            if head -n 1 "$f" 2>/dev/null | grep -qE '^#!.*(/| )(ba)?sh([[:space:]]|$)'; then
                is_sh=1
            fi
            ;;
    esac
    if [ "$is_sh" -eq 1 ]; then
        echo "shellcheck.sh: unregistered shell script: $f (add to bash_scripts or sh_scripts)" >&2
        unregistered=$((unregistered + 1))
    fi
done < <(find env.rc chrome container tests -type f | sort)
[ "$unregistered" -eq 0 ]

# The install_* scripts must run from anywhere (/usr/local/bin via the cli-installers
# overlay, a checkout, or a copy): no lookups relative to their own path, no calls to a
# sibling installer by its /usr/local/bin path.
# shellcheck disable=SC2016  # literal $0 in the pattern
if grep -nE 'BASH_SOURCE|dirname "?\$0|/usr/local/bin/install_' container/cli-installers/install_*; then
    echo "shellcheck.sh: an install_* script depends on its install location (see above)" >&2
    exit 1
fi

# Every script in container/cli-installers/ must follow install_<type>_<name>
# (app, browser, cli, server; desktop is reserved for Desktop Environments).
for f in container/cli-installers/install_*; do
    base=$(basename "$f")
    if [[ ! $base =~ ^install_(app|browser|cli|server)_[a-z0-9]+$ ]]; then
        echo "shellcheck.sh: $f does not match install_<app|browser|cli|server>_<name>" >&2
        exit 1
    fi
done

echo "shellcheck: ${#bash_scripts[@]} bash + ${#sh_scripts[@]} sh scripts clean"
