# Sourced by the shells of SSH sessions (installed as /usr/local/share/vnc-sshd/session-env.sh):
# through BASH_ENV for `ssh host command` (bash -c), and as /etc/profile.d/00-vnc-sshd-path.sh
# for login shells. Dropbear sets PATH to its compiled-in default even with -e (Fedora's is
# /usr/bin:/bin, without /usr/local/bin: vnc-pkg, the CLI installers, the Chrome wrapper),
# so put back the container's, which sshd-start.sh passes as VNC_SSH_PATH. Once: both
# variables are unset after, so a script's own PATH changes reach the shells it starts. A
# no-op outside SSH sessions. POSIX sh (profile.d is read by sh too); prints nothing (sftp
# and scp run through the shell).
if [ -n "${VNC_SSH_PATH:-}" ]; then
    PATH=$VNC_SSH_PATH
    export PATH
    unset VNC_SSH_PATH BASH_ENV
fi
