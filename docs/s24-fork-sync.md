# S24 (Exynos 2400) fork: upstream sync notes

Notes for merging upstream OneOS into the Galaxy S24 (SM-S921N) fork. Latest sync: 0.5.35 -> 0.5.55 (branch `claude/project-thread-938hwl`).

## What the fork carries on top of upstream
- IMS DM stub (`OneOSImsDmStub.apk`) in the session script lists.
- S24 panel (`e1s`) brightness and lux tables in `ddc_xml` (`guest_prepare.sh`), with extra args `$3` auto and `$4` panel.
- In-place return when the host root grant table changed (`guest_runtime.sh` verify-return; `$STATE/strict_return` restores the reboot). A forgotten guest lock: delete `oneos_guest_lock*` in guest data/system as root.
- Guest Vulkan renderer for Exynos (`debug.renderengine.backend=skiavkthreaded`, `guest_props.sh`): SkiaGL over ANGLE renders black.
- Pixel guest `services_patched.jar` with five S24 patches: `guest_local_lock.py`, `guest_auto_brightness.py`, `guest_fingerprint_readonly.py`, `guest_fingerprint_location.py`, `guest_soundtrigger_no_hal_restart.py`.

## Merge 0.5.35 -> 0.5.55: conflicts and resolutions
- `oneos_root.sh`, `RootScript.kt`, `StageAuditTest.kt`: take upstream's lists, re-add `OneOSImsDmStub.apk`.
- `guest_prepare.sh` `ddc_xml`: keep S24 args/tables, add upstream's `lo` (Tab S9 FE scales from 1.0, others from 1.5).
- `guest_runtime.sh`: keep the in-place return, use upstream's `diff` output of changed grants.

## Rebuilding the Pixel jar (needed when guest_local_lock.py or the base jar changes)
1. Download the base jar by hash (see `packages/pixel9-sultra.sha256` and `remote.txt`, release `sets-1` of fahadalijaved/OneOS-files).
2. `baksmali d -a 36 -l` each `classesN.dex` (`-l` is required). smali/baksmali 3.0.3 jars are not fat: put dexlib2, util, jcommander, guava and antlr-runtime on the classpath.
3. Run the five patches (`ONEOS_GUEST_LOCK_HELPER_DEX=smali_classes4` for the lock one), `smali a -a 36` each dir, `zip -0` the four dex files into a copy of the jar.
4. Copy `app-android/packages` to `app-android/pk-lock`; set the new jar hash in `pixel9-sultra.sha256` and in `guards.txt`; add the S24 comment lines (including `fpreadonly`; `guest_prepare.sh` also needs `biometric`); re-pin guards.txt's own sha. Regenerate pk-lock after every merge.
5. Put jar and guards.txt in `out/overlays_pixel_komodo_r20/` (the dir named in `app/build.gradle.kts`).

pk-lock, out and `switcher/assets/guest_manager.apk` are local build inputs, not committed.

## Build and test
- SDK: `platforms;android-37.0` (sdkmanager `--channel=3`), build-tools 37.0.0, JDK 21; `GH_PACKAGES_USER/TOKEN` with read:packages; Maven Central needs a mirror init script in cloud containers.
- `./gradlew :guest:assembleDebug`, copy the APK to `switcher/assets/guest_manager.apk`.
- `./gradlew -Poneos.series=s25 -Poneos.testPackagesDir=pk-lock :app:assembleFullDebug`.
- Tests must run as a non-root user (`:core:root:test`, `:core:model:test`; plus `python3 -I scripts/test-guest-local-lock.py`). Last run: 169 / 303 / 34 passing.
- Sign with the debug key used for earlier S24 builds so installs update in place.

Not phone-tested as of this sync.
