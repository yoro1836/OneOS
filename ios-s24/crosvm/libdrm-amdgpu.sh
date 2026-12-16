# SPDX-License-Identifier: Apache-2.0
# Sourced by the generated ios-s24/crosvm-gen/build.sh, inside its virglrenderer step.
# Builds static libdrm + libdrm_amdgpu for Android so virglrenderer's amdgpu context can
# drive Samsung's sgpu render node. Sets LIBDRM_PREFIX. Reuses the tarball and the build
# when they are already there.
#
# The two patches in ios-s24/crosvm/libdrm/ come from radv-xclipse (MIT, subprojects/packagefiles/):
# libdrm-xclipse-mmr-cache.patch reads GB_ADDR_CONFIG once per process, because a raw
# READ_MMR_REG is unsafe during an sgpu power transition; libdrm-xclipse-handle-table.patch
# only renames symbols. libdrm itself is MIT (see its COPYING in the tarball).

LIBDRM_PREFIX="${DEPS_DIR}/libdrm-amdgpu"
LIBDRM_TARBALL="${SRC_ROOT}/libdrm-${LIBDRM_VERSION}.tar.xz"
LIBDRM_PATCH_DIR="${REPO_ROOT}/ios-s24/crosvm/libdrm"
LIBDRM_SIG="$(cat "${LIBDRM_PATCH_DIR}"/*.patch | sha256sum | awk '{print $1}')-${LIBDRM_SHA256}"

if [ ! -f "${LIBDRM_PREFIX}/lib/libdrm_amdgpu.a" ] || [ "$(cat "${LIBDRM_PREFIX}/.sig" 2>/dev/null || true)" != "${LIBDRM_SIG}" ]; then
    if ! echo "${LIBDRM_SHA256}  ${LIBDRM_TARBALL}" | sha256sum -c --status 2>/dev/null; then
        echo "==> Downloading libdrm ${LIBDRM_VERSION}..."
        rm -f "${LIBDRM_TARBALL}.part"
        curl -fsSL "${LIBDRM_URL}" -o "${LIBDRM_TARBALL}.part" \
            || curl -fsSL "${LIBDRM_FALLBACK_URL}" -o "${LIBDRM_TARBALL}.part"
        echo "${LIBDRM_SHA256}  ${LIBDRM_TARBALL}.part" | sha256sum -c - \
            || { echo "ERROR: libdrm tarball checksum mismatch" >&2; exit 1; }
        mv "${LIBDRM_TARBALL}.part" "${LIBDRM_TARBALL}"
    fi

    echo "==> Building libdrm ${LIBDRM_VERSION} (amdgpu, static) for ${TARGET_TRIPLE}${ANDROID_API}..."
    LIBDRM_BUILD="${DEPS_DIR}/libdrm-build"
    rm -rf "${LIBDRM_BUILD}" "${LIBDRM_PREFIX}"
    mkdir -p "${LIBDRM_BUILD}"
    tar -xf "${LIBDRM_TARBALL}" -C "${LIBDRM_BUILD}"
    LIBDRM_SRC="${LIBDRM_BUILD}/libdrm-${LIBDRM_VERSION}"
    for p in "${LIBDRM_PATCH_DIR}"/libdrm-xclipse-mmr-cache.patch "${LIBDRM_PATCH_DIR}"/libdrm-xclipse-handle-table.patch; do
        echo "==> Applying $(basename "${p}")"
        patch -d "${LIBDRM_SRC}" -tNp1 < "${p}"
    done
    cat > "${LIBDRM_BUILD}/android-arm64.ini" <<INI
[binaries]
c = '${CC_TARGET}'
ar = '${AR_TARGET}'
strip = '${STRIP_TARGET}'
pkgconfig = 'pkg-config'

[built-in options]
c_args = ['-O2', '-fPIC']

[host_machine]
system = 'android'
cpu_family = 'aarch64'
cpu = 'aarch64'
endian = 'little'
INI
    meson setup "${LIBDRM_BUILD}/build" "${LIBDRM_SRC}" \
        --cross-file "${LIBDRM_BUILD}/android-arm64.ini" \
        --prefix "${LIBDRM_PREFIX}" \
        --libdir lib \
        --buildtype release \
        -Ddefault_library=static \
        -Damdgpu=enabled \
        -Dintel=disabled -Dradeon=disabled -Dnouveau=disabled -Dvmwgfx=disabled \
        -Domap=disabled -Dexynos=disabled -Dfreedreno=disabled -Dtegra=disabled \
        -Dvc4=disabled -Detnaviv=disabled \
        -Dcairo-tests=disabled -Dman-pages=disabled -Dvalgrind=disabled \
        -Dtests=false -Dinstall-test-programs=false -Dudev=false
    ninja -C "${LIBDRM_BUILD}/build" install
    [ -f "${LIBDRM_PREFIX}/lib/libdrm.a" ] && [ -f "${LIBDRM_PREFIX}/lib/libdrm_amdgpu.a" ] \
        && [ -f "${LIBDRM_PREFIX}/include/xf86drm.h" ] && [ -f "${LIBDRM_PREFIX}/include/libdrm/amdgpu.h" ] \
        || { echo "ERROR: libdrm install is missing libdrm.a, libdrm_amdgpu.a or its headers" >&2; exit 1; }
    printf '%s\n' "${LIBDRM_SIG}" > "${LIBDRM_PREFIX}/.sig"
fi
