#!/system/bin/sh
# SPDX-License-Identifier: Apache-2.0
# KernelSU Action button for OneOS iOS on the Galaxy S24 (pKVM).
#   1st press: imports images from Download/oneos-ios, then runs the PAC check and shows it here.
#   Later presses: boots iOS and hands it the panel (OneOS way). Vol- within 5 s re-runs the check.
#   While iOS runs with KEEP_VM=1: a press gives iOS the panel back.
export PATH="/data/adb/ksu/bin:/system/bin:/vendor/bin:/sbin:${PATH}"
MODDIR="${0%/*}"
STAGE=/data/local/tmp/oneos-ios
. "${MODDIR}/settings.conf"
CROSVM="${CROSVM_PATH:-${STAGE}/crosvm}"
export STAGE CROSVM MEM_MIB MAX_MEM_MIB HOST_RESERVE_MIB HOST_CPUS HW_BRIDGE GPU SWITCH_MODE KEEP_VM
mkdir -p "${STAGE}/logs"

echo "=========================================="
echo "  OneOS iOS · Galaxy S24 (pKVM)"
echo "=========================================="
[ -c /dev/kvm ] || { echo "ERROR: /dev/kvm 없음"; exit 1; }

# 1. Images you copied to Download/oneos-ios (same /data partition, so this is a move).
for f in os.img systemos.img app.img data.seed droidvm-disk.img; do
    if [ -f "${IMPORT_DIR}/${f}" ]; then
        mv -f "${IMPORT_DIR}/${f}" "${STAGE}/${f}" && echo "가져옴: ${f}"
    fi
done

# 2. PAC check (first press, or Vol- within 5 s).
probe() {
    echo ""
    echo "[PAC 확인] 코어 ${PACPROBE_CPUS} 에서 차례로 (코어마다 최대 20초)..."
    PACPROBE_DIR="${STAGE}/pacprobe" CROSVM="${CROSVM}" \
        sh "${STAGE}/pacprobe/run-pacprobe-kvm.sh" ${PACPROBE_CPUS} 2>&1 | tee "${STAGE}/logs/pacprobe.txt"
    touch "${STAGE}/pacprobe.done"
    echo ""
    if grep -q 'VERDICT usable' "${STAGE}/logs/pacprobe.txt" && ! grep -Eq 'cpu[0-9]+: .*(no verdict|VERDICT [^u])' "${STAGE}/logs/pacprobe.txt"; then
        echo "=> 모든 코어에서 PAC usable. Action을 한 번 더 누르면 iOS가 부팅됨."
    else
        echo "=> PAC가 안 되는 코어가 있음. 이 결과를 보내주세요 (logs/pacprobe.txt)."
    fi
}
if [ ! -f "${STAGE}/pacprobe.done" ]; then
    probe; exit 0
fi

VM_UP=0
[ -f "${STAGE}/crosvm.pid" ] && kill -0 "$(cat "${STAGE}/crosvm.pid")" 2>/dev/null && VM_UP=1

# Safety: never take the panel while the Denial VM runs, and only boot on an explicit Vol+.
DENIAL_PID=/data/local/tmp/denial-s24/crosvm.pid
if [ "${VM_UP}" = "0" ] && [ -f "${DENIAL_PID}" ] && kill -0 "$(cat "${DENIAL_PID}")" 2>/dev/null; then
    echo "Denial VM이 켜져 있어서 iOS를 띄우지 않음. Denial을 먼저 끄세요 (denial-s24 Action → Vol-)."
    exit 0
fi
if [ "${VM_UP}" = "0" ] && command -v getevent >/dev/null 2>&1; then
    echo "5초 안에 Vol+ 를 누르면 원 UI를 내리고 iOS 부팅. Vol- 는 PAC 확인 다시. 그냥 두면 아무것도 안 함."
    KEY="$(timeout 5 getevent -l 2>/dev/null | grep -m1 -E 'KEY_VOLUME(UP|DOWN).*DOWN' || true)"
    case "${KEY}" in
        *KEY_VOLUMEUP*) ;;
        *KEY_VOLUMEDOWN*) probe; exit 0 ;;
        *) echo "취소함."; exit 0 ;;
    esac
fi

# 3. Everything there?
MISSING=""
for f in edk2-gunyah.fd oneos-ios-drm run-s24.sh switch-s24.sh droidvm-disk.img os.img systemos.img app.img data.seed; do
    [ -f "${STAGE}/${f}" ] || MISSING="${MISSING} ${f}"
done
[ -x "${CROSVM}" ] || MISSING="${MISSING} crosvm(${CROSVM})"
if [ -n "${MISSING}" ]; then
    echo "ERROR: 아직 없는 파일:${MISSING}"
    echo "PC에서 만든 이미지를 내장 저장소 Download/oneos-ios 폴더에 복사한 뒤 다시 누르세요."
    exit 4
fi

# 4. Take One UI down first, then boot (so the guest RAM is measured with One UI out of the
#    way), then hand iOS the panel. All of it runs detached in switch-s24.sh.
if [ "${VM_UP}" = "0" ]; then
    echo "원 UI를 내리고 iOS 부팅 중... 화면이 한동안 꺼져 있음."
    echo "부팅이 실패하면 원 UI로 돌아옴. 이유는 logs/switch.log"
else
    echo "iOS가 이미 켜져 있음: 화면만 다시 넘김."
fi
echo "돌아오기: Vol+ 와 Vol- 를 1.5초."
BOOT_VM=1 WAIT_DISPLAY=1 nohup setsid sh "${STAGE}/switch-s24.sh" > "${STAGE}/logs/switch.log" 2>&1 < /dev/null &
sleep 2
exit 0
