import pathlib
import re
import subprocess

ROOT = pathlib.Path(__file__).resolve().parent.parent

CORNER_LITERAL_ALLOWED = {
    ("native-ios/App/RootViewController.swift", "8"),
    ("native-ios/App/RootViewController.swift", "10"),
    ("native-ios/Packages/TerminalUI/Sources/TerminalUI/KeyBarView.swift", "8"),
}

COLOUR_LITERAL_ALLOWED = {
    ("native-ios/Packages/TerminalUI/Sources/TerminalUI/KeyBarView.swift", "UIColor(red:"),
    ("native-ios/Packages/TerminalUI/Sources/TerminalUI/KeyBarView.swift", "UIColor(white: 0.92"),
    ("native-ios/Packages/TerminalUI/Sources/TerminalUI/KeyBarView.swift", "UIColor(white: 1"),
}

PROTECTED_PASSWORD_REQUIRED = [
    "kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly",
    ".biometryCurrentSet",
    "kSecAttrAccessControl",
    "SecItemCopyMatching",
    "kSecUseAuthenticationContext",
    "kSecAttrSynchronizable as String: false",
]

FORBIDDEN_MODULES = ("GhosttyVT", "CLibssh2", "COpenSSLCrypto")

_SWIFT_FILES_CACHE = None


def allowed(lines, index, rule_id):
    for i in (index, index - 1):
        if 0 <= i < len(lines) and re.search(
            rf"review-lint:\s*allow\s+{rule_id}\b", lines[i]
        ):
            return True
    return False


def is_token_path(path):
    return "/Tokens/" in f"/{path}"


def is_component_path(path):
    return "/Components/" in f"/{path}" and pathlib.PurePosixPath(path).name == "ShinSwitch.swift"


def switch_findings(files):
    out = []
    for name, text in sorted(files.items()):
        if not name.endswith(".swift"):
            continue
        lines = text.splitlines()
        for i, line in enumerate(lines):
            if allowed(lines, i, "NR01"):
                continue
            if re.search(r"\bUISwitch\s*\(", line) and not is_component_path(name):
                out.append(f"{name}:{i + 1}: {line.strip()}")
            elif re.search(r"(?:onTintColor|thumbTintColor)\s*=\s*[^;\n]*systemGreen", line):
                out.append(f"{name}:{i + 1}: {line.strip()}")
    return out


def corner_radius_findings(files):
    pattern = re.compile(r"cornerRadius\s*[:=]\s*(\d+(?:\.\d+)?)")
    out = []
    for name, text in sorted(files.items()):
        if not name.endswith(".swift") or is_token_path(name):
            continue
        if name.startswith("native-ios/Extensions/TaskActivity/"):
            continue
        lines = text.splitlines()
        for i, line in enumerate(lines):
            if allowed(lines, i, "NR02"):
                continue
            for match in pattern.finditer(line):
                if (name, match.group(1)) in CORNER_LITERAL_ALLOWED:
                    continue
                out.append(f"{name}:{i + 1}: {line.strip()}")
    return out


def pill_radius_findings(files):
    # ShinRadius.pill is 999: Core Animation does not clamp it for borders and
    # shadows, which then draw across the screen (NR-47 round 1). Clamp it.
    out = []
    for name, text in sorted(files.items()):
        if not name.endswith(".swift") or is_token_path(name):
            continue
        lines = text.splitlines()
        for i, line in enumerate(lines):
            if "cornerRadius" in line and "ShinRadius.pill" in line and "min(" not in line \
                    and not allowed(lines, i, "NR09"):
                out.append(f"{name}:{i + 1}: unclamped ShinRadius.pill: {line.strip()}")
    return out


def colour_findings(files):
    literal = re.compile(r"UIColor\(\s*(?:red|white|argb)\s*:\s*(?:0x|\d)")
    hex_colour = re.compile(r"\b0x[0-9A-Fa-f]{6,8}\b")
    context = re.compile(r"[Cc]olor|tint|background|foreground")
    out = []
    for name, text in sorted(files.items()):
        if not name.endswith(".swift") or is_token_path(name):
            continue
        if "/Sources/" not in f"/{name}":
            continue
        lines = text.splitlines()
        for i, line in enumerate(lines):
            if allowed(lines, i, "NR03"):
                continue
            if literal.search(line) and not any(
                name == rel and snippet in line
                for rel, snippet in COLOUR_LITERAL_ALLOWED
            ):
                out.append(f"{name}:{i + 1}: {line.strip()}")
            elif hex_colour.search(line) and context.search(line):
                out.append(f"{name}:{i + 1}: {line.strip()}")
    return out


def is_protected_password_path(path):
    name = pathlib.PurePosixPath(path).name.lower()
    return "protected" in name and "password" in name


def protected_password_findings(files):
    out = []
    forbidden = re.compile(r"\.(userPresence|devicePasscode|deviceOwnerAuthentication)\b")
    for name, text in sorted(files.items()):
        if not is_protected_password_path(name):
            continue
        for required in PROTECTED_PASSWORD_REQUIRED:
            if required not in text:
                out.append(f"{name}: missing {required}")
        lines = text.splitlines()
        for i, line in enumerate(lines):
            if forbidden.search(line) and not allowed(lines, i, "NR04"):
                out.append(
                    f"{name}:{i + 1}: do not replace strict biometry with passcode fallback"
                )
    return out


def bare_active_findings(files):
    pattern = re.compile(r"\bapplicationState\s*[!=]=\s*\.active\b")
    out = []
    for name, text in sorted(files.items()):
        if not name.endswith(".swift"):
            continue
        lines = text.splitlines()
        for i, line in enumerate(lines):
            if pattern.search(line) and not allowed(lines, i, "NR05"):
                out.append(
                    f"{name}:{i + 1}: bare applicationState == .active check; "
                    "wait for active instead (M99)"
                )
    return out


def added_comment_findings(diff):
    out = []
    path = None
    line_no = 0
    for raw in diff.splitlines():
        if raw.startswith("+++ "):
            path = raw[6:] if raw.startswith("+++ b/") else None
            continue
        hunk = re.match(r"@@ -\S+ \+(\d+)", raw)
        if hunk:
            line_no = int(hunk.group(1))
            continue
        if not raw.startswith("+") or raw.startswith("+++"):
            if not raw.startswith("-"):
                line_no += 1
            continue
        current = line_no
        line_no += 1
        if not path or not path.endswith(".swift"):
            continue
        if not path.startswith("native-ios/"):
            continue
        text = raw[1:]
        comment = None
        match = re.search(r"//", text)
        block = re.search(r"/\*", text)
        candidates = [m for m in (match, block) if m]
        if not candidates:
            continue
        first = min(candidates, key=lambda m: m.start())
        before = text[: first.start()]
        if any(q in before for q in "'\""):
            continue
        comment = text[first.start():]
        if comment.startswith(("///", "//!", "/**")):
            continue
        if re.match(r"//\s*(ignore|ignore_for_file)\b", comment):
            continue
        if re.match(r"//\s*(Copyright|SPDX|Licensed)", comment):
            continue
        if re.search(r"https?://", comment):
            continue
        if re.search(r"review-lint:\s*allow\s+NR06\b", comment):
            continue
        out.append(f"{path}:{current}: new comment: {comment.strip()[:80]}")
    return out


def stray_file_findings(paths):
    out = []
    for path in paths:
        name = path.rsplit("/", 1)[-1]
        if (
            re.match(r"^(dart|package):", name)
            or name == ".DS_Store"
            or name.endswith(".orig")
            or name.endswith("~")
        ):
            out.append(f"{path}: stray file (M110); remove it")
    return out


def ui_package_name(path):
    parts = pathlib.PurePosixPath(path).parts
    if "Packages" not in parts:
        return None
    index = parts.index("Packages")
    if index + 1 >= len(parts):
        return None
    return parts[index + 1]


def is_ui_package(name):
    return name is not None and (
        name.endswith("UI") or name.endswith("Screen") or name == "ShinDesign"
    )


def ui_import_findings(files):
    pattern = re.compile(
        r"^\s*(?:@_exported\s+)?import\s+(" + "|".join(FORBIDDEN_MODULES) + r")\b"
    )
    out = []
    for name, text in sorted(files.items()):
        if not name.endswith(".swift"):
            continue
        if not is_ui_package(ui_package_name(name)):
            continue
        lines = text.splitlines()
        for i, line in enumerate(lines):
            if pattern.search(line) and not allowed(lines, i, "NR08"):
                out.append(f"{name}:{i + 1}: UI package imports a binary module: {line.strip()}")
    return out


def native_swift_files():
    global _SWIFT_FILES_CACHE
    if _SWIFT_FILES_CACHE is not None:
        return _SWIFT_FILES_CACHE
    root = ROOT / "native-ios"
    files = {}
    if root.is_dir():
        for path in sorted(root.rglob("*.swift")):
            files[path.relative_to(ROOT).as_posix()] = path.read_text(
                encoding="utf-8", errors="replace"
            )
    _SWIFT_FILES_CACHE = files
    return files


def diff_against_main():
    chunks = []
    for extra in (["origin/main...HEAD"], ["HEAD"]):
        try:
            chunks.append(
                subprocess.run(
                    ["git", "diff", "-U0", *extra, "--", "native-ios"],
                    cwd=ROOT,
                    capture_output=True,
                    text=True,
                    check=True,
                ).stdout
            )
        except (OSError, subprocess.CalledProcessError):
            return ""
    return "".join(chunks)


def nr01():
    return switch_findings(native_swift_files())


def nr02():
    return corner_radius_findings(native_swift_files())


def nr03():
    return colour_findings(native_swift_files())


def nr04():
    files = {
        name: text
        for name, text in native_swift_files().items()
        if is_protected_password_path(name) and not name.endswith("Plugin.swift")
    }
    return protected_password_findings(files)


def nr05():
    return bare_active_findings(native_swift_files())


def nr06():
    return added_comment_findings(diff_against_main())


def nr07():
    try:
        tracked = subprocess.run(
            ["git", "ls-files", "--", "native-ios"],
            cwd=ROOT,
            capture_output=True,
            text=True,
            check=True,
        ).stdout.splitlines()
    except (OSError, subprocess.CalledProcessError):
        return []
    return stray_file_findings(tracked)


def nr08():
    return ui_import_findings(native_swift_files())


def nr09():
    return pill_radius_findings(native_swift_files())


def swiftui_findings(files):
    # The native app is UIKit + Metal only (user decision, reaffirmed 2026-12-12). The one place
    # Apple allows no alternative is the Live Activity / Dynamic Island widget (WidgetKit); its
    # sources live strictly in native-ios/Extensions/TaskActivity/ and are compiled into the extension.
    out = []
    for name, text in sorted(files.items()):
        if name.startswith("native-ios/Extensions/TaskActivity/"):
            continue
        lines = text.splitlines()
        for i, line in enumerate(lines):
            stripped = line.strip()
            if (stripped.startswith("import SwiftUI") or stripped.startswith("@_exported import SwiftUI")
                    or "canImport(SwiftUI)" in stripped):
                out.append(f"{name}:{i + 1}: SwiftUI in the native app: {stripped}")
    return out


def nr10():
    return swiftui_findings(native_swift_files())


def uikit_in_plain_test_findings(files):
    out = []
    for name, text in sorted(files.items()):
        if not name.endswith(".swift") or "/Tests/" not in f"/{name}":
            continue
        parts = pathlib.PurePosixPath(name).parts
        if any(part.endswith("UIKitTests") for part in parts):
            continue
        lines = text.splitlines()
        for i, line in enumerate(lines):
            if "canImport(UIKit)" in line and not allowed(lines, i, "NR11"):
                out.append(
                    f"{name}:{i + 1}: UIKit test outside a *UIKitTests target never runs under swift test; "
                    f"move it (M120): {line.strip()}"
                )
    return out


def nr11():
    return uikit_in_plain_test_findings(native_swift_files())


def session_delegate_findings(files):
    # M122: a URLSession retains its delegate until it is invalidated. `delegate: self` is a strong
    # cycle (the owner never deallocates once the session exists), and a `lazy var` session first
    # touched in `deinit` is created with a dying `self` as delegate: use-after-free in the
    # invalidate callback (NR-99b bench crash, 2026-12-13). Use a separate delegate object.
    out = []
    for name, text in sorted(files.items()):
        lines = text.splitlines()
        for i, line in enumerate(lines):
            if "URLSession(" not in line:
                continue
            call = " ".join(lines[i:i + 4])
            call = call[call.index("URLSession("):]
            depth = 0
            for j, ch in enumerate(call):
                if ch == "(":
                    depth += 1
                elif ch == ")":
                    depth -= 1
                    if depth == 0:
                        call = call[:j + 1]
                        break
            if re.search(r"delegate:\s*self\b", call):
                out.append(f"{name}:{i + 1}: URLSession with `delegate: self` (M122): use a separate delegate object")
        for decl in re.finditer(r"\b(?:class|actor)\s+\w+[^{\n]*\{", text):
            block = _brace_block(text, decl.end())
            lazy = set(re.findall(r"lazy var (\w+)\s*:\s*URLSession\b", block))
            for m in re.finditer(r"\bdeinit\s*\{", block):
                body = _brace_block(block, m.end())
                for var in sorted(lazy):
                    if re.search(r"\b%s\b" % re.escape(var), body):
                        line_no = text[:decl.end() + m.start()].count("\n") + 1
                        out.append(f"{name}:{line_no}: deinit touches lazy URLSession `{var}` (M122): "
                                   "create the session in init or track it as optional")
    return out


def _brace_block(text, start):
    # The text after an opening brace at start-1, up to its matching closing brace.
    depth, j = 1, start
    while j < len(text) and depth:
        depth += text[j] == "{"
        depth -= text[j] == "}"
        j += 1
    return text[start:j - 1]


def nr12():
    return session_delegate_findings(native_swift_files())


USER_DEFAULTS_STANDARD = re.compile(r"\bUserDefaults\.standard\b")


def userdefaults_standard_findings(files):
    # M123: the Flutter app's defaults are the `flutter.` keys; ShinStore owns the backend, the key names and the
    # migration receipt. Any other module that reaches UserDefaults.standard silently reads and writes a second
    # namespace (onboarding U30, TapTrace U33 and the daemon registry U22 did).
    out = []
    for name, text in sorted(files.items()):
        if not name.endswith(".swift") or "/Packages/ShinStore/" in f"/{name}":
            continue
        lines = text.splitlines()
        for i, line in enumerate(lines):
            if USER_DEFAULTS_STANDARD.search(line) and not allowed(lines, i, "NR13"):
                out.append(f"{name}:{i + 1}: UserDefaults.standard outside ShinStore; use DefaultsStore or "
                           f"DefaultsNamespace (M123)")
    return out


def nr13():
    return userdefaults_standard_findings(native_swift_files())


TRAIT_HANDLER = re.compile(
    r"registerForTraitChanges\(\s*\[[^\]]*\]\s*(?:\)\s*\{|,\s*handler:\s*\{)"
    r"\s*(?:\[[^\]]*\]\s*)?\(?\s*([A-Za-z_]\w*)\s*(?::\s*[\w.<>?]+)?\s*,"
    r"\s*([A-Za-z_]\w*)\s*(?::\s*[\w.<>?]+)?\s*\)?\s*in\b",
    re.S,
)


def trait_handler_findings(files):
    # M125: UIKit passes a registerForTraitChanges handler the PREVIOUS trait collection. A handler that names it
    # `traits` and reads `traits.preferredContentSizeCategory` applies the old value and stays one change behind
    # (R6: ShinDesign buttons kept Large labels on a page hosted at AX3). Read `self.traitCollection` (or the view
    # argument's); name the second parameter `_`, or `previous…` when the old value is really wanted.
    out = []
    for name, text in sorted(files.items()):
        if not name.endswith(".swift"):
            continue
        lines = text.splitlines()
        for match in TRAIT_HANDLER.finditer(text):
            param = match.group(2)
            if param == "_" or param.lower().startswith("previous"):
                continue
            index = text.count("\n", 0, match.start())
            if allowed(lines, index, "NR14"):
                continue
            out.append(f"{name}:{index + 1}: registerForTraitChanges handler names the previous trait collection "
                       f"`{param}`; read the current traits and name it `_` or `previous` (M125)")
    return out


def nr14():
    return trait_handler_findings(native_swift_files())


POWER_LEDGER_PATH = "native-ios/tool/power_ledger.json"
POWER_LEDGER_KINDS = ("timer", "dispatch-timer", "sleep-loop")
POWER_LEDGER_STATUSES = ("tracked-legacy", "verified")
POWER_LEDGER_FIELDS = ("id", "owner", "file", "kind", "cadence", "start_stop", "status")
POWER_TIMER_START = re.compile(r"\bTimer\s*(?:\.\s*scheduledTimer\s*)?\(|\bTimer\s*\.\s*publish\s*\(")
POWER_TIMER_REPEATS = re.compile(r"repeats\s*:\s*true")
POWER_SOURCE_REPEAT = re.compile(r"\.schedule\s*\(.{0,240}?repeating\s*:(?!\s*\.never)", re.S)
POWER_WHILE = re.compile(r"^\s*(?:[A-Za-z_]\w*\s*:\s*)?while\b")
POWER_SLEEP = re.compile(r"\.sleep\s*\(")


def power_scan_paths(files):
    out = {}
    for name, text in files.items():
        if not name.endswith(".swift"):
            continue
        in_sources = "/Sources/" in name and (name.startswith("native-ios/") or name.startswith("apple/RemoteScreen/"))
        in_app = name.startswith("native-ios/App/") and "/Tests/" not in name
        if in_sources or in_app:
            out[name] = text
    return out


def power_call_text(lines, index, limit=8):
    return "\n".join(lines[index:index + limit])


def power_sites(name, text):
    # Returns [(line_number, kind)] for repeating timers and loops that sleep, comments skipped.
    lines = text.splitlines()
    code = [re.sub(r"//.*", "", line) for line in lines]
    sites = []
    for index, line in enumerate(code):
        if allowed(lines, index, "NR15"):
            continue
        if POWER_TIMER_START.search(line):
            call = "\n".join(code[index:index + 8])
            depth, end = 0, len(call)
            for pos, ch in enumerate(call):
                if ch == "(":
                    depth += 1
                elif ch == ")":
                    depth -= 1
                    if depth <= 0:
                        end = pos
                        break
            if POWER_TIMER_REPEATS.search(call[:end + 1]) or "Timer.publish" in line.replace(" ", ""):
                sites.append((index + 1, "timer"))
        window = "\n".join(code[index:index + 4])
        hit = POWER_SOURCE_REPEAT.search(window) if ".schedule" in line else None
        if hit and hit.start() < len(line):
            sites.append((index + 1, "dispatch-timer"))
        if POWER_WHILE.search(line) and "{" in "\n".join(code[index:index + 3]):
            joined = "\n".join(code[index:])
            start = joined.index("{")
            depth, end = 0, len(joined)
            for pos in range(start, len(joined)):
                if joined[pos] == "{":
                    depth += 1
                elif joined[pos] == "}":
                    depth -= 1
                    if depth == 0:
                        end = pos
                        break
            if POWER_SLEEP.search(joined[start:end]):
                sites.append((index + 1, "sleep-loop"))
    return sites


def power_ledger_findings(files, ledger):
    # M128: a repeating timer or a sleeping loop wakes the CPU for as long as it lives. Each one is listed with its
    # owner, cadence and start/stop rule in native-ios/tool/power_ledger.json so a new one is a reviewed decision.
    out = []
    entries = ledger.get("entries", []) if isinstance(ledger, dict) else []
    registered = {}
    for position, entry in enumerate(entries):
        label = f"{POWER_LEDGER_PATH}: entry {position} ({entry.get('id', '?')})"
        for field in POWER_LEDGER_FIELDS:
            if not str(entry.get(field, "")).strip():
                out.append(f"{label}: missing {field}")
        if entry.get("kind") not in POWER_LEDGER_KINDS:
            out.append(f"{label}: kind must be one of {', '.join(POWER_LEDGER_KINDS)}")
        if entry.get("status") not in POWER_LEDGER_STATUSES:
            out.append(f"{label}: status must be one of {', '.join(POWER_LEDGER_STATUSES)}")
        key = (entry.get("file"), entry.get("kind"))
        registered[key] = registered.get(key, 0) + int(entry.get("count", 1))

    found = {}
    for name, text in sorted(power_scan_paths(files).items()):
        for line, kind in power_sites(name, text):
            found.setdefault((name, kind), []).append(line)

    for (name, kind), lines in sorted(found.items()):
        extra = len(lines) - registered.get((name, kind), 0)
        if extra > 0:
            for line in lines[-extra:]:
                out.append(f"{name}:{line}: repeating {kind} is not registered in {POWER_LEDGER_PATH} "
                           f"(add owner, cadence and start/stop, M128)")
    for (name, kind), count in sorted(registered.items(), key=lambda item: (str(item[0][0]), str(item[0][1]))):
        have = len(found.get((name, kind), []))
        if have < count:
            out.append(f"{POWER_LEDGER_PATH}: stale entry for {name} ({kind}): registered {count}, found {have}")
    return out


def load_power_ledger():
    path = ROOT / POWER_LEDGER_PATH
    if not path.is_file():
        return None
    import json
    return json.loads(path.read_text(encoding="utf-8"))


def power_scan_files():
    files = dict(native_swift_files())
    remote = ROOT / "apple" / "RemoteScreen"
    if remote.is_dir():
        for path in sorted(remote.rglob("*.swift")):
            files[path.relative_to(ROOT).as_posix()] = path.read_text(encoding="utf-8", errors="replace")
    return files


def nr15():
    ledger = load_power_ledger()
    if ledger is None:
        return [f"{POWER_LEDGER_PATH}: missing"]
    return power_ledger_findings(power_scan_files(), ledger)


def register(rules, warn_only):
    rules.update({
        "NR01": ("Native switches are tinted from tokens, never the system default (R01)", nr01),
        "NR02": ("Native corner radii come from tokens, not number literals (R20)", nr02),
        "NR03": ("Native colours come from tokens, not literal UIColor/hex values", nr03),
        "NR04": ("Protected-password Keychain keeps strict biometric constraints (R17)", nr04),
        "NR05": ("No bare applicationState == .active checks in native code (M99)", nr05),
        "NR06": ("Comments added in the native diff against origin/main (report only; M94)", nr06),
        "NR07": ("No stray files under native-ios/ (M110)", nr07),
        "NR08": ("UI packages do not import GhosttyVT/CLibssh2/COpenSSLCrypto", nr08),
        "NR09": ("ShinRadius.pill is clamped to half the height, never assigned raw (M115)", nr09),
        "NR10": ("No SwiftUI in native-ios/ (UIKit + Metal only; WidgetKit allowed strictly in native-ios/Extensions/TaskActivity/)", nr10),
        "NR11": ("UIKit tests only in *UIKitTests targets, never #if canImport(UIKit) in a plain test target (M120)", nr11),
        "NR12": ("URLSession never has `delegate: self`, and deinit never touches a lazy session (M122)", nr12),
        "NR13": ("UserDefaults.standard only in ShinStore; every other store uses DefaultsNamespace/M123", nr13),
        "NR15": ("Every repeating Timer, repeating DispatchSourceTimer and while-sleep loop is registered in native-ios/tool/power_ledger.json (M128)", nr15),
        "NR14": ("registerForTraitChanges handlers do not read the previous traits as if current (M125)", nr14),
    })
    warn_only.add("NR06")
