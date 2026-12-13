# Galaxy S24 (Exynos 2400) 포트: 문제와 해결책

SM-S921N (e1s, One UI 9 / Android 17)에서 OneOS를 돌리면서 만난 문제와, 각각을 어떻게 풀었는지 정리한 문서예요. 최신 동기화는 업스트림 0.5.73 기준입니다.

## Evolution X 12.4

- 업스트림 0.5.56의 Redmi Note 13 Pro 게스트 이미지(`evox17-garnet`)와 `evox` 패키지 세트를 사용합니다. 이미지와 SHA-256은 [다운로드 문서](download-images.md#evolution-x-17-redmi-note-13-pro-build)에 있습니다. S24는 `s25` APK에서 Evolution X를 테스트 미완료 상태로 표시합니다.
- 한국판 SM-S921N의 e1s에서 Samsung Vulkan 드라이버가 확인되면 Evolution X 세션에 `skiavkthreaded`를 기본 적용합니다. Infinity-X의 검은 화면 사례를 근거로 한 우회이며, Evolution X의 화면 출력과 블러는 실기기 확인이 필요합니다. `ONEOS_GUEST_RE_VULKAN=0`으로 이미지 기본값을 사용할 수 있습니다.
- e1s의 nits/lux 테이블이 들어가는 디스플레이 설정에서 중복 종료 태그를 제거했습니다.
- 업스트림 0.5.56의 `guest_fp_own.py`로 Evolution X 설정에서 게스트 PIN을 사용해 지문을 직접 등록합니다. `evox` 패키지에 포함되어 있으며, One UI 지문 목록은 가져오지 않습니다. SM-S921N의 초음파 센서에서는 아직 확인하지 못했습니다.

| 문제 | 원인 | 해결 |
|---|---|---|
| Infinity-X 게스트 검은 화면 | Exynos에서 SkiaGL(ANGLE 위)이 검게 그려짐 | 게스트 SurfaceFlinger를 Vulkan으로 강제: `debug.renderengine.backend=skiavkthreaded` (`guest_props.sh`) |
| 임시 루트라 복귀 때 재부팅하면 루트를 잃음 | KernelSU의 실시간 권한 표가 세션 중 바뀜 | `guest_runtime.sh` verify-return이 변경 내용만 출력하고 제자리 복귀. `$STATE/strict_return`로 재부팅 방식 복원 |
| 밝기 슬라이더가 어둡고 자동 밝기 이상 | 패널 정보 없어 폴드 값을 사용 | `ddc_xml`에 e1s 전용 nits/lux 테이블 (인자 `$3` auto, `$4` panel) |
| Pixel 게스트 화면 잠금 | 업스트림 jar에 S24 패치 없음 | services jar에 잠금 패치 적용 (4자리 이상 PIN, 6자리 이상 길이 응답) |
| Pixel 포크 지문 | 게스트가 지문을 지우거나 등록하면 One UI 쪽이 깨짐 | 읽기 전용 패치 (`fpreadonly`): 제거·무효화·등록 HAL 호출 차단 |
| 지문 아이콘이 거대한 덩어리로 그려짐 | HAL이 위치 0,0을 줌, 이미지에 pixel_pitch 없음 | sysfs 위치를 `ro.oneos.udfps_location`으로 전달, 픽셀 피치 오버레이 생성 |
| 사운드트리거 거부 시 오디오 HAL 재시작 반복 | 재시작 액션 | 재시작 대신 로그만 남김 |
| 게스트 잠금 비밀번호 분실 | - | 루트로 게스트 `data/system`의 `oneos_guest_lock*` 삭제 |

## Nothing OS 5.0

- 업스트림이 S24(Exynos)에 이미 `nothingos5-metroid` 이미지를 `nothing-f8u` 세트로 제공해요(테스트 미완료). 업스트림 jar에는 S24 패치가 없어서, Pixel처럼 `services_patched.jar`를 다시 만들어 `pk-lock`에 넣습니다.
- 기본 jar `adc98886`(nothing_r43)를 `baksmali d -a 36 -l`로 풀고 `guest_local_lock.py`(PIN 길이), `guest_auto_brightness.py`, `guest_fingerprint_readonly.py`, `guest_soundtrigger_no_hal_restart.py`를 적용 → `smali a -a 36` → `zip -0`. 결과 jar `25aac66f`, guards.txt `7ef03df8`(S24 줄과 `fpreadonly` 줄 추가).
- Nothing의 `DefaultHalFactory`는 문자열이 65536개를 넘는 dex에 있어 `const-string/jumbo`를 써요. 사운드트리거 패치가 그 형태도 받도록 고쳤습니다.
- 지문 위치는 업스트림 `guest_udfps_location.py`(이미 jar에 있음)를 쓰고, S24의 `guest_fingerprint_location.py`는 넣지 않았어요(같은 메서드를 두 번 고치게 됨).
- 화면이 검게 나오면 `ONEOS_GUEST_RE_VULKAN=1`로 Vulkan RenderEngine을 시험해 볼 수 있어요(Pixel에서는 블러가 사라졌던 설정이라 기본값은 이미지 그대로).

## 업스트림 병합 요령 (0.5.35 → 0.5.55 때)
- 스크립트 목록 충돌(`oneos_root.sh`, `RootScript.kt`, `StageAuditTest.kt`): 업스트림 목록에 `OneOSImsDmStub.apk`만 다시 추가.
- `ddc_xml`: S24 인자와 테이블 유지, 업스트림의 Tab S9 FE용 `lo` 추가.
- `guest_runtime.sh`: 제자리 복귀 유지 + 업스트림의 변경 항목 diff 출력.
- 업스트림이 `guest_local_lock.py`를 바꾸면 Pixel services jar를 다시 만들어야 해요. 기본 jar를 `baksmali -a 36 -l`로 풀고, S24 패치 5개를 적용하고, `smali a`로 다시 묶어 `zip -0`으로 넣은 뒤 `pk-lock`의 jar 해시와 `guards.txt`(biometric, fpreadonly 줄 포함)를 갱신합니다. 병합할 때마다 `pk-lock`은 새로 복사해야 해요.

## 업스트림 0.5.73 병합 (2026-12-13)
- 충돌 8개, 모두 양쪽 유지: 스크립트 목록에 `OneOSImsDmStub.apk`, make-overlays의 S24 지문 분기 + 업스트림 얼굴 기능 가드, 부트 애니메이션 넘김 + 워커 재시작 제한, 복귀 진단은 `p9`/`p10`.
- 자동 밝기: 업스트림도 0.5.57부터 `ddc_auto`로 lux 곡선을 넣어요. S24 곡선(`ddc_xml` `$3`)이 이미 있는 파일은 건너뛰게 했고, One UI 게스트에는 S24 곡선도 넣지 않아요(업스트림과 같은 규칙).
- Pixel 9 jar 기준이 `db4e639c`(r21, 업스트림 잠금 포함, 헬퍼는 classes5)로 바뀌어 S24 패치 5개로 다시 만듦 → `5cda738d`, guards `019faf30`, 세트 폴더 `out/overlays_pixel_komodo_r21`.
- Nothing jar 기준은 그대로(`adc98886`)라 `25aac66f` 재사용.
- `test-guest-local-lock.py`의 apktool 줄을 업스트림 make-overlays(`b -f`)에 맞춤.

## 빌드와 테스트
- SDK `platforms;android-37.0`, build-tools 37.0.0, JDK 21, `GH_PACKAGES_*`(read:packages).
- `./gradlew -Poneos.series=s25 -Poneos.testPackagesDir=pk-lock :app:assembleFullDebug`
- 테스트는 root가 아닌 사용자로: core:root 169, core:model 303, `scripts/test-guest-local-lock.py` 34 통과.
- 이전 S24 빌드와 같은 디버그 키로 서명하면 덮어 설치돼요. 폰 테스트는 아직입니다.
