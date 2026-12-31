#!/usr/bin/env python3
"""Deterministic default-deny fresh-history public staging exporter for Shinphony.

Exports ONLY allowlisted public trees from a committed git ref (via `git archive`)
plus the `hook/` subtree from a pinned Hook commit into a fresh single-commit
orphan `main` repository with NO git remotes.

Usage:
  python3 tool/export_oss_staging.py \
    --source-repo . \
    --source-ref HEAD \
    --hook-repo /path/to/hook-prep \
    --hook-ref 62c1060 \
    --output /path/to/shinphony-oss-staging \
    --author-name "..." \
    --author-email "14276970+chux0519@users.noreply.github.com" \
    --force
"""
from __future__ import annotations

import argparse
import io
import os
import re
import shutil
import subprocess
import sys
import tarfile
from pathlib import Path

DEFAULT_AUTHOR_NAME = "Potafree"
DEFAULT_AUTHOR_EMAIL = "14276970+chux0519@users.noreply.github.com"
DEFAULT_COMMIT_MESSAGE = (
    "Initial open-source monorepo export (Shinphony iOS, Android, shared engines, and Hook)"
)

ALLOWLIST_ROOT_FILES = (
    "LICENSE",
    "TRADEMARKS.md",
    "CLA.md",
    "GOVERNANCE.md",
    "NOTICE",
    "SECURITY.md",
    "CONTRIBUTING.md",
    "README.md",
    "DESIGN.md",
    "PRODUCT.md",
    ".gitignore",
    ".github/workflows/ci.yml",
    "CODE_OF_CONDUCT.md",
    "CHANGELOG.md",
    ".editorconfig",
    ".github/FUNDING.yml",
    ".github/ISSUE_TEMPLATE/bug_report.yml",
    ".github/ISSUE_TEMPLATE/feature_request.yml",
    ".github/ISSUE_TEMPLATE/config.yml",
    ".github/PULL_REQUEST_TEMPLATE.md",
    "assets/app-icon.png",
)

ALLOWLIST_DIRS = (
    "native-ios",
    "native-android",
    "apple/RemoteScreen",
    "native/ghostty_vt",
    "native/rex_snapshot",
    "native/ssh_android",
    "native/migration_fixtures",
    "assets/fonts",
    "fixtures",
    "formal",
    "docs/maps",
    "docs/ui-atlas",
)

ALLOWLIST_TOOL_FILES = (
    "tool/check_maps.py",
    "tool/test_check_maps.py",
    "tool/review_lint.py",
    "tool/review_lint_native.py",
    "tool/test_review_lint.py",
    "tool/test_review_lint_native.py",
    "tool/scrub_public.py",
    "tool/test_scrub_public.py",
    "tool/scrub_exceptions.json",
    "tool/export_oss_staging.py",
    "tool/test_export_oss_staging.py",
    "tool/build_libghostty_vt.py",
    "tool/build_android_native_deps.py",
    "tool/build_libghostty_android.py",
    "tool/pe_symbols.py",
    "tool/build_rex_snapshot.py",
    "tool/sync_cmermaid.py",
    "tool/test_sync_cmermaid.py",
    "tool/ui_atlas.py",
    "tool/ui_atlas_host.py",
    "tool/test_ui_atlas.py",
    "tool/test_ui_atlas_host.py",
    "tool/term-bench.v1.schema.json",
    "tool/validate_term_bench.py",
    "tool/remote_screen_bench_table.py",
    "tool/test_remote_screen_bench_table.py",
    "tool/test_delivered_facts.sh",
    "tool/fixtures/pairing_install.sh",
    "tool/trace_to_tla.py",
    "tool/test_trace_to_tla.py",
)

EXCLUDE_EXPORT_PREFIXES = (
    "native-android/store/",
)

EXCLUDE_HOOK_EXPORT_PREFIXES = (
    "hook/.github/workflows/",
)

FORBIDDEN_EXPORT_PATTERNS = (
    re.compile(r"^docs/(?:iterations|appstore|ops|operations|incidents)/"),
    re.compile(r"^docs/(?:app_review_notes_|app_store_whats_new_|competitor_|pricing_)"),
    re.compile(r"^docs/assets/store-"),
    re.compile(r"^native-android/store/"),
    re.compile(r"^hook/\.github/workflows/"),
    re.compile(r"^tool/(?:appstore_|android_play_|testflight_|tf_next\.py|tf_pipeline/|deploy_relay|deploy_website|weaklink_)"),
    re.compile(r"(?:^|/)(?:build|\.build|\.cxx|\.gradle|\.swiftpm|node_modules|__pycache__)/"),
)

HOOK_URL_REWRITES = (
    (
        "hook/app/lib/src/views/about_view.dart",
        "github.com/potafree/shinphony-hook",
        "github.com/potafree/shinphony",
    ),
    (
        "hook/site/wrangler.jsonc",
        "https://github.com/potafree/shinphony-hook",
        "https://github.com/potafree/shinphony",
    ),
    (
        "hook/site/src/hook-page.mjs",
        "`<pre><code>tool/verify_reproducible.sh ${escapeHtml(String(sequence))}</code></pre>`",
        "`<pre><code>cd hook &amp;&amp; tool/verify_reproducible.sh ${escapeHtml(String(sequence))}</code></pre>`",
    ),
    (
        "hook/site/src/hook-page.mjs",
        "See <code>docs/verify.md</code> in the source for details",
        "See <code>hook/docs/verify.md</code> in the source for details",
    ),
    (
        "hook/docs/verify.md",
        "From a checkout of this repository, with the Go version pinned in `go.mod`:",
        "From a checkout of this repository, with the Go version pinned in `hook/go.mod`:",
    ),
    (
        "hook/docs/verify.md",
        "```sh\ntool/verify_reproducible.sh <sequence>\n```",
        "```sh\ncd hook && tool/verify_reproducible.sh <sequence>\n```",
    ),
    (
        "hook/docs/releases.md",
        "1. **A green commit on `main`.** Every commit on `main` gets a complete CI run\n"
        "   (`.github/workflows/ci.yml`): the scrub gate, `go vet`, the short test suite\n"
        "   with the race detector, the generated scenario corpora, the six release\n"
        "   builds and the Hook App checks. A release is cut only from a commit whose run\n"
        "   passed.",
        "1. **A green commit on `main`.** Root `.github/workflows/ci.yml` triggers on\n"
        "   pushes to `main` and pull requests (without canceling `main` runs). The scrub\n"
        "   gate always runs; an initial export verifies all platforms. Otherwise,\n"
        "   path-scoped Hook jobs run when Hook or the CI workflow changes, or when\n"
        "   explicitly selected with `workflow_dispatch` and `run_hook`\n"
        "   (enabled by default). Hook verification covers `go vet`, short race tests,\n"
        "   installer bootstrap tests (`hook/tool/test_install_bootstrap.py`), site web\n"
        "   tests (`hook/site/test/hook-page.test.mjs`), six release cross-builds, and\n"
        "   Linux/Windows screen-host checks. Slow generated scenario corpora\n"
        "   (`HOOK_SLOW_TESTS`) and Hook desktop App (`hook/app/`) builds/packaging run\n"
        "   outside the default monorepo CI job. Cut a release only from a commit whose\n"
        "   guardrails and Hook verification passed; manually dispatch Hook verification\n"
        "   if its jobs were skipped. Maintainers build, sign, and publish official\n"
        "   releases outside GitHub Actions.",
    ),
    (
        "hook/README.md",
        "CI (`.github/workflows/ci.yml`) runs the scrub gate, `go vet`, the short test\n"
        "suite with the race detector and the six release builds on every push and pull\n"
        "request; the slow generated corpora run on `main`. The tests that replay events",
        "Root CI (`.github/workflows/ci.yml`) triggers on pushes to `main` and pull\n"
        "requests (without canceling `main` runs). The scrub gate always runs; an\n"
        "initial export verifies all platforms. Otherwise, path-scoped Hook jobs\n"
        "run when Hook or the workflow changes, and can be\n"
        "selected manually with `workflow_dispatch` and `run_hook` (enabled by default).\n"
        "Hook verification runs `go vet`, short race tests, installer bootstrap tests\n"
        "(`hook/tool/test_install_bootstrap.py`), site web tests\n"
        "(`hook/site/test/hook-page.test.mjs`), six release cross-builds, and\n"
        "Linux/Windows screen-host checks. Slow generated scenario corpora\n"
        "(`HOOK_SLOW_TESTS`) and Hook desktop App (`hook/app/`) builds/packaging run\n"
        "outside the default monorepo CI job. Maintainers build, sign, and publish\n"
        "official releases outside GitHub Actions. The tests that replay events",
    ),
)

HOOK_LICENSE_TRAILING_MARKER = "\n\n   Copyright 2026 Shinphony contributors"


def _run(cmd: list[str], cwd: Path | None = None, env: dict[str, str] | None = None) -> bytes:
    proc = subprocess.run(cmd, cwd=str(cwd) if cwd else None, env=env, capture_output=True)
    if proc.returncode != 0:
        err = proc.stderr.decode("utf-8", errors="replace").strip()
        raise RuntimeError(f"command failed ({proc.returncode}): {' '.join(cmd)}\n{err}")
    return proc.stdout


def _extract_git_archive(
    repo: Path,
    ref: str,
    paths: list[str] | None,
    dest: Path,
    prefix: str = "",
    exclude_prefixes: tuple[str, ...] = (),
) -> int:
    cmd = ["git", "-C", str(repo), "archive", "--format=tar"]
    if prefix:
        cmd.append(f"--prefix={prefix}")
    cmd.append(ref)
    if paths:
        cmd.append("--")
        cmd.extend(paths)
    raw = _run(cmd)
    dest.mkdir(parents=True, exist_ok=True)
    count = 0
    dest_resolved = dest.resolve()
    with tarfile.open(fileobj=io.BytesIO(raw), mode="r:") as tf:
        for member in tf.getmembers():
            if member.name in (".", "./") or member.name.endswith("pax_global_header"):
                continue
            norm_name = member.name.lstrip("./")
            if exclude_prefixes and any(
                norm_name == ex.rstrip("/") or norm_name.startswith(ex) for ex in exclude_prefixes
            ):
                continue
            target = (dest_resolved / member.name).resolve() if not member.issym() else (dest_resolved / member.name)
            if not member.issym() and dest_resolved not in target.parents and target != dest_resolved:
                raise RuntimeError(f"tar entry escapes output root: {member.name}")
            if member.isdir():
                (dest_resolved / member.name).mkdir(parents=True, exist_ok=True)
            elif member.issym():
                link_path = dest_resolved / member.name
                link_path.parent.mkdir(parents=True, exist_ok=True)
                if link_path.exists() or link_path.is_symlink():
                    link_path.unlink()
                os.symlink(member.linkname, link_path)
                count += 1
            elif member.isfile():
                file_path = dest_resolved / member.name
                file_path.parent.mkdir(parents=True, exist_ok=True)
                extracted = tf.extractfile(member)
                if extracted is None:
                    continue
                file_path.write_bytes(extracted.read())
                os.chmod(file_path, member.mode & 0o777)
                count += 1
    return count


def _list_existing_paths(repo: Path, ref: str, candidates: list[str]) -> list[str]:
    out = _run(["git", "-C", str(repo), "ls-tree", "-r", "--name-only", ref]).decode("utf-8")
    present = set(out.splitlines())
    selected: list[str] = []
    missing_required: list[str] = []
    for item in candidates:
        if item in present:
            selected.append(item)
        elif any(p.startswith(item.rstrip("/") + "/") for p in present):
            selected.append(item)
        else:
            missing_required.append(item)
    if missing_required:
        raise RuntimeError(f"allowlisted path(s) missing from {repo}@{ref}: {', '.join(missing_required)}")
    return selected


def verify_symlinks(root: Path) -> int:
    """Verify every symlink under root resolves strictly inside root and exists."""
    root_resolved = root.resolve()
    count = 0
    for dirpath, dirnames, filenames in os.walk(root_resolved):
        dirnames[:] = [d for d in dirnames if d != ".git"]
        for name in list(dirnames) + list(filenames):
            p = Path(dirpath) / name
            if not p.is_symlink():
                continue
            count += 1
            raw_target = os.readlink(p)
            if os.path.isabs(raw_target):
                raise RuntimeError(f"absolute symlink forbidden in export: {p.relative_to(root_resolved)} -> {raw_target}")
            resolved = (p.parent / raw_target).resolve()
            if root_resolved not in resolved.parents and resolved != root_resolved:
                raise RuntimeError(
                    f"symlink escapes export root: {p.relative_to(root_resolved)} -> {raw_target}"
                )
            if not resolved.exists():
                raise RuntimeError(
                    f"dangling symlink in export: {p.relative_to(root_resolved)} -> {raw_target}"
                )
    return count


def verify_export_tree(root: Path, expected_count: int | None = None) -> list[str]:
    """Return list of tracked paths; fail closed if any forbidden path is present or files were skipped."""
    tracked = _run(["git", "-C", str(root), "-c", "core.excludesfile=", "ls-files"]).decode("utf-8").splitlines()
    for rel in tracked:
        for pat in FORBIDDEN_EXPORT_PATTERNS:
            if pat.search(rel):
                raise RuntimeError(f"forbidden path leaked into export: {rel}")
    for req in ALLOWLIST_ROOT_FILES:
        if req not in tracked:
            raise RuntimeError(f"required root file missing from export: {req}")
    if "hook/LICENSE" not in tracked:
        raise RuntimeError("hook/LICENSE missing from export")
    if "native-android/core/models/build.gradle.kts" not in tracked:
        raise RuntimeError("native-android/core/models/build.gradle.kts missing from export (check global gitignore)")
    if expected_count is not None and len(tracked) != expected_count:
        raise RuntimeError(
            f"tracked file count ({len(tracked)}) != extracted file count ({expected_count}); "
            "files may have been silently ignored by gitignore rules"
        )
    status = _run(
        ["git", "-C", str(root), "-c", "core.excludesfile=", "status", "--porcelain", "--ignored", "-uall"]
    ).decode("utf-8").strip()
    if status:
        preview = "\n".join(status.splitlines()[:10])
        raise RuntimeError(f"export working tree is not spotless (untracked/ignored files remain):\n{preview}")
    return tracked


def apply_hook_rewrites(root: Path) -> list[str]:
    rewritten: list[str] = []
    for rel, old, new in HOOK_URL_REWRITES:
        path = root / rel
        if not path.is_file():
            raise RuntimeError(f"expected Hook file for rewrite is missing: {rel}")
        text = path.read_text(encoding="utf-8")
        if old not in text:
            raise RuntimeError(f"expected source text {old!r} not found in {rel}")
        path.write_text(text.replace(old, new), encoding="utf-8")
        if rel not in rewritten:
            rewritten.append(rel)

    # Ensure exported hook/LICENSE is verbatim official ASF Apache-2.0 text
    # (11,358 bytes including the canonical ASF leading newline; Potafree LLC
    # copyright notice lives in hook/NOTICE).
    hook_license = root / "hook" / "LICENSE"
    if hook_license.is_file():
        lic_text = hook_license.read_text(encoding="utf-8")
        updated_lic = lic_text
        if HOOK_LICENSE_TRAILING_MARKER in updated_lic:
            updated_lic = updated_lic.replace(HOOK_LICENSE_TRAILING_MARKER, "").rstrip("\n") + "\n"
        if not updated_lic.startswith("\n"):
            updated_lic = "\n" + updated_lic
        if updated_lic != lic_text:
            hook_license.write_text(updated_lic, encoding="utf-8")
            rewritten.append("hook/LICENSE")
    return rewritten


def export_staging(
    source_repo: Path,
    source_ref: str,
    hook_repo: Path,
    hook_ref: str,
    output_dir: Path,
    author_name: str,
    author_email: str,
    commit_message: str = DEFAULT_COMMIT_MESSAGE,
    force: bool = False,
) -> dict:
    source_repo = source_repo.resolve()
    hook_repo = hook_repo.resolve()
    output_dir = output_dir.resolve()

    if output_dir == source_repo or output_dir == hook_repo:
        raise RuntimeError("output directory must not equal source_repo or hook_repo")

    if output_dir.exists():
        # Safety: refuse to wipe a directory that has a git remote configured.
        if (output_dir / ".git").exists():
            remotes = subprocess.run(
                ["git", "-C", str(output_dir), "remote"], capture_output=True, text=True
            ).stdout.strip()
            if remotes:
                raise RuntimeError(
                    f"refusing to overwrite {output_dir}: git remote(s) configured ({remotes})"
                )
        if not force:
            raise RuntimeError(f"output directory already exists (pass --force to replace): {output_dir}")
        shutil.rmtree(output_dir)

    output_dir.mkdir(parents=True, exist_ok=True)

    # Verify source and hook refs exist before extracting.
    source_sha = _run(["git", "-C", str(source_repo), "rev-parse", "--verify", f"{source_ref}^{{commit}}"]).decode().strip()
    hook_sha = _run(["git", "-C", str(hook_repo), "rev-parse", "--verify", f"{hook_ref}^{{commit}}"]).decode().strip()
    source_date = _run(["git", "-C", str(source_repo), "show", "-s", "--format=%cI", source_sha]).decode().strip()

    allowlist = list(ALLOWLIST_ROOT_FILES) + list(ALLOWLIST_DIRS) + list(ALLOWLIST_TOOL_FILES)
    selected = _list_existing_paths(source_repo, source_sha, allowlist)

    main_extracted = _extract_git_archive(
        source_repo, source_sha, selected, output_dir, exclude_prefixes=EXCLUDE_EXPORT_PREFIXES
    )
    hook_extracted = _extract_git_archive(
        hook_repo,
        hook_sha,
        None,
        output_dir,
        prefix="hook/",
        exclude_prefixes=EXCLUDE_HOOK_EXPORT_PREFIXES,
    )
    total_extracted = main_extracted + hook_extracted
    rewritten = apply_hook_rewrites(output_dir)
    symlinks_verified = verify_symlinks(output_dir)

    # Initialize fresh single-commit orphan `main` repo with NO remotes.
    # Pass `-c core.excludesfile=` and `add -f -A` so host global ~/.gitignore
    # patterns (e.g. `models`) can never silently skip extracted source files.
    _run(["git", "init", "-q", "-b", "main", str(output_dir)])
    _run(["git", "-C", str(output_dir), "-c", "core.excludesfile=", "add", "-f", "-A"])

    commit_env = {
        **os.environ,
        "GIT_AUTHOR_NAME": author_name,
        "GIT_AUTHOR_EMAIL": author_email,
        "GIT_AUTHOR_DATE": source_date,
        "GIT_COMMITTER_NAME": author_name,
        "GIT_COMMITTER_EMAIL": author_email,
        "GIT_COMMITTER_DATE": source_date,
    }
    _run(
        ["git", "-C", str(output_dir), "-c", "core.excludesfile=", "commit", "-q", "--no-gpg-sign", "-m", commit_message],
        env=commit_env,
    )

    # Post-commit safety assertions.
    remotes = _run(["git", "-C", str(output_dir), "remote", "-v"]).decode().strip()
    if remotes:
        raise RuntimeError(f"staging repo must have zero remotes, found: {remotes}")
    commit_count = int(_run(["git", "-C", str(output_dir), "rev-list", "--count", "HEAD"]).decode().strip())
    if commit_count != 1:
        raise RuntimeError(f"expected single-commit orphan history, got {commit_count}")
    tracked = verify_export_tree(output_dir, expected_count=total_extracted)
    head_sha = _run(["git", "-C", str(output_dir), "rev-parse", "HEAD"]).decode().strip()

    return {
        "output": str(output_dir),
        "head": head_sha,
        "commit_count": commit_count,
        "source_commit": source_sha,
        "hook_commit": hook_sha,
        "main_extracted": main_extracted,
        "hook_extracted": hook_extracted,
        "tracked_files": len(tracked),
        "symlinks_verified": symlinks_verified,
        "hook_rewrites": rewritten,
    }


def _default_author_name() -> str:
    return DEFAULT_AUTHOR_NAME


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter
    )
    parser.add_argument(
        "--source-repo",
        type=Path,
        default=Path(__file__).resolve().parent.parent,
        help="source Shinphony git repository (default: current repo)",
    )
    parser.add_argument("--source-ref", default="HEAD", help="committed ref to export (default: HEAD)")
    parser.add_argument(
        "--hook-repo",
        type=Path,
        default=Path(os.environ["SHINPHONY_HOOK_REPO"]) if os.environ.get("SHINPHONY_HOOK_REPO") else None,
        required=not bool(os.environ.get("SHINPHONY_HOOK_REPO")),
        help="read-only Hook git repository to import into hook/",
    )
    parser.add_argument("--hook-ref", default="62c1060", help="Hook commit/ref to archive (default: 62c1060)")
    parser.add_argument(
        "--author-name",
        default=DEFAULT_AUTHOR_NAME,
        help=f"commit author/committer name (default: {DEFAULT_AUTHOR_NAME})",
    )
    parser.add_argument(
        "--author-email",
        default=DEFAULT_AUTHOR_EMAIL,
        help=f"commit author/committer email (default: {DEFAULT_AUTHOR_EMAIL})",
    )
    parser.add_argument("--output", type=Path, required=True, help="local output directory for clean-history staging repo")
    parser.add_argument("--commit-message", default=DEFAULT_COMMIT_MESSAGE)
    parser.add_argument("--force", action="store_true", help="replace existing local output directory if it has no remotes")
    args = parser.parse_args(argv)

    author_name = args.author_name or _default_author_name()
    try:
        info = export_staging(
            source_repo=args.source_repo,
            source_ref=args.source_ref,
            hook_repo=args.hook_repo,
            hook_ref=args.hook_ref,
            output_dir=args.output,
            author_name=author_name,
            author_email=args.author_email,
            commit_message=args.commit_message,
            force=args.force,
        )
    except Exception as exc:
        print(f"export failed: {exc}", file=sys.stderr)
        return 1

    print(
        f"exported {info['tracked_files']} tracked files to {info['output']} "
        f"(HEAD={info['head'][:12]}, commits={info['commit_count']}, "
        f"symlinks={info['symlinks_verified']}, hook={info['hook_commit'][:7]})"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
