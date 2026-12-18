#!/system/bin/sh
# SPDX-License-Identifier: Apache-2.0
# Stage 3: put Denial Mobile on the Galaxy S24 panel. Same takeover as the iOS port
# (ios-s24/device/switch-s24.sh): stops One UI's framework (zygote), SurfaceFlinger and Samsung's
# composer, draws the guest screen with oneos-ios-drm (from the oneos-ios-s24 module; it reads
# crosvm's VNC on 127.0.0.1, draws on the exynos-drm panel and sends touch and keys back), and
# gives One UI back on Vol+ Vol- (1.5 s) or when the VM exits.
# Settings come from the environment; everything has a default.
STAGE="${STAGE:-/data/local/tmp/denial-s24}"
DRM_VIEWER="${DRM_VIEWER:-/data/local/tmp/oneos-ios/oneos-ios-drm}"
VNC_PORT="${VNC_PORT:-5900}"
SWITCH_MODE="${SWITCH_MODE:-fast}"
WAIT_DISPLAY="${WAIT_DISPLAY:-1}"
KEEP_VM="${KEEP_VM:-0}"
# BOOT_VM=1: no VM yet. Take One UI down first (apps frozen, SurfaceFlinger and the composer
# stopped), then run run-denial.sh, so the guest RAM is measured with One UI out of the way.
BOOT_VM="${BOOT_VM:-0}"
case "${SWITCH_MODE}" in fast|freeze|full) ;; *) echo "ERROR: bad SWITCH_MODE ${SWITCH_MODE}"; exit 2 ;; esac
FROZEN_PIDS=""
ORIG_SWAPPINESS="$(cat /proc/sys/vm/swappiness 2>/dev/null || echo 100)"

[ -x "${DRM_VIEWER}" ] || { echo "ERROR: ${DRM_VIEWER} missing (install the oneos-ios-s24 module)"; exit 1; }
# Counts only while the pid is still a crosvm (pids get reused).
vm_up() {
    [ -f "${STAGE}/crosvm.pid" ] || return 1
    p="$(cat "${STAGE}/crosvm.pid" 2>/dev/null)"
    [ -n "$p" ] && kill -0 "$p" 2>/dev/null && grep -q crosvm "/proc/$p/cmdline" 2>/dev/null
}
vm_up || [ "${BOOT_VM}" = "1" ] || { echo "ERROR: no running VM (start Denial first)"; exit 1; }
[ "${BOOT_VM}" = "1" ] && vm_up && BOOT_VM=0

wait_display() {
    [ "${WAIT_DISPLAY}" = "1" ] || return 0
    echo "==> Waiting for the VM's screen on 127.0.0.1:${VNC_PORT} ..."
    ok=0
    for i in $(seq 1 "$1"); do
        if grep -q "Kernel panic" "${STAGE}/logs/console.log" 2>/dev/null; then
            echo "ERROR: the guest panicked; panel left to One UI. See ${STAGE}/logs/console.log"; exit 10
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

# One UI's framework (zygote, system_server) goes down with the panel and comes back after it,
# as on the oneios branch (oneos_switch.sh / return_to_oneui.sh). With only SurfaceFlinger stopped,
# system_server waited on it, its watchdog killed it, the framework came back twice without
# SurfaceFlinger and bootchecker rebooted the phone (last_kmsg: rescueparty_by_bootchecker R2).
FW_DOWN=0
ORIG_DISABLE_RESCUE="$(getprop persist.sys.disable_rescue)"
FW_LOOP_PID=""
WDOG_PID=""

DRM_PID=""
restore_oneui() {
    echo "==> Giving the panel back to One UI..."
    # The viewer holds the panel as DRM master; the composer cannot start while it lives.
    [ -n "${DRM_PID}" ] && kill -TERM "${DRM_PID}" 2>/dev/null || true
    echo "${ORIG_SWAPPINESS}" > /proc/sys/vm/swappiness 2>/dev/null || true
    [ -n "${FW_LOOP_PID}" ] && kill "${FW_LOOP_PID}" 2>/dev/null || true
    [ -n "${FROZEN_PIDS}" ] && kill -CONT ${FROZEN_PIDS} 2>/dev/null || true
    if [ -s "${STAGE}/backlight.saved" ]; then
        while read -r b v; do echo "$v" > "$b/brightness" 2>/dev/null; done < "${STAGE}/backlight.saved"
    fi
    setprop ctl.start "${COMPOSER_SVC}" 2>/dev/null || true
    sleep 0.3
    setprop ctl.start surfaceflinger 2>/dev/null || true
    if [ "${FW_DOWN}" = "1" ]; then
        n=0; while [ "$n" -lt 50 ] && ! pidof surfaceflinger >/dev/null 2>&1; do n=$((n + 1)); sleep 0.1; done
        setprop sys.rescue_boot_count 0 2>/dev/null || true
        setprop crashrecovery.rescue_boot_count 0 2>/dev/null || true
        # The feeder stops before system_server opens the softdog again ("V" was its last write).
        [ -n "${WDOG_PID}" ] && kill "${WDOG_PID}" 2>/dev/null || true
        # Android boots into safe mode if Vol- is still down when system_server starts, and the
        # way back is Vol+ and Vol- held together: give the keys time to come up first.
        sleep 3
        setprop persist.sys.safemode 0 2>/dev/null || true
        echo "==> Starting One UI's framework (zygote); One UI takes 20-30 s to come back..."
        setprop ctl.start zygote 2>/dev/null || true
        [ -n "$(getprop init.svc.zygote_secondary)" ] && setprop ctl.start zygote_secondary 2>/dev/null || true
        # RescueParty back to how it was once One UI has had time to boot.
        nohup sh -c "sleep 180; if [ -n '${ORIG_DISABLE_RESCUE}' ]; then setprop persist.sys.disable_rescue '${ORIG_DISABLE_RESCUE}'; else setprop persist.sys.disable_rescue false; fi" </dev/null >/dev/null 2>&1 &
    fi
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

# --- One UI's framework down (oneios branch, oneos_switch.sh [1/6] and [4b/6]) ---
echo "==> Stopping One UI's framework (zygote, system_server)..."
setprop persist.sys.disable_rescue true
setprop sys.rescue_boot_count 0
setprop crashrecovery.rescue_boot_count 0
[ "$(getprop persist.sys.disable_rescue)" = true ] || echo "WARNING: persist.sys.disable_rescue did not take"
# Samsung's software watchdog: One UI's system_server keeps it open and feeds it (on the S24
# Exynos /dev/watchdog1, beside the kernel's busy /dev/watchdog). Record the node(s) before
# system_server goes, then feed them with "V" (ping and magic close) for the session, or the
# kernel panics "Software Watchdog Timer expired 100s".
WDOG_NODES="$(for p in $(pidof system_server); do for fd in /proc/$p/fd/*; do
    t=$(readlink "$fd" 2>/dev/null); case "$t" in /dev/watchdog*|/dev/softdog*) echo "$t" ;; esac
done; done 2>/dev/null | sort -u)"
for nd in /dev/watchdog* /dev/softdog*; do
    case "$nd" in /dev/watchdog|/dev/softdog) continue ;; esac
    [ -c "$nd" ] && [ "$(stat -c %g "$nd" 2>/dev/null)" = 1000 ] && WDOG_NODES="${WDOG_NODES} $nd"
done
[ -c /dev/softdog ] && WDOG_NODES="${WDOG_NODES} /dev/softdog"
WDOG_NODES="$(echo ${WDOG_NODES} | tr ' ' '\n' | grep -v '^/dev/watchdog$' | sort -u | tr '\n' ' ')"
echo "==> Softdog node(s): ${WDOG_NODES:-none found}"
echo "${WDOG_NODES}" > "${STAGE}/softdog_nodes"
FW_DOWN=1
setprop ctl.stop zygote
[ -n "$(getprop init.svc.zygote_secondary)" ] && setprop ctl.stop zygote_secondary
kill -9 $(pidof system_server) 2>/dev/null || true
nohup sh -c "L='${STAGE}/logs/softdog.log'; : > \"\$L\"; while true; do for w in ${WDOG_NODES}; do
    [ -c \"\$w\" ] || continue
    printf V > \"\$w\" 2>>\"\$L\" || echo \"\$(date +%T) \$w refused\" >> \"\$L\"
done; sleep 5; done" </dev/null >/dev/null 2>&1 &
WDOG_PID=$!
# Samsung's init can start zygote again (the composer's onrestart, other services): keep it down.
# Same for SurfaceFlinger, the boot animation and the composer (onelinux.sh keeps all of them
# down): a composer that init brings back takes DRM master from the viewer.
nohup sh -c "while true; do for s in zygote zygote_secondary surfaceflinger bootanim ${COMPOSER_SVC}; do case \"\$(getprop init.svc.\$s)\" in running|restarting) setprop ctl.stop \$s ;; esac; done; sleep 0.5; done" </dev/null >/dev/null 2>&1 &
FW_LOOP_PID=$!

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

# Backlight: on the iOS side oneos-hw-bridge drives it; here nobody does, and with One UI and the
# composer gone it can sit at 0 and hide a working picture (onelinux.sh sets it to half then).
# The old values are kept and put back on return.
: > "${STAGE}/backlight.saved"
for b in /sys/class/backlight/*; do
    [ -w "$b/brightness" ] || continue
    cur="$(cat "$b/brightness" 2>/dev/null)"; max="$(cat "$b/max_brightness" 2>/dev/null)"
    echo "${b} ${cur}" >> "${STAGE}/backlight.saved"
    echo "==> Backlight ${b##*/}: ${cur}/${max}"
    if [ -n "${max}" ] && [ "${cur:-0}" -lt $((max / 2)) ]; then
        echo $((max / 2)) > "$b/brightness" 2>/dev/null && echo "==> Backlight ${b##*/} set to $((max / 2))"
    fi
done

echo "==> Drawing Denial on the panel (hold Vol+ and Vol- 1.5 s to return)..."
# The panel is on whichever card has the DSI connector (card1 on the S24, not card0 as on the S25).
DRM_CARD="${DRM_CARD:-}"
if [ -z "${DRM_CARD}" ]; then
    c="$(ls /sys/class/drm 2>/dev/null | sed -n 's/^\(card[0-9]*\)-DSI-.*/\1/p' | head -n1)"
    DRM_CARD="/dev/dri/${c:-card0}"
fi
echo "==> Panel card: ${DRM_CARD}"
# Kernel log for this session (DECON/DSI errors scroll out of dmesg fast under sgpu's noise).
dmesg -w > "${STAGE}/logs/kmsg.log" 2>&1 &
KMSG_PID=$!
# The viewer goes up before the VM: it listens on the touch and key sockets that crosvm's
# virtio-input devices connect to when the VM starts (a real touchscreen and real keys in the
# guest), and keeps retrying the VNC screen until the guest draws.
TOUCH_SOCK="${STAGE}/touch.sock"
KEYS_SOCK="${STAGE}/keys.sock"
rm -f "${TOUCH_SOCK}" "${KEYS_SOCK}"
"${DRM_VIEWER}" --host 127.0.0.1 --port "${VNC_PORT}" --drm "${DRM_CARD}" \
    --touch-sock "${TOUCH_SOCK}" --keys-sock "${KEYS_SOCK}" --touch-size "${GUEST_W:-1080}x${GUEST_H:-2340}" &
DRM_PID=$!
# 5 s in: who holds the panel card, and what DRM thinks is on the CRTC and planes.
( sleep 5; D="${STAGE}/logs/drm-state.log"; : > "$D"
  echo "== DRM holders" >> "$D"
  for p in /proc/[0-9]*; do for f in "$p"/fd/*; do case "$(readlink "$f" 2>/dev/null)" in /dev/dri/card*)
      echo "${p#/proc/} $(tr '\0' ' ' < "$p/cmdline") $(readlink "$f")" >> "$D";; esac; done; done 2>/dev/null
  mount | grep -q debugfs || mount -t debugfs debugfs /sys/kernel/debug 2>/dev/null
  for st in /sys/kernel/debug/dri/*/state; do echo "== $st" >> "$D"; cat "$st" >> "$D" 2>&1; done
  for b in /sys/class/backlight/*; do echo "== ${b##*/} $(cat "$b/brightness")/$(cat "$b/max_brightness") bl_power=$(cat "$b/bl_power" 2>/dev/null)" >> "$D"; done
  for c in /sys/class/drm/card*-DSI-*; do echo "== ${c##*/} status=$(cat "$c/status") enabled=$(cat "$c/enabled") dpms=$(cat "$c/dpms" 2>/dev/null)" >> "$D"; done
) &
n=0; while [ "$n" -lt 30 ] && ! { [ -S "${TOUCH_SOCK}" ] && [ -S "${KEYS_SOCK}" ]; }; do n=$((n + 1)); sleep 0.1; done

if [ "${BOOT_VM}" = "1" ]; then
    echo "==> One UI is down; booting Denial..."
    VIRTIO_TOUCH_SOCK="${TOUCH_SOCK}" VIRTIO_KEYS_SOCK="${KEYS_SOCK}" sh "${STAGE}/run-denial.sh" \
        || { echo "ERROR: Denial did not start (see above)"; exit 40; }
    wait_display 180
fi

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
kill "${KMSG_PID}" 2>/dev/null || true
if [ "${KEEP_VM}" = "0" ] && kill -0 "${VM_PID}" 2>/dev/null; then
    echo "==> Stopping Denial..."
    CROSVM="$(cat "${STAGE}/crosvm.path" 2>/dev/null || echo "${STAGE}/crosvm")"
    case "${CROSVM}" in /data/data/cn.classfun.droidvm/*) export LD_LIBRARY_PATH=/data/data/cn.classfun.droidvm/usr/lib ;; esac
    "${CROSVM}" stop "${STAGE}/crosvm.sock" >/dev/null 2>&1 || true
    n=0; while [ "$n" -lt 20 ] && kill -0 "${VM_PID}" 2>/dev/null; do n=$((n + 1)); sleep 1; done
    kill -0 "${VM_PID}" 2>/dev/null && echo "WARNING: VM still running after crosvm stop (pid ${VM_PID})"
fi
