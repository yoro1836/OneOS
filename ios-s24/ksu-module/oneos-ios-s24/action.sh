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

if [ "${VM_UP}" = "0" ] && command -v getevent >/dev/null 2>&1; then
    echo "5초 안에 Vol- 를 누르면 PAC 확인을 다시 함. 그냥 두면 iOS 부팅."
    KEY="$(timeout 5 getevent -l 2>/dev/null | grep -m1 -E 'KEY_VOLUMEDOWN.*DOWN' || true)"
    [ -n "${KEY}" ] && { probe; exit 0; }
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

# 4. Boot (unless iOS is already running), then take the panel.
if [ "${VM_UP}" = "0" ]; then
    echo "iOS 부팅 중..."
    sh "${STAGE}/run-s24.sh" || { echo "ERROR: 부팅 실패, logs/crosvm.log 확인"; exit 5; }
else
    echo "iOS가 이미 켜져 있음: 화면만 다시 넘김."
fi
echo "곧 원 UI가 꺼지고 iOS가 화면에 뜸. 돌아오기: Vol+ 와 Vol- 를 1.5초."
WAIT_DISPLAY=1 nohup setsid sh "${STAGE}/switch-s24.sh" > "${STAGE}/logs/switch.log" 2>&1 < /dev/null &
sleep 2
exit 0
