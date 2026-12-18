# Credits

- **Denial** (GPL-3.0-or-later), https://github.com/denialwm/denial: the Wayland compositor and
  mobile shell the guest runs, installed from Denial's signed Arch repository.
- **Phonewave** (MIT), https://github.com/denialwm/phonewave: `rootfs/denial.service` is adapted
  from its `image/rootfs/usr/lib/systemd/system/denial.service`; the package list follows its
  `image/packages/base`.
- **Arch Linux ARM**: the guest's base system.
- **Linux** (GPL-2.0): the guest kernel, mainline stable, unmodified.
- **OneOS** (crisazas) and **Droid-VM**: crosvm, reused from the `ios-s24` port (and later its
  panel takeover).
