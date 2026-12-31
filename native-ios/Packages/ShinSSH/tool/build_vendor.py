#!/usr/bin/env python3
"""Build the pinned libssh2 + OpenSSL (libcrypto) XCFramework for ShinSSH.

SP-05. Same shape as tool/build_libghostty_vt.py: release tarballs whose
SHA-256 is pinned below, a fixed toolchain (the Xcode in DEVELOPER_DIR), a
fixed work directory, and outputs whose SHA-256 is written to
Vendor/binary-sha256.json. Two runs with the same Xcode give byte-identical
archives (archive dates are zeroed, objects are repacked in sorted order, and
OpenSSL's build-info date comes from SOURCE_DATE_EPOCH).

NR-01: one XCFramework, CLibssh2, whose archive holds both libssh2 and
libcrypto, with its headers and module map under Headers/CLibssh2/. SwiftPM
copies every binary target's Headers/ into one include directory, so a
module map at Headers/module.modulemap collides with GhosttyVT's; clang
finds the nested CLibssh2/module.modulemap by module name instead.

Writes only Vendor/ in this package and the work directory.

  DEVELOPER_DIR="$(xcode-select -p)" \\
  python3 native-ios/Packages/ShinSSH/tool/build_vendor.py

Options: --jobs N, --cache DIR (tarballs), --work DIR (default
/tmp/shinssh-vendor-build; the path is part of OpenSSL's build-info string,
so keep the default when comparing hashes), --verify (rebuild into a scratch
Vendor and compare hashes with the committed binary-sha256.json, writing
nothing in the package).
"""
from __future__ import annotations

import argparse
import hashlib
import json
import os
import plistlib
import shutil
import subprocess
import sys
import tarfile
import urllib.request
from pathlib import Path

PKG = Path(__file__).resolve().parent.parent
VENDOR = PKG / "Vendor"

OPENSSL = {
    "name": "openssl",
    "version": "3.5.10",
    "url": "https://github.com/openssl/openssl/releases/download/openssl-3.5.10/openssl-3.5.10.tar.gz",
    "sha256": "809c73022dfbda5dc7c6c6908cb838d59cbbace61c02f4e6b5cbf0b3c456ca03",
    "license": "Apache-2.0",
    "license_file": "LICENSE.txt",
}
LIBSSH2 = {
    "name": "libssh2",
    "version": "1.11.1",
    "url": "https://github.com/libssh2/libssh2/releases/download/libssh2-1.11.1/libssh2-1.11.1.tar.gz",
    "sha256": "d9ec76cbe34db98eec3539fe2c899d26b0c837cb3eb466a56b0f109cabf658f7",
    "license": "BSD-3-Clause",
    "license_file": "COPYING",
}
# 2026-12-01 00:00:00 UTC, the OpenSSL 3.5.10 release day. Fixed so the
# "built on" string inside libcrypto never changes between runs.
SOURCE_DATE_EPOCH = "1796083200"

IOS_MIN = "17.0"
MACOS_MIN = "14.0"

# (xcframework slice, [(arch, sdk, openssl target, min-version flag, cmake system)])
SLICES = [
    ("ios-arm64", [
        ("arm64", "iphoneos", "ios64-xcrun", f"-mios-version-min={IOS_MIN}", "iOS"),
    ]),
    ("ios-arm64_x86_64-simulator", [
        ("arm64", "iphonesimulator", "iossimulator-arm64-xcrun", f"-mios-simulator-version-min={IOS_MIN}", "iOS"),
        ("x86_64", "iphonesimulator", "iossimulator-x86_64-xcrun", f"-mios-simulator-version-min={IOS_MIN}", "iOS"),
    ]),
    ("macos-arm64_x86_64", [
        ("arm64", "macosx", "darwin64-arm64-cc", f"-mmacosx-version-min={MACOS_MIN}", "Darwin"),
        ("x86_64", "macosx", "darwin64-x86_64-cc", f"-mmacosx-version-min={MACOS_MIN}", "Darwin"),
    ]),
]

OPENSSL_OPTIONS = [
    "no-shared", "no-tests", "no-apps", "no-docs", "no-dso", "no-engine",
    "no-module", "no-ui-console", "no-comp", "no-async", "no-legacy",
]

ARCHIVE = "libCLibssh2.a"

MODULEMAP = """module CLibssh2 {
    header "libssh2.h"
    header "libssh2_sftp.h"
    header "libssh2_publickey.h"
    export *
}
"""


def log(msg: str) -> None:
    print(f"[build_vendor] {msg}", flush=True)


def run(cmd: list[str], cwd: Path | None = None, env: dict | None = None) -> str:
    log("$ " + " ".join(cmd))
    out = subprocess.run(cmd, cwd=cwd, env=env,
                         stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    if out.returncode != 0:
        print(out.stdout[-4000:], flush=True)
        sys.exit(f"command failed ({out.returncode}): {cmd[0]} {cmd[1] if len(cmd) > 1 else ''}")
    return out.stdout


def sha256(path: Path) -> str:
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def base_env() -> dict:
    env = dict(os.environ)
    env["ZERO_AR_DATE"] = "1"
    env["SOURCE_DATE_EPOCH"] = SOURCE_DATE_EPOCH
    env["LC_ALL"] = "C"
    for k in ("CFLAGS", "CPPFLAGS", "LDFLAGS", "CC", "AR", "RANLIB", "MAKEFLAGS", "SDKROOT"):
        env.pop(k, None)
    return env


def fetch(src: dict, cache: Path) -> Path:
    cache.mkdir(parents=True, exist_ok=True)
    tar = cache / Path(src["url"]).name
    if not tar.exists() or sha256(tar) != src["sha256"]:
        log(f"download {src['url']}")
        tmp = tar.with_suffix(".part")
        with urllib.request.urlopen(src["url"], timeout=300) as r, open(tmp, "wb") as f:
            shutil.copyfileobj(r, f)
        tmp.rename(tar)
    got = sha256(tar)
    if got != src["sha256"]:
        sys.exit(f"SHA-256 mismatch for {tar.name}: {got} != pinned {src['sha256']}")
    log(f"verified {tar.name} {got}")
    return tar


def extract(tar: Path, dest: Path) -> Path:
    if dest.exists():
        shutil.rmtree(dest)
    dest.mkdir(parents=True)
    with tarfile.open(tar) as t:
        t.extractall(dest, filter="data")
    (root,) = [p for p in dest.iterdir() if p.is_dir()]
    return root


def repack(archive: Path, out: Path, env: dict, workdir: Path) -> None:
    """Re-create a static archive with sorted members and zero dates."""
    if workdir.exists():
        shutil.rmtree(workdir)
    workdir.mkdir(parents=True)
    run(["ar", "x", str(archive)], cwd=workdir, env=env)
    objs = sorted(p.name for p in workdir.iterdir() if p.suffix == ".o")
    out.parent.mkdir(parents=True, exist_ok=True)
    if out.exists():
        out.unlink()
    run(["xcrun", "libtool", "-static", "-D", "-no_warning_for_no_symbols",
         "-o", str(out)] + objs, cwd=workdir, env=env)


def build_arch(slice_name: str, arch: str, sdk: str, target: str, minflag: str,
               system: str, tars: dict, work: Path, jobs: int) -> tuple[Path, Path, Path]:
    tag = f"{slice_name}-{arch}"
    root = work / tag
    env = base_env()
    prefix_map = f"-ffile-prefix-map={work}=/shinssh-vendor"

    # OpenSSL
    ossl_src = extract(tars["openssl"], root / "openssl-src")
    ossl_prefix = root / "openssl-install"
    cflags = [minflag, "-Os", prefix_map]
    run(["perl", "./Configure", target, *OPENSSL_OPTIONS,
         f"--prefix={ossl_prefix}", f"--openssldir=/shinssh/ssl", "--libdir=lib", *cflags],
        cwd=ossl_src, env=env)
    run(["make", f"-j{jobs}", "build_libs"], cwd=ossl_src, env=env)
    run(["make", "install_dev"], cwd=ossl_src, env=env)

    # libssh2 against that OpenSSL
    ssh_src = extract(tars["libssh2"], root / "libssh2-src")
    ssh_build = root / "libssh2-build"
    ssh_prefix = root / "libssh2-install"
    sdk_path = run(["xcrun", "--sdk", sdk, "--show-sdk-path"], env=env).strip()
    run(["cmake", "-S", str(ssh_src), "-B", str(ssh_build), "-G", "Unix Makefiles",
         f"-DCMAKE_SYSTEM_NAME={system}",
         f"-DCMAKE_OSX_SYSROOT={sdk_path}",
         f"-DCMAKE_OSX_ARCHITECTURES={arch}",
         f"-DCMAKE_C_FLAGS={minflag} {prefix_map}",
         "-DCMAKE_BUILD_TYPE=MinSizeRel",
         f"-DCMAKE_INSTALL_PREFIX={ssh_prefix}",
         "-DBUILD_SHARED_LIBS=OFF", "-DBUILD_STATIC_LIBS=ON",
         "-DBUILD_EXAMPLES=OFF", "-DBUILD_TESTING=OFF",
         "-DENABLE_ZLIB_COMPRESSION=OFF", "-DLIBSSH2_NO_DEPRECATED=OFF",
         "-DCRYPTO_BACKEND=OpenSSL",
         f"-DOPENSSL_ROOT_DIR={ossl_prefix}",
         f"-DOPENSSL_INCLUDE_DIR={ossl_prefix / 'include'}",
         f"-DOPENSSL_CRYPTO_LIBRARY={ossl_prefix / 'lib' / 'libcrypto.a'}",
         f"-DOPENSSL_SSL_LIBRARY={ossl_prefix / 'lib' / 'libssl.a'}",
         "-DOPENSSL_USE_STATIC_LIBS=TRUE",
         "-DCMAKE_FIND_ROOT_PATH_MODE_PACKAGE=ONLY",
         ], env=env)
    run(["cmake", "--build", str(ssh_build), "--parallel", str(jobs)], env=env)
    run(["cmake", "--install", str(ssh_build)], env=env)

    out = root / "out"
    repack(ossl_prefix / "lib" / "libcrypto.a", out / "libcrypto.a", env, root / "x-crypto")
    repack(ssh_prefix / "lib" / "libssh2.a", out / "libssh2.a", env, root / "x-ssh2")
    return out / "libssh2.a", out / "libcrypto.a", ssh_prefix / "include"


def lipo(inputs: list[Path], out: Path, env: dict) -> None:
    out.parent.mkdir(parents=True, exist_ok=True)
    if len(inputs) == 1:
        shutil.copyfile(inputs[0], out)
    else:
        run(["xcrun", "lipo", "-create", *map(str, inputs), "-output", str(out)], env=env)


def merge(inputs: list[Path], out: Path, env: dict) -> None:
    out.parent.mkdir(parents=True, exist_ok=True)
    if out.exists():
        out.unlink()
    run(["xcrun", "libtool", "-static", "-D", "-no_warning_for_no_symbols",
         "-o", str(out), *map(str, inputs)], env=env)


def make_xcframework(name: str, libs: list[tuple[Path, Path | None]], dest: Path, env: dict) -> None:
    xc = dest / f"{name}.xcframework"
    if xc.exists():
        shutil.rmtree(xc)
    cmd = ["xcodebuild", "-create-xcframework"]
    for lib, headers in libs:
        cmd += ["-library", str(lib)]
        if headers is not None:
            cmd += ["-headers", str(headers)]
    cmd += ["-output", str(xc)]
    run(cmd, env=env)
    # xcodebuild lists the slices in no fixed order; sort them so the
    # Info.plist hash is stable.
    info = xc / "Info.plist"
    with open(info, "rb") as f:
        plist = plistlib.load(f)
    plist["AvailableLibraries"].sort(key=lambda lib: lib["LibraryIdentifier"])
    with open(info, "wb") as f:
        plistlib.dump(plist, f, sort_keys=True)


def smoke(vendor: Path, work: Path, env: dict) -> str:
    """Link a macOS binary against both archives; init libssh2, check the backend."""
    d = work / "smoke"
    if d.exists():
        shutil.rmtree(d)
    d.mkdir(parents=True)
    src = d / "smoke.c"
    src.write_text(
        '#include <stdio.h>\n#include <string.h>\n#include "libssh2.h"\n'
        "int main(void){\n"
        "  if (libssh2_init(0) != 0) return 2;\n"
        "  const char *v = libssh2_version(0);\n"
        "  LIBSSH2_SESSION *s = libssh2_session_init();\n"
        "  if (!s) return 3;\n"
        "  int backend = libssh2_crypto_engine();\n"
        "  const char *m = libssh2_session_methods(s, LIBSSH2_METHOD_HOSTKEY);\n"
        '  printf("libssh2 %s backend=%d\\n", v, backend);\n'
        "  libssh2_session_free(s); libssh2_exit();\n"
        "  return (backend == libssh2_openssl && strcmp(v, LIBSSH2_VERSION) == 0) ? 0 : 4;\n"
        "}\n")
    mac = "macos-arm64_x86_64"
    h = vendor / "CLibssh2.xcframework" / mac / "Headers" / "CLibssh2"
    run(["xcrun", "clang", "-arch", "arm64", f"-mmacosx-version-min={MACOS_MIN}", "-I", str(h),
         str(src), str(vendor / "CLibssh2.xcframework" / mac / ARCHIVE),
         "-o", str(d / "smoke")], env=env)
    return run([str(d / "smoke")], env=env).strip()


def write_license(tars: dict, work: Path, vendor: Path) -> None:
    parts = ["Third-party notices for the ShinSSH vendored libraries.\n"]
    for src in (LIBSSH2, OPENSSL):
        d = extract(tars[src["name"]], work / f"lic-{src['name']}")
        text = (d / src["license_file"]).read_text(encoding="utf-8", errors="replace")
        parts.append("=" * 72 + f"\n{src['name']} {src['version']} ({src['license']})\n"
                     + src["url"] + "\n" + "=" * 72 + "\n\n" + text.strip() + "\n")
    (vendor / "LICENSE.txt").write_text("\n".join(parts))


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--jobs", type=int, default=4)
    ap.add_argument("--cache", type=Path, default=Path(os.environ.get("TMPDIR", "/tmp")) / "shinssh-vendor-cache")
    ap.add_argument("--work", type=Path, default=Path("/tmp/shinssh-vendor-build"))
    ap.add_argument("--verify", action="store_true")
    args = ap.parse_args()

    env = base_env()
    xcode = run(["xcodebuild", "-version"], env=env).split("\n")
    tars = {"openssl": fetch(OPENSSL, args.cache), "libssh2": fetch(LIBSSH2, args.cache)}
    work = args.work.resolve()
    if work.exists():
        shutil.rmtree(work)
    work.mkdir(parents=True)

    libs = []
    for slice_name, archs in SLICES:
        ssh_parts, crypto_parts, headers = [], [], None
        for arch, sdk, target, minflag, system in archs:
            s, c, headers = build_arch(slice_name, arch, sdk, target, minflag, system, tars, work, args.jobs)
            ssh_parts.append(s)
            crypto_parts.append(c)
        sd = work / "slices" / slice_name
        lipo(ssh_parts, sd / "libssh2.a", env)
        lipo(crypto_parts, sd / "libcrypto.a", env)
        merge([sd / "libssh2.a", sd / "libcrypto.a"], sd / "lib" / ARCHIVE, env)
        hdr = sd / "Headers"
        mod = hdr / "CLibssh2"
        mod.mkdir(parents=True, exist_ok=True)
        for name in ("libssh2.h", "libssh2_sftp.h", "libssh2_publickey.h"):
            shutil.copyfile(headers / name, mod / name)
        (mod / "module.modulemap").write_text(MODULEMAP)
        libs.append((sd / "lib" / ARCHIVE, hdr))

    out = work / "Vendor" if args.verify else VENDOR
    out.mkdir(parents=True, exist_ok=True)
    for stale in ("CLibssh2.xcframework", "COpenSSLCrypto.xcframework"):
        if (out / stale).exists():
            shutil.rmtree(out / stale)
    make_xcframework("CLibssh2", libs, out, env)

    hashes = {}
    for p in sorted(out.rglob("*")):
        if p.is_file() and p.suffix in (".a", ".h", ".modulemap", ".plist"):
            hashes[str(p.relative_to(out))] = sha256(p)
    smoke_out = smoke(out, work, env)
    log(f"smoke: {smoke_out}")

    if args.verify:
        pinned = json.loads((VENDOR / "binary-sha256.json").read_text())
        bad = [k for k in sorted(set(pinned) | set(hashes)) if pinned.get(k) != hashes.get(k)]
        for k in bad:
            log(f"DIFF {k}: committed={pinned.get(k)} rebuilt={hashes.get(k)}")
        log(f"verify: {len(hashes) - len(bad)}/{len(pinned)} files identical")
        return 1 if bad else 0

    (VENDOR / "binary-sha256.json").write_text(json.dumps(hashes, indent=2, sort_keys=True) + "\n")
    write_license(tars, work, VENDOR)
    manifest = {
        "schema": "shinssh.vendor.v2",
        "sources": [{k: s[k] for k in ("name", "version", "url", "sha256", "license")} for s in (LIBSSH2, OPENSSL)],
        "openssl_options": OPENSSL_OPTIONS,
        "libssh2_cmake": {"CRYPTO_BACKEND": "OpenSSL", "ENABLE_ZLIB_COMPRESSION": "OFF", "BUILD_TYPE": "MinSizeRel"},
        "min_versions": {"ios": IOS_MIN, "macos": MACOS_MIN},
        "slices": {s: [a[0] for a in archs] for s, archs in SLICES},
        "source_date_epoch": SOURCE_DATE_EPOCH,
        "work_dir": str(work),
        "xcode": [l for l in xcode if l],
        "smoke": smoke_out,
    }
    (VENDOR / "manifest.json").write_text(json.dumps(manifest, indent=2) + "\n")
    log("done")
    return 0


if __name__ == "__main__":
    sys.exit(main())
