#!/system/bin/sh
# SPDX-License-Identifier: Apache-2.0
# On-device runner for OneOS iOS on the Galaxy S24 (pKVM). Started by the KernelSU module's
# Action button or by ios-s24/scripts/boot-s24-kvm.sh from a PC. Settings come from the
# environment (the module sources its settings.conf first); everything has a default.
set -e
STAGE="${STAGE:-/data/local/tmp/oneos-ios}"
CROSVM="${CROSVM:-${STAGE}/crosvm}"
MEM_MIB="${MEM_MIB:-0}"
MAX_MEM_MIB="${MAX_MEM_MIB:-4096}"
HOST_RESERVE_MIB="${HOST_RESERVE_MIB:-2048}"
HOST_CPUS="${HOST_CPUS:-5 6 7 8}"
IMAGES="${IMAGES:-1}"
HW_BRIDGE="${HW_BRIDGE:-0}"
GUEST_W="${GUEST_W:-1080}"
GUEST_H="${GUEST_H:-2340}"
VNC_PORT="${VNC_PORT:-5900}"
# GPU=1: virtio-gpu with the amdgpu native context on Samsung's sgpu (Xclipse 940), which the
# guest's RADV-Darwin Metal plugin drives. GPU=0: simplefb only, as before.
GPU="${GPU:-1}"
EXTRA_CROSVM_ARGS="${EXTRA_CROSVM_ARGS:-}"
mkdir -p "${STAGE}/logs"
[ -c /dev/kvm ] || { echo "ERROR: /dev/kvm is missing." >&2; exit 1; }
case "${CROSVM}" in /data/data/cn.classfun.droidvm/*) export LD_LIBRARY_PATH=/data/data/cn.classfun.droidvm/usr/lib ;; esac

if [ -S "${STAGE}/crosvm.sock" ]; then
    "${CROSVM}" stop "${STAGE}/crosvm.sock" >/dev/null 2>&1 || true
    sleep 2
fi

# Guest RAM: pKVM pins every guest page, so leave room for One UI.
# Make that room first (FREE_RAM_FIRST=1): kill background apps, drop caches, push cold pages to
# zram, then measure. Measuring with One UI's apps still resident left too little for iOS.
mem_avail() { awk '/^MemAvailable:/{print int($2/1024); exit}' /proc/meminfo; }
if [ "${FREE_RAM_FIRST:-1}" = "1" ]; then
    BEFORE=$(mem_avail)
    am kill-all >/dev/null 2>&1 || true
    sync
    echo 3 > /proc/sys/vm/drop_caches 2>/dev/null || true
    WANT=$(( HOST_RESERVE_MIB + MAX_MEM_MIB - $(mem_avail) ))
    if [ "${WANT}" -gt 0 ] && [ -w /sys/fs/cgroup/memory.reclaim ]; then
        echo "${WANT}M" > /sys/fs/cgroup/memory.reclaim 2>/dev/null || true
    fi
    echo 1 > /proc/sys/vm/compact_memory 2>/dev/null || true
    sleep 2
    echo "==> Freed RAM for iOS: ${BEFORE} -> $(mem_avail) MiB available"
fi
AVAIL=$(mem_avail)
if [ "${MEM_MIB}" = "0" ]; then
    MEM_MIB=$(( ((AVAIL - HOST_RESERVE_MIB) / 64) * 64 ))
    [ "${MEM_MIB}" -gt "${MAX_MEM_MIB}" ] && MEM_MIB="${MAX_MEM_MIB}"
fi
if [ "${MEM_MIB}" -lt 2048 ]; then
    echo "ERROR: only ${AVAIL} MiB available; iOS needs at least 2048 MiB of guest RAM." >&2
    echo "       Close apps or lower HOST_RESERVE_MIB; nothing was started." >&2
    exit 3
fi

# vCPU i runs on the i-th host core. Capacity from sysfs, clusters = cores of equal capacity.
i=0; CAP=""; AFF=""; CLUSTERS=""; LAST=""; CUR=""
for c in ${HOST_CPUS}; do
    cap=$(cat /sys/devices/system/cpu/cpu$c/cpu_capacity 2>/dev/null || echo 1024)
    CAP="${CAP}${CAP:+,}$i=$cap"
    AFF="${AFF}${AFF:+:}$i=$c"
    if [ -n "${LAST}" ] && [ "$cap" != "${LAST}" ]; then
        CLUSTERS="${CLUSTERS} --cpu-cluster ${CUR}"; CUR=""
    fi
    CUR="${CUR}${CUR:+,}$i"; LAST="$cap"; i=$((i + 1))
done
CLUSTERS="${CLUSTERS} --cpu-cluster ${CUR}"
VCPUS=$i

DISKS=""
if [ "${IMAGES}" = "1" ]; then
    for f in os.img systemos.img app.img data.seed; do
        [ -f "${STAGE}/$f" ] || { echo "ERROR: missing ${STAGE}/$f (see README: images go in Download/oneos-ios)" >&2; exit 4; }
    done
    [ -f "${STAGE}/data.img" ] || truncate -s 16G "${STAGE}/data.img"
    DISKS="--virtio-mmio-block ${STAGE}/os.img,ro=true --virtio-mmio-block ${STAGE}/systemos.img,ro=true --virtio-mmio-block ${STAGE}/app.img,ro=true --virtio-mmio-block ${STAGE}/data.img,ro=false --virtio-mmio-block ${STAGE}/data.seed,ro=true"
fi

BRIDGE=""
if [ "${HW_BRIDGE}" = "1" ]; then
    [ -f "${STAGE}/hw-bridge.pid" ] && kill "$(cat "${STAGE}/hw-bridge.pid")" 2>/dev/null || true
    rm -f "${STAGE}/hw-bridge.sock" "${STAGE}/hw-bridge.ready" "${STAGE}/buttons.sock"
    # No --motion-socket: the S25 motion path reads Qualcomm SSC over QRTR, which Exynos lacks.
    nohup setsid "${STAGE}/oneos-hw-bridge" --socket "${STAGE}/hw-bridge.sock" \
        --buttons-socket "${STAGE}/buttons.sock" --ready-file "${STAGE}/hw-bridge.ready" \
        > "${STAGE}/logs/hw-bridge.log" 2>&1 < /dev/null &
    echo $! > "${STAGE}/hw-bridge.pid"
    n=0; while [ "$n" -lt 80 ] && [ ! -f "${STAGE}/hw-bridge.ready" ]; do n=$((n + 1)); sleep 0.1; done
    if [ -S "${STAGE}/hw-bridge.sock" ]; then
        BRIDGE="--virtio-mmio-bridge ${STAGE}/hw-bridge.sock"
        [ -S "${STAGE}/buttons.sock" ] && BRIDGE="${BRIDGE} --input custom[path=${STAGE}/buttons.sock,config-path=${STAGE}/buttons-input.json]"
        echo "==> hw bridge up: $(cat "${STAGE}/hw-bridge.ready" 2>/dev/null)"
    else
        echo "WARNING: hw bridge did not come up (logs/hw-bridge.log); booting without it"
    fi
fi

GPU_ARGS=""; VNC_SCREEN=simplefb
if [ "${GPU}" = "1" ]; then
    if ls /dev/dri/renderD* >/dev/null 2>&1; then
        # The guest's pages go to sgpu as userptr objects; no udmabuf is made (see
        # ios-s24/crosvm/patches/crosvm-s24-gpu-udmabuf-optional.patch).
        export CROSVM_NO_UDMABUF=1
        # A small pre-shared pool for the amdgpu contexts' shmem (the 16 KiB buffer the host
        # answers commands in). On virtio-mmio crosvm can map a host blob into the guest only
        # from a pool made at boot; a plain memfd shmem is refused and RADV never gets its
        # device (see ios-s24/crosvm/patches/virglrenderer-s24-0002-amdgpu-shmem-in-pool.patch).
        # Comes out of --mem; the first 2 MiB stay unused as a guard.
        export NCTX_DRM2KGSL_POOL_MB="${DRM_POOL_MB:-16}"
        GPU_ARGS="--virtio-mmio-gpu --gpu backend=virglrenderer,context-types=drm,udmabuf=true,displays=[[mode=windowed[${GUEST_W},${GUEST_H}]]]"
        VNC_SCREEN=gpu-0
    else
        echo "WARNING: no /dev/dri/renderD* on this phone; booting without the GPU (GPU=0)"
    fi
fi

rm -f "${STAGE}/crosvm.sock" "${STAGE}/logs/console.log" "${STAGE}/logs/sbsa.log" "${STAGE}/logs/crosvm.log"
echo "${MEM_MIB}" > "${STAGE}/last_mem"
echo "==> crosvm on /dev/kvm: mem=${MEM_MIB} MiB (avail ${AVAIL}), vcpus=${VCPUS} on cores ${HOST_CPUS} (cap ${CAP}), gpu=${VNC_SCREEN}"
set -f   # the --gpu displays=[[...]] list must not be read as a glob
CROSVM_PKVM=1 nohup setsid "${CROSVM}" run \
    --hypervisor kvm \
    --disable-sandbox \
    --mem "${MEM_MIB}" \
    --cpus "${VCPUS}" \
    --cpu-affinity "${AFF}" \
    --cpu-capacity "${CAP}" \
    ${CLUSTERS} \
    --bios "${STAGE}/edk2-gunyah.fd" \
    --block path="${STAGE}/droidvm-disk.img",ro=true \
    ${DISKS} \
    --virtio-mmio-edge-irq \
    --simplefb width="${GUEST_W}",height="${GUEST_H}" \
    ${GPU_ARGS} \
    --virtio-mmio-input ${BRIDGE} \
    --vnc-server host=127.0.0.1,port="${VNC_PORT}",screen="${VNC_SCREEN}" \
    --dump-device-tree-blob "${STAGE}/logs/guest-fdt.dtb" \
    --serial type=file,path="${STAGE}/logs/console.log",hardware=serial,num=1,console=true \
    --serial type=file,path="${STAGE}/logs/sbsa.log",hardware=sbsa,num=1 \
    --socket "${STAGE}/crosvm.sock" \
    ${EXTRA_CROSVM_ARGS} \
    > "${STAGE}/logs/crosvm.log" 2>&1 < /dev/null &
echo $! > "${STAGE}/crosvm.pid"
set +f
echo "${CROSVM}" > "${STAGE}/crosvm.path"
sleep 3
if kill -0 "$(cat "${STAGE}/crosvm.pid")" 2>/dev/null; then
    echo "==> crosvm is running (pid $(cat "${STAGE}/crosvm.pid")). Serial: ${STAGE}/logs/sbsa.log"
else
    echo "ERROR: crosvm exited:" >&2; tail -n 30 "${STAGE}/logs/crosvm.log" >&2; exit 5
fi
