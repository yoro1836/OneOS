#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
# Assemble the Denial KernelSU module folder (run by the denial-s24 CI job).
# Usage: denial-s24/ksu-module/assemble.sh OUT_DIR
# Scripts only: crosvm comes from the installed oneos-ios-s24 module, and the
# kernel and disk image are separate artifacts copied to Download/denial-s24.
set -euo pipefail
OUT="$1"
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${HERE}/../.." && pwd)"
rm -rf "${OUT}"; mkdir -p "${OUT}/payload"
cp -r "${HERE}/denial-s24/." "${OUT}/"
cp "${REPO_ROOT}/denial-s24/device/run-denial.sh" "${REPO_ROOT}/denial-s24/device/switch-denial.sh" "${OUT}/payload/"
cp "${REPO_ROOT}/denial-s24/CREDITS.md" "${OUT}/CREDITS.md"
cp "${REPO_ROOT}/LICENSE" "${REPO_ROOT}/NOTICE" "${OUT}/" 2>/dev/null || true
for f in "${OUT}"/*.sh "${OUT}"/payload/*.sh; do sh -n "$f"; done
( cd "${OUT}" && find . -type f | sort )
