#!/system/bin/sh
# SPDX-License-Identifier: Apache-2.0
# KernelSU installer hook: put the binaries and on-device scripts in the stage folder.
# Images are never part of this zip; they stay in the stage folder across updates.
STAGE=/data/local/tmp/oneos-ios
OLD=/data/adb/modules/oneos-ios-s24/settings.conf
[ -c /dev/kvm ] || abort "! /dev/kvm is missing; this needs pKVM (Galaxy S24 Exynos)."
ui_print "- Staging OneOS iOS files in ${STAGE}"
mkdir -p "${STAGE}/logs" "${STAGE}/pacprobe"
for f in crosvm edk2-gunyah.fd oneos-ios-drm oneos-hw-bridge buttons-input.json run-s24.sh switch-s24.sh; do
    [ -f "${MODPATH}/payload/${f}" ] || abort "! payload/${f} missing in this zip"
    cp -f "${MODPATH}/payload/${f}" "${STAGE}/${f}"
done
cp -f "${MODPATH}/payload/pacprobe.bin" "${MODPATH}/payload/run-pacprobe-kvm.sh" "${STAGE}/pacprobe/"
chmod 755 "${STAGE}/crosvm" "${STAGE}/oneos-ios-drm" "${STAGE}/oneos-hw-bridge" \
    "${STAGE}/run-s24.sh" "${STAGE}/switch-s24.sh" "${STAGE}/pacprobe/run-pacprobe-kvm.sh"
rm -rf "${MODPATH}/payload"
if [ -f "${OLD}" ]; then
    cp -f "${OLD}" "${MODPATH}/settings.conf"
    ui_print "- Kept your settings.conf"
fi
set_perm_recursive "${MODPATH}" 0 0 0755 0644
set_perm "${MODPATH}/action.sh" 0 0 0755
set_perm "${MODPATH}/uninstall.sh" 0 0 0755
ui_print "- Done. Press the module's Action button: first a PAC check, then iOS boots."
