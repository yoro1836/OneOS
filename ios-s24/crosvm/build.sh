#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
# Builds the same Droid-VM crosvm that upstream ios/crosvm/build.sh builds,
# with the upstream OneOS patches, plus the S24 patches in ios-s24/crosvm/patches/
# (Exynos video-mode KMS, Samsung composer name, udmabuf-optional guest handles,
# and the virglrenderer amdgpu context on guest pages), built against the static
# libdrm from ios-s24/crosvm/libdrm-amdgpu.sh.
#
# It does not edit ios/. It writes a copy of ios/crosvm/build.sh to
# ios-s24/crosvm-gen/ that reads its patches from a merged folder and
# writes to out/ios-s24/ instead of out/ios/, then runs that copy.
# Meant for CI (GitHub Actions); pass --docker like the upstream script.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"
UP="${REPO_ROOT}/ios/crosvm"
GEN="${REPO_ROOT}/ios-s24/crosvm-gen"

[ -f "${UP}/build.sh" ] || { echo "ERROR: ${UP}/build.sh not found (ios-s24/ must sit next to ios/)" >&2; exit 1; }

rm -rf "${GEN}"
mkdir -p "${GEN}/patches"
cp -a "${UP}/patches/." "${GEN}/patches/"
for p in "${SCRIPT_DIR}/patches"/*.patch; do
    [ -f "${p}" ] || continue
    base="$(basename "${p}")"
    [ -e "${GEN}/patches/${base}" ] && { echo "ERROR: patch name clash: ${base}" >&2; exit 1; }
    cp "${p}" "${GEN}/patches/${base}"
done

# Path rewrites, plus one fetch fix: upstream fetches a pinned repo's branch tip first, which
# fails once the branch moves past the pin (Droid-VM crosvm wip/virtio-mmio did). Fetch the
# pinned commit itself first, the branch only as a fallback. The build logic is upstream's.
sed -e 's#bash ios/crosvm/build.sh#bash ios-s24/crosvm-gen/build.sh#g' \
    -e 's#Usage: ios/crosvm/build.sh#Usage: ios-s24/crosvm/build.sh#' \
    -e 's#out/ios/#out/ios-s24/#g' \
    -e 's#git -C "${dir}" fetch --depth 1 origin "${branch}" || git -C "${dir}" fetch --depth 1 origin "${commit}"#git -C "${dir}" fetch --depth 1 origin "${commit}" || git -C "${dir}" fetch --depth 1 origin "${branch}"#' \
    -e 's#^source "${REPO_ROOT}/ios/VERSIONS.env"$#source "${REPO_ROOT}/ios/VERSIONS.env"\nsource "${REPO_ROOT}/ios-s24/VERSIONS.env"#' \
    "${UP}/build.sh" > "${GEN}/build.sh"
chmod 755 "${GEN}/build.sh"

# Fail loudly if upstream changed a line this wrapper relies on.
grep -q 'bash ios-s24/crosvm-gen/build.sh' "${GEN}/build.sh" || { echo "ERROR: docker re-exec line not rewritten" >&2; exit 1; }
grep -q 'ios-s24/VERSIONS.env' "${GEN}/build.sh" || { echo "ERROR: VERSIONS.env line not rewritten" >&2; exit 1; }
grep -q 'fetch --depth 1 origin "${commit}" || git -C "${dir}" fetch --depth 1 origin "${branch}"' "${GEN}/build.sh" || { echo "ERROR: pinned-fetch line changed upstream" >&2; exit 1; }
if grep -q 'out/ios/' "${GEN}/build.sh"; then echo "ERROR: out/ios/ left in generated build.sh" >&2; exit 1; fi
# The generated copy lives one level deeper only in name; REPO_ROOT stays the repo root.
grep -q 'REPO_ROOT="$(cd "${SCRIPT_DIR}/../.." && pwd)"' "${GEN}/build.sh" || { echo "ERROR: REPO_ROOT line changed upstream" >&2; exit 1; }

# Xclipse GPU path: virglrenderer's amdgpu context on the sgpu render node. Five exact edits to
# the generated copy; each must match once, or the build stops here.
python3 - "${GEN}/build.sh" <<'PYEDIT'
import sys
p = sys.argv[1]
s = open(p).read()
edits = [
    # build libdrm + libdrm_amdgpu (sets LIBDRM_PREFIX) before virglrenderer
    ('    # 2f. Build static libvirglrenderer.a',
     '    source "${REPO_ROOT}/ios-s24/crosvm/libdrm-amdgpu.sh"\n    # 2f. Build static libvirglrenderer.a'),
    # rebuild a cached libvirglrenderer.a when libdrm changes
    ('    VIRGL_PATCH_SIG="$(sha256sum "${SCRIPT_DIR}/patches"/virglrenderer-*.patch 2>/dev/null | sha256sum | awk \'{print $1}\')"\n',
     '    VIRGL_PATCH_SIG="$(sha256sum "${SCRIPT_DIR}/patches"/virglrenderer-*.patch 2>/dev/null | sha256sum | awk \'{print $1}\')"\n'
     '    VIRGL_PATCH_SIG="${VIRGL_PATCH_SIG}-amdgpu-$(cat "${LIBDRM_PREFIX}/.sig")"\n'),
    # real libdrm headers ahead of the xf86drm.h shim; turn the amdgpu backend on
    ('            -I"${VIRGL_SHIM_INC}"\n',
     '            -DENABLE_DRM_AMDGPU=1\n'
     '            -I"${LIBDRM_PREFIX}/include"\n'
     '            -I"${LIBDRM_PREFIX}/include/libdrm"\n'
     '            -I"${VIRGL_SHIM_INC}"\n'),
    ('            src/drm/drm2kgsl/drm2kgsl_renderer.c\n',
     '            src/drm/drm2kgsl/drm2kgsl_renderer.c\n'
     '            src/drm/amdgpu/amdgpu_renderer.c\n'),
    # link the real libdrm instead of the shim
    ('-lvirglrenderer -lepoxy -ldrm_shim -llog',
     '-lvirglrenderer -lepoxy -L${LIBDRM_PREFIX}/lib -ldrm_amdgpu -ldrm -llog'),
]
for old, new in edits:
    n = s.count(old)
    if n != 1:
        sys.exit("ERROR: amdgpu edit anchor found %d times: %r" % (n, old[:70]))
    s = s.replace(old, new)
open(p, 'w').write(s)
PYEDIT

echo "==> S24 patches: $(cd "${SCRIPT_DIR}/patches" && ls ./*.patch 2>/dev/null | tr '\n' ' ')"
exec "${GEN}/build.sh" "$@"
