#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
# Builds radv-xclipse (Mesa RADV for Samsung Xclipse) for the Denial guest, over the amdgpu virtio
# native context: the guest's Vulkan driver, which Arch's zink turns into EGL/GL for Denial.
# Runs inside the guest root (chroot) from rootfs/build-rootfs.sh, with the source already in
# SRC. Patches: radv-darwin 0001 and 0007 (vdrm and virtgpu_drm.h from mesa-droidvm), and
# denial-s24's own Linux one (gpu/patches/). Build tools are removed again afterwards.
# Output in the guest: /usr/lib/xclipse/libvulkan_radeon.so and its ICD file.
set -euo pipefail
SRC=${1:?radv-xclipse source}
PATCHES=${2:?patch folder}
cd "$SRC"
deps=(base-devel git meson ninja python-mako python-packaging python-yaml glslang pkgconf
      libx11 libxcb libxrandr libxshmfence wayland)
pacman -S --noconfirm --needed --asdeps "${deps[@]}"
git apply "$PATCHES"/0001-*.patch
git apply --exclude=src/virtio/vdrm/meson.build "$PATCHES"/0007-*.patch
for p in "$PATCHES"/denial-*.patch; do git apply "$p"; done
MESON_ARGS="-Damdgpu-virtio=true" BUILD_DIR=build-virtio sh build-glibc.sh
install -Dm755 build-virtio/libvulkan_radeon.so /usr/lib/xclipse/libvulkan_radeon.so
hdr=include/vulkan/vulkan_core.h
api=$(sed -n 's/.*VK_HEADER_VERSION_COMPLETE VK_MAKE_API_VERSION(0, \([0-9]*\), \([0-9]*\), VK_HEADER_VERSION).*/\1.\2/p' "$hdr")
api="$api.$(sed -n 's/^#define VK_HEADER_VERSION \([0-9]*\)$/\1/p' "$hdr")"
install -d /usr/share/vulkan/icd.d
cat > /usr/share/vulkan/icd.d/radeon_xclipse_icd.aarch64.json <<JSON
{
    "ICD": {
        "api_version": "$api",
        "library_arch": "64",
        "library_path": "/usr/lib/xclipse/libvulkan_radeon.so"
    },
    "file_format_version": "1.0.1"
}
JSON
# The build tools only: anything they pulled in that nothing else needs goes too.
orphans=$(pacman -Qdtq || true)
[ -z "$orphans" ] || pacman -Rns --noconfirm $orphans
