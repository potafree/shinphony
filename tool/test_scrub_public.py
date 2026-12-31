#!/usr/bin/env python3
"""Unit tests for the 6-layer monorepo scrub gate (tool/scrub_public.py)."""
from __future__ import annotations

import base64
import hashlib
import json
import os
import subprocess
import tempfile
import unittest
from pathlib import Path

import scrub_public


def _write(root: Path, rel: str, content: str | bytes) -> Path:
    path = root / rel
    path.parent.mkdir(parents=True, exist_ok=True)
    if isinstance(content, bytes):
        path.write_bytes(content)
    else:
        path.write_text(content, encoding="utf-8")
    return path


class ScrubPublicTests(unittest.TestCase):
    def test_layer1_denylist_strict_zero_exceptions(self):
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            secret_word = "secret" + "codename"
            p = _write(root, "doc.txt", f"deploy to {secret_word}\n")
            sha = hashlib.sha256(p.read_bytes()).hexdigest()
            deny = scrub_public.Denylist([secret_word])

            # Even if someone tries to pin a denylist exception, it MUST fail closed.
            exc = scrub_public.ExceptionStore([
                {"path": "doc.txt", "sha256": sha, "line": 1, "rule": "denylist", "reason": "illegal"}
            ])
            findings, _, _ = scrub_public.scan(root, deny=deny, exceptions=exc)
            rules = [r for _, _, r, _ in findings]
            self.assertIn("invalid-exception", rules)
            self.assertIn("denylist", rules)
            # Denylist token must NEVER be echoed in findings output.
            for _, _, rule, text in findings:
                if rule == "denylist":
                    self.assertNotIn(secret_word, text)

    def test_layer2_forbidden_files_and_secrets(self):
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            _write(root, "google-" + "services.json", "{}\n")
            _write(root, "GoogleService-" + "Info.plist", "<plist/>\n")
            _write(root, "." + "env", "FOO=bar\n")
            _write(root, "." + "env.local", "FOO=bar\n")
            _write(root, "." + "env.example", "FOO=placeholder\n")
            _write(root, "keys/release." + "p8", "dummy\n")
            _write(root, "keys/app." + "keystore", "dummy\n")
            _write(
                root,
                "src/secrets.txt",
                "\n".join([
                    "key1=" + "AI" + "za" + "A" * 35,
                    "key2=" + "gh" + "p_" + "B" * 24,
                    "key3=" + "AK" + "IA" + "0123456789ABCDEF",
                    "key4=" + "sk" + "-" + "C" * 24,
                    "key5=" + "xo" + "xb-1234567890-abcdef",
                    "key6=" + "ey" + "JhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxMjM0NTY3ODkwIn0.abcdefghijkl",
                    "-----BEGIN " + "OPENSSH PRIVATE KEY-----",
                ]) + "\n",
            )
            findings, _, _ = scrub_public.scan(root)
            by_file = {(p, r) for p, _, r, _ in findings}
            self.assertIn(("google-services.json", "forbidden-file"), by_file)
            self.assertIn(("GoogleService-Info.plist", "forbidden-file"), by_file)
            self.assertIn((".env", "forbidden-file"), by_file)
            self.assertIn((".env.local", "forbidden-file"), by_file)
            self.assertNotIn((".env.example", "forbidden-file"), by_file)
            self.assertIn(("keys/release.p8", "forbidden-file"), by_file)
            self.assertIn(("keys/app.keystore", "forbidden-file"), by_file)
            for expected_rule in (
                "google-api-key",
                "github-token",
                "aws-access-key",
                "openai-key",
                "slack-token",
                "jwt",
                "private-key",
            ):
                self.assertIn(("src/secrets.txt", expected_rule), by_file)

    def test_layer3_personal_paths_and_anchored_false_positives(self):
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            _write(
                root,
                "paths.txt",
                "\n".join([
                    "/Us" + "ers/privateperson/code",
                    "/Vol" + "umes/MyPrivateDisk/repo",
                    "C:\\Us" + "ers\\privateperson\\docs",
                    "/Users/alice/ok",
                    "/home/me/ok",
                    "native-android/feature/home/HomeScreen.kt",
                    "/System/Volumes/VM",
                ]) + "\n",
            )
            findings, _, _ = scrub_public.scan(root)
            lines = [(line, rule) for _, line, rule, _ in findings]
            self.assertEqual(lines, [(1, "personal-path"), (2, "personal-path"), (3, "personal-path")])

    def test_layer4_emails_and_allowed_protocol_tokens(self):
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            _write(
                root,
                "emails.txt",
                "\n".join([
                    "person" + "@" + "gmail.com",
                    "14276970+chux0519@users.noreply.github.com",
                    "noreply@example.org",
                    "alice@example.test",
                    "LaunchImage@2x.png",
                    "posix-rename@openssh.com",
                    "direct-streamlocal@openssh.com",
                    "keepalive@libssh2.org",
                ]) + "\n",
            )
            findings, _, _ = scrub_public.scan(root)
            lines = [(line, rule) for _, line, rule, _ in findings]
            self.assertEqual(lines, [(1, "email")])

    def test_layer5_private_ipv4_and_ipv6_ula(self):
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            _write(
                root,
                "ips.txt",
                "\n".join([
                    "192." + "168.1.42",
                    "10." + "0.0.7",
                    "172." + "16.5.9",
                    "100." + "64.1.2",
                    "169." + "254.1.2",
                    "fc" + "00::1",
                    "fd" + "12:3456:789a::1",
                    "fe" + "80::1",
                    "127.0.0.1",
                    "0.0.0.0",
                    "192.0.2.10",
                    "198.51.100.20",
                    "203.0.113.30",
                    "100.64.0.0/10",
                    "::1",
                    "2001:db8::1",
                ]) + "\n",
            )
            findings, _, _ = scrub_public.scan(root)
            got = [(line, rule) for _, line, rule, _ in findings]
            self.assertEqual(
                got,
                [
                    (1, "private-ip"),
                    (2, "private-ip"),
                    (3, "private-ip"),
                    (4, "private-ip"),
                    (5, "private-ip"),
                    (6, "private-ipv6"),
                    (7, "private-ipv6"),
                    (8, "private-ipv6"),
                ],
            )

    def test_layer6_binary_scan_catches_paths_keys_ips_and_denylist(self):
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            secret_word = "my" + "secretbox"
            _write(
                root,
                "lib/libbad.a",
                b"!<arch>\n\x00\x00/Vol" + b"umes/PrivateVol/src\x00"
                + b"AI" + b"za" + b"9" * 35 + b"\x00"
                + b"192." + b"168.99.9\x00"
                + secret_word.encode("ascii") + b"\x00",
            )
            _write(root, "lib/libclean.so", b"\x7fELF\x02clean binary\x00127.0.0.1\x00")
            deny = scrub_public.Denylist([secret_word])

            findings, _, bin_count = scrub_public.scan(root, deny=deny, scan_binaries=True)
            self.assertEqual(bin_count, 2)
            rules = {r for p, _, r, _ in findings if p == "lib/libbad.a"}
            self.assertEqual(
                rules,
                {"denylist", "binary-personal-path", "binary-google-api-key", "binary-private-ip"},
            )
            self.assertFalse(any(p == "lib/libclean.so" for p, _, _, _ in findings))

    def test_sha256_pinned_exceptions_and_stale_invalidation(self):
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            p = _write(root, "vendor/hdr.h", "/* Copyright Jane <jane" + "@upstream.org> */\n")
            sha = hashlib.sha256(p.read_bytes()).hexdigest()
            exc_path = _write(
                root,
                "tool/scrub_exceptions.json",
                json.dumps({
                    "version": 1,
                    "exceptions": [
                        {"path": "vendor/hdr.h", "sha256": sha, "line": 1, "rule": "email", "reason": "upstream"}
                    ],
                }),
            )
            exc = scrub_public.ExceptionStore.load(exc_path)
            findings, _, _ = scrub_public.scan(root, exceptions=exc)
            self.assertEqual(findings, [])

            # Modifying the file MUST invalidate the SHA-256 exception!
            p.write_text("/* Copyright Jane <jane" + "@upstream.org> edited */\n", encoding="utf-8")
            findings2, _, _ = scrub_public.scan(root, exceptions=exc)
            rules2 = {r for _, _, r, _ in findings2}
            self.assertIn("stale-exception", rules2)
            self.assertIn("email", rules2)

    def test_commits_scan_author_committer_and_message(self):
        with tempfile.TemporaryDirectory() as td:
            repo = Path(td)
            env = {
                **os.environ,
                "GIT_AUTHOR_NAME": "Test User",
                "GIT_AUTHOR_EMAIL": "14276970+chux0519@users.noreply.github.com",
                "GIT_COMMITTER_NAME": "Test User",
                "GIT_COMMITTER_EMAIL": "14276970+chux0519@users.noreply.github.com",
            }
            subprocess.run(["git", "init", "-q", "-b", "main", str(repo)], check=True)
            _write(repo, "README.md", "hello\n")
            subprocess.run(["git", "-C", str(repo), "add", "."], check=True)
            subprocess.run(["git", "-C", str(repo), "commit", "-q", "-m", "clean commit"], check=True, env=env)
            findings, count = scrub_public.scan_commits(repo, "HEAD", scrub_public.Denylist([]))
            self.assertEqual(count, 1)
            self.assertEqual(findings, [])

            # Bad author email fails commit scan
            bad_env = {**env, "GIT_AUTHOR_EMAIL": "real" + "@gmail.com"}
            _write(repo, "README.md", "hello 2\n")
            subprocess.run(["git", "-C", str(repo), "add", "."], check=True)
            subprocess.run(["git", "-C", str(repo), "commit", "-q", "-m", "second"], check=True, env=bad_env)
            findings2, count2 = scrub_public.scan_commits(repo, "HEAD", scrub_public.Denylist([]))
            self.assertEqual(count2, 2)
            self.assertTrue(any(r == "email" for _, _, r, _ in findings2))

    def test_commits_scan_rejects_denylisted_author_and_committer_display_names(self):
        with tempfile.TemporaryDirectory() as td:
            repo = Path(td)
            secret_name = "Private" + "RealName"
            deny = scrub_public.Denylist([secret_name])
            base_env = {
                **os.environ,
                "GIT_AUTHOR_NAME": "Potafree",
                "GIT_AUTHOR_EMAIL": "14276970+chux0519@users.noreply.github.com",
                "GIT_COMMITTER_NAME": "Potafree",
                "GIT_COMMITTER_EMAIL": "14276970+chux0519@users.noreply.github.com",
            }
            subprocess.run(["git", "init", "-q", "-b", "main", str(repo)], check=True)
            _write(repo, "README.md", "clean\n")
            subprocess.run(["git", "-C", str(repo), "add", "."], check=True)
            subprocess.run(["git", "-C", str(repo), "commit", "-q", "-m", "clean"], check=True, env=base_env)
            clean_findings, count = scrub_public.scan_commits(repo, "HEAD", deny)
            self.assertEqual(count, 1)
            self.assertEqual(clean_findings, [])

            # Denylisted author display name (%an) MUST fail Layer 1 denylist even with clean email/message.
            bad_author_env = {**base_env, "GIT_AUTHOR_NAME": secret_name}
            _write(repo, "README.md", "author leak\n")
            subprocess.run(["git", "-C", str(repo), "add", "."], check=True)
            subprocess.run(["git", "-C", str(repo), "commit", "-q", "-m", "clean msg"], check=True, env=bad_author_env)
            author_findings, _ = scrub_public.scan_commits(repo, "HEAD~1..HEAD", deny)
            self.assertTrue(any(r == "denylist" for _, _, r, _ in author_findings))
            for _, _, rule, text in author_findings:
                if rule == "denylist":
                    self.assertNotIn(secret_name, text)

            # Denylisted committer display name (%cn) MUST also fail Layer 1 denylist.
            bad_committer_env = {**base_env, "GIT_COMMITTER_NAME": secret_name}
            _write(repo, "README.md", "committer leak\n")
            subprocess.run(["git", "-C", str(repo), "add", "."], check=True)
            subprocess.run(["git", "-C", str(repo), "commit", "-q", "-m", "clean msg 2"], check=True, env=bad_committer_env)
            committer_findings, _ = scrub_public.scan_commits(repo, "HEAD~1..HEAD", deny)
            self.assertTrue(any(r == "denylist" for _, _, r, _ in committer_findings))

    def test_base64_openssh_key_body_denylist_caught_despite_private_key_exception(self):
        with tempfile.TemporaryDirectory() as td:
            root = Path(td)
            secret_host = "priv" + "hostbox"
            raw_payload = b"openssh-key-v1\x00" + b"alice@" + secret_host.encode("ascii") + b"\x01\x02\x03"
            b64 = base64.b64encode(raw_payload).decode("ascii")
            header = "-----BEGIN " + "OPENSSH PRIVATE KEY-----"
            footer = "-----END " + "OPENSSH PRIVATE KEY-----"
            p = _write(root, "Fixtures.swift", f"{header}\n{b64}\n{footer}\n")
            sha = hashlib.sha256(p.read_bytes()).hexdigest()

            # Pin the private-key header line as an exception.
            exc = scrub_public.ExceptionStore([
                {"path": "Fixtures.swift", "sha256": sha, "line": 1, "rule": "private-key", "reason": "test fixture"}
            ])
            deny = scrub_public.Denylist([secret_host])
            findings, _, _ = scrub_public.scan(root, deny=deny, exceptions=exc)
            rules = [r for _, _, r, _ in findings]
            self.assertNotIn("private-key", rules)
            self.assertIn("denylist", rules)
            for _, _, rule, msg in findings:
                if rule == "denylist":
                    self.assertNotIn(secret_host, msg)

            # A clean synthetic key with RFC-2606 test@example.com comment passes when private-key is pinned.
            clean_payload = b"openssh-key-v1\x00test@example.com\x01\x02\x03"
            clean_b64 = base64.b64encode(clean_payload).decode("ascii")
            p2 = _write(root, "CleanFixtures.swift", f"{header}\n{clean_b64}\n{footer}\n")
            sha2 = hashlib.sha256(p2.read_bytes()).hexdigest()
            exc2 = scrub_public.ExceptionStore([
                {"path": "CleanFixtures.swift", "sha256": sha2, "line": 1, "rule": "private-key", "reason": "clean fixture"}
            ])
            p.unlink()
            findings2, _, _ = scrub_public.scan(root, deny=deny, exceptions=exc2)
            self.assertEqual(findings2, [])


if __name__ == "__main__":
    unittest.main()
