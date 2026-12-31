#!/usr/bin/env python3
"""Build pinned Android NDK r28 native dependencies for Shinphony.

Produces:
  1. native/ssh_android/{arm64-v8a,x86_64}/{libcrypto.a,libssh2.a}
     + native/ssh_android/include/libssh2*.h
     + native/ssh_android/licenses/{OpenSSL-LICENSE.txt,libssh2-COPYING}
     + native/ssh_android/manifest.json
     Cross-compiled from pinned OpenSSL 3.5.10 + libssh2 1.11.1 release
     tarballs with -fPIC -fvisibility=hidden (API 30).
  2. native/rex_snapshot/android/{arm64-v8a,x86_64}/librex_snapshot.so
     + native/rex_snapshot/android/manifest.json
     Compiled from native/rex_snapshot/RexSnapshotBridge.c and dynamically
     linked against native/ghostty_vt/android/<abi>/libghostty-vt.so with
     unversioned DT_SONAME (`librex_snapshot.so`) and 16 KB PT_LOAD alignment.

Never edits native-ios/, native-android/, android/, or Apple XCFrameworks.
"""
from __future__ import annotations

import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tarfile
import urllib.request

REPO = Path(__file__).resolve().parents[1]
PINNED_NDK_VERSION = "28.2.13676358"
ANDROID_API = 30
PAGE_SIZE_16K = 0x4000
SOURCE_DATE_EPOCH = "1796083200"

OPENSSL = {
    "name": "openssl",
    "version": "3.5.10",
    "url": "https://github.com/openssl/openssl/releases/download/openssl-3.5.10/openssl-3.5.10.tar.gz",
    "sha256": "809c73022dfbda5dc7c6c6908cb838d59cbbace61c02f4e6b5cbf0b3c456ca03",
    "license": "Apache-2.0",
    "license_file": "LICENSE.txt",
    "dest_license": "OpenSSL-LICENSE.txt",
}

LIBSSH2 = {
    "name": "libssh2",
    "version": "1.11.1",
    "url": "https://github.com/libssh2/libssh2/releases/download/libssh2-1.11.1/libssh2-1.11.1.tar.gz",
    "sha256": "d9ec76cbe34db98eec3539fe2c899d26b0c837cb3eb466a56b0f109cabf658f7",
    "license": "BSD-3-Clause",
    "license_file": "COPYING",
    "dest_license": "libssh2-COPYING",
}

OPENSSL_OPTIONS = [
    "no-shared",
    "no-tests",
    "no-apps",
    "no-docs",
    "no-dso",
    "no-engine",
    "no-module",
    "no-ui-console",
    "no-comp",
    "no-async",
    "no-legacy",
]

ABIS = (
    ("arm64-v8a", "android-arm64", "aarch64-linux-android30-clang"),
    ("x86_64", "android-x86_64", "x86_64-linux-android30-clang"),
)

PUBLIC_NDK_LIBS = frozenset({
    "libaaudio.so",
    "libamidi.so",
    "libandroid.so",
    "libbinder_ndk.so",
    "libc.so",
    "libcamera2ndk.so",
    "libdl.so",
    "libEGL.so",
    "libGLESv1_CM.so",
    "libGLESv2.so",
    "libGLESv3.so",
    "libicui18n.so",
    "libicuuc.so",
    "libjnigraphics.so",
    "liblog.so",
    "libm.so",
    "libmediandk.so",
    "libnativewindow.so",
    "libneuralnetworks.so",
    "libOpenMAXAL.so",
    "libOpenSLES.so",
    "libsync.so",
    "libvulkan.so",
    "libz.so",
})

REX_VERSION_SCRIPT = """{
  global:
    sp_rex_snapshot_vt;
    sp_rex_free;
  local:
    *;
};
"""


def log(msg: str) -> None:
    print(f"[build_android_native_deps] {msg}", flush=True)


def run(cmd: list[str | Path], cwd: Path | None = None, env: dict | None = None) -> str:
    str_cmd = [str(c) for c in cmd]
    log("$ " + " ".join(str_cmd))
    proc = subprocess.run(
        str_cmd,
        cwd=cwd,
        env=env,
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
        text=True,
    )
    if proc.returncode != 0:
        print(proc.stdout[-4000:], flush=True)
        raise RuntimeError(f"command failed ({proc.returncode}): {str_cmd[0]}")
    return proc.stdout


def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def resolve_ndk(explicit: Path | None) -> Path:
    candidates: list[Path] = []
    if explicit is not None:
        candidates.append(explicit)
    for var in ("ANDROID_NDK_HOME", "ANDROID_NDK_ROOT"):
        val = os.environ.get(var)
        if val:
            candidates.append(Path(val))
    for sdk_var in ("ANDROID_HOME", "ANDROID_SDK_ROOT"):
        val = os.environ.get(sdk_var)
        if val:
            candidates.append(Path(val) / "ndk" / PINNED_NDK_VERSION)
    candidates.append(Path.home() / "Library/Android/sdk/ndk" / PINNED_NDK_VERSION)
    for cand in candidates:
        if (cand / "source.properties").is_file():
            return cand.resolve()
    raise RuntimeError(
        f"Android NDK {PINNED_NDK_VERSION} not found; pass --ndk or set ANDROID_NDK_HOME"
    )


def ndk_llvm_bin(ndk: Path) -> Path:
    prebuilt = ndk / "toolchains/llvm/prebuilt"
    hosts = sorted(p for p in prebuilt.iterdir() if p.is_dir())
    if not hosts:
        raise RuntimeError(f"no LLVM prebuilt host directory in {prebuilt}")
    return hosts[0] / "bin"


def base_env(ndk: Path, llvm_bin: Path) -> dict[str, str]:
    env = dict(os.environ)
    env["ANDROID_NDK_ROOT"] = str(ndk)
    env["ANDROID_NDK_HOME"] = str(ndk)
    env["PATH"] = f"{llvm_bin}:{env.get('PATH', '')}"
    env["ZERO_AR_DATE"] = "1"
    env["SOURCE_DATE_EPOCH"] = SOURCE_DATE_EPOCH
    env["LC_ALL"] = "C"
    for k in ("CFLAGS", "CPPFLAGS", "CXXFLAGS", "LDFLAGS", "CC", "CXX", "AR", "RANLIB", "MAKEFLAGS", "SDKROOT"):
        env.pop(k, None)
    return env


def fetch_tarball(src: dict, cache: Path) -> Path:
    cache.mkdir(parents=True, exist_ok=True)
    tar = cache / Path(src["url"]).name
    if not tar.is_file() or sha256_file(tar) != src["sha256"]:
        log(f"download {src['url']}")
        tmp = tar.with_suffix(".part")
        with urllib.request.urlopen(src["url"], timeout=300) as r, tmp.open("wb") as f:
            shutil.copyfileobj(r, f)
        tmp.rename(tar)
    got = sha256_file(tar)
    if got != src["sha256"]:
        raise RuntimeError(f"SHA-256 mismatch for {tar.name}: {got} != pinned {src['sha256']}")
    log(f"verified {tar.name} {got}")
    return tar


def extract_tarball(tar: Path, dest: Path) -> Path:
    if dest.exists():
        shutil.rmtree(dest)
    dest.mkdir(parents=True)
    with tarfile.open(tar) as t:
        t.extractall(dest, filter="data")
    dirs = [p for p in dest.iterdir() if p.is_dir()]
    if len(dirs) != 1:
        raise RuntimeError(f"unexpected archive layout in {tar}")
    return dirs[0]


def verify_elf(readelf: Path, so_path: Path, expected_soname: str, allowed_needed: frozenset[str],
               required_needed: set[str], expected_exports: set[str]) -> None:
    dynamic = run([readelf, "-d", "--wide", so_path])
    headers = run([readelf, "-l", "--wide", so_path])
    dyn_syms = run([readelf, "--dyn-syms", "--wide", so_path])

    sonames = re.findall(r"\(SONAME\)\s+Library soname:\s+\[([^\]]+)\]", dynamic)
    if sonames != [expected_soname]:
        raise RuntimeError(f"{so_path}: expected DT_SONAME {expected_soname}, got {sonames}")

    loads = [
        int(line.split()[-1], 16)
        for line in headers.splitlines()
        if line.strip().startswith("LOAD ")
    ]
    if not loads or any(align < PAGE_SIZE_16K for align in loads):
        raise RuntimeError(f"{so_path}: PT_LOAD alignment below 16KB: {[hex(a) for a in loads]}")

    needed = set(re.findall(r"\(NEEDED\)\s+Shared library:\s+\[([^\]]+)\]", dynamic))
    missing_needed = sorted(required_needed - needed)
    if missing_needed:
        raise RuntimeError(f"{so_path}: missing DT_NEEDED {missing_needed} (have {sorted(needed)})")
    bad_needed = sorted(needed - allowed_needed)
    if bad_needed:
        raise RuntimeError(f"{so_path}: disallowed DT_NEEDED {bad_needed}")

    defined = set()
    for line in dyn_syms.splitlines():
        parts = line.split()
        if len(parts) < 8 or not parts[0].endswith(":") or not parts[0][:-1].isdigit():
            continue
        if parts[6] == "UND":
            continue
        sym = parts[7].split("@")[0]
        if sym:
            defined.add(sym)

    if defined != expected_exports:
        raise RuntimeError(
            f"{so_path}: expected exports {sorted(expected_exports)}, got {sorted(defined)}"
        )


def sanitize_openssl_buildinf(buildinf_path: Path, ossl_target: str) -> None:
    """Strip host paths from OpenSSL's generated crypto/buildinf.h."""
    text = buildinf_path.read_text(encoding="utf-8")
    platform_match = re.search(r'^#define PLATFORM\s+.*$', text, flags=re.M)
    date_match = re.search(r'^#define DATE\s+.*$', text, flags=re.M)
    platform_line = platform_match.group(0) if platform_match else f'#define PLATFORM "platform: {ossl_target}"'
    date_line = date_match.group(0) if date_match else '#define DATE "built on: reproducible"'
    sanitized_flags = (
        f"compiler: clang -fPIC -fvisibility=hidden -Os -D__ANDROID_API__={ANDROID_API}"
    )
    chars = ", ".join(repr(ch) for ch in sanitized_flags) + ", '\\0'"
    clean = (
        "/* Sanitized by tool/build_android_native_deps.py (zero host paths). */\n"
        f"{platform_line}\n"
        f"{date_line}\n"
        "static const char compiler_flags[] = {\n"
        f"    {chars}\n"
        "};\n"
    )
    buildinf_path.write_text(clean, encoding="utf-8")


def build_ssh_android(ndk: Path, llvm_bin: Path, cache: Path, work: Path, jobs: int) -> None:
    tars = {
        "openssl": fetch_tarball(OPENSSL, cache),
        "libssh2": fetch_tarball(LIBSSH2, cache),
    }
    env = base_env(ndk, llvm_bin)
    dest = REPO / "native/ssh_android"
    dest.mkdir(parents=True, exist_ok=True)
    toolchain_cmake = ndk / "build/cmake/android.toolchain.cmake"
    if not toolchain_cmake.is_file():
        raise RuntimeError(f"missing NDK CMake toolchain file: {toolchain_cmake}")

    ssh_work = work / "ssh_android"
    if ssh_work.exists():
        shutil.rmtree(ssh_work)
    ssh_work.mkdir(parents=True)

    prefix_maps = [
        f"-ffile-prefix-map={ssh_work}=/shinssh-android",
        f"-ffile-prefix-map={ndk}=/android-ndk",
    ]
    headers_src: Path | None = None
    files: dict[str, str] = {}

    for abi, ossl_target, _clang_name in ABIS:
        abi_work = ssh_work / abi
        ossl_src = extract_tarball(tars["openssl"], abi_work / "openssl-src")
        ossl_destdir = abi_work / "openssl-stage"
        ossl_prefix = ossl_destdir / "shinssh"

        ossl_env = dict(env)
        ossl_env["AR"] = "llvm-ar"
        ossl_env["RANLIB"] = "llvm-ranlib"
        ossl_env["ARFLAGS"] = "crsD"

        run(
            [
                "perl",
                "./Configure",
                ossl_target,
                f"-D__ANDROID_API__={ANDROID_API}",
                *OPENSSL_OPTIONS,
                "--prefix=/shinssh",
                "--openssldir=/shinssh",
                "--libdir=lib",
                "-fPIC",
                "-fvisibility=hidden",
                "-Os",
                *prefix_maps,
            ],
            cwd=ossl_src,
            env=ossl_env,
        )
        run(["make", "crypto/buildinf.h"], cwd=ossl_src, env=ossl_env)
        sanitize_openssl_buildinf(ossl_src / "crypto/buildinf.h", ossl_target)
        run(["make", f"-j{jobs}", "build_libs"], cwd=ossl_src, env=ossl_env)
        run(["make", "install_dev", f"DESTDIR={ossl_destdir}"], cwd=ossl_src, env=ossl_env)

        ssh_src = extract_tarball(tars["libssh2"], abi_work / "libssh2-src")
        ssh_build = abi_work / "libssh2-build"
        ssh_prefix = abi_work / "libssh2-install"
        cmake_cflags = f"-fPIC -fvisibility=hidden -Os {' '.join(prefix_maps)}"
        run(
            [
                "cmake",
                "-S",
                ssh_src,
                "-B",
                ssh_build,
                "-G",
                "Unix Makefiles",
                f"-DCMAKE_TOOLCHAIN_FILE={toolchain_cmake}",
                "-DCMAKE_SYSTEM_NAME=Android",
                f"-DCMAKE_ANDROID_NDK={ndk}",
                f"-DANDROID_ABI={abi}",
                f"-DANDROID_PLATFORM=android-{ANDROID_API}",
                "-DCMAKE_BUILD_TYPE=MinSizeRel",
                "-DCMAKE_C_VISIBILITY_PRESET=hidden",
                "-DCMAKE_POSITION_INDEPENDENT_CODE=ON",
                f"-DCMAKE_C_FLAGS={cmake_cflags}",
                f"-DCMAKE_INSTALL_PREFIX={ssh_prefix}",
                "-DBUILD_SHARED_LIBS=OFF",
                "-DBUILD_STATIC_LIBS=ON",
                "-DBUILD_TESTING=OFF",
                "-DBUILD_EXAMPLES=OFF",
                "-DENABLE_ZLIB_COMPRESSION=OFF",
                "-DCRYPTO_BACKEND=OpenSSL",
                f"-DCMAKE_FIND_ROOT_PATH={ossl_prefix}",
                f"-DOPENSSL_ROOT_DIR={ossl_prefix}",
                f"-DOPENSSL_INCLUDE_DIR={ossl_prefix / 'include'}",
                f"-DOPENSSL_CRYPTO_LIBRARY={ossl_prefix / 'lib/libcrypto.a'}",
                f"-DOPENSSL_SSL_LIBRARY={ossl_prefix / 'lib/libssl.a'}",
                "-DOPENSSL_USE_STATIC_LIBS=TRUE",
            ],
            env=env,
        )
        run(["cmake", "--build", ssh_build, "--parallel", str(jobs)], env=env)
        run(["cmake", "--install", ssh_build], env=env)

        abi_out = dest / abi
        abi_out.mkdir(parents=True, exist_ok=True)
        for src_a, dst_name in (
            (ossl_prefix / "lib/libcrypto.a", "libcrypto.a"),
            (ssh_prefix / "lib/libssh2.a", "libssh2.a"),
        ):
            if not src_a.is_file():
                raise RuntimeError(f"missing built static archive: {src_a}")
            dst_a = abi_out / dst_name
            shutil.copy2(src_a, dst_a)
            run([llvm_bin / "llvm-strip", "-D", "--strip-debug", dst_a])
            archive_bytes = dst_a.read_bytes()
            for forbidden in (b"/Volumes/", b"/Users/"):
                if forbidden in archive_bytes:
                    raise RuntimeError(f"host path {forbidden!r} leaked into {dst_a}")
            files[dst_a.relative_to(REPO).as_posix()] = sha256_file(dst_a)

        if headers_src is None:
            headers_src = ssh_prefix / "include"

    assert headers_src is not None
    inc_out = dest / "include"
    if inc_out.exists():
        shutil.rmtree(inc_out)
    inc_out.mkdir(parents=True)
    for hdr in ("libssh2.h", "libssh2_sftp.h", "libssh2_publickey.h"):
        dst_h = inc_out / hdr
        shutil.copy2(headers_src / hdr, dst_h)
        files[dst_h.relative_to(REPO).as_posix()] = sha256_file(dst_h)

    lic_out = dest / "licenses"
    if lic_out.exists():
        shutil.rmtree(lic_out)
    lic_out.mkdir(parents=True)
    for src in (OPENSSL, LIBSSH2):
        extracted = extract_tarball(tars[src["name"]], ssh_work / f"lic-{src['name']}")
        dst_lic = lic_out / src["dest_license"]
        shutil.copy2(extracted / src["license_file"], dst_lic)
        files[dst_lic.relative_to(REPO).as_posix()] = sha256_file(dst_lic)

    manifest = {
        "schema": "shinssh.android.v1",
        "api": ANDROID_API,
        "ndk": (ndk / "source.properties").read_text(encoding="utf-8"),
        "source_date_epoch": SOURCE_DATE_EPOCH,
        "sources": [
            {k: src[k] for k in ("name", "version", "url", "sha256", "license")}
            for src in (OPENSSL, LIBSSH2)
        ],
        "openssl_options": OPENSSL_OPTIONS,
        "libssh2_cmake": {
            "ANDROID_PLATFORM": f"android-{ANDROID_API}",
            "BUILD_SHARED_LIBS": "OFF",
            "BUILD_TESTING": "OFF",
            "BUILD_EXAMPLES": "OFF",
            "CRYPTO_BACKEND": "OpenSSL",
            "ENABLE_ZLIB_COMPRESSION": "OFF",
            "CMAKE_C_VISIBILITY_PRESET": "hidden",
            "CMAKE_POSITION_INDEPENDENT_CODE": "ON",
        },
        "files": dict(sorted(files.items())),
    }
    (dest / "manifest.json").write_text(json.dumps(manifest, indent=2) + "\n", encoding="utf-8")
    log(f"wrote {dest / 'manifest.json'} ({len(files)} pinned files)")


def build_rex_snapshot_android(ndk: Path, llvm_bin: Path, work: Path) -> None:
    readelf = llvm_bin / "llvm-readelf"
    strip = llvm_bin / "llvm-strip"
    bridge_c = REPO / "native/rex_snapshot/RexSnapshotBridge.c"
    ghostty_android = REPO / "native/ghostty_vt/android"
    ghostty_include = ghostty_android / "include"
    if not (ghostty_include / "ghostty/vt.h").is_file():
        ghostty_include = REPO / "native/ghostty_vt/windows/include"
    if not (ghostty_include / "ghostty/vt.h").is_file():
        raise RuntimeError("missing ghostty/vt.h headers; run tool/build_libghostty_android.py first")

    rex_work = work / "rex_snapshot_android"
    if rex_work.exists():
        shutil.rmtree(rex_work)
    rex_work.mkdir(parents=True)

    version_map = rex_work / "rex_snapshot.map"
    version_map.write_text(REX_VERSION_SCRIPT, encoding="utf-8")

    dest = REPO / "native/rex_snapshot/android"
    dest.mkdir(parents=True, exist_ok=True)
    files: dict[str, str] = {}
    linked_ghostty: dict[str, str] = {}

    for abi, _ossl_target, clang_name in ABIS:
        clang = llvm_bin / clang_name
        ghostty_so = ghostty_android / abi / "libghostty-vt.so"
        if not ghostty_so.is_file():
            raise RuntimeError(f"missing {ghostty_so}; run tool/build_libghostty_android.py first")

        abi_out = dest / abi
        abi_out.mkdir(parents=True, exist_ok=True)
        out_so = abi_out / "librex_snapshot.so"

        run(
            [
                clang,
                "-shared",
                "-fPIC",
                "-fvisibility=hidden",
                "-O2",
                "-Wall",
                "-Werror",
                f"-I{ghostty_include}",
                bridge_c,
                ghostty_so,
                "-Wl,-soname,librex_snapshot.so",
                "-Wl,-z,max-page-size=16384",
                f"-Wl,--version-script={version_map}",
                "-o",
                out_so,
            ]
        )
        run([strip, "--strip-unneeded", out_so])
        verify_elf(
            readelf=readelf,
            so_path=out_so,
            expected_soname="librex_snapshot.so",
            allowed_needed=PUBLIC_NDK_LIBS | {"libghostty-vt.so"},
            required_needed={"libghostty-vt.so"},
            expected_exports={"sp_rex_snapshot_vt", "sp_rex_free"},
        )
        files[out_so.relative_to(REPO).as_posix()] = sha256_file(out_so)
        linked_ghostty[abi] = sha256_file(ghostty_so)

    manifest = {
        "schema": "rex_snapshot.android.v1",
        "api": ANDROID_API,
        "soname": "librex_snapshot.so",
        "ndk": (ndk / "source.properties").read_text(encoding="utf-8"),
        "bridge_source": bridge_c.relative_to(REPO).as_posix(),
        "bridge_sha256": sha256_file(bridge_c),
        "linked_libghostty_vt_sha256": linked_ghostty,
        "files": dict(sorted(files.items())),
    }
    (dest / "manifest.json").write_text(json.dumps(manifest, indent=2) + "\n", encoding="utf-8")
    log(f"wrote {dest / 'manifest.json'} ({len(files)} pinned files)")


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--ndk", type=Path, default=None, help="Android NDK r28 path")
    ap.add_argument("--jobs", type=int, default=4, help="Parallel build jobs (default 4)")
    ap.add_argument(
        "--cache",
        type=Path,
        default=Path(os.environ.get("TMPDIR", "/tmp")) / "shinssh-vendor-cache",
        help="Tarball cache directory",
    )
    ap.add_argument(
        "--work",
        type=Path,
        default=Path(os.environ.get("TMPDIR", "/tmp")) / "shinphony-android-native-work",
        help="Scratch build directory",
    )
    ap.add_argument("--only", choices=("all", "ssh", "rex"), default="all")
    args = ap.parse_args()

    ndk = resolve_ndk(args.ndk)
    llvm_bin = ndk_llvm_bin(ndk)
    work = args.work.resolve()
    work.mkdir(parents=True, exist_ok=True)

    if args.only in ("all", "ssh"):
        build_ssh_android(ndk, llvm_bin, args.cache.resolve(), work, args.jobs)
    if args.only in ("all", "rex"):
        build_rex_snapshot_android(ndk, llvm_bin, work)
    log("all requested Android native dependencies built and verified")
    return 0


if __name__ == "__main__":
    sys.exit(main())
