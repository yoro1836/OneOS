# Credits

- **Denial** (GPL-3.0-or-later), https://github.com/denialwm/denial: the Wayland compositor and
  mobile shell the guest runs, installed from Denial's signed Arch repository.
- **Phonewave** (MIT), https://github.com/denialwm/phonewave: `rootfs/build-rootfs.sh` follows its
  `image/build --published` (package lists, repositories, post-install steps) at the pinned commit.
- **Arch Linux ARM**: the guest's base system.
- **Linux** (GPL-2.0): the guest kernel, mainline stable, with `kernel/patches`.
- **OneOS** (crisazas) and **Droid-VM**: crosvm, reused from the `ios-s24` port (and later its
  panel takeover).
