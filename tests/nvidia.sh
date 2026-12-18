#!/bin/bash
# NVIDIA NGC instance checks (nvpt, nvjax, nvcdl, and their agent desktops). Run inside an
# instance by env.rc's d_test (or directly: bash tests/nvidia.sh <distro> <target>).
# Prints ok/skip/FAIL per check and exits non-zero if any check fails.
set -u

distro=${1:-}
target=${2:-lxqt}
if [ -z "$distro" ]; then
    if [ "${NVIDIA_PRODUCT_NAME:-}" = PyTorch ]; then distro=nvpt
    elif [ "${NVIDIA_PRODUCT_NAME:-}" = JAX ]; then distro=nvjax
    elif [ "${NVIDIA_PRODUCT_NAME:-}" = CUDA ]; then distro=nvcdl
    else distro=nvpt; fi
fi

fails=0
check() {
    local name=$1; shift
    if "$@" >&2; then echo "ok   $name"; else echo "FAIL $name"; fails=$((fails + 1)); fi
}

# 1. /dev/shm sized for ML workloads (>= 7 GiB for the 8g default)
shm_ok() {
    local kb
    kb=$(df -Pk /dev/shm | awk 'NR==2 { print $2 }')
    [ -n "$kb" ] && [ "$kb" -ge 7340032 ]
}
check "/dev/shm >= 7 GiB" shm_ok

# 2. User-writable /opt/uv seeded with uv on PATH
uv_ok() {
    command -v uv >/dev/null && [ -w /opt/uv ] && [ -w /opt/uv/bin ] && uv --version
}
check "uv on PATH in user-writable /opt/uv" uv_ok

# 2b. CNI-only podman (Ubuntu 24.04, no netavark) isolates nested storage at storage-cni
# so sequential shared homes with Podman 5 distros don't clash on defaultNetworkBackend
cni_storage_ok() {
    if command -v netavark >/dev/null || [ -x /usr/lib/podman/netavark ] || [ -x /usr/libexec/podman/netavark ]; then
        return 0
    fi
    [ "$(podman info -f '{{.Store.GraphRoot}}')" = "$HOME/.local/share/containers/storage-cni" ]
}
check "nested podman storage isolated when CNI-only (storage-cni)" cni_storage_ok

# 3. Persistent /etc/pip/constraint.txt protecting NGC core packages (nvpt and nvjax)
pins_ok() {
    [ "${PIP_CONSTRAINT:-}" = /etc/pip/constraint.txt ] || return 1
    [ "${UV_CONSTRAINT:-}" = /etc/pip/constraint.txt ] || return 1
    [ -s /etc/pip/constraint.txt ] || return 1
    case $distro in
        nvpt)  grep -iq '^torch==' /etc/pip/constraint.txt && grep -iq '^numpy==' /etc/pip/constraint.txt ;;
        nvjax) grep -iq '^jax==' /etc/pip/constraint.txt && grep -iq '^jaxlib==' /etc/pip/constraint.txt && grep -iq '^numpy==' /etc/pip/constraint.txt ;;
        *)     return 0 ;;
    esac
}
case $distro in
    nvpt|nvjax) check "/etc/pip/constraint.txt pins NGC stack (PIP_CONSTRAINT + UV_CONSTRAINT)" pins_ok ;;
esac

# Importing nvidia-cudnn-frontend succeeds even when libcudnn never loads. Require a
# non-zero backend version and a mapped libcudnn (no GPU needed; cudnnCreate is not).
nvcdl_stack_ok() {
    nvcc --version && python3 - <<'PY'
import pathlib
import cudnn
import cupy
import jupyterlab
import jupytext
version = cudnn.backend_version()
if not version:
    raise SystemExit("cuDNN frontend imported but backend_version() is 0")
libs = sorted({
    line.split()[-1]
    for line in pathlib.Path("/proc/self/maps").read_text().splitlines()
    if "libcudnn" in line
})
if not libs:
    raise SystemExit("cuDNN frontend imported but libcudnn is not mapped")
print(
    "cudnn", cudnn.__version__, "backend", version, "lib", libs[0],
    "cupy", cupy.__version__, "jupyterlab", jupyterlab.__version__,
)
PY
}

# 4. Framework + JupyterLab imports (CPU-safe, works nested and on host)
case $distro in
    nvpt)
        check "nvpt Python imports (torch, torchaudio, torchcodec, transformers, keras, jupyterlab)" \
            python3 -c 'import torch, torchaudio, torchcodec, transformers, diffusers, accelerate, sentence_transformers, keras, visualkeras, librosa, netron, openai, jupyterlab; print("torch", torch.__version__, "keras", keras.__version__, keras.backend.backend())'
        ;;
    nvjax)
        check "nvjax Python imports (jax, jaxlib, jupyterlab, jupytext, pytest, matplotlib)" \
            python3 -c 'import jax, jaxlib, jupyterlab, jupytext, pytest, matplotlib; print("jax", jax.__version__, "jaxlib", jaxlib.__version__, "jupyterlab", jupyterlab.__version__)'
        ;;
    nvcdl)
        check "nvcdl nvcc, cuDNN backend loaded, CuPy, JupyterLab" nvcdl_stack_ok
        ;;
esac

# 5. GPU / CUDA checks when running on a GPU host (nested containers have no /dev/nvidiactl)
if [ -e /dev/nvidiactl ]; then
    check "nvidia-smi sees GPU" nvidia-smi -L
    case $distro in
        nvpt)
            check "PyTorch CUDA matmul + torchaudio CUDA + torchcodec I/O" python3 -c '
import os, tempfile, torch, torchaudio, torchcodec
assert torch.cuda.is_available(), "CUDA not available"
x = torch.randn(512, 512, device="cuda")
_ = (x @ x).mean().item()
wav = torch.sin(torch.linspace(0, 100, 16000)).unsqueeze(0)
spec = torchaudio.transforms.Spectrogram().cuda()(wav.cuda())
assert spec.is_cuda
with tempfile.TemporaryDirectory() as d:
    p = os.path.join(d, "t.wav")
    torchaudio.save(p, wav, 16000)
    loaded, sr = torchaudio.load(p)
    assert sr == 16000 and loaded.shape == wav.shape
print("CUDA ok:", torch.cuda.get_device_name(0))
'
            ;;
        nvjax)
            check "JAX sees GPU device and runs JIT op" python3 -c '
import jax, jax.numpy as jnp
gpus = [d for d in jax.devices() if d.platform == "gpu"]
assert gpus, f"no GPU devices: {jax.devices()}"
f = jax.jit(lambda a: (a * 2.0 + 1.0).sum())
val = float(f(jnp.ones((256, 256))))
assert val > 0
print("JAX GPU ok:", gpus)
'
            ;;
        nvcdl)
            check "CuPy and cuDNN handle work on GPU" python3 -c '
import cudnn, cupy as cp
ver = cudnn.backend_version()
assert ver, "cuDNN backend did not load"
handle = cudnn.create_handle()
cudnn.destroy_handle(handle)
assert cp.cuda.runtime.getDeviceCount() >= 1
x = cp.arange(1024, dtype=cp.float32)
val = float((x * 2.0 + 1.0).sum())
assert val > 0
print("CuPy/cuDNN GPU ok:", cp.cuda.runtime.getDeviceProperties(0)["name"].decode(), "cudnn", ver)
'
            ;;
    esac
else
    echo "skip GPU/CUDA checks (no /dev/nvidiactl: nested or CPU-only instance)"
fi

# 6. Agent desktop checks when built on an NGC distro
case $target in
    *-antigravity|*-agy)
        check "Antigravity binary and wrapper" sh -c 'test -x /usr/local/bin/antigravity && { test -x /opt/Antigravity/antigravity-app || test -x /opt/Antigravity/antigravity; }'
        case $distro in
            nvpt)  fw=torch ;;
            nvjax) fw=jax ;;
            nvcdl) fw=cupy ;;
            *)     fw='' ;;
        esac
        check "Antigravity SDK + NGC system site-packages visible together" \
            python3 -c "import sys; from google.antigravity import Agent, LocalAgentConfig; fw='$fw'; (fw and __import__(fw)); print('sdk+ngc ok:', sys.executable)"
        ;;
esac

echo "$fails failed"
[ "$fails" -eq 0 ]
