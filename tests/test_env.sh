#!/bin/bash
# Unit tests for env.rc and chrome/env.rc with a stubbed podman (no container runtime or
# network needed). Runs fast on both host and CI.
set -euo pipefail

repo=$(cd "$(dirname "$0")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

fails=0
pass() { echo "ok   $1"; }
fail() { echo "FAIL $1: $2" >&2; fails=$((fails + 1)); }

run_env() {
    # Run bash snippet with env.rc sourced, clean env (d_dotenv=/dev/null: never the
    # repo's .env, whose local settings would leak in), and stubbed podman.
    local script=$1
    # shellcheck disable=SC2016  # $HOME and $* expand in the inner bash -c
    env -i PATH="$PATH" HOME="$tmp/home" USER=tester d_dotenv=/dev/null bash -c '
        set -euo pipefail
        mkdir -p "$HOME"
        podman() {
            if [ "${1:-}" = image ] && [ "${2:-}" = inspect ]; then
                [ -n "${STUB_INSPECT:-}" ] && echo "$STUB_INSPECT"
                return 0
            fi
            echo "[podman $*]"
            case ${1:-} in
                container) return 1 ;;   # container exists -> false by default
                ps) return 0 ;;
                pull) [ -z "${STUB_PULL_FAIL:-}" ] ;;
                # image exists: true for the images listed in $STUB_IMAGES; any other
                # built image (tag not ending in a VNC port, as committed ones do: -6901)
                # exists unless listed in $STUB_MISSING
                image) [ "${2:-}" != exists ] || [[ " ${STUB_IMAGES:-} " == *" ${3:-} "* ]] \
                           || { [[ " ${STUB_MISSING:-} " != *" ${3:-} "* ]] \
                                && ! { [[ ${3##*-} =~ ^[0-9]+$ ]] && [ "${3##*-}" -ge 6000 ]; }; } ;;
            esac
        }
        export -f podman
        '"$script"
}

# 1. d_0 pulls upstream base image even with default d_target=lxqt
out=$(run_env "source '$repo/env.rc'; d_0")
if grep -Fq '[podman pull docker.io/library/ubuntu:26.04]' <<< "$out"; then
    pass "d_0 pulls ubuntu upstream base with default d_target=lxqt"
else
    fail "d_0 default" "got: $out"
fi

out=$(run_env "source '$repo/env.rc'; d_distro=debian d_0")
if grep -Fq '[podman pull docker.io/library/debian:trixie]' <<< "$out"; then
    pass "d_0 pulls debian upstream base"
else
    fail "d_0 debian" "got: $out"
fi

out=$(run_env "source '$repo/env.rc'; d_distro=fedora d_0")
if grep -Fq '[podman pull registry.fedoraproject.org/fedora:45]' <<< "$out"; then
    pass "d_0 pulls fedora upstream base"
else
    fail "d_0 fedora" "got: $out"
fi

# 2. d_select naming & ports (host vs nested, agent desktops, short & long d_target)
out=$(run_env "container=; source '$repo/env.rc'; d_dir='$tmp/h'; d_select 1")
if [[ $out == "u26-lxqt-6901 $tmp/h/u26-lxqt-6901 ports 6901 6081" ]]; then
    pass "d_select host naming and ports"
else
    fail "d_select host" "got: $out"
fi

out=$(run_env "container=podman D_NAME=u26-gnome-agy-7201; source '$repo/env.rc'; d_target=gnome-cl d_select 1")
if [[ $out == "7201-u26-gnome-cl-7401 /home/tester/Containers/7201-u26-gnome-cl-7401 ports 7401 6581" ]]; then
    pass "d_select nested naming prefixes parent port and abbreviates target"
else
    fail "d_select nested port" "got: $out"
fi

out=$(run_env "container=podman D_NAME=7201-u26-gnome-cl-7401; source '$repo/env.rc'; d_select 2")
if [[ $out == "7201-7401-u26-lxqt-6902 /home/tester/Containers/7201-7401-u26-lxqt-6902 ports 6902 6082" ]]; then
    pass "d_select 2-level nested naming preserves ancestor port chain"
else
    fail "d_select 2-level nested" "got: $out"
fi

out=$(run_env "container=podman D_NAME=outer1; source '$repo/env.rc'; d_select 2")
if [[ $out == "outer1_u26-lxqt-6902 /home/tester/Containers/outer1_u26-lxqt-6902 ports 6902 6082" ]]; then
    pass "d_select nested fallback naming for non-port parent"
else
    fail "d_select nested" "got: $out"
fi

out_long=$(run_env "container=; source '$repo/env.rc'; d_dir='$tmp/h'; d_target=lxqt-opencode d_select 3")
out_short=$(run_env "container=; source '$repo/env.rc'; d_dir='$tmp/h'; d_target=lxqt-oc d_select 3")
if [[ $out_long == "u26-lxqt-oc-7153 $tmp/h/u26-lxqt-oc-7153 ports 7153 6333" ]] && [[ $out_short == "$out_long" ]]; then
    pass "d_select agent desktop naming matches for both long (lxqt-opencode) and short (lxqt-oc)"
else
    fail "d_select agent" "long=$out_long | short=$out_short"
fi

out=$(run_env "container=; source '$repo/env.rc'; d_dir='$tmp/h'; d_distro=fedora d_target=lxqt-agy d_select 7")
if [[ $out == "f45-lxqt-agy-7207 $tmp/h/f45-lxqt-agy-7207 ports 7207 6387" ]]; then
    pass "d_select fedora short distro + abbreviated agent"
else
    fail "d_select fedora agy" "got: $out"
fi

# 3. d_run: passwd.init, no VNC_PASSWORD in podman args, d_bind, no debug pasta by default
out=$(run_env "VNC_PASSWORD=secret container=; source '$repo/env.rc'; d_dir='$tmp/run1'; d_select 1; d_run")
if grep -Fq -- '--hostname u26-lxqt-6901' <<< "$out" \
   && grep -Fq -- '-p 6901:5901 -p 6081:6080' <<< "$out" \
   && grep -Fq -- "--tmpfs=/run/user/$(id -u):U,mode=700" <<< "$out" \
   && ! grep -Fq 'secret' <<< "$out" \
   && ! grep -Fq 'pasta:' <<< "$out" \
   && [ -s "$tmp/run1/u26-lxqt-6901/.config/tigervnc/passwd.init" ] \
   && [ "$(stat -c '%a' "$tmp/run1/u26-lxqt-6901/.config/tigervnc/passwd.init")" = 600 ]; then
    pass "d_run host defaults, /run/user tmpfs, passwd.init mode 600, no leaked password or pasta debug opts"
else
    fail "d_run host" "got: $out"
fi

out=$(run_env "VNC_PASSWORD=secret container=; source '$repo/env.rc'; d_dir='$tmp/run2'; d_bind=127.0.0.1; d_select 1; d_run")
if grep -Fq -- '-p 127.0.0.1:6901:5901 -p 127.0.0.1:6081:6080' <<< "$out"; then
    pass "d_run respects d_bind=127.0.0.1"
else
    fail "d_run d_bind" "got: $out"
fi

out=$(run_env "VNC_PASSWORD=secret container=; source '$repo/env.rc'; d_dir='$tmp/run3'; d_bind=127.0.0.1:; d_select 1; d_run")
if grep -Fq -- '-p 127.0.0.1:6901:5901 -p 127.0.0.1:6081:6080' <<< "$out"; then
    pass "d_run respects d_bind=127.0.0.1: (trailing colon)"
else
    fail "d_run d_bind colon" "got: $out"
fi

out=$(run_env "container=podman D_NAME=outer1; source '$repo/env.rc'; d_dir='$tmp/run4'; d_target=base; d_select 1; d_run")
if ! grep -Fq -- '--hostname' <<< "$out" && grep -Fq -- 'outer1_u26-base-6901' <<< "$out"; then
    pass "d_run nested base omits --hostname and needs no VNC_PASSWORD"
else
    fail "d_run nested base" "got: $out"
fi

# 4. d_build & d_build_fresh: shared deb/Containerfile, USER_GID, --pull=newer only on root stage
mkdir -p "$tmp/cache/apt-cache-ubuntu/archives" "$tmp/cache/apt-cache-debian/archives"
out=$(run_env "container=; source '$repo/env.rc'; d_dir='$tmp/cache'; d_target=lxqt-oc d_build_fresh")
browser_line=$(grep -F '[podman build ' <<< "$out" | grep -F -- '-t vnc-desktop-ubuntu:browser-2604' || true)
lxqt_line=$(grep -F '[podman build ' <<< "$out" | grep -F -- '-t vnc-desktop-ubuntu:lxqt-2604' || true)
opencode_line=$(grep -F '[podman build ' <<< "$out" | grep -F -- '-t vnc-desktop-ubuntu:lxqt-opencode-2604' || true)
if grep -Fq -- '--pull=newer --no-cache' <<< "$browser_line" \
   && grep -Fq -- 'container/deb/Containerfile' <<< "$browser_line" \
   && grep -Fq -- '--build-arg DISTRO=ubuntu' <<< "$browser_line" \
   && ! grep -Fq -- 'USER_FILES_GLOB' <<< "$browser_line" \
   && grep -Fq -- '--build-arg USER_GID=' <<< "$browser_line" \
   && grep -Fq -- '--no-cache' <<< "$lxqt_line" \
   && ! grep -Fq -- '--pull' <<< "$lxqt_line" \
   && grep -Fq -- '--no-cache' <<< "$opencode_line" \
   && grep -Fq -- 'OpenCode Desktop and CLI' <<< "$opencode_line" \
   && ! grep -Fq -- '--pull' <<< "$opencode_line"; then
    pass "d_build_fresh accepts abbreviated d_target (lxqt-oc), builds canonical tag + OCI desc, passes --pull=newer only to root stage"
else
    fail "d_build_fresh" "browser=$browser_line | lxqt=$lxqt_line | opencode=$opencode_line"
fi

# 4.1 d_cache_dir: defaults to d_dir, overrides host cache mounts without moving d_home,
# overridden by d_aptcaches[<name>], and ignored when nested ($container set)
mkdir -p "$tmp/sep_cache/apt-cache-ubuntu/archives" "$tmp/sep_cache/apt-cache-debian/archives" "$tmp/override_deb"
out=$(run_env "VNC_PASSWORD=secret container=; source '$repo/env.rc'
    d_dir='$tmp/sep_homes'; d_cache_dir='$tmp/sep_cache'
    d_target=base d_build
    d_select 1 >/dev/null; d_target=base d_run
    d_aptcaches[debian]='$tmp/override_deb'
    echo \"deb=\$(_d_aptcache_of debian)\"
    echo \"ubu=\$(_d_aptcache_of ubuntu)\"" 2>&1)
nested_cache=$(run_env "container=podman D_NAME=u26-lxqt-6901; source '$repo/env.rc'; d_cache_dir='$tmp/sep_cache'; _d_aptcache_of ubuntu")
if grep -F '[podman build ' <<< "$out" | grep -Fq -- "-v $tmp/sep_cache/apt-cache-ubuntu/archives:/var/cache/apt-ubuntu" \
   && grep -F '[podman run ' <<< "$out" | grep -Fq -- "-v $tmp/sep_homes/u26-base-6901:/home/tester" \
   && grep -F '[podman run ' <<< "$out" | grep -Fq -- "-v $tmp/sep_cache/apt-cache-ubuntu/archives:/var/cache/apt-ubuntu" \
   && grep -F '[podman run ' <<< "$out" | grep -Fq -- "-v $tmp/sep_cache/apt-cache-debian/archives:/var/cache/apt-debian" \
   && grep -Fxq -- "deb=$tmp/override_deb" <<< "$out" \
   && grep -Fxq -- "ubu=$tmp/sep_cache/apt-cache-ubuntu/archives" <<< "$out" \
   && [ "$nested_cache" = "/var/cache/apt-ubuntu" ]; then
    pass "d_cache_dir overrides host cache mounts without moving d_home, yields to d_aptcaches, ignored nested"
else
    fail "d_cache_dir" "out=$out | nested=$nested_cache"
fi

# 4.2 d_dotenv: when set, sources that file instead of <repo>/.env; warns if unreadable
printf 'd_dir=%q\nd_cache_dir=%q\n' "$tmp/dotenv_homes" "$tmp/dotenv_cache" > "$tmp/my.env"
out=$(run_env "container=; d_dotenv='$tmp/my.env' source '$repo/env.rc'; echo \"dir=\$d_dir cache=\$d_cache_dir\"" 2>&1)
out_missing=$(run_env "container=; d_dotenv='$tmp/no-such.env' source '$repo/env.rc'" 2>&1)
if grep -Fxq -- "dir=$tmp/dotenv_homes cache=$tmp/dotenv_cache" <<< "$out" \
   && grep -Fq -- "env.rc: d_dotenv not readable: $tmp/no-such.env" <<< "$out_missing"; then
    pass "d_dotenv sources the specified file when set and warns if unreadable"
else
    fail "d_dotenv" "out=$out | missing=$out_missing"
fi

# 4.3 d_info: works without a selected instance, lists $d_home by default or $d_home/$d_info_dir when set, never leaks VNC_PASSWORD
mkdir -p "$tmp/info/u26-lxqt-6902/Projects/demo-proj"
touch "$tmp/info/u26-lxqt-6902/plain-file"
out_none=$(run_env "VNC_PASSWORD=topsecret container=; source '$repo/env.rc'; d_dir='$tmp/info'; d_info")
out_new=$(run_env "VNC_PASSWORD=topsecret container=; source '$repo/env.rc'; d_dir='$tmp/info'; d_select 1 >/dev/null; d_ssh=1 d_info")
out_default=$(run_env "VNC_PASSWORD=topsecret container=; source '$repo/env.rc'; d_dir='$tmp/info'; d_info 2")
out_sub=$(run_env "VNC_PASSWORD=topsecret container=; source '$repo/env.rc'; d_dir='$tmp/info'; d_info_dir=Projects d_info 2")
if grep -Fq -- 'instance: (none selected' <<< "$out_none" \
   && grep -Fq -- 'distro:   ubuntu  target: lxqt  image: vnc-desktop-ubuntu:lxqt-2604' <<< "$out_none" \
   && grep -Fq -- 'instance: u26-lxqt-6901 (N=1, not created)' <<< "$out_new" \
   && grep -Fq -- 'ports:    VNC 6901  noVNC 6081  SSH 7901' <<< "$out_new" \
   && grep -Fq -- '(new — does not exist yet)' <<< "$out_new" \
   && grep -Fq -- "listing $tmp/info/u26-lxqt-6902)" <<< "$out_default" \
   && grep -Fq -- 'plain-file' <<< "$out_default" \
   && grep -Fq -- "listing $tmp/info/u26-lxqt-6902/Projects)" <<< "$out_sub" \
   && grep -Fq -- 'demo-proj' <<< "$out_sub" \
   && ! grep -Fq 'topsecret' <<< "$out_none$out_new$out_default$out_sub"; then
    pass "d_info shows selection/paths/ports/home (d_info_dir optional) and never leaks VNC_PASSWORD"
else
    fail "d_info" "none=$out_none | new=$out_new | default=$out_default | sub=$out_sub"
fi

out=$(run_env "container=; source '$repo/env.rc'; d_dir='$tmp/cache'; d_distro=debian d_target=gnome d_build")
if grep -Fq -- '--build-arg DISTRO=debian' <<< "$out" \
   && ! grep -Fq -- 'USER_FILES_GLOB' <<< "$out" \
   && grep -Fq -- '-t vnc-desktop-debian:gnome-13' <<< "$out"; then
    pass "d_build debian uses deb/Containerfile with DISTRO=debian"
else
    fail "d_build debian" "got: $out"
fi

if run_env "container=; source '$repo/env.rc'; d_distro=debian d_target=kde d_build" >/dev/null 2>&1; then
    fail "invalid target" "expected debian+kde to fail"
else
    pass "invalid distro+target rejected"
fi

out=$(run_env "container=; source '$repo/env.rc'; d_dir='$tmp/cache'; d_target=labwc d_build")
labwc_line=$(grep -F '[podman build ' <<< "$out" | grep -F -- '-t vnc-desktop-ubuntu:labwc-2604' || true)
if grep -Fq -- 'container/labwc/Containerfile' <<< "$labwc_line" \
   && grep -Fq -- '--target ubuntu' <<< "$labwc_line" \
   && grep -Fq -- 'BASE=localhost/vnc-desktop-ubuntu:browser-2604' <<< "$labwc_line"; then
    pass "d_build labwc uses labwc/Containerfile stage ubuntu on browser"
else
    fail "d_build labwc" "got: $labwc_line"
fi

if [ "$(uname -m)" = x86_64 ]; then   # archlinux: amd64 only
    mkdir -p "$tmp/cache/apt-cache-archlinux/archives"
    out=$(run_env "container=; source '$repo/env.rc'; d_dir='$tmp/cache'; d_distro=archlinux d_target=labwc d_build")
    al_line=$(grep -F '[podman build ' <<< "$out" | grep -F -- '-t vnc-desktop-archlinux:labwc ' || true)
    if grep -Fq -- 'container/labwc/Containerfile' <<< "$al_line" \
       && grep -Fq -- '--target archlinux' <<< "$al_line" \
       && grep -Fq -- 'BASE=localhost/vnc-desktop-archlinux:browser' <<< "$al_line" \
       && grep -Fq 'with Chromium' <<< "$al_line"; then
        pass "d_build archlinux labwc uses labwc/Containerfile stage archlinux on browser"
    else
        fail "d_build archlinux labwc" "got: $al_line"
    fi
    out=$(run_env "container=; source '$repo/env.rc'; d_dir='$tmp/cache'; d_distro=archlinux d_target=hyprland d_build")
    hy_line=$(grep -F '[podman build ' <<< "$out" | grep -F -- '-t vnc-desktop-archlinux:hyprland ' || true)
    if grep -Fq -- 'container/hyprland/Containerfile' <<< "$hy_line" && grep -Fq -- '--target archlinux' <<< "$hy_line" \
       && grep -Fq -- 'BASE=localhost/vnc-desktop-archlinux:browser' <<< "$hy_line"; then
        pass "d_build archlinux hyprland uses hyprland/Containerfile stage archlinux on browser"
    else
        fail "d_build archlinux hyprland" "got: $hy_line"
    fi
fi

out=$(run_env "container=; source '$repo/env.rc'; d_dir='$tmp/cache'; d_target=gnomewl d_build")
gw_line=$(grep -F '[podman build ' <<< "$out" | grep -F -- '-t vnc-desktop-ubuntu:gnomewl-2604' || true)
if grep -Fq -- 'container/gnomewl/Containerfile' <<< "$gw_line" \
   && grep -Fq -- '--target ubuntu' <<< "$gw_line" \
   && grep -Fq -- 'BASE=localhost/vnc-desktop-ubuntu:browser-2604' <<< "$gw_line"; then
    pass "d_build gnomewl uses gnomewl/Containerfile stage ubuntu on browser"
else
    fail "d_build gnomewl" "got: $gw_line"
fi

out=$(run_env "container=; source '$repo/env.rc'; d_dir='$tmp/cache'; d_target=devtools d_build")
gnome_line=$(grep -F '[podman build ' <<< "$out" | grep -F -- '-t vnc-desktop-ubuntu:gnome-2604' || true)
dt_line=$(grep -F '[podman build ' <<< "$out" | grep -F -- '-t vnc-desktop-ubuntu:devtools-2604' || true)
if [ -n "$gnome_line" ] \
   && grep -Fq -- 'container/chrome/Containerfile' <<< "$dt_line" \
   && grep -Fq -- '--target ubuntu' <<< "$dt_line" \
   && grep -Fq -- 'BASE=localhost/vnc-desktop-ubuntu:gnome-2604' <<< "$dt_line" \
   && grep -Fq 'GNOME Flashback' <<< "$dt_line" \
   && ! grep -Fq 'Openbox' <<< "$dt_line"; then
    pass "d_build devtools builds gnome first and uses chrome/Containerfile stage ubuntu on gnome"
else
    fail "d_build devtools" "gnome=$gnome_line | dt=$dt_line"
fi

# 4a. RDP: d_run publishes 7450+N:3389 only for gnomewl with d_rdp=1, on d_bind
mkdir -p "$tmp/rdp/u26-gnomewl-6904/.config/tigervnc"
echo x > "$tmp/rdp/u26-gnomewl-6904/.config/tigervnc/passwd"
mkdir -p "$tmp/rdp/u26-xfce-6904/.config/tigervnc"
echo x > "$tmp/rdp/u26-xfce-6904/.config/tigervnc/passwd"
rdp_run() { run_env "container=; source '$repo/env.rc'; d_dir='$tmp/rdp'; d_select 4 >/dev/null; $1 d_run" 2>/dev/null | grep -F '[podman run ' || true; }
out1=$(rdp_run "d_rdp=1 d_bind=127.0.0.1 d_target=gnomewl")
out2=$(rdp_run "d_target=gnomewl")
out3=$(rdp_run "d_rdp=1 d_target=xfce")
if grep -Fq -- '-p 127.0.0.1:7454:3389' <<< "$out1" && ! grep -q ':3389' <<< "$out2$out3"; then
    pass "d_run publishes gnomewl RDP only with d_rdp=1, on d_bind"
else
    fail "d_run d_rdp" "got: $out1 / $out2 / $out3"
fi
# 4b. SSH server (container/sshd, Dropbear, from stage base up): d_run publishes 2222 only
# with d_ssh=1, on d_bind, on the VNC port + d_ssh_offset (agents, Debian, Fedora and base
# too), once after env.rc is sourced twice; not for a distro left out of d_ssh_distros
for h in u26-lxqt-oc-7154 d13-gnome-6954 f45-lxqt-7354 u26-base-6904; do
    mkdir -p "$tmp/rdp/$h/.config/tigervnc"; echo x > "$tmp/rdp/$h/.config/tigervnc/passwd"
done
out1=$(rdp_run "d_ssh=1 d_bind=127.0.0.1 d_target=xfce")
out2=$(rdp_run "d_ssh=1 d_target=lxqt-oc")$(rdp_run "d_ssh=1 d_distro=debian d_target=gnome")$(rdp_run "d_ssh=1 d_target=base")$(rdp_run "d_ssh=1 d_distro=fedora d_target=lxqt")
out3=$(run_env "container=; source '$repo/env.rc'; source '$repo/env.rc'; d_dir='$tmp/rdp'; d_select 4 >/dev/null; d_ssh=1 d_target=xfce d_run" 2>/dev/null | grep -F '[podman run ' || true)
out4=$(rdp_run "d_target=xfce")$(run_env "container=; source '$repo/env.rc'; d_ssh_distros=(ubuntu); d_dir='$tmp/rdp'; d_select 4 >/dev/null; d_ssh=1 d_distro=fedora d_target=lxqt d_run" 2>/dev/null | grep -F '[podman run ' || true)
if grep -Fq -- '-p 127.0.0.1:7904:2222' <<< "$out1" && grep -Fq -- '-p 8154:2222' <<< "$out2" \
   && grep -Fq -- '-p 7954:2222' <<< "$out2" && grep -Fq -- '--name u26-base-6904 ' <<< "$out2" && grep -Fq -- '-p 7904:2222 vnc-desktop-ubuntu:base-2604' <<< "$out2" \
   && grep -Fq -- '-p 8354:2222' <<< "$out2" \
   && [ "$(grep -o ':2222' <<< "$out3" | wc -l)" = 1 ] && ! grep -q ':2222' <<< "$out4" \
   && [ "$(grep -o 'podman run' <<< "$out4" | wc -l)" = 2 ]; then
    pass "d_run publishes SSH 2222 on VNC port + 1000 only with d_ssh=1 (Ubuntu, Debian, Fedora, base up), not for other distros"
else
    fail "d_run d_ssh" "got: $out1 / $out2 / $out3 / $out4"
fi
# 4b'. d_ssh=1 also asks start.sh for the Podman API socket at boot (VNC_PODMAN_SOCK=1),
# once; d_podman_sock=0 or no d_ssh doesn't
out5=$(rdp_run "d_ssh=1 d_podman_sock=0 d_target=xfce")
if [ "$(grep -o 'VNC_PODMAN_SOCK=1' <<< "$out3" | wc -l)" = 1 ] && grep -Fq -- '-e VNC_PODMAN_SOCK=1 --replace' <<< "$out2" \
   && ! grep -q 'VNC_PODMAN_SOCK' <<< "$out4$out5" && grep -Fq -- '-p 7904:2222' <<< "$out5"; then
    pass "d_ssh=1 d_run passes VNC_PODMAN_SOCK=1 (once), not with d_podman_sock=0 or without d_ssh"
else
    fail "d_run VNC_PODMAN_SOCK" "got: $out3 / $out4 / $out5"
fi
# 4c. d_ssh_enroll: pipes the default ~/.ssh/id_*.pub into d_exec -i, drops the instance's
# [127.0.0.1]:<SSH port> and [<hostname>]:<SSH port> known_hosts entries only (real keys:
# ssh-keygen -R keeps lines it can't parse; -f: its default is the passwd home, not the
# test's HOME); refuses a non-key and a distro left out of d_ssh_distros; works on stage
# base and Fedora
ssh-keygen -q -t ed25519 -N '' -C tester@box -f "$tmp/enroll" && ekey=$(<"$tmp/enroll.pub")
ssh-keygen -q -t ed25519 -N '' -f "$tmp/hostold" && hold=$(cut -d' ' -f1,2 "$tmp/hostold.pub")
ssh-keygen -q -t ed25519 -N '' -f "$tmp/hostold2" && hold2=$(cut -d' ' -f1,2 "$tmp/hostold2.pub")
ssh-keygen -q -t ed25519 -N '' -f "$tmp/hostkeep" && hkeep=$(cut -d' ' -f1,2 "$tmp/hostkeep.pub")
hn=$(hostname)
out=$(run_env "container=; source '$repo/env.rc'
    mkdir -p ~/.ssh; echo '$ekey' > ~/.ssh/id_ed25519.pub
    printf '%s\\n' '[127.0.0.1]:7903 $hold' '[$hn]:7903 $hold2' '[127.0.0.1]:7902 $hkeep' > ~/.ssh/known_hosts
    podman() { echo \"[podman \$*]\"; [ \"\$1\" != exec ] || sed 's/^/stdin: /'; }
    d_target=gnome; d_select 3 >/dev/null; d_ssh_enroll; echo known:; cat ~/.ssh/known_hosts
    d_ssh_enroll 'not a key' && echo bad-accepted
    d_target=base d_ssh_enroll '$ekey' >/dev/null && echo base-ok
    d_distro=fedora d_target=lxqt d_ssh_enroll '$ekey' >/dev/null && echo fedora-ok
    d_ssh_distros=(ubuntu); d_distro=fedora d_target=lxqt d_ssh_enroll '$ekey' && echo fedora-accepted; true" 2>&1)
if grep -Fq '[podman exec -i u26-gnome-6903 setpriv --inh-caps=-all --ambient-caps=-all sh -c umask 077;' <<< "$out" \
   && grep -Fxq "stdin: $ekey" <<< "$out" \
   && grep -Fq "ssh-keygen -f $tmp/home/.ssh/known_hosts -R [127.0.0.1]:7903" <<< "$out" \
   && grep -Fq "ssh-keygen -f $tmp/home/.ssh/known_hosts -R [$hn]:7903" <<< "$out" \
   && grep -Fq "[127.0.0.1]:7902 $hkeep" <<< "$out" && ! grep -Fq "$hold" <<< "$out" \
   && ! grep -Fq "$hold2" <<< "$out" \
   && grep -Fq 'not one OpenSSH public key line' <<< "$out" \
   && grep -Fq 'fedora lxqt has no SSH server' <<< "$out" && grep -Fxq 'base-ok' <<< "$out" \
   && grep -Fxq 'fedora-ok' <<< "$out" \
   && ! grep -q accepted <<< "$out"; then
    pass "d_ssh_enroll authorizes the default key and drops the instance's known_hosts entry"
else
    fail "d_ssh_enroll" "got: $out"
fi
# 4d. d_ssh runs ssh only when the instance publishes 2222 on its SSH port (podman port);
# started without d_ssh=1 (or on another port) it says to run d_ssh=1 d_run instead, and
# d_ssh_enroll still enrolls but says so too
out=$(run_env "container=; source '$repo/env.rc'
    ssh() { echo \"[ssh \$*]\"; }
    podman() { [ \"\$1\" != port ] || { [ -z \"\${STUB_PORT:-}\" ] || printf '0.0.0.0:%s\\n[::]:%s\\n' \"\$STUB_PORT\" \"\$STUB_PORT\"; return 0; }; cat >/dev/null; }
    d_target=xfce; d_select 2 >/dev/null
    echo A; STUB_PORT=7902 d_ssh -v
    echo B; d_ssh -v || true
    echo C; STUB_PORT=7999 d_ssh -v || true
    echo D; d_ssh_enroll '$ekey' >/dev/null; true" 2>&1)
a=$(sed -n '/^A$/,/^B$/p' <<< "$out"); b=$(sed -n '/^B$/,/^C$/p' <<< "$out")
c=$(sed -n '/^C$/,/^D$/p' <<< "$out"); d=$(sed -n '/^D$/,$p' <<< "$out")
if grep -Fq '[ssh -p 7902 tester@127.0.0.1 -v]' <<< "$a" \
   && grep -Fq "u26-xfce-6902 doesn't publish SSH" <<< "$b" && grep -Fq 'd_ssh=1 d_run' <<< "$b" && ! grep -q '\[ssh ' <<< "$b" \
   && grep -Fq 'publishes SSH on 0.0.0.0:7999, not port 7902' <<< "$c" && ! grep -q '\[ssh ' <<< "$c" \
   && grep -Fq "d_ssh_enroll: u26-xfce-6902 doesn't publish SSH" <<< "$d"; then
    pass "d_ssh refuses an instance that doesn't publish its SSH port, and says to d_ssh=1 d_run"
else
    fail "d_ssh unpublished" "got: $out"
fi
# 4e. d_ssh_enroll's default key is the one ssh would offer: a Host * IdentityFile (%d or ~)
# with IdentitiesOnly in ~/.ssh/config wins over ~/.ssh/id_ed25519.pub (real ssh -G; the
# test's HOME, through -F)
ssh-keygen -q -t ed25519 -N '' -C shared@box -f "$tmp/shared" && skey=$(<"$tmp/shared.pub")
out=$(run_env "container=; source '$repo/env.rc'
    mkdir -p ~/.ssh; echo '$ekey' > ~/.ssh/id_ed25519.pub; echo '$skey' > ~/.ssh/id_shared.pub
    printf 'Host *\n  IdentityFile %%d/.ssh/id_missing\n  IdentityFile ~/.ssh/id_shared\n  IdentitiesOnly yes\n' > ~/.ssh/config
    podman() { [ \"\$1\" != exec ] || sed 's/^/stdin: /'; }
    d_target=gnome; d_select 3 >/dev/null; d_ssh_enroll; true" 2>&1)
if grep -Fxq "stdin: $skey" <<< "$out" && ! grep -Fq "stdin: $ekey" <<< "$out" \
   && grep -Fq "d_ssh_enroll: $tmp/home/.ssh/id_shared.pub (the first key ssh offers port 7903)" <<< "$out"; then
    pass "d_ssh_enroll enrolls the key ssh would offer (~/.ssh/config IdentityFile)"
else
    fail "d_ssh_enroll ssh config" "got: $out"
fi
mkdir -p "$tmp/rdp/u26-gnomewl-6904/.config/vnc-desktop"
printf 'Rdp-S3cret' > "$tmp/rdp/u26-gnomewl-6904/.config/vnc-desktop/rdp-pass"
out=$(run_env "container=; source '$repo/env.rc'; d_dir='$tmp/rdp'; d_target=gnomewl
    xfreerdp3() { echo \"[xfreerdp3 \$*]\"; sed 's/^/stdin: /'; }
    d_select 4 >/dev/null; d_rdp")
if grep -Fq '[xfreerdp3 /args-from:stdin]' <<< "$out" && grep -Fxq 'stdin: /p:Rdp-S3cret' <<< "$out" \
   && grep -Fxq 'stdin: /v:127.0.0.1:7454' <<< "$out" && grep -Fxq 'stdin: -clipboard' <<< "$out" \
   && [ "$(grep -c 'Rdp-S3cret' <<< "$out")" -eq 1 ]; then
    pass "d_rdp passes the RDP password on xfreerdp3's stdin only"
else
    fail "d_rdp" "got: $out"
fi
if run_env "container=; source '$repo/env.rc'; d_dir='$tmp/rdp'; d_target=xfce; d_select 4 >/dev/null; d_rdp" >/dev/null 2>&1; then
    fail "d_rdp xfce" "expected a desktop without RDP to be refused"
else
    pass "d_rdp refuses a desktop without RDP"
fi

# 4f. d_run copies d_novnc_cert/d_novnc_key into the home, mode 600; a missing one is
# only warned about
mkdir -p "$tmp/cert/u26-xfce-6905/.config/tigervnc" && echo x > "$tmp/cert/u26-xfce-6905/.config/tigervnc/passwd"
printf 'CERT\n' > "$tmp/own.crt"; printf 'KEY\n' > "$tmp/own.key"
run_env "container=; source '$repo/env.rc'; d_dir='$tmp/cert'; d_target=xfce; d_select 5 >/dev/null
    d_novnc_cert='$tmp/own.crt' d_novnc_key='$tmp/own.key' d_run" >/dev/null 2>&1
c=$tmp/cert/u26-xfce-6905/.config/vnc-desktop
if [ "$(cat "$c/novnc.crt" 2>/dev/null)" = CERT ] && [ "$(cat "$c/novnc.key" 2>/dev/null)" = KEY ] \
   && [ "$(stat -c %a "$c/novnc.key")" = 600 ] && [ "$(stat -c %a "$c/novnc.crt")" = 600 ]; then
    pass "d_run copies d_novnc_cert/d_novnc_key into the home, mode 600"
else
    fail "d_run d_novnc_cert" "got: $(ls -l "$c" 2>&1)"
fi
out=$(run_env "container=; source '$repo/env.rc'; d_dir='$tmp/cert'; d_target=xfce; d_select 5 >/dev/null
    d_novnc_cert='$tmp/missing.crt' d_novnc_key='$tmp/own.key' d_run" 2>&1)
if grep -q 'need both files' <<< "$out" && grep -Fq '[podman run ' <<< "$out"; then
    pass "d_run warns about a missing d_novnc_cert and still runs"
else
    fail "d_run missing d_novnc_cert" "got: $out"
fi

# 4g. d_dri_render: none by default; auto passes the first Intel/AMD render node (not
# NVIDIA) with keep-groups; anything but auto or /dev/dri/renderDNNN is refused
fake=$tmp/dri
mkdir -p "$fake/dev/dri" "$fake/sys/class/drm/renderD128/device" "$fake/sys/class/drm/renderD129/device"
: > "$fake/dev/dri/renderD128"; : > "$fake/dev/dri/renderD129"; : > "$fake/dev/dri/card1"
echo 0x10de > "$fake/sys/class/drm/renderD128/device/vendor"
echo 0x8086 > "$fake/sys/class/drm/renderD129/device/vendor"
dri_run() { run_env "container=; source '$repo/env.rc'; d_dir='$tmp/rdp'; d_target=xfce; d_select 4 >/dev/null; _d_dri_root='$fake'; $1 d_run" 2>&1; }
out1=$(dri_run "")
out2=$(dri_run "d_dri_render=auto")
out3=$(dri_run "d_dri_render=/dev/dri/card1" || true)
rm "$fake/dev/dri/renderD129"
out4=$(dri_run "d_dri_render=auto")
if ! grep -q '/dev/dri' <<< "$out1" \
   && grep -Fq -- '--device /dev/dri/renderD129 --group-add keep-groups' <<< "$out2" && ! grep -q 'renderD128' <<< "$out2" \
   && grep -q 'not .*/dev/dri/card1' <<< "$out3" && ! grep -Fq '[podman run ' <<< "$out3" \
   && grep -q 'no Intel or AMD render node' <<< "$out4" && ! grep -q -- '--device /dev/dri' <<< "$out4" \
   && grep -Fq '[podman run ' <<< "$out4"; then
    pass "d_dri_render: off by default, auto skips NVIDIA, bad values refused"
else
    fail "d_dri_render" "got: $out1 / $out2 / $out3 / $out4"
fi
# hyprland needs a render node: refused without one, run with one (archlinux: amd64 only)
if [ "$(uname -m)" = x86_64 ]; then
    : > "$fake/dev/dri/renderD129"
    mkdir -p "$tmp/rdp/arch-hyprland-7054/.config/tigervnc" && echo x > "$tmp/rdp/arch-hyprland-7054/.config/tigervnc/passwd"
    hy_run() { run_env "container=; source '$repo/env.rc'; d_dir='$tmp/rdp'; d_distro=archlinux; d_target=hyprland; d_select 4 >/dev/null; _d_dri_root='$fake'; $1 d_run" 2>&1; }
    out1=$(hy_run "" || true)
    out2=$(hy_run "d_dri_render=auto")
    if grep -q 'needs a GPU render node' <<< "$out1" && ! grep -Fq '[podman run ' <<< "$out1" \
       && grep -Fq -- '--device /dev/dri/renderD129 --group-add keep-groups' <<< "$out2"; then
        pass "d_run refuses hyprland without a render node"
    else
        fail "d_run hyprland" "got: $out1 / $out2"
    fi
fi

# 4h. d_vnc and d_novnc print the address for another machine on the host only
out=$(run_env "container=; source '$repo/env.rc'; d_dir='$tmp/vnc'; d_target=xfce; d_select 7 >/dev/null
    hostname() { echo hosty; }; vncviewer() { :; }; xdg-open() { :; }; d_vnc; d_novnc" 2>&1)
nout=$(run_env "container=podman D_NAME=7401-u26-gnome-cl-7401; source '$repo/env.rc'; d_target=xfce; d_select 7 >/dev/null
    hostname() { echo hosty; }; vncviewer() { :; }; xdg-open() { :; }; d_vnc; d_novnc" 2>&1)
if grep -Fxq 'd_vnc: from another machine: hosty:6907' <<< "$out" \
   && grep -Fxq 'd_novnc: from another machine: https://hosty:6087/vnc.html' <<< "$out" \
   && ! grep -q 'from another machine' <<< "$nout"; then
    pass "d_vnc and d_novnc print the remote address on the host only"
else
    fail "remote address" "host: $out / nested: $nout"
fi

# 4i. d_vnc on a Wayland desktop: user name + password via the viewer's environment,
# the password never printed; an X desktop still uses -passwd
h=$tmp/vnc/u26-labwc-6907/.config/tigervnc
mkdir -p "$h" && printf 'S3cret-long-pass' > "$h/passwd.plain"
out=$(run_env "container=; source '$repo/env.rc'; d_dir='$tmp/vnc'; d_target=labwc
    vncviewer() { echo \"[vncviewer \$* user=\$VNC_USERNAME pw=\$VNC_PASSWORD]\"; }
    d_select 7 >/dev/null; d_vnc")
if grep -Fq '[vncviewer :6907 -Shared=1 user=tester pw=S3cret-long-pass]' <<< "$out" \
   && [ "$(grep -c 'S3cret' <<< "$out")" -eq 1 ]; then
    pass "d_vnc logs in to a labwc instance with user + password, not printed"
else
    fail "d_vnc labwc" "got: $out"
fi
out=$(run_env "container=; source '$repo/env.rc'; d_dir='$tmp/vnc'; d_target=xfce
    vncviewer() { echo \"[vncviewer \$*]\"; }
    d_select 7 >/dev/null; d_vnc")
if grep -Fq -- '-passwd ' <<< "$out" && ! grep -q 'VNC_USERNAME' <<< "$out"; then
    pass "d_vnc on an X desktop uses the passwd file"
else
    fail "d_vnc xfce" "got: $out"
fi

# 5. d_screenshots safety: refuses existing target home or used port without deleting it
mkdir -p "$tmp/shot/u26-xfce-6905"
touch "$tmp/shot/u26-xfce-6905/sentinel"
if run_env "container=; source '$repo/env.rc'; d_dir='$tmp/shot'; d_target=lxqt; d_screenshots 5 xfce" >/dev/null 2>&1; then
    fail "d_screenshots collision" "expected d_screenshots to refuse existing xfce home"
elif [ -f "$tmp/shot/u26-xfce-6905/sentinel" ]; then
    pass "d_screenshots refuses existing target home and preserves it"
else
    fail "d_screenshots collision" "sentinel file was deleted!"
fi

if run_env "container=; source '$repo/env.rc'; d_dir='$tmp/shot'; d_target=lxqt; d_screenshots 5 gnome" >/dev/null 2>&1; then
    fail "d_screenshots port collision" "expected d_screenshots to refuse used port 6905"
elif [ -f "$tmp/shot/u26-xfce-6905/sentinel" ]; then
    pass "d_screenshots refuses port collision from another target"
else
    fail "d_screenshots port collision" "sentinel file was deleted!"
fi

# 6. d_exec handles -- end-of-options and -u USER (skipping setpriv and session)
out=$(run_env "container=; source '$repo/env.rc'; d_select 1; d_exec -d -- -foo bar")
if grep -Fq -- '[podman exec -d u26-lxqt-6901 setpriv --inh-caps=-all --ambient-caps=-all -foo bar]' <<< "$out"; then
    pass "d_exec handles -- option terminator"
else
    fail "d_exec --" "got: $out"
fi

out_u1=$(run_env "container=; source '$repo/env.rc'; d_select 1; d_exec -it -u root -s -- bash -c 'echo hi'")
out_u2=$(run_env "container=; source '$repo/env.rc'; d_select 1; d_exec -u=0 id")
if grep -Fq -- '[podman exec -it -u root u26-lxqt-6901 bash -c echo hi]' <<< "$out_u1" \
   && ! grep -Fq 'setpriv' <<< "$out_u1$out_u2" \
   && grep -Fq -- '[podman exec -u=0 u26-lxqt-6901 id]' <<< "$out_u2" \
   && ! run_env "container=; source '$repo/env.rc'; d_select 1; d_exec -u" >/dev/null 2>&1; then
    pass "d_exec -u USER/UID skips setpriv and -s and passes remaining args unchanged"
else
    fail "d_exec -u" "u1=$out_u1 | u2=$out_u2"
fi

# 7. chrome/env.rc: set -u safety, flags, connection overrides, and shell-safe quoting in d_chrome_mcp
out=$(run_env "container=; source '$repo/env.rc'; d_select 1; d_devtools_opts=('--foo=a b'); d_chrome_mcp")
if grep -Fq -- '--foo=a\ b' <<< "$out" || grep -Fq -- "'--foo=a b'" <<< "$out"; then
    pass "d_chrome_mcp shell-quotes d_devtools_opts"
else
    fail "d_chrome_mcp quoting" "got: $out"
fi

out=$(run_env "container=; source '$repo/env.rc'; d_select 1; d_chrome_mcp")
if grep -Fq -- 'claude mcp add chrome-u26-lxqt-6901' <<< "$out" \
   && grep -Fq -- '--browserUrl http://127.0.0.1:9222' <<< "$out" \
   && grep -Fq -- '--no-performance-crux' <<< "$out" \
   && grep -Fq -- '--filesystemRoot=/home/tester' <<< "$out"; then
    pass "d_chrome_mcp safe under set -u with default --browserUrl, --no-performance-crux, and --filesystemRoot"
else
    fail "d_chrome_mcp set -u" "got: $out"
fi

out=$(run_env "container=; source '$repo/env.rc'; d_select 1; d_devtools_opts=(--autoConnect); d_chrome_mcp")
if grep -Fq -- '--autoConnect' <<< "$out" && ! grep -Fq -- '--browserUrl' <<< "$out"; then
    pass "d_chrome_mcp omits --browserUrl when d_devtools_opts sets --autoConnect"
else
    fail "d_chrome_mcp autoConnect" "got: $out"
fi

out=$(run_env "container=; source '$repo/env.rc'; d_select 1; d_devtools_opts=(--channel=canary); d_chrome_mcp")
if grep -Fq -- '--channel=canary' <<< "$out" && ! grep -Fq -- '--browserUrl' <<< "$out"; then
    pass "d_chrome_mcp omits --browserUrl when d_devtools_opts sets --channel=canary"
else
    fail "d_chrome_mcp channel" "got: $out"
fi

# 8. arm64 (aarch64) excludes archlinux
out=$(env -i PATH="$PATH" HOME="$tmp/home" USER=tester d_dotenv=/dev/null bash -c "
    uname() { [ \"\${1:-}\" = -m ] && echo aarch64 || command uname \"\$@\"; }
    export -f uname
    source '$repo/env.rc'
    if d_distro=archlinux d_select 1 2>/dev/null; then echo BAD; else echo OK; fi
")
if [ "$out" = OK ]; then
    pass "aarch64 excludes archlinux"
else
    fail "aarch64 archlinux" "got: $out"
fi

# 9. d_commit commits selected container and clears commit-requested marker
mkdir -p "$tmp/commit/u26-lxqt-6901/.config/vnc-desktop"
printf '2026-11-26T00:00:00Z install htop\n' > "$tmp/commit/u26-lxqt-6901/.config/vnc-desktop/commit-requested"
out=$(run_env "container=; source '$repo/env.rc'; d_dir='$tmp/commit'; d_select 1; d_commit")
if grep -Fq -- '[podman commit --pause=false u26-lxqt-6901 vnc-desktop-ubuntu:lxqt-2604-6901]' <<< "$out" \
   && [ ! -e "$tmp/commit/u26-lxqt-6901/.config/vnc-desktop/commit-requested" ] \
   && grep -Fq 'vnc-desktop-ubuntu:lxqt-2604-6901 (2026-11-26T00:00:00Z install htop)' "$tmp/commit/u26-lxqt-6901/.config/vnc-desktop/commit-done"; then
    pass "d_commit commits to the instance tag, clears commit-requested, writes commit-done"
else
    fail "d_commit default" "got: $out"
fi

out=$(run_env "container=; source '$repo/env.rc'; d_dir='$tmp/commit'; d_select 1; d_commit :lxqt-snap")
if grep -Fq -- 'vnc-desktop-ubuntu:lxqt-snap]' <<< "$out"; then
    pass "d_commit supports :tag shorthand"
else
    fail "d_commit :tag" "got: $out"
fi

# d_run and d_run_cmd start the committed image when it exists, the built one otherwise
ci=vnc-desktop-ubuntu:lxqt-2604-6901
out=$(run_env "VNC_PASSWORD=x STUB_IMAGES='$ci' container=; source '$repo/env.rc'; d_dir='$tmp/commit2'; d_select 1; d_run; d_run_cmd true" 2>&1)
if [ "$(grep -c -- " $ci" <<< "$out")" -ge 2 ] && grep -Fq 'd_run: using committed image' <<< "$out"; then
    pass "d_run/d_run_cmd prefer the instance's committed image"
else
    fail "d_run committed image" "got: $out"
fi
out=$(run_env "VNC_PASSWORD=x STUB_IMAGES='$ci' container=; source '$repo/env.rc'; d_dir='$tmp/commit3'; d_select 1; d_use_commit=0 d_run" 2>&1)
if grep -q -- ' vnc-desktop-ubuntu:lxqt-2604$' <<< "$out" && ! grep -Fq -- "$ci" <<< "$out"; then
    pass "d_use_commit=0 starts the built image"
else
    fail "d_use_commit=0" "got: $out"
fi
out=$(run_env "STUB_IMAGES='$ci' container=; source '$repo/env.rc'; d_dir='$tmp/commit4'; d_select 1; d_uncommit; d_rm -f" 2>&1)
if grep -Fq -- "[podman untag $ci]" <<< "$out" && grep -Fq "removed u26-lxqt-6901 and image $ci" <<< "$out"; then
    pass "d_uncommit and d_rm remove the committed image"
else
    fail "d_uncommit/d_rm" "got: $out"
fi

# 10. container/vnc-pkg argument validation (dry-run mode)
if [ "$(VNC_PKG_DRY_RUN=1 bash "$repo/container/vnc-pkg" upgrade)" = "dry-run: upgrade " ] \
   && [ "$(VNC_PKG_DRY_RUN=1 bash "$repo/container/vnc-pkg" install htop g++ gcc-c++ libc6:amd64)" = "dry-run: install htop g++ gcc-c++ libc6:amd64" ] \
   && [ "$(VNC_PKG_DRY_RUN=1 bash "$repo/container/vnc-pkg" remove htop gcc-c++)" = "dry-run: remove htop gcc-c++" ]; then
    pass "vnc-pkg accepts valid upgrade/install/remove invocations"
else
    fail "vnc-pkg valid args" "unexpected dry-run output"
fi

bad_ok=1
for bad in \
    "upgrade extra" \
    "install" \
    "remove" \
    "install -oAPT::Update::Pre-Invoke::=id" \
    "install /tmp/evil.deb" \
    "install evil.rpm" \
    "install EVIL.RPM" \
    "install evil.deb" \
    "install foo-" \
    "remove foo-" \
    "remove foo+" \
    "install https://example.com/a.rpm" \
    "install foo;id" \
    "shell"; do
    # shellcheck disable=SC2086  # intentional word splitting of test cases
    if VNC_PKG_DRY_RUN=1 bash "$repo/container/vnc-pkg" $bad >/dev/null 2>&1; then
        fail "vnc-pkg reject" "should have rejected: $bad"
        bad_ok=0
    fi
done
[ "$bad_ok" -eq 1 ] && pass "vnc-pkg rejects invalid commands, flags, paths, local package files, action suffixes, and URLs"

# 11. d_pull: pulls from GHCR and retags locally, or tells user a local d_build is required
out=$(run_env "STUB_INSPECT=ed container=; source '$repo/env.rc'; d_target=gnome-agy d_pull" 2>&1)
if grep -Fq '[podman pull ghcr.io/edswarthout/vnc-desktop-ubuntu:gnome-antigravity-2604]' <<< "$out" \
   && grep -Fq '[podman tag ghcr.io/edswarthout/vnc-desktop-ubuntu:gnome-antigravity-2604 localhost/vnc-desktop-ubuntu:gnome-antigravity-2604]' <<< "$out" \
   && grep -Fq "image user is 'ed' (your d_user is 'tester')" <<< "$out"; then
    pass "d_pull pulls from GHCR (accepting gnome-agy), tags locally, and notes differing image user"
else
    fail "d_pull success" "got: $out"
fi

out=$(run_env "container=; source '$repo/env.rc'; d_registry=ghcr.io/fork/ d_target=gnome-claude d_pull" 2>&1)
if grep -Fq '[podman pull ghcr.io/fork/vnc-desktop-ubuntu:gnome-claude-2604]' <<< "$out" \
   && grep -Fq '[podman tag ghcr.io/fork/vnc-desktop-ubuntu:gnome-claude-2604 localhost/vnc-desktop-ubuntu:gnome-claude-2604]' <<< "$out"; then
    pass "d_pull respects d_registry override"
else
    fail "d_pull d_registry" "got: $out"
fi

out=$(run_env "STUB_PULL_FAIL=1 container=; source '$repo/env.rc'; d_target=lxqt d_pull" 2>&1 || true)
if grep -Fq 'a local d_build is required (d_distro=ubuntu d_target=lxqt d_build)' <<< "$out" \
   && ! grep -Fq '[podman tag ' <<< "$out"; then
    pass "d_pull reports local d_build is required when image is unavailable"
else
    fail "d_pull unavailable" "got: $out"
fi

if run_env "container=; source '$repo/env.rc'; d_distro=debian d_target=kde d_pull" >/dev/null 2>&1; then
    fail "d_pull invalid target" "expected debian+kde to fail"
else
    pass "d_pull rejects invalid distro+target"
fi

ngc_pull_ok=1
for d in nvpt nvjax nvcdl; do
    out=$(run_env "STUB_INSPECT=ed container=; source '$repo/env.rc'; d_distro=$d d_target=gnome-agy d_pull" 2>&1)
    if ! grep -Fq "[podman pull ghcr.io/edswarthout/vnc-desktop-${d}:gnome-antigravity-2611]" <<< "$out" \
       || ! grep -Fq "[podman tag ghcr.io/edswarthout/vnc-desktop-${d}:gnome-antigravity-2611 localhost/vnc-desktop-${d}:gnome-antigravity-2611]" <<< "$out"; then
        fail "d_pull NGC $d" "got: $out"
        ngc_pull_ok=0
    fi
done
[ "$ngc_pull_ok" -eq 1 ] && pass "d_pull pulls NGC gnome-antigravity images (nvpt, nvjax, nvcdl) from GHCR and retags locally"

# 12. container/user-files: d_build_user_files, d_user_files=1|PATH, d_user_files_dirs
mkdir -p "$tmp/uf/tree/common/.config/app" "$tmp/uf/tree/ubuntu" "$tmp/uf/flat"
printf 'common-rc\n' > "$tmp/uf/tree/common/.bashrc"
printf 'common-only\n' > "$tmp/uf/tree/common/.config/app/conf"
printf 'ubuntu-rc\n' > "$tmp/uf/tree/ubuntu/.bashrc"
printf 'ubuntu-alias\n' > "$tmp/uf/tree/ubuntu/.bash_aliases"
printf 'flat-rc\n' > "$tmp/uf/flat/.myrc"
tar -C "$tmp/uf/flat" -czf "$tmp/uf/seed.tar.gz" .myrc
printf 'not a tar\n' > "$tmp/uf/bad.txt"

# Layered common/ + <distro>/ packing, determinism, and preserving GHCR image user (ed)
uf_ref=localhost/vnc-desktop-ubuntu:gnome-antigravity-2604
out=$(run_env "STUB_INSPECT=ed STUB_IMAGES='$uf_ref' container=; source '$repo/env.rc'
    podman() {
        if [ \"\${1:-}\" = image ] && [ \"\${2:-}\" = inspect ]; then echo ed; return 0; fi
        if [ \"\${1:-}\" = image ] && [ \"\${2:-}\" = exists ]; then [ \"\${3:-}\" = '$uf_ref' ]; return; fi
        if [ \"\${1:-}\" = build ]; then
            local ctx=\${*: -1}
            cp \"\$ctx/user_files.tar\" '$tmp/uf/out1.tar'
        fi
        echo \"[podman \$*]\"
    }
    d_target=gnome-agy d_build_user_files '$tmp/uf/tree'" 2>&1)
out2=$(run_env "STUB_INSPECT=ed STUB_IMAGES='$uf_ref' container=; source '$repo/env.rc'
    podman() {
        if [ \"\${1:-}\" = image ] && [ \"\${2:-}\" = inspect ]; then echo ed; return 0; fi
        if [ \"\${1:-}\" = image ] && [ \"\${2:-}\" = exists ]; then [ \"\${3:-}\" = '$uf_ref' ]; return; fi
        if [ \"\${1:-}\" = build ]; then
            local ctx=\${*: -1}
            cp \"\$ctx/user_files.tar\" '$tmp/uf/out2.tar'
        fi
        echo \"[podman \$*]\"
    }
    d_target=gnome-agy d_build_user_files '$tmp/uf/tree'" 2>&1)
mkdir -p "$tmp/uf/extracted"
tar -C "$tmp/uf/extracted" -xf "$tmp/uf/out1.tar"
if grep -Fq -- "container/user-files/Containerfile --target user-files --build-arg BASE=$uf_ref --build-arg USERID=ed" <<< "$out" \
   && [ "$(cat "$tmp/uf/extracted/.bashrc")" = "ubuntu-rc" ] \
   && [ "$(cat "$tmp/uf/extracted/.config/app/conf")" = "common-only" ] \
   && [ "$(cat "$tmp/uf/extracted/.bash_aliases")" = "ubuntu-alias" ] \
   && cmp -s "$tmp/uf/out1.tar" "$tmp/uf/out2.tar"; then
    pass "d_build_user_files layers common/ + <distro>/ deterministically and preserves image USER (ed)"
else
    fail "d_build_user_files layered" "out=$out | out2=$out2"
fi

# Flat external dir, tar.gz archive, and per-distro d_user_files_dirs override
uf_deb=localhost/vnc-desktop-debian:gnome-13
out_flat=$(run_env "STUB_INSPECT=tester STUB_IMAGES='$uf_ref' container=; source '$repo/env.rc'; d_target=gnome-agy d_build_user_files '$tmp/uf/flat'" 2>&1)
out_tar=$(run_env "STUB_INSPECT=tester STUB_IMAGES='$uf_ref' container=; source '$repo/env.rc'; d_target=gnome-agy d_build_user_files '$tmp/uf/seed.tar.gz'" 2>&1)
out_map=$(run_env "STUB_INSPECT=tester STUB_IMAGES='$uf_deb' container=; source '$repo/env.rc'; d_user_files_dirs[debian]='$tmp/uf/flat'; d_distro=debian d_target=gnome d_build_user_files" 2>&1)
if grep -Fq -- "packed $tmp/uf/flat" <<< "$out_flat" \
   && grep -Fq -- "source archive $tmp/uf/seed.tar.gz" <<< "$out_tar" \
   && grep -Fq -- "BASE=$uf_deb --build-arg USERID=tester" <<< "$out_map" \
   && grep -Fq -- "packed $tmp/uf/flat" <<< "$out_map"; then
    pass "d_build_user_files supports flat dir, tar.gz archive, and d_user_files_dirs[<distro>]"
else
    fail "d_build_user_files sources" "flat=$out_flat | tar=$out_tar | map=$out_map"
fi

# Error cases: missing image, missing explicit source, unreadable non-tar file
out_noimg=$(run_env "STUB_MISSING=localhost/vnc-desktop-ubuntu:gnome-antigravity-2604 container=; source '$repo/env.rc'; d_target=gnome-agy d_build_user_files '$tmp/uf/flat'" 2>&1 || true)
out_nosrc=$(run_env "STUB_IMAGES='$uf_ref' container=; source '$repo/env.rc'; d_target=gnome-agy d_build_user_files '$tmp/uf/nope'" 2>&1 || true)
out_badtar=$(run_env "STUB_IMAGES='$uf_ref' container=; source '$repo/env.rc'; d_target=gnome-agy d_build_user_files '$tmp/uf/bad.txt'" 2>&1 || true)
if grep -Fq 'not found (run d_pull or d_build first)' <<< "$out_noimg" \
   && grep -Fq 'source not found' <<< "$out_nosrc" \
   && grep -Fq 'not a readable tar archive' <<< "$out_badtar"; then
    pass "d_build_user_files rejects missing image, missing explicit source, and invalid archive"
else
    fail "d_build_user_files errors" "noimg=$out_noimg | nosrc=$out_nosrc | badtar=$out_badtar"
fi

# Auto-hook on d_pull when d_user_files is set (off by default; no double-wrap on re-source)
out_pull_off=$(run_env "STUB_INSPECT=ed STUB_IMAGES='$uf_ref' container=; source '$repo/env.rc'; d_target=gnome-agy d_pull" 2>&1)
out_pull_on=$(run_env "STUB_INSPECT=ed STUB_IMAGES='$uf_ref' container=; source '$repo/env.rc'; source '$repo/env.rc'; d_user_files='$tmp/uf/tree' d_target=gnome-agy d_pull" 2>&1)
uf_pull_lines=$(grep -F '[podman build ' <<< "$out_pull_on" | grep -F 'container/user-files/Containerfile' || true)
if ! grep -Fq 'container/user-files/Containerfile' <<< "$out_pull_off" \
   && [ "$(grep -cF 'container/user-files/Containerfile' <<< "$uf_pull_lines")" -eq 1 ] \
   && grep -Fq -- "BASE=$uf_ref --build-arg USERID=ed" <<< "$uf_pull_lines"; then
    pass "d_pull runs d_build_user_files once when d_user_files is enabled (and not when 0)"
else
    fail "d_pull user_files hook" "off=$out_pull_off | on=$out_pull_on"
fi

# Auto-hook on d_build runs ONLY on the top-level target (not recursive browser/lxqt parents)
uf_oc=localhost/vnc-desktop-ubuntu:lxqt-opencode-2604
out_bld=$(run_env "STUB_INSPECT=tester STUB_IMAGES='$uf_oc' container=; source '$repo/env.rc'; source '$repo/env.rc'; d_dir='$tmp/cache'; d_user_files='$tmp/uf/tree' d_target=lxqt-oc d_build" 2>&1)
uf_bld_lines=$(grep -F '[podman build ' <<< "$out_bld" | grep -F 'container/user-files/Containerfile' || true)
if [ "$(grep -cF 'container/user-files/Containerfile' <<< "$uf_bld_lines")" -eq 1 ] \
   && grep -Fq -- "-t $uf_oc" <<< "$uf_bld_lines" \
   && grep -Fq -- "BASE=$uf_oc" <<< "$uf_bld_lines"; then
    pass "d_build with d_user_files runs user-files layer once on top-level target only (safe on re-source)"
else
    fail "d_build user_files hook" "lines=$uf_bld_lines | all=$out_bld"
fi

# 12b. container/cli-installers: overlay applied after d_pull and top-level d_build (on by
# default, d_cli_installers=0 disables), before the user-files overlay, never on parents
ci_cf=container/cli-installers/Containerfile
out_ci_bld=$(run_env "STUB_INSPECT=tester STUB_IMAGES='$uf_oc' container=; source '$repo/env.rc'; source '$repo/env.rc'; d_dir='$tmp/cache'; d_user_files='$tmp/uf/tree' d_target=lxqt-oc d_build" 2>&1)
ci_bld_builds=$(grep -F '[podman build ' <<< "$out_ci_bld" || true)
ci_line=$(grep -nF "$ci_cf" <<< "$ci_bld_builds" | cut -d: -f1 | paste -sd' ')
uf_line=$(grep -nF 'container/user-files/Containerfile' <<< "$ci_bld_builds" | cut -d: -f1)
oc_line=$(grep -nF -- "-f $repo/container/opencode/Containerfile" <<< "$ci_bld_builds" | cut -d: -f1)
if [ "$(grep -cF "$ci_cf" <<< "$ci_bld_builds")" -eq 1 ] \
   && grep -F "$ci_cf" <<< "$ci_bld_builds" | grep -Fq -- "-t $uf_oc" \
   && grep -F "$ci_cf" <<< "$ci_bld_builds" | grep -Fq -- "--target cli-installers --build-arg BASE=$uf_oc" \
   && [ -n "$oc_line" ] && [ -n "$uf_line" ] && [ "$oc_line" -lt "$ci_line" ] && [ "$ci_line" -lt "$uf_line" ]; then
    pass "d_build runs the cli-installers layer once on the top-level target, after it and before user-files (safe on re-source)"
else
    fail "d_build cli-installers hook" "ci=$ci_line oc=$oc_line uf=$uf_line | all=$out_ci_bld"
fi

out_ci_pull=$(run_env "STUB_INSPECT=ed STUB_IMAGES='$uf_ref' container=; source '$repo/env.rc'; d_target=gnome-agy d_pull" 2>&1)
out_ci_off=$(run_env "STUB_INSPECT=ed STUB_IMAGES='$uf_ref' container=; source '$repo/env.rc'; d_cli_installers=0 d_target=gnome-agy d_pull" 2>&1)
out_ci_noimg=$(run_env "STUB_MISSING=localhost/vnc-desktop-ubuntu:gnome-antigravity-2604 container=; source '$repo/env.rc'; d_target=gnome-agy d_build_cli_installers" 2>&1 || true)
if [ "$(grep -F '[podman build ' <<< "$out_ci_pull" | grep -cF "$ci_cf")" -eq 1 ] \
   && grep -Fq -- "BASE=$uf_ref" <<< "$out_ci_pull" \
   && ! grep -Fq "$ci_cf" <<< "$out_ci_off" \
   && grep -Fq 'not found (run d_pull or d_build first)' <<< "$out_ci_noimg"; then
    pass "d_pull runs the cli-installers layer (not with d_cli_installers=0); missing image refused"
else
    fail "d_pull cli-installers hook" "pull=$out_ci_pull | off=$out_ci_off | noimg=$out_ci_noimg"
fi

# NVIDIA (container/nvidia/env.rc): nvpt, nvjax, and nvcdl build their browser stage from
# container/nvidia/Containerfile on the NGC image, then layer desktops (lxqt, gnome) and
# agent desktops (lxqt-antigravity, gnome-antigravity) via env.rc's standard Layer 2 / 3
# resolution; Dropbear SSH via d_ssh=1, 8g shm, ulimits and (d_gpu=1) the GPU; the ubuntu
# apt cache, mounted once; safe on re-source; other distros' d_run unchanged; unsupported
# targets refused; another NVIDIA distro needs only tables.
mkdir -p "$tmp/nv/apt-cache-ubuntu/archives"
out=$(run_env "VNC_PASSWORD=secret container=; source '$repo/env.rc'; source '$repo/env.rc'; d_dir='$tmp/nv'
    getent() { [ \"\$1 \$2\" = 'group render' ] && echo render:x:991:; }
    d_distro=nvpt; d_select 1; d_build; d_gpu=1 d_ssh=1 d_run; d_distro=ubuntu d_run" 2>&1)
nv_brw=$(grep -F '[podman build ' <<< "$out" | grep -F 'vnc-desktop-nvpt:browser-2611' || true)
nv_lxqt=$(grep -F '[podman build ' <<< "$out" | grep -F 'vnc-desktop-nvpt:lxqt-2611' || true)
nv_run=$(grep -F '[podman run ' <<< "$out" | grep -F 'nvpt2611-lxqt-7601' || true)
u_run=$(grep -F '[podman run ' <<< "$out" | grep -F 'u26-lxqt-6901' || true)
nv_exec=$(grep -F '[podman exec -u root ' <<< "$out" || true)
if grep -Fq -- 'container/nvidia/Containerfile --target nvpt --build-arg BASE=nvcr.io/nvidia/pytorch:26.11-py3 --build-arg DISTRO=ubuntu' <<< "$nv_brw" \
   && grep -Fq -- "$tmp/nv/apt-cache-ubuntu/archives:/var/cache/apt-ubuntu" <<< "$nv_brw" \
   && grep -Fq -- 'container/lxqt/Containerfile --target nvpt --build-arg BASE=localhost/vnc-desktop-nvpt:browser-2611' <<< "$nv_lxqt" \
   && [ "$(grep -o -- ':/var/cache/apt-ubuntu ' <<< "$nv_run" | wc -l)" -eq 1 ] \
   && ! grep -Fq -- 'apt-nvpt' <<< "$out" \
   && grep -Fq -- '--shm-size=8g --ulimit memlock=-1 --ulimit stack=67108864 --device nvidia.com/gpu=all' <<< "$nv_run" \
   && [ "$(grep -o -- '--device nvidia.com/gpu=all' <<< "$nv_run" | wc -l)" -eq 1 ] \
   && grep -Fq -- '-p 8601:2222' <<< "$nv_run" \
   && [ "$(grep -o -- ':2222' <<< "$nv_run" | wc -l)" -eq 1 ] \
   && grep -Fq -- '-p 7601:5901 -p 6781:6080 -p 8601:2222 vnc-desktop-nvpt:lxqt-2611' <<< "$nv_run" \
   && [ -n "$u_run" ] && ! grep -Fq -- 'nvidia.com/gpu' <<< "$u_run" && ! grep -Fq -- '--shm-size=8g' <<< "$u_run" \
   && [ "$(grep -c . <<< "$nv_exec")" -eq 1 ] && grep -Fq -- 'nvpt2611-lxqt-7601 sh -c' <<< "$nv_exec" \
   && grep -q -- ' sh 991]$' <<< "$nv_exec"; then
    pass "nvpt: d_build builds browser then lxqt with ubuntu apt cache, nvpt2611-lxqt-7601 with shm/ulimits/GPU, SSH 8601:2222 and render GID named (safe on re-source), ubuntu d_run unchanged"
else
    fail "nvpt distro" "brw=$nv_brw | lxqt=$nv_lxqt | run=$nv_run | ubuntu=$u_run"
fi

# nvpt gnome-antigravity + nvjax lxqt-antigravity + nvcdl gnome-antigravity (3-stage builds, GPU + SSH)
out=$(run_env "VNC_PASSWORD=secret container=; source '$repo/env.rc'; source '$repo/env.rc'; d_dir='$tmp/nv'
    d_distro=nvpt; d_target=gnome-agy; d_select 1; d_build; d_gpu=1 d_ssh=1 d_run
    d_distro=nvjax; d_target=lxqt-agy; d_select 2; d_build; d_gpu=1 d_ssh=1 d_run
    d_distro=nvcdl; d_target=gnome-agy; d_select 5; d_build; d_gpu=1 d_ssh=1 d_run" 2>&1)
nvpt_g=$(grep -F '[podman build ' <<< "$out" | grep -F 'vnc-desktop-nvpt:gnome-2611' || true)
nvpt_ga=$(grep -F '[podman build ' <<< "$out" | grep -F 'vnc-desktop-nvpt:gnome-antigravity-2611' || true)
nvpt_gar=$(grep -F '[podman run ' <<< "$out" | grep -F 'nvpt2611-gnome-agy-7201' || true)
nvjax_b=$(grep -F '[podman build ' <<< "$out" | grep -F 'vnc-desktop-nvjax:browser-2611' || true)
nvjax_l=$(grep -F '[podman build ' <<< "$out" | grep -F 'vnc-desktop-nvjax:lxqt-2611' || true)
nvjax_la=$(grep -F '[podman build ' <<< "$out" | grep -F 'vnc-desktop-nvjax:lxqt-antigravity-2611' || true)
nvjax_lar=$(grep -F '[podman run ' <<< "$out" | grep -F 'nvjax2611-lxqt-agy-7202' || true)
nvcdl_b=$(grep -F '[podman build ' <<< "$out" | grep -F 'vnc-desktop-nvcdl:browser-2611' || true)
nvcdl_g=$(grep -F '[podman build ' <<< "$out" | grep -F 'vnc-desktop-nvcdl:gnome-2611' || true)
nvcdl_ga=$(grep -F '[podman build ' <<< "$out" | grep -F 'vnc-desktop-nvcdl:gnome-antigravity-2611' || true)
nvcdl_gar=$(grep -F '[podman run ' <<< "$out" | grep -F 'nvcdl2611-gnome-agy-7205' || true)
if grep -Fq -- 'container/gnome/Containerfile --target nvpt --build-arg BASE=localhost/vnc-desktop-nvpt:browser-2611' <<< "$nvpt_g" \
   && grep -Fq -- 'container/antigravity/Containerfile --target nvpt --build-arg BASE=localhost/vnc-desktop-nvpt:gnome-2611' <<< "$nvpt_ga" \
   && grep -Fq -- '--shm-size=8g --ulimit memlock=-1 --ulimit stack=67108864 --device nvidia.com/gpu=all' <<< "$nvpt_gar" \
   && grep -Fq -- '-p 8201:2222' <<< "$nvpt_gar" \
   && grep -Fq -- '-p 7201:5901 -p 6381:6080 -p 8201:2222 vnc-desktop-nvpt:gnome-antigravity-2611' <<< "$nvpt_gar" \
   && grep -Fq -- 'container/nvidia/Containerfile --target nvjax --build-arg BASE=nvcr.io/nvidia/jax:26.11-py3 --build-arg DISTRO=ubuntu' <<< "$nvjax_b" \
   && grep -Fq -- 'container/lxqt/Containerfile --target nvjax --build-arg BASE=localhost/vnc-desktop-nvjax:browser-2611' <<< "$nvjax_l" \
   && grep -Fq -- 'container/antigravity/Containerfile --target nvjax --build-arg BASE=localhost/vnc-desktop-nvjax:lxqt-2611' <<< "$nvjax_la" \
   && grep -Fq -- '-p 8202:2222' <<< "$nvjax_lar" \
   && grep -Fq -- 'container/nvidia/Containerfile --target nvcdl --build-arg BASE=nvcr.io/nvidia/cuda-dl-base:26.11-cuda13.5-devel-ubuntu24.04 --build-arg DISTRO=ubuntu' <<< "$nvcdl_b" \
   && grep -Fq -- 'container/gnome/Containerfile --target nvcdl --build-arg BASE=localhost/vnc-desktop-nvcdl:browser-2611' <<< "$nvcdl_g" \
   && grep -Fq -- 'container/antigravity/Containerfile --target nvcdl --build-arg BASE=localhost/vnc-desktop-nvcdl:gnome-2611' <<< "$nvcdl_ga" \
   && grep -Fq -- '-p 8205:2222' <<< "$nvcdl_gar" \
   && grep -Fq -- '-p 7205:5901 -p 6385:6080 -p 8205:2222 vnc-desktop-nvcdl:gnome-antigravity-2611' <<< "$nvcdl_gar"; then
    pass "nvpt, nvjax, and nvcdl build/run lxqt-antigravity and gnome-antigravity (3-stage browser -> desktop -> antigravity) with GPU, 8g shm, ulimits, and SSH"
else
    fail "nvpt/nvjax/nvcdl agent builds" "nvpt_g=$nvpt_g | nvpt_ga=$nvpt_ga | nvjax_l=$nvjax_l | nvcdl_g=$nvcdl_g | nvcdl_ga=$nvcdl_ga"
fi

# nvjax gnome and nvcdl lxqt ports + SSH (7650+N / 6830+N / 8650+N and 7700+N / 6730+N / 8700+N)
out=$(run_env "VNC_PASSWORD=secret container=; source '$repo/env.rc'; d_dir='$tmp/nv'
    d_distro=nvjax; d_target=gnome; d_select 3; d_gpu=1 d_ssh=1 d_run
    d_distro=nvcdl; d_target=lxqt; d_select 4; d_gpu=1 d_ssh=1 d_run" 2>&1)
nvjax_r=$(grep -F '[podman run ' <<< "$out" | grep -F 'nvjax2611-gnome-7653' || true)
nvcdl_r=$(grep -F '[podman run ' <<< "$out" | grep -F 'nvcdl2611-lxqt-7704' || true)
if grep -Fq -- '-p 8653:2222' <<< "$nvjax_r" \
   && grep -Fq -- '-p 7653:5901 -p 6833:6080 -p 8653:2222 vnc-desktop-nvjax:gnome-2611' <<< "$nvjax_r" \
   && grep -Fq -- '-p 8704:2222' <<< "$nvcdl_r" \
   && grep -Fq -- '-p 7704:5901 -p 6734:6080 -p 8704:2222 vnc-desktop-nvcdl:lxqt-2611' <<< "$nvcdl_r"; then
    pass "nvjax gnome (7653/6833/SSH 8653) and nvcdl lxqt (7704/6734/SSH 8704) ports and SSH match"
else
    fail "nvjax/nvcdl ports" "nvjax=$nvjax_r | nvcdl=$nvcdl_r"
fi

# Stale d_targets_nvpt / d_targets_nvjax from an older shell session are refreshed on re-source
out=$(run_env "container=; d_targets_nvpt=(lxqt); d_targets_nvjax=(lxqt lxqt-antigravity)
    source '$repo/env.rc'
    echo \"nvpt=\${d_targets_nvpt[*]}\"
    echo \"nvjax=\${d_targets_nvjax[*]}\"" 2>&1)
if grep -Fxq -- 'nvpt=browser lxqt gnome lxqt-antigravity gnome-antigravity desktops selkies' <<< "$out" \
   && grep -Fxq -- 'nvjax=browser lxqt gnome lxqt-antigravity gnome-antigravity desktops selkies' <<< "$out"; then
    pass "re-sourcing env.rc refreshes stale d_targets_nvpt and d_targets_nvjax"
else
    fail "stale d_targets refresh" "got: $out"
fi

# Nested d_gpu=auto prints nested CPU-only note (not host systemctl hint)
out=$(run_env "container=podman D_NAME=nvpt2611-lxqt-7604; source '$repo/env.rc'; d_distro=nvpt; d_select 1; _d_run_args" 2>&1)
if grep -Fq -- 'nested instance: CPU only' <<< "$out" \
   && ! grep -Fq -- 'systemctl' <<< "$out"; then
    pass "nested d_gpu=auto prints nested CPU-only note without host systemctl hint"
else
    fail "nested d_gpu=auto message" "got: $out"
fi

if run_env "container=; source '$repo/env.rc'; d_dir='$tmp/nv'; d_distro=nvpt d_target=kde d_build" >/dev/null 2>&1 \
   || run_env "container=; source '$repo/env.rc'; d_dir='$tmp/nv'; d_distro=nvpt d_target=base d_build" >/dev/null 2>&1 \
   || run_env "container=; source '$repo/env.rc'; d_dir='$tmp/nv'; d_distro=nvpt d_target=lxqt-oc d_build" >/dev/null 2>&1 \
   || run_env "container=; source '$repo/env.rc'; d_dir='$tmp/nv'; d_distro=nvcdl d_target=gnome-claude d_build" >/dev/null 2>&1; then
    fail "nvpt/nvjax/nvcdl targets" "expected nvpt kde/base/lxqt-oc and nvcdl gnome-claude to fail"
else
    pass "nvpt, nvjax, and nvcdl refuse unsupported targets (kde, base, lxqt-oc, gnome-claude)"
fi
out=$(run_env "VNC_PASSWORD=secret container=; source '$repo/env.rc'; d_dir='$tmp/nv'
    d_nvidia_distros+=(nvfake); d_bases[nvfake]=nvcr.io/nvidia/fake:26.11-py3; d_versions[nvfake]=2611
    d_images[nvfake]=vnc-desktop-nvfake; d_dirs[nvfake]=nvidia; d_short_distros[nvfake]=nvfake2611
    d_aptcache_names[nvfake]=ubuntu
    d_targets_nvfake=(browser lxqt gnome); d_vnc_ports0[nvfake]=7750; d_novnc_ports0[nvfake]=6880
    d_distro=nvfake; d_target=browser; d_select 2; _d_distro; echo \"stage \$_d_image:\$_d_tag \$_d_cf \$_d_stage \$_d_base \$_d_aptcache\"
    d_gpu=1 _d_run_args; echo \"args \${_d_run_args[*]}\"" 2>&1)
# (the build itself needs a FROM nvidia AS nvfake stage, which d_build checks for)
if grep -Fxq -- "stage vnc-desktop-nvfake:browser-2611 $repo/container/nvidia/Containerfile nvfake nvcr.io/nvidia/fake:26.11-py3 $tmp/nv/apt-cache-ubuntu/archives" <<< "$out" \
   && grep -Fq -- 'nvfake2611-browser-7752' <<< "$out" \
   && grep '^args ' <<< "$out" | grep -Fq -- '--shm-size=8g --ulimit memlock=-1 --ulimit stack=67108864 --device nvidia.com/gpu=all'; then
    pass "another NVIDIA distro needs only table entries (and its stage): image, Containerfile, ports, GPU"
else
    fail "fourth NVIDIA distro" "got: $out"
fi

# 15. Grok agent desktop (container/grok/env.rc): naming, ports, SSH, d_build, and re-source idempotency
out_long=$(run_env "container=; source '$repo/env.rc'; d_dir='$tmp/h'; d_target=gnome-grok d_select 1")
out_short=$(run_env "container=; source '$repo/env.rc'; d_dir='$tmp/h'; d_target=gnome-grk d_select 1")
if [[ $out_long == "u26-gnome-grk-7551 $tmp/h/u26-gnome-grk-7551 ports 7551 6681" ]] && [[ $out_short == "$out_long" ]]; then
    pass "d_select gnome-grok and gnome-grk match (u26-gnome-grk-7551, ports 7551 6681)"
else
    fail "d_select gnome-grok" "long=$out_long | short=$out_short"
fi

out=$(run_env "container=; source '$repo/env.rc'; d_dir='$tmp/cache'; d_target=gnome-grk d_build")
gnome_line=$(grep -F '[podman build ' <<< "$out" | grep -F -- '-t vnc-desktop-ubuntu:gnome-2604' || true)
grok_line=$(grep -F '[podman build ' <<< "$out" | grep -F -- '-t vnc-desktop-ubuntu:gnome-grok-2604' || true)
if [ -n "$gnome_line" ] \
   && grep -Fq -- 'container/grok/Containerfile' <<< "$grok_line" \
   && grep -Fq -- '--target ubuntu' <<< "$grok_line" \
   && grep -Fq -- 'BASE=localhost/vnc-desktop-ubuntu:gnome-2604' <<< "$grok_line" \
   && grep -Fq 'Cursor editor' <<< "$grok_line"; then
    pass "d_build gnome-grk builds gnome first and uses grok/Containerfile stage ubuntu on gnome"
else
    fail "d_build gnome-grk" "gnome=$gnome_line | grok=$grok_line"
fi

mkdir -p "$tmp/rdp/u26-gnome-grk-7551/.config/tigervnc"
echo x > "$tmp/rdp/u26-gnome-grk-7551/.config/tigervnc/passwd"
out=$(run_env "container=; source '$repo/env.rc'; source '$repo/env.rc'
    printf 'agents=%d targets=%d\n' \
        \"\$(printf '%s\n' \"\${d_agents[@]}\" | grep -cx grok)\" \
        \"\$(printf '%s\n' \"\${d_targets_ubuntu[@]}\" | grep -cx gnome-grok)\"
    d_dir='$tmp/rdp'; d_select 1 >/dev/null; d_ssh=1 d_target=gnome-grok d_run" 2>/dev/null)
if grep -Fxq 'agents=1 targets=1' <<< "$out" \
   && grep -F '[podman run ' <<< "$out" | grep -Fq -- '-p 8551:2222' \
   && grep -F '[podman run ' <<< "$out" | grep -Fq -- '-p 7551:5901 -p 6681:6080 -p 8551:2222 vnc-desktop-ubuntu:gnome-grok-2604'; then
    pass "re-sourcing env.rc twice keeps grok idempotent and d_run publishes 7551/6681/SSH 8551"
else
    fail "grok re-source / d_run" "got: $out"
fi

# 16. Shared and custom homes (Wave 1A): d_home_name, d_home_dir, d_info, d_run_new,
# sequential active-container lock (podman ps, cross-level nested, and kernel flock),
# d_rm protection (--rm-home), and Wayland/gnomewl password refresh on X11 homes.
out_sh=$(run_env "container=; source '$repo/env.rc'; d_dir='$tmp/sh'; d_home_name=work d_select 1")
out_sh_deb=$(run_env "container=; source '$repo/env.rc'; d_dir='$tmp/sh'; d_homes0[debian]='$tmp/sh_deb'; d_distro=debian d_target=gnome d_home_name=work d_select 2")
out_sh_nest=$(run_env "container=podman D_NAME=u26-gnome-agy-7201; source '$repo/env.rc'; d_home_name=work d_select 1")
out_dir=$(run_env "container=; source '$repo/env.rc'; d_dir='$tmp/sh'; d_home_name=ignored d_home_dir='$tmp/custom/nest-home/' d_select 3")
if [[ $out_sh == "u26-lxqt-6901 $tmp/sh/home-work ports 6901 6081" ]] \
   && [[ $out_sh_deb == "d13-gnome-6952 $tmp/sh_deb/home-work ports 6952 6132" ]] \
   && [[ $out_sh_nest == "7201-u26-lxqt-6901 /home/tester/Containers/home-work ports 6901 6081" ]] \
   && [[ $out_dir == "u26-lxqt-6903 $tmp/custom/nest-home ports 6903 6083" ]] \
   && ! run_env "container=; source '$repo/env.rc'; d_home_name='../evil' d_select 1" >/dev/null 2>&1 \
   && ! run_env "container=; source '$repo/env.rc'; d_home_name='-bad' d_select 1" >/dev/null 2>&1 \
   && ! run_env "container=; source '$repo/env.rc'; d_home_dir='/' d_select 1" >/dev/null 2>&1; then
    pass "d_home_name and d_home_dir resolve host/nested/d_homes0 paths, d_home_dir wins, invalid names/root rejected"
else
    fail "d_home_name / d_home_dir" "sh=$out_sh | deb=$out_sh_deb | nest=$out_sh_nest | dir=$out_dir"
fi

# d_info tags [shared] and [custom], and d_run_new skips used slot homes while allowing an existing shared home
# (and a shared home whose name happens to end in a port, home-foo-6902, doesn't take that port)
mkdir -p "$tmp/sh_new/home-work" "$tmp/sh_new/u26-lxqt-6901" "$tmp/sh_new/home-foo-6902"
out_new=$(run_env "container=; source '$repo/env.rc'; d_dir='$tmp/sh_new'; d_home_name=work d_run_new")
out_info_sh=$(run_env "VNC_PASSWORD=topsecret container=; source '$repo/env.rc'; d_dir='$tmp/sh_new'; d_home_name=work d_info 2")
out_info_cu=$(run_env "VNC_PASSWORD=topsecret container=; source '$repo/env.rc'; d_dir='$tmp/sh_new'; d_home_dir='$tmp/sh_new/custom1' d_info 2")
if grep -Fxq "u26-lxqt-6902 $tmp/sh_new/home-work ports 6902 6082" <<< "$out_new" \
   && grep -Fq 'd_home_name=work' <<< "$out_info_sh" \
   && grep -Fq "d_home:   $tmp/sh_new/home-work [shared]" <<< "$out_info_sh" \
   && grep -Fq "d_home_dir=$tmp/sh_new/custom1" <<< "$out_info_cu" \
   && grep -Fq "d_home:   $tmp/sh_new/custom1 [custom]" <<< "$out_info_cu" \
   && ! grep -Fq 'topsecret' <<< "$out_info_sh$out_info_cu"; then
    pass "d_run_new picks next free slot even when shared home already exists, and d_info labels [shared]/[custom]"
else
    fail "d_run_new / d_info shared" "new=$out_new | info_sh=$out_info_sh | info_cu=$out_info_cu"
fi

# Sequential active-container lock: refuses another running top-level container, refuses a
# running nested container inside a running parent, refuses an active kernel flock from
# another container, ignores a stale unlocked .home.lock, and allows replacing $d_name itself.
mkdir -p "$tmp/sh_lock/home-work/.config/tigervnc" "$tmp/sh_lock/u26-gnome-agy-7201/Containers/7201-u26-lxqt-6901/.config/tigervnc"
echo x > "$tmp/sh_lock/home-work/.config/tigervnc/passwd"
echo x > "$tmp/sh_lock/u26-gnome-agy-7201/Containers/7201-u26-lxqt-6901/.config/tigervnc/passwd"
out_busy_top=$(run_env "container=; source '$repo/env.rc'; d_dir='$tmp/sh_lock'
    podman() {
        if [ \"\${1:-}\" = ps ]; then printf 'u26-gnome-6902\n'; return 0; fi
        if [ \"\${1:-}\" = container ] && [ \"\${2:-}\" = inspect ]; then
            printf '%s\t/home/tester\n' '$tmp/sh_lock/home-work'; return 0
        fi
        echo \"[podman \$*]\"
    }
    d_select 1 >/dev/null; d_home_name=work d_run" 2>&1 || true)
out_self_ok=$(run_env "container=; source '$repo/env.rc'; d_dir='$tmp/sh_lock'
    podman() {
        if [ \"\${1:-}\" = ps ]; then printf 'u26-lxqt-6901\n'; return 0; fi
        if [ \"\${1:-}\" = container ] && [ \"\${2:-}\" = inspect ]; then
            printf '%s\t/home/tester\n' '$tmp/sh_lock/home-work'; return 0
        fi
        echo \"[podman \$*]\"
    }
    d_select 1 >/dev/null; d_home_name=work d_run" 2>&1)
out_busy_nested=$(run_env "container=; source '$repo/env.rc'; d_dir='$tmp/sh_lock'
    podman() {
        if [ \"\${1:-}\" = ps ]; then printf 'u26-gnome-agy-7201\n'; return 0; fi
        if [ \"\${1:-}\" = container ] && [ \"\${2:-}\" = inspect ]; then
            printf '%s\t/home/tester\n' '$tmp/sh_lock/u26-gnome-agy-7201'; return 0
        fi
        if [ \"\${1:-}\" = exec ] && [ \"\${2:-}\" = u26-gnome-agy-7201 ]; then
            case \"\$*\" in
                *'podman ps'*) printf '7201-u26-lxqt-6901\n' ;;
                *'podman container inspect'*) printf '/home/tester/Containers/7201-u26-lxqt-6901\t/home/tester\n' ;;
            esac
            return 0
        fi
        echo \"[podman \$*]\"
    }
    d_select 5 >/dev/null
    d_home_dir='$tmp/sh_lock/u26-gnome-agy-7201/Containers/7201-u26-lxqt-6901' d_run" 2>&1 || true)
if grep -Fq 'already in use by running container u26-gnome-6902 (stop it first)' <<< "$out_busy_top" \
   && ! grep -Fq '[podman run ' <<< "$out_busy_top" \
   && grep -Fq '[podman run ' <<< "$out_self_ok" \
   && grep -Fq 'already in use by running container 7201-u26-lxqt-6901 (nested in u26-gnome-agy-7201)' <<< "$out_busy_nested" \
   && ! grep -Fq '[podman run ' <<< "$out_busy_nested"; then
    pass "d_run sequential lock blocks concurrent top-level or nested home mounts while allowing self --replace"
else
    fail "d_run sequential podman lock" "top=$out_busy_top | self=$out_self_ok | nested=$out_busy_nested"
fi

if command -v flock >/dev/null; then
    mkdir -p "$tmp/sh_lock/home-work/.config/vnc-desktop"
    lockf="$tmp/sh_lock/home-work/.config/vnc-desktop/.home.lock"
    printf '7201-u26-lxqt-6901\n' > "$lockf"
    out_flock_busy=$(flock "$lockf" bash -c "
        $(declare -f run_env)
        repo='$repo' tmp='$tmp'
        run_env \"container=; source '$repo/env.rc'; d_dir='$tmp/sh_lock'; d_select 1 >/dev/null; d_home_name=work d_run\"
    " 2>&1 || true)
    # Now lockf still exists on disk with 7201-u26-lxqt-6901 in it, but flock has exited (stale file): must NOT block!
    out_flock_stale=$(run_env "container=; source '$repo/env.rc'; d_dir='$tmp/sh_lock'; d_select 1 >/dev/null; d_home_name=work d_run" 2>&1)
    if grep -Fq 'already in use by running container 7201-u26-lxqt-6901' <<< "$out_flock_busy" \
       && ! grep -Fq '[podman run ' <<< "$out_flock_busy" \
       && grep -Fq '[podman run ' <<< "$out_flock_stale"; then
        pass "d_run detects live kernel flock across host/nested boundary and ignores unlocked stale .home.lock"
    else
        fail "d_run flock" "busy=$out_flock_busy | stale=$out_flock_stale"
    fi
fi

# d_rm shared-home safety: keeps shared home by default, --rm-home still keeps it if
# another container mounts it, and --rm-home deletes it when no other container uses it.
mkdir -p "$tmp/sh_rm/home-work"
touch "$tmp/sh_rm/home-work/keepme"
out_rm_keep=$(run_env "container=; source '$repo/env.rc'; d_dir='$tmp/sh_rm'
    podman() {
        case \${1:-} in
            container) [ \"\${2:-}\" = exists ] && [ -z \"\${RM_DONE:-}\" ] ;;
            rm) RM_DONE=1; echo \"[podman \$*]\" ;;
            *) echo \"[podman \$*]\" ;;
        esac
    }
    d_select 1 >/dev/null; d_home_name=work d_rm -f" 2>&1)
out_rm_ref=$(run_env "container=; source '$repo/env.rc'; d_dir='$tmp/sh_rm'
    podman() {
        case \${1:-} in
            container)
                if [ \"\${2:-}\" = exists ]; then [ -z \"\${RM_DONE:-}\" ]; return; fi
                if [ \"\${2:-}\" = inspect ]; then printf '%s\t/home/tester\n' '$tmp/sh_rm/home-work'; return 0; fi ;;
            rm) RM_DONE=1; echo \"[podman \$*]\" ;;
            ps) printf 'u26-gnome-6902\n'; return 0 ;;
            *) echo \"[podman \$*]\" ;;
        esac
    }
    d_select 1 >/dev/null; d_home_name=work d_rm -f --rm-home" 2>&1)
still_there_after_ref=0
[ -f "$tmp/sh_rm/home-work/keepme" ] && still_there_after_ref=1
out_rm_del=$(run_env "container=; source '$repo/env.rc'; d_dir='$tmp/sh_rm'
    podman() {
        case \${1:-} in
            container) [ \"\${2:-}\" = exists ] && [ -z \"\${RM_DONE:-}\" ] ;;
            image) return 1 ;;
            rm) RM_DONE=1; echo \"[podman \$*]\" ;;
            unshare) shift; \"\$@\" ;;
            *) echo \"[podman \$*]\" ;;
        esac
    }
    d_select 1 >/dev/null; d_home_name=work d_rm -f --rm-home" 2>&1)
if grep -Fq "kept home $tmp/sh_rm/home-work; pass --rm-home to delete it" <<< "$out_rm_keep" \
   && grep -Fq 'still used by container u26-gnome-6902; home kept' <<< "$out_rm_ref" \
   && [ "$still_there_after_ref" -eq 1 ] \
   && grep -Fq "removed u26-lxqt-6901 and $tmp/sh_rm/home-work" <<< "$out_rm_del" \
   && [ ! -e "$tmp/sh_rm/home-work" ]; then
    pass "d_rm preserves shared homes by default, refuses --rm-home while another container mounts it, and deletes when unreferenced"
else
    fail "d_rm shared home" "keep=$out_rm_keep | ref=$out_rm_ref (there=$still_there_after_ref) | del=$out_rm_del"
fi

# Password refresh when an X11-initialized home (passwd exists, no passwd.plain or rdp-pass)
# is booted on Wayland (labwc) or gnomewl.
mkdir -p "$tmp/sh_pw/home-work/.config/tigervnc"
echo x > "$tmp/sh_pw/home-work/.config/tigervnc/passwd"
run_env "VNC_PASSWORD=FullLengthSecret container=; source '$repo/env.rc'; d_dir='$tmp/sh_pw'; d_select 1 >/dev/null; d_home_name=work d_target=xfce d_run" >/dev/null
no_init_on_x11=0
[ ! -e "$tmp/sh_pw/home-work/.config/tigervnc/passwd.init" ] && no_init_on_x11=1
run_env "VNC_PASSWORD=FullLengthSecret container=; source '$repo/env.rc'; d_dir='$tmp/sh_pw'; d_select 1 >/dev/null; d_home_name=work d_target=labwc d_run" >/dev/null
pw_labwc=$(cat "$tmp/sh_pw/home-work/.config/tigervnc/passwd.init" 2>/dev/null || true)
rm -f "$tmp/sh_pw/home-work/.config/tigervnc/passwd.init"
run_env "VNC_PASSWORD=FullLengthSecret container=; source '$repo/env.rc'; d_dir='$tmp/sh_pw'; d_select 1 >/dev/null; d_home_name=work d_target=gnomewl d_run" >/dev/null
pw_gnomewl=$(cat "$tmp/sh_pw/home-work/.config/tigervnc/passwd.init" 2>/dev/null || true)
if [ "$no_init_on_x11" -eq 1 ] && [ "$pw_labwc" = FullLengthSecret ] && [ "$pw_gnomewl" = FullLengthSecret ]; then
    pass "_d_vnc_password writes passwd.init when an X11 home switches to labwc (missing passwd.plain) or gnomewl (missing rdp-pass)"
else
    fail "_d_vnc_password shared home refresh" "x11=$no_init_on_x11 | labwc=$pw_labwc | gnomewl=$pw_gnomewl"
fi

# 17. Nested Podman mix-and-match & remote socket (Wave 1B: container/nested-mix/env.rc):
# d_img_list_in (running, stopped container, stopped container whose shared home a running one
# mounts, raw home dir, and dir mounted by running container),
# d_img_pull_from (streaming save|load + :tag retag + pipefail), d_img_push_to (default/explicit
# image + missing image error + nested retag), and d_podman_remote (add/ls/rm over d_ssh=1).
mkdir -p "$tmp/nmix/raw-home" "$tmp/nmix/live-home"
out_nmix_ls=$(run_env "container=; source '$repo/env.rc'; source '$repo/env.rc'; d_dir='$tmp/nmix'
    podman() {
        if [ \"\${1:-}\" = container ] && [ \"\${2:-}\" = exists ]; then
            [[ \"\$3\" == u26-lxqt-6901 || \"\$3\" == stopped-c || \"\$3\" == stopped-shared ]]; return
        fi
        if [ \"\${1:-}\" = inspect ]; then
            [ \"\$4\" = u26-lxqt-6901 ] && echo running || echo exited; return 0
        fi
        if [ \"\${1:-}\" = container ] && [ \"\${2:-}\" = inspect ]; then
            case \"\$4\" in
                *'{{range .Mounts}}'*)
                    if [ \"\$5\" = stopped-c ]; then printf '%s\t/home/tester\n' '$tmp/nmix/stopped-home'
                    elif [ \"\$5\" = u26-lxqt-6901 ] || [ \"\$5\" = stopped-shared ]; then printf '%s\t/home/tester\n' '$tmp/nmix/live-home'; fi ;;
                *'{{.ImageName}}'*) echo localhost/vnc-desktop-ubuntu:lxqt-2604 ;;
            esac
            return 0
        fi
        if [ \"\${1:-}\" = ps ]; then printf 'u26-lxqt-6901\n'; return 0; fi
        echo \"[podman \$*]\"
    }
    d_select 1 >/dev/null
    echo '---RUNNING---'; d_img_list_in --format '{{.Repository}}'
    echo '---STOPPED---'; d_img_list_in stopped-c
    echo '---STOPSHARED---'; d_img_list_in stopped-shared
    echo '---RAWDIR---';  d_img_list_in '$tmp/nmix/raw-home'
    echo '---LIVEDIR---'; d_img_list_in '$tmp/nmix/live-home'" 2>&1)
sec_run=$(sed -n '/---RUNNING---/,/---STOPPED---/p' <<< "$out_nmix_ls")
sec_stp=$(sed -n '/---STOPPED---/,/---STOPSHARED---/p' <<< "$out_nmix_ls")
sec_sts=$(sed -n '/---STOPSHARED---/,/---RAWDIR---/p' <<< "$out_nmix_ls")
sec_raw=$(sed -n '/---RAWDIR---/,/---LIVEDIR---/p' <<< "$out_nmix_ls")
sec_liv=$(sed -n '/---LIVEDIR---/,$p' <<< "$out_nmix_ls")
if grep -Fq '[podman exec u26-lxqt-6901 setpriv --inh-caps=-all --ambient-caps=-all podman images --format {{.Repository}}]' <<< "$sec_run" \
   && grep -Fq "[podman run --rm --security-opt label=disable --security-opt unmask=/proc/* --device /dev/fuse -v $tmp/nmix/stopped-home:/home/tester localhost/vnc-desktop-ubuntu:lxqt-2604 setpriv --inh-caps=-all --ambient-caps=-all podman images]" <<< "$sec_stp" \
   && grep -Fq '[podman exec u26-lxqt-6901 setpriv --inh-caps=-all --ambient-caps=-all podman images]' <<< "$sec_sts" \
   && ! grep -Fq '[podman run' <<< "$sec_sts" \
   && grep -Fq "[podman run --rm --security-opt label=disable --security-opt unmask=/proc/* --device /dev/fuse -v $tmp/nmix/raw-home:/home/tester vnc-desktop-ubuntu:lxqt-2604 setpriv --inh-caps=-all --ambient-caps=-all podman images]" <<< "$sec_raw" \
   && grep -Fq '[podman exec u26-lxqt-6901 setpriv --inh-caps=-all --ambient-caps=-all podman images]' <<< "$sec_liv"; then
    pass "d_img_list_in targets running containers (exec), stopped containers (run --rm, or exec where a running one shares the home), raw dirs, and live-mounted dirs (exec)"
else
    fail "d_img_list_in" "got: $out_nmix_ls"
fi

# d_img_pull_from & d_img_push_to streaming + :tag retag + pipefail
out_pull=$(run_env "container=; source '$repo/env.rc'
    podman() {
        if [ \"\${1:-}\" = container ] && [ \"\${2:-}\" = exists ]; then [ \"\$3\" = u26-gnome-agy-7201 ]; return; fi
        if [ \"\${1:-}\" = inspect ]; then echo running; return 0; fi
        if [ \"\${1:-}\" = exec ]; then
            [ -z \"\${FAIL_SAVE:-}\" ] || return 1
            printf 'OCI-STREAM:%s' \"\${*: -1}\"
            return 0
        fi
        if [ \"\${1:-}\" = load ]; then
            data=\$(cat)
            printf 'Loaded image: localhost/%s (from %s)\n' 'vnc-desktop-ubuntu:lxqt-2604-6901' \"\$data\"
            return 0
        fi
        echo \"[podman \$*]\"
    }
    d_img_pull_from u26-gnome-agy-7201 :lxqt-2604-6901 :lxqt-2604-6905
    if FAIL_SAVE=1 d_img_pull_from u26-gnome-agy-7201 :lxqt-2604-6901 2>/dev/null; then echo BAD_PIPE; else echo PIPEFAIL_OK; fi" 2>&1)
if grep -Fq 'from OCI-STREAM:vnc-desktop-ubuntu:lxqt-2604-6901)' <<< "$out_pull" \
   && grep -Fq '[podman tag localhost/vnc-desktop-ubuntu:lxqt-2604-6901 (from OCI-STREAM:vnc-desktop-ubuntu:lxqt-2604-6901) vnc-desktop-ubuntu:lxqt-2604-6905]' <<< "$out_pull" \
   && grep -Fxq 'PIPEFAIL_OK' <<< "$out_pull"; then
    pass "d_img_pull_from streams OCI archive over podman exec, retags :tag shorthand, and propagates save errors"
else
    fail "d_img_pull_from" "got: $out_pull"
fi

out_push=$(run_env "STUB_IMAGES='localhost/vnc-desktop-ubuntu:lxqt-2604' container=; source '$repo/env.rc'
    podman() {
        if [ \"\${1:-}\" = image ] && [ \"\${2:-}\" = exists ]; then [[ \" \${STUB_IMAGES:-} \" == *\" \${3:-} \"* ]]; return; fi
        if [ \"\${1:-}\" = container ] && [ \"\${2:-}\" = exists ]; then [ \"\$3\" = u26-lxqt-6901 ]; return; fi
        if [ \"\${1:-}\" = inspect ]; then echo running; return 0; fi
        if [ \"\${1:-}\" = save ]; then printf 'HOST-OCI:%s' \"\${*: -1}\"; return 0; fi
        if [ \"\${1:-}\" = exec ]; then
            if [ \"\${*: -1}\" = load ]; then
                data=\$(cat)
                echo \"[exec-load \$* data=\$data]\"
                echo 'Loaded image: localhost/vnc-desktop-ubuntu:lxqt-2604'
            else
                echo \"[exec-cmd \$*]\"
            fi
            return 0
        fi
        echo \"[podman \$*]\"
    }
    d_select 1 >/dev/null
    d_img_push_to @ '' :lxqt-seeded
    if d_img_push_to @ no-such-img:1 2>/dev/null; then echo BAD_MISSING; else echo MISSING_REJECTED; fi" 2>&1)
if grep -Fq '[exec-load exec -i u26-lxqt-6901 setpriv --inh-caps=-all --ambient-caps=-all podman load data=HOST-OCI:localhost/vnc-desktop-ubuntu:lxqt-2604]' <<< "$out_push" \
   && grep -Fq '[exec-cmd exec u26-lxqt-6901 setpriv --inh-caps=-all --ambient-caps=-all podman tag localhost/vnc-desktop-ubuntu:lxqt-2604 vnc-desktop-ubuntu:lxqt-seeded]' <<< "$out_push" \
   && grep -Fxq 'MISSING_REJECTED' <<< "$out_push"; then
    pass "d_img_push_to streams localhost/<image>:<tag> via exec -i load, supports nested retag, and rejects missing host images"
else
    fail "d_img_push_to" "got: $out_push"
fi

# d_podman_remote: starts vnc-podman-sock via d_exec, replaces existing connection, registers ssh:// URI, supports ls and rm, refuses unpublished SSH
out_rem=$(run_env "container=; source '$repo/env.rc'
    mkdir -p ~/.ssh
    rm -f ~/.ssh/config
    cp '$tmp/enroll' ~/.ssh/id_ed25519
    cp '$tmp/enroll.pub' ~/.ssh/id_ed25519.pub
    podman() {
        if [ \"\${1:-}\" = port ]; then
            [ -n \"\${STUB_PORT:-}\" ] && echo \"127.0.0.1:\$STUB_PORT\"
            return 0
        fi
        if [ \"\${1:-}\" = exec ] && [[ \"\$*\" == *vnc-podman-sock* ]]; then
            echo 'unix:///tmp/runtime-1001/podman/podman.sock'
            return 0
        fi
        if [ \"\${1:-}\" = system ] && [ \"\${2:-}\" = connection ] && [ \"\${3:-}\" = list ] && [ \"\${4:-}\" = --format ]; then
            echo 'u26-lxqt-6902'
            return 0
        fi
        echo \"[podman \$*]\"
    }
    d_select 2 >/dev/null
    STUB_PORT=7902 d_podman_remote
    d_podman_remote ls
    d_podman_remote rm
    if d_podman_remote 2>/dev/null; then echo BAD_NOSSH; else echo NOSSH_OK; fi" 2>&1)
if grep -Fq "[podman system connection remove u26-lxqt-6902]" <<< "$out_rem" \
   && grep -Fq "[podman system connection add --identity $tmp/home/.ssh/id_ed25519 u26-lxqt-6902 ssh://tester@127.0.0.1:7902/tmp/runtime-1001/podman/podman.sock]" <<< "$out_rem" \
   && grep -Fq '[podman system connection list]' <<< "$out_rem" \
   && grep -Fxq 'NOSSH_OK' <<< "$out_rem"; then
    pass "d_podman_remote starts vnc-podman-sock, registers ssh:// podman connection (idempotent), supports ls/rm, and requires d_ssh=1"
else
    fail "d_podman_remote" "got: $out_rem"
fi

# 18. Transport-only client hotkey & viewer options (Wave 1C):
# - d_vnc: host keeps defaults; nested adds -ShortcutModifiers=Ctrl,Shift,Alt on TigerVNC 1.16+
#   (or -MenuKey=F9 on <=1.15) unless overridden in d_vnc_opts (X11 & Wayland)
# - d_novnc: d_novnc_params appends query string and rejects password=
# - d_rdp: includes +grab-keyboard and honors d_rdp_opts=()
mkdir -p "$tmp/hk/u26-xfce-6901/.config/tigervnc" "$tmp/hk/Containers/7201-u26-xfce-6901/.config/tigervnc" "$tmp/hk/Containers/7201-u26-labwc-6901/.config/tigervnc" "$tmp/hk/u26-gnomewl-6901/.config/vnc-desktop"
echo x > "$tmp/hk/u26-xfce-6901/.config/tigervnc/passwd"
echo x > "$tmp/hk/Containers/7201-u26-xfce-6901/.config/tigervnc/passwd"
printf 'WaylandPass' > "$tmp/hk/Containers/7201-u26-labwc-6901/.config/tigervnc/passwd.plain"
printf 'RdpPass' > "$tmp/hk/u26-gnomewl-6901/.config/vnc-desktop/rdp-pass"
# shellcheck disable=SC2016  # function bodies expand inside the subshell
stub_v16='vncviewer() { [ "${1:-}" = --help ] && { echo "  -ShortcutModifiers=..."; return; }; echo "[vncviewer $*]"; }'
# shellcheck disable=SC2016
stub_v15='vncviewer() { [ "${1:-}" = --help ] && { echo "  -MenuKey=..."; return; }; echo "[vncviewer $*]"; }'
out_vnc_host=$(run_env "container=; source '$repo/env.rc'; d_dir='$tmp/hk'; d_target=xfce; d_select 1 >/dev/null
    $stub_v16; d_vnc_opts=(-FullScreen=1); d_vnc")
out_vnc_nest16=$(run_env "container=podman D_NAME=u26-gnome-agy-7201; source '$repo/env.rc'; d_dir='$tmp/hk/Containers'; d_target=xfce; d_select 1 >/dev/null
    $stub_v16; d_vnc")
out_vnc_nest16_wl=$(run_env "container=podman D_NAME=u26-gnome-agy-7201; source '$repo/env.rc'; d_dir='$tmp/hk/Containers'; d_target=labwc; d_select 1 >/dev/null
    $stub_v16; d_vnc")
out_vnc_ov16=$(run_env "container=podman D_NAME=u26-gnome-agy-7201; source '$repo/env.rc'; d_dir='$tmp/hk/Containers'; d_target=xfce; d_select 1 >/dev/null
    $stub_v16; d_vnc_opts=(-ShortcutModifiers=Super,Alt); d_vnc")
out_vnc_nest15=$(run_env "container=podman D_NAME=u26-gnome-agy-7201; source '$repo/env.rc'; d_dir='$tmp/hk/Containers'; d_target=xfce; d_select 1 >/dev/null
    $stub_v15; d_vnc")
out_vnc_nest15_wl=$(run_env "container=podman D_NAME=u26-gnome-agy-7201; source '$repo/env.rc'; d_dir='$tmp/hk/Containers'; d_target=labwc; d_select 1 >/dev/null
    $stub_v15; d_vnc")
out_vnc_ov15=$(run_env "container=podman D_NAME=u26-gnome-agy-7201; source '$repo/env.rc'; d_dir='$tmp/hk/Containers'; d_target=xfce; d_select 1 >/dev/null
    $stub_v15; d_vnc_opts=(-MenuKey=F10); d_vnc")
if grep -Fq -- '[vncviewer :6901 -Shared=1 -passwd ' <<< "$out_vnc_host" \
   && grep -Fq -- ' -FullScreen=1]' <<< "$out_vnc_host" \
   && ! grep -Fq -- '-ShortcutModifiers=' <<< "$out_vnc_host" \
   && ! grep -Fq -- '-MenuKey=' <<< "$out_vnc_host" \
   && grep -Fq -- ' -ShortcutModifiers=Ctrl,Shift,Alt]' <<< "$out_vnc_nest16" \
   && ! grep -Fq -- '-MenuKey=' <<< "$out_vnc_nest16" \
   && grep -Fq -- '[vncviewer :6901 -Shared=1 -ShortcutModifiers=Ctrl,Shift,Alt]' <<< "$out_vnc_nest16_wl" \
   && grep -Fq -- ' -ShortcutModifiers=Super,Alt]' <<< "$out_vnc_ov16" \
   && ! grep -Fq -- '-ShortcutModifiers=Ctrl,Shift,Alt' <<< "$out_vnc_ov16" \
   && grep -Fq -- ' -MenuKey=F9]' <<< "$out_vnc_nest15" \
   && grep -Fq -- '[vncviewer :6901 -Shared=1 -MenuKey=F9]' <<< "$out_vnc_nest15_wl" \
   && grep -Fq -- ' -MenuKey=F10]' <<< "$out_vnc_ov15" \
   && ! grep -Fq -- '-MenuKey=F9' <<< "$out_vnc_ov15"; then
    pass "d_vnc passes d_vnc_opts, adds -ShortcutModifiers=Ctrl,Shift,Alt (1.16+) or -MenuKey=F9 (<=1.15) nested, and yields to overrides"
else
    fail "d_vnc hotkeys" "host=$out_vnc_host | n16=$out_vnc_nest16 | wl16=$out_vnc_nest16_wl | ov16=$out_vnc_ov16 | n15=$out_vnc_nest15 | wl15=$out_vnc_nest15_wl | ov15=$out_vnc_ov15"
fi

out_novnc_q=$(run_env "container=; source '$repo/env.rc'; d_dir='$tmp/hk'; d_target=xfce; d_select 1 >/dev/null
    hostname() { echo hosty; }; xdg-open() { echo \"[xdg-open \$*]\"; }
    d_novnc_params='resize=remote&autoconnect=true' d_novnc")
out_novnc_bad=$(run_env "container=; source '$repo/env.rc'; d_dir='$tmp/hk'; d_target=xfce; d_select 1 >/dev/null
    xdg-open() { echo \"[xdg-open \$*]\"; }
    d_novnc_params='autoconnect=true&PASSWORD=leak' d_novnc" 2>&1 || true)
out_rdp_hk=$(run_env "container=; source '$repo/env.rc'; d_dir='$tmp/hk'; d_target=gnomewl; d_select 1 >/dev/null
    xfreerdp3() { sed 's/^/stdin: /'; }
    d_rdp_opts=('/kbd:layout:0x00000409'); d_rdp")
if grep -Fxq 'http://127.0.0.1:6081/vnc.html?resize=remote&autoconnect=true' <<< "$out_novnc_q" \
   && grep -Fxq 'd_novnc: from another machine: https://hosty:6081/vnc.html?resize=remote&autoconnect=true' <<< "$out_novnc_q" \
   && grep -Fq 'must not contain password=' <<< "$out_novnc_bad" \
   && ! grep -Fq '[xdg-open' <<< "$out_novnc_bad" \
   && grep -Fxq 'stdin: +grab-keyboard' <<< "$out_rdp_hk" \
   && grep -Fxq 'stdin: /kbd:layout:0x00000409' <<< "$out_rdp_hk"; then
    pass "d_novnc supports d_novnc_params while refusing password=, and d_rdp forwards +grab-keyboard and d_rdp_opts"
else
    fail "d_novnc / d_rdp hotkeys" "novnc=$out_novnc_q | bad=$out_novnc_bad | rdp=$out_rdp_hk"
fi

# 19. Unified multi-desktop target (Wave 3A: container/desktops/env.rc)
mkdir -p "$tmp/de_u26/apt-cache-ubuntu/archives" "$tmp/de_nv/apt-cache-ubuntu/archives"
out_de_u26=$(run_env "container=; source '$repo/env.rc'; source '$repo/env.rc'; d_dir='$tmp/de_u26'
    d_target=desktops d_select 1
    printf 'cnt_u=%s cnt_nv=%s\n' \"\$(printf '%s\n' \"\${d_targets_ubuntu[@]}\" | grep -cx desktops)\" \"\$(printf '%s\n' \"\${d_targets_nvpt[@]}\" | grep -cx desktops)\"
    d_target=desktops d_build
    echo '---RUN_DEF---'
    VNC_PASSWORD=secret d_target=desktops d_run
    echo '---RUN_LXQT---'
    VNC_PASSWORD=secret d_target=desktops d_desktop=lxqt d_run
    echo '---RUN_BAD---'
    VNC_PASSWORD=secret d_target=desktops d_desktop='bad space' d_run 2>&1 || true")
out_de_nv=$(run_env "container=; source '$repo/env.rc'; d_dir='$tmp/de_nv'
    d_distro=nvpt d_target=desktops d_select 1
    d_distro=nvpt d_target=desktops d_build")
sec_def=$(sed -n '/---RUN_DEF---/,/---RUN_LXQT---/p' <<< "$out_de_u26")
sec_lxqt=$(sed -n '/---RUN_LXQT---/,/---RUN_BAD---/p' <<< "$out_de_u26")
sec_bad=$(sed -n '/---RUN_BAD---/,$p' <<< "$out_de_u26")
lxqt_env_cnt=$(grep -o -- '-e VNC_DESKTOP=lxqt' <<< "$sec_lxqt" | wc -l)
if grep -Fq 'u26-desktops-6901' <<< "$out_de_u26" \
   && grep -Fq 'cnt_u=1 cnt_nv=1' <<< "$out_de_u26" \
   && grep -Fq -- "-f $repo/container/desktops/Containerfile" <<< "$out_de_u26" \
   && grep -Fq -- '--target ubuntu' <<< "$out_de_u26" \
   && grep -Fq -- 'BASE=localhost/vnc-desktop-ubuntu:browser-2604' <<< "$out_de_u26" \
   && ! grep -Fq 'VNC_DESKTOP=' <<< "$sec_def" \
   && [ "$lxqt_env_cnt" -eq 2 ] \
   && grep -Fq "invalid d_desktop 'bad space'" <<< "$sec_bad" \
   && ! grep -Fq '[podman run' <<< "$sec_bad" \
   && grep -Fq 'nvpt2611-desktops-7601' <<< "$out_de_nv" \
   && grep -Fq -- '--target nvpt' <<< "$out_de_nv" \
   && grep -Fq -- 'BASE=localhost/vnc-desktop-nvpt:browser-2611' <<< "$out_de_nv"; then
    pass "d_target=desktops builds on ubuntu/nvpt, passes VNC_DESKTOP once on d_desktop=<de>, rejects invalid names, and is idempotent on re-source"
else
    fail "d_target=desktops" "u26=$out_de_u26 | nv=$out_de_nv | lxqt_cnt=$lxqt_env_cnt"
fi

# Pods (container/pod): d_pod=NAME d_run creates the pod with every published port (VNC,
# noVNC, SSH via d_ssh=1, d_pod_ports on d_bind) and the run's /dev/shm size, then runs the
# desktop in it with no -p of its own; an existing pod must publish the instance's ports
# and hold no other desktop; d_pod unset leaves the podman run line unchanged.
# shellcheck disable=SC2016  # expands in run_env's bash
pod_stub='podman() {
    case "$1 ${2:-}" in
        "pod exists") [ -n "${STUB_POD:-}" ]; return ;;
        "pod inspect") echo "${STUB_POD_PORTS:-}"; return 0 ;;
        "pod rm") STUB_POD=; return 0 ;;
        "container inspect") [[ " ${STUB_DESKTOPS:-} " == *" ${!#} "* ]] && echo D_NAME=x; return 0 ;;
        "ps -a") printf "%s\n" ${STUB_MEMBERS:-}; return 0 ;;
        "container exists") return 1 ;;
        "image exists") [ "${3##*-}" = 2604 ]; return ;;   # built, not committed
    esac
    echo "[podman $*]"
}'
mkdir -p "$tmp/pod/u26-lxqt-6901/.config/tigervnc"; echo x > "$tmp/pod/u26-lxqt-6901/.config/tigervnc/passwd"
pod_run() { run_env "container=; source '$repo/env.rc'; source '$repo/env.rc'; $pod_stub; d_dir='$tmp/pod'; d_select 1 >/dev/null; $1" 2>&1 || true; }
p_new=$(pod_run "d_pod_ports=(8080 3000:8080 10.0.0.1:9000:9000); d_ssh=1 d_bind=127.0.0.1 d_pod=wp d_run")
p_plain=$(pod_run "d_ssh=1 d_run")
p_ok=$(pod_run "export STUB_POD=1 STUB_POD_PORTS='6901 6081 7901 3000' STUB_MEMBERS='wp-infra open-webui'; d_ssh=1 d_pod=wp d_run")
p_miss=$(pod_run "export STUB_POD=1 STUB_POD_PORTS='6901 6081'; d_ssh=1 d_pod=wp d_run")
p_two=$(pod_run "export STUB_POD=1 STUB_POD_PORTS='6901 6081' STUB_MEMBERS='u26-gnome-6901' STUB_DESKTOPS='u26-gnome-6901'; d_pod=wp d_run")
p_bad=$(pod_run "d_pod='a b' d_run")
p_cr=$(pod_run "d_pod=wp d_pod_create")
p_cr_fresh=$(pod_run "d_dir='$tmp/pod_fresh'; d_select 1 >/dev/null; d_pod=wp d_pod_create && echo rc=0 || echo rc=\$?")
p_cr_miss=$(pod_run "export STUB_POD=1 STUB_POD_PORTS='6901 6081'; d_ssh=1 d_pod=wp d_pod_create && echo rc=0 || echo rc=\$?")
p_cr_ok=$(pod_run "export STUB_POD=1 STUB_POD_PORTS='6901 6081 7901'; d_ssh=1 d_pod=wp d_pod_create && echo rc=0 || echo rc=\$?")
p_rm_pipe=$(pod_run "export STUB_POD=1 STUB_MEMBERS='wp-infra'; printf 'y\n' | d_pod_rm wp && echo rc=0 || echo rc=\$?")
# shellcheck disable=SC2016  # $repo expands in the outer test_env.sh; pty captures read -p
p_rm_empty=$(pod_run "export -f podman; export STUB_POD=1 STUB_MEMBERS='wp-infra'; python3 -c \"import os, pty
pid, fd = pty.fork()
if pid == 0:
    os.execvp('bash', ['bash', '-c', 'set -euo pipefail; source $repo/env.rc; d_pod_rm wp'])
os.write(fd, b'y\\\\n')
out = b''
while True:
    try:
        d = os.read(fd, 4096)
        if not d: break
        out += d
    except OSError:
        break
_, st = os.waitpid(pid, 0)
os.write(1, out)
print('rc=' + str(os.waitstatus_to_exitcode(st)))\"")
p_info=$(pod_run "d_pod=wp d_info")
run_new=$(grep -F '[podman run ' <<< "$p_new" || true)
if grep -Fq -- 'podman pod create --name wp --share net --userns=keep-id --shm-size=2g -p 127.0.0.1:6901:5901 -p 127.0.0.1:6081:6080 -p 127.0.0.1:7901:2222 -p 127.0.0.1::8080 -p 127.0.0.1:3000:8080 -p 10.0.0.1:9000:9000' <<< "$p_new" \
   && grep -Fq -- '-e VNC_PODMAN_SOCK=1 --replace --name u26-lxqt-6901' <<< "$run_new" \
   && grep -Fq -- '--pod wp vnc-desktop-ubuntu:lxqt-2604' <<< "$run_new" \
   && ! grep -q -- ' -p ' <<< "$run_new" \
   && grep -Fq -- '-e VNC_PODMAN_SOCK=1 --replace --name u26-lxqt-6901' <<< "$p_plain" \
   && grep -Fq -- '-p 6901:5901 -p 6081:6080 -p 7901:2222 vnc-desktop-ubuntu:lxqt-2604' <<< "$p_plain" \
   && ! grep -q -- '--pod' <<< "$p_plain" \
   && ! grep -Fq 'pod create' <<< "$p_ok" && grep -Fq -- '--pod wp ' <<< "$p_ok" \
   && grep -Fq "doesn't publish port(s) 7901" <<< "$p_miss" && ! grep -Fq '[podman run' <<< "$p_miss" \
   && grep -Fq 'already has desktop u26-gnome-6901' <<< "$p_two" && ! grep -Fq '[podman run' <<< "$p_two" \
   && grep -Fq "invalid pod name 'a b'" <<< "$p_bad" && ! grep -Fq '[podman' <<< "$p_bad" \
   && grep -Fq 'podman pod create --name wp' <<< "$p_cr" && ! grep -Fq '[podman run' <<< "$p_cr" \
   && grep -Fq 'podman pod create --name wp' <<< "$p_cr_fresh" && grep -Fq 'rc=0' <<< "$p_cr_fresh" && [ ! -e "$tmp/pod_fresh/u26-lxqt-6901" ] \
   && grep -Fq "doesn't publish port(s) 7901" <<< "$p_cr_miss" && grep -Fq 'rc=1' <<< "$p_cr_miss" \
   && grep -Fq 'pod wp already exists' <<< "$p_cr_ok" && grep -Fq 'rc=0' <<< "$p_cr_ok" \
   && grep -Fq 'removed pod wp' <<< "$p_rm_pipe" && grep -Fq 'rc=0' <<< "$p_rm_pipe" \
   && grep -Fq '(none; homes kept)' <<< "$p_rm_empty" && grep -Fq 'removed pod wp' <<< "$p_rm_empty" && grep -Fq 'rc=0' <<< "$p_rm_empty" \
   && grep -Fq 'pod:      wp (not created)' <<< "$p_info"; then
    pass "d_pod: d_run creates the pod with all ports (SSH, d_pod_ports, d_bind) and shm, joins it without -p; checks an existing pod's ports and desktops; d_pod_create; d_pod_rm; d_info"
else
    fail "d_pod" "new=$p_new | plain=$p_plain | ok=$p_ok | miss=$p_miss | two=$p_two | bad=$p_bad | cr=$p_cr | cr_fresh=$p_cr_fresh | cr_miss=$p_cr_miss | cr_ok=$p_cr_ok | rm_pipe=$p_rm_pipe | rm_empty=$p_rm_empty | info=$p_info"
fi

# d_podrun_opts: passed verbatim to `podman pod create` when d_pod is set (omitting default
# --userns=keep-id if d_podrun_opts provides --userns) or to `podman run` standalone (and
# omitted from d_run_cmd); existing pods also verify -p ports from d_podrun_opts.
p_pr_new=$(pod_run "d_podrun_opts=('--network=pasta:-T,5201,--map-gw' -p 9888:8888); d_pod=wp d_run")
p_pr_userns=$(pod_run "d_podrun_opts=('--userns=keep-id:uid=1001,gid=1001'); d_pod=wp d_run")
p_pr_ok=$(pod_run "export STUB_POD=1 STUB_POD_PORTS='6901 6081 9888'; d_podrun_opts=('--network=pasta:-T,5201,--map-gw' -p 9888:8888); d_pod=wp d_run")
p_pr_miss=$(pod_run "export STUB_POD=1 STUB_POD_PORTS='6901 6081'; d_podrun_opts=(-p 9888:8888); d_pod=wp d_run")
p_pr_plain=$(pod_run "d_podrun_opts=('--network=pasta:-T,5201,--map-gw' -p 9888:8888); d_run")
p_pr_cmd=$(pod_run "d_podrun_opts=('--network=pasta:-T,5201,--map-gw' -p 9888:8888); d_run_cmd true")
p_pr_info=$(pod_run "d_podrun_opts=('--network=pasta:-T,5201,--map-gw'); d_info")
run_pr_new=$(grep -F '[podman run ' <<< "$p_pr_new" || true)
run_pr_ok=$(grep -F '[podman run ' <<< "$p_pr_ok" || true)
if grep -Fq -- 'podman pod create --name wp --share net --userns=keep-id --shm-size=2g -p 6901:5901 -p 6081:6080 --network=pasta:-T,5201,--map-gw -p 9888:8888' <<< "$p_pr_new" \
   && ! grep -Eq -- '--network|9888' <<< "$run_pr_new" && grep -Fq -- '--pod wp ' <<< "$run_pr_new" \
   && grep -Fq -- 'podman pod create --name wp --share net --shm-size=2g -p 6901:5901 -p 6081:6080 --userns=keep-id:uid=1001,gid=1001' <<< "$p_pr_userns" \
   && [ "$(grep -o -- '--userns=' <<< "$p_pr_userns" | wc -l)" -eq 1 ] \
   && ! grep -Fq 'pod create' <<< "$p_pr_ok" && ! grep -Eq -- '--network|9888' <<< "$run_pr_ok" && grep -Fq -- '--pod wp ' <<< "$run_pr_ok" \
   && grep -Fq "doesn't publish port(s) 9888" <<< "$p_pr_miss" && ! grep -Fq '[podman run' <<< "$p_pr_miss" \
   && grep -Fq -- '-p 6901:5901 -p 6081:6080 --network=pasta:-T,5201,--map-gw -p 9888:8888 vnc-desktop-ubuntu:lxqt-2604' <<< "$p_pr_plain" \
   && ! grep -Eq -- '--network|9888' <<< "$p_pr_cmd" \
   && grep -Fq -- 'd_podrun_opts=(--network=pasta:-T,5201,--map-gw)' <<< "$p_pr_info"; then
    pass "d_podrun_opts goes to pod create with d_pod (or podman run standalone), skips d_run_cmd, handles --userns, and checks existing pod ports"
else
    fail "d_podrun_opts" "new=$p_pr_new | userns=$p_pr_userns | ok=$p_pr_ok | miss=$p_pr_miss | plain=$p_pr_plain | cmd=$p_pr_cmd | info=$p_pr_info"
fi

# d_run_opts with pod-conflicting flags: refused fail-fast with d_pod (never silently rewritten)
bad_opt_ok=1
for bad_case in \
    "d_run_opts+=('--network=pasta:-T,5201,--map-gw')" \
    "d_run_opts+=(--net host)" \
    "d_run_opts+=(-p 9888:8888)" \
    "d_run_opts+=(--dns=1.1.1.1)" \
    "d_run_opts+=(--add-host=foo:127.0.0.1)" \
    "d_run_opts+=('--userns=keep-id:uid=1001,gid=1001')" \
    "d_pod_share=net,ipc; d_run_opts+=(--ipc=host)"; do
    out_bad_opt=$(pod_run "$bad_case; d_pod=wp d_run")
    if ! grep -Fq 'conflicts with --pod wp; move pod/network options to d_podrun_opts' <<< "$out_bad_opt" \
       || grep -Fq '[podman ' <<< "$out_bad_opt"; then
        fail "d_pod reject d_run_opts ($bad_case)" "got: $out_bad_opt"
        bad_opt_ok=0
    fi
done
# --ipc is allowed in d_run_opts when ipc is not shared (default d_pod_share=net)
p_ipc_ok=$(pod_run "d_run_opts+=(--ipc=private); d_pod=wp d_run")
if [ "$bad_opt_ok" -eq 1 ] && grep -Fq -- '--ipc=private' <<< "$p_ipc_ok" && grep -Fq -- '--pod wp ' <<< "$p_ipc_ok"; then
    pass "d_pod refuses pod-conflicting flags in d_run_opts fail-fast and points to d_podrun_opts"
else
    fail "d_pod ipc/reject" "bad_opt_ok=$bad_opt_ok | ipc=$p_ipc_ok"
fi

# d_select N in .env (d_dotenv): selects N before the full d_select exists, quietly; a bad
# N is refused there; afterwards the full d_select works (and env.rc re-sources cleanly)
# shellcheck disable=SC2016  # $N expands when .env is sourced
printf 'd_target=desktops\nN=5\nd_select $N\n' > "$tmp/sel.env"
printf 'd_select 99\n' > "$tmp/selbad.env"
out=$(run_env "container=; d_dotenv='$tmp/sel.env'; source '$repo/env.rc'; echo \"n=\$d_instance\"; d_info | grep '^instance:'
    source '$repo/env.rc'; echo \"again=\$d_instance\"; d_select 7" 2>&1)
out_bad=$(run_env "set +e; container=; d_dotenv='$tmp/selbad.env'; source '$repo/env.rc'; echo \"n=\$d_instance\"" 2>&1 || true)
if [ "$(head -1 <<< "$out")" = n=5 ] && grep -Fq 'instance: u26-desktops-6905 (N=5' <<< "$out" \
   && grep -Fq 'again=5' <<< "$out" && grep -Fq 'u26-desktops-6907 ' <<< "$out" \
   && grep -Fq 'usage: d_select N  (1 <= N <= 49)' <<< "$out_bad" && grep -Fq 'n=0' <<< "$out_bad"; then
    pass "d_select N works in .env (selects N before the full d_select exists; bad N refused)"
else
    fail "d_select in .env" "$out | bad=$out_bad"
fi

# d_run and d_run_cmd without an image (neither built nor committed): say to d_build or
# d_pull, before creating the home or running anything
out=$(run_env "STUB_MISSING=vnc-desktop-ubuntu:desktops-2604 container=; source '$repo/env.rc'; d_dir='$tmp/noimg'
    d_select 1 >/dev/null; d_target=desktops d_run || echo rc=\$?; d_target=desktops d_run_cmd true || echo rc=\$?" 2>&1)
if [ "$(grep -c 'no image vnc-desktop-ubuntu:desktops-2604: build it with d_distro=ubuntu d_target=desktops d_build (or d_pull if it is published in ghcr.io/edswarthout)' <<< "$out")" = 2 ] \
   && [ "$(grep -c '^rc=1$' <<< "$out")" = 2 ] && ! grep -Fq '[podman run' <<< "$out" && [ ! -e "$tmp/noimg/u26-desktops-6901" ]; then
    pass "d_run/d_run_cmd without an image say to d_build (or d_pull), before creating the home"
else
    fail "d_run no image" "$out"
fi

# Re-sourcing env.rc clears stale layer settings (e.g. d_pod/d_pod_ports left over from
# webuipod/env.rc, or d_ssh/d_desktop set in the shell) while still honoring .env values.
printf 'd_pod=fromenv\nd_ssh=1\n' > "$tmp/layer.env"
out=$(run_env "container=; source '$repo/env.rc'
    d_pod=webui; d_pod_ports=(3000:8080 8000:8000); d_pod_share=ipc; d_ssh=1; d_desktop=lxqt; d_gpu=0; d_cli_installers=0; d_user_files=1
    source '$repo/env.rc'
    printf 'clean:pod=%s|ports=%d|share=%s|ssh=%s|de=%s|gpu=%s|ci=%s|uf=%s\n' \"\$d_pod\" \"\${#d_pod_ports[@]}\" \"\$d_pod_share\" \"\$d_ssh\" \"\$d_desktop\" \"\$d_gpu\" \"\$d_cli_installers\" \"\$d_user_files\"
    d_dotenv='$tmp/layer.env' source '$repo/env.rc'
    printf 'env:pod=%s|ssh=%s\n' \"\$d_pod\" \"\$d_ssh\"
    d_pod=override; d_dotenv='$tmp/layer.env' source '$repo/env.rc'
    printf 'env2:pod=%s|ssh=%s\n' \"\$d_pod\" \"\$d_ssh\"" 2>&1)
if grep -Fxq 'clean:pod=|ports=0|share=net|ssh=0|de=|gpu=auto|ci=1|uf=0' <<< "$out" \
   && grep -Fxq 'env:pod=fromenv|ssh=1' <<< "$out" \
   && grep -Fxq 'env2:pod=fromenv|ssh=1' <<< "$out"; then
    pass "re-sourcing env.rc resets layer settings (d_pod, d_pod_ports, d_ssh, d_desktop, ...) to defaults + .env"
else
    fail "re-source layer vars reset" "$out"
fi

# Minimal Selkies desktop target (container/selkies/env.rc): build, run (ports, bind,
# webtransport UDP, wayland, encoder, pod compatibility, passwd.init on existing home),
# d_info, d_selkies, and re-source idempotency/reset.
mkdir -p "$tmp/sel_home/apt-cache-ubuntu/archives" "$tmp/sel_home/u26-selkies-6901/.config/tigervnc" \
    "$tmp/sel_home/u26-selkies-6901/.config/vnc-desktop" "$tmp/sel_bin"
printf '12345678' > "$tmp/sel_home/u26-selkies-6901/.config/tigervnc/passwd"
openssl req -x509 -newkey rsa:2048 -nodes -days 1 -subj /CN=test \
    -keyout "$tmp/sel_key.pem" \
    -out "$tmp/sel_home/u26-selkies-6901/.config/vnc-desktop/novnc-self.crt" 2>/dev/null
cat > "$tmp/sel_bin/selkies-client" <<'EOF'
#!/bin/sh
echo "selkies-client-args: $*"
EOF
chmod +x "$tmp/sel_bin/selkies-client"
out=$(run_env "container=; source '$repo/env.rc'; source '$repo/env.rc'
    d_dir='$tmp/sel_home'; d_bind=127.0.0.1; VNC_PASSWORD=supersecretpassword
    echo \"count=\$(printf '%s\n' \"\${d_targets_ubuntu[@]}\" | grep -cx selkies)\"
    echo \"wraps=\$(declare -f d_run | grep -c _d_run_selkies)\"
    d_target=selkies d_build
    d_target=selkies d_selkies_version=1147a18 d_build
    d_select 1 >/dev/null
    d_target=selkies d_selkies_wayland=1 d_selkies_mode=webtransport d_selkies_encoder=h265enc d_run
    d_target=selkies d_selkies_gpu=1 d_run
    d_target=selkies d_selkies_gpu=1 d_run_opts=(-d --group-add keep-groups) d_run
    d_target=selkies d_selkies_gpu=1 d_info | grep '^selkies:' | sed 's/^/nvinfo:/'
    d_target=selkies d_selkies_gpu=bogus d_run 2>&1 && echo 'badgpu:UNEXPECTED' || echo 'badgpu:rejected'
    info_line=\$(d_target=selkies d_selkies_wayland=1 d_selkies_mode=webtransport d_selkies_encoder=h265enc d_info | grep '^selkies:')
    echo \"\$info_line\"
    echo \"info_count=\$(printf '%s\n' \"\$info_line\" | grep -c '^selkies:')\"
    d_target=selkies d_selkies || true
    PATH='$tmp/sel_bin':\"\$PATH\" d_target=selkies d_selkies_client --seamless
    d_selkies_wayland=1; d_selkies_mode=webrtc; d_selkies_encoder=vp9enc; d_selkies_offset=3000; d_selkies_version=1147a18; d_selkies_gpu=1
    source '$repo/env.rc'
    printf 'reset:w=%s|m=%s|e=%s|o=%s|v=%s|g=%s\n' \"\$d_selkies_wayland\" \"\$d_selkies_mode\" \"\$d_selkies_encoder\" \"\$d_selkies_offset\" \"\$d_selkies_version\" \"\$d_selkies_gpu\"" 2>&1)
ub_kg_counts=$(grep -F '[podman run ' <<< "$out" | grep -F -- '--device nvidia.com/gpu=all' | while IFS= read -r l; do grep -o -- '--group-add keep-groups' <<< "$l" | wc -l; done | paste -sd,)
out_nvpt=$(run_env "container=; source '$repo/env.rc'
    d_dir='$tmp/sel_home'; d_bind=127.0.0.1; VNC_PASSWORD=supersecretpassword
    d_distro=nvpt d_target=selkies d_build
    d_select 1 >/dev/null
    d_distro=nvpt d_target=selkies d_gpu=1 d_run" 2>&1)
nvpt_gpu_count=$(grep -F '[podman run ' <<< "$out_nvpt" | grep -o -- '--device nvidia.com/gpu=all' | wc -l)
nvpt_kg_count=$(grep -F '[podman run ' <<< "$out_nvpt" | grep -o -- '--group-add keep-groups' | wc -l)
out_pod=$(pod_run "d_target=selkies d_bind=127.0.0.1 d_pod=selpod d_run")
out_nested=$(run_env "container=podman; D_NAME=u26-desktops-6901; source '$repo/env.rc'
    d_select 1 >/dev/null; d_target=selkies d_selkies || true" 2>&1)
if grep -Fxq 'count=1' <<< "$out" \
   && grep -Fxq 'wraps=1' <<< "$out" \
   && grep -Fxq 'info_count=1' <<< "$out" \
   && grep -Fq 'vnc-desktop-ubuntu:browser-2604' <<< "$out" \
   && grep -Fq "$repo/container/selkies/Containerfile --target ubuntu" <<< "$out" \
   && grep -Fq -- '--build-arg SELKIES_VERSION=1147a18' <<< "$out" \
   && grep -Fq -- '-p 127.0.0.1:8901:6081' <<< "$out" \
   && grep -Fq -- '-p 127.0.0.1:8901:6081/udp' <<< "$out" \
   && grep -Fq -- '-e SELKIES_WAYLAND=true' <<< "$out" \
   && grep -Fq -- '-e SELKIES_MODE=webtransport' <<< "$out" \
   && grep -Fq -- '-e SELKIES_ENCODER=h265enc' <<< "$out" \
   && grep -Fq -- '--device nvidia.com/gpu=all' <<< "$out" \
   && [ "$ub_kg_counts" = '1,1' ] \
   && grep -Fq 'nvinfo:selkies:  https://127.0.0.1:8901/ (container 6081)  nvidia-gpu=1  bind 127.0.0.1' <<< "$out" \
   && grep -Fxq 'badgpu:rejected' <<< "$out" \
   && grep -Fq 'vnc-desktop-nvpt:browser-2611' <<< "$out_nvpt" \
   && grep -Fq "$repo/container/selkies/Containerfile --target nvpt" <<< "$out_nvpt" \
   && grep -Fq -- '-p 127.0.0.1:9601:6081' <<< "$out_nvpt" \
   && grep -Fq -- '--shm-size=8g' <<< "$out_nvpt" \
   && [ "$nvpt_gpu_count" -eq 1 ] \
   && [ "$nvpt_kg_count" -eq 1 ] \
   && grep -Fq 'pod create --name selpod' <<< "$out_pod" \
   && grep -Fq -- '-p 127.0.0.1:8901:6081' <<< "$out_pod" \
   && grep -Fq 'selkies:  https://127.0.0.1:8901/ (container 6081)  wayland  mode=webtransport  encoder=h265enc  bind 127.0.0.1' <<< "$out" \
   && grep -Fq 'd_selkies: from another machine: https://' <<< "$out" \
   && ! grep -Fq 'd_selkies: from another machine:' <<< "$out_nested" \
   && grep -Fq 'selkies-client-args: --connect https://127.0.0.1:8901/ --username ' <<< "$out" \
   && grep -Fq -- '--grab-shortcut Ctrl+Alt+G' <<< "$out" \
   && grep -Fq -- '--fingerprint sha256:' <<< "$out" \
   && grep -Fq -- '--seamless' <<< "$out" \
   && ! grep -Fq -- '--password' <<< "$out" \
   && grep -Fxq 'reset:w=0|m=websockets|e=|o=2000|v=|g=0' <<< "$out" \
   && [ -s "$tmp/sel_home/u26-selkies-6901/.config/tigervnc/passwd.init" ] \
   && [ "$(stat -c %a "$tmp/sel_home/u26-selkies-6901/.config/tigervnc/passwd.init")" = 600 ] \
   && ! grep -Fq 'supersecretpassword' <<< "$out"; then
    pass "d_target=selkies builds on browser (ubuntu/nvpt), publishes 8901/9601:6081 (+udp/wayland/encoder/nvidia/keep-groups/pod/passwd.init), shows d_info/d_selkies/d_selkies_client, and resets cleanly on re-source"
else
    fail "d_target=selkies" "$out | ub_kg=$ub_kg_counts | nvpt=$out_nvpt (gpu_count=$nvpt_gpu_count, kg=$nvpt_kg_count) | pod=$out_pod | nested=$out_nested"
fi

# Phase 1c: full-DE d_selkies=1 overlay (desktops, pull, base/selkies guards, pod_create,
# d_selkies=0 unchanged, overlay order cli-installers -> selkies -> user-files, re-source reset).
mkdir -p "$tmp/sel_ov/apt-cache-ubuntu/archives" "$tmp/sel_ov/uf/common" \
    "$tmp/sel_ov/u26-desktops-6901/.config/tigervnc" "$tmp/sel_ov/u26-desktops-6901/.config/vnc-desktop"
echo hi > "$tmp/sel_ov/uf/common/.keep"
printf '12345678' > "$tmp/sel_ov/u26-desktops-6901/.config/tigervnc/passwd"
openssl req -x509 -newkey rsa:2048 -nodes -days 1 -subj /CN=test \
    -keyout "$tmp/sel_ov_key.pem" \
    -out "$tmp/sel_ov/u26-desktops-6901/.config/vnc-desktop/novnc-self.crt" 2>/dev/null

# d_selkies=0 (default) leaves desktops build, pull, run, and info completely unchanged
ov_off=$(run_env "container=; source '$repo/env.rc'; d_dir='$tmp/sel_ov'; VNC_PASSWORD=supersecretpassword
    d_target=desktops d_build
    d_target=desktops d_pull
    d_select 1 >/dev/null
    d_target=desktops d_run
    d_target=desktops d_info" 2>&1)

# d_selkies=1 d_user_files=... d_target=desktops d_build runs target -> cli-installers -> selkies -> user-files once
ov_bld=$(run_env "STUB_INSPECT=ed container=; source '$repo/env.rc'; source '$repo/env.rc'
    d_dir='$tmp/sel_ov'
    d_target=desktops d_selkies=1 d_user_files='$tmp/sel_ov/uf' d_build" 2>&1)
ov_bld_lines=$(grep -F '[podman build ' <<< "$ov_bld" || true)
ov_dt_ln=$(grep -nF 'container/desktops/Containerfile' <<< "$ov_bld_lines" | cut -d: -f1)
ov_ci_ln=$(grep -nF 'container/cli-installers/Containerfile' <<< "$ov_bld_lines" | cut -d: -f1)
ov_sk_ln=$(grep -nF 'container/selkies/Containerfile' <<< "$ov_bld_lines" | cut -d: -f1)
ov_uf_ln=$(grep -nF 'container/user-files/Containerfile' <<< "$ov_bld_lines" | cut -d: -f1)
ov_sk_line=$(grep -F 'container/selkies/Containerfile' <<< "$ov_bld_lines" || true)

# d_pull with d_selkies=1 overlays once preserving pulled image USER (ed)
ov_pull=$(run_env "STUB_INSPECT=ed container=; source '$repo/env.rc'
    d_dir='$tmp/sel_ov'; d_target=desktops d_selkies=1 d_pull" 2>&1)
ov_pull_sk=$(grep -F '[podman build ' <<< "$ov_pull" | grep -F 'container/selkies/Containerfile' || true)

# Guards: d_target=selkies does not double-overlay; d_target=base skips/refuses overlay
ov_no_dbl=$(run_env "container=; source '$repo/env.rc'; d_dir='$tmp/sel_ov'; d_target=selkies d_selkies=1 d_build" 2>&1)
ov_base_bld=$(run_env "container=; source '$repo/env.rc'; d_dir='$tmp/sel_ov'; d_target=base d_selkies=1 d_build" 2>&1)
ov_base_err=$(run_env "container=; source '$repo/env.rc'; d_dir='$tmp/sel_ov'; d_target=base d_build_selkies" 2>&1 || true)

# Runtime: d_selkies=1 on desktops (with d_desktop=lxqt, d_selkies_gpu=1, d_selkies_session,
# d_info, d_selkies, d_selkies_client, d_pod, d_pod_create without creating $d_home, re-source reset)
ov_run=$(run_env "container=; source '$repo/env.rc'; source '$repo/env.rc'
    d_dir='$tmp/sel_ov'; d_bind=127.0.0.1; VNC_PASSWORD=supersecretpassword
    echo \"pwraps=\$(declare -f _d_pull_user_files_orig | grep -c _d_pull_selkies)\"
    echo \"bwraps=\$(declare -f _d_build_user_files_orig | grep -c _d_build_selkies)\"
    echo \"rwraps=\$(declare -f d_run | grep -c _d_run_selkies)\"
    d_select 1 >/dev/null
    d_target=desktops d_selkies=1 d_desktop=lxqt d_selkies_gpu=1 d_run
    d_target=desktops d_selkies=1 d_desktop=lxqt d_selkies_gpu=1 d_selkies_session=/usr/local/bin/vnc-session.lxqt d_info | grep '^selkies:' | sed 's/^/ovinfo:/'
    d_target=desktops d_selkies=1 d_selkies || true
    PATH='$tmp/sel_bin':\"\$PATH\" d_target=desktops d_selkies=1 d_selkies_client --seamless
    d_selkies=1; d_selkies_session=custom
    source '$repo/env.rc'
    printf 'ovreset:s=%s|sess=%s\n' \"\$d_selkies\" \"\$d_selkies_session\"" 2>&1)
ov_run_line=$(grep -F '[podman run ' <<< "$ov_run" | head -n 1 || true)
ov_run_kg=$(grep -o -- '--group-add keep-groups' <<< "$ov_run_line" | wc -l)
ov_pod_cr=$(pod_run "d_target=desktops d_selkies=1 d_bind=127.0.0.1 d_pod=ovpod d_pod_create 2")
ov_pod_home=0
[ ! -e "$tmp/pod_fresh/u26-desktops-6902" ] && ov_pod_home=1

if ! grep -Fq 'container/selkies/Containerfile' <<< "$ov_off" \
   && ! grep -Fq ':6081' <<< "$ov_off" \
   && ! grep -Fq 'VNC_DISPLAY_BACKEND' <<< "$ov_off" \
   && ! grep -Fq 'selkies:' <<< "$ov_off" \
   && [ "$(grep -cF 'container/selkies/Containerfile' <<< "$ov_bld_lines")" -eq 1 ] \
   && [ -n "$ov_dt_ln" ] && [ -n "$ov_ci_ln" ] && [ -n "$ov_sk_ln" ] && [ -n "$ov_uf_ln" ] \
   && [ "$ov_dt_ln" -lt "$ov_ci_ln" ] && [ "$ov_ci_ln" -lt "$ov_sk_ln" ] && [ "$ov_sk_ln" -lt "$ov_uf_ln" ] \
   && grep -Fq -- '--target overlay --build-arg BASE=localhost/vnc-desktop-ubuntu:desktops-2604 --build-arg USERID=ed --build-arg DISTRO=ubuntu' <<< "$ov_sk_line" \
   && [ "$(grep -cF 'container/selkies/Containerfile' <<< "$ov_pull_sk")" -eq 1 ] \
   && grep -Fq -- '--build-arg USERID=ed' <<< "$ov_pull_sk" \
   && [ "$(grep -F '[podman build ' <<< "$ov_no_dbl" | grep -cF 'container/selkies/Containerfile')" -eq 1 ] \
   && ! grep -Fq 'container/selkies/Containerfile' <<< "$ov_base_bld" \
   && grep -Fq 'target base has no display' <<< "$ov_base_err" \
   && grep -Fxq 'pwraps=1' <<< "$ov_run" \
   && grep -Fxq 'bwraps=1' <<< "$ov_run" \
   && grep -Fxq 'rwraps=1' <<< "$ov_run" \
   && grep -Fq -- '-e VNC_DISPLAY_BACKEND=selkies' <<< "$ov_run_line" \
   && grep -Fq -- '-e VNC_DESKTOP=lxqt' <<< "$ov_run_line" \
   && grep -Fq -- '-p 127.0.0.1:8901:6081' <<< "$ov_run_line" \
   && grep -Fq -- '--device nvidia.com/gpu=all' <<< "$ov_run_line" \
   && [ "$ov_run_kg" -eq 1 ] \
   && grep -Fq 'ovinfo:selkies:  https://127.0.0.1:8901/ (container 6081)  overlay  session=/usr/local/bin/vnc-session.lxqt  nvidia-gpu=1  bind 127.0.0.1' <<< "$ov_run" \
   && grep -Fq 'https://127.0.0.1:8901/' <<< "$ov_run" \
   && grep -Fq 'selkies-client-args: --connect https://127.0.0.1:8901/ --username ' <<< "$ov_run" \
   && grep -Fxq 'ovreset:s=0|sess=' <<< "$ov_run" \
   && grep -Fq -- 'pod create --name ovpod' <<< "$ov_pod_cr" \
   && grep -Fq -- '-p 127.0.0.1:8902:6081' <<< "$ov_pod_cr" \
   && [ "$ov_pod_home" -eq 1 ] \
   && ! grep -Fq 'supersecretpassword' <<< "$ov_run$ov_off"; then
    pass "d_selkies=1 overlay leaves d_selkies=0 unchanged, orders desktops -> cli-installers -> selkies -> user-files, preserves USER on d_pull, guards selkies/base, integrates d_run/d_pod_create/d_info/d_selkies_client, and resets cleanly"
else
    fail "d_selkies=1 overlay" "off=$ov_off | order=($ov_dt_ln,$ov_ci_ln,$ov_sk_ln,$ov_uf_ln) | sk=$ov_sk_line | pull_sk=$ov_pull_sk | no_dbl=$ov_no_dbl | base_bld=$ov_base_bld | base_err=$ov_base_err | run=$ov_run (kg=$ov_run_kg) | pod_cr=$ov_pod_cr (nohome=$ov_pod_home)"
fi

# Ubuntu 26.10 (GNOME 51) native Wayland Mutter capture (container/gnomewl/env.rc):
# naming, ports (VNC 7251, noVNC 6431, SSH 8251, Selkies 9251), shared apt-cache-ubuntu,
# d_build using ubuntu:26.10 + deb/Containerfile + gnomewl/Containerfile --target ubuntu2610,
# d_selkies=1 overlay, and re-source idempotency.
mkdir -p "$tmp/u2610/apt-cache-ubuntu/archives" "$tmp/u2610/u2610-gnomewl-7251/.config/tigervnc"
echo x > "$tmp/u2610/u2610-gnomewl-7251/.config/tigervnc/passwd"
u2610_sel=$(run_env "container=; source '$repo/env.rc'; source '$repo/env.rc'; d_dir='$tmp/u2610'; d_distro=ubuntu2610 d_target=gnomewl d_select 1")
u2610_bld=$(run_env "STUB_INSPECT=ed container=; source '$repo/env.rc'; d_dir='$tmp/u2610'; d_distro=ubuntu2610 d_target=gnomewl d_selkies=1 d_build" 2>&1)
u2610_run=$(run_env "container=; source '$repo/env.rc'; d_dir='$tmp/u2610'; d_bind=127.0.0.1; VNC_PASSWORD=supersecretpassword; d_distro=ubuntu2610 d_target=gnomewl d_selkies=1 d_ssh=1 d_select 1 >/dev/null; d_distro=ubuntu2610 d_target=gnomewl d_selkies=1 d_ssh=1 d_run" 2>&1)
u2610_ssh_cnt=$(grep -o 'ubuntu2610' <<< "$(run_env "container=; source '$repo/env.rc'; source '$repo/env.rc'; printf '%s\n' \"\${d_ssh_distros[@]}\"")" | wc -l)
if [[ $u2610_sel == "u2610-gnomewl-7251 $tmp/u2610/u2610-gnomewl-7251 ports 7251 6431" ]] \
   && [ "$u2610_ssh_cnt" -eq 1 ] \
   && grep -Fq -- '--build-arg BASE=docker.io/library/ubuntu:26.10' <<< "$u2610_bld" \
   && grep -Fq -- 'container/deb/Containerfile --target browser' <<< "$u2610_bld" \
   && grep -Fq -- 'container/gnomewl/Containerfile --target ubuntu2610' <<< "$u2610_bld" \
   && grep -Fq -- '--build-arg BASE=localhost/vnc-desktop-ubuntu:browser-2610' <<< "$u2610_bld" \
   && grep -Fq -- 'container/selkies/Containerfile --target overlay' <<< "$u2610_bld" \
   && grep -Fq -- '--build-arg DISTRO=ubuntu' <<< "$u2610_bld" \
   && grep -Fq -- '-v /tmp/' <<< "$u2610_bld" \
   && grep -Fq -- 'apt-cache-ubuntu/archives:/var/cache/apt-ubuntu' <<< "$u2610_bld" \
   && grep -Fq -- '-p 127.0.0.1:7251:5901 -p 127.0.0.1:6431:6080 -p 127.0.0.1:9251:6081 -p 127.0.0.1:8251:2222' <<< "$u2610_run" \
   && grep -Fq -- '-e VNC_DISPLAY_BACKEND=selkies' <<< "$u2610_run" \
   && ! grep -Fq 'supersecretpassword' <<< "$u2610_run"; then
    pass "d_distro=ubuntu2610 d_target=gnomewl resolves u2610-gnomewl-7251 (7251/6431/SSH 8251/Selkies 9251), reuses apt-cache-ubuntu + deb/gnomewl --target ubuntu2610 + selkies overlay, and is idempotent"
else
    fail "ubuntu2610 gnomewl" "sel=$u2610_sel | ssh_cnt=$u2610_ssh_cnt | bld=$u2610_bld | run=$u2610_run"
fi

echo "$fails failed"
[ "$fails" -eq 0 ]
