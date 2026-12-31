#!/usr/bin/env python3
"""Unit tests for the deterministic fresh-history staging exporter (tool/export_oss_staging.py)."""
from __future__ import annotations

import os
import subprocess
import tempfile
import unittest
from pathlib import Path

import export_oss_staging as exporter


def _git(repo: Path, *args: str, env: dict[str, str] | None = None) -> str:
    proc = subprocess.run(
        ["git", "-C", str(repo), *args],
        capture_output=True,
        text=True,
        check=True,
        env=env,
    )
    return proc.stdout.strip()


def _write(root: Path, rel: str, content: str) -> Path:
    path = root / rel
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(content, encoding="utf-8")
    return path


def _make_fake_repos(base: Path) -> tuple[Path, Path, str]:
    env = {
        **os.environ,
        "GIT_AUTHOR_NAME": "Test Author",
        "GIT_AUTHOR_EMAIL": "14276970+chux0519@users.noreply.github.com",
        "GIT_AUTHOR_DATE": "2026-12-30T00:00:00Z",
        "GIT_COMMITTER_NAME": "Test Author",
        "GIT_COMMITTER_EMAIL": "14276970+chux0519@users.noreply.github.com",
        "GIT_COMMITTER_DATE": "2026-12-30T00:00:00Z",
    }

    src = base / "src"
    subprocess.run(["git", "init", "-q", "-b", "main", str(src)], check=True)

    # Populate all allowlisted root files, dirs, and tools.
    for rel in exporter.ALLOWLIST_ROOT_FILES:
        _write(src, rel, f"content of {rel}\n")
    for d in exporter.ALLOWLIST_DIRS:
        _write(src, f"{d}/keep.txt", f"kept in {d}\n")
    _write(src, "native-android/core/models/build.gradle.kts", "// core:models\n")
    _write(src, "native-android/core/models/src/main/kotlin/Model.kt", "data class Model(val id: String)\n")
    _write(src, "native-android/store/play/listings/en-US/full_description.txt", "store listing excluded\n")
    for rel in exporter.ALLOWLIST_TOOL_FILES:
        _write(src, rel, f"# {rel}\n")

    # Add a valid internal relative symlink inside native-ios/.
    target = _write(src, "assets/fonts/Demo.ttf", "font-bytes")
    link = src / "native-ios" / "Demo.ttf"
    os.symlink("../assets/fonts/Demo.ttf", link)
    assert target.is_file()

    # Add private/excluded files that MUST NOT be exported.
    _write(src, "docs/iterations/iter-001/plan.md", "private iteration\n")
    _write(src, "docs/appstore/metadata.json", "{}\n")
    _write(src, "docs/app_review_notes_1.3.5_intro_en.txt", "private review notes\n")
    _write(src, "docs/ops/runbook.md", "private ops\n")
    _write(src, "tool/appstore_submit.py", "private submit\n")
    _write(src, "tool/tf_pipeline/secret.txt", "private tf\n")
    _write(src, "tool/deploy_relay.sh", "private deploy\n")
    _write(src, "AGENTS.md", "internal workflow\n")

    _git(src, "-c", "core.excludesfile=", "add", "-f", "-A", env=env)
    _git(src, "-c", "core.excludesfile=", "commit", "-q", "--no-gpg-sign", "-m", "private history commit 1", env=env)
    _write(src, "README.md", "updated readme\n")
    _git(src, "-c", "core.excludesfile=", "add", "-f", "-A", env=env)
    _git(src, "-c", "core.excludesfile=", "commit", "-q", "--no-gpg-sign", "-m", "private history commit 2", env=env)

    # Create fake read-only hook repo.
    hook = base / "hook"
    subprocess.run(["git", "init", "-q", "-b", "main", str(hook)], check=True)
    _write(
        hook,
        "LICENSE",
        "Apache License 2.0\n   limitations under the License.\n\n   Copyright 2026 Shinphony contributors\n",
    )
    _write(hook, "NOTICE", "Hook NOTICE\n")
    _write(hook, "TRADEMARKS.md", "Hook TRADEMARKS\n")
    _write(hook, "GOVERNANCE.md", "Hook GOVERNANCE\n")
    _write(hook, ".github/workflows/ci.yml", "name: nested-ci\n")
    _write(
        hook,
        "app/lib/src/views/about_view.dart",
        "const src = 'github.com/potafree/shinphony-hook';\n",
    )
    _write(
        hook,
        "site/wrangler.jsonc",
        '{"vars": {"SOURCE_URL": "https://github.com/potafree/shinphony-hook"}}\n',
    )
    _write(
        hook,
        "site/src/hook-page.mjs",
        "const cmd = `<pre><code>tool/verify_reproducible.sh ${escapeHtml(String(sequence))}</code></pre>`;\n"
        "const note = 'See <code>docs/verify.md</code> in the source for details';\n",
    )
    _write(
        hook,
        "docs/verify.md",
        "From a checkout of this repository, with the Go version pinned in `go.mod`:\n\n"
        "```sh\ntool/verify_reproducible.sh <sequence>\n```\n",
    )
    _write(
        hook,
        "docs/releases.md",
        "1. **A green commit on `main`.** Every commit on `main` gets a complete CI run\n"
        "   (`.github/workflows/ci.yml`): the scrub gate, `go vet`, the short test suite\n"
        "   with the race detector, the generated scenario corpora, the six release\n"
        "   builds and the Hook App checks. A release is cut only from a commit whose run\n"
        "   passed.\n",
    )
    _write(
        hook,
        "README.md",
        "CI (`.github/workflows/ci.yml`) runs the scrub gate, `go vet`, the short test\n"
        "suite with the race detector and the six release builds on every push and pull\n"
        "request; the slow generated corpora run on `main`. The tests that replay events\n",
    )
    _git(hook, "add", "-A", env=env)
    _git(hook, "commit", "-q", "--no-gpg-sign", "-m", "hook commit", env=env)
    hook_sha = _git(hook, "rev-parse", "HEAD")

    return src, hook, hook_sha


class ExportOssStagingTests(unittest.TestCase):
    def test_default_deny_export_single_commit_rewrites_and_no_remotes(self):
        with tempfile.TemporaryDirectory() as td:
            base = Path(td)
            src, hook, hook_sha = _make_fake_repos(base)
            out = base / "staging"

            info = exporter.export_staging(
                source_repo=src,
                source_ref="HEAD",
                hook_repo=hook,
                hook_ref=hook_sha,
                output_dir=out,
                author_name="Example Maintainer",
                author_email="14276970+chux0519@users.noreply.github.com",
            )

            self.assertEqual(info["commit_count"], 1)
            self.assertEqual(info["symlinks_verified"], 1)
            self.assertEqual(_git(out, "rev-list", "--count", "HEAD"), "1")
            self.assertEqual(_git(out, "remote", "-v"), "")
            self.assertEqual(
                _git(out, "log", "-1", "--format=%an|%ae|%cn|%ce"),
                "Example Maintainer|14276970+chux0519@users.noreply.github.com|"
                "Example Maintainer|14276970+chux0519@users.noreply.github.com",
            )

            tracked = set(_git(out, "ls-files").splitlines())
            # Public files present
            self.assertIn("LICENSE", tracked)
            for community_file in (
                "CODE_OF_CONDUCT.md",
                "CHANGELOG.md",
                ".editorconfig",
                ".github/FUNDING.yml",
                ".github/ISSUE_TEMPLATE/bug_report.yml",
                ".github/ISSUE_TEMPLATE/feature_request.yml",
                ".github/ISSUE_TEMPLATE/config.yml",
                ".github/PULL_REQUEST_TEMPLATE.md",
            ):
                self.assertIn(community_file, tracked)
            self.assertIn("hook/LICENSE", tracked)
            self.assertIn("hook/NOTICE", tracked)
            self.assertIn("native-ios/Demo.ttf", tracked)
            self.assertIn("docs/maps/keep.txt", tracked)
            self.assertIn("tool/scrub_public.py", tracked)

            # Private files excluded
            for forbidden in (
                "docs/iterations/iter-001/plan.md",
                "docs/appstore/metadata.json",
                "docs/app_review_notes_1.3.5_intro_en.txt",
                "docs/ops/runbook.md",
                "native-android/store/play/listings/en-US/full_description.txt",
                "tool/appstore_submit.py",
                "tool/tf_pipeline/secret.txt",
                "tool/deploy_relay.sh",
                "AGENTS.md",
                "hook/.github/workflows/ci.yml",
            ):
                self.assertNotIn(forbidden, tracked)
            self.assertIn("native-android/core/models/build.gradle.kts", tracked)
            self.assertIn("tool/build_android_native_deps.py", tracked)
            self.assertIn("tool/build_libghostty_android.py", tracked)

            # Hook URL, doc-path, and LICENSE rewrites applied ONLY in exported copy, NOT in source hook repo.
            self.assertIn(
                "github.com/potafree/shinphony'",
                (out / "hook/app/lib/src/views/about_view.dart").read_text(encoding="utf-8"),
            )
            self.assertIn(
                '"https://github.com/potafree/shinphony"',
                (out / "hook/site/wrangler.jsonc").read_text(encoding="utf-8"),
            )
            self.assertIn(
                "cd hook &amp;&amp; tool/verify_reproducible.sh",
                (out / "hook/site/src/hook-page.mjs").read_text(encoding="utf-8"),
            )
            self.assertIn(
                "<code>hook/docs/verify.md</code>",
                (out / "hook/site/src/hook-page.mjs").read_text(encoding="utf-8"),
            )
            self.assertIn(
                "cd hook && tool/verify_reproducible.sh <sequence>",
                (out / "hook/docs/verify.md").read_text(encoding="utf-8"),
            )
            hook_lic = (out / "hook/LICENSE").read_text(encoding="utf-8")
            self.assertNotIn("Copyright 2026 Shinphony contributors", hook_lic)
            self.assertTrue(hook_lic.startswith("\n"))
            releases_md = " ".join((out / "hook/docs/releases.md").read_text(encoding="utf-8").split())
            self.assertIn("pushes to `main` and pull requests", releases_md)
            self.assertIn("path-scoped", releases_md)
            self.assertIn("`workflow_dispatch`", releases_md)
            self.assertIn("`run_hook`", releases_md)
            self.assertIn("hook/tool/test_install_bootstrap.py", releases_md)
            self.assertIn("outside the default monorepo CI job", releases_md)
            hook_readme = " ".join((out / "hook/README.md").read_text(encoding="utf-8").split())
            self.assertIn("pushes to `main` and pull requests", hook_readme)
            self.assertIn("path-scoped", hook_readme)
            self.assertIn("`workflow_dispatch`", hook_readme)
            self.assertIn("`run_hook`", hook_readme)
            self.assertIn("hook/site/test/hook-page.test.mjs", hook_readme)
            self.assertIn("outside the default monorepo CI job", hook_readme)
            self.assertNotIn("on every push and pull request", hook_readme)
            self.assertIn(
                "github.com/potafree/shinphony-hook",
                (hook / "app/lib/src/views/about_view.dart").read_text(encoding="utf-8"),
            )
            self.assertEqual(exporter.DEFAULT_AUTHOR_NAME, "Potafree")
            self.assertEqual(exporter._default_author_name(), "Potafree")

    def test_deterministic_head_sha_across_repeated_exports(self):
        with tempfile.TemporaryDirectory() as td:
            base = Path(td)
            src, hook, hook_sha = _make_fake_repos(base)
            out1 = base / "staging1"
            out2 = base / "staging2"

            info1 = exporter.export_staging(
                source_repo=src,
                source_ref="HEAD",
                hook_repo=hook,
                hook_ref=hook_sha,
                output_dir=out1,
                author_name="Example Maintainer",
                author_email="14276970+chux0519@users.noreply.github.com",
            )
            info2 = exporter.export_staging(
                source_repo=src,
                source_ref="HEAD",
                hook_repo=hook,
                hook_ref=hook_sha,
                output_dir=out2,
                author_name="Example Maintainer",
                author_email="14276970+chux0519@users.noreply.github.com",
            )
            self.assertEqual(info1["head"], info2["head"])

    def test_escaping_symlink_is_rejected(self):
        with tempfile.TemporaryDirectory() as td:
            root = Path(td) / "tree"
            root.mkdir()
            os.symlink("../../outside.txt", root / "badlink")
            with self.assertRaises(RuntimeError):
                exporter.verify_symlinks(root)

    def test_refuses_to_overwrite_directory_with_git_remote(self):
        with tempfile.TemporaryDirectory() as td:
            base = Path(td)
            src, hook, hook_sha = _make_fake_repos(base)
            out = base / "protected"
            subprocess.run(["git", "init", "-q", "-b", "main", str(out)], check=True)
            _git(out, "remote", "add", "origin", "https://example.invalid/repo.git")
            with self.assertRaises(RuntimeError):
                exporter.export_staging(
                    source_repo=src,
                    source_ref="HEAD",
                    hook_repo=hook,
                    hook_ref=hook_sha,
                    output_dir=out,
                    author_name="Example Maintainer",
                    author_email="14276970+chux0519@users.noreply.github.com",
                    force=True,
                )

    def test_host_global_gitignore_models_rule_does_not_skip_core_models(self):
        with tempfile.TemporaryDirectory() as td:
            base = Path(td)
            src, hook, hook_sha = _make_fake_repos(base)
            out = base / "staging-global-ignore"

            global_ignore = base / "global_gitignore"
            global_ignore.write_text("models\nmodels/\n", encoding="utf-8")
            global_cfg = base / "gitconfig"
            global_cfg.write_text(f"[core]\n\texcludesfile = {global_ignore}\n", encoding="utf-8")

            prev_cfg = os.environ.get("GIT_CONFIG_GLOBAL")
            os.environ["GIT_CONFIG_GLOBAL"] = str(global_cfg)
            try:
                info = exporter.export_staging(
                    source_repo=src,
                    source_ref="HEAD",
                    hook_repo=hook,
                    hook_ref=hook_sha,
                    output_dir=out,
                    author_name="Example Maintainer",
                    author_email="14276970+chux0519@users.noreply.github.com",
                )
            finally:
                if prev_cfg is None:
                    os.environ.pop("GIT_CONFIG_GLOBAL", None)
                else:
                    os.environ["GIT_CONFIG_GLOBAL"] = prev_cfg

            tracked = set(_git(out, "-c", "core.excludesfile=", "ls-files").splitlines())
            self.assertIn("native-android/core/models/build.gradle.kts", tracked)
            self.assertIn("native-android/core/models/src/main/kotlin/Model.kt", tracked)
            self.assertEqual(info["tracked_files"], len(tracked))
            self.assertEqual(
                _git(out, "-c", "core.excludesfile=", "status", "--porcelain", "--ignored", "-uall"),
                "",
            )


class CiPathScopeTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.base = Path(self.temp.name)
        self.repo = self.base / "repo"
        subprocess.run(["git", "init", "-q", "-b", "main", str(self.repo)], check=True)
        self.env = {
            **os.environ,
            "GIT_AUTHOR_NAME": "Test Author",
            "GIT_AUTHOR_EMAIL": "14276970+chux0519@users.noreply.github.com",
            "GIT_COMMITTER_NAME": "Test Author",
            "GIT_COMMITTER_EMAIL": "14276970+chux0519@users.noreply.github.com",
        }
        self.root = self.commit("README.md")

    def commit(self, path):
        _write(self.repo, path, "fixture\n")
        _git(self.repo, "add", "-A")
        _git(self.repo, "commit", "-qm", path, env=self.env)
        return _git(self.repo, "rev-parse", "HEAD")

    def scope(self, event, base="", head="", inputs=None, repo=None):
        # Execute the actual workflow's shell block without a YAML dependency.
        workflow = Path(__file__).resolve().parent.parent / ".github/workflows/ci.yml"
        lines = workflow.read_text(encoding="utf-8").splitlines()
        start = lines.index("      - name: Select platforms")
        start = lines.index("        run: |", start) + 1
        script_lines = []
        for line in lines[start:]:
            if line.strip() and not line.startswith("          "):
                break
            script_lines.append(line[10:])
        output = self.base / "outputs"
        output.unlink(missing_ok=True)
        env = {
            **self.env,
            "EVENT_NAME": event,
            "BASE_SHA": base,
            "HEAD_SHA": head,
            "RUNNER_TEMP": str(self.base),
            "GITHUB_OUTPUT": str(output),
            "RUN_IOS": "",
            "RUN_ANDROID": "",
            "RUN_HOOK": "",
            **(inputs or {}),
        }
        proc = subprocess.run(
            ["bash", "-c", "\n".join(script_lines)],
            cwd=repo or self.repo, env=env, capture_output=True, text=True,
        )
        self.assertEqual(proc.returncode, 0, proc.stdout + proc.stderr)
        values = dict(line.split("=", 1) for line in output.read_text().splitlines())
        self.assertEqual(set(values), {"ios", "android", "hook"})
        return tuple(values[key] == "true" for key in ("ios", "android", "hook"))

    def test_initial_push_and_manual_dispatch(self):
        self.assertEqual(self.scope("push", "0" * 40, self.root), (True, True, True))
        self.assertEqual(self.scope("push", "", self.root), (True, True, True))
        self.assertEqual(self.scope("push", self.root, self.root), (True, True, True))
        self.assertEqual(self.scope("workflow_dispatch", repo=self.base), (True, True, True))
        self.assertEqual(self.scope("workflow_dispatch", inputs={
            "RUN_IOS": "false", "RUN_ANDROID": "true", "RUN_HOOK": "false",
        }, repo=self.base), (False, True, False))
        self.assertEqual(self.scope("workflow_dispatch", inputs={
            "RUN_IOS": "false", "RUN_ANDROID": "false", "RUN_HOOK": "false",
        }, repo=self.base), (False, False, False))

    def test_path_scopes(self):
        cases = (
            ("docs/maps/guide.md", (False, False, False)),
            ("native-ios/App/View.swift", (True, False, False)),
            ("apple/RemoteScreen/Frame.swift", (True, False, False)),
            ("native-android/app/Build.kt", (False, True, False)),
            ("native/ghostty_vt/file.c", (True, True, False)),
            ("native/rex_snapshot/file.c", (True, True, False)),
            ("native/ssh_android/file.c", (False, True, False)),
            ("native-ios/Packages/ShinMarkdown/Sources/CMermaid/layout.cpp", (True, True, False)),
            ("native-ios/Packages/ShinHcFormat/Sources/CHcMessage/parser.c", (True, True, False)),
            ("assets/fonts/font.ttf", (True, True, False)),
            ("fixtures/fixture.json", (True, True, False)),
            ("tool/check_maps.py", (True, True, False)),
            ("hook/main.go", (False, False, True)),
            (".github/workflows/ci.yml", (True, True, True)),
        )
        for path, expected in cases:
            with self.subTest(path=path):
                _git(self.repo, "reset", "--hard", self.root)
                head = self.commit(path)
                self.assertEqual(self.scope("push", self.root, head), expected)
                self.assertEqual(self.scope("pull_request", self.root, head), expected)

    def test_shallow_multi_commit_and_cross_platform_rename(self):
        first = self.commit("native-ios/App/Source.swift")
        head = self.commit("native-android/app/Source.kt")
        shallow = self.base / "shallow"
        subprocess.run(["git", "clone", "-q", "--depth", "2", self.repo.as_uri(), str(shallow)], check=True)
        self.assertEqual(self.scope("push", self.root, head, repo=shallow), (True, True, False))
        self.assertEqual(self.scope("push", "f" * 40, head, repo=shallow), (True, True, True))
        _git(self.repo, "reset", "--hard", first)
        (self.repo / "native-android" / "app").mkdir(parents=True)
        _git(self.repo, "mv", "native-ios/App/Source.swift", "native-android/app/Source.kt")
        _git(self.repo, "commit", "-qm", "move between platforms", env=self.env)
        renamed = _git(self.repo, "rev-parse", "HEAD")
        self.assertEqual(self.scope("pull_request", first, renamed), (True, True, False))


if __name__ == "__main__":
    unittest.main()
