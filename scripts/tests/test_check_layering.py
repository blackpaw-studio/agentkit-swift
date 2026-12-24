"""Fixture tests for scripts/check-layering.sh."""

import json
import pathlib
import subprocess
import tempfile
import unittest

SCRIPT = pathlib.Path(__file__).resolve().parents[1] / "check-layering.sh"
LOWER = ("AgentActivityModel", "AgentKit", "AgentKitUI")
HIGHER = ("AgentKitBuild", "AgentKitGuestCapture")
TARGETS = {"AgentActivityModel": [], "AgentKit": ["AgentActivityModel"], "AgentKitUI": ["AgentKit"],
           "AgentKitBuild": ["AgentKit", "AgentActivityModel"], "AgentKitGuestCapture": []}
PRODUCTS = ("AgentKit", "AgentKitUI", "AgentKitBuild", "AgentKitGuestCapture")


def manifest(targets, products=PRODUCTS):
    """The parts of `swift package dump-package` output the check reads."""
    return {
        "products": [{"name": name, "type": {"library": ["automatic"]}} for name in products],
        "targets": [{"name": name, "dependencies": [{"byName": [dependency, None]} for dependency in dependencies]}
                    for name, dependencies in targets.items()],
    }


class LayeringCase(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.root = pathlib.Path(temporary.name)

    def write(self, path, text):
        file = self.root / path
        file.parent.mkdir(parents=True, exist_ok=True)
        file.write_text(text, encoding="utf-8")

    def check(self, targets=TARGETS, **options):
        self.write("manifest.json", json.dumps(manifest(targets, **options)))
        return self.run_script("--manifest", str(self.root / "manifest.json"))

    def run_script(self, *arguments):
        return subprocess.run(["bash", str(SCRIPT), "--root", str(self.root), *arguments],
                              capture_output=True, text=True)

    def assertFails(self, result, *mentions):
        self.assertEqual(result.returncode, 1, result.stderr)
        for mention in mentions:
            self.assertIn(mention, result.stdout + result.stderr)

    def assertPasses(self, result):
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)


class DependencyTests(LayeringCase):
    def test_passes_with_the_targets_layered_correctly(self):
        self.assertPasses(self.check())

    def test_lower_targets_never_depend_on_the_higher_ones(self):
        targets = {**TARGETS, **{lower: [*TARGETS[lower], *HIGHER] for lower in LOWER}}
        self.assertFails(self.check(targets),
                         *(f"target {lower} depends on {higher}" for lower in LOWER for higher in HIGHER))

    def test_agentkit_and_the_activity_model_never_depend_on_the_ui(self):
        targets = {**TARGETS, "AgentActivityModel": ["AgentKitUI"], "AgentKit": ["AgentKitUI"]}
        self.assertFails(self.check(targets), "target AgentActivityModel depends on AgentKitUI",
                         "target AgentKit depends on AgentKitUI")

    def test_build_never_depends_on_the_ui_or_the_guest_capture(self):
        targets = {**TARGETS, "AgentKitBuild": ["AgentKit", "AgentKitUI", "AgentKitGuestCapture"]}
        self.assertFails(self.check(targets), "target AgentKitBuild depends on AgentKitUI",
                         "target AgentKitBuild depends on AgentKitGuestCapture")

    def test_a_dependency_through_another_target_counts(self):
        targets = {**TARGETS, "AgentKit": ["Helper"], "Helper": ["AgentKitBuild"]}
        self.assertFails(self.check(targets), "AgentKit", "AgentKitBuild")

    def test_the_opt_in_library_products_are_required(self):
        self.assertFails(self.check(products=("AgentKit",)), "AgentKitUI library product",
                         "AgentKitBuild library product", "AgentKitGuestCapture library product")

    def test_a_target_that_vanishes_is_reported(self):
        for gone in ("AgentKit", "AgentKitBuild", "AgentKitGuestCapture"):
            with self.subTest(gone):
                targets = {name: [] for name in TARGETS if name != gone}
                self.assertFails(self.check(targets), f"no target {gone}\n")

    def test_reads_the_manifest_swiftpm_dumps(self):
        self.write("Package.swift", """// swift-tools-version: 6.0
import PackageDescription
let package = Package(
    name: "Fixture",
    products: [
        .library(name: "AgentKitUI", targets: ["AgentKitUI"]),
        .library(name: "AgentKitBuild", targets: ["AgentKitBuild"]),
        .library(name: "AgentKitGuestCapture", targets: ["AgentKitGuestCapture"]),
    ],
    targets: [
        .target(name: "AgentActivityModel"),
        .target(name: "AgentKitGuestCapture"),
        .target(name: "AgentKit", dependencies: [.target(name: "AgentKitGuestCapture")]),
        .target(name: "AgentKitUI", dependencies: ["AgentKit"]),
        .target(name: "AgentKitBuild"),
    ]
)
""")
        self.assertFails(self.run_script(), "target AgentKit depends on AgentKitGuestCapture")


class ImportTests(LayeringCase):
    FORMS = (
        "import {0}",
        "  import {0}  // why",
        "public import {0}",
        "package import {0}",
        "internal import {0}",
        "fileprivate import {0}",
        "private import {0}",
        "@testable import {0}",
        "@_exported import {0}",
        "@_exported public import {0}",
        "@preconcurrency internal import {0}",
        "@_implementationOnly import {0}",
        "@_spi(Testing) import {0}",
        "@testable\nimport {0}",
        "import struct {0}.Thing",
        "@preconcurrency public import class {0}.Thing",
        "import Foundation; import {0}",
        "/* note */ import {0}",
    )

    def source(self, target, text, name="File"):
        self.write(f"Sources/{target}/Nested/{name}.swift", f"import Foundation\n{text}\n")

    def test_catches_every_form_of_import(self):
        for number, form in enumerate(self.FORMS):
            self.source("AgentKit", form.format("AgentKitBuild"), name=f"Form{number}")
        result = self.check()
        self.assertFails(result, "AgentKit sources import AgentKitBuild")
        for number, form in enumerate(self.FORMS):
            with self.subTest(form):
                self.assertIn(f"Sources/AgentKit/Nested/Form{number}.swift:", result.stdout)

    def test_each_forbidden_import_is_caught(self):
        forbidden = {lower: HIGHER for lower in LOWER}
        forbidden["AgentKit"] = forbidden["AgentActivityModel"] = (*HIGHER, "AgentKitUI")
        forbidden["AgentKitBuild"] = ("AgentKitUI", "AgentKitGuestCapture")
        for target, modules in forbidden.items():
            for module in modules:
                self.source(target, f"import {module}", name=module)
        self.assertFails(self.check(), *(
            f"{target} sources import {module}" for target, modules in forbidden.items() for module in modules))

    def test_follows_a_targets_custom_path(self):
        self.write("Elsewhere/File.swift", "import AgentKitBuild\n")
        dumped = manifest(TARGETS)
        next(t for t in dumped["targets"] if t["name"] == "AgentKit")["path"] = "Elsewhere"
        self.write("manifest.json", json.dumps(dumped))
        self.assertFails(self.run_script("--manifest", str(self.root / "manifest.json")), "Elsewhere/File.swift")

    def test_ignores_what_is_not_an_import(self):
        self.source("AgentKit", "\n".join((
            "// import AgentKitBuild",
            "/// `import AgentKitBuild` adds the compiler.",
            "#if canImport(AgentKitBuild)",
            "#endif",
            "import AgentKitBuilder",
            'let template = "import SwiftUI"',
        )))
        self.source("AgentKitUI", "import AgentKit")
        self.source("AgentKitBuild", "public import AgentKit")
        self.assertPasses(self.check())


class HostNamesTests(LayeringCase):
    """AgentKitBuild must not fall back to one app's names. AgentKit's own `AgentIdentity()` defaults may."""

    def build_source(self, text, path="Runtime/File.swift"):
        self.write(f"Sources/AgentKitBuild/{path}", text + "\n")

    def test_no_fallback_to_one_apps_names(self):
        for text in (
            "init(identity: AgentIdentity = AgentIdentity()) {}",
            'let identity = AgentIdentity(appName: "Notes")',
            "let identity = AgentIdentity.init()",
            "init(host: BuildHost = .notes) {}",
            "init(host : BuildHost? = nil) {}",
            'let log = Logger(subsystem: "com.example.notes", category: "a")',
        ):
            with self.subTest(text):
                self.build_source(text)
                self.assertFails(self.check(), "Sources/AgentKitBuild/Runtime/File.swift:1:",
                                 "names of its own")

    def test_a_host_passed_in_is_fine(self):
        self.build_source("\n".join((
            "init(host: BuildHost) { identity = host.agentIdentity }",
            "let host: BuildHost",
            "let isSame = host == other",
            "/// Unlike `AgentIdentity()`, it has no defaults.",
        )))
        self.build_source("agentIdentity = AgentIdentity(appName: appName)\nLogger(subsystem: agentIdentity.logSubsystem, category: category)",
                          path="Host/BuildHost.swift")
        self.write("Sources/AgentKit/File.swift", "init(identity: AgentIdentity = AgentIdentity()) {}\n")
        self.assertPasses(self.check())


if __name__ == "__main__":
    unittest.main()
