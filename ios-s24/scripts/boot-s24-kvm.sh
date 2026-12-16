#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
# Boot OneOS iOS (native-EL1 XNU) on a Galaxy S24 (Exynos 2400) over pKVM (/dev/kvm).
# Port of ios/scripts/boot-s25-gunyah.sh. The crosvm is Droid-VM's (the CI build from
# ios-s24/crosvm/build.sh, or the one inside the DroidVM app with --device-crosvm).
#
# Differences from the S25/Gunyah script, all on the host side:
#   - --hypervisor kvm; no gunyah host modules, no gh_hugepage pool, no droidvm-shim,
#     no --protected-vm-pseudo-unprotected / --prepare-lend-mthp-mode.
#   - Guest RAM comes from ordinary memory, so it is sized from MemAvailable.
#   - vCPUs are pinned to the A720/X4 cores; capacities and clusters are read from sysfs.
#   - Default is the OneOS way: One UI's SurfaceFlinger and composer stop and iOS is drawn
#     straight on the panel through DRM/KMS (oneos-ios-s24-switch.sh, called at the end).
#     Hold Vol+ and Vol- 1.5 s to stop iOS and get One UI back.
#   - GPU (default on, --no-gpu turns it off): virtio-gpu with the amdgpu native context on
#     Samsung's sgpu (Xclipse 940); the guest's Metal plugin runs RADV-Darwin on it. The guest
#     screen is then virtio-gpu scanout gpu-0 (simplefb without the GPU). crosvm hands it to
#     the panel drawer over a VNC socket on 127.0.0.1 only; nothing is reachable from Wi-Fi
#     (crosvm's own default would be 0.0.0.0). crosvm --kms-display (zero-copy, as on the S25)
#     is a later step.
#   - --vnc is a debug flag: One UI stays on the panel and you look through adb forward.
# Logs land in /data/local/tmp/oneos-ios/logs/ on the phone.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"
STAGE="/data/local/tmp/oneos-ios"

MEM_MIB="${MEM_MIB:-0}"              # 0 = auto from MemAvailable
MAX_MEM_MIB="${MAX_MEM_MIB:-4096}"   # S24 has 8 GiB; One UI keeps running in VNC mode
HOST_RESERVE_MIB="${HOST_RESERVE_MIB:-2048}"
HOST_CPUS="${HOST_CPUS:-5 6 7 8}"    # Exynos 2400: 0-3 A520, 4-6 A720 2.6 GHz, 7-8 A720 2.9 GHz, 9 X4
GUEST_W="${GUEST_W:-1080}"
GUEST_H="${GUEST_H:-2340}"
VNC_PORT="${VNC_PORT:-5900}"
IMAGES=1
HW_BRIDGE=0
GPU="${GPU:-1}"
VNC_DEBUG=0
SWITCH_MODE="${ONEOS_IOS_SWITCH_MODE:-fast}"
PUSH=1
DEVICE_CROSVM=""
EXTRA_CROSVM_ARGS="${EXTRA_CROSVM_ARGS:-}"
KEEP_VM=0

usage() {
    cat <<'EOF'
Usage: ios-s24/scripts/boot-s24-kvm.sh [options]
  --mem MiB              Guest RAM (default: auto, up to --max-mem)
  --max-mem MiB          Auto ceiling (default 4096)
  --host-cpus "5 6 7 8"  Physical cores for the vCPUs, one per vCPU (default 5 6 7 8)
  --device-crosvm PATH   Use a crosvm already on the phone (e.g. the DroidVM app's)
  --mode fast|freeze|full  One UI handling while iOS has the panel (default fast)
  --keep-vm              Keep iOS running after Vol+ Vol- gives the panel back to One UI
  --vnc                  Debug: leave One UI on the panel, view iOS over adb forward + VNC
  --no-images            Boot the firmware and XNU without the iOS disks (serial test)
  --hw-bridge            Start upstream oneos-hw-bridge (brightness, battery, thermal, haptics,
                         buttons). Best with the panel switch; motion sensors stay off on Exynos.
  --no-gpu               No Xclipse GPU for iOS (simple framebuffer only)
  --no-push              Do not push crosvm, firmware or boot disk again
  -h, --help
Images (os.img systemos.img app.img data.seed) must already be on the phone:
ios/scripts/stage-images.sh (upstream, unchanged) pushes the ones you built yourself.
EOF
}

while [ $# -gt 0 ]; do
    case "$1" in
        --mem) MEM_MIB="$2"; shift 2 ;;
        --max-mem) MAX_MEM_MIB="$2"; shift 2 ;;
        --host-cpus) HOST_CPUS="$2"; shift 2 ;;
        --device-crosvm) DEVICE_CROSVM="$2"; shift 2 ;;
        --no-images) IMAGES=0; shift ;;
        --vnc) VNC_DEBUG=1; shift ;;
        --keep-vm) KEEP_VM=1; shift ;;
        --mode) SWITCH_MODE="$2"; shift 2 ;;
        --hw-bridge) HW_BRIDGE=1; shift ;;
        --no-gpu) GPU=0; shift ;;
        --no-push) PUSH=0; shift ;;
        -h|--help) usage; exit 0 ;;
        *) echo "ERROR: unknown arg: $1" >&2; usage >&2; exit 2 ;;
    esac
done

OUT="${REPO_ROOT}/out"
CROSVM="${OUT}/ios-s24/crosvm/crosvm-android-arm64"
EDK2="${OUT}/ios/edk2/edk2-gunyah-release-ecam.fd"   # upstream firmware, unchanged
BOOT_DISK="${OUT}/ios/efi/droidvm-disk.img"         # upstream boot disk, unchanged
DRM_BIN="${OUT}/ios/display/oneos-ios-drm"          # upstream helper, unchanged
HW_BIN="${OUT}/ios/hw/oneos-hw-bridge"              # upstream bridge, unchanged
HW_BUTTONS="${REPO_ROOT}/ios/hw/buttons-input.json"

echo "==> Checking ADB, root and /dev/kvm..."
adb shell 'su -c id' | grep -q 'uid=0' || { echo "ERROR: no root shell on the phone." >&2; exit 1; }
adb shell "su -c 'test -c /dev/kvm'" || { echo "ERROR: /dev/kvm is missing." >&2; exit 1; }
adb shell "su -c 'mkdir -p ${STAGE}/logs'"

if [ "${PUSH}" = "1" ]; then
    for f in "${EDK2}" "${BOOT_DISK}"; do
        [ -f "$f" ] || { echo "ERROR: missing build artifact: $f" >&2; exit 1; }
    done
    if [ -z "${DEVICE_CROSVM}" ]; then
        [ -f "${CROSVM}" ] || { echo "ERROR: missing ${CROSVM} (CI artifact) or pass --device-crosvm" >&2; exit 1; }
        adb push "${CROSVM}" /data/local/tmp/oneos-crosvm.tmp >/dev/null
        adb shell "su -c 'mv /data/local/tmp/oneos-crosvm.tmp ${STAGE}/crosvm && chmod 755 ${STAGE}/crosvm'"
    fi
    adb push "${EDK2}" /data/local/tmp/oneos-edk2.tmp >/dev/null
    adb push "${BOOT_DISK}" /data/local/tmp/oneos-disk.tmp >/dev/null
    adb shell "su -c 'mv /data/local/tmp/oneos-edk2.tmp ${STAGE}/edk2-gunyah.fd && mv /data/local/tmp/oneos-disk.tmp ${STAGE}/droidvm-disk.img'"
    if [ "${HW_BRIDGE}" = "1" ]; then
        [ -f "${HW_BIN}" ] || { echo "ERROR: missing ${HW_BIN} (CI artifact)" >&2; exit 1; }
        adb push "${HW_BIN}" /data/local/tmp/oneos-hw.tmp >/dev/null
        adb push "${HW_BUTTONS}" /data/local/tmp/oneos-buttons.tmp >/dev/null
        adb shell "su -c 'mv /data/local/tmp/oneos-hw.tmp ${STAGE}/oneos-hw-bridge && chmod 755 ${STAGE}/oneos-hw-bridge && mv /data/local/tmp/oneos-buttons.tmp ${STAGE}/buttons-input.json'"
    fi
    if [ -f "${DRM_BIN}" ]; then
        adb push "${DRM_BIN}" /data/local/tmp/oneos-drm.tmp >/dev/null
        adb shell "su -c 'mv /data/local/tmp/oneos-drm.tmp ${STAGE}/oneos-ios-drm && chmod 755 ${STAGE}/oneos-ios-drm'"
    fi
fi
CROSVM_ON_DEVICE="${DEVICE_CROSVM:-${STAGE}/crosvm}"
if [ "${VNC_DEBUG}" = "0" ]; then
    adb shell "su -c 'test -x ${STAGE}/oneos-ios-drm'" || { echo "ERROR: ${STAGE}/oneos-ios-drm missing on the phone (CI artifact ${DRM_BIN}); or use --vnc" >&2; exit 1; }
fi

# The on-device scripts live in ios-s24/device/ (the KernelSU module ships the same files).
DEV="${REPO_ROOT}/ios-s24/device"
for f in run-s24.sh switch-s24.sh; do
    adb push "${DEV}/${f}" "/data/local/tmp/oneos-${f}.tmp" >/dev/null
    adb shell "su -c 'mv /data/local/tmp/oneos-${f}.tmp ${STAGE}/${f} && chmod 755 ${STAGE}/${f}'"
done
ENVS="STAGE='${STAGE}' CROSVM='${CROSVM_ON_DEVICE}' MEM_MIB='${MEM_MIB}' MAX_MEM_MIB='${MAX_MEM_MIB}'"
ENVS="${ENVS} HOST_RESERVE_MIB='${HOST_RESERVE_MIB}' HOST_CPUS='${HOST_CPUS}' IMAGES='${IMAGES}'"
ENVS="${ENVS} HW_BRIDGE='${HW_BRIDGE}' GPU='${GPU}' GUEST_W='${GUEST_W}' GUEST_H='${GUEST_H}' VNC_PORT='${VNC_PORT}'"
ENVS="${ENVS} EXTRA_CROSVM_ARGS='${EXTRA_CROSVM_ARGS}'"
adb shell "su -c \"${ENVS} sh ${STAGE}/run-s24.sh\""
echo "==> Serial log:   adb shell su -c 'tail -f ${STAGE}/logs/sbsa.log'"
if [ "${VNC_DEBUG}" = "1" ]; then
    echo "==> VNC debug:    adb forward tcp:${VNC_PORT} tcp:${VNC_PORT}  (then a VNC viewer on localhost:${VNC_PORT})"
    echo "==> Stop:         adb shell su -c '${CROSVM_ON_DEVICE} stop ${STAGE}/crosvm.sock'"
else
    SWITCH_EXTRA=""
    [ "${KEEP_VM}" = "1" ] && SWITCH_EXTRA="--keep-vm"
    exec bash "${SCRIPT_DIR}/oneos-ios-s24-switch.sh" --no-push-script --mode "${SWITCH_MODE}" --port "${VNC_PORT}" ${SWITCH_EXTRA}
fi
