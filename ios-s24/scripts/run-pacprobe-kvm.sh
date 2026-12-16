#!/system/bin/sh
# SPDX-License-Identifier: Apache-2.0
# run-pacprobe-kvm.sh CPUS...  (on the phone, as root)
# KVM version of UniXNU's tools/rig/pacprobe/run-probe.sh: boots pacprobe.bin once per physical
# core with one vCPU pinned there and 128 MiB RAM, and keeps each run's serial output. It answers
# the first S24 question: does a pKVM guest get working pointer authentication (arm64e)?
# It also prints the MIDR each vCPU sees, which tells whether XNU will meet A520/A720/X4 IDs.
# Build pacprobe.bin with UniXNU-droidvm's tools/rig/pacprobe/build.sh (CI does this).
# A run still up after 20 s is stopped through its control socket, never signalled first;
# one still there 20 s later is killed, and the series ends (as in the upstream script).
D="${PACPROBE_DIR:-/data/local/tmp/pacprobe}"
CROSVM="${CROSVM:-/data/local/tmp/oneos-ios/crosvm}"
case "$CROSVM" in /data/data/cn.classfun.droidvm/*) export LD_LIBRARY_PATH=/data/data/cn.classfun.droidvm/usr/lib ;; esac
[ -c /dev/kvm ] || { echo "no /dev/kvm"; exit 1; }
[ -f "$D/pacprobe.bin" ] || { echo "missing $D/pacprobe.bin"; exit 1; }
[ $# -gt 0 ] || set -- 0 4 7 9
for c in "$@"; do
  rm -f "$D/out-$c.txt" "$D/s-$c.sock"
  "$CROSVM" run --name "pacprobe-$c" --mem 128 --cpus 1 --cpu-affinity 0="$c" --hypervisor kvm \
    --no-balloon --no-usb --disable-sandbox \
    --socket "$D/s-$c.sock" --serial type=file,hardware=serial,num=1,path="$D/out-$c.txt",console \
    "$D/pacprobe.bin" > "$D/crosvm-$c.log" 2>&1 &
  pid=$!
  t=0; while [ $t -lt 20 ] && kill -0 $pid 2>/dev/null; do sleep 1; t=$((t + 1)); done
  hung=0
  if kill -0 $pid 2>/dev/null; then
    hung=1; echo "cpu$c: still up after 20 s, crosvm stop"
    "$CROSVM" stop "$D/s-$c.sock" > /dev/null 2>&1
    t=0; while [ $t -lt 20 ] && kill -0 $pid 2>/dev/null; do sleep 1; t=$((t + 1)); done
    kill -0 $pid 2>/dev/null && { echo "cpu$c: still up 20 s after stop, kill -9"; kill -9 $pid; }
  fi
  wait $pid; rc=$?
  verdict=$(grep -o 'PACPROBE VERDICT [A-Za-z-]*' "$D/out-$c.txt" 2>/dev/null | tail -n 1)
  midr=$(grep -o 'midr=[0-9a-f]*' "$D/out-$c.txt" 2>/dev/null | head -n 1)
  echo "cpu$c: rc=$rc ${midr:-midr=?} ${verdict:-no verdict (see $D/out-$c.txt, $D/crosvm-$c.log)}"
  [ $hung = 1 ] && { echo "series stopped after a hung run"; break; }
  sleep 2
done
