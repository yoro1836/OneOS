#!/system/bin/sh
# SPDX-License-Identifier: Apache-2.0
# On-device runner for the Denial Mobile guest on the Galaxy S24 (crosvm on pKVM).
# Stage 1: runs next to One UI; the screen is on 127.0.0.1:VNC_PORT for a VNC viewer app.
# Settings come from the environment (the module sources settings.conf first).
set -e
STAGE="${STAGE:-/data/local/tmp/denial-s24}"
CROSVM="${CROSVM:-/data/local/tmp/oneos-ios/crosvm}"
MEM_MIB="${MEM_MIB:-0}"
MAX_MEM_MIB="${MAX_MEM_MIB:-0}"
HOST_RESERVE_MIB="${HOST_RESERVE_MIB:-1024}"
HOST_CPUS="${HOST_CPUS:-4 5 6 7 8}"
GUEST_W="${GUEST_W:-1080}"
GUEST_H="${GUEST_H:-2340}"
VNC_PORT="${VNC_PORT:-5900}"
EXTRA_CROSVM_ARGS="${EXTRA_CROSVM_ARGS:-}"
EXTRA_KERNEL_ARGS="${EXTRA_KERNEL_ARGS:-}"
mkdir -p "${STAGE}/logs"
[ -c /dev/kvm ] || { echo "ERROR: /dev/kvm is missing." >&2; exit 1; }
[ -x "${CROSVM}" ] || { echo "ERROR: no crosvm at ${CROSVM} (install the oneos-ios-s24 module, or set CROSVM_PATH)" >&2; exit 1; }
for f in Image denial-rootfs.img; do
    [ -f "${STAGE}/$f" ] || { echo "ERROR: missing ${STAGE}/$f (press Action once with the files in Download/denial-s24)" >&2; exit 4; }
done
case "${CROSVM}" in /data/data/cn.classfun.droidvm/*) export LD_LIBRARY_PATH=/data/data/cn.classfun.droidvm/usr/lib ;; esac

if [ -S "${STAGE}/crosvm.sock" ]; then
    "${CROSVM}" stop "${STAGE}/crosvm.sock" >/dev/null 2>&1 || true
    sleep 2
fi

# Guest RAM: pKVM pins every guest page, so it is fixed at boot. MEM_MIB=0 takes as much as the
# host can give: make room first as the iOS runner does (kill background apps, drop caches, push
# cold pages to zram, compact), then everything available minus HOST_RESERVE_MIB.
# MAX_MEM_MIB=0 means no cap.
mem_avail() { awk '/^MemAvailable:/{print int($2/1024); exit}' /proc/meminfo; }
if [ "${MEM_MIB}" = "0" ]; then
    BEFORE=$(mem_avail)
    am kill-all >/dev/null 2>&1 || true
    sync
    echo 3 > /proc/sys/vm/drop_caches 2>/dev/null || true
    TOTAL=$(awk '/^MemTotal:/{print int($2/1024); exit}' /proc/meminfo)
    WANT=$(( TOTAL - HOST_RESERVE_MIB - $(mem_avail) ))
    [ "${MAX_MEM_MIB}" -gt 0 ] && WANT=$(( HOST_RESERVE_MIB + MAX_MEM_MIB - $(mem_avail) ))
    if [ "${WANT}" -gt 0 ] && [ -w /sys/fs/cgroup/memory.reclaim ]; then
        echo "${WANT}M" > /sys/fs/cgroup/memory.reclaim 2>/dev/null || true
    fi
    echo 1 > /proc/sys/vm/compact_memory 2>/dev/null || true
    sleep 2
    echo "==> Made room: ${BEFORE} -> $(mem_avail) MiB available"
fi
AVAIL=$(mem_avail)
if [ "${MEM_MIB}" = "0" ]; then
    MEM_MIB=$(( ((AVAIL - HOST_RESERVE_MIB) / 64) * 64 ))
    [ "${MAX_MEM_MIB}" -gt 0 ] && [ "${MEM_MIB}" -gt "${MAX_MEM_MIB}" ] && MEM_MIB="${MAX_MEM_MIB}"
fi
if [ "${MEM_MIB}" -lt 1536 ]; then
    echo "ERROR: only ${AVAIL} MiB available; Denial needs at least 1536 MiB of guest RAM." >&2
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

# UI scale: Denial reads /etc/denial/outputs.conf in the guest disk (the image ships it as a template
# of comments only) when the guest user has no ~/.config/denial/outputs.conf; without a scale line
# every output runs at scale 1, which is tiny on a ~416 ppi panel. The guest's output is virtio-gpu's
# connector, Virtual-1. Our block goes at the end of that file, between markers, and is replaced on
# the next run; the rest of the file is left as it is. The disk is mounted for a moment before crosvm
# opens it. DENIAL_SCALE= (empty) leaves the disk alone.
DENIAL_SCALE="${DENIAL_SCALE-2}"
if [ -n "${DENIAL_SCALE}" ]; then
    # The loop device reads the image as the kernel, which SELinux keeps out of shell_data_file
    # (/data/local/tmp). KernelSU adds that one rule to the live policy, until the next reboot.
    [ -x /data/adb/ksud ] && /data/adb/ksud sepolicy patch \
        "allow kernel shell_data_file file { read write open getattr }" >/dev/null 2>&1 || true
    MNT="${STAGE}/rootfs-mnt"
    mkdir -p "${MNT}"
    if MOUNT_ERR="$(mount -t ext4 -o loop,rw "${STAGE}/denial-rootfs.img" "${MNT}" 2>&1)"; then
        OC="${MNT}/etc/denial/outputs.conf"
        mkdir -p "${MNT}/etc/denial"
        touch "${OC}"
        sed -i '/^# >>> run-denial.sh/,/^# <<< run-denial.sh/d' "${OC}"
        printf '# >>> run-denial.sh: the S24 panel through virtio-gpu, about 416 ppi\nVirtual-1=0,0\nscale=Virtual-1,%s\n# <<< run-denial.sh\n' "${DENIAL_SCALE}" >> "${OC}"
        chmod 0644 "${OC}"
        echo "==> Guest UI scale ${DENIAL_SCALE} (/etc/denial/outputs.conf)"
        for u in "${MNT}"/home/*/.config/denial/outputs.conf; do
            [ -e "$u" ] && echo "NOTE: ${u#${MNT}} exists in the guest and comes before /etc/denial/outputs.conf"
        done
        sync
        umount "${MNT}" || { echo "ERROR: could not unmount ${MNT}" >&2; exit 6; }
    else
        echo "WARNING: could not mount the guest disk to set the UI scale (${MOUNT_ERR}); booting without it"
    fi
fi
# Sound: virtio-snd on the phone's audio through AAudio (audioserver keeps running in
# switch-denial.sh). The guest kernel has the virtio sound driver; PipeWire plays on it. AUDIO=0 drops it.
AUDIO_ARGS=""
[ "${AUDIO:-1}" = "1" ] && AUDIO_ARGS="--virtio-mmio-snd --virtio-snd backend=aaudio"

rm -f "${STAGE}/crosvm.sock" "${STAGE}/logs/console.log" "${STAGE}/logs/sbsa.log" "${STAGE}/logs/crosvm.log"
echo "==> Denial on /dev/kvm: mem=${MEM_MIB} MiB (avail ${AVAIL}), vcpus=${VCPUS} on cores ${HOST_CPUS}"
# The phone's GPU through the amdgpu virtio native context, as run-s24.sh does for iOS: the
# guest runs radv-xclipse and zink on it. GPU=0 falls back to the 2D device (no compositor).
GPU="${GPU:-1}"
GPU_SPEC="backend=2d,displays=[[mode=windowed[${GUEST_W},${GUEST_H}]]]"
if [ "${GPU}" = "1" ]; then
    if ls /dev/dri/renderD* >/dev/null 2>&1; then
        # The guest's pages go to sgpu as userptr objects; no udmabuf is made.
        export CROSVM_NO_UDMABUF=1
        # Pre-shared pool for the amdgpu contexts' shmem (crosvm maps host blobs into a
        # virtio-mmio guest only from a pool made at boot). Comes out of --mem.
        export NCTX_DRM2KGSL_POOL_MB="${DRM_POOL_MB:-16}"
        GPU_SPEC="backend=virglrenderer,context-types=drm,udmabuf=true,displays=[[mode=windowed[${GUEST_W},${GUEST_H}]]]"
    else
        echo "WARNING: no /dev/dri/renderD* on this phone; booting with the 2D GPU (GPU=0)"
    fi
fi
# Real touchscreen and keys: virtio-input devices fed by the panel viewer (switch-denial.sh starts
# it first; crosvm connects to its sockets here). Without them the guest only has the VNC pointer.
INPUT_ARGS=""
if [ -S "${VIRTIO_TOUCH_SOCK:-}" ]; then
    INPUT_ARGS="${INPUT_ARGS} --input multi-touch[path=${VIRTIO_TOUCH_SOCK},width=${GUEST_W},height=${GUEST_H},name=s24-touchscreen]"
fi
if [ -S "${VIRTIO_KEYS_SOCK:-}" ]; then
    INPUT_ARGS="${INPUT_ARGS} --input keyboard[path=${VIRTIO_KEYS_SOCK},name=s24-keys]"
fi
[ -n "${INPUT_ARGS}" ] && echo "==> Touchscreen and keys from the panel viewer:${INPUT_ARGS}"
set -f   # the --gpu displays=[[...]] list must not be read as a glob
# Direct kernel boot (no firmware): the guest kernel has every virtio-mmio driver built in.
# This crosvm takes the kernel as the last positional argument (no --kernel flag).
CROSVM_PKVM=1 nohup setsid "${CROSVM}" run \
    --hypervisor kvm \
    --disable-sandbox \
    --mem "${MEM_MIB}" \
    --cpus "${VCPUS}" \
    --cpu-affinity "${AFF}" \
    --cpu-capacity "${CAP}" \
    ${CLUSTERS} \
    --virtio-mmio-edge-irq \
    --virtio-mmio-block "${STAGE}/denial-rootfs.img",ro=false \
    --virtio-mmio-gpu \
    --gpu "${GPU_SPEC}" \
    --virtio-mmio-input \
    ${INPUT_ARGS} \
    ${AUDIO_ARGS} \
    --vnc-server host=127.0.0.1,port="${VNC_PORT}",screen=gpu-0 \
    --serial type=file,path="${STAGE}/logs/console.log",hardware=serial,num=1,console=true \
    --socket "${STAGE}/crosvm.sock" \
    -p "root=/dev/vda rw rootwait console=ttyS0 loglevel=4 ${EXTRA_KERNEL_ARGS}" \
    ${EXTRA_CROSVM_ARGS} \
    "${STAGE}/Image" \
    > "${STAGE}/logs/crosvm.log" 2>&1 < /dev/null &
echo $! > "${STAGE}/crosvm.pid"
set +f
echo "${CROSVM}" > "${STAGE}/crosvm.path"
sleep 2
if kill -0 "$(cat "${STAGE}/crosvm.pid")" 2>/dev/null; then
    echo "==> crosvm is running (pid $(cat "${STAGE}/crosvm.pid")). Serial: ${STAGE}/logs/console.log"
else
    echo "ERROR: crosvm exited:" >&2; tail -n 30 "${STAGE}/logs/crosvm.log" >&2; exit 5
fi
