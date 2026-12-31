"""Fixtures for every guardrail. Run via each check's --self-test."""
from pathlib import Path
import json
import subprocess
import sys
import struct
import tempfile
import unittest
import zipfile

import guardrails as g


def write(root, relative, content):
    path = root / relative
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(content)
    return path


class GraphTests(unittest.TestCase):
    def test_dependency_and_pure_jvm(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            graph = {"modules": {
                ":core:kit": {"kind": "core", "allowed": []},
                ":platform:l10n": {"kind": "platform", "allowed": [":core:kit"]},
                ":app": {"kind": "app", "allowed": [":platform:l10n"]},
            }}
            write(root, "settings.gradle.kts", 'include(":core:kit", ":platform:l10n", ":app")')
            build = write(root, "core/kit/build.gradle.kts", 'plugins { id("shinphony.jvm.library") }')
            write(root, "platform/l10n/build.gradle.kts", 'implementation(project(":core:kit"))')
            write(root, "app/build.gradle.kts", 'implementation(project(":platform:l10n"))')
            self.assertEqual([], g.module_violations(root, graph))
            write(root, "core/kit/src/main/K.kt", "import androidx.lifecycle.State")
            build.write_text('implementation(project(":app"))')
            errors = g.module_violations(root, graph)
            self.assertTrue(any("cycle" in e for e in errors), errors)
            self.assertTrue(any("import" in e for e in errors), errors)
            self.assertTrue(any("allowed" in e for e in errors), errors)

    def test_binary_isolation(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            graph = {"modules": {
                ":core:kit": {"kind": "core", "allowed": []},
                ":native:ssh": {"kind": "native", "allowed": []},
                ":platform:network": {"kind": "platform", "allowed": [":native:ssh"]},
                ":feature:home": {"kind": "feature", "allowed": [":platform:network"]},
            }}
            write(root, "settings.gradle.kts", 'include(":core:kit", ":native:ssh", ":platform:network", ":feature:home")')
            write(root, "core/kit/build.gradle.kts", 'plugins { id("shinphony.jvm.library") }')
            write(root, "native/ssh/build.gradle.kts", "")
            write(root, "platform/network/build.gradle.kts", 'implementation(project(":native:ssh"))')
            write(root, "feature/home/build.gradle.kts", 'implementation(project(":platform:network"))')
            self.assertTrue(any("binary" in e for e in g.module_violations(root, graph)))


def elf_fixture(soname="libfixture.so", needed="libc.so", align=0x4000,
                dynsyms=None):
    """Minimal little-endian ELF64 with PT_LOAD, PT_DYNAMIC, and optional SHT_DYNSYM."""
    strings = b"\0" + soname.encode() + b"\0" + needed.encode() + b"\0"
    sym_entries = []
    if dynsyms is not None:
        # Index 0 is always STN_UNDEF.
        sym_entries.append((0, 0, 0, 0, 0, 0))
        for sym_name, bind, vis, shndx in dynsyms:
            name_off = len(strings)
            strings += sym_name.encode() + b"\0"
            sym_entries.append((name_off, (bind << 4) | 2, vis, shndx, 0, 0))
    dyn_off = 64 + 56 * 2  # 176
    dynamic = b"".join(struct.pack("<qQ", tag, val) for tag, val in
                       [(5, 256), (10, len(strings)), (14, 1), (1, len(soname) + 2), (0, 0)])
    # Pad between dynamic and string table at offset 256.
    pad_to_strtab = b"\0" * (256 - dyn_off - len(dynamic))
    payload = dynamic + pad_to_strtab + strings
    if dynsyms is None:
        header = struct.pack("<16sHHIQQQIHHHHHH", b"\x7fELF\x02\x01\x01" + b"\0" * 9,
                             3, 183, 1, 0, 64, 0, 0, 64, 56, 2, 0, 0, 0)
        load_len = 256 + len(strings)
        program = struct.pack("<IIQQQQQQ", 1, 4, 0, 0, 0, load_len, load_len, align)
        program += struct.pack("<IIQQQQQQ", 2, 4, dyn_off, dyn_off, dyn_off, len(dynamic), len(dynamic), 8)
        return header + program + payload
    # Align .dynsym to 8 bytes after string table, then append section headers.
    strtab_end = 256 + len(strings)
    sym_pad = (8 - (strtab_end % 8)) % 8
    sym_off = strtab_end + sym_pad
    sym_bytes = b"".join(struct.pack("<IBBHQQ", *entry) for entry in sym_entries)
    shoff = sym_off + len(sym_bytes)
    sh_null = struct.pack("<IIQQQQIIQQ", 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)
    sh_strtab = struct.pack("<IIQQQQIIQQ", 0, 3, 2, 256, 256, len(strings), 0, 0, 1, 0)
    sh_dynsym = struct.pack("<IIQQQQIIQQ", 0, 11, 2, sym_off, sym_off, len(sym_bytes), 1, 1, 8, 24)
    sections = sh_null + sh_strtab + sh_dynsym
    load_len = sym_off + len(sym_bytes)
    header = struct.pack("<16sHHIQQQIHHHHHH", b"\x7fELF\x02\x01\x01" + b"\0" * 9,
                         3, 183, 1, 0, 64, shoff, 0, 64, 56, 2, 64, 3, 0)
    program = struct.pack("<IIQQQQQQ", 1, 4, 0, 0, 0, load_len, load_len, align)
    program += struct.pack("<IIQQQQQQ", 2, 4, dyn_off, dyn_off, dyn_off, len(dynamic), len(dynamic), 8)
    return header + program + payload + (b"\0" * sym_pad) + sym_bytes + sections


def write_aligned_apk(apk_path, entries, align=0x4000, compress_type=zipfile.ZIP_STORED):
    """Write a ZIP archive with optional 16 KB alignment padding in local extra fields."""
    with zipfile.ZipFile(apk_path, "w") as archive:
        for name, data in entries:
            info = zipfile.ZipInfo(name)
            info.compress_type = compress_type
            if compress_type == zipfile.ZIP_STORED and align:
                # Local header is 30 + len(name) + len(extra) bytes before data.
                cur_off = archive.fp.tell()
                base = cur_off + 30 + len(name.encode("utf-8"))
                rem = base % align
                pad = (align - rem) % align
                info.extra = b"\0" * pad
            archive.writestr(info, data)


class ElfTests(unittest.TestCase):
    def test_good_and_bad_invariants(self):
        self.assertEqual([], g.elf_violations("libfixture.so", elf_fixture(), {"libfixture.so"}))
        self.assertEqual([], g.elf_violations("libfixture.so", elf_fixture(needed="libpeer.so"), {"libpeer.so"}))
        for contents, label in [(elf_fixture(align=4096), "PT_LOAD"),
                                (elf_fixture(soname="libfixture.so.1"), "SONAME"),
                                (elf_fixture(needed="libunbundled.so"), "NEEDED"),
                                (elf_fixture(needed="libstdc++.so"), "NEEDED"),
                                (b"not ELF", "ELF")]:
            with self.subTest(label=label):
                self.assertTrue(any(label in e for e in g.elf_violations("libfixture.so", contents, set())))

    def test_forbidden_exported_symbols(self):
        # JNI export, undefined/imported EVP symbol, and hidden/local symbols are allowed.
        clean = elf_fixture(dynsyms=[
            ("Java_net_potafree_shinphony_native_ssh_ShinSshNative_nativeOpenSslVersion", 1, 0, 1),
            ("JNI_OnLoad", 1, 0, 1),
            ("JNI_OnUnload", 1, 0, 1),
            ("EVP_sha256", 1, 0, 0),
            ("OPENSSL_hidden_helper", 1, 2, 1),
            ("SHA256_local_helper", 0, 0, 1),
        ])
        self.assertEqual([], g.elf_violations("libshin_ssh_jni.so", elf_fixture(
            soname="libshin_ssh_jni.so",
            dynsyms=[
                ("Java_net_potafree_shinphony_native_ssh_ShinSshNative_nativeOpenSslVersion", 1, 0, 1),
                ("JNI_OnLoad", 1, 0, 1),
                ("JNI_OnUnload", 1, 0, 1),
                ("EVP_sha256", 1, 0, 0),
                ("OPENSSL_hidden_helper", 1, 2, 1),
                ("SHA256_local_helper", 0, 0, 1),
            ],
        ), {"libshin_ssh_jni.so"}))
        self.assertEqual([], g.elf_violations("libfixture.so", clean, {"libfixture.so"}))
        for leaked in (
            "OPENSSL_init_crypto", "OpenSSL_version", "OSSL_PROVIDER_load", "CRYPTO_malloc",
            "EVP_MD_CTX_new", "BIO_new", "BN_new", "RSA_new", "EC_KEY_new", "ECDSA_sign",
            "ERR_get_error", "RAND_bytes", "HMAC_CTX_new", "PEM_read_bio", "ASN1_STRING_new",
            "X509_new", "SHA1_Init", "SHA256_Init", "SHA512_Init",
            "libssh2_session_init_ex", "_libssh2_init_if_needed",
        ):
            with self.subTest(symbol=leaked):
                dirty = elf_fixture(dynsyms=[(leaked, 1, 0, 1)])
                errors = g.elf_violations("libfixture.so", dirty, {"libfixture.so"})
                self.assertTrue(any(leaked in e for e in errors), errors)
        # Strict allowlist on all libshin_*.so (including screen_codec and terminal_gl) rejects any non-JNI symbol.
        for lib_name in ("libshin_ssh_jni.so", "libshin_screen_codec.so", "libshin_terminal_gl.so"):
            with self.subTest(lib=lib_name):
                jni_dirty = elf_fixture(soname=lib_name, dynsyms=[("helper_leak", 1, 0, 1)])
                jni_errors = g.elf_violations(lib_name, jni_dirty, {lib_name})
                self.assertTrue(any("helper_leak" in e for e in jni_errors), jni_errors)

    def test_existing_ghostty_binaries(self):
        source = Path(__file__).resolve().parents[2] / "native/ghostty_vt/android"
        binaries = sorted(source.glob("*/libghostty-vt.so"))
        self.assertGreater(len(binaries), 0)
        count, errors = g.check_elf(source, None)
        self.assertEqual(len(binaries), count)
        self.assertEqual([], errors)

    def test_existing_rex_binaries(self):
        repo = Path(__file__).resolve().parents[2]
        rex_dir = repo / "native/rex_snapshot/android"
        ghostty_dir = repo / "native/ghostty_vt/android"
        binaries = sorted(rex_dir.glob("*/librex_snapshot.so"))
        self.assertEqual(2, len(binaries))
        for path in binaries:
            abi = path.parent.name
            siblings = {path.name, (ghostty_dir / abi / "libghostty-vt.so").name}
            self.assertEqual([], g.elf_violations(path.name, path.read_bytes(), siblings))

    def test_forbidden_symbols_without_section_headers(self):
        # Verify DT_SYMTAB + DT_HASH fallback when section headers are stripped.
        strings = b"\0libfixture.so\0libc.so\0EVP_sha256\0"
        sym_entries = [(0, 0, 0, 0, 0, 0), (len(b"\0libfixture.so\0libc.so\0"), (1 << 4) | 2, 0, 1, 0, 0)]
        sym_bytes = b"".join(struct.pack("<IBBHQQ", *e) for e in sym_entries)
        hash_bytes = struct.pack("<IIII", 1, 2, 1, 0)
        dyn_off = 64 + 56 * 2  # 176
        str_off = 320
        sym_off = str_off + ((len(strings) + 7) & ~7)
        hash_off = sym_off + len(sym_bytes)
        dynamic = b"".join(struct.pack("<qQ", tag, val) for tag, val in [
            (5, str_off), (10, len(strings)), (6, sym_off), (11, 24), (4, hash_off),
            (14, 1), (1, len("libfixture.so") + 2), (0, 0),
        ])
        payload = (dynamic + b"\0" * (str_off - dyn_off - len(dynamic)) + strings
                   + b"\0" * (sym_off - str_off - len(strings)) + sym_bytes + hash_bytes)
        load_len = dyn_off + len(payload)
        header = struct.pack("<16sHHIQQQIHHHHHH", b"\x7fELF\x02\x01\x01" + b"\0" * 9,
                             3, 183, 1, 0, 64, 0, 0, 64, 56, 2, 0, 0, 0)
        program = struct.pack("<IIQQQQQQ", 1, 4, 0, 0, 0, load_len, load_len, 0x4000)
        program += struct.pack("<IIQQQQQQ", 2, 4, dyn_off, dyn_off, dyn_off, len(dynamic), len(dynamic), 8)
        errors = g.elf_violations("libfixture.so", header + program + payload, {"libfixture.so"})
        self.assertTrue(any("EVP_sha256" in e for e in errors), errors)

    def test_apk_siblings_and_zip_16k_alignment(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            apk = root / "fixture.apk"
            write_aligned_apk(apk, [
                ("lib/arm64-v8a/libfixture.so", elf_fixture(needed="libpeer.so")),
                ("lib/arm64-v8a/libpeer.so", elf_fixture(soname="libpeer.so")),
            ])
            count, errors = g.check_elf(root, apk)
            self.assertEqual(2, count)
            self.assertEqual([], errors)
            # Cross-ABI sibling must fail DT_NEEDED.
            write_aligned_apk(apk, [
                ("lib/arm64-v8a/libfixture.so", elf_fixture(needed="libpeer.so")),
                ("lib/x86_64/libpeer.so", elf_fixture(soname="libpeer.so")),
            ])
            count, errors = g.check_elf(root, apk)
            self.assertEqual(2, count)
            self.assertTrue(any("DT_NEEDED" in error for error in errors), errors)
            # Compressed .so in APK must fail ZIP_STORED check.
            write_aligned_apk(
                apk,
                [("lib/arm64-v8a/libfixture.so", elf_fixture())],
                align=0,
                compress_type=zipfile.ZIP_DEFLATED,
            )
            _, errors = g.check_elf(root, apk)
            self.assertTrue(any("ZIP_STORED" in error for error in errors), errors)
            # Unaligned stored .so in APK must fail 16 KB offset alignment check.
            write_aligned_apk(
                apk,
                [("lib/arm64-v8a/libfixture.so", elf_fixture())],
                align=0,
                compress_type=zipfile.ZIP_STORED,
            )
            _, errors = g.check_elf(root, apk)
            self.assertTrue(any("offset" in error.lower() or "align" in error.lower() for error in errors), errors)

    def test_aab_elf_16k_soname_and_exports(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            aab = root / "fixture.aab"
            with zipfile.ZipFile(aab, "w", compression=zipfile.ZIP_DEFLATED) as archive:
                archive.writestr("base/lib/arm64-v8a/libfixture.so", elf_fixture(needed="libpeer.so"))
                archive.writestr("base/lib/arm64-v8a/libpeer.so", elf_fixture(soname="libpeer.so"))
            count, errors = g.check_elf(root, None, aab=aab)
            self.assertEqual(2, count)
            self.assertEqual([], errors)

            # 4 KB PT_LOAD alignment inside AAB must fail.
            with zipfile.ZipFile(aab, "w", compression=zipfile.ZIP_DEFLATED) as archive:
                archive.writestr("base/lib/arm64-v8a/libfixture.so", elf_fixture(align=4096))
            _, errors = g.check_elf(root, None, aab=aab)
            self.assertTrue(any("PT_LOAD" in error for error in errors), errors)

            # Forbidden OpenSSL export inside AAB must fail.
            with zipfile.ZipFile(aab, "w", compression=zipfile.ZIP_DEFLATED) as archive:
                archive.writestr(
                    "base/lib/arm64-v8a/libshin_ssh_jni.so",
                    elf_fixture(soname="libshin_ssh_jni.so", dynsyms=[("EVP_sha256", 1, 0, 1)]),
                )
            _, errors = g.check_elf(root, None, aab=aab)
            self.assertTrue(any("EVP_sha256" in error for error in errors), errors)

            # AAB with zero shared libraries must fail closed.
            with zipfile.ZipFile(aab, "w", compression=zipfile.ZIP_DEFLATED) as archive:
                archive.writestr("base/manifest/AndroidManifest.xml", b"<manifest/>")
            count, errors = g.check_elf(root, None, aab=aab)
            self.assertEqual(0, count)
            self.assertTrue(any("no native shared libraries" in error for error in errors), errors)


class L10nTests(unittest.TestCase):
    def test_parity_and_literal(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            for locale in ("values", "values-zh-rCN", "values-zh-rTW", "values-ja",
                           "values-ko", "values-de", "values-fr", "values-es"):
                write(root, f"platform/l10n/src/main/res/{locale}/strings.xml",
                      '<resources><string name="title">Title %1$s %2$d</string></resources>')
            # Reordered positional specifiers are valid.
            write(root, "platform/l10n/src/main/res/values-ko/strings.xml",
                  '<resources><string name="title">%2$d %1$s</string></resources>')
            self.assertEqual([], g.l10n_violations(root))
            write(root, "platform/l10n/src/main/res/values-ja/strings.xml",
                  '<resources><string name="title">Title %1$s</string><string name="extra"></string></resources>')
            write(root, "app/src/main/A.kt",
                  'Text(modifier = Modifier.padding(8.dp), text = "literal")\n'
                  'ShinPrimaryButton("Save", onClick = {})\n'
                  'ShinSwitch("Dark", checked = true, onCheckedChange = {})\n'
                  'Icon(contentDescription = "Close")')
            write(root, "platform/design-compose/src/main/C.kt",
                  'Text("design literal")')
            errors = g.l10n_violations(root)
            for label in ("format", "extra", "empty", "app/src/main/A.kt", "platform/design-compose/src/main/C.kt"):
                self.assertTrue(any(label in e for e in errors), errors)
            # Expect 4 distinct literal violations in A.kt + 1 in C.kt.
            self.assertGreaterEqual(sum("A.kt" in e for e in errors), 4, errors)


class PowerTests(unittest.TestCase):
    def test_registered_and_unregistered(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            ledger = {"schema": "shinphony.android.power-ledger.v1", "rule": "AR15", "entries": []}
            write(root, "app/src/main/A.kt", 'flow.collectAsStateWithLifecycle()\n// Timer()\nval name = "usleep"')
            write(root, "app/src/main/res/xml-v31/custom_provider.xml",
                  '<appwidget-provider xmlns:android="http://schemas.android.com/apk/res/android" android:updatePeriodMillis="0"/>')
            self.assertEqual([], g.power_violations(root, ledger))
            write(root, "app/src/main/A.kt",
                  "Timer()\nwhile (\n active\n) {\n if (ready) { delay(1) }\n}\n"
                  "do { delay(5) } while (active)\n"
                  "flow.collectAsState<Int>()\npowerManager.newWakeLock(1, tag)")
            write(root, "app/src/main/J.java", "Thread.sleep(10);")
            write(root, "native/gl/src/main/code.cpp", "AChoreographer_postFrameCallback64(x, y, z);\nusleep(1);\nsleep(1);")
            write(root, "app/src/main/res/xml-v31/custom_provider.xml",
                  '<appwidget-provider xmlns:android="http://schemas.android.com/apk/res/android" android:updatePeriodMillis="100"/>')
            errors = g.power_violations(root, ledger)
            for marker in ("Timer", "while-delay", "do-while-delay", "collectAsState", "Thread.sleep",
                           "AChoreographer", "usleep", "posix-sleep", "updatePeriodMillis", "WakeLock"):
                self.assertTrue(any(marker in e for e in errors), errors)
            ledger["entries"] = [{"id": "P1", "owner": "test", "file": "native/gl/src/main/code.cpp",
                                  "kind": "usleep", "count": 1, "cadence": "test", "start_stop": "test"}]
            self.assertFalse(any("usleep" in e for e in g.power_violations(root, ledger)))

    def test_all_wakeup_api_patterns(self):
        examples = {
            "Timer": "Timer()",
            "ScheduledExecutorService": "ScheduledExecutorService",
            "postDelayed": "handler.postDelayed(job, 10)",
            "while-delay": "while (active) { delay(10) }",
            "do-while-delay": "do { delay(10) } while (active)",
            "setRepeating": "alarmManager.setRepeating(clock, start, interval, action)",
            "WakeLock": "powerManager.newWakeLock(1, tag)",
            "WifiLock": "wifi.createWifiLock(tag)",
            "MulticastLock": "wifi.createMulticastLock(tag)",
            "PeriodicWorkRequest": "PeriodicWorkRequestBuilder<Worker>(repeat)",
            "ticker": "ticker()",
            "rememberInfiniteTransition": "rememberInfiniteTransition()",
            "ValueAnimator.INFINITE": "ValueAnimator.INFINITE",
            "withFrameNanos": "withFrameNanos { now -> }",
            "withFrameMillis": "withFrameMillis { now -> }",
            "postFrameCallback": "Choreographer.getInstance().postFrameCallback(cb)",
            "postOnAnimation": "view.postOnAnimation(cb)",
            "AChoreographer": "AChoreographer_postFrameCallback64(x, y, z)",
            "Thread.sleep": "Thread.sleep(10)",
            "posix-sleep": "sleep(1)",
            "sleep_for": "std::this_thread::sleep_for(duration)",
            "usleep": "usleep(1)",
            "nanosleep": "nanosleep(request, remaining)",
            "REQUEST_IGNORE_BATTERY_OPTIMIZATIONS": "REQUEST_IGNORE_BATTERY_OPTIMIZATIONS",
        }
        self.assertEqual(set(g.POWER_PATTERNS), set(examples))
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            ledger = {"schema": "shinphony.android.power-ledger.v1", "rule": "AR15", "entries": []}
            for kind, code in examples.items():
                with self.subTest(kind=kind):
                    write(root, "app/src/main/A.kt", code)
                    errors = g.power_violations(root, ledger)
                    self.assertTrue(any(kind in error for error in errors), errors)


class CryptoTests(unittest.TestCase):
    def test_crypto(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            path = write(root, "app/src/main/A.kt", "import javax.crypto.Cipher")
            self.assertEqual([], g.crypto_violations(root))
            path.write_text("EncryptedSharedPreferences\nMasterKeys\nEncryptedFile")
            write(root, "gradle/libs.versions.toml", 'module = "androidx.security:security-crypto"')
            self.assertEqual(4, len(g.crypto_violations(root)))


class ScrubTests(unittest.TestCase):
    def test_secrets_and_clean_text(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            path = write(root, "clean.txt", "SDK 36; example.org; 172.15.0.1; 172.32.0.1")
            self.assertEqual([], g.scrub_violations(root, [path]))
            path.write_text("\n".join([
                "AI" + "za" + "x" * 35,
                ".".join(["192", "168", "1", "1"]),
                ".".join(["10", "1", "2", "3"]),
                ".".join(["172", "16", "0", "1"]),
                ".".join(["172", "31", "255", "1"]),
                ".".join(["100", "64", "0", "1"]),
                "/Volumes" + "/OtherVol/foo",
                "/Users" + "/alice/repo",
                'File("/Vol' + 'umes", "Other")',
                "person" + "@" + "example.org",
            ]))
            secret = write(root, "google-" + "services.json", "{}")
            self.assertEqual(11, len(g.scrub_violations(root, [path, secret])))
            binary = root / "fixture.so"
            binary.write_bytes(b"\xff\x00" + ".".join(["192", "168", "4", "5"]).encode())
            self.assertEqual(1, len(g.scrub_violations(root, [binary])))
            # APK binary string scan must catch host paths inside packaged .so.
            apk = root / "leak.apk"
            with zipfile.ZipFile(apk, "w") as archive:
                archive.writestr("lib/arm64-v8a/libshin_ssh_jni.so", b"\x00" + ("/Volumes" + "/HostVol/x").encode())
            apk_errors = g.scrub_apk_violations(apk)
            self.assertEqual(1, len(apk_errors), apk_errors)
            # AAB binary string scan must catch host paths inside base/lib/.
            aab = root / "leak.aab"
            with zipfile.ZipFile(aab, "w") as archive:
                archive.writestr("base/lib/arm64-v8a/libshin_ssh_jni.so", b"\x00" + ("/Users" + "/alice/x").encode())
            aab_errors = g.scrub_apk_violations(aab)
            self.assertEqual(1, len(aab_errors), aab_errors)


    def test_external_fcm_client_key_is_allowed_only_in_artifacts(self):
        with tempfile.TemporaryDirectory() as tmp:
            directory = Path(tmp)
            root = directory / "project"
            root.mkdir()
            subprocess.run(["git", "init", "-q", str(root)], check=True)
            allowed = "AI" + "za" + "a" * 35
            other = "AI" + "za" + "b" * 35
            config = directory / "firebase.json"
            def client(package_name, *keys):
                return {
                    "client_info": {"android_client_info": {"package_name": package_name}},
                    "api_key": [{"current_key": key} for key in keys],
                }

            shinphony = client("net.potafree.shinphony", allowed, other)
            unrelated = client("example.other", other)
            config.write_text(json.dumps({"client": [shinphony, unrelated]}))
            apk = directory / "release.apk"
            aab = directory / "release.aab"

            def archive(path, entry, payload):
                with zipfile.ZipFile(path, "w") as output:
                    output.writestr(entry, payload.encode())

            def check(*args):
                return subprocess.run(
                    [sys.executable, str(Path(g.__file__)), "60-scrub-secrets", "--dir", str(root),
                     "--apk", str(apk), "--aab", str(aab), *args],
                    capture_output=True, text=True,
                )

            archive(apk, "classes.dex", allowed)
            archive(aab, "base/dex/classes.dex", allowed)
            self.assertNotEqual(check().returncode, 0)
            option = ["--allow-fcm-client-key-from", str(config)]
            result = check(*option)
            self.assertEqual(0, result.returncode, result.stderr)
            config.write_text(json.dumps({"client": [unrelated, shinphony]}))
            result = check(*option)
            self.assertEqual(0, result.returncode, result.stderr)
            for invalid_clients in ([unrelated], [shinphony, shinphony]):
                config.write_text(json.dumps({"client": invalid_clients}))
                self.assertNotEqual(0, check(*option).returncode)
            config.write_text(json.dumps({"client": [shinphony, unrelated]}))

            source = write(root, "Source.kt", allowed)
            result = check(*option)
            self.assertNotEqual(0, result.returncode)
            self.assertIn("Source.kt", result.stderr)
            source.write_text("clean")

            archive(apk, "classes.dex", allowed + "\x00" + other)
            result = check(*option)
            self.assertNotEqual(0, result.returncode)
            self.assertIn("release.apk:classes.dex: API key", result.stderr)
            self.assertNotIn(other, result.stderr)
            archive(apk, "classes.dex", allowed)

            archive(aab, "base/dex/classes.dex", other)
            result = check(*option)
            self.assertNotEqual(0, result.returncode)
            self.assertIn("release.aab:base/dex/classes.dex: API key", result.stderr)
            archive(aab, "base/dex/classes.dex", allowed)

            config.write_text(json.dumps({"apiKey": allowed}))
            self.assertEqual(0, check(*option).returncode)
            properties = directory / "firebase.properties"
            properties.write_text("current_key=" + allowed + "\n")
            self.assertEqual(0, check("--allow-fcm-client-key-from", str(properties)).returncode)
            properties.write_text("current_key=" + allowed + "\napiKey=" + other + "\n")
            self.assertNotEqual(0, check("--allow-fcm-client-key-from", str(properties)).returncode)

            archive(apk, "classes.dex", allowed + "\x00" + ".".join(["192", "168", "40", "2"]))
            result = check(*option)
            self.assertNotEqual(0, result.returncode)
            self.assertIn("private IPv4", result.stderr)
            archive(apk, "classes.dex", allowed)

            for invalid in ("{}", "not valid json", json.dumps({"apiKey": "invalid"})):
                config.write_text(invalid)
                self.assertNotEqual(0, check(*option).returncode)
            self.assertNotEqual(0, check("--allow-fcm-client-key-from", str(directory / "missing.json")).returncode)


TESTS = {
    "10-module-graph": GraphTests,
    "20-elf-16k": ElfTests,
    "30-l10n-coverage": L10nTests,
    "40-power-lint": PowerTests,
    "50-no-deprecated-crypto": CryptoTests,
    "60-scrub-secrets": ScrubTests,
}

if __name__ == "__main__":
    import sys
    suite = unittest.defaultTestLoader.loadTestsFromTestCase(TESTS[sys.argv[1]])
    result = unittest.TextTestRunner(verbosity=2).run(suite)
    sys.exit(not result.wasSuccessful())
