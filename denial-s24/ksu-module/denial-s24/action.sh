#!/system/bin/sh
# SPDX-License-Identifier: Apache-2.0
# KernelSU Action button for the Denial Mobile VM on the Galaxy S24 (pKVM).
# TAKEOVER=1 (settings.conf): One UI goes down and Denial gets the panel (switch-denial.sh);
#   Vol+ and Vol- held 1.5 s stop Denial and bring One UI back.
# TAKEOVER=0: One UI keeps the panel; Denial's screen is on 127.0.0.1:5900 (VNC, this phone only).
#   VM off: imports Image and denial-rootfs.img.gz from Download/denial-s24, then boots Denial.
#   VM on:  shows the state; within 5 s Vol+ puts it on the panel, Vol- shuts it down.
export PATH="/data/adb/ksu/bin:/system/bin:/vendor/bin:/sbin:${PATH}"
MODDIR="${0%/*}"
STAGE=/data/local/tmp/denial-s24
IOS_STAGE=/data/local/tmp/oneos-ios
VNC_PORT=5900
. "${MODDIR}/settings.conf"
CROSVM="${CROSVM_PATH:-${IOS_STAGE}/crosvm}"
TAKEOVER="${TAKEOVER:-0}"
export STAGE CROSVM MEM_MIB MAX_MEM_MIB HOST_RESERVE_MIB HOST_CPUS VNC_PORT GPU
mkdir -p "${STAGE}/logs"

echo "=========================================="
echo "  Denial Mobile · Galaxy S24 (pKVM)"
echo "=========================================="
[ -c /dev/kvm ] || { echo "ERROR: /dev/kvm 없음"; exit 1; }
[ -x "${CROSVM}" ] || { echo "ERROR: crosvm 없음 (${CROSVM}). oneos-ios-s24 모듈이 필요함."; exit 4; }

# A pid file counts only while its pid is still a crosvm (pids get reused after a reboot or a crash).
crosvm_alive() {
    [ -f "$1" ] || return 1
    pid="$(cat "$1" 2>/dev/null)"
    [ -n "${pid}" ] && kill -0 "${pid}" 2>/dev/null || return 1
    tr '\0' ' ' < "/proc/${pid}/cmdline" 2>/dev/null | grep -q crosvm
}
take_panel() {
    [ -x "${IOS_STAGE}/oneos-ios-drm" ] || { echo "ERROR: ${IOS_STAGE}/oneos-ios-drm 없음 (oneos-ios-s24 모듈 필요)"; exit 8; }
    echo "돌아오기: Vol+ 와 Vol- 를 1.5초 (Denial이 꺼지고 원 UI가 20~30초 뒤 돌아옴)."
    echo "실패하면 원 UI로 돌아옴. 이유는 logs/switch.log"
    BOOT_VM="$1" WAIT_DISPLAY=1 nohup setsid sh "${STAGE}/switch-denial.sh" > "${STAGE}/logs/switch.log" 2>&1 < /dev/null &
    sleep 2
    exit 0
}
vnc_up() { grep -qiE ":$(printf '%04X' "${VNC_PORT}") 00000000:0000 0A" /proc/net/tcp 2>/dev/null; }
how_to_view() {
    echo "화면 보기: VNC 뷰어 앱에서 127.0.0.1 포트 ${VNC_PORT} (비밀번호 없음)."
    echo "이 폰 안에서만 열림. 처음 켜면 Denial 설정 화면에서 계정을 만듦."
}

VM_UP=0
crosvm_alive "${STAGE}/crosvm.pid" && VM_UP=1

if [ "${VM_UP}" = "1" ]; then
    echo "Denial 켜져 있음 (pid $(cat "${STAGE}/crosvm.pid"))."
    vnc_up && how_to_view || echo "VNC 화면이 아직 안 열림."
    echo ""
    echo "--- console.log 마지막 15줄 ---"
    tail -n 15 "${STAGE}/logs/console.log" 2>/dev/null
    echo ""
    if command -v getevent >/dev/null 2>&1; then
        echo "5초 안에 Vol+ 는 패널로 넘김, Vol- 는 Denial을 끔. 그냥 두면 그대로 둠."
        KEY="$(timeout 5 getevent -l 2>/dev/null | grep -m1 -E 'KEY_VOLUME(UP|DOWN).*DOWN' || true)"
        case "${KEY}" in *VOLUMEUP*) echo "패널로 넘기는 중... 화면이 잠깐 꺼짐."; take_panel 0 ;; esac
        if [ -n "${KEY}" ]; then
            "${CROSVM}" stop "${STAGE}/crosvm.sock" >/dev/null 2>&1 || true
            sleep 2
            kill -0 "$(cat "${STAGE}/crosvm.pid")" 2>/dev/null && kill "$(cat "${STAGE}/crosvm.pid")"
            echo "Denial 끔."
        fi
    fi
    exit 0
fi

# 1. Files you copied to Download/denial-s24.
if [ -f "${IMPORT_DIR}/Image" ]; then
    mv -f "${IMPORT_DIR}/Image" "${STAGE}/Image" && echo "가져옴: Image"
fi
if [ -f "${IMPORT_DIR}/denial-rootfs.img.gz" ]; then
    echo "denial-rootfs.img.gz 푸는 중 (몇 분 걸림)..."
    if busybox zcat "${IMPORT_DIR}/denial-rootfs.img.gz" > "${STAGE}/denial-rootfs.img.new"; then
        mv -f "${STAGE}/denial-rootfs.img.new" "${STAGE}/denial-rootfs.img"
        rm -f "${IMPORT_DIR}/denial-rootfs.img.gz"
        echo "가져옴: denial-rootfs.img"
    else
        rm -f "${STAGE}/denial-rootfs.img.new"
        echo "ERROR: denial-rootfs.img.gz 를 풀지 못함 (파일이 다 받아졌는지 확인)"; exit 5
    fi
fi
# The guest grows its filesystem to the file's size at boot; extending keeps it sparse.
# Sizes are compared in awk: the shell's arithmetic is 32-bit and 24 GiB overflows to 0.
if [ -f "${STAGE}/denial-rootfs.img" ]; then
    have=$(stat -c %s "${STAGE}/denial-rootfs.img")
    if awk -v h="${have}" -v g="${DISK_GB}" 'BEGIN { exit !(h < g * 1073741824) }'; then
        truncate -s "${DISK_GB}G" "${STAGE}/denial-rootfs.img"
    fi
fi

MISSING=""
for f in Image denial-rootfs.img run-denial.sh switch-denial.sh; do
    [ -f "${STAGE}/${f}" ] || MISSING="${MISSING} ${f}"
done
if [ -n "${MISSING}" ]; then
    echo "ERROR: 아직 없는 파일:${MISSING}"
    echo "CI에서 받은 Image 와 denial-rootfs.img.gz 를 내장 저장소 Download/denial-s24 에 넣고 다시 누르세요."
    exit 4
fi

# Safety: the iOS VM pins its RAM and owns the panel; don't start next to it.
if crosvm_alive "${IOS_STAGE}/crosvm.pid"; then
    echo "iOS VM이 켜져 있어서 Denial을 띄우지 않음 (pid $(cat "${IOS_STAGE}/crosvm.pid")). iOS를 먼저 끄세요."
    exit 0
fi
# 2a. Stage 3: One UI down first (so the guest RAM is measured without it), boot, take the panel.
if [ "${TAKEOVER}" = "1" ]; then
    echo "원 UI를 내리고 Denial 부팅 중... 화면이 한동안 꺼져 있음."
    take_panel 1
fi
# 2b. Boot in the background; One UI stays as it is.
echo "Denial 부팅 중 (원 UI는 그대로)..."
sh "${STAGE}/run-denial.sh" > "${STAGE}/logs/run.log" 2>&1 || { cat "${STAGE}/logs/run.log"; exit 6; }
i=0
while [ "${i}" -lt 30 ]; do
    vnc_up && break
    kill -0 "$(cat "${STAGE}/crosvm.pid")" 2>/dev/null || { echo "ERROR: crosvm이 꺼짐:"; tail -n 20 "${STAGE}/logs/crosvm.log"; exit 7; }
    sleep 1; i=$((i + 1))
done
if vnc_up; then
    how_to_view
    echo "Denial 화면이 뜨기까지 1~2분 걸릴 수 있음. 그 전엔 콘솔 글자만 보일 수 있음."
else
    echo "VNC가 아직 안 열림. 잠시 뒤 Action을 다시 눌러 상태를 보세요."
fi
echo "로그: ${STAGE}/logs/console.log, crosvm.log"
exit 0
