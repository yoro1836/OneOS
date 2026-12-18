#!/usr/bin/env bash
# SPDX-License-Identifier: Apache-2.0
# Builds the Denial Mobile guest disk: the root that Phonewave's image/build --published makes for
# every phone (Denial OS: Arch Linux ARM, [denial] and [denial-phone], phonewave-system, the
# setup that makes the person's account), as a raw ext4 image for the VM.
# CI only (.github/workflows/denial-s24.yml): runs as root on a native arm64 runner.
# Usage: build-rootfs.sh MODULES_TARBALL
# Output: out/denial-s24/rootfs/denial-rootfs.img.gz (gzip, so the phone's busybox can unpack it)
#
# Same as image/build (Phonewave at PHONEWAVE_COMMIT), step for step:
#   packages image/packages/base + image/packages/phonewave from [denial-phone], [denial] and
#   Arch Linux ARM, into an empty root; pacman-repos and pacman-noextract; fstab with the
#   image's UUID; nothing that belongs to one phone; setup-session (no account: Denial's setup
#   makes it on first start).
# Different, because this is a VM and not a phone:
#   - pacman runs in an Arch Linux ARM bootstrap root (the runner is Ubuntu), not on the host.
#   - the guest kernel's modules go in /usr/lib/modules (a phone mounts its boot image's tail
#     there); no tail, so no hardware service turns on.
#   - Arch's mesa in place of mesa-denial, which has only freedreno and panfrost: the VM's GPU
#     is the Xclipse through the amdgpu virtio native context, drawn with zink on radv-xclipse
#     (gpu/build-radv.sh), named in a denial.service drop-in (rootfs/denial-vm.conf).
#   - a raw image, not Android's sparse one.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
top=$(cd "$here/../.." && pwd)
. "$here/../VERSIONS.env"
modules=${1:?modules tarball from build-kernel.sh}
[ "$(id -u)" = 0 ] || { echo "run as root" >&2; exit 1; }
[ "$(uname -m)" = aarch64 ] || { echo "run on an arm64 host" >&2; exit 1; }
work="$top/out/denial-s24/rootfs"
boot="$work/bootstrap"
root="$boot/mnt/root"     # the guest root, inside the bootstrap so its pacman reaches it
pw="$work/phonewave"
mkdir -p "$work"
cd "$work"

# Phonewave, for the package lists and the files image/build takes from its checkout.
if [ ! -d "$pw/.git" ]; then rm -rf "$pw"; git clone -q --filter=blob:none "$PHONEWAVE_URL" "$pw"; fi
git -C "$pw" fetch -q origin "$PHONEWAVE_COMMIT" 2>/dev/null || true
git -C "$pw" checkout -q "$PHONEWAVE_COMMIT"
img="$pw/image"

# Arch Linux ARM's tarball as the bootstrap, checked against its signing key.
curl -fsSL --retry 3 -o alarm.tar.gz "$ALARM_OS_URL/$ALARM_TARBALL"
curl -fsSL --retry 3 -o alarm.tar.gz.sig "$ALARM_OS_URL/$ALARM_TARBALL.sig"
export GNUPGHOME="$work/gnupg"; rm -rf "$GNUPGHOME"; mkdir -m 700 "$GNUPGHOME"
gpg --batch --keyserver hkps://keyserver.ubuntu.com --recv-keys "$ALARM_KEY"
# VALIDSIG names the signing (sub)key first and the primary key last.
gpg --batch --status-fd 1 --verify alarm.tar.gz.sig alarm.tar.gz 2>/dev/null | grep '^\[GNUPG:\] VALIDSIG ' | grep -q "$ALARM_KEY" ||
    { echo "Arch Linux ARM tarball is not signed by $ALARM_KEY" >&2; exit 1; }
# Denial's key, as Phonewave ships it, must be the pinned one.
key="$img/rootfs/usr/share/phonewave-system/denial-repo-key.asc"
fpr=$(gpg --batch --show-keys --with-colons "$key" | awk -F: '$1=="fpr"{print $10; exit}')
[ "$fpr" = "$DENIAL_KEY" ] || { echo "Denial repo key is $fpr, expected $DENIAL_KEY" >&2; exit 1; }

mounts=()
cleanup() { local i; for ((i=${#mounts[@]}-1; i>=0; i--)); do umount -l "${mounts[$i]}" 2>/dev/null || true; done; }
trap cleanup EXIT
bindm() { mount --bind "$1" "$2"; mounts+=("$2"); }
# A keyring with Arch Linux ARM's keys and Denial's, for pacman in the root given.
keyring() {
    cp "$key" "$1/root/denial-repo-key.asc"
    chroot "$1" /bin/bash -euo pipefail -c "
pacman-key --init >/dev/null
pacman-key --populate archlinuxarm >/dev/null
pacman-key --add /root/denial-repo-key.asc
pacman-key --lsign-key $DENIAL_KEY
rm /root/denial-repo-key.asc
"
}
# In a build chroot: no Landlock sandbox, and no free-space check (it cannot see the mount).
build_pacman() {
    sed -i 's/^#\?DisableSandbox.*//; s/^CheckSpace/#CheckSpace/; /^\[options\]/a DisableSandbox' "$1"
}

rm -rf "$boot"; mkdir -p "$boot"
bsdtar -xpf alarm.tar.gz -C "$boot"
for m in proc sys dev dev/pts; do bindm "/$m" "$boot/$m"; done
rm -f "$boot/etc/resolv.conf"; cp /etc/resolv.conf "$boot/etc/resolv.conf"
build_pacman "$boot/etc/pacman.conf"
keyring "$boot"

# image/build's pacman.conf with --published.
install -d "$boot/root/pw"
cp "$img/rootfs/etc/pacman.d/phonewave-noextract.conf" "$boot/root/pw/"
cat > "$boot/root/pw/pacman.conf" <<EOF
[options]
Architecture = aarch64
SigLevel = Required DatabaseOptional
LocalFileSigLevel = Optional
ParallelDownloads = 5
DisableSandbox
Include = /root/pw/phonewave-noextract.conf

[denial-phone]
SigLevel = Required TrustedOnly
Server = https://packages.denialwm.org/phone/\$arch

[core]
Server = http://mirror.archlinuxarm.org/\$arch/\$repo
[extra]
Server = http://mirror.archlinuxarm.org/\$arch/\$repo
[alarm]
Server = http://mirror.archlinuxarm.org/\$arch/\$repo
[aur]
Server = http://mirror.archlinuxarm.org/\$arch/\$repo

[denial]
SigLevel = Required TrustedOnly
Server = $DENIAL_REPO
EOF
grep -hv '^\s*\(#\|$\)' "$img/packages/base" "$img/packages/phonewave" > "$boot/root/pw/packages"

# The new root, as image/build makes it: only the few device nodes the install scripts need.
rm -rf "$root"
mkdir -p "$root"/{dev,proc,run,tmp,etc/pacman.d/hooks,var/lib/pacman}
mount -t tmpfs -o mode=0755 tmpfs "$root/dev"; mounts+=("$root/dev")
for node in null zero full random urandom tty; do touch "$root/dev/$node"; bindm "/dev/$node" "$root/dev/$node"; done
ln -s /proc/self/fd "$root/dev/fd"
ln -s /proc/self/fd/0 "$root/dev/stdin"
ln -s /proc/self/fd/1 "$root/dev/stdout"
ln -s /proc/self/fd/2 "$root/dev/stderr"
mount -t proc proc "$root/proc"; mounts+=("$root/proc")
mount -t tmpfs -o mode=0755 tmpfs "$root/run"; mounts+=("$root/run")
mount -t tmpfs tmpfs "$root/tmp"; mounts+=("$root/tmp")

chroot "$boot" /bin/bash -euo pipefail -c '
pacman -r /mnt/root --config /root/pw/pacman.conf --hookdir /mnt/root/etc/pacman.d/hooks \
    --logfile /root/pw/pacman.log -Sy --noconfirm $(cat /root/pw/packages)
'

# The partition layout: Phonewave's fstab with this image's UUID.
uuid=$(cat /proc/sys/kernel/random/uuid)
sed "s/@ROOT_UUID@/$uuid/" "$img/fstab" > "$root/etc/fstab"
install -d "$root/usr/lib/modules"

# The phone's pacman.conf: Denial's repositories before Arch's, and the files kept off a phone.
chroot "$root" /usr/lib/phonewave-system/pacman-repos > /dev/null
chroot "$root" /usr/lib/phonewave-system/pacman-noextract > /dev/null
rm -f "$root/etc/pacman.conf.before-denial-first" "$root/etc/pacman.conf.before-noextract-file"

# --- VM only ------------------------------------------------------------------------------
# For these steps: a keyring (the image ships none; pacman-keyring.service makes it), DNS,
# and a pacman that runs in a chroot. All three are put back below.
cp "$root/etc/pacman.conf" "$work/pacman.conf.guest"
build_pacman "$root/etc/pacman.conf"
rm -f "$root/etc/resolv.conf"; cp /etc/resolv.conf "$root/etc/resolv.conf"
keyring "$root"
# zink: Arch's mesa in place of mesa-denial (freedreno and panfrost only). phonewave-image
# still lists mesa-denial, so a pacman -Syu in the guest offers it back: answer no.
chroot "$root" /bin/bash -euo pipefail -c "
pacman -Sy
pacman -Rdd --noconfirm mesa-denial
pacman -S --noconfirm --needed mesa vulkan-icd-loader
"

# The guest's Vulkan driver (radv-xclipse over the virtio native context), built in the guest
# root so it links its own libraries.
rm -rf "$root/tmp/radv-src" "$root/tmp/radv-patches"
git clone -q --filter=blob:none "$RADV_XCLIPSE_URL" "$root/tmp/radv-src"
git -C "$root/tmp/radv-src" checkout -q "$RADV_XCLIPSE_COMMIT"
install -d "$root/tmp/radv-patches"
cp "$top"/ios-s24/guest/radv-darwin/patches/0001-*.patch "$top"/ios-s24/guest/radv-darwin/patches/0007-*.patch \
   "$here"/../gpu/patches/denial-*.patch "$root/tmp/radv-patches/"
cp "$here/../gpu/build-radv.sh" "$root/tmp/build-radv.sh"
chroot "$root" /bin/bash /tmp/build-radv.sh /tmp/radv-src /tmp/radv-patches
rm -rf "$root/tmp/radv-src" "$root/tmp/radv-patches" "$root/tmp/build-radv.sh"
install -Dm644 "$here/denial-vm.conf" "$root/etc/systemd/system/denial.service.d/vm.conf"
cp "$work/pacman.conf.guest" "$root/etc/pacman.conf"

# The guest kernel's modules, where a phone mounts its tail's.
zstd -dc "$modules" | tar -C "$root/usr" -xf -
# -------------------------------------------------------------------------------------------

# Nothing that belongs to one phone: each makes its own on first boot (image/build).
: > "$root/etc/machine-id"
rm -rf "$root"/etc/ssh/ssh_host_* "$root/etc/pacman.d/gnupg" "$root"/var/lib/pacman/sync/* \
       "$root"/var/cache/pacman/pkg/*
rm -f "$root/etc/.updated" "$root/var/.updated" "$root/etc/resolv.conf"
echo LANG=C.UTF-8 > "$root/etc/locale.conf"
touch "$root/usr/lib/clock-epoch"
# No person's account yet: Denial starts as denial-setup and its setup makes one.
chroot "$root" /usr/lib/phonewave-system/setup-session

cleanup; mounts=()
mkdir -p "$root/sys"
chmod 0755 "$root/dev" "$root/run"
chmod 0555 "$root/proc" "$root/sys"
chmod 1777 "$root/tmp"

# Content plus a quarter, rounded to MiB (image/build). The phone makes the file bigger and the
# guest grows into it (x-systemd.growfs in Phonewave's fstab).
size=$(du -s -B1M "$root" | cut -f1)
size=$((size + size / 4 + 256))
rm -f denial-rootfs.img denial-rootfs.img.gz
mkfs.ext4 -q -F -i 8192 -U "$uuid" -d "$root" denial-rootfs.img "${size}M"
pigz -6 denial-rootfs.img
ls -l "$work"/denial-rootfs.img.gz
