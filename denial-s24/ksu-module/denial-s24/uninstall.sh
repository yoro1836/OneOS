#!/system/bin/sh
# SPDX-License-Identifier: Apache-2.0
# Stop the VM if it runs. The stage folder (with the guest disk) is kept.
STAGE=/data/local/tmp/denial-s24
CROSVM="$(cat "${STAGE}/crosvm.path" 2>/dev/null || echo /data/local/tmp/oneos-ios/crosvm)"
[ -S "${STAGE}/crosvm.sock" ] && "${CROSVM}" stop "${STAGE}/crosvm.sock" >/dev/null 2>&1 || true
