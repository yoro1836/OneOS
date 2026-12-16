#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
# Assemble the KernelSU module folder from CI artifacts (run by the ksu-module CI job).
# Usage: ios-s24/ksu-module/assemble.sh ARTIFACT_DIR OUT_DIR
# OUT_DIR ends up with module.prop at its top, so the uploaded artifact zip is the module zip.
# Only open-source binaries go in; no Apple file, image or boot disk.
set -euo pipefail
ART="$1"; OUT="$2"
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${HERE}/../.." && pwd)"
one() { # one file under ART matching a name, or fail
    local hit; hit="$(find "${ART}" -type f -name "$1" | head -n 1)"
    [ -n "${hit}" ] || { echo "ERROR: $1 not found in ${ART}" >&2; exit 1; }
    printf '%s' "${hit}"
}
rm -rf "${OUT}"; mkdir -p "${OUT}/payload"
cp -r "${HERE}/oneos-ios-s24/." "${OUT}/"
cp "$(one crosvm-android-arm64)" "${OUT}/payload/crosvm"
cp "$(one 'edk2-gunyah-release-ecam.fd')" "${OUT}/payload/edk2-gunyah.fd"
cp "$(one oneos-ios-drm)" "${OUT}/payload/oneos-ios-drm"
cp "$(one oneos-hw-bridge)" "${OUT}/payload/oneos-hw-bridge"
cp "$(one pacprobe.bin)" "${OUT}/payload/pacprobe.bin"
cp "${REPO_ROOT}/ios/hw/buttons-input.json" "${OUT}/payload/buttons-input.json"
cp "${REPO_ROOT}/ios-s24/device/run-s24.sh" "${REPO_ROOT}/ios-s24/device/switch-s24.sh" \
   "${REPO_ROOT}/ios-s24/scripts/run-pacprobe-kvm.sh" "${OUT}/payload/"
cp "${REPO_ROOT}/LICENSE" "${REPO_ROOT}/NOTICE" "${OUT}/" 2>/dev/null || true
cp "${REPO_ROOT}/ios/CREDITS.md" "${OUT}/CREDITS.md"
for f in "${OUT}"/*.sh "${OUT}"/payload/*.sh; do sh -n "$f"; done
( cd "${OUT}" && find . -type f | sort )
