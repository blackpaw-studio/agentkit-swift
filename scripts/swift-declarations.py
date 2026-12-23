"""Names the public types and the tests declared in Swift source, for scripts/build-parity.py. TEMPORARY.

It reads text and compiles nothing. Braces that only balance within one `#if` branch, and regex literals holding braces
or quotes, confuse the nesting.
"""

import collections
import dataclasses
import importlib.util
import pathlib
import re

# The localization lint already separates Swift code from comments and string literals.
_SPEC = importlib.util.spec_from_file_location("l10n_lint", pathlib.Path(__file__).resolve().with_name("l10n-lint.py"))
_LINT = importlib.util.module_from_spec(_SPEC)
_SPEC.loader.exec_module(_LINT)
scan = _LINT.scan

MODULES = ("Swift", "Foundation", "AgentKit", "EditRunKit", "AgentKitBuild")

TOKEN = re.compile(r"`[^`\n]*`|@?\w+|\n|[^\s\w]")
TYPE_KEYWORDS = ("struct", "class", "enum", "protocol", "actor", "typealias")
ACCESS = ("open", "public", "package", "internal", "fileprivate", "private")
CLASS_MEMBERS = ("func", "var", "let", "override", "subscript", "final")


@dataclasses.dataclass(frozen=True)
class Declarations:
    types: frozenset   # public type names, dotted through the types and extensions around them
    tests: tuple       # (suite, function) marked @Test
    candidates: tuple  # (class, function) that XCTest would run if the class is a test case
    bases: tuple       # (class, names it inherits from)


@dataclasses.dataclass(frozen=True)
class Scope:
    name: str = None        # the dotted type name, for a type or extension
    is_body: bool = False   # a function body, closure or other block: nothing in it is a member
    is_public: bool = False  # a `public extension`
    parens: int = 0         # open parentheses around it, restored when it closes


def is_name(token):
    return bool(token) and (token[0] == "`" or token[0] == "_" or token[0].isalpha())


class _Reader:
    """One pass over the tokens of a file whose comments and literal text are blanked."""

    def __init__(self, text):
        self.tokens = TOKEN.findall(scan(text).code)
        self.scopes, self.parens, self.pending = [], 0, None
        self.access, self.is_test = None, False
        self.types, self.tests, self.candidates, self.bases = set(), [], [], []

    def peek(self, i):
        while i < len(self.tokens) and self.tokens[i] == "\n":
            i += 1
        return (self.tokens[i], i) if i < len(self.tokens) else ("", i)

    def skip_group(self, i, opening, closing):
        """The index after the group that starts at the next token, if that is `opening`."""
        token, start = self.peek(i)
        if token != opening:
            return i
        depth = 0
        for end in range(start, len(self.tokens)):
            depth += {opening: 1, closing: -1}.get(self.tokens[end], 0)
            if depth == 0:
                return end + 1
        return len(self.tokens)

    def outer(self):
        """The name of the type the next declaration belongs to."""
        return next((scope.name for scope in reversed(self.scopes) if scope.name), "")

    def read(self):
        i, previous = 0, ""
        while i < len(self.tokens):
            token = self.tokens[i]
            i = self.step(token, previous, i + 1)
            if token != "\n":
                previous = token
        return Declarations(frozenset(self.types), tuple(self.tests), tuple(self.candidates), tuple(self.bases))

    def step(self, token, previous, i):
        """Handles one token and returns the index of the next."""
        if token == "\n":
            self.access = None  # a modifier sits on its declaration's line
        elif token in "([":
            self.parens += 1
        elif token in ")]":
            self.parens -= 1
        elif token == "{":
            self.open_scope()
        elif token == "}":
            self.close_scope()
        elif token[0] == "@":
            self.is_test = self.is_test or token == "@Test"
            return self.skip_group(i, "(", ")")
        elif previous == ".":
            pass  # a member such as `.open` or `Self.self`, not a keyword
        elif token in ACCESS:
            after = self.skip_group(i, "(", ")")
            if after == i:  # not `private(set)`
                self.access = token
            return after
        elif token == "import":
            while i < len(self.tokens) and self.tokens[i] != "\n":
                i += 1
        elif self.parens == 0 and token == "extension":
            return self.extension(i)
        elif self.parens == 0 and token in TYPE_KEYWORDS:
            return self.type_declaration(token, i)
        elif self.parens == 0 and token == "func":
            return self.function(i)
        return i

    def open_scope(self):
        opened = self.pending if self.parens == 0 and self.pending else Scope(is_body=True)
        if self.parens == 0:
            self.pending, self.access, self.is_test = None, None, False
        self.scopes.append(dataclasses.replace(opened, parens=self.parens))
        self.parens = 0

    def close_scope(self):
        if self.scopes:
            self.parens = self.scopes.pop().parens
        self.pending, self.access, self.is_test = None, None, False

    def extension(self, i):
        parts = []
        while True:
            token, i = self.peek(i)
            if not is_name(token):
                break
            parts.append(token)
            i = self.skip_group(i + 1, "<", ">")
            dot, after = self.peek(i)
            if dot != ".":
                break
            i = after + 1
        if len(parts) > 1 and parts[0] in MODULES:
            parts = parts[1:]
        self.pending = Scope(name=".".join(parts), is_public=self.access == "public")
        self.access = None
        return i

    def type_declaration(self, keyword, i):
        name, at = self.peek(i)
        if not is_name(name) or (keyword == "class" and name in CLASS_MEMBERS) \
                or (keyword == "actor" and not (name[0].isupper() or name[0] == "`")):
            return i
        outer = self.outer()
        full = f"{outer}.{name}" if outer else name
        in_public_extension = bool(self.scopes) and self.scopes[-1].is_public
        if self.access in ("public", "open") or (self.access is None and in_public_extension):
            self.types.add(full)
        self.access, self.is_test = None, False
        if keyword != "typealias":
            self.pending = Scope(name=full)
        i = self.skip_group(at + 1, "<", ">")
        if keyword == "class":
            self.bases.append((full, self.inherited(i)))
        return i

    def inherited(self, i):
        token, i = self.peek(i)
        names = set()
        while token in (":", ","):
            token, i = self.peek(i + 1)
            while is_name(token) or token in (".", "@"):
                if is_name(token):
                    names.add(token)
                token, i = self.peek(i + 1)
            i = self.skip_group(i, "<", ">")
            token, i = self.peek(i)
        return frozenset(names)

    def function(self, i):
        name, at = self.peek(i)
        is_member = not self.scopes or not self.scopes[-1].is_body
        if is_name(name) and is_member:
            opening, after = self.peek(at + 1)
            if self.is_test:
                self.tests.append((self.outer(), name))
            elif name.startswith("test") and opening == "(" and self.peek(after + 1)[0] == ")":
                self.candidates.append((self.outer(), name))
        self.pending, self.access, self.is_test = Scope(is_body=True), None, False
        return at + 1


def declarations(text):
    return _Reader(text).read()


def test_names(files):
    """Every test in `files` as `Suite.function`, counted. XCTest classes are followed across files."""
    bases = [pair for declared in files for pair in declared.bases]
    cases = {"XCTestCase"}
    while True:
        found = {name for name, inherited in bases if inherited & cases} - cases
        if not found:
            break
        cases |= found
    tests = [test for declared in files for test in declared.tests]
    tests += [test for declared in files for test in declared.candidates if test[0] in cases]
    return collections.Counter(f"{suite}.{name}" if suite else name for suite, name in tests)
