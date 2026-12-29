# Mobile verification

The mobile-verification workflow is separate from the personal release workflow.
It runs Flutter tests and a debug iOS simulator install/launch smoke on pull requests
and pushes to master. The simulator runs on a standard GitHub macOS 15 ARM64 runner
with the repo's pinned Flutter version. The workflow records the actual toolchain
and commit, selects an installed iPhone runtime, creates a fresh test-only simulator,
and deletes only that simulator at the end. A pass requires the launched process
to remain alive for 30 seconds and a screenshot to be produced.

Download the ios-simulator-evidence artifact for the build output, device/runtime
information, screenshots, process checks and application log. These are startup
smoke checks, not full UI integration tests or physical iPhone acceptance. Inspect
the screenshots and app logs for initialization errors even if the process survives.

The workflow also attempts a separately verified, unsigned iPhoneOS IPA candidate on the same macOS runner after the simulator step, retaining it (if built) as a PR artifact. This does not publish a release or prove real-device installation. The personal-ios workflow remains the release workflow; user-side signing is required.
