#!/system/bin/sh
# SPDX-License-Identifier: Apache-2.0
# KernelSU installer hook: stage the on-device scripts. The kernel and the disk image are never
# part of this zip; they come from Download/denial-s24 and stay in the stage folder.
STAGE=/data/local/tmp/denial-s24
OLD=/data/adb/modules/denial-s24/settings.conf
[ -c /dev/kvm ] || abort "! /dev/kvm is missing; this needs pKVM (Galaxy S24 Exynos)."
ui_print "- Staging Denial files in ${STAGE}"
mkdir -p "${STAGE}/logs"
[ -f "${MODPATH}/payload/run-denial.sh" ] || abort "! payload/run-denial.sh missing in this zip"
cp -f "${MODPATH}/payload/run-denial.sh" "${STAGE}/run-denial.sh"
chmod 755 "${STAGE}/run-denial.sh"
rm -rf "${MODPATH}/payload"
if [ -f "${OLD}" ]; then
    cp -f "${OLD}" "${MODPATH}/settings.conf"
    ui_print "- Kept your settings.conf"
fi
[ -x /data/local/tmp/oneos-ios/crosvm ] || ui_print "! No crosvm yet: install the oneos-ios-s24 module too."
set_perm_recursive "${MODPATH}" 0 0 0755 0644
set_perm "${MODPATH}/action.sh" 0 0 0755
set_perm "${MODPATH}/uninstall.sh" 0 0 0755
ui_print "- Done. Copy Image and denial-rootfs.img.gz to Download/denial-s24, then press Action."
