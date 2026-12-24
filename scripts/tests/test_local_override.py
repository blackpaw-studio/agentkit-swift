"""Fixture tests for scripts/local-override.sh, check-local-override.sh and agentkit-source.sh."""

import os
import pathlib
import subprocess
import tempfile
import unittest

SCRIPTS = pathlib.Path(__file__).resolve().parents[1]
PROJECT = """packages:
  Kit:
    url: https://github.com/blackpaw-studio/agentkit-swift.git
    exactVersion: 0.5.0
"""
# As SwiftPM writes it: the file's own "version" comes after the last pin.
RESOLVED = """{
  "pins" : [
    { "identity" : "agentkit-swift",
      "state" : {
        "version" : "0.5.0"
      }
    }
  ],
  "version" : 3
}
"""


class AppCase(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.root = pathlib.Path(temporary.name).resolve()
        self.app = self.root / "app"
        self.write("project.yml", PROJECT)
        self.write(".gitignore", "project.local.yml\n.local-packages/\n")
        self.git("init", "-q")
        # Stands in for XcodeGen, which the check job doesn't install.
        fake = self.root / "bin/xcodegen"
        fake.parent.mkdir()
        fake.write_text('#!/bin/sh\necho "$@" >> generated\n')
        fake.chmod(0o755)
        self.environment = {**os.environ, "PATH": f"{fake.parent}:{os.environ['PATH']}"}

    def write(self, path, text):
        file = self.app / path
        file.parent.mkdir(parents=True, exist_ok=True)
        file.write_text(text, encoding="utf-8")

    def git(self, *arguments):
        subprocess.run(["git", "-C", str(self.app), *arguments], check=True, capture_output=True)

    def run_script(self, name, *arguments, **environment):
        return subprocess.run(["bash", str(SCRIPTS / name), *arguments], capture_output=True, text=True,
                              env={**self.environment, **environment})

    def override(self, mode):
        return self.run_script("local-override.sh", mode, str(self.app))


class OverrideTests(AppCase):
    def test_on_links_this_checkout_under_the_apps_package_name_and_off_removes_it(self):
        self.assertEqual(self.override("on").returncode, 0)
        link = self.app / ".local-packages/agentkit-swift"
        self.assertEqual(link.resolve(), SCRIPTS.parent)
        self.assertIn("Kit:REPLACE:", (self.app / "project.local.yml").read_text())

        self.assertEqual(self.override("off").returncode, 0)
        self.assertFalse((self.app / "project.local.yml").exists())
        self.assertFalse(link.is_symlink())

    def test_an_apps_own_local_spec_is_never_overwritten_or_deleted(self):
        self.write("project.local.yml", "name: mine\n")
        for mode in ("on", "off"):
            with self.subTest(mode):
                self.assertNotEqual(self.override(mode).returncode, 0)
                self.assertEqual((self.app / "project.local.yml").read_text(), "name: mine\n")

    def test_refuses_when_the_app_would_track_the_override(self):
        self.write(".gitignore", "")
        self.assertNotEqual(self.override("on").returncode, 0)
        self.assertFalse((self.app / "project.local.yml").exists())


class CommitCheckTests(AppCase):
    def check(self):
        return self.run_script("check-local-override.sh", str(self.app))

    def test_passes_on_the_pin_and_fails_on_a_staged_local_path(self):
        self.git("add", "-A")
        self.assertEqual(self.check().returncode, 0)
        self.write("project.yml", "packages:\n  AgentKit:\n    path: ../agentkit-swift\n")
        self.git("add", "-A")
        self.assertEqual(self.check().returncode, 1)


class SourceLineTests(AppCase):
    def source_line(self, project, resolved=RESOLVED):
        self.write("App.xcodeproj/project.pbxproj", project)
        self.write("App.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved", resolved)
        result = self.run_script("agentkit-source.sh", SRCROOT=str(self.app),
                                 PROJECT_FILE_PATH=str(self.app / "App.xcodeproj"))
        self.assertEqual(result.returncode, 0, result.stderr)
        return result.stdout

    def test_names_the_pinned_version(self):
        self.assertEqual(self.source_line("XCRemoteSwiftPackageReference\n"), "note: AgentKit: pinned 0.5.0\n")

    def test_names_the_pinned_commit_when_there_is_no_version(self):
        resolved = RESOLVED.replace('"version" : "0.5.0"', '"revision" : "abc1234"')
        line = self.source_line("XCRemoteSwiftPackageReference\n", resolved)
        self.assertEqual(line, "note: AgentKit: pinned abc1234\n")

    def test_warns_about_a_local_checkout(self):
        self.override("on")
        line = self.source_line('relativePath = ".local-packages/agentkit-swift";\n')
        self.assertTrue(line.startswith(f"warning: AgentKit: local checkout {SCRIPTS.parent} at "), line)


if __name__ == "__main__":
    unittest.main()
