import os
import pathlib
import subprocess
import tempfile
import unittest

HELPER = pathlib.Path(__file__).with_name("verify_apple_binary.sh").resolve()


class AppleBinaryGateTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.root = pathlib.Path(self.tmp.name)
        self.app = self.root / "Runner.app"
        self.app.mkdir()
        self.executable = self.app / "Runner"
        self.executable.touch()
        self.report = self.root / "signing.txt"
        self.fake("lipo", """#!/bin/bash
# Xcode syntax: input first. Fail if the filename is passed as an arch.
[[ -f "$1" ]] || exit 11
if [[ "$2" == "-archs" && $# == 2 ]]; then
  echo "arm64"
elif [[ "$2" == "-verify_arch" && "$3" == "arm64" && $# == 3 ]]; then
  exit 0
else
  exit 12
fi
""")
        self.fake("codesign", """#!/bin/bash
case "${FIXTURE_SIGNING:-unsigned}" in
  unsigned) echo "$3: code object is not signed at all" >&2; exit 1 ;;
  adhoc) echo "Signature=adhoc" >&2; exit 0 ;;
  signed) echo "Authority=Apple Development" >&2; exit 0 ;;
  broken) echo "invalid object" >&2; exit 1 ;;
esac
""")

    def fake(self, name, data):
        path = self.root / name
        path.write_text(data)
        path.chmod(0o755)

    def run_gate(self, func, *args, signing="unsigned"):
        env = dict(os.environ, PATH=str(self.root) + os.pathsep + os.environ["PATH"],
                   FIXTURE_SIGNING=signing)
        return subprocess.run(["bash", "-euo", "pipefail", "-c",
                               'source "$1"; shift; "$@"', "gate", str(HELPER),
                               func, *map(str, args)], env=env,
                              capture_output=True, text=True)

    def test_architecture_input_first_and_mismatch(self):
        result = self.run_gate("verify_apple_arch", self.executable, "arm64")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("arm64", result.stdout)
        self.assertNotEqual(self.run_gate("verify_apple_arch", self.executable, "x86_64").returncode, 0)

    def test_unsigned_or_adhoc_only(self):
        for status in ("unsigned", "adhoc"):
            result = self.run_gate("verify_unsigned_candidate", self.app, self.report, signing=status)
            self.assertEqual(result.returncode, 0, result.stderr)
        for status in ("signed", "broken"):
            self.assertNotEqual(self.run_gate("verify_unsigned_candidate", self.app, self.report,
                                             signing=status).returncode, 0)
        (self.app / "embedded.mobileprovision").touch()
        self.assertNotEqual(self.run_gate("verify_unsigned_candidate", self.app, self.report).returncode, 0)


if __name__ == "__main__":
    unittest.main()
