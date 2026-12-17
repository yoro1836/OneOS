#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
# OneOS S24: iOS's own log (os_log) on the guest console, so it lands in sbsa.log beside the kernel's lines.
#
#   add-oslog.sh WORK ADDON_IN ADDON_OUT
#
# Builds OneiOS's userland helpers (oneios-tool build helpers core: oneios-oslog among them, signed arm64e), then
# makes ADDON_OUT (+ ADDON_OUT.cdhashes, for the boot trust cache) from ADDON_IN with two more files:
#   oneios/bin/oneios-oslog                     -> /private/var/ngpu/oneios/bin/oneios-oslog
#   daemons/com.apple.iomfb_fdr_loader.plist    -> /private/var/ngpu/daemons, which the gpu addon patch unions over
#                                                  /System/Library/LaunchDaemons
# The job takes the name of an existing, non-essential RunAtLoad job (the display FDR loader), as UniXNU-droidvm's
# adrenoprobed does: launchd may list the directory without the overlay's new names, but a lookup of an existing name
# finds the overlay's file first. oneios-oslog polls iOS's log store every 5 s and writes Default, Error and Fault
# entries (no Info or Debug) to /dev/console.
# ADDON_IN is not changed, so a second run starts from the plug-in's own addon again.
set -euo pipefail

WORK="$1"
ADDON_IN="$2"
ADDON_OUT="$3"
: "${ONEIOS_TOOL:?ONEIOS_TOOL not set}"

HELPERS="${WORK}/out/oneos-s24-helpers"
TREE="${WORK}/out/oneos-s24-oslog-tree"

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

python3 - "${ADDON_OUT}" <<'PY'
import plistlib, struct, sys, zlib
path = sys.argv[1]
blob = bytearray(open(path, "rb").read())
if blob[:8] != b"NGPUADD2":
    sys.exit("add-oslog: not an NGPUADD2 addon: " + path)
count, _, total = struct.unpack_from("<IIQ", blob, 8)
if total != len(blob):
    sys.exit("add-oslog: addon size %d != header %d" % (len(blob), total))
job = plistlib.dumps(dict(
    Label="com.apple.iomfb_fdr_loader",
    ProgramArguments=["/private/var/ngpu/oneios/bin/oneios-oslog", "-o", "/dev/console"],
    RunAtLoad=True, KeepAlive=True, ThrottleInterval=10, UserName="root",
    LimitLoadToSessionType="System", ProcessType="Interactive", StandardErrorPath="/dev/console"),
    fmt=plistlib.FMT_XML)
name = b"daemons/com.apple.iomfb_fdr_loader.plist\0"
packed = zlib.compress(job, 9)
pad = lambda b: b + b"\0" * ((8 - len(b) % 8) % 8)
rec = struct.pack("<IIQQ", len(name), 0o644, len(job), len(packed)) + pad(name) + pad(packed)
blob += rec
struct.pack_into("<IIQ", blob, 8, count + 1, 0, len(blob))
open(path, "wb").write(blob)
print("    %s: %d files, %d bytes (oneios-oslog and its job added)" % (path, count + 1, len(blob)))
PY
