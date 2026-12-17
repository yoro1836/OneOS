#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
# S24 (Xclipse 940): build RADV for the iOS 27 guest and put it where the NativeAdrenoMetal plug-in build takes its
# Vulkan driver, in place of Turnip. metal2vulkan and the NativeMetal frontend stay as they are; they open the
# driver as their Vulkan "loader" through vk_icdGetInstanceProcAddr, which RADV exports like Turnip.
#
#   build-radv-darwin.sh WORK STAGED
#     WORK    the OneiOS checkout of build-oneios.sh (its scripts/ios toolchain and out/ios27-tbd stubs)
#     STAGED  oneios-tool's staged Metal tree (WORK/out/metal-rt/root) after `--component stage,turnip`
#
# What it does, all under WORK/out/radv-darwin (kept between runs; nothing is fetched again when present):
#   - radv-xclipse at RADV_XCLIPSE_COMMIT (ios-s24/VERSIONS.env), with ios-s24/guest/radv-darwin/patches/*.patch
#     applied in name order (git am); made again only when the patch set changes
#   - libdrm 2.4.133's source (the same tarball and sha256 as the host side), for -Doneios-libdrm-dir
#   - a meson cross build for arm64e-apple-ios27.0 with OneiOS's ios-clang (links against the guest's stubs):
#     -Dvulkan-drivers=amd -Damdgpu-virtio=true, no LLVM, -Dplatforms=macos as Turnip's build
#   - checks that the dylib exports vk_icdGetInstanceProcAddr, binds Mesa's weak self-imports as Turnip's build does,
#     and copies it over STAGED/build/mesa-tu-ios27/src/freedreno/vulkan/libvulkan_freedreno.dylib
#     (the plug-in build's fixed name; the bundle keeps the name NativeAdrenoMetal, so the kernel's MetalPluginName
#     stays as it is). Turnip's own file is kept beside it (.turnip) and put back by restore-turnip.sh.
set -euo pipefail

WORK=${1:?usage: build-radv-darwin.sh WORK STAGED}
STAGED=${2:?usage: build-radv-darwin.sh WORK STAGED}
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${HERE}/../.." && pwd)"
# shellcheck source=../VERSIONS.env
source "${REPO_ROOT}/ios-s24/VERSIONS.env"

OUT="${WORK}/out/radv-darwin"
SRC="${OUT}/src"
BUILD="${OUT}/build-ios27"
DL="${OUT}/dl"
PATCHES="${HERE}/radv-darwin/patches"
TURNIP_DIR="${STAGED}/build/mesa-tu-ios27"
TARGET_LIB="${TURNIP_DIR}/src/freedreno/vulkan/libvulkan_freedreno.dylib"
ID_FILE="${TURNIP_DIR}/oneios-tu-build-id.txt"
say() { echo "radv-darwin: $*"; }
# A run that stopped before restore-turnip.sh left RADV in Turnip's place: put Turnip back first.
bash "${HERE}/restore-turnip.sh" "${STAGED}"

[ -f "${TARGET_LIB}" ] || { echo "radv-darwin: no ${TARGET_LIB}: run oneios-tool build guest metal --component stage,turnip first" >&2; exit 1; }

# The iOS user-space toolchain (ios-clang, ios-ld, the guest's stubs), as OneiOS's own Mesa build for iOS uses it.
export IOS_TBD="${IOS_TBD:-${WORK}/out/ios27-tbd}"
# shellcheck disable=SC1091
. "${WORK}/scripts/ios/env.sh"
[ -f "${IOS_TBD}/usr/lib/libSystem.B.tbd" ] || { echo "radv-darwin: no iOS 27 stubs in ${IOS_TBD}" >&2; exit 1; }
export PATH="${WORK}/userland/metal/shim:${STAGED}/.cache/mesa-tools/bin:${PATH}"
MESON="${STAGED}/.cache/mesa-venv/bin/meson"
[ -x "${MESON}" ] || MESON=meson
JOBS="${JOBS:-$(getconf _NPROCESSORS_ONLN)}"
mkdir -p "${OUT}" "${DL}"

# libdrm: the release Mesa pins, unpatched (the guest has no DRM; Mesa compiles its amdgpu library itself).
LIBDRM="${OUT}/libdrm-${LIBDRM_VERSION}"
if [ ! -f "${LIBDRM}/amdgpu/amdgpu_vamgr.c" ]; then
    tarball="${DL}/libdrm-${LIBDRM_VERSION}.tar.xz"
    if [ ! -f "${tarball}" ]; then
        say "fetching libdrm ${LIBDRM_VERSION}"
        curl -fsSL -o "${tarball}.part" "${LIBDRM_URL}" || curl -fsSL -o "${tarball}.part" "${LIBDRM_FALLBACK_URL}"
        mv "${tarball}.part" "${tarball}"
    fi
    echo "${LIBDRM_SHA256}  ${tarball}" | sha256sum -c --quiet - || { echo "radv-darwin: ${tarball}: wrong sha256" >&2; exit 1; }
    tar -C "${OUT}" -xf "${tarball}"
fi

# Source: radv-xclipse at its pin with the patch set; the clone is made again when the set changes.
patch_sum() { for p in "${PATCHES}"/*.patch; do printf '%s ' "$(basename "${p}")"; cksum < "${p}"; done; }
want="$(printf '%s\n' "${RADV_XCLIPSE_COMMIT}"; patch_sum)"
if [ -d "${SRC}/.git" ] && [ "$(cat "${OUT}/src.patches" 2>/dev/null)" != "${want}" ]; then
    say "the patch set changed: source and build made again"
    rm -rf "${SRC:?}" "${BUILD:?}"
fi
if [ ! -d "${SRC}/.git" ]; then
    git init -q "${SRC}"
    git -C "${SRC}" fetch -q --depth 1 "${RADV_XCLIPSE_URL}" "${RADV_XCLIPSE_COMMIT}"
    git -C "${SRC}" checkout -q --detach FETCH_HEAD
    git -C "${SRC}" -c user.name=oneos-s24 -c user.email=oneos-s24@localhost am -q "${PATCHES}"/*.patch
    printf '%s\n' "${want}" > "${OUT}/src.patches"
    say "radv-xclipse ${RADV_XCLIPSE_COMMIT:0:12} with $(ls "${PATCHES}"/*.patch | wc -l) patches"
fi

# radv-xclipse drops the Apple and beta Vulkan headers, but -Dplatforms=macos (VK_USE_PLATFORM_MACOS_MVK,
# VK_USE_PLATFORM_METAL_EXT) and VK_ENABLE_BETA_EXTENSIONS make vulkan.h include them. Take them from
# Vulkan-Headers at the version of its vulkan_core.h (368); each is fetched once into DL and kept.
VK_HEADERS_TAG="v1.4.368"
for h in "vulkan_macos.h 6bd832753102e6a18212afa294df2bfe49cdccb726282270cbb6503b0bfb6a2d" \
         "vulkan_metal.h 93882a97a396f7189b7cd26e04225287dba075f8725f2d38d3ac092e52e12c8d" \
         "vulkan_beta.h 62c25bdfe8acba90b779ad1212c6983382a42ce5088a8dd77fef2429817d3e88"; do
    set -- ${h}
    [ -f "${SRC}/include/vulkan/${1}" ] && continue
    if [ ! -f "${DL}/${1}" ]; then
        say "fetching ${1} (Vulkan-Headers ${VK_HEADERS_TAG})"
        curl -fsSL -o "${DL}/${1}.part" \
            "https://raw.githubusercontent.com/KhronosGroup/Vulkan-Headers/${VK_HEADERS_TAG}/include/vulkan/${1}"
        mv "${DL}/${1}.part" "${DL}/${1}"
    fi
    echo "${2}  ${DL}/${1}" | sha256sum -c --quiet - || { echo "radv-darwin: ${DL}/${1}: wrong sha256" >&2; exit 1; }
    cp -f "${DL}/${1}" "${SRC}/include/vulkan/${1}"
done
grep -q '#define VK_HEADER_VERSION 368$' "${SRC}/include/vulkan/vulkan_core.h" \
    || { echo "radv-darwin: vulkan_core.h is not VK_HEADER_VERSION 368: update VK_HEADERS_TAG" >&2; exit 1; }

# Mesa's Metal WSI sets CAMetalLayer.displaySyncEnabled, which the iOS SDK marks unavailable (macOS only; iOS
# always syncs to the display). Keep those lines for macOS only. RADV here never presents through this WSI.
WSI_M="${SRC}/src/vulkan/wsi/wsi_common_metal_layer.m"
if ! grep -q '^#if TARGET_OS_OSX$' "${WSI_M}"; then
    sed -i 's/^\( *\)\(metal_layer\.displaySyncEnabled = !enable_immediate;\)$/#if TARGET_OS_OSX\n\1\2\n#endif/' "${WSI_M}"
    say "wsi_common_metal_layer.m: displaySyncEnabled for macOS only"
fi

# The Xclipse code includes <android/log.h> and <sys/system_properties.h> without a guard. radv-xclipse's
# own stand-ins (include/xclipse_linux_compat: logs to stderr, properties read as environment variables)
# are turned on only for a Linux host; turn them on for Darwin too.
MESON_TOP="${SRC}/meson.build"
if grep -q "^if not with_platform_android and host_machine.system() == 'linux'$" "${MESON_TOP}"; then
    sed -i "s/^if not with_platform_android and host_machine.system() == 'linux'$/if not with_platform_android and host_machine.system() in ['linux', 'darwin']/" "${MESON_TOP}"
    say "meson.build: xclipse_linux_compat headers for Darwin too"
fi
# ac_xclipse_log.h defines AC_XCLIPSE_LOGP only for Android and Linux, though RADV calls it everywhere; with the
# stand-ins above it works on Darwin too.
AC_LOG_H="${SRC}/src/amd/common/ac_xclipse_log.h"
if grep -q '^#if defined(__ANDROID__) || defined(__linux__)$' "${AC_LOG_H}"; then
    sed -i 's/^#if defined(__ANDROID__) || defined(__linux__)$/#if defined(__ANDROID__) || defined(__linux__) || defined(__APPLE__)/' "${AC_LOG_H}"
    say "ac_xclipse_log.h: AC_XCLIPSE_LOGP on Darwin too"
fi
# Mesa's wsi entrypoint tables reference weak symbols that nothing defines; Apple's ld64 refuses them unless undefined
# symbols are allowed, as Turnip's darwin patch does for its library (turnip-darwin-kmd.patch). Weak ones bind to NULL;
# the self-binds are fixed after the link as Turnip's build does.
RADV_MESON="${SRC}/src/amd/vulkan/meson.build"
if ! grep -q "dynamic_lookup" "${RADV_MESON}"; then
    sed -i "s/^    ld_args_build_id, ld_args_bsymbolic, ld_args_gc_sections, vulkan_icd_link_args,$/    ld_args_build_id, ld_args_bsymbolic, ld_args_gc_sections, vulkan_icd_link_args,\n    host_machine.system() == 'darwin' ? ['-Wl,-undefined,dynamic_lookup'] : [],/" "${RADV_MESON}"
    grep -q "dynamic_lookup" "${RADV_MESON}" || { echo "radv-darwin: the link_args line of src/amd/vulkan/meson.build moved" >&2; exit 1; }
    say "radv meson.build: undefined weak symbols allowed on Darwin"
fi
# Mesa's Metal WSI uses CoreGraphics' colour spaces (CGColorSpaceCreateWithName, kCGColorSpace*), which Turnip's
# darwin patch links through appleframeworks; RADV links nothing for them, so with dynamic_lookup they stay unbound
# and the bundle check refuses them. Link CoreGraphics as Turnip does.
if ! grep -q "CoreGraphics" "${RADV_MESON}"; then
    sed -i "s/\['-Wl,-undefined,dynamic_lookup'\]/['-Wl,-undefined,dynamic_lookup', '-Wl,-framework,CoreGraphics']/" "${RADV_MESON}"
    grep -q "CoreGraphics" "${RADV_MESON}" || { echo "radv-darwin: the dynamic_lookup line of src/amd/vulkan/meson.build moved" >&2; exit 1; }
    say "radv meson.build: CoreGraphics linked on Darwin"
fi
# wsi_common_drm.c calls drmDevicesEqual, which the Darwin libdrm stand-in (src/oneios/oneios_drm.c) lacks. Its
# descriptors all mean the process's one GPU, so two devices it gives are the same device.
ONEIOS_DRM_C="${SRC}/src/oneios/oneios_drm.c"
if ! grep -q "^drmDevicesEqual(" "${ONEIOS_DRM_C}"; then
    cat >> "${ONEIOS_DRM_C}" <<'DRMEOF'

/* radv-darwin: wsi_common_drm_devices_equal. Every device this file gives is the process's one GPU. */
int
drmDevicesEqual(drmDevicePtr a, drmDevicePtr b)
{
   return a && b && a->bustype == b->bustype;
}
DRMEOF
    say "oneios_drm.c: drmDevicesEqual"
fi

# Cross file: ios-clang for C, C++ and Objective-C (the Metal WSI); llvm-ar; the stubs' strip.
cross_file() {
    cat <<EOF
[binaries]
c = '${IOS_DIR}/ios-clang'
cpp = '${IOS_DIR}/ios-clang++'
objc = '${IOS_DIR}/ios-clang'
ar = '$(command -v llvm-ar)'
strip = '${IOS_CCTOOLS}/strip'
pkg-config = '/usr/bin/false'
[host_machine]
system = 'darwin'
cpu_family = 'aarch64'
cpu = 'arm64'
endian = 'little'
[properties]
needs_exe_wrapper = true
[built-in options]
c_args = ['-D_DARWIN_C_SOURCE', '-fstack-protector-strong']
cpp_args = ['-D_DARWIN_C_SOURCE', '-fstack-protector-strong']
objc_args = ['-D_DARWIN_C_SOURCE']
EOF
    printf '# %s %s %s %s %s\n' "${IOS_SDK}" "${IOS_TARGET}" "${IOS_TBD}" "$("${IOS_CLANG}" --version | head -1)" "${IOS_LD_VERSION}"
}
command -v llvm-ar >/dev/null || { echo "radv-darwin: no llvm-ar" >&2; exit 1; }
cross="${OUT}/ios27.cross"
now="$(cross_file)"
if [ -f "${BUILD}/build.ninja" ] && [ "$(cat "${cross}" 2>/dev/null)" != "${now}" ]; then
    say "the cross file's inputs changed: build made again"
    rm -rf "${BUILD:?}"
fi
printf '%s\n' "${now}" > "${cross}"
# The pipeline cache's identity: the source, the patches and the toolchain (a Darwin dylib has no ELF build-id).
build_id="$(printf '%s\n%s\n' "${want}" "${now}" | sha256sum | cut -c1-40)"
if [ ! -f "${BUILD}/build.ninja" ]; then
    "${MESON}" setup "${BUILD}" "${SRC}" --cross-file "${cross}" --wrap-mode=nodownload \
        -Dbuildtype=release -Db_ndebug=true \
        -Dvulkan-drivers=amd -Dgallium-drivers= -Damdgpu-virtio=true -Dllvm=disabled -Damd-use-llvm=false \
        -Doneios-libdrm-dir="${LIBDRM}" -Dplatforms=macos -Dradv-build-id="${build_id}" \
        -Dglx=disabled -Degl=disabled -Dgbm=disabled -Dopengl=false -Dgles1=disabled -Dgles2=disabled \
        -Dxmlconfig=disabled -Dtools= -Dbuild-tests=false -Dvideo-codecs= -Dvulkan-layers= -Dperfetto=false \
        -Dlibunwind=disabled -Dlmsensors=disabled -Dvalgrind=disabled -Dexpat=disabled -Dzstd=disabled \
        -Dshader-cache=disabled \
        > "${OUT}/meson-setup.log" 2>&1 || { tail -40 "${OUT}/meson-setup.log" >&2; exit 1; }
fi
ninja -C "${BUILD}" -j "${JOBS}" src/amd/vulkan/libvulkan_radeon.dylib
LIB="${BUILD}/src/amd/vulkan/libvulkan_radeon.dylib"

# The same checks Turnip's build makes on its library.
python3 "${STAGED}/scripts/macho-weak-self-binds.py" "${LIB}"
symbols="$(nm -gU "${LIB}")"
case "${symbols}" in
    *" T _vk_icdGetInstanceProcAddr"*) ;;
    *) echo "radv-darwin: ${LIB} does not export vk_icdGetInstanceProcAddr" >&2; exit 1 ;;
esac

# Turnip's own files are kept beside it and put back by restore-turnip.sh after the plug-in step, so the Turnip
# build directory never holds RADV when ninja looks at it.
cp -f "${TARGET_LIB}" "${TARGET_LIB}.turnip"
if [ -f "${ID_FILE}" ]; then cp -f "${ID_FILE}" "${ID_FILE}.turnip"; else : > "${ID_FILE}.none"; fi
cp -f "${LIB}" "${TARGET_LIB}"
# The plug-in build records this as its driver's pipeline cache id (hex).
printf '%s\n' "${build_id}" > "${ID_FILE}"
{
    echo "radv-xclipse ${RADV_XCLIPSE_COMMIT}"
    patch_sum | sed 's/^/patch /'
    echo "libdrm ${LIBDRM_VERSION} ${LIBDRM_SHA256}"
    echo "target ${IOS_TARGET}; sdk ${IOS_SDK_VERSION}; stubs ${IOS_TBD}; ld64-${IOS_LD_VERSION}"
    echo "build-id ${build_id}"
    echo "libvulkan_radeon.dylib $(wc -c < "${LIB}") bytes"
} > "${OUT}/radv-darwin.build.txt"
say "RADV in place of Turnip: ${TARGET_LIB} ($(wc -c < "${LIB}") bytes)"
