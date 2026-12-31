"""Contract tests for release artifact verification."""
from pathlib import Path
import subprocess
import re
import os
from unittest.mock import patch
import tempfile
import unittest
import zipfile

TOOL = Path(__file__).with_name("verify_release_artifacts.py")


class ReleaseBuildSigningCheckTest(unittest.TestCase):
    def setUp(self):
        self.directory = tempfile.TemporaryDirectory()
        self.addCleanup(self.directory.cleanup)
        self.apk = Path(self.directory.name) / "release.apk"
        self.aab = Path(self.directory.name) / "release.aab"
        self.signer = Path(self.directory.name) / "apksigner"
        self.signer.write_text("#!/bin/sh\necho 'Signer #1 certificate SHA-256 digest: " + "a" * 64 + "'\n")
        self.signer.chmod(0o700)
        self.profile_zip(self.apk, "assets/dexopt/")
        self.profile_zip(self.aab, "BUNDLE-METADATA/com.android.tools.build.profiles/")

    def profile_zip(self, path, prefix, metadata=b"metadata"):
        with zipfile.ZipFile(path, "w") as archive:
            archive.writestr(prefix + "baseline.prof", b"profile")
            archive.writestr(prefix + "baseline.profm", metadata)

    def verify(self, *args):
        return subprocess.run(
            ["python3", str(TOOL), str(self.apk), str(self.aab), *args],
            capture_output=True, text=True,
        )

    def test_unsigned_aab_rejected(self):
        result = self.verify("--apksigner", str(self.signer), "--jarsigner", "jarsigner")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("unsigned", result.stderr.lower())

    def sign_aab(self):
        keystore = Path(self.directory.name) / "test.p12"
        subprocess.run(
            ["keytool", "-genkeypair", "-alias", "test", "-keyalg", "RSA",
             "-keystore", str(keystore), "-storepass", "testpass",
             "-dname", "CN=Test", "-validity", "1"],
            check=True, capture_output=True,
        )
        subprocess.run(
            ["jarsigner", "-keystore", str(keystore), "-storepass", "testpass", str(self.aab), "test"],
            check=True, capture_output=True,
        )
        cert = subprocess.check_output(
            ["keytool", "-printcert", "-jarfile", str(self.aab)], text=True,
        )
        fingerprint = re.search(r"SHA256:\s*([0-9A-F:]+)", cert).group(1).replace(":", "").lower()
        return keystore, fingerprint

    def test_signed_aab_matches_apk_and_expected_certificate(self):
        keystore, fingerprint = self.sign_aab()
        self.signer.write_text(f"#!/bin/sh\necho 'Signer #1 certificate SHA-256 digest: {fingerprint}'\n")
        args = ("--apksigner", str(self.signer), "--jarsigner", "jarsigner")
        with patch.dict(os.environ, {"SHINPHONY_EXPECTED_UPLOAD_CERT_SHA256": fingerprint.upper()}):
            result = self.verify(*args)
            self.assertEqual(result.returncode, 0, result.stderr)
        with patch.dict(os.environ, {"SHINPHONY_EXPECTED_UPLOAD_CERT_SHA256": "b" * 64}):
            self.assertNotEqual(self.verify(*args).returncode, 0)
        # Jarsigner can report success for signed content even after an unsigned entry is added.
        with zipfile.ZipFile(self.aab, "a") as archive:
            archive.writestr("unsigned-extra", b"not covered by the signature")
        self.assertNotEqual(self.verify(*args).returncode, 0)
        subprocess.run(
            ["jarsigner", "-keystore", str(keystore), "-storepass", "testpass", str(self.aab), "test"],
            check=True, capture_output=True,
        )
        self.signer.write_text("#!/bin/sh\necho 'Signer #1 certificate SHA-256 digest: " + "a" * 64 + "'\n")
        self.assertNotEqual(self.verify(*args).returncode, 0)

    def test_build_tools_37_signer_formats(self):
        _, fingerprint = self.sign_aab()
        colon_fingerprint = ":".join(
            fingerprint[index:index + 2].upper() for index in range(0, len(fingerprint), 2)
        )
        args = ("--apksigner", str(self.signer), "--jarsigner", "jarsigner")
        with patch.dict(os.environ, {"SHINPHONY_EXPECTED_UPLOAD_CERT_SHA256": fingerprint}):
            for output in (
                f"V2 Signer: certificate SHA-256 digest: {fingerprint}",
                f"V2 Signer: certificate SHA-256 digest: {fingerprint}\n"
                f"V3 Signer: certificate SHA-256 digest: {colon_fingerprint}",
                f"Signer #1 certificate SHA-256 digest: {fingerprint}\n"
                f"V3 Signer: certificate SHA-256 digest: {colon_fingerprint}",
            ):
                with self.subTest(output=output):
                    self.signer.write_text(f"#!/bin/sh\ncat <<'EOF'\n{output}\nEOF\n")
                    result = self.verify(*args)
                    self.assertEqual(result.returncode, 0, result.stderr)
            self.signer.write_text(
                f"#!/bin/sh\necho 'V2 Signer: certificate SHA-256 digest: {fingerprint}'\n"
                f"echo 'V3 Signer: certificate SHA-256 digest: {'b' * 64}'\n"
            )
            result = self.verify(*args)
            self.assertNotEqual(result.returncode, 0)
            self.assertIn("exactly one identifiable", result.stderr)

    def test_nonempty_both_profiles_required(self):
        self.assertEqual(self.verify().returncode, 0)
        for artifact, prefix in (
            (self.apk, "assets/dexopt/"),
            (self.aab, "BUNDLE-METADATA/com.android.tools.build.profiles/"),
        ):
            self.profile_zip(artifact, prefix, metadata=b"")
            self.assertNotEqual(self.verify().returncode, 0)
            self.profile_zip(artifact, prefix)
