# Denial Mobile on Galaxy S24 (crosvm, pKVM)

S24에서 crosvm 게스트로 [Denial](https://github.com/denialwm/denial) 모바일 셸을 띄움.
crosvm은 `ios-s24`(oneos-ios-s24 모듈)에 있는 걸 그대로 씀.

## 단계
1. **지금**: 원 UI를 내리지 않고 Denial을 뒤에서 부팅. 화면은 VNC로 `127.0.0.1:5900`(폰 안에서만).
   `GPU=1`(기본): virtio-gpu 네이티브 컨텍스트 + radv-xclipse 위 zink. `GPU=0`: 2D만.
2. 1이 잘 되면: GPU 가속 (radv-xclipse `build-glibc.sh` + virtio 네이티브 컨텍스트 패치,
   호스트는 iOS의 virglrenderer amdgpu 경로).
3. 2도 되면: 화면 장악 (`switch-s24.sh` + `oneos-ios-drm`, 또는 KMS 장악 + 터치 evdev 직접 전달).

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

## 폰에서 (1단계)
1. oneos-ios-s24 모듈이 깔려 있어야 함(crosvm).
2. `denial-s24-ksu-module` 설치.
3. `denial-s24-disk` 안의 `Image`, `denial-rootfs.img.gz`를 내장 저장소 `Download/denial-s24`에 넣음.
4. 모듈 Action → 부팅. VNC 뷰어 앱에서 `127.0.0.1`, 포트 `5900`, 비밀번호 없음.
   터치는 마우스 포인터로 들어감. 처음 켜면 Denial 설정 화면에서 계정을 만듦.
5. 켜진 상태에서 Action: 상태와 콘솔 로그. 5초 안에 Vol- 를 누르면 끔.

## 남은 것
- 네트워크: 호스트 tap + NAT(`--virtio-mmio-net`).
