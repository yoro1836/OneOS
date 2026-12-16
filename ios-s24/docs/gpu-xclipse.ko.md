# GPU: Adreno → Xclipse 940

## S25가 하는 일
iOS 안의 Metal → metal2vulkan → Turnip(Adreno Vulkan) → virtio-gpu DRM native context →
호스트 virglrenderer drm2kgsl → KGSL.

## S24가 하는 일
iOS 안의 Metal → metal2vulkan → RADV-Darwin(Xclipse Vulkan) → virtio-gpu DRM native context(amdgpu) →
호스트 virglrenderer amdgpu context → `/dev/dri/renderD128`(sgpu).

### 게스트 (A1 이미지 빌드, `build-oneios.sh --s24`의 gpuaddon 단계)
- `guest/build-radv-darwin.sh`: radv-xclipse(`1fb017b`)에 `guest/radv-darwin/patches/` 8개를 얹어
  arm64e iOS 27용 `libvulkan_radeon.dylib`를 빌드함. 빌드 도구는 Turnip 단계가 준비한 meson·xcrun shim·
  iOS 스텁을 그대로 씀.
- Turnip 단계 다음에 RADV를 Turnip 자리(`libvulkan_freedreno.dylib`)에 넣고, 플러그인·addon 단계를
  돌린 뒤 Turnip 파일을 되돌려 놓음. 플러그인은 vendor 중립이고 로더는 `vk_icdGetInstanceProcAddr`를 찾는데,
  RADV도 이 심볼을 내보냄.
- metal2vulkan rt에 OneiOS 패치 0044(순서 보장 fetch)를 더함(`patches/oneios/0002-...`).
- 커널: 부트 인자 `oneios-gpu-amd=2`면 RADEON 규칙(open type 0x4149)을 쓰되, 플러그인 이름은
  `NativeAdrenoMetal`, CPU 합성 목록은 비움(`patches/oneios/0001-...`). `build-efi-disk.sh`가 S24일 때
  이 인자를 넣은 `unixnu-s24.toml`을 씀.
- 플러그인은 이미지가 아니라 부트 디스크의 `kernel.kc.gpuaddon`으로 들어감. 그래서 이미지 단계의
  `ONEIOS_ALLOW_NO_METAL=1`은 그대로 둠(그 단계는 gpuaddon보다 먼저 돌고, 그 플래그는
  "플러그인을 이미지에 굽지 않는다"는 뜻일 뿐임).

### 호스트 (CI, crosvm 빌드)
- `crosvm/patches/virglrenderer-s24-0001-amdgpu-guest-pages.patch`: amdgpu context가 BO를 호스트에서
  만들지 않고, 게스트가 넘긴 페이지를 `AMDGPU_GEM_USERPTR`로 GPU에 등록함.
- `crosvm/libdrm-amdgpu.sh`: 정적 libdrm 2.4.133 + radv-xclipse의 libdrm 패치 2개.
- `crosvm/patches/crosvm-s24-gpu-udmabuf-optional.patch`: `CROSVM_NO_UDMABUF=1`이면 udmabuf 없이도
  CREATE_GUEST_HANDLE을 광고함.
- `device/run-s24.sh`: `GPU=1`(기본)이면 `--virtio-mmio-gpu --gpu backend=virglrenderer,context-types=drm,...`.
  S25의 `--pre-alloc drm-host-mb`는 drm2kgsl 전용이라 넣지 않음.

## 확인 안 된 것
아무것도 아직 빌드·실행해 보지 않음. RADV iOS 빌드가 meson 설정을 통과하는지, 플러그인 빌드의
macho-check, rt 0044가 0036~0043 위에 붙는지, 폰에서 게스트가 GPU를 잡는지, 화면 경로(gpu-0)는
첫 빌드와 실행에서 확인해야 함.

## 화면
GPU 화면이 되면 `--kms-display ...,takeover=external`로 전환. Exynos 패치는 video mode라
제로카피 대신 이중 버퍼 CPU 복사(CROSVM_KMS_ZEROCOPY=1로 시험 가능).
