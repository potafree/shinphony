#!/usr/bin/env python3
"""#906 PR 2/3: String Catalog coverage gate for native-ios.

Checks, relative to the native-ios root:
  (a) every key of the ShinL10n catalog, App/Localizable.xcstrings and App/InfoPlist.xcstrings has a translated,
      non-blank value in all eight LOCALES (#952 PR 3), and every locale uses the same format specifiers;
  (b) every ShinL10n.tr / trFormat key used in Swift exists in the ShinL10n catalog, its English fallback matches
      the catalog's en value, and no catalog key is unused (InfoPlist keys must exist in App/Info.plist instead);
  (c) all 13 UI packages (MIGRATED_PACKAGES) pass UIKit user-facing text through L10n: a string literal with letters in a text
      sink (title, text, placeholder, accessibilityLabel, ...) fails unless tool/l10n_allowlist.txt lists it;
  (d) #952: the app target (App/*.swift, debug-only scenes excluded) and AppWiring (APP_SOURCES) pass the same sink check
      and also may not hold a sentence literal (three or more words, not code) anywhere: their user-facing text is mostly
      returned or thrown, not assigned to a UIKit sink. Allowlisted the same way.

Exit 0 when clean, 1 with one line per finding.
"""

import argparse
import json
import os
import plistlib
import re
import sys

LOCALES = ("en", "zh-Hans", "zh-Hant", "ja", "ko", "de", "fr", "es")
SHIN_CATALOG = "Packages/ShinL10n/Sources/ShinL10n/Resources/Localizable.xcstrings"
APP_CATALOG = "App/Localizable.xcstrings"
INFOPLIST_CATALOG = "App/InfoPlist.xcstrings"
INFO_PLIST = "App/Info.plist"
ALLOWLIST = "tool/l10n_allowlist.txt"
MIGRATED_PACKAGES = (
    "HomeUI", "SettingsUI", "ScreenUI", "OnboardingUI", "TerminalScreen", "TerminalUI", "ServerUI", "FilesUI",
    "GitUI", "NotifyUI", "MigrationUI", "AppShell", "ShinDesign",
)

SPECIFIER = re.compile(r"%(?:(\d+)\$)?[-+ #0']*\d*(?:\.\d+)?(hh|h|ll|l|q|z|t|j)?([@dDiuUxXoOfFeEgGcCsSp%])")
TR_CALL = re.compile(r'ShinL10n\.tr(?:Format)?\(\s*"((?:[^"\\]|\\.)*)"\s*,\s*fallback:\s*"((?:[^"\\]|\\.)*)"', re.S)
TR_KEY = re.compile(r'ShinL10n\.tr(?:Format)?\(\s*"((?:[^"\\]|\\.)*)"')
STRING_LITERAL = re.compile(r'"((?:[^"\\\n]|\\.)*)"')
SINK = re.compile(
    r'(?:\.text|\.title|\btitle|Title|placeholder|accessibilityLabel|accessibilityHint|accessibilityValue|'
    r'\bmessage|subtitle|secondaryText|\bfooter|\bheader|\bprompt|\blabel|headline|caption|setTitle)'
    r'\s*(?::|=|\()\s*"((?:[^"\\\n]|\\.)*)"')
# (directory, recursive): App/ itself only (App/Wiring is a package of its own), AppWiring's sources in full.
APP_SOURCES = (("App", False), ("App/Wiring/Sources/AppWiring", True))
# Debug-only fixture scenes (DEBUG builds, UI atlas) are not shipped text.
APP_EXCLUDED = ("DebugAtlasScenes.swift", "DebugStoreDemoScenes.swift")
SENTENCE = re.compile(r"[A-Za-z][A-Za-z'\u2019]+(?:[ ,]+[A-Za-z][A-Za-z'\u2019.]*){2,}")
CODE_LIKE = re.compile(r"[$|;{}=<>`\\]|--|\w/\w|^\s*-|[A-Za-z]+\.[A-Za-z]+\.")
APP_IGNORED_LINE = re.compile(r"forHTTPHeaderField|\blog\.(?:info|debug|error|notice|fault|warning)\(|"
                              r"\.(?:info|debug|notice|fault)\(\"|trace\(|onTrace|ConnectLog\.|caseInsensitiveCompare")
IGNORED_LINE = re.compile(r"accessibilityIdentifier = |ShinTrace|Notification\.Name|fatalError|Logger|"
                          r"precondition|assert|print\(|debugDescription|#Preview|XCT|DispatchQueue\(label:")


def specifiers(value):
    """Format specifiers of `value` as sorted (position, conversion) pairs; positions are implicit when absent."""
    found = []
    implicit = 0
    for match in SPECIFIER.finditer(value):
        position, length, conversion = match.groups()
        if conversion == "%":
            continue
        if position is None:
            implicit += 1
            index = implicit
        else:
            index = int(position)
        kind = "int" if conversion in "dDiuUxXoOc" else ("float" if conversion in "fFeEgG" else conversion)
        found.append((index, (length or "") + ":" + kind))
    return sorted(found)


def localized_values(entry, locale):
    """All string values for `locale` in a catalog entry (plain or plural/device variations)."""
    localization = entry.get("localizations", {}).get(locale)
    if localization is None:
        return None
    values = []

    def walk(node):
        if not isinstance(node, dict):
            return
        unit = node.get("stringUnit")
        if unit is not None:
            values.append((unit.get("state"), unit.get("value")))
        for variants in node.get("variations", {}).values():
            for variant in variants.values():
                walk(variant)

    walk(localization)
    return values


def check_catalog(path, label):
    findings = []
    try:
        with open(path, encoding="utf-8") as handle:
            catalog = json.load(handle)
    except (OSError, ValueError) as error:
        return ["%s: cannot read catalog (%s)" % (label, error)], {}
    strings = catalog.get("strings", {})
    for key in sorted(strings):
        entry = strings[key]
        if entry.get("shouldTranslate") is False:
            continue
        reference = None
        for locale in LOCALES:
            values = localized_values(entry, locale)
            if not values:
                findings.append("%s: %s missing %s" % (label, key, locale))
                continue
            for state, value in values:
                if state != "translated":
                    findings.append("%s: %s %s state is %s" % (label, key, locale, state))
                if value is None or not value.strip():
                    findings.append("%s: %s %s is empty" % (label, key, locale))
                    continue
                current = specifiers(value)
                if reference is None:
                    reference = current
                elif current != reference:
                    findings.append("%s: %s %s format specifiers %s differ from en %s"
                                    % (label, key, locale, current, reference))
                if len(current) >= 2 and re.search(r"%(?!\d+\$)[-+ #0']*\d*(?:\.\d+)?[a-zA-Z@]", value.replace("%%", "")):
                    findings.append("%s: %s %s uses non-positional specifiers with several arguments"
                                    % (label, key, locale))
    return findings, strings


def swift_files(root, directories):
    for directory in directories:
        base = os.path.join(root, directory)
        for current, dirs, files in os.walk(base):
            dirs[:] = [d for d in dirs if d not in (".build", "Tests", ".swiftpm", "build")]
            for name in files:
                if name.endswith(".swift"):
                    yield os.path.join(current, name)


def source_roots(root):
    roots = ["App"]
    packages = os.path.join(root, "Packages")
    if os.path.isdir(packages):
        roots += [os.path.join("Packages", name, "Sources") for name in sorted(os.listdir(packages))]
    return roots


def check_references(root, shin_strings, app_strings):
    findings = []
    used = set()
    texts = []
    for path in swift_files(root, source_roots(root)):
        with open(path, encoding="utf-8") as handle:
            text = handle.read()
        texts.append(text)
        relative = os.path.relpath(path, root)
        for match in TR_KEY.finditer(text):
            key = match.group(1)
            used.add(key)
            if key not in shin_strings:
                line = text.count("\n", 0, match.start()) + 1
                findings.append("%s:%d: key %s is not in the ShinL10n catalog" % (relative, line, key))
        for match in TR_CALL.finditer(text):
            key, fallback = match.group(1), match.group(2)
            fallback = swift_unescape(fallback)
            entry = shin_strings.get(key)
            values = localized_values(entry, "en") if entry else None
            if values and values[0][1] is not None and values[0][1] != fallback:
                line = text.count("\n", 0, match.start()) + 1
                findings.append("%s:%d: fallback for %s differs from the catalog en value" % (relative, line, key))
    for key in sorted(set(shin_strings) - used):
        findings.append("ShinL10n catalog: %s is not used by any ShinL10n.tr call" % key)
    joined = "\n".join(texts)
    for key in sorted(app_strings):
        if '"%s"' % key not in joined:
            findings.append("App catalog: %s is not referenced in Swift" % key)
    return findings


def check_infoplist(root, infoplist_strings):
    path = os.path.join(root, INFO_PLIST)
    try:
        with open(path, "rb") as handle:
            info = plistlib.load(handle)
    except (OSError, plistlib.InvalidFileException) as error:
        return ["%s: cannot read (%s)" % (INFO_PLIST, error)]
    return ["InfoPlist catalog: %s is not a key of App/Info.plist" % key
            for key in sorted(infoplist_strings) if key not in info]


def swift_unescape(literal):
    """The text of a Swift string literal body (`\\"`, `\\\\`, `\\n`, `\\t`, `\\u{...}`)."""
    def replace(match):
        token = match.group(0)
        if token.startswith("\\u{"):
            return chr(int(token[3:-1], 16))
        return {"\\n": "\n", "\\t": "\t", '\\"': '"', "\\\\": "\\", "\\'": "'", "\\0": "\0"}.get(token, token)
    return re.sub(r'\\u\{[0-9a-fA-F]+\}|\\.', replace, literal)


def strip_comment(line):
    """`line` without a trailing `//` comment that starts outside a string literal."""
    in_string = False
    index = 0
    while index < len(line):
        char = line[index]
        if in_string:
            if char == "\\":
                index += 2
                continue
            if char == '"':
                in_string = False
        elif char == '"':
            in_string = True
        elif line.startswith("//", index):
            return line[:index]
        index += 1
    return line


def load_allowlist(root):
    allowed = set()
    path = os.path.join(root, ALLOWLIST)
    if not os.path.exists(path):
        return allowed
    with open(path, encoding="utf-8") as handle:
        for raw in handle:
            line = raw.rstrip("\n")
            if not line.strip() or line.lstrip().startswith("#"):
                continue
            allowed.add(line.strip())
    return allowed


def read_literal(code, quote):
    """The body of the Swift string literal whose opening quote is at `quote`, with `\\(…)` interpolations
    (and the string literals nested inside them) kept whole; None when the literal does not close on the line."""
    index, depth, body = quote + 1, 0, []
    while index < len(code):
        char = code[index]
        if depth == 0 and char == '"':
            return "".join(body)
        if char == "\\" and index + 1 < len(code):
            if code[index + 1] == "(":
                depth += 1
            body.append(code[index:index + 2])
            index += 2
            continue
        if depth > 0 and char == '"':
            end = code.find('"', index + 1)
            while end != -1 and code[end - 1] == "\\":
                end = code.find('"', end + 1)
            if end == -1:
                return None
            body.append(code[index:end + 1])
            index = end + 1
            continue
        if depth > 0 and char == "(":
            depth += 1
        elif depth > 0 and char == ")":
            depth -= 1
        body.append(char)
        index += 1
    return None


def strip_interpolations(literal):
    """`literal` without its `\\(…)` interpolations, nesting and inner string literals included."""
    out, index, depth = [], 0, 0
    while index < len(literal):
        if literal.startswith("\\(", index):
            depth += 1
            index += 2
            continue
        char = literal[index]
        if depth > 0:
            if char == '"':
                end = literal.find('"', index + 1)
                index = len(literal) if end == -1 else end + 1
                continue
            depth += char == "("
            depth -= char == ")"
            index += 1
            continue
        out.append(char)
        index += 1
    return "".join(out)


def literal_has_words(literal):
    stripped = strip_interpolations(literal)
    stripped = re.sub(r"\\[nt\"\\]|\\u\{[0-9a-fA-F]+\}", "", stripped)
    return re.search(r"[A-Za-z]{2,}", stripped) is not None


def check_literals(root, packages, allowed):
    findings = []
    for package in packages:
        for path in swift_files(root, [os.path.join("Packages", package, "Sources")]):
            relative = os.path.relpath(path, root)
            with open(path, encoding="utf-8") as handle:
                lines = handle.read().split("\n")
            for number, line in enumerate(lines, 1):
                code = strip_comment(line)
                if not code.strip() or IGNORED_LINE.search(code):
                    continue
                for match in SINK.finditer(code):
                    literal = read_literal(code, match.start(1) - 1)
                    if literal is None:
                        literal = match.group(1)
                    if not literal_has_words(literal) or literal in allowed:
                        continue
                    findings.append('%s:%d: unlocalized UI literal "%s"' % (relative, number, literal))
    return findings


def app_swift_files(root):
    for directory, recursive in APP_SOURCES:
        base = os.path.join(root, directory)
        if not os.path.isdir(base):
            continue
        if recursive:
            yield from swift_files(root, [directory])
            continue
        for name in sorted(os.listdir(base)):
            if name.endswith(".swift") and name not in APP_EXCLUDED:
                yield os.path.join(base, name)


def literals_in(code):
    """(body, start) of every plain string literal on the line; raw (#") and multi-line (\"\"\") ones are skipped."""
    index = 0
    while True:
        quote = code.find('"', index)
        if quote == -1:
            return
        if code.startswith('"""', quote):
            return
        body = read_literal(code, quote)
        if body is None:
            return
        if not (quote > 0 and code[quote - 1] == "#"):
            yield body, quote
        index = quote + len(body) + 2


def is_sentence(literal):
    stripped = strip_interpolations(literal)
    stripped = re.sub(r"\\[nrt\"\\]|\\u\{[0-9a-fA-F]+\}", " ", stripped)
    return SENTENCE.search(stripped) is not None and CODE_LIKE.search(stripped) is None


def check_app_literals(root, allowed):
    """(d): sink literals and sentence literals in App/ and AppWiring."""
    findings = []
    for path in app_swift_files(root):
        relative = os.path.relpath(path, root)
        with open(path, encoding="utf-8") as handle:
            lines = handle.read().split("\n")
        for number, line in enumerate(lines, 1):
            code = strip_comment(line)
            if not code.strip() or IGNORED_LINE.search(code) or APP_IGNORED_LINE.search(code):
                continue
            flagged = []
            for match in SINK.finditer(code):
                literal = read_literal(code, match.start(1) - 1)
                if literal is None:
                    literal = match.group(1)
                if literal_has_words(literal):
                    flagged.append(literal)
            for literal, _ in literals_in(code):
                if literal not in flagged and is_sentence(literal):
                    flagged.append(literal)
            for literal in flagged:
                if literal not in allowed:
                    findings.append('%s:%d: unlocalized UI literal "%s"' % (relative, number, literal))
    return findings


def run(root, packages=MIGRATED_PACKAGES):
    findings = []
    shin, shin_strings = check_catalog(os.path.join(root, SHIN_CATALOG), "ShinL10n catalog")
    app, app_strings = check_catalog(os.path.join(root, APP_CATALOG), "App catalog")
    plist, plist_strings = check_catalog(os.path.join(root, INFOPLIST_CATALOG), "InfoPlist catalog")
    findings += shin + app + plist
    findings += check_references(root, shin_strings, app_strings)
    findings += check_infoplist(root, plist_strings)
    allowed = load_allowlist(root)
    findings += check_literals(root, packages, allowed)
    findings += check_app_literals(root, allowed)
    counts = {"keys": len(shin_strings) + len(app_strings) + len(plist_strings), "shin": len(shin_strings)}
    return findings, counts


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--root", default=os.path.normpath(os.path.join(os.path.dirname(__file__), "..")))
    parser.add_argument("--packages", nargs="*", default=list(MIGRATED_PACKAGES))
    args = parser.parse_args(argv)
    findings, counts = run(args.root, tuple(args.packages))
    for finding in findings:
        print("  " + finding)
    if findings:
        print("79-l10n-coverage: %d finding(s)" % len(findings))
        return 1
    print("79-l10n-coverage: %d keys x %d locales complete, every Swift key defined, 0 unlocalized literals in %s, "
          "App, AppWiring" % (counts["keys"], len(LOCALES), ", ".join(args.packages)))
    return 0


if __name__ == "__main__":
    sys.exit(main())
