# Android APK verification

This workflow is independent of the upstream multi-platform release workflow.
It builds release-mode APKs in an isolated checkout using a disposable test
signing key generated at run time, verifies APK signatures, captures actual
package/build/ABI metadata and SHA-256 checksums, and uploads the artifacts.
It does not need the original maintainer's signing secrets or publish a release.
Test APKs can be installed on a compatible clean device, but the key changes
between CI runs: uninstall the test build before installing a different run.
Do not use these APKs to upgrade an existing app; uninstalling loses local data.

The emulator job installs the x86_64 split APK on a fresh Android API 35 AVD,
checks installation, launch, foreground activity and matching process PID for
30 seconds, and retains logs and screenshots. Download android-test-apks and
android-emulator-evidence from the workflow. Inspect logs and screenshots even
when the process remains alive. This is not full UI integration or physical
ARM device acceptance. Production/persistent personal Android signing remains
separate and must use an appropriately protected, stable user-owned key.

CI uses a separate Ubuntu 22.04 emulator runner. If access to /dev/kvm is not
available, the action attempts software emulation with a longer boot timeout.
The run records the acceleration mode. It must still pass the exact same
install, foreground process and screenshot checks; a failed boot is a failure.

## Local library deletion

After the existing smoke check, the same release APK runs a local library
probe on the disposable hosted API 35 x86_64 AVD only. Do not run it on a
personal emulator or device. It requires a fresh library with only the
app-created .nomedia marker. It creates three random fixture folders with
generated PNGs and uses Import → Restore local downloads. The UI selects a
single named fixture, explicitly opts out of favorites/history cleanup, and
checks disk removal both off and on. A rename of the third fixture simulates
a missing directory. A failed deletion must report the title and keep its
record. Every case checks the library after a process restart, plus on-disk
names or original image bytes. No adb deletion or storage permission changes
are needed for these checks.

The separate SAF check requests access only to a generated child of Downloads
via DocumentsUI and imports it without copying. It checks refusal to delete
the external folder. If the picker or its exact grant target cannot be
verified, the evidence says NOT RUN. Changing the managed library root would
migrate and clean the previous library, so managed SAF deletion is not tested.
See android-emulator-evidence/local-delete for the XML, screenshots, logcat,
disk manifest, ordinary.txt and saf.txt. A missing pass record is not a pass.
