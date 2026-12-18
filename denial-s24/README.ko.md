# Denial Mobile on Galaxy S24 (crosvm, pKVM)

S24에서 crosvm 게스트로 [Denial](https://github.com/denialwm/denial) 모바일 셸을 띄움.
crosvm은 `ios-s24`(oneos-ios-s24 모듈)에 있는 걸 그대로 씀.

## 단계
1. 원 UI를 내리지 않고 Denial을 뒤에서 부팅. 화면은 VNC로 `127.0.0.1:5900`(폰 안에서만). 됨.
2. GPU 가속: virtio-gpu amdgpu 네이티브 컨텍스트 + radv-xclipse (컴포지터 GLES, 셸 Vulkan).
   게스트 커널은 crosvm의 `drm2kgsl_host` 풀로 호스트 blob을 매핑(`kernel/patches/0002`). 됨.
3. **지금**: 화면 장악. `device/switch-denial.sh`가 iOS의 `switch-s24.sh`와 같은 방식으로 원 UI를 내리고
   `oneos-ios-drm`(oneos-ios-s24 모듈)이 VNC 화면을 패널(exynos-drm)에 그리고 터치를 돌려줌.
   나중에: crosvm `--kms-display` 직접 스캔아웃.

## 구조
- 게스트 커널: 메인라인 stable(`VERSIONS.env`), arm64 defconfig + `kernel/virt.config`.
  virtio-mmio 블록·GPU·입력·네트워크·콘솔을 내장해서 initramfs 없이 바로 부팅.
- 게스트 디스크: Phonewave(`PHONEWAVE_COMMIT`)의 `image/build --published`와 같은 방식으로 만든 Denial Mobile 이미지.
  같은 저장소·패키지 목록(`image/packages/base`, `phonewave`)·후처리·첫 실행 설정(setup-session).
  VM이라 바꾼 것: 모듈은 메인라인 커널 것, `mesa-denial` 대신 Arch `mesa` + radv-xclipse,
  `denial.service.d/vm.conf`로 zink 지정, 안드로이드 sparse 대신 raw ext4.
  주의: `phonewave-image`가 `mesa-denial`에 의존해서 게스트에서 `pacman -Syu`하면 다시 깔려고 함.
- 빠진 것(폰 전용): perpetua 커널, Phonewave의 모뎀(dmail/qrtr/rmtfs), 지문, 센서(steinerd),
  Adreno Mesa, Qualcomm DSP·KeyMint, 부트 이미지. VM에는 그 하드웨어가 없음.

## 빌드 (CI만)
`.github/workflows/denial-s24.yml`: `denial-s24-kernel`, `denial-s24-disk`, `denial-s24-ksu-module`.

## 폰에서
1. oneos-ios-s24 모듈이 깔려 있어야 함(crosvm, oneos-ios-drm).
2. `denial-s24-ksu-module` 설치.
3. `denial-s24-disk` 안의 `Image`, `denial-rootfs.img.gz`를 내장 저장소 `Download/denial-s24`에 넣음.
4. 모듈 Action → 원 UI가 내려가고 Denial이 패널에 뜸(`TAKEOVER=1`, 기본).
   돌아오기: Vol+ 와 Vol- 를 1.5초. Denial이 꺼지고 원 UI가 20~30초 뒤 돌아옴. 실패 이유는 `logs/switch.log`.
   처음 켜면 Denial 설정 화면에서 계정을 만듦.
5. `TAKEOVER=0`이면 원 UI는 그대로, VNC 뷰어 앱에서 `127.0.0.1`, 포트 `5900`, 비밀번호 없음.
   켜진 상태에서 Action: 상태와 콘솔 로그. 5초 안에 Vol+ 는 패널로 넘김, Vol- 는 끔.

## 남은 것
- 네트워크: 호스트 tap + NAT(`--virtio-mmio-net`).
