#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
# Put Turnip's library and build id back where build-radv-darwin.sh put RADV's (after the plug-in step, or before a
# new run when an earlier one stopped in between).
#   restore-turnip.sh STAGED
set -euo pipefail
STAGED=${1:?usage: restore-turnip.sh STAGED}
DIR="${STAGED}/build/mesa-tu-ios27"
for f in "${DIR}/src/freedreno/vulkan/libvulkan_freedreno.dylib" "${DIR}/oneios-tu-build-id.txt"; do
    if [ -f "${f}.turnip" ]; then
        mv -f "${f}.turnip" "${f}"
    elif [ -f "${f}.none" ]; then
        rm -f "${f}" "${f}.none"   # Turnip's build had none: drop the one RADV's step wrote
    fi
done
