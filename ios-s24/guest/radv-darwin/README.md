# RADV for the S24's iOS 27 guest (radv-darwin)

`ios-s24/guest/build-radv-darwin.sh` applies these eight patches, in name order, to
[radv-xclipse](https://github.com/JimVulkan/radv-xclipse) at `1fb017b` (Mesa RADV for Samsung Xclipse GPUs) and
builds RADV for arm64e iOS 27 over the amdgpu virtio native context. The library then takes Turnip's place in the
NativeAdrenoMetal plug-in (metal2vulkan stays as it is).

| Patch | Where it comes from |
|---|---|
| 0001, 0007 | Mesa's `src/virtio/vdrm`, `virtgpu_drm.h` and vtest headers from mesa-droidvm `cecc0e9` |
| 0002–0005 | OneiOS (`userland/metal-amd/patches/mesa`, OneiOS `c801314`): the Darwin build with its `oneios_drm` stand-in for libdrm, `ac_rtld` without libelf, the vdrm Darwin backend, the amd/common part and ACO without `system()` on iOS. The radeonsi-only parts are left out |
| 0006, 0008 | written for this port: RADV's Darwin hook-ups (device listing, sync type, emulated timelines, empty submit, host memory import, Metal WSI) and a host without `VM_ALWAYS_VALID` (every BO in every submission) |

Mesa, radv-xclipse and libdrm are under the MIT license; their copyright and license notices are in their own
source trees (Mesa's `docs/license.rst`, radv-xclipse's `LICENSE`, libdrm's `COPYING`). The OneiOS patches keep the
license of the Mesa files they change. Nothing from Apple is in these patches; the iOS SDK and the guest's stubs
are only used on the build machine.
