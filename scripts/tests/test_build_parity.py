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


def moved(old, new, sha, source="appwright"):
    return source, old, new, "moved", sha, ""


def adapted(old, new, sha, source="appwright"):
    return source, old, new, "adapted", sha, "edited"


def stay(old, sha, source="appwright", note="kept in the app"):
    return source, old, "", "stays", sha, note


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
        rows = [moved(old, new, sha) if new not in (ours or {}) else adapted(old, new, sha)
                for old, new in moves.items()]
        rows += [stay(old, "" if "::" in old else sha) for old in stays]
        self.write_map(rows)
        if key_map is not None:
            header = "old_key\tnew_key\tapp_arg\targ_map\tstatus"
            self.write(self.root, {"docs/agentkitbuild-key-map.tsv": "\n".join((header, *key_map)) + "\n"})
        self.rows = rows
        return sha

    def write_map(self, rows):
        lines = ["source\told_path\tnew_path\tstatus\tsynced_sha\tnote", *("\t".join(row) for row in rows)]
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


class WrongRowTests(Fixture):
    OLD = f"{SOURCE}/Old.swift"

    def test_lists_a_new_path_that_two_rows_use(self):
        sha = self.port(upstream={**UPSTREAM, self.OLD: "// only extensions"})
        shared = f"{OURS}/Builder.swift"
        self.write_map([*self.rows, adapted(self.OLD, shared, sha)])
        self.assertEqual(self.listed(), {1: [f"{shared} is the new path of {SOURCE}/Builder.swift, {self.OLD}"]})

    def test_prints_what_stays_with_its_note_without_failing(self):
        upstream = {**UPSTREAM, self.OLD: "extension Int {}"}
        self.port(upstream=upstream, stays=(self.OLD,))
        status, out, err = self.run_parity()
        self.assertEqual(status, 0, out + err)
        self.assertIn(f"  {self.OLD}: kept in the app", out)

    def test_lists_a_moved_file_that_differs_from_its_source(self):
        for text in ("", BUILDER + "// edited\n"):
            with self.subTest(text):
                self.setUp()
                self.port()
                self.write(self.root, {f"{OURS}/Builder.swift": text,
                                       f"{OURS}/Other.swift": textwrap.dedent(BUILDER)})
                self.assertEqual(self.listed(), {6: [
                    f"{SOURCE}/Builder.swift -> {OURS}/Builder.swift (moved, but differs: is it adapted?)"]})

    def test_compares_a_moved_file_byte_for_byte(self):
        upstream = {**UPSTREAM, f"{SOURCE}/data.bin": "a\n"}
        self.port(upstream=upstream, moves={**MOVES, f"{SOURCE}/data.bin": f"{OURS}/data.bin"})
        (self.root / OURS / "data.bin").write_bytes(b"a\r\n")
        self.assertEqual(list(self.listed()), [6])

    def test_lists_an_adapted_file_with_no_code_left(self):
        swift = "// gone\nimport Foundation\n@testable import AgentKit\n/* public struct Gone {} */\n"
        for name, text in (("Old.swift", swift), ("old.c", '#include "old.h"\n// gone\n'), ("old.json", "\n")):
            with self.subTest(name):
                self.setUp()
                old, new = f"{SOURCE}/{name}", f"{OURS}/{name}"
                sha = self.port(upstream={**UPSTREAM, old: "int code;"})
                self.write(self.root, {new: text})
                self.write_map([*self.rows, adapted(old, new, sha)])
                self.assertEqual(self.listed(), {6: [f"{old} -> {new} (adapted, but no code left)"]})

    def test_prints_the_commit_the_ref_resolved_to(self):
        sha = self.port()
        _, out, _ = self.run_parity()
        self.assertIn(f"at HEAD ({sha})", out)


class OuroborosTests(Fixture):
    FILES = {
        "Sources/EditRunKit/Reload.swift": "public struct Reload {}",
        "Sources/GuestCapture/Capture.swift": "public struct Capture {}",
        "Sources/OuroborosCore/Core.swift": "public struct NotShared {}",
        "Sources/OuroborosCore/core.c": "int not_shared;",
        "Tests/EditRunKitTests/ReloadTests.swift": "@Suite struct ReloadTests { @Test func reloads() {} }",
        "Sources/GuestCapture/osw_memlog.c": "int memlog;",
        "Sources/GuestCaptureProbe/main.c": "int main;",
    }
    C_FILES = ("Sources/GuestCapture/osw_memlog.c", "Sources/GuestCaptureProbe/main.c")

    def source(self, ours=None):
        self.git("init", "-q")
        sha = self.commit(self.FILES)
        self.write(self.root, {"Sources/AgentKitBuild/Reload.swift": "public struct Reload {}",
                               "Sources/AgentKitBuild/Capture.swift": "public struct Capture {}",
                               "Tests/AgentKitBuildTests/ReloadTests.swift":
                                   self.FILES["Tests/EditRunKitTests/ReloadTests.swift"],
                               **(ours or {})})
        self.write_map([])
        return sha

    def run_source(self):
        return self.listed("--source", "ouroboros")

    def test_checks_types_and_tests_of_the_other_layout(self):
        self.git("init", "-q")
        self.commit(self.FILES)
        self.write_map([])
        reports = self.run_source()
        self.assertEqual((reports[3], reports[4]), (["Capture", "Reload"], ["ReloadTests.reloads"]))

    def test_lists_non_swift_files_that_are_neither_mapped_nor_here(self):
        self.source()
        self.assertEqual(self.run_source(), {1: list(self.C_FILES)})

    def test_a_file_with_the_same_bytes_is_here(self):
        self.source(ours={"Sources/AgentKitGuestCapture/memlog.c": "int memlog;",
                          "Sources/AgentKitGuestCapture/main.c": "int different;"})
        self.assertEqual(self.run_source(), {1: ["Sources/GuestCaptureProbe/main.c"]})

    def test_a_row_accounts_for_a_file(self):
        here = "Sources/AgentKitGuestCapture/memlog.c"
        sha = self.source(ours={here: "int memlog; // ported"})
        memlog, main = self.C_FILES
        self.write_map([adapted(memlog, here, sha, "ouroboros"), stay(main, sha, "ouroboros", "not needed")])
        status, out, err = self.run_parity("--source", "ouroboros")
        self.assertEqual(status, 0, out + err)
        self.assertIn(f"  {main}: not needed", out)
        self.commit({memlog: "int memlog_2;"})
        self.assertEqual(self.run_source(), {2: [f"{memlog} -> {here}"]})

    def test_lists_swift_files_that_no_other_report_would_miss(self):
        self.source()
        record, helper = "Sources/EditRunKit/Isolation/Record.swift", "Tests/EditRunKitTests/Support/Helper.swift"
        self.commit({record: "struct Record {}\nextension Reload { public func record() {} }",
                     helper: "func makeReload() {}",
                     "Sources/EditRunKit/Log.swift": "enum Log {}",
                     "Tests/EditRunKitTests/LogTests.swift": "@Suite struct LogTests { @Test func logs() {} }"})
        self.write(self.root, {"Sources/AgentKitBuild/Support/Log.swift": "enum Log {}"})
        reports = self.run_source()
        self.assertEqual(reports, {1: sorted([*self.C_FILES, record, helper]), 4: ["LogTests.logs"]})

    def test_a_row_accounts_for_a_swift_file(self):
        here, helper = "Sources/AgentKitBuild/Record.swift", "Tests/EditRunKitTests/Helper.swift"
        record = "Sources/EditRunKit/Record.swift"
        self.source(ours={here: "struct Record { let id = 0 }"})
        sha = self.commit({record: "struct Record {}", helper: "func makeReload() {}"})
        self.write_map([adapted(record, here, sha, "ouroboros"), stay(helper, sha, "ouroboros")])
        self.assertEqual(self.run_source(), {1: list(self.C_FILES)})

    def test_each_run_reads_only_its_own_rows(self):
        sha = self.port()
        other = stay("Sources/GuestCapture/osw_memlog.c", sha, "ouroboros", "another app")
        self.write_map([*self.rows, other])
        status, out, err = self.run_parity()
        self.assertEqual(status, 0, out + err)
        self.assertNotIn("another app", out)


class ErrorTests(Fixture):
    def assertStops(self, mention, *arguments):
        status, out, err = self.run_parity(*arguments)
        self.assertEqual(status, 2, out + err)
        self.assertIn(mention, err)

    def test_an_unknown_ref(self):
        self.port()
        self.assertStops("nowhere", "--ref", "nowhere")

    def test_a_map_row_that_cannot_be_right(self):
        sha = self.port()
        old, new = f"{SOURCE}/Builder.swift", f"{OURS}/Builder.swift"
        for row, mention in (
                (("appwright", old, new, "copied", sha, ""), "copied"),
                (("elsewhere", old, new, "moved", sha, ""), "elsewhere"),
                (moved(old, new, "0" * 40), "0" * 40),
                (("appwright", f"{old}::B", "", "moved", "", ""), "::B"),
                (moved("Sources/EditRunKit/Builder.swift", new, sha), "not a appwright path"),
                (("appwright", old, "", "stays", sha, " "), "needs a note"),
                (("appwright", old, new, "adapted", sha, ""), "needs a note")):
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
