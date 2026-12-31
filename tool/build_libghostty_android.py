"""Build the pinned VT sources for Android; never writes Apple outputs.

Uses build_libghostty_vt's release/SHA pins and notices. --inputs may point at
an existing Apple build cache; only verified archives/toolchain are read there.
Android shared libraries are linked with an unversioned DT_SONAME
(`libghostty-vt.so`) and 16 KB PT_LOAD alignment (`-z max-page-size=16384`).
"""
import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import tarfile
import build_libghostty_vt as pin

PAGE_SIZE_16K = 0x4000
EXPECTED_SONAME = 'libghostty-vt.so'
REQUIRED_REX_SYMBOLS = (
    'ghostty_formatter_format',
    'ghostty_formatter_format_alloc',
    'ghostty_formatter_format_buf',
    'ghostty_formatter_free',
    'ghostty_formatter_get',
    'ghostty_formatter_set',
    'ghostty_formatter_terminal_new',
    'ghostty_snapshot_decoder_decode',
    'ghostty_snapshot_decoder_free',
    'ghostty_snapshot_decoder_get',
    'ghostty_snapshot_decoder_get_multi',
    'ghostty_snapshot_decoder_new',
    'ghostty_snapshot_decoder_new_buf',
    'ghostty_snapshot_decoder_next',
    'ghostty_snapshot_decoder_ready',
    'ghostty_snapshot_decoder_set',
    'ghostty_snapshot_encode',
    'ghostty_snapshot_encode_alloc',
    'ghostty_snapshot_encode_buf',
    'ghostty_terminal_continuation_alloc',
    'ghostty_terminal_continuation_buf',
    'ghostty_terminal_continuation_write',
)


def ndk_llvm_readelf(ndk: Path) -> Path:
    prebuilt = ndk / 'toolchains/llvm/prebuilt'
    hosts = sorted(p for p in prebuilt.iterdir() if p.is_dir())
    if not hosts:
        raise RuntimeError(f'no LLVM prebuilt host dir under {prebuilt}')
    readelf = hosts[0] / 'bin/llvm-readelf'
    if not readelf.is_file():
        raise RuntimeError(f'missing llvm-readelf at {readelf}')
    return readelf


def patch_android_unversioned_soname(source: Path) -> None:
    """Emit unversioned libghostty-vt.so (DT_SONAME = libghostty-vt.so) on Android.

    Android Bionic's linker resolves DT_NEEDED by exact SONAME string; a
    versioned SONAME like `libghostty-vt.so.1` causes UnsatisfiedLinkError
    when native CMake targets link against libghostty-vt.so packaged in jniLibs.
    """
    build_file = source / 'src/build/GhosttyLibVt.zig'
    text = build_file.read_text(encoding='utf-8')
    target_block = (
        '    const lib = b.addLibrary(.{\n'
        '        .name = if (kind == .static) "ghostty-vt-static" else "ghostty-vt",\n'
        '        .linkage = linkage,\n'
        '        .root_module = zig.vt_c,\n'
        '        // Zig names the shared library from this version and records it as\n'
        '        // the dylib\'s current version. See SharedVersion.\n'
        '        .version = zig.version,\n'
        '    });'
    )
    replacement = target_block.replace(
        '.version = zig.version,',
        '.version = if (kind == .shared and target.result.abi.isAndroid()) null else zig.version,',
    )
    if text.count(target_block) != 1:
        raise RuntimeError('unexpected GhosttyLibVt.zig layout; cannot patch Android SONAME')
    build_file.write_text(text.replace(target_block, replacement, 1), encoding='utf-8')


def verify_android_so(readelf: Path, so_path: Path) -> None:
    dynamic = pin.output([readelf, '-d', '--wide', so_path])
    headers = pin.output([readelf, '-l', '--wide', so_path])
    symbols = pin.output([readelf, '--dyn-syms', '--wide', so_path])

    sonames = re.findall(r'\(SONAME\)\s+Library soname:\s+\[([^\]]+)\]', dynamic)
    if sonames != [EXPECTED_SONAME]:
        raise RuntimeError(f'{so_path}: expected DT_SONAME {EXPECTED_SONAME}, got {sonames}')

    loads = [
        int(line.split()[-1], 16)
        for line in headers.splitlines()
        if line.strip().startswith('LOAD ')
    ]
    if not loads or any(align < PAGE_SIZE_16K for align in loads):
        raise RuntimeError(f'{so_path}: PT_LOAD alignment below 16KB: {[hex(a) for a in loads]}')

    defined = set()
    for line in symbols.splitlines():
        parts = line.split()
        if len(parts) < 8 or not parts[0].endswith(':') or not parts[0][:-1].isdigit():
            continue
        if parts[6] == 'UND':
            continue
        sym = parts[7].split('@')[0]
        if sym:
            defined.add(sym)

    non_ghostty = sorted(s for s in defined if not s.startswith('ghostty_'))
    if non_ghostty:
        raise RuntimeError(f'{so_path}: unexpected non-ghostty exports: {non_ghostty[:10]}')

    required = set(pin.wrapped_symbols()) | set(REQUIRED_REX_SYMBOLS)
    missing = sorted(required - defined)
    if missing:
        raise RuntimeError(f'{so_path}: missing FFI symbols: {", ".join(missing)}')


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument('--inputs', type=Path, default=pin.ROOT)
    p.add_argument('--ndk', type=Path, required=True)
    p.add_argument('--work', type=Path, default=pin.REPO / 'build/libghostty-android')
    p.add_argument('--api', type=int, default=24)
    p.add_argument('--jobs', type=int, default=4)
    a = p.parse_args()

    root = a.work.resolve()
    if root.exists():
        shutil.rmtree(root)
    root.mkdir(parents=True, exist_ok=True)
    pin.ROOT = root

    for name, (_, digest) in pin.DOWNLOADS.items():
        source = a.inputs / name
        if source.is_file():
            if pin.sha256(source) != digest:
                raise RuntimeError('source archive checksum mismatch: ' + name)
            shutil.copy2(source, root / name)
        else:
            pin.download(name)

    zig_archive_name = f'zig-aarch64-macos-{pin.ZIG_VERSION}.tar.xz'
    cached_zig_archive = a.inputs / zig_archive_name
    cached_zig_bin = a.inputs / f'toolchain/zig-aarch64-macos-{pin.ZIG_VERSION}/zig'
    if cached_zig_archive.is_file():
        if pin.sha256(cached_zig_archive) != pin.ZIG_SHA:
            raise RuntimeError('Zig archive checksum mismatch')
        if cached_zig_bin.is_file():
            with tarfile.open(cached_zig_archive) as packed:
                member = packed.getmember(f'zig-aarch64-macos-{pin.ZIG_VERSION}/zig')
                if hashlib.sha256(packed.extractfile(member).read()).hexdigest() != pin.sha256(cached_zig_bin):
                    raise RuntimeError('extracted Zig executable differs from verified archive')
            zig = cached_zig_bin
        else:
            shutil.copy2(cached_zig_archive, root / zig_archive_name)
            zig = pin.zig_binary()
    else:
        zig = pin.zig_binary()

    if pin.output([zig, 'version']) != pin.ZIG_VERSION:
        raise RuntimeError('Zig version mismatch')

    source = pin.extract(root / f'libghostty-vt-{pin.VT_VERSION}.tar.gz', root / 'src')
    deps = pin.extract(root / f'libghostty-vt-{pin.VT_VERSION}-deps.tar.gz', root / 'deps')
    patch_android_unversioned_soname(source)

    destination = pin.REPO / 'native/ghostty_vt/android'
    destination.mkdir(parents=True, exist_ok=True)
    readelf = ndk_llvm_readelf(a.ndk.resolve())
    env = dict(
        os.environ,
        ANDROID_NDK_HOME=str(a.ndk.resolve()),
        ZIG_GLOBAL_CACHE_DIR=str(root / 'zig-cache'),
    )
    manifest = dict(
        version=pin.VT_VERSION,
        commit=pin.VT_COMMIT,
        zig=pin.ZIG_VERSION,
        zig_archive_sha256=pin.ZIG_SHA,
        api=a.api,
        soname=EXPECTED_SONAME,
        ndk=(a.ndk / 'source.properties').read_text(encoding='utf-8'),
        archives={n: d for n, (_, d) in pin.DOWNLOADS.items()},
        files={},
    )

    headers_installed = False
    for abi, triple in [
        ('arm64-v8a', f'aarch64-linux-android.{a.api}'),
        ('x86_64', f'x86_64-linux-android.{a.api}'),
    ]:
        prefix = root / abi
        pin.run(
            [
                zig,
                'build',
                f'-j{a.jobs}',
                '--prefix',
                prefix,
                '--system',
                deps,
                '-Doptimize=ReleaseFast',
                '-Dstrip=true',
                '-Dtarget=' + triple,
            ],
            cwd=source,
            env=env,
        )
        library = prefix / 'lib/libghostty-vt.so'
        if not library.is_file():
            raise RuntimeError('missing unversioned Android shared library: ' + str(library))
        out = destination / abi / 'libghostty-vt.so'
        out.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(library, out)
        verify_android_so(readelf, out)
        manifest['files'][out.relative_to(pin.REPO).as_posix()] = pin.sha256(out)

        if not headers_installed and (prefix / 'include/ghostty').is_dir():
            headers_dest = destination / 'include/ghostty'
            if headers_dest.exists():
                shutil.rmtree(headers_dest)
            headers_dest.parent.mkdir(parents=True, exist_ok=True)
            shutil.copytree(prefix / 'include/ghostty', headers_dest)
            for hp in sorted(headers_dest.rglob('*.h')):
                manifest['files'][hp.relative_to(pin.REPO).as_posix()] = pin.sha256(hp)
            headers_installed = True

    licenses = destination / 'licenses'
    licenses.mkdir(exist_ok=True)
    license_file = licenses / 'libghostty-vt-LICENSE.txt'
    license_file.write_text(pin.notices(source, deps, zig), encoding='utf-8')
    manifest['files'][license_file.relative_to(pin.REPO).as_posix()] = pin.sha256(license_file)
    (destination / 'manifest.json').write_text(json.dumps(manifest, indent=2) + '\n', encoding='utf-8')


if __name__ == '__main__':
    main()
