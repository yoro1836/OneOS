#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
# Put the OneOS iOS screen on the Galaxy S24 panel (Exynos 2400, exynos-drm / DECON).
# Port of ios/scripts/oneos-ios-switch.sh (S25). Same idea, same helper binary:
#   1. stop SurfaceFlinger and Samsung's composer service so DRM is free,
#   2. run oneos-ios-drm, which reads the guest screen from crosvm's VNC on 127.0.0.1
#      and draws it on /dev/dri/card0, and passes touch and keys back,
#   3. hold Vol+ and Vol- for 1.5 s to stop iOS and give the panel back to One UI
#      (as OneOS does; --keep-vm leaves the VM running so you can switch back later).
# boot-s24-kvm.sh runs this by default right after starting the VM.
# Works with no virtio-gpu, so it is the display path until the Xclipse GPU path lands.
# What changed for Exynos: the composer service name (found at run time, never guessed),
# a refusal to touch DRM unless that service really stopped, and no Gunyah/Adreno waits.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"
STAGE="/data/local/tmp/oneos-ios"
VNC_PORT="${ONEOS_IOS_VNC_PORT:-5900}"
MODE="${ONEOS_IOS_SWITCH_MODE:-fast}"   # fast | freeze | full (as upstream)
PUSH=0
DETACH=1
WAIT_DISPLAY=1
KEEP_VM=0
PUSH_SCRIPT=1

usage() {
    cat <<'EOF'
Usage: ios-s24/scripts/oneos-ios-s24-switch.sh [options]
  --mode fast|freeze|full   One UI background handling (default: fast = display only)
  --no-wait                 Take the panel without waiting for the VM's VNC screen
  --keep-vm                 On Vol+ Vol-, give the panel back but keep iOS running
  --foreground              Stay attached to adb (default: detached, safe to unplug)
  --port PORT               VNC port on the phone (default 5900)
  --push                    Push out/ios/display/oneos-ios-drm first
Return to One UI: hold Vol+ and Vol- for 1.5 s.
If that ever fails: adb shell su -c 'pkill -f oneos-ios-drm' (One UI comes back).
EOF
}

while [ $# -gt 0 ]; do
    case "$1" in
        --push) PUSH=1; shift ;;
        --foreground) DETACH=0; shift ;;
        --no-wait) WAIT_DISPLAY=0; shift ;;
        --keep-vm) KEEP_VM=1; shift ;;
        --no-push-script) PUSH_SCRIPT=0; shift ;;
        --port) VNC_PORT="$2"; shift 2 ;;
        --mode) MODE="$2"; shift 2 ;;
        -h|--help) usage; exit 0 ;;
        *) echo "ERROR: unknown arg: $1" >&2; usage >&2; exit 2 ;;
    esac
done
case "${MODE}" in fast|freeze|full) ;; *) echo "ERROR: bad --mode ${MODE}" >&2; exit 2 ;; esac

if [ "${PUSH}" = "1" ]; then
    BIN="${REPO_ROOT}/out/ios/display/oneos-ios-drm"
    [ -f "${BIN}" ] || { echo "ERROR: missing ${BIN} (CI artifact)" >&2; exit 1; }
    adb push "${BIN}" /data/local/tmp/oneos-drm.tmp >/dev/null
    adb shell "su -c 'mv /data/local/tmp/oneos-drm.tmp ${STAGE}/oneos-ios-drm && chmod 755 ${STAGE}/oneos-ios-drm'"
fi

DEV="${REPO_ROOT}/ios-s24/device"
if [ "${PUSH_SCRIPT}" = "1" ]; then
    adb push "${DEV}/switch-s24.sh" /data/local/tmp/oneos-switch.tmp >/dev/null
    adb shell "su -c 'mv /data/local/tmp/oneos-switch.tmp ${STAGE}/switch-s24.sh && chmod 755 ${STAGE}/switch-s24.sh'"
fi
ENVS="STAGE='${STAGE}' VNC_PORT='${VNC_PORT}' SWITCH_MODE='${MODE}' WAIT_DISPLAY='${WAIT_DISPLAY}' KEEP_VM='${KEEP_VM}'"
if [ "${DETACH}" = "1" ]; then
    adb shell "su -c \"${ENVS} nohup setsid sh ${STAGE}/switch-s24.sh >${STAGE}/logs/switch.log 2>&1 </dev/null &\""
    sleep 4
    adb shell "su -c 'cat ${STAGE}/logs/switch.log'"
else
    adb shell "su -c \"${ENVS} sh ${STAGE}/switch-s24.sh\""
fi
