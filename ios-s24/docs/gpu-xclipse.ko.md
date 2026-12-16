# GPU: Adreno → Xclipse 940 설계 메모

## S25가 하는 일
iOS 안의 Metal → metal2vulkan → Turnip(Adreno Vulkan) → virtio-gpu DRM native context →
호스트 virglrenderer drm2kgsl → KGSL. BO는 게스트 메모리(pre-alloc 풀)에 있어서 실행 중에
메모리 슬롯을 새로 만들 일이 없음.

## S24에서 막히는 점
- Xclipse 커널 드라이버(sgpu)는 이름이 `amdgpu`이고 표준 AMDGPU ioctl을 씀. virglrenderer에
  amdgpu native context(`src/drm/amdgpu`)가 있지만 호스트가 BO를 만들고 blob으로 게스트에 매핑함.
  pKVM은 실행 중 새 메모리 슬롯·삭제·읽기 전용 슬롯을 막으므로 이 매핑이 안 됨.
- Venus도 장치 메모리 매핑 때문에 같은 문제.

## 방향
1. 게스트: iOS용 RADV(radv-xclipse, Mesa) + metal2vulkan. OneiOS가 Turnip을 iOS SDK로 빌드하는
   방식(gpuaddon) 그대로, Turnip 자리에 RADV + amdgpu virtio 백엔드.
2. 호스트: virglrenderer amdgpu native context를 drm2kgsl처럼 바꿈. BO를 호스트에서 할당하지 않고,
   게스트 풀 메모리를 `AMDGPU_GEM_USERPTR`로 GPU에 넘김 (sgpu가 USERPTR 지원).
   그러면 런타임 메모리 슬롯이 필요 없음.
3. 빌드: Android용 libdrm_amdgpu 필요, virglrenderer 빌드 목록에 amdgpu 파일 추가.
4. 화면: GPU가 되면 `--kms-display ...,takeover=external`로 전환. Exynos 패치는 video mode라
   제로카피 대신 이중 버퍼 CPU 복사(CROSVM_KMS_ZEROCOPY=1로 시험 가능).

## 순서
GPU 없이(CoreAnimation CPU 렌더링, 느림) iOS가 패널에 뜨는 것부터 확인 → 그 다음 GPU.
iDroid S24 포크의 RADV 패치(/mnt/project-files/idroid-s24/radv/)는 호스트 쪽 API 전달 방식이라
모델은 다르지만 Xclipse용 RADV 수정은 참고할 수 있음.
