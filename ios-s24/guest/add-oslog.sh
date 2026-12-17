#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
# OneOS S24: iOS's own log (os_log) on the guest console, so it lands in sbsa.log beside the kernel's lines.
#
#   add-oslog.sh WORK ADDON_IN ADDON_OUT
#
# Builds OneiOS's userland helpers (oneios-tool build helpers core: oneios-oslog among them, signed arm64e), then
# makes ADDON_OUT (+ ADDON_OUT.cdhashes, for the boot trust cache) from ADDON_IN with one more file:
#   oneios/bin/oneios-oslog  -> /private/var/ngpu/oneios/bin/oneios-oslog
# The kernel's launch policy starts it (ios-s24/patches/oneios/0003): a LaunchDaemons plist in the addon is not
# enough, because launchd 27 takes jobs from its signed cache only. oneios-oslog polls iOS's log store every 5 s and
# writes Default, Error and Fault entries (no Info or Debug) to /dev/console.
# ADDON_IN is not changed, so a second run starts from the plug-in's own addon again.
set -euo pipefail

WORK="$1"
ADDON_IN="$2"
ADDON_OUT="$3"
: "${ONEIOS_TOOL:?ONEIOS_TOOL not set}"

HELPERS="${WORK}/out/oneos-s24-helpers"
TREE="${WORK}/out/oneos-s24-oslog-tree"

# The kernel starts oneios-oslog before launchd: it waits for its bootstrap port and execs again (once per tree).
PATCH="$(cd "$(dirname "$0")" && pwd)/oneios-oslog-bootstrap.patch"
if git -C "${WORK}" apply --reverse --check "${PATCH}" 2>/dev/null; then
    echo "    oneios-oslog bootstrap patch already applied"
else
    git -C "${WORK}" apply "${PATCH}"
    echo "    applied oneios-oslog-bootstrap.patch"
fi

echo "    building OneiOS's guest helpers (oneios-oslog)..."
(cd "${WORK}" && "${ONEIOS_TOOL}" build helpers core "${HELPERS}")
[ -s "${HELPERS}/oneios-oslog" ] || { echo "ERROR: ${HELPERS}/oneios-oslog not built" >&2; exit 1; }

rm -rf "${TREE}"
mkdir -p "${TREE}/oneios/bin"
install -m 0755 "${HELPERS}/oneios-oslog" "${TREE}/oneios/bin/oneios-oslog"

rm -f "${ADDON_OUT}" "${ADDON_OUT}.cdhashes"
(cd "${WORK}" && "${ONEIOS_TOOL}" ios addon "${ADDON_OUT}" --merge "${ADDON_IN}" --service-tree "${TREE}")
grep -q " oneios/bin/oneios-oslog$" "${ADDON_OUT}.cdhashes" ||
    { echo "ERROR: no CDHash for oneios-oslog in ${ADDON_OUT}.cdhashes" >&2; exit 1; }
