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
