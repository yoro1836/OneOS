# S25(Gunyah) → S24(pKVM) 포팅 목록

가상화는 crosvm(Droid-VM) 그대로. 바뀌는 건 호스트 쪽 화면 장악, GPU, 일부 브리지뿐.

| 부분 | S25 (Gunyah) | S24 (pKVM) | 상태 |
|---|---|---|---|
| crosvm | Droid-VM crosvm + OneOS 패치 | 같은 것 + S24 패치 2개(Exynos 화면) | 완료 |
| 하이퍼바이저 옵션 | `--hypervisor gunyah --protected-vm-pseudo-unprotected --prepare-lend-mthp-mode` | `--hypervisor kvm` | 완료 |
| 호스트 모듈 | gunyah-host-share, gh-unmovable, gh_hugepage_reserve, udmabuf(msm_prime) | 필요 없음 | 뺌 |
| droidvm-shim, SHIM parcel | 필요 | 필요 없음 | 뺌 |
| 게스트 RAM | hugepage 풀 | 일반 메모리(pKVM이 고정), MemAvailable로 크기 결정 | 완료 |
| edk2-gunyah 펌웨어 | 사용 | 그대로 사용 (FDT·HVC PSCI, DMA 풀은 없으면 건너뜀) | 변경 없음 |
| GunyahDataBlock | virtio-mmio 블록 | 그대로 (하이퍼콜 없음) | 변경 없음 |
| 네이티브 EL1 XNU 패치 | oneos-gunyah-* | 그대로 (하이퍼콜 없음) | 변경 없음 |
| ADT / 기기 정보 | iPhone18,2, FDT에서 생성 | 그대로 (패널도 1080x2340로 같음) | 변경 없음 |
| vCPU 배치 | Oryon 2+2 | A720 4개(5,6,7,8), capacity·cluster는 sysfs에서 읽음 | 완료 |
| vCPU ID(MIDR) | Gunyah 가상 MIDR 하나 | 실제 코어 MIDR (A520/A720/X4) | pacprobe로 확인 필요 |
| PAC (arm64e) | 확인됨 | pKVM이 ptrauth 허용, pacprobe로 확인 필요 | 확인 필요 |
| 화면 (GPU 없이) | VNC → oneos-ios-drm | 같은 방식이 기본 부팅, Exynos composer 이름 자동 탐지 (VNC 직접 보기는 `--vnc` 디버그) | 완료 |
| 화면 (GPU, 제로카피) | `--kms-display` (Qualcomm SDE cmd mode) | 같은 옵션 + Exynos video mode 패치(이중 버퍼, OUT_FENCE_PTR, CPU 복사) | 패치 완료, GPU 뒤에 사용 |
| GPU | Adreno 830, Turnip + drm2kgsl | Xclipse 940, RADV + amdgpu native context | 설계만 (gpu-xclipse.ko.md) |
| hw 브리지 | 밝기·배터리·열·진동·버튼 + QRTR SSC 센서 | 그대로, 모션 센서만 끔 (Exynos엔 QRTR SSC 없음) | 완료 (모션은 나중) |
| Wi-Fi 브리지 | wlan0 + wpa_supplicant | 아직 끔 (S24 Exynos 경로 확인 필요) | 나중 |
| KernelSU 자동 시작 모듈 | oneos-ios-boot | 아직 없음 | 나중 |
| 원 UI 복귀 | 재부팅 또는 서비스 재시작 | Vol+ Vol- 1.5초, VM 종료 시 자동 | 완료 |
