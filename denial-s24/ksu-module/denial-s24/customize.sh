#!/system/bin/sh
# SPDX-License-Identifier: Apache-2.0
# KernelSU installer hook: stage the on-device scripts. The kernel and the disk image are never
# part of this zip; they come from Download/denial-s24 and stay in the stage folder.
STAGE=/data/local/tmp/denial-s24
OLD=/data/adb/modules/denial-s24/settings.conf
[ -c /dev/kvm ] || abort "! /dev/kvm is missing; this needs pKVM (Galaxy S24 Exynos)."
ui_print "- Staging Denial files in ${STAGE}"
mkdir -p "${STAGE}/logs"
for f in run-denial.sh switch-denial.sh; do
    [ -f "${MODPATH}/payload/$f" ] || abort "! payload/$f missing in this zip"
    cp -f "${MODPATH}/payload/$f" "${STAGE}/$f"
    chmod 755 "${STAGE}/$f"
done
rm -rf "${MODPATH}/payload"
if [ -f "${OLD}" ]; then
    cp -f "${OLD}" "${MODPATH}/settings.conf"
    # Settings added in later versions keep their new default.
    grep -q '^TAKEOVER=' "${MODPATH}/settings.conf" || printf '%s\n' \
        "# 1 = Action takes One UI down and puts Denial on the panel (back: Vol+ and Vol- for 1.5 s)." \
        "# 0 = One UI stays; Denial's screen is on VNC 127.0.0.1:5900." \
        "TAKEOVER=1" >> "${MODPATH}/settings.conf"
    # The old automatic defaults (3 GiB cap, 2 GiB for the host) move to the new ones.
    if grep -q '^MAX_MEM_MIB=3072$' "${MODPATH}/settings.conf" && grep -q '^HOST_RESERVE_MIB=2048$' "${MODPATH}/settings.conf"; then
        sed -i -e 's/^MAX_MEM_MIB=3072$/MAX_MEM_MIB=0/' -e 's/^HOST_RESERVE_MIB=2048$/HOST_RESERVE_MIB=1024/' "${MODPATH}/settings.conf"
        ui_print "- Guest RAM: as much as possible, 1 GiB left for the host"
    fi
    ui_print "- Kept your settings.conf"
fi
[ -x /data/local/tmp/oneos-ios/crosvm ] || ui_print "! No crosvm yet: install the oneos-ios-s24 module too."
[ -x /data/local/tmp/oneos-ios/oneos-ios-drm ] || ui_print "! No oneos-ios-drm yet (panel takeover): install the oneos-ios-s24 module too."
set_perm_recursive "${MODPATH}" 0 0 0755 0644
set_perm "${MODPATH}/action.sh" 0 0 0755
set_perm "${MODPATH}/uninstall.sh" 0 0 0755
ui_print "- Done. Copy Image and denial-rootfs.img.gz to Download/denial-s24, then press Action."
