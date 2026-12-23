"""Fixture tests for scripts/build-parity.py: a small source repository and a target directory in a temp folder."""

import contextlib
import importlib.util
import io
import json
import os
import pathlib
import subprocess
import tempfile
import textwrap
import unittest

_SPEC = importlib.util.spec_from_file_location(
    "build_parity", pathlib.Path(__file__).resolve().parents[1] / "build-parity.py")
parity = importlib.util.module_from_spec(_SPEC)
_SPEC.loader.exec_module(parity)

GIT = {
    "GIT_CONFIG_GLOBAL": os.devnull, "GIT_CONFIG_NOSYSTEM": "1",
    "GIT_AUTHOR_NAME": "Fixture", "GIT_AUTHOR_EMAIL": "fixture@example.com",
    "GIT_COMMITTER_NAME": "Fixture", "GIT_COMMITTER_EMAIL": "fixture@example.com",
}
PACKAGE = "host/EditRunKit"
SOURCE = f"{PACKAGE}/Sources/EditRunKit"
TESTS = f"{PACKAGE}/Tests/EditRunKitTests"
CATALOG_PATH = f"{SOURCE}/Resources/Localizable.xcstrings"
OURS = "Sources/AgentKitBuild"
OUR_TESTS = "Tests/AgentKitBuildTests"


def catalog(*keys):
    return json.dumps({"sourceLanguage": "en", "strings": {key: {} for key in keys}})


BUILDER = """
    public struct Builder {
        public enum Step { case link }
    }
"""
BUILDER_TESTS = """
    @Suite struct BuilderTests {
        @Test func links() {}
    }
"""
PINS = """
    public enum SDKCatalog {
        public static let iphoneos = [Pin(sdkVersion: "1.0", resourceName: "iphoneos-1.0")]
    }
"""
# The smallest source copy: one type, one test, one key and one pinned index.
UPSTREAM = {
    f"{SOURCE}/Builder.swift": BUILDER,
    f"{SOURCE}/SDK/Index/SDKCatalog.swift": PINS,
    CATALOG_PATH: catalog("Build"),
    f"{TESTS}/BuilderTests.swift": BUILDER_TESTS,
    "scripts/sdk-index/iphoneos-1.0.json": "{}",
    "scripts/sdk-index/unpinned.json": "{}",
    "host/App/App.swift": "public struct NotInThePackage {}",
}
# Where each file goes here.
MOVES = {
    f"{SOURCE}/Builder.swift": f"{OURS}/Builder.swift",
    f"{SOURCE}/SDK/Index/SDKCatalog.swift": f"{OURS}/SDK/SDKCatalog.swift",
    CATALOG_PATH: f"{OURS}/Resources/Localizable.xcstrings",
    f"{TESTS}/BuilderTests.swift": f"{OUR_TESTS}/BuilderTests.swift",
    "scripts/sdk-index/iphoneos-1.0.json": f"{OURS}/SDKIndex/iphoneos-1.0.json",
}


class Fixture(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.checkout = pathlib.Path(temporary.name, "checkout")
        self.root = pathlib.Path(temporary.name, "ours")
        self.checkout.mkdir()
        self.root.mkdir()

    def write(self, base, files):
        for path, text in files.items():
            file = base / path
            if text is None:
                file.unlink()
                continue
            file.parent.mkdir(parents=True, exist_ok=True)
            file.write_text(textwrap.dedent(text), encoding="utf-8")

    def git(self, *arguments):
        return subprocess.run(["git", "-C", str(self.checkout), *arguments], check=True, capture_output=True,
                              text=True, env={**os.environ, **GIT}).stdout.strip()

    def commit(self, files):
        self.write(self.checkout, files)
        self.git("add", "-A")
        self.git("commit", "-qm", "change")
        return self.git("rev-parse", "HEAD")

    def port(self, upstream=UPSTREAM, moves=MOVES, ours=None, stays=(), key_map=None):
        """Commits `upstream`, copies the moved files here, lays `ours` over them and writes the map."""
        self.git("init", "-q")
        sha = self.commit(upstream)
        self.write(self.root, {new: upstream[old] for old, new in moves.items()})
        self.write(self.root, ours or {})
        rows = [(old, new, "moved", sha, "") for old, new in moves.items()]
        rows += [(old, "", "stays", "" if "::" in old else sha, "kept in the app") for old in stays]
        self.write_map(rows)
        if key_map is not None:
            header = "old_key\tnew_key\tapp_arg\targ_map\tstatus"
            self.write(self.root, {"docs/agentkitbuild-key-map.tsv": "\n".join((header, *key_map)) + "\n"})
        return sha

    def write_map(self, rows):
        lines = ["old_path\tnew_path\tstatus\tsynced_sha\tnote", *("\t".join(row) for row in rows)]
        self.write(self.root, {"docs/agentkitbuild-moved-files.tsv": "\n".join(lines) + "\n"})

    def run_parity(self, *arguments):
        out, err = io.StringIO(), io.StringIO()
        with contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
            status = parity.main([str(self.checkout), "--ref", "HEAD", "--root", str(self.root), *arguments])
        return status, out.getvalue(), err.getvalue()

    def listed(self, *arguments):
        """What each report listed, by its number. Fails unless the exit status agrees."""
        status, out, err = self.run_parity(*arguments)
        reports, current = {}, None
        for line in out.splitlines():
            if line[:1].isdigit() and line[1:3] == ". ":
                current = reports.setdefault(int(line[0]), [])
            elif line.startswith("  ") and current is not None:
                current.append(line.strip())
            else:
                current = None
        reports = {number: items for number, items in reports.items() if items}
        self.assertEqual(status, 1 if reports else 0, out + err)
        return reports


class ReportTests(Fixture):
    def test_a_complete_port_is_clean(self):
        self.port()
        status, out, err = self.run_parity()
        self.assertEqual(status, 0, out + err)

    def test_counts_what_it_read(self):
        self.port()
        _, out, _ = self.run_parity()
        self.assertIn("5 files, 3 public types, 1 test, 1 catalog key", out)

    def test_lists_a_file_the_map_leaves_out(self):
        self.port(upstream={**UPSTREAM, f"{PACKAGE}/Package.swift": "// manifest"})
        self.assertEqual(self.listed(), {1: [f"{PACKAGE}/Package.swift"]})

    def test_lists_a_mapped_file_that_is_not_here(self):
        self.port()
        (self.root / OURS / "SDKIndex/iphoneos-1.0.json").unlink()
        self.assertEqual(self.listed(), {1: [
            f"scripts/sdk-index/iphoneos-1.0.json -> {OURS}/SDKIndex/iphoneos-1.0.json (not here)"]})

    def test_lists_a_mapped_file_changed_since_it_was_synced(self):
        self.port()
        self.commit({f"{SOURCE}/Builder.swift": BUILDER + "// fixed\n"})
        self.assertEqual(self.listed(), {2: [f"{SOURCE}/Builder.swift -> {OURS}/Builder.swift"]})

    def test_lists_a_mapped_file_deleted_since_it_was_synced(self):
        self.port(upstream={**UPSTREAM, f"{SOURCE}/Old.swift": "// old"},
                  moves={**MOVES, f"{SOURCE}/Old.swift": f"{OURS}/Old.swift"})
        self.commit({f"{SOURCE}/Old.swift": None})
        self.assertEqual(self.listed(), {2: [f"{SOURCE}/Old.swift -> {OURS}/Old.swift (deleted)"]})

    def test_lists_a_missing_type(self):
        self.port(ours={f"{OURS}/Builder.swift": "public struct Builder {}"})
        self.assertEqual(self.listed(), {3: ["Builder.Step"]})

    def test_lists_a_renamed_type(self):
        self.port(ours={f"{OURS}/Builder.swift": BUILDER.replace("Step", "Phase")})
        self.assertEqual(self.listed(), {3: ["Builder.Step"]})

    def test_lists_a_type_that_is_no_longer_public(self):
        self.port(ours={f"{OURS}/Builder.swift": BUILDER.replace("public enum", "enum")})
        self.assertEqual(self.listed(), {3: ["Builder.Step"]})

    def test_lists_a_missing_test_by_suite_and_function(self):
        self.port(ours={f"{OUR_TESTS}/BuilderTests.swift": "@Suite struct OtherTests { @Test func links() {} }"})
        self.assertEqual(self.listed(), {4: ["BuilderTests.links"]})

    def test_a_rename_in_the_rename_list_is_not_missing(self):
        upstream = {**UPSTREAM, f"{TESTS}/BuilderTests.swift":
                    "@Suite struct BuilderTests { @Test func setByAppwright() {} }"}
        self.port(upstream=upstream, ours={f"{OUR_TESTS}/BuilderTests.swift":
                                           "@Suite struct BuilderTests { @Test func setByHost() {} }"})
        self.assertEqual(self.listed(), {})

    def test_lists_a_missing_catalog_key(self):
        self.port(ours={f"{OURS}/Resources/Localizable.xcstrings": catalog()})
        self.assertEqual(self.listed(), {5: ["'Build'"]})

    def test_follows_the_key_map(self):
        upstream = {**UPSTREAM, CATALOG_PATH: catalog("Appwright built %@", "Stays in the app", "Two\nlines", "Gone")}
        self.port(upstream=upstream,
                  ours={f"{OURS}/Resources/Localizable.xcstrings": catalog("%@ built %@", "2 lines")},
                  key_map=("Appwright built %@\t%@ built %@\t1\t1>2\tparameterized",
                           "Stays in the app\t\t\t\tstays",
                           "Two\\nlines\t2 lines\t\t\tparameterized",
                           "Gone\tStill gone\t\t\tparameterized"))
        self.assertEqual(self.listed(), {5: ["'Gone' -> 'Still gone'"]})


class StaysTests(Fixture):
    APP = """
        public enum AppPrompt {}
        @Suite struct AppPromptTests { @Test func says() {} }
    """

    def test_what_stays_in_the_app_is_not_missing(self):
        upstream = {**UPSTREAM, f"{SOURCE}/AppPrompt.swift": self.APP}
        self.port(upstream=upstream, stays=(f"{SOURCE}/AppPrompt.swift",))
        self.assertEqual(self.listed(), {})

    def test_part_of_a_moved_file_can_stay(self):
        upstream = {
            **UPSTREAM,
            f"{SOURCE}/Builder.swift": BUILDER + "public enum HostText { public enum Kind {} }\n",
            f"{TESTS}/BuilderTests.swift": BUILDER_TESTS
            + "@Suite struct HostTextTests { @Test func says() {} }\n"
            + "@Suite struct MoreTests { @Test func stays() {}\n @Test func moves() {} }\n",
        }
        self.port(upstream=upstream,
                  ours={f"{OURS}/Builder.swift": BUILDER,
                        f"{OUR_TESTS}/BuilderTests.swift": BUILDER_TESTS},
                  stays=(f"{SOURCE}/Builder.swift::HostText",
                         f"{TESTS}/BuilderTests.swift::HostTextTests",
                         f"{TESTS}/BuilderTests.swift::MoreTests.stays"))
        self.assertEqual(self.listed(), {4: ["MoreTests.moves"]})

    def test_counts_a_new_path_outside_the_build_directories(self):
        self.port(moves={**MOVES, f"{SOURCE}/Builder.swift": "Sources/AgentKit/Builder.swift"})
        self.assertEqual(self.listed(), {})


class OuroborosTests(Fixture):
    def test_checks_only_types_and_tests_of_the_other_layout(self):
        self.git("init", "-q")
        self.commit({
            "Sources/EditRunKit/Reload.swift": "public struct Reload {}",
            "Sources/GuestCapture/Capture.swift": "public struct Capture {}",
            "Sources/OuroborosCore/Core.swift": "public struct NotShared {}",
            "Tests/EditRunKitTests/ReloadTests.swift": "@Suite struct ReloadTests { @Test func reloads() {} }",
            "Sources/EditRunKit/Resources/Localizable.xcstrings": catalog("Reload"),
        })
        self.write_map([])
        self.assertEqual(self.listed("--source", "ouroboros"),
                         {3: ["Capture", "Reload"], 4: ["ReloadTests.reloads"]})


class ErrorTests(Fixture):
    def assertStops(self, mention, *arguments):
        status, out, err = self.run_parity(*arguments)
        self.assertEqual(status, 2, out + err)
        self.assertIn(mention, err)

    def test_an_unknown_ref(self):
        self.port()
        self.assertStops("nowhere", "--ref", "nowhere")

    def test_a_map_with_an_unknown_status_or_commit(self):
        sha = self.port()
        for row, mention in ((("a", "b", "copied", sha, ""), "copied"),
                             ((f"{SOURCE}/Builder.swift", f"{OURS}/Builder.swift", "moved", "0" * 40, ""), "0" * 40),
                             (("a::B", "", "moved", "", ""), "a::B")):
            with self.subTest(mention):
                self.write_map([row])
                self.assertStops(mention)

    def test_a_copy_with_nothing_to_compare(self):
        self.git("init", "-q")
        self.commit({"README.md": "empty"})
        self.write_map([])
        self.assertStops("no files")


class SwiftScanTests(unittest.TestCase):
    def named_types(self, source):
        return sorted(parity.declarations(textwrap.dedent(source)).types)

    def named_tests(self, *sources):
        return sorted(parity.test_names([parity.declarations(textwrap.dedent(source)) for source in sources]))

    def test_names_nested_types_and_members_of_extensions(self):
        self.assertEqual(self.named_types("""
            public final class Outer<Value> where Value: Sendable {
                public struct Inner {
                    open class Deeper {}
                }
                public func make() { struct Local {} }
                struct Hidden {}
            }
            extension Outer.Inner {
                public enum Added {}
                struct AlsoHidden {}
            }
            public extension Outer {
                typealias Name = String
                @MainActor protocol Watching: AnyObject {}
                private struct Secret {}
                func run() {}
            }
            extension AgentKit.ProjectStore { public actor Lock {} }
            public indirect enum Tree {}
        """), ["Outer", "Outer.Inner", "Outer.Inner.Added", "Outer.Inner.Deeper", "Outer.Name", "Outer.Watching",
               "ProjectStore.Lock", "Tree"])

    def test_ignores_declarations_in_comments_and_strings(self):
        self.assertEqual(self.named_types('''
            // public struct Commented {}
            /* public struct Block {} /* nested */ public struct StillBlock {} */
            public let template = """
                public struct Templated {}
                """
            public let brace = "{"
            public struct Real {
                let kind: AnyClass = Real.self
                public class func make() {}
                public struct After {}
            }
        '''), ["Real", "Real.After"])

    def test_names_tests_however_they_are_written(self):
        self.assertEqual(self.named_tests('''
            @Test func free() {}
            @MainActor @Suite struct Outer {
                @Test("Says \\"hi\\" (twice) {") func displayName() {}
                @Test(arguments: [
                    (1, { true }),
                    (2, { false }),
                ])
                @available(iOS 17, *)
                private static func parameterized(number: Int, check: () -> Bool) async throws {}
                @Test(.timeLimit(.minutes(1))) mutating func `a spaced name`() {}
                func helper() {}
                func testNotInAnXCTestCase() {}
                @Suite struct Inner { @Test func deep() {} }
            }
            extension Outer { @Test func added() {} }
        '''), ["Outer.Inner.deep", "Outer.`a spaced name`", "Outer.added", "Outer.displayName", "Outer.parameterized",
               "free"])

    def test_names_xctest_methods_through_subclasses_and_extensions(self):
        self.assertEqual(self.named_tests("""
            class Base: XCTestCase {}
            final class Child: Base {
                func testOne() async throws {}
                func testHelper(with value: Int) {}
                func notATest() {}
            }
        """, """
            extension Child { func testTwo() {} }
        """), ["Child.testOne", "Child.testTwo"])


if __name__ == "__main__":
    unittest.main()
