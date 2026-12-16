#!/system/bin/sh
# SPDX-License-Identifier: Apache-2.0
# On-device panel takeover for OneOS iOS on the Galaxy S24 (port of upstream oneos-ios-switch).
# Stops SurfaceFlinger and Samsung's composer, draws the guest screen with upstream
# oneos-ios-drm, and gives One UI back on Vol+ Vol- (1.5 s) or when the VM exits.
# Settings come from the environment; everything has a default.
STAGE="${STAGE:-/data/local/tmp/oneos-ios}"
VNC_PORT="${VNC_PORT:-5900}"
SWITCH_MODE="${SWITCH_MODE:-fast}"
WAIT_DISPLAY="${WAIT_DISPLAY:-1}"
KEEP_VM="${KEEP_VM:-0}"
# BOOT_VM=1: no VM yet. Take One UI down first (apps frozen, SurfaceFlinger and the composer
# stopped), then run run-s24.sh, so the guest RAM is measured with One UI out of the way.
BOOT_VM="${BOOT_VM:-0}"
case "${SWITCH_MODE}" in fast|freeze|full) ;; *) echo "ERROR: bad SWITCH_MODE ${SWITCH_MODE}"; exit 2 ;; esac
FROZEN_PIDS=""
ORIG_SWAPPINESS="$(cat /proc/sys/vm/swappiness 2>/dev/null || echo 100)"

[ -x "${STAGE}/oneos-ios-drm" ] || { echo "ERROR: ${STAGE}/oneos-ios-drm missing (reinstall the module)"; exit 1; }
vm_up() { [ -f "${STAGE}/crosvm.pid" ] && kill -0 "$(cat "${STAGE}/crosvm.pid")" 2>/dev/null; }
vm_up || [ "${BOOT_VM}" = "1" ] || { echo "ERROR: no running VM (start iOS first)"; exit 1; }
[ "${BOOT_VM}" = "1" ] && vm_up && BOOT_VM=0

wait_display() {
    [ "${WAIT_DISPLAY}" = "1" ] || return 0
    echo "==> Waiting for the VM's screen on 127.0.0.1:${VNC_PORT} ..."
    ok=0
    for i in $(seq 1 "$1"); do
        if grep -Eq "panic\\(|Kernel data abort" "${STAGE}/logs/sbsa.log" "${STAGE}/logs/console.log" 2>/dev/null; then
            echo "ERROR: the guest panicked; panel left to One UI. See ${STAGE}/logs/sbsa.log"; exit 10
        fi
        vm_up || { echo "ERROR: the VM exited; see ${STAGE}/logs/crosvm.log"; exit 11; }
        if grep -qiE ":$(printf '%04X' "${VNC_PORT}") 00000000:0000 0A" /proc/net/tcp 2>/dev/null; then ok=1; break; fi
        sleep 1
    done
    [ "$ok" = "1" ] || { echo "ERROR: VNC screen never came up; panel left to One UI"; exit 20; }
}
[ "${BOOT_VM}" = "0" ] && wait_display 60

# Samsung Exynos composer: take the name from init, never guess.
COMPOSER_SVC=""
for c in vendor.hwcomposer-3 vendor.hwcomposer-3-0 vendor.hwcomposer-2-4 vendor.composer-hal-3-0; do
    [ "$(getprop init.svc.$c)" = "running" ] && { COMPOSER_SVC="$c"; break; }
done
[ -n "${COMPOSER_SVC}" ] || COMPOSER_SVC="$(getprop | sed -n 's/^\[init\.svc\.\([^]]*\)\]: \[running\]$/\1/p' | grep -m1 -E 'hwcomposer|display\.composer|graphics\.composer' || true)"
if [ -z "${COMPOSER_SVC}" ]; then
    echo "ERROR: no running composer service found; not touching the display."
    getprop | grep -iE 'init\.svc\..*(compos|hwc)' || true
    exit 30
fi
echo "${COMPOSER_SVC}" > "${STAGE}/composer.svc"

restore_oneui() {
    echo "==> Giving the panel back to One UI..."
    echo "${ORIG_SWAPPINESS}" > /proc/sys/vm/swappiness 2>/dev/null || true
    [ -n "${FROZEN_PIDS}" ] && kill -CONT ${FROZEN_PIDS} 2>/dev/null || true
    setprop ctl.start "${COMPOSER_SVC}" 2>/dev/null || true
    sleep 0.3
    setprop ctl.start surfaceflinger 2>/dev/null || true
    echo "==> One UI restored."
}
trap restore_oneui EXIT INT TERM

if [ "${BOOT_VM}" = "1" ] || [ "${SWITCH_MODE}" = "freeze" ] || [ "${SWITCH_MODE}" = "full" ]; then
    am kill-all 2>/dev/null || true
    FROZEN_PIDS="$(ps -A -o PID,USER,NAME | awk '
        NR==1 { next }
        $3 ~ /(crosvm|adbd|oneos-ios-drm|audioserver|surfaceflinger|system_server|zygote|ksud|magisk|kernelsu)/ { next }
        $2 ~ /^u0_a[0-9]+$/ || $3 == "com.sec.android.app.launcher" || $3 == "com.android.systemui" { printf "%s ", $1 }
    ')"
    [ -n "${FROZEN_PIDS}" ] && kill -STOP ${FROZEN_PIDS} 2>/dev/null || true
    [ "${SWITCH_MODE}" = "full" ] && echo 180 > /proc/sys/vm/swappiness 2>/dev/null || true
    echo 3 > /proc/sys/vm/drop_caches 2>/dev/null || true
fi

echo "==> Stopping surfaceflinger and ${COMPOSER_SVC}..."
setprop ctl.stop surfaceflinger
n=0
while [ "$n" -lt 25 ] && pidof surfaceflinger >/dev/null 2>&1; do n=$((n + 1)); sleep 0.1; done
pidof surfaceflinger >/dev/null 2>&1 && kill -9 $(pidof surfaceflinger) 2>/dev/null || true
setprop ctl.stop "${COMPOSER_SVC}"
n=0
while [ "$n" -lt 40 ] && [ "$(getprop init.svc.${COMPOSER_SVC})" != "stopped" ]; do n=$((n + 1)); sleep 0.1; done
if [ "$(getprop init.svc.${COMPOSER_SVC})" != "stopped" ]; then
    echo "ERROR: ${COMPOSER_SVC} did not stop; restoring."; exit 31
fi

# Samsung touch controller stays on when the composer is gone (same sysfs as S25).
[ -w /sys/class/sec/tsp/enabled ] && echo 2,1 > /sys/class/sec/tsp/enabled 2>/dev/null || true

if [ "${BOOT_VM}" = "1" ]; then
    echo "==> One UI is down; booting iOS..."
    sh "${STAGE}/run-s24.sh" || { echo "ERROR: iOS did not start (see above)"; exit 40; }
    wait_display 180
fi

echo "==> Drawing the iOS screen on the panel (hold Vol+ and Vol- 1.5 s to return)..."
# The panel is on whichever card has the DSI connector (card1 on the S24, not card0 as on the S25).
DRM_CARD="${DRM_CARD:-}"
if [ -z "${DRM_CARD}" ]; then
    c="$(ls /sys/class/drm 2>/dev/null | sed -n 's/^\(card[0-9]*\)-DSI-.*/\1/p' | head -n1)"
    DRM_CARD="/dev/dri/${c:-card0}"
fi
echo "==> Panel card: ${DRM_CARD}"
"${STAGE}/oneos-ios-drm" --host 127.0.0.1 --port "${VNC_PORT}" --drm "${DRM_CARD}" &
DRM_PID=$!
# The viewer keeps reconnecting if the VM goes away; end it then, so One UI comes back.
VM_PID="$(cat "${STAGE}/crosvm.pid")"
while kill -0 "${DRM_PID}" 2>/dev/null; do
    if ! kill -0 "${VM_PID}" 2>/dev/null; then
        echo "==> VM exited; ending the viewer."
        kill -TERM "${DRM_PID}" 2>/dev/null || true
        break
    fi
    sleep 1
done
wait "${DRM_PID}" 2>/dev/null || true
if [ "${KEEP_VM}" = "0" ] && kill -0 "${VM_PID}" 2>/dev/null; then
    echo "==> Stopping iOS..."
    CROSVM="$(cat "${STAGE}/crosvm.path" 2>/dev/null || echo "${STAGE}/crosvm")"
    case "${CROSVM}" in /data/data/cn.classfun.droidvm/*) export LD_LIBRARY_PATH=/data/data/cn.classfun.droidvm/usr/lib ;; esac
    "${CROSVM}" stop "${STAGE}/crosvm.sock" >/dev/null 2>&1 || true
    n=0; while [ "$n" -lt 20 ] && kill -0 "${VM_PID}" 2>/dev/null; do n=$((n + 1)); sleep 1; done
    kill -0 "${VM_PID}" 2>/dev/null && echo "WARNING: VM still running after crosvm stop (pid ${VM_PID})"
    [ -f "${STAGE}/hw-bridge.pid" ] && kill "$(cat "${STAGE}/hw-bridge.pid")" 2>/dev/null || true
fi
