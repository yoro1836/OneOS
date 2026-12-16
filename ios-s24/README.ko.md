# OneOS iOS → Galaxy S24 (Exynos 2400, pKVM)

crisazas/OneOS `ios` 브랜치(S25, Gunyah)를 S24(SM-S921x, 잠긴 부트로더, 임시 루트, /dev/kvm)로
옮기는 작업. 이 폴더는 OneOS 포크의 `ios/` 옆에 `ios-s24/`로 두는 구조이고, `ios/`는 건드리지 않음.

가상화는 Droid-VM crosvm 그대로. 바뀌는 건 화면 장악(Exynos DRM), GPU(Xclipse, 아직 실행 전),
일부 브리지. 자세한 표는 `docs/port-inventory.ko.md`.

## 들어 있는 것
- `ksu-module/`: KernelSU 모듈. CI가 빌드한 crosvm, 펌웨어, `oneos-ios-drm`, 브리지, pacprobe를 담음.
  Action 버튼 하나로 PAC 확인과 iOS 부팅을 함(터미널 필요 없음). 설정은 모듈 폴더의 `settings.conf`.
- `device/run-s24.sh`, `device/switch-s24.sh`: 폰에서 도는 부팅 스크립트와 패널 장악 스크립트.
  모듈과 PC 스크립트가 같은 파일을 씀.
- `crosvm/build.sh`: upstream `ios/crosvm/build.sh`를 그대로 쓰되, 패치 폴더에 S24 패치를 더하고
  `crosvm/libdrm-amdgpu.sh`의 정적 libdrm으로 virglrenderer amdgpu context를 빌드해서
  결과를 `out/ios-s24/`에 둠. CI(Docker)에서만 빌드.
- `crosvm/patches/`
  - `crosvm-s24-kms-exynos-video-mode.patch`: `--kms-display`를 Exynos(video mode DSI) 용으로.
    표준 `OUT_FENCE_PTR`, 이중 버퍼, SDE 전용 속성 생략, 제로카피 대신 CPU 복사.
  - `crosvm-s24-kms-external-composer.patch`: external 장악 때 Qualcomm composer 이름 대신
    `CROSVM_KMS_COMPOSER`로 받은 Samsung composer 이름을 확인.
  - `crosvm-s24-gpu-udmabuf-optional.patch`, `virglrenderer-s24-0001-amdgpu-guest-pages.patch`:
    Xclipse GPU 호스트 쪽(`docs/gpu-xclipse.ko.md`).
- `crosvm/libdrm/`: radv-xclipse의 libdrm 패치 2개(원본 그대로).
- `guest/`: iOS 게스트용 RADV-Darwin 빌드 스크립트와 패치 8개(`guest/radv-darwin/README.md`).
- `patches/oneios/`: `--s24`일 때만 OneiOS에 얹는 패치(커널 `oneios-gpu-amd=2`, metal2vulkan rt 0044).
- `crosvm/patches-optional/`: pKVM이 거부하는 메모리 슬롯 플래그(READONLY, LOG_DIRTY)를 로그로 설명하는 진단 패치(기본 미적용).
- `scripts/`: PC에서 adb로 같은 일을 하는 스크립트(선택). `boot-s24-kvm.sh`는 기본으로 패널 장악,
  `--vnc`는 디버그용. `run-pacprobe-kvm.sh`는 PAC 확인.
- `server/build-images.sh`: 내 서버(arm64 A1 또는 x86_64)에서 iOS 이미지를 한 줄로 만드는 스크립트.
- `.github/workflows/oneos-ios-s24.yml` (원본은 `ci/oneos-ios-s24.yml`): GitHub Actions.
  마지막 job이 KernelSU 모듈을 묶음. `builder-arm64` job은 arm64 러너에서 빌더 이미지와 오픈소스 부분을
  빌드해서 arm64 서버에서 되는지 확인만 함. Apple 파일은 받지도 만들지도 않음.

부팅은 OneOS 방식: 원 UI의 SurfaceFlinger와 composer를 멈추고 iOS를 패널에 바로 그림.
GPU가 붙기 전까지는 crosvm simplefb 화면을 127.0.0.1 전용 내부 소켓으로 받아 upstream
`oneos-ios-drm`이 그림(upstream의 GPU 없는 경로와 같음). Vol+ Vol- 1.5초면 원 UI로 돌아오고
기본은 iOS도 꺼짐(`KEEP_VM=1`이면 켜 둠).

## 첫 실행 순서 (폰에서, 터미널 없이)
1. **모듈 설치**: GitHub Actions 실행 결과에서 `oneos-ios-s24-ksu-module` 아티팩트(zip)를 받아
   KernelSU 매니저 → 모듈 → 설치. 재부팅은 필요 없음.
2. **PAC 확인**: 모듈의 Action 버튼을 처음 누르면 코어 0, 4, 7, 9에서 차례로 확인하고 결과를
   그 화면에 보여줌(1~2분). 모두 `PACPROBE VERDICT usable`이어야 iOS가 돔. `midr=` 값도 같이 나옴.
   다시 하려면 Action을 누르고 5초 안에 Vol-.
3. **이미지 넣기**: 직접 만든 `os.img systemos.img app.img data.seed droidvm-disk.img`를
   USB 파일 전송으로 내장 저장소 `Download/oneos-ios/` 폴더에 복사. 다음 Action 때 자동으로 옮겨짐.
4. **부팅**: Action을 다시 누르면 원 UI가 꺼지고 iOS가 패널에 뜸. 돌아오기는 Vol+ Vol- 1.5초.

## iOS 이미지 만들기 (내 서버에서, 한 줄)
iOS 이미지 5개(os.img, systemos.img, app.img, data.seed, droidvm-disk.img)는 Apple 파일이 들어가서
CI에서는 못 만들고 내 서버나 PC에서만 만듦. arm64 서버(Oracle Cloud Ampere A1 등)와 x86_64 모두 됨.

1. 서버에 SSH로 들어가서 이 한 줄만 실행:
   ```
   bash <(curl -fsSL https://raw.githubusercontent.com/yoro1836/OneOS/oneos/ios-s24/server/build-images.sh)
   ```
   - 아키텍처, 페이지 크기, 디스크(약 38 GB, 이미지 단계에서만 약 34 GiB), Docker를 확인하고, Docker나 git이 없으면 설치할지 물어봄.
   - `~/oneos-ios-s24`에 이 브랜치를 받고, 빌드를 백그라운드로 돌림. SSH 창을 닫아도 계속 돎.
   - 빌드가 Apple 서버에서 iOS 27.0.1(24A446) IPSW 중 필요한 13개 파일(약 10.6 GiB)만 받아서 서버에만 둠.
2. 같은 줄을 다시 치면 진행 상황(로그 끝부분)이 나오고, 끝나면 결과가 나옴.
3. 끝나면 `~/oneos-ios-images`의 5개 파일을 폰의 `Download/oneos-ios` 폴더로 옮기고 모듈의 Action을 누름.

arm64 서버에서 알아둘 것:
- arm64 리눅스용 NDK는 r31 beta 1이 처음이고, 구글이 초기(알파) 단계라고 함. x86_64는 원래대로 r28c.
- 페이지가 4 KiB가 아닌 커널(Oracle Linux UEK 같은 64 KiB)에서는 NDK 문제가 알려져 있어서
  Ubuntu 24.04 이미지를 권장함. 스크립트가 경고를 띄움.
- 예전에 받아 둔 `ikernel-root`(iOS 27.2.1에서 풀어낸 파일 트리)는 이 빌드에 못 씀.
  이 빌드는 27.0.1(24A446)에 맞춰 고정돼 있고, APFS 이미지와 trust cache를 원본 dmg에서 직접 만들기 때문.
- 업스트림에서 바꾼 파일은 세 개:
  - `ios/docker/Dockerfile`: arm64일 때 NDK r31, glslc, 네이티브 gcc.
  - `ios/scripts/build-oneios.sh`: `--s24` 옵션 추가. 이미지 세트에 kernel.kc를 안 넣고(부트 디스크가 커널을 가짐),
    FairPlay/sapd 키트와 카메라 플러그인을 뺌. `ios-s24/patches/oneios/`를 OneiOS에 얹고,
    gpuaddon 단계에서 Turnip 대신 RADV-Darwin으로 Metal 플러그인을 만듦.
    이게 없으면 이미지 단계가 사용법만 출력하고 멈춤.
  - `ios/scripts/build-efi-disk.sh`: S24일 때 부트 인자에 `oneios-gpu-amd=2`를 넣은 설정을 씀.

그 외 빌드는 전부 CI가 함.

## 아직 안 된 것
Xclipse GPU 실행 확인(`docs/gpu-xclipse.ko.md`), 모션 센서(Exynos 센서 허브), Wi-Fi 브리지, 자동 시작 모듈,
오디오. GPU 없이 iOS는 CPU로 그려서 느림.

## 크레딧과 라이선스
upstream OneOS `ios/` (Apache-2.0)의 일부를 고친 것이고, 원작자 표기는 `ios/CREDITS.md`를 그대로 따름:
OneOS (Fahad Ali Javed, crisazas `ios` 브랜치), OneiOS (akshaynexus 외), UniXNU / Droid-VM
(crosvm, virglrenderer, edk2-gunyah, UniXNU-droidvm, gh-hugepage-reserve, gunyah_host_mod),
metal2vulkan (steelbrain), Mesa, OneLineage (WeWaffles), Diabl0w.
GPU 쪽은 radv-xclipse (JimVulkan, MIT), libdrm (MIT), mesa-droidvm 기반. 출처는
`guest/radv-darwin/README.md`, `crosvm/libdrm/README.md`.
이 폴더의 파일은 Apache-2.0. crosvm 패치는 crosvm 라이선스(BSD-3-Clause), virglrenderer·Mesa·libdrm
패치는 각 프로젝트의 MIT 라이선스를 따름.
**Apple 바이너리·IPSW·커널캐시·SDK는 여기에 없고, CI도 받지 않음.**
