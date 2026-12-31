"""M0 repository guardrails. Each check reports every violation and fails closed."""
import argparse
from collections import Counter
import hashlib
import json
import os
from pathlib import Path
import re
import struct
import subprocess
import sys
import xml.etree.ElementTree as ET
import zipfile

ROOT = Path(__file__).resolve().parent.parent
IGNORED_DIRS = {".git", ".gradle", ".kotlin", ".cxx", ".idea", "build", "__pycache__"}
LOCALES = ("values", "values-zh-rCN", "values-zh-rTW", "values-ja",
           "values-ko", "values-de", "values-fr", "values-es")


def files(root):
    for directory, dirs, names in os.walk(root):
        dirs[:] = sorted(set(dirs) - IGNORED_DIRS)
        for name in sorted(names):
            yield Path(directory) / name


def source_files(root, suffixes):
    return (p for p in files(root) if p.suffix in suffixes)


def read_json(path):
    return json.loads(path.read_text())


def external_debug_apk(root):
    """Locate the external app-debug.apk matching build.gradle.kts resolution."""
    resolved = root.resolve()
    checkout_hash = hashlib.sha1(str(resolved).encode("utf-8")).hexdigest()[:8]
    candidates = []
    env_root = os.environ.get("SHINPHONY_ANDROID_BUILD_ROOT", "").strip()
    if env_root:
        candidates.append(Path(env_root))
    if len(resolved.parents) >= 3:
        ancestor_tmp = resolved.parents[2] / "tmp"
        if ancestor_tmp.is_dir():
            candidates.append(ancestor_tmp / f"shinphony-android-build-{checkout_hash}")
    tmpdir = os.environ.get("TMPDIR", "").strip()
    if tmpdir and Path(tmpdir).is_dir():
        candidates.append(Path(tmpdir) / f"shinphony-android-build-{checkout_hash}")
    for base in candidates:
        apk = base / "app/outputs/apk/debug/app-debug.apk"
        if apk.is_file():
            return apk
    return None


def module_violations(root, graph):
    modules = graph["modules"]
    errors = []
    edges = {}
    for path in source_files(root, {".kts"}):
        if path.name != "build.gradle.kts" or path.parent == root:
            continue
        parts = path.parent.relative_to(root).parts
        if parts[0] == "build-logic":
            continue
        name = ":" + ":".join(parts)
        text = path.read_text()
        dependencies = set(re.findall(r'\bproject\s*\(\s*(?:path\s*=\s*)?"(:[^"]+)"', text))
        edges[name] = dependencies
        if name not in modules:
            errors.append(f"{name}: module missing from graph")
            continue
        allowed = set(modules[name]["allowed"])
        for dep in sorted(dependencies - allowed):
            errors.append(f"{name}: dependency {dep} is not allowed")
        if name.startswith(":core:"):
            if 'id("shinphony.jvm.library")' not in text:
                errors.append(f"{name}: core module must use the JVM convention")
            if re.search(r'com\.android\.|shinphony\.android\.|org\.jetbrains\.kotlin\.android', text):
                errors.append(f"{name}: Android plugin in pure JVM module")
            for dep in sorted(dependencies):
                if not dep.startswith(":core:"):
                    errors.append(f"{name}: upward dependency {dep}")
            for source in source_files(path.parent, {".kt", ".java"}):
                if re.search(r"(?m)^\s*import\s+(?:static\s+)?(?:android|androidx)\.", source.read_text()):
                    errors.append(f"{source.relative_to(root)}: Android import in pure JVM module")
    settings = root / "settings.gradle.kts"
    included = set(re.findall(r'"(:[^"]+)"', settings.read_text()))
    for name in sorted(included - edges.keys()):
        errors.append(f"{name}: included module missing build.gradle.kts")
    for name in sorted(edges.keys() - included):
        errors.append(f"{name}: module missing from settings")
    for name, entry in modules.items():
        if entry.get("state") == "exists" and name not in edges:
            errors.append(f"{name}: required module is missing")
        for dep in entry["allowed"]:
            if dep not in modules:
                errors.append(f"{name}: unknown allowed dependency {dep}")
    ranks = {"core": 0, "native": 1, "platform": 2, "feature": 3, "app": 4, "baselineprofile": 5}
    for name, entry in modules.items():
        kind = entry["kind"]
        if kind not in ranks:
            errors.append(f"{name}: unrecognized module kind {kind}")
            continue
        if name.split(":")[1] != kind:
            errors.append(f"{name}: mismatched module kind {kind}")
        for dep in set(entry["allowed"]) | edges.get(name, set()):
            dependency_kind = modules.get(dep, {}).get("kind")
            if dependency_kind in ranks and ranks[dependency_kind] > ranks[kind]:
                errors.append(f"{name}: upward dependency {dep}")
    # Validate cycles in both the declared architecture and actual Gradle edges.
    for label, mapping in [("graph", {name: set(entry["allowed"]) for name, entry in modules.items()}),
                           ("Gradle", edges)]:
        visited = set()
        active = set()

        def visit(name):
            if name in active:
                errors.append(f"{label}: dependency cycle at {name}")
                return
            if name in visited:
                return
            active.add(name)
            for dep in sorted(mapping.get(name, ())):
                visit(dep)
            active.remove(name)
            visited.add(name)

        for name in sorted(mapping):
            visit(name)
    for start in sorted(edges):
        if modules.get(start, {}).get("kind") not in {"core", "feature"}:
            continue
        pending = list(edges[start])
        seen = set()
        while pending:
            dependency = pending.pop()
            if dependency in seen:
                continue
            seen.add(dependency)
            if dependency.startswith(":native:"):
                errors.append(f"{start}: reaches binary module {dependency}")
            pending.extend(edges.get(dependency, ()))
    return errors


# NDK r28 meta/system_libs.json filtered for API <= 30. Private platform
# libraries and legacy libstdc++ are deliberately excluded.
SYSTEM_LIBS = {
    "libaaudio.so", "libamidi.so", "libandroid.so", "libbinder_ndk.so",
    "libc.so", "libcamera2ndk.so", "libdl.so", "libEGL.so", "libGLESv1_CM.so",
    "libGLESv2.so", "libGLESv3.so", "libjnigraphics.so", "liblog.so", "libm.so",
    "libmediandk.so", "libnativewindow.so", "libneuralnetworks.so",
    "libOpenMAXAL.so", "libOpenSLES.so", "libsync.so",
    "libvulkan.so", "libz.so",
}

# OpenSSL / BoringSSL / libssh2 symbols must never be exported from any
# packaged .so to prevent runtime symbol collisions with system BoringSSL.
FORBIDDEN_EXPORT_PREFIXES = (
    "OPENSSL_", "OpenSSL_", "OSSL_", "CRYPTO_", "EVP_", "BIO_", "BN_",
    "RSA_", "EC_", "ECDSA_", "ERR_", "RAND_", "HMAC_", "PEM_", "ASN1_",
    "X509_", "SHA1_", "SHA256_", "SHA512_", "libssh2_", "_libssh2_",
)

JNI_BRIDGE_SO = re.compile(r"^libshin_.+\.so$")


def elf_violations(name, data, siblings):
    """Parse ELF64 program headers, PT_DYNAMIC, and exported dynamic symbols."""
    errors = []
    strict_jni = bool(JNI_BRIDGE_SO.match(name))
    try:
        if len(data) < 64 or data[:5] != b"\x7fELF\x02":
            raise ValueError("expected ELF64")
        endian = {1: "<", 2: ">"}.get(data[5])
        if endian is None:
            raise ValueError("invalid ELF encoding")
        header = struct.unpack_from(endian + "16sHHIQQQIHHHHHH", data)
        if header[1] != 3:
            raise ValueError("expected shared ELF object")
        phoff, shoff = header[5], header[6]
        phsize, phnum = header[9], header[10]
        shsize, shnum = header[11], header[12]
        if phsize < 56 or phnum == 0 or phoff + phsize * phnum > len(data):
            raise ValueError("invalid ELF program headers")
        loads = []
        dynamic = None
        for i in range(phnum):
            segment = struct.unpack_from(endian + "IIQQQQQQ", data, phoff + i * phsize)
            kind, _, offset, address, _, size, memory_size, align = segment
            if offset + size > len(data) or size > memory_size:
                raise ValueError("ELF segment outside file or memory range")
            if kind == 1:
                loads.append((offset, address, size))
                if align < 0x4000 or align & (align - 1) or address % align != offset % align:
                    errors.append(f"{name}: PT_LOAD invalid alignment {align:#x}")
            elif kind == 2:
                dynamic = (offset, size)
        if not loads or not dynamic:
            raise ValueError("missing PT_LOAD or PT_DYNAMIC")
        tags = {}
        offset, size = dynamic
        terminated = False
        for position in range(offset, offset + size - 15, 16):
            tag, val = struct.unpack_from(endian + "qQ", data, position)
            if tag == 0:
                terminated = True
                break
            tags.setdefault(tag, []).append(val)
        if not terminated or len(tags.get(5, [])) != 1 or len(tags.get(10, [])) != 1:
            raise ValueError("invalid ELF dynamic string table")

        def vaddr_to_offset(vaddr, length=1):
            for p_offset, p_start, p_size in loads:
                if p_start <= vaddr and vaddr + length <= p_start + p_size:
                    return p_offset + vaddr - p_start
            return None

        address, length = tags[5][0], tags[10][0]
        strtab_offset = vaddr_to_offset(address, length)
        if strtab_offset is None:
            raise ValueError("ELF string table outside PT_LOAD")
        table = data[strtab_offset:strtab_offset + length]

        def string_from(blob, index):
            if index >= len(blob):
                raise ValueError("ELF string index outside table")
            end = blob.find(b"\0", index)
            if end < 0:
                raise ValueError("unterminated ELF string")
            return blob[index:end].decode("ascii")

        def check_exports(sym_blob, entsize, str_blob):
            if entsize < 24:
                raise ValueError("invalid ELF dynamic symbol entry size")
            for pos in range(0, len(sym_blob) - 23, entsize):
                st_name, st_info, st_other, st_shndx, _, _ = struct.unpack_from(
                    endian + "IBBHQQ", sym_blob, pos
                )
                if st_shndx == 0:
                    continue
                bind = st_info >> 4
                visibility = st_other & 0x3
                if bind not in (1, 2, 10) or visibility not in (0, 3):
                    continue
                symbol = string_from(str_blob, st_name)
                if symbol.startswith(FORBIDDEN_EXPORT_PREFIXES):
                    errors.append(f"{name}: forbidden exported symbol {symbol}")
                elif strict_jni and not (symbol.startswith("Java_") or symbol in ("JNI_OnLoad", "JNI_OnUnload")):
                    errors.append(f"{name}: non-allowlisted JNI export {symbol}")

        sonames = [string_from(table, index) for index in tags.get(14, [])]
        if sonames != [name] or not name.endswith(".so"):
            errors.append(f"{name}: DT_SONAME {sonames!r} must equal unversioned basename")
        for index in tags.get(1, []):
            dependency = string_from(table, index)
            if dependency not in SYSTEM_LIBS and dependency not in siblings:
                errors.append(f"{name}: DT_NEEDED {dependency!r} is not packaged or public NDK")

        checked_dynsym = False
        if shoff != 0 and shnum != 0:
            if shsize < 64 or shoff + shsize * shnum > len(data):
                raise ValueError("invalid ELF section headers")
            sections = [
                struct.unpack_from(endian + "IIQQQQIIQQ", data, shoff + i * shsize)
                for i in range(shnum)
            ]
            for sec in sections:
                if sec[1] != 11:  # SHT_DYNSYM
                    continue
                sym_off, sym_size, str_idx, entsize = sec[4], sec[5], sec[6], sec[9]
                if sym_off + sym_size > len(data) or str_idx >= shnum:
                    raise ValueError("invalid SHT_DYNSYM section")
                str_sec = sections[str_idx]
                s_off, s_size = str_sec[4], str_sec[5]
                if s_off + s_size > len(data):
                    raise ValueError("invalid SHT_DYNSYM string table")
                check_exports(data[sym_off:sym_off + sym_size], entsize, data[s_off:s_off + s_size])
                checked_dynsym = True
        if not checked_dynsym and 6 in tags:
            sym_vaddr = tags[6][0]
            entsize = tags.get(11, [24])[0]
            sym_count = None
            if 4 in tags:  # DT_HASH
                hash_off = vaddr_to_offset(tags[4][0], 8)
                if hash_off is None:
                    raise ValueError("DT_HASH outside PT_LOAD")
                _, sym_count = struct.unpack_from(endian + "II", data, hash_off)
            elif 0x6ffffef5 in tags:  # DT_GNU_HASH
                gnu_off = vaddr_to_offset(tags[0x6ffffef5][0], 16)
                if gnu_off is None:
                    raise ValueError("DT_GNU_HASH outside PT_LOAD")
                nbuckets, symoffset, bloom_size, _ = struct.unpack_from(endian + "IIII", data, gnu_off)
                buckets_off = gnu_off + 16 + bloom_size * 8
                if buckets_off + nbuckets * 4 > len(data):
                    raise ValueError("DT_GNU_HASH buckets outside file")
                buckets = struct.unpack_from(endian + f"{nbuckets}I", data, buckets_off)
                max_sym = max(buckets, default=0)
                if max_sym < symoffset:
                    sym_count = symoffset
                else:
                    chain_off = buckets_off + nbuckets * 4
                    while True:
                        entry_off = chain_off + (max_sym - symoffset) * 4
                        if entry_off + 4 > len(data):
                            raise ValueError("DT_GNU_HASH chain outside file")
                        chain_val, = struct.unpack_from(endian + "I", data, entry_off)
                        if chain_val & 1:
                            break
                        max_sym += 1
                    sym_count = max_sym + 1
            else:
                raise ValueError("DT_SYMTAB without DT_HASH or DT_GNU_HASH")
            sym_off = vaddr_to_offset(sym_vaddr, sym_count * entsize)
            if sym_off is None:
                raise ValueError("DT_SYMTAB outside PT_LOAD")
            check_exports(data[sym_off:sym_off + sym_count * entsize], entsize, table)
    except (ValueError, struct.error, UnicodeError) as error:
        errors.append(f"{name}: ELF error: {error}")
    return errors


def is_shared_library(name):
    return bool(re.search(r"\.so(?:\.[^/]+)?$", name))


def check_elf(directory, apk, extra_native_dirs=None, aab=None):
    errors = []
    count = 0
    # Scan the checkout's actual files even when no native binary is present.
    paths = [p for p in directory.rglob("*") if p.is_file() and is_shared_library(p.name)]
    for path in sorted(paths):
        siblings = {p.name for p in path.parent.iterdir() if p.is_file() and is_shared_library(p.name)}
        errors.extend(f"{path.relative_to(directory)}: {e}"
                      for e in elf_violations(path.name, path.read_bytes(), siblings))
        count += 1
    if extra_native_dirs:
        extra_paths = []
        abi_siblings = {}
        for extra_dir in extra_native_dirs:
            if not extra_dir.is_dir():
                continue
            for path in sorted(extra_dir.rglob("*")):
                if path.is_file() and is_shared_library(path.name):
                    extra_paths.append(path)
                    abi_siblings.setdefault(path.parent.name, set()).add(path.name)
        for path in extra_paths:
            siblings = abi_siblings.get(path.parent.name, {path.name})
            label = path.relative_to(directory.parent) if directory.parent in path.parents else path
            errors.extend(f"{label}: {e}"
                          for e in elf_violations(path.name, path.read_bytes(), siblings))
            count += 1
    if apk:
        with open(apk, "rb") as raw, zipfile.ZipFile(apk) as archive:
            infos = [
                info for info in archive.infolist()
                if info.filename.startswith("lib/") and is_shared_library(info.filename)
            ]
            entries = [Path(info.filename) for info in infos]
            for info, entry in zip(infos, entries):
                if info.compress_type != zipfile.ZIP_STORED:
                    errors.append(f"{entry}: must be stored uncompressed (ZIP_STORED)")
                else:
                    raw.seek(info.header_offset)
                    local_hdr = raw.read(30)
                    if len(local_hdr) != 30 or local_hdr[:4] != b"PK\x03\x04":
                        errors.append(f"{entry}: invalid ZIP local file header")
                    else:
                        _, _, _, _, _, _, _, _, _, fname_len, extra_len = struct.unpack(
                            "<4sHHHHHIIIHH", local_hdr
                        )
                        data_offset = info.header_offset + 30 + fname_len + extra_len
                        if data_offset % 0x4000 != 0:
                            errors.append(
                                f"{entry}: ZIP data offset {data_offset:#x} is not 16 KB aligned"
                            )
                siblings = {p.name for p in entries if p.parent == entry.parent}
                errors.extend(f"{entry}: {e}" for e in elf_violations(
                    entry.name, archive.read(info.filename), siblings))
                count += 1
    if aab:
        with zipfile.ZipFile(aab) as archive:
            infos = [
                info for info in archive.infolist()
                if re.match(r"^[^/]+/lib/[^/]+/[^/]+$", info.filename)
                and is_shared_library(info.filename)
            ]
            if not infos:
                errors.append(f"{aab.name}: no native shared libraries found in AAB")
            entries = [Path(info.filename) for info in infos]
            for info, entry in zip(infos, entries):
                siblings = {p.name for p in entries if p.parent == entry.parent}
                errors.extend(f"{entry}: {e}" for e in elf_violations(
                    entry.name, archive.read(info.filename), siblings))
                count += 1
    return count, errors


TOKEN = re.compile(
    r'//[^\n]*|/\*[\s\S]*?\*/|"""[\s\S]*?"""|"(?:\\.|[^"\\])*"|'
    r"'(?:\\.|[^'\\])*'|[A-Za-z_]\w*|[^\s]"
)


def tokens(text):
    return [match for match in TOKEN.finditer(text)
            if not match.group().startswith(("//", "/*"))]


def matching_end(items, start):
    """Return the end of a balanced parenthesis, brace, or bracket."""
    pairs = {"(": ")", "{": "}", "[": "]"}
    pending = [pairs[items[start].group()]]
    for index in range(start + 1, len(items)):
        value = items[index].group()
        if value in pairs:
            pending.append(pairs[value])
        elif value in pairs.values():
            if value != pending.pop():
                return len(items)
            if not pending:
                return index
    return len(items)


UI_STRING_CALLS = {
    "Text": "text",
    "BasicText": "text",
    "ShinPrimaryButton": "text",
    "ShinSwitch": "label",
}

FORMAT_SPEC = re.compile(r"%(?:\d+\$)?[-#+ 0,(]*\d*(?:\.\d+)?[bBhHsScCdoxXeEfgGaAtT]")


def text_literals(text):
    items = tokens(text)
    for index in range(len(items) - 2):
        name = items[index].group()
        if name == "contentDescription" and items[index + 1].group() == "=" and items[index + 2].group().startswith('"'):
            yield items[index + 2].start()
            continue
        named_param = UI_STRING_CALLS.get(name)
        if named_param is None or items[index + 1].group() != "(":
            continue
        end = matching_end(items, index + 1)
        position = index + 2
        while position < end:
            # Named text/label is allowed anywhere in a Compose call. Only
            # examine top-level arguments, skipping nested function calls.
            value = items[position].group()
            if position == index + 2 and value.startswith('"'):
                yield items[position].start()
                break
            if (value == named_param and position + 2 < end
                    and items[position + 1].group() == "="
                    and items[position + 2].group().startswith('"')):
                yield items[position + 2].start()
                break
            if value in {"(", "{", "["}:
                position = matching_end(items, position)
            position += 1


def format_specifiers(text):
    return Counter(FORMAT_SPEC.findall(text.replace("%%", "")))


def l10n_violations(root):
    resource_root = root / "platform/l10n/src/main/res"
    errors = []
    english = set()
    english_formats = {}
    for locale in LOCALES:
        path = resource_root / locale / "strings.xml"
        if not path.is_file():
            errors.append(f"{locale}: missing strings.xml")
            continue
        tree = ET.parse(path)
        names = Counter()
        values = {}
        for item in tree.getroot():
            key = item.attrib.get("name")
            if not key:
                continue
            names[key] += 1
            value = "".join(item.itertext()).strip()
            values[key] = value
            if not value:
                errors.append(f"{locale}: empty {key}")
        for key, count in names.items():
            if count != 1:
                errors.append(f"{locale}: duplicate {key}")
        if locale == "values":
            english = set(names)
            english_formats = {key: format_specifiers(val) for key, val in values.items()}
            if not english:
                errors.append("values: empty base locale")
        else:
            for key in sorted(english - names.keys()):
                errors.append(f"{locale}: missing {key}")
            for key in sorted(names.keys() - english):
                errors.append(f"{locale}: extra {key}")
            for key in sorted(english & names.keys()):
                if format_specifiers(values[key]) != english_formats[key]:
                    errors.append(f"{locale}: format specifier mismatch for {key}")
    for directory in [root / "app", root / "feature", root / "platform/design-compose"]:
        if not directory.is_dir():
            continue
        for path in source_files(directory, {".kt"}):
            if "src" not in path.parts or "test" in path.parts or "androidTest" in path.parts:
                continue
            for offset in text_literals(path.read_text()):
                errors.append(f"{path.relative_to(root)}: unlocalized Compose UI literal at offset {offset}")
    return errors


POWER_PATTERNS = {
    "Timer": r"\bTimer\b",
    "ScheduledExecutorService": r"\bScheduledExecutorService\b",
    "postDelayed": r"\bpostDelayed\s*\(",
    "while-delay": "",  # Matched using balanced control-flow tokens below.
    "do-while-delay": "",  # Matched using balanced control-flow tokens below.
    "setRepeating": r"\bsetRepeating\s*\(",
    "WakeLock": r"\b(?:WakeLock|newWakeLock)\b",
    "WifiLock": r"\b(?:WifiLock|createWifiLock)\b",
    "MulticastLock": r"\b(?:MulticastLock|createMulticastLock)\b",
    "PeriodicWorkRequest": r"\bPeriodicWorkRequest(?:Builder)?\b",
    "ticker": r"\bticker\s*\(",
    "rememberInfiniteTransition": r"\brememberInfiniteTransition\s*\(",
    "ValueAnimator.INFINITE": r"\bValueAnimator\s*\.\s*INFINITE\b",
    "withFrameNanos": r"\bwithFrameNanos\s*[({]",
    "withFrameMillis": r"\bwithFrameMillis\s*[({]",
    "postFrameCallback": r"\bpostFrameCallback(?:Delayed)?\s*\(",
    "postOnAnimation": r"\bpostOnAnimation(?:Delayed)?\s*\(",
    "AChoreographer": r"\bAChoreographer_postFrameCallback\w*\s*\(",
    "Thread.sleep": r"\bThread\s*\.\s*sleep\s*\(",
    "posix-sleep": r"(?<![.\w])sleep\s*\(",
    "sleep_for": r"\bsleep_for\s*\(",
    "usleep": r"\busleep\s*\(",
    "nanosleep": r"\bnanosleep\s*\(",
    "REQUEST_IGNORE_BATTERY_OPTIMIZATIONS": r"\bREQUEST_IGNORE_BATTERY_OPTIMIZATIONS\b",
}


def while_delay_count(code):
    items = tokens(code)
    count = 0
    for index in range(len(items) - 2):
        if items[index].group() != "while" or items[index + 1].group() != "(":
            continue
        body = matching_end(items, index + 1) + 1
        if body >= len(items):
            continue
        if items[body].group() == "{":
            end = matching_end(items, body)
            body_items = items[body + 1:end]
        else:
            body_items = items[body:body + 2]
        if any(a.group() == "delay" and b.group() == "("
               for a, b in zip(body_items, body_items[1:])):
            count += 1
    return count


def do_while_delay_count(code):
    items = tokens(code)
    count = 0
    for index in range(len(items) - 3):
        if items[index].group() != "do":
            continue
        body = index + 1
        if items[body].group() == "{":
            end = matching_end(items, body)
            body_items = items[body + 1:end]
            after = end + 1
        else:
            # Single-statement do-body until `while`.
            after = body
            while after < len(items) and items[after].group() != "while":
                after += 1
            body_items = items[body:after]
        if after < len(items) and items[after].group() == "while":
            if any(a.group() == "delay" and b.group() == "("
                   for a, b in zip(body_items, body_items[1:])):
                count += 1
    return count


def is_res_xml_dir(path):
    parts = path.parts
    for idx in range(len(parts) - 2):
        if parts[idx] == "res" and (parts[idx + 1] == "xml" or parts[idx + 1].startswith("xml-")):
            return True
    return False


def power_violations(root, ledger):
    errors = []
    if ledger.get("schema") != "shinphony.android.power-ledger.v1" or ledger.get("rule") != "AR15":
        errors.append("power ledger: invalid schema or rule")
    registered = Counter()
    for entry in ledger["entries"]:
        if not all(entry.get(key) for key in ("id", "owner", "file", "kind", "count", "cadence", "start_stop")):
            errors.append(f"power ledger: incomplete entry {entry.get('id')}")
            continue
        if entry["kind"] not in POWER_PATTERNS or not isinstance(entry["count"], int) or entry["count"] < 1:
            errors.append(f"power ledger: invalid kind or count for {entry['id']}")
            continue
        registered[(entry["file"], entry["kind"])] += entry["count"]
    observed = Counter()
    for path in source_files(root, {".kt", ".java", ".c", ".cpp", ".h", ".hpp", ".cc", ".xml"}):
        relative = path.relative_to(root).as_posix()
        text = path.read_text()
        if path.suffix == ".xml":
            if is_res_xml_dir(path):
                xml_root = ET.parse(path).getroot()
                tag_name = xml_root.tag.split("}")[-1]
                if tag_name == "appwidget-provider":
                    period = xml_root.get("{http://schemas.android.com/apk/res/android}updatePeriodMillis")
                    if period != "0":
                        errors.append(f"{relative}: android:updatePeriodMillis must be 0")
            if path.name == "AndroidManifest.xml" and re.search(POWER_PATTERNS["REQUEST_IGNORE_BATTERY_OPTIMIZATIONS"], text):
                errors.append(f"{relative}: REQUEST_IGNORE_BATTERY_OPTIMIZATIONS banned")
            continue
        # Remove comments and string contents before looking for API use.
        code = re.sub(r'//[^\n]*|/\*.*?\*/|"""[\s\S]*?"""|"(?:\\.|[^"\\])*"', " ", text, flags=re.S)
        for kind, pattern in POWER_PATTERNS.items():
            if kind == "while-delay":
                count = while_delay_count(code)
            elif kind == "do-while-delay":
                count = do_while_delay_count(code)
            else:
                count = len(re.findall(pattern, code))
            if count:
                observed[(relative, kind)] = count
        if relative.startswith(("app/", "feature/")) and re.search(r"\.collectAsState(?:\s*<[^()]*>)?\s*\(", code):
            errors.append(f"{relative}: collectAsState is banned; use collectAsStateWithLifecycle")
    for key in sorted(observed.keys() | registered.keys()):
        path, kind = key
        actual, allowed = observed[key], registered[key]
        if kind == "REQUEST_IGNORE_BATTERY_OPTIMIZATIONS" and actual:
            errors.append(f"{path}: {kind} banned")
        elif actual != allowed:
            errors.append(f"{path}: {kind}: {actual} sites, {allowed} registered")
    return errors


CRYPTO_PATTERNS = ("androidx.security:security-crypto", "EncryptedSharedPreferences",
                   "MasterKeys", "EncryptedFile")


def crypto_violations(root):
    errors = []
    for path in source_files(root, {".kt", ".java", ".kts", ".toml", ".gradle", ".xml"}):
        text = path.read_text()
        for token in CRYPTO_PATTERNS:
            split_coordinate = (token == "androidx.security:security-crypto"
                                and "androidx.security" in text and "security-crypto" in text)
            if token in text or split_coordinate:
                errors.append(f"{path.relative_to(root)}: deprecated crypto {token}")
    return errors


SECRET_NAME = "google-" + "services.json"
SCRUB_PATTERNS = {
    "API key": r"AI" + r"za[0-9A-Za-z_-]{35}",
    "private IPv4": (
        r"(?<![\d.])(?:192\.168|10\.\d{1,3}|172\.(?:1[6-9]|2\d|3[01])|"
        r"100\.(?:6[4-9]|[7-9]\d|1[01]\d|12[0-7]))\.\d{1,3}\.\d{1,3}(?![\d.])"
    ),
    "volume path": r"/Vol" + r"umes/[A-Za-z0-9._-]+",
    "user path": r"/Us" + r"ers/[A-Za-z0-9._-]+",
    "split host path": r'File\s*\(\s*"/(?:Vol' + r'umes|Us' + r'ers)"\s*,',
    "email": r"(?i)\b[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}\b",
}
BINARY_SCRUB_PATTERNS = {
    k: v for k, v in SCRUB_PATTERNS.items() if k not in ("email", "split host path")
}


THIRD_PARTY_LICENSE_ASSETS_PREFIX = "feature/settings/src/main/assets/licenses/"


def scrub_violations(root, paths, patterns=None):
    errors = []
    for path in paths:
        relative = path.relative_to(root) if root in path.parents or path == root else path
        rel_posix = relative.as_posix() if isinstance(relative, Path) else str(relative)
        if path.name == SECRET_NAME:
            errors.append(f"{relative}: prohibited service configuration")
        if not path.is_file():
            continue
        active_patterns = patterns or (
            BINARY_SCRUB_PATTERNS
            if rel_posix.startswith(THIRD_PARTY_LICENSE_ASSETS_PREFIX)
            else SCRUB_PATTERNS
        )
        data = path.read_bytes()
        # ASCII secrets can also survive as plain strings in native binaries.
        text = data.decode("utf-8", errors="replace")
        for label, pattern in active_patterns.items():
            for match in re.finditer(pattern, text):
                errors.append(f"{relative}:{text.count(chr(10), 0, match.start()) + 1}: {label}")
    return errors


def read_fcm_client_key(path):
    """Load one explicitly configured public Android client key, without logging its value."""
    try:
        if path.suffix == ".properties":
            # Support the flat external client fields used by the Gradle configuration.
            values = []
            for line in path.read_text().splitlines():
                match = re.fullmatch(r"\s*(?:current_key|apiKey)(?:\s*[:=]\s*|\s+)(\S+)\s*", line)
                if match:
                    values.append(match.group(1))
            if len(values) != 1:
                raise ValueError("expected one client key")
            key = values[0]
        else:
            config = read_json(path)
            if "client" in config:
                matching_clients = [
                    client for client in config["client"]
                    if client.get("client_info", {}).get("android_client_info", {}).get("package_name")
                    == "net.potafree.shinphony"
                ]
                if len(matching_clients) != 1:
                    raise ValueError("expected one Shinphony client")
                entry = matching_clients[0]["api_key"][0]
                key = entry.get("current_key", entry.get("apiKey"))
            else:
                key = config["apiKey"]
        if not isinstance(key, str) or not re.fullmatch(SCRUB_PATTERNS["API key"], key):
            raise ValueError("invalid client key format")
        return key
    except (OSError, ValueError, KeyError, IndexError, TypeError, AttributeError):
        raise ValueError("External FCM client configuration missing or malformed") from None


def scrub_apk_violations(apk, allowed_fcm_client_key=None):
    errors = []
    with zipfile.ZipFile(apk) as archive:
        for name in archive.namelist():
            if Path(name).name == SECRET_NAME:
                errors.append(f"{apk.name}:{name}: prohibited service configuration")
            text = archive.read(name).decode("utf-8", errors="replace")
            for label, pattern in BINARY_SCRUB_PATTERNS.items():
                for match in re.finditer(pattern, text):
                    if label == "API key":
                        if match.group(0) == allowed_fcm_client_key:
                            continue
                        errors.append(f"{apk.name}:{name}: {label}")
                    else:
                        errors.append(f"{apk.name}:{name}: {label} ({match.group(0)})")
    return errors


def tracked_files(root):
    output = subprocess.check_output(
        ["git", "-C", str(root), "ls-files", "-z", "--cached", "--others", "--exclude-standard", "--", "."]
    )
    return [root / p.decode() for p in output.split(b"\0") if p]


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("check", choices=("10-module-graph", "20-elf-16k", "30-l10n-coverage",
                                          "40-power-lint", "50-no-deprecated-crypto", "60-scrub-secrets"))
    parser.add_argument("--dir", type=Path)
    parser.add_argument("--apk", type=Path)
    parser.add_argument("--aab", type=Path)
    parser.add_argument("--allow-fcm-client-key-from", type=Path)
    args = parser.parse_args()
    if args.allow_fcm_client_key_from is not None and (
        args.check != "60-scrub-secrets" or (args.apk is None and args.aab is None)
    ):
        parser.error("--allow-fcm-client-key-from requires 60-scrub-secrets with --apk or --aab")
    root = args.dir or ROOT
    try:
        if not root.is_dir():
            raise ValueError("scan directory does not exist")
        if args.check == "10-module-graph":
            graph = read_json(root / "tool/module_graph.json")
            errors = module_violations(root, graph)
            detail = f"{sum(1 for e in graph['modules'].values() if e.get('state') == 'exists')} required modules; {len(graph['modules'])} graph nodes"
        elif args.check == "20-elf-16k":
            extra_dirs = None
            apk = args.apk
            aab = args.aab
            if args.dir is None and args.apk is None and args.aab is None:
                extra_dirs = [
                    root.parent / "native/ghostty_vt/android",
                    root.parent / "native/rex_snapshot/android",
                ]
                apk = external_debug_apk(root)
            count, errors = check_elf(root, apk, extra_native_dirs=extra_dirs, aab=aab)
            detail = f"{count} shared libraries checked"
        elif args.check == "30-l10n-coverage":
            errors = l10n_violations(root)
            detail = f"{len(LOCALES)} locales checked"
        elif args.check == "40-power-lint":
            ledger = read_json(root / "tool/power_ledger.json")
            errors = power_violations(root, ledger)
            detail = f"{len(ledger['entries'])} ledger entries"
        elif args.check == "50-no-deprecated-crypto":
            errors = crypto_violations(root)
            detail = "Kotlin/Java/build configuration checked"
        else:
            allowed_fcm_client_key = (
                read_fcm_client_key(args.allow_fcm_client_key_from)
                if args.allow_fcm_client_key_from is not None else None
            )
            paths = tracked_files(root)
            errors = scrub_violations(root, paths)
            extra_count = 0
            if args.dir is None:
                for sub in ("ghostty_vt/android", "rex_snapshot/android", "ssh_android"):
                    native_dir = root.parent / "native" / sub
                    if native_dir.is_dir():
                        native_files = [p for p in sorted(native_dir.rglob("*")) if p.is_file()]
                        errors.extend(scrub_violations(root.parent, native_files, patterns=BINARY_SCRUB_PATTERNS))
                        extra_count += len(native_files)
            archive_detail = ""
            if args.apk is not None:
                errors.extend(scrub_apk_violations(args.apk, allowed_fcm_client_key))
                archive_detail += f" + APK {args.apk.name}"
            if args.aab is not None:
                errors.extend(scrub_apk_violations(args.aab, allowed_fcm_client_key))
                archive_detail += f" + AAB {args.aab.name}"
            detail = f"{len(paths)} project files + {extra_count} native files{archive_detail} checked"
        for error in errors:
            print(f"FAIL: {error}", file=sys.stderr)
        print(f"{args.check}: {detail}, {len(errors)} violation(s)")
        return bool(errors)
    except (OSError, ValueError, KeyError, ET.ParseError, zipfile.BadZipFile, subprocess.CalledProcessError) as error:
        print(f"{args.check}: FAIL: {error}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
