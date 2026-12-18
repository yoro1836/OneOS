#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
# Builds the Denial guest kernel: arm64 Image (all VM drivers built in) and a modules tarball.
# CI only (.github/workflows/denial-s24.yml); runs natively on an arm64 runner.
# Output: out/denial-s24/kernel/{Image,modules.tar.zst,config}
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../.." && pwd)
. "$here/../VERSIONS.env"
out="$root/out/denial-s24/kernel"
src="$root/out/denial-s24/linux-src"
mkdir -p "$out"
if [ ! -f "$src/Makefile" ]; then
    rm -rf "$src"; mkdir -p "$src"
    curl -fsSL --retry 3 "$LINUX_URL" | tar -xz -C "$src" --strip-components=1
fi
cd "$src"
# Guest patches (kernel/patches/*.patch), once: a re-run reuses the patched tree.
for p in "$here"/patches/*.patch; do
    [ -e "$p" ] || continue
    stamp=".denial-$(basename "$p").applied"
    [ -f "$stamp" ] && continue
    patch -p1 --forward < "$p"
    touch "$stamp"
done
make ARCH=arm64 defconfig
scripts/kconfig/merge_config.sh -m .config "$here/virt.config"
make ARCH=arm64 olddefconfig
# merge_config only warns; a VM driver that did not stick would boot to nothing.
missing=0
while IFS= read -r line; do
    case "$line" in CONFIG_*=y) grep -qx "$line" .config || { echo "not set: $line" >&2; missing=1; } ;; esac
done < "$here/virt.config"
[ "$missing" = 0 ] || exit 1
make ARCH=arm64 -j"$(nproc)" Image modules
cp arch/arm64/boot/Image .config "$out/"
mv "$out/.config" "$out/config"
rm -rf "$out/modroot"
make ARCH=arm64 INSTALL_MOD_PATH="$out/modroot" INSTALL_MOD_STRIP=1 modules_install
rm -f "$out"/modroot/lib/modules/*/build
tar -C "$out/modroot" -cf - lib | zstd -19 -T0 -o "$out/modules.tar.zst" -f
rm -rf "$out/modroot"
ls -l "$out"
