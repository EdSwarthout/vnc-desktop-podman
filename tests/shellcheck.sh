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
    container/start.sh
    container/vnc-pkg
    container/vncserver-wrapper
    container/nested-subids
    container/cli-installers/*
    container/vnc-wayland
    container/archlinux/neatvnc-rebuild
    container/chrome/install_chrome_devtools
    container/gnomewl/vnc-session
    container/hyprland/vnc-session
    tests/tests.sh
    tests/screenshot.sh
    tests/lock.sh
    tests/test_env.sh
    tests/wayvnc_pointer.sh
    tests/shellcheck.sh
    tests/doc_paths.sh
)
sh_scripts=(
    container/opencode/setup-opencode.sh
    container/codex/setup-chatgpt.sh
    container/sshd/sshd-setup
    container/sshd/session-env.sh
)

shellcheck -s bash "${bash_scripts[@]}"
shellcheck -s sh "${sh_scripts[@]}"
echo "shellcheck: ${#bash_scripts[@]} bash + ${#sh_scripts[@]} sh scripts clean"
