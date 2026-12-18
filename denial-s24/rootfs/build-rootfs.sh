#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
# Builds the Denial Mobile guest disk: Arch Linux ARM + Denial, as a raw ext4 image.
# CI only (.github/workflows/denial-s24.yml): runs as root on a native arm64 runner, so the
# package scripts run in a plain chroot (no QEMU).
# Usage: build-rootfs.sh MODULES_TARBALL
# Output: out/denial-s24/rootfs/denial-rootfs.img.gz (gzip, so the phone's busybox can unpack it)
#
# Guest login: user "denial", password "denial" (change it with passwd in the VM).
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
top=$(cd "$here/../.." && pwd)
. "$here/../VERSIONS.env"
modules=${1:?modules tarball from build-kernel.sh}
[ "$(id -u)" = 0 ] || { echo "run as root" >&2; exit 1; }
[ "$(uname -m)" = aarch64 ] || { echo "run on an arm64 host" >&2; exit 1; }
work="$top/out/denial-s24/rootfs"
root="$work/root"
user=denial
mkdir -p "$work"

# Arch Linux ARM's tarball, checked against its signing key.
cd "$work"
curl -fsSL --retry 3 -o alarm.tar.gz "$ALARM_OS_URL/$ALARM_TARBALL"
curl -fsSL --retry 3 -o alarm.tar.gz.sig "$ALARM_OS_URL/$ALARM_TARBALL.sig"
export GNUPGHOME="$work/gnupg"; rm -rf "$GNUPGHOME"; mkdir -m 700 "$GNUPGHOME"
gpg --batch --keyserver hkps://keyserver.ubuntu.com --recv-keys "$ALARM_KEY"
# VALIDSIG names the signing (sub)key first and the primary key last.
gpg --batch --status-fd 1 --verify alarm.tar.gz.sig alarm.tar.gz 2>/dev/null | grep '^\[GNUPG:\] VALIDSIG ' | grep -q "$ALARM_KEY" ||
    { echo "Arch Linux ARM tarball is not signed by $ALARM_KEY" >&2; exit 1; }
curl -fsSL --retry 3 -o denial-repo-key.asc "$DENIAL_KEY_URL"
fpr=$(gpg --batch --show-keys --with-colons denial-repo-key.asc | awk -F: '$1=="fpr"{print $10; exit}')
[ "$fpr" = "$DENIAL_KEY" ] || { echo "Denial repo key is $fpr, expected $DENIAL_KEY" >&2; exit 1; }

rm -rf "$root"; mkdir -p "$root"
bsdtar -xpf alarm.tar.gz -C "$root"

mounts=()
cleanup() { local m; for ((i=${#mounts[@]}-1; i>=0; i--)); do umount -l "${mounts[$i]}" 2>/dev/null || true; done; }
trap cleanup EXIT
for m in proc sys dev dev/pts; do mount --bind "/$m" "$root/$m"; mounts+=("$root/$m"); done
rm -f "$root/etc/resolv.conf"; cp /etc/resolv.conf "$root/etc/resolv.conf"

# Arch's own repos, then Denial's (as Denial's install.sh writes it).
grep -q '^\[denial\]' "$root/etc/pacman.conf" || cat >> "$root/etc/pacman.conf" <<CONF

[denial]
SigLevel = Required TrustedOnly
Server = $DENIAL_REPO
CONF
# In a build chroot: no Landlock sandbox, and no free-space check (it cannot see the chroot's mount).
sed -i 's/^#\?DisableSandbox.*//; s/^CheckSpace/#CheckSpace/; /^\[options\]/a DisableSandbox' "$root/etc/pacman.conf"
cp denial-repo-key.asc "$root/root/"
grep -v '^[[:space:]]*\(#\|$\)' "$here/packages" > "$root/root/packages"
chroot "$root" /bin/bash -euo pipefail -c "
pacman-key --init
pacman-key --populate archlinuxarm
pacman-key --add /root/denial-repo-key.asc
pacman-key --lsign-key $DENIAL_KEY
rm /root/denial-repo-key.asc
# The tarball's kernel and firmware are for real boards; the VM boots its own kernel.
for p in linux-aarch64 linux-firmware; do pacman -Q \$p >/dev/null 2>&1 && pacman -Rdd --noconfirm \$p; done
pacman -Syu --noconfirm --needed \$(cat /root/packages)
rm /root/packages
"

# The guest's Vulkan driver (radv-xclipse over the virtio native context), built in the guest root
# so it links Arch's own libraries. zink in Arch's Mesa turns it into EGL/GL for Denial.
rm -rf "$root/tmp/radv-src" "$root/tmp/radv-patches"
git clone -q --filter=blob:none "$RADV_XCLIPSE_URL" "$root/tmp/radv-src"
git -C "$root/tmp/radv-src" checkout -q "$RADV_XCLIPSE_COMMIT"
install -d "$root/tmp/radv-patches"
cp "$top"/ios-s24/guest/radv-darwin/patches/0001-*.patch "$top"/ios-s24/guest/radv-darwin/patches/0007-*.patch \
   "$here"/../gpu/patches/denial-*.patch "$root/tmp/radv-patches/"
cp "$here/../gpu/build-radv.sh" "$root/tmp/build-radv.sh"
chroot "$root" /bin/bash /tmp/build-radv.sh /tmp/radv-src /tmp/radv-patches
rm -rf "$root/tmp/radv-src" "$root/tmp/radv-patches" "$root/tmp/build-radv.sh"

# The guest kernel's modules.
zstd -dc "$modules" | tar -C "$root/usr" -xf -

# The guest user and Denial's session on tty1.
chroot "$root" /bin/bash -euo pipefail -c "
id $user >/dev/null 2>&1 || useradd -m -G wheel,video,input,audio -s /bin/bash $user
echo '$user:denial' | chpasswd
userdel -r alarm 2>/dev/null || true
"
install -d -m 750 "$root/etc/sudoers.d"
echo '%wheel ALL=(ALL:ALL) ALL' > "$root/etc/sudoers.d/10-wheel"; chmod 440 "$root/etc/sudoers.d/10-wheel"
sed "s/@USER@/$user/" "$here/denial.service" > "$root/etc/systemd/system/denial.service"
install -d "$root/etc/denial"
chroot "$root" systemctl enable denial.service NetworkManager.service sshd.service
chroot "$root" systemctl disable systemd-networkd.service systemd-resolved.service 2>/dev/null || true
printf '[zram0]\nzram-size = ram / 2\n' > "$root/etc/systemd/zram-generator.conf"
echo denial-s24 > "$root/etc/hostname"
# The phone extends the image file (sparse); systemd grows the filesystem to fit at boot.
printf '/dev/vda / ext4 rw,relatime,x-systemd.growfs 0 1\n' > "$root/etc/fstab"
: > "$root/etc/machine-id"
rm -f "$root/etc/resolv.conf"; ln -s /run/NetworkManager/resolv.conf "$root/etc/resolv.conf"
rm -rf "$root"/var/cache/pacman/pkg/* "$root"/var/lib/pacman/sync/*

cleanup; mounts=()
# A tight image: the phone makes the file bigger and the guest grows into it.
size=$(du -s -B1M "$root" | cut -f1)
size=$((size + size / 4 + 512))
rm -f denial-rootfs.img denial-rootfs.img.gz
mkfs.ext4 -q -F -L denial-root -d "$root" denial-rootfs.img "${size}M"
pigz -6 denial-rootfs.img
ls -l "$work"/denial-rootfs.img.gz
