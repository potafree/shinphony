"""Build pinned libghostty-vt 1.0.0 and vendor it as an XCFramework pod.

Reads the pinned release tarball, checks it against the pinned SHA-256 (and,
optionally, every file against the pinned commit), builds four targets with a
pinned Zig 0.17.0, and writes the app's pod:

  native/ghostty_vt/GhosttyVT.xcframework
    ios-arm64, ios-arm64-simulator, macos-arm64_x86_64 (universal via lipo),
    ios-arm64_x86_64-maccatalyst (test-only: host UIKit tests, never the app)
  native/ghostty_vt/GhosttyVTAnchors.c    (generated: one reference per wrapped symbol)
  native/ghostty_vt/LICENSE.txt           (upstream and dependency notices)
  native/ghostty_vt/binary-sha256.json    (what this checkout contains)

Intermediates stay in `build/libghostty-vt-native` (git-ignored), as
`tool/build_rex_snapshot.py` does for Rex. Zig is unpacked under `build/`; the
global toolchain and the Flutter SDK are never touched.

Linking: Dart reaches the C API through `dlsym` only, so nothing in the app
references the archive and dead stripping removes it. The pod therefore carries
a C anchor file with one exported entry point and every wrapped symbol's
address, and the podspec forces that single object in with
`-Wl,-u,_sp_ghostty_vt_anchors`. `-force_load` is not used: Rex's archive and
libghostty-vt both define ~612 Zig compiler-rt symbols, and force-loading either
duplicates them.

Requires macOS. Set `SHINPHONY_PROXY` (or `HTTPS_PROXY`) if downloads require an outbound proxy.

--windows runs ON a Windows x64 machine with a given Zig 0.17.0 (`--zig`), never
as a cross-build. It writes `native/ghostty_vt/windows/` (ghostty-vt.dll, its
import library, headers, notices, manifest.json) and the Rex snapshot bridge as
`native/rex_snapshot/windows/ShinphonyRexSnapshot.dll`, which imports Ghostty
from ghostty-vt.dll, so the Windows app also carries one Ghostty copy.
"""
import argparse
import hashlib
import plistlib
import json
import os
from pathlib import Path
import re
import shutil
import struct
import subprocess
import sys
import tarfile

sys.path.insert(0, str(Path(__file__).resolve().parent))
import pe_symbols  # noqa: E402

REPO = Path(__file__).resolve().parents[1]
ROOT = REPO / 'build/libghostty-vt-native'
POD = REPO / 'native/ghostty_vt'
# The archive name has to match the pod: CocoaPods turns the binary name into
# `-l<name>`, and a mismatch leaves the simulator (and any arch it builds) with
# "Library ... not found".
ARCHIVE_NAME = 'libShinphonyGhosttyVT.a'

VT_VERSION = '1.0.0'
VT_COMMIT = '0fa3d577a5614150ff8e2c152de5fb9d5c6d2dec'
VT_TAG = 'vt-' + VT_VERSION
RELEASE = 'https://release.files.ghostty.org/libghostty-vt/' + VT_VERSION

ZIG_VERSION = '0.17.0'
ZIG_URL = 'https://ziglang.org/download/0.17.0/zig-aarch64-macos-0.17.0.tar.xz'
ZIG_SHA = 'b607e9b9234790a008116ae5bdb71c6243b84b9fb42a53a9e70fde41c06c536a'

DOWNLOADS = {
    'libghostty-vt-%s.tar.gz' % VT_VERSION: (
        RELEASE + '/libghostty-vt-%s.tar.gz' % VT_VERSION,
        '4a6ef758be721923e1969e7b81b443dcc92d8dd3fb5a39600c03a8817a753676'),
    'libghostty-vt-%s-deps.tar.gz' % VT_VERSION: (
        RELEASE + '/libghostty-vt-%s-deps.tar.gz' % VT_VERSION,
        '4d5ea5e448e4c7ea8fb55ccbaa8668f2a97d44f438cee831e2b7ecd162d85c29'),
}
# The release's own SHA256SUMS is downloaded unpinned: it is only used to
# cross-check the two digests pinned above, and upstream may re-sign it.
SHA256SUMS_URL = RELEASE + '/SHA256SUMS'
MINISIGN_PUBLIC_KEY = 'RWQlAjJC23149WL2sEpT/l0QKy7hMIFhYdQOFy0Z7z7PbneUgvlsnYcV'

# The app's deployment targets. macOS rises from 10.15 to 13.0 in S1 so the
# library and the app target the same OS version (S0 saw a link warning).
IOS_MIN = '15.0'
MACOS_MIN = '13.0'
CATALYST_MIN = '16.0'

# name -> (zig target triple, Apple SDK, xcframework library identifier, clang triple)
# The anchor object is compiled by clang, which does not read Zig's
# `aarch64-ios.13.0-simulator` spelling: it silently falls back to iOS 7.0 and
# records the wrong platform, which then makes xcodebuild refuse the archive
# ("binaries with multiple platforms"). Clang triples are spelled out here.
TARGETS = {
    'device': ('aarch64-ios.13.0', 'iphoneos', 'ios-arm64', 'arm64-apple-ios%s' % IOS_MIN),
    'sim': ('aarch64-ios.13.0-simulator', 'iphonesimulator', 'ios-arm64_x86_64-simulator',
            'arm64-apple-ios%s-simulator' % IOS_MIN),
    # Intel Macs still run the simulator, and a debug simulator build compiles
    # both architectures, so the slice has to carry both or the link reports
    # "Library ... not found".
    'sim_x64': ('x86_64-ios.13.0-simulator', 'iphonesimulator', 'ios-arm64_x86_64-simulator',
                'x86_64-apple-ios%s-simulator' % IOS_MIN),
    'macos': ('aarch64-macos.13.0', 'macosx', 'macos-arm64_x86_64',
              'arm64-apple-macos%s' % MACOS_MIN),
    'macos_x64': ('x86_64-macos.13.0', 'macosx', 'macos-arm64_x86_64',
                  'x86_64-apple-macos%s' % MACOS_MIN),
    'catalyst': ('aarch64-macos.13.0', 'macosx', 'ios-arm64_x86_64-maccatalyst',
                 'arm64-apple-ios%s-macabi' % CATALYST_MIN),
    'catalyst_x64': ('x86_64-macos.13.0', 'macosx', 'ios-arm64_x86_64-maccatalyst',
                     'x86_64-apple-ios%s-macabi' % CATALYST_MIN),
}

# Zig 0.17.0 has no macabi ABI, so the Catalyst slice is the macOS 13.0 build
# with every member's LC_BUILD_VERSION retagged to Mac Catalyst 16.0 (the
# Catalyst release that matches macOS 13.0). Drop this when the pinned Zig
# accepts `-macabi`.
CATALYST_BASE = {'catalyst': 'macos', 'catalyst_x64': 'macos_x64'}
SLICES = (('device', 'ios-arm64'), ('sim_universal', 'ios-arm64_x86_64-simulator'),
          ('macos_universal', 'macos-arm64_x86_64'),
          ('catalyst_universal', 'ios-arm64_x86_64-maccatalyst'))

PLATFORM_MACOS = 1
PLATFORM_MACCATALYST = 6
LC_BUILD_VERSION = 0x32
LC_VERSION_MIN_COMMANDS = {0x24, 0x25, 0x2f, 0x30}
MH_MAGIC_64 = 0xfeedfacf
FAT_MAGIC = 0xcafebabe
# Zig 0.17.0 gives each generated builtin.zig a per-run cache directory, and
# that path lands in the objects' debug strings.
ZIG_BUILTIN_PATH = re.compile(rb'b/[0-9a-f]{32}/builtin\.zig')
ZIG_BUILTIN_STABLE = b'b/' + b'0' * 32 + b'/builtin.zig'
# Its compiler_rt numbers local labels per run as well.
ZIG_ANON_LABEL = re.compile(rb'l___anon_(\d+)')
LC_SYMTAB = 0x2

ANCHOR_ENTRY = 'sp_ghostty_vt_anchors'

# SwiftPM (native-ios/Packages/GhosttyVT, SP-01) needs a module map to
# import this archive from Swift; the pod does not. The XCFramework ships
# headers only, so the map lives in each slice's Headers/ directory and is
# regenerated here on every rebuild. It links the archive by its pod name.
SWIFTPM_MODULEMAP = '''module GhosttyVT {
    header "ghostty/vt.h"
    export *
    link "ShinphonyGhosttyVT"
}
'''

SMOKE_C = r'''
#include <stdbool.h>
#include <stdio.h>
#include <string.h>
#include <ghostty/vt.h>

/* Provided by GhosttyVTAnchors.c: one address per wrapped symbol. */
const void *sp_ghostty_vt_anchors(void);

#define CHECK(x) do { if (!(x)) { fprintf(stderr, "CHECK failed: %s at line %d\n", #x, __LINE__); return 1; } } while (0)

int main(void) {
  printf("vt headers %s library %s\n", GHOSTTY_VT_VERSION, ghostty_version());
  /* Linking this reference proves every anchored symbol exists in the archive. */
  CHECK(sp_ghostty_vt_anchors() != NULL);
  GhosttyTerminal t = NULL;
  CHECK(ghostty_terminal_new(NULL, &t, 80, 24) == GHOSTTY_SUCCESS);
  CHECK(ghostty_terminal_resize(t, 80, 24, 8, 16) == GHOSTTY_SUCCESS);
  const char *text = "\x1b[1;32mhi\x1b[0m";
  ghostty_terminal_vt_write(t, (const uint8_t *)text, strlen(text));
  GhosttyRenderState st = NULL;
  CHECK(ghostty_render_state_new(NULL, &st) == GHOSTTY_SUCCESS);
  CHECK(ghostty_render_state_update(st, t) == GHOSTTY_SUCCESS);
  GhosttyRenderStateRowIterator rows = NULL;
  CHECK(ghostty_render_state_row_iterator_new(NULL, &rows) == GHOSTTY_SUCCESS);
  CHECK(ghostty_render_state_get(st, GHOSTTY_RENDER_STATE_DATA_ROW_ITERATOR, &rows) == GHOSTTY_SUCCESS);
  int count = 0;
  while (ghostty_render_state_row_iterator_next(rows)) count++;
  CHECK(count == 24);
  ghostty_render_state_row_iterator_free(rows);
  ghostty_render_state_free(st);
  ghostty_terminal_free(t);
  printf("smoke OK: %d rows, anchors resolve\n", count);
  return 0;
}
'''

ANCHORS_TEMPLATE = '''/* Generated by tool/build_libghostty_vt.py -- do not edit.
 *
 * libghostty-vt %(version)s (%(commit)s), %(count)d wrapped symbols.
 *
 * Nothing in the app references these functions at link time: Dart looks them
 * up with dlsym. Taking their addresses here keeps the archive members, and
 * the podspec forces this one object in with
 * `-Wl,-u,_%(entry)s`. Dead stripping stays on.
 */
#include <ghostty/vt.h>

#define SP_ANCHOR(symbol) (const void *)(void (*)(void))(symbol),

__attribute__((used, visibility("default")))
const void *const sp_ghostty_vt_anchor_table[] = {
%(table)s};

__attribute__((used, visibility("default")))
const void *%(entry)s(void) {
  /* Return the table so the array stays reachable from the entry point. */
  return (const void *)sp_ghostty_vt_anchor_table;
}
'''


def _version(text):
    parts = [int(part) for part in text.split('.')] + [0, 0]
    return (parts[0] << 16) | (parts[1] << 8) | parts[2]


def _thin_ranges(data):
    if struct.unpack_from('>I', data, 0)[0] != FAT_MAGIC:
        return [(0, len(data))]
    count = struct.unpack_from('>I', data, 4)[0]
    return [struct.unpack_from('>II', data, 8 + 20 * index + 8) for index in range(count)]


def _archive_members(data, start, size):
    if bytes(data[start:start + 8]) != b'!<arch>\n':
        raise RuntimeError('not a static archive')
    position = start + 8
    end = start + size
    while position < end:
        header = bytes(data[position:position + 60])
        name = header[:16].decode('ascii').strip()
        length = int(header[48:58].decode('ascii').strip())
        body = position + 60
        skip = 0
        if name.startswith('#1/'):
            skip = int(name[3:])
            name = bytes(data[body:body + skip]).rstrip(b'\0').decode('utf-8')
        if not name.startswith('__.SYMDEF'):
            yield name, body + skip, body + length
        position = body + length
        position += position & 1


def _build_versions(data, offset):
    if struct.unpack_from('<I', data, offset)[0] != MH_MAGIC_64:
        raise RuntimeError('archive member is not a 64-bit Mach-O object')
    count = struct.unpack_from('<I', data, offset + 16)[0]
    position = offset + 32
    found = []
    for _ in range(count):
        command, size = struct.unpack_from('<II', data, position)
        if command in LC_VERSION_MIN_COMMANDS:
            raise RuntimeError('object carries LC_VERSION_MIN_*, expected LC_BUILD_VERSION')
        if command == LC_BUILD_VERSION:
            found.append(position)
        position += size
    if len(found) != 1:
        raise RuntimeError('expected one LC_BUILD_VERSION, found %d' % len(found))
    return found[0]


def archive_platforms(path):
    """(member, platform) for every object of a thin or universal archive."""
    data = Path(path).read_bytes()
    result = []
    for start, size in _thin_ranges(data):
        for name, offset, _ in _archive_members(data, start, size):
            command = _build_versions(data, offset)
            result.append((name, struct.unpack_from('<I', data, command + 8)[0]))
    return result


def _load_command(data, kind):
    count = struct.unpack_from('<I', data, 16)[0]
    position = 32
    for _ in range(count):
        command, size = struct.unpack_from('<II', data, position)
        if command == kind:
            return position
        position += size
    return None


def _renumber_anonymous_labels(data):
    """Renumber l___anon_<n> labels 0, 1, ... in numeric order."""
    data = bytearray(data)
    symtab = _load_command(data, LC_SYMTAB)
    if symtab is None:
        return bytes(data)
    symoff, count, stroff, strsize = struct.unpack_from('<IIII', data, symtab + 8)
    if bytes(data[stroff + strsize:]).strip(b'\0\n'):
        raise RuntimeError('object has data after its string table')
    strings = bytes(data[stroff:stroff + strsize])
    names = []
    for index in range(count):
        start = struct.unpack_from('<I', data, symoff + 16 * index)[0]
        names.append(strings[start:strings.index(b'\0', start)])
    numbers = sorted({int(match.group(1)) for match in map(ZIG_ANON_LABEL.fullmatch, names) if match})
    if not numbers:
        return bytes(data)
    renamed = {b'l___anon_%d' % number: b'l___anon_%d' % index for index, number in enumerate(numbers)}
    table = bytearray(b'\0')
    offsets = {b'': 0}
    for index, name in enumerate(names):
        name = renamed.get(name, name)
        if name not in offsets:
            offsets[name] = len(table)
            table += name + b'\0'
        struct.pack_into('<I', data, symoff + 16 * index, offsets[name])
    table += b'\0' * (-len(table) % 8)
    struct.pack_into('<I', data, symtab + 20, len(table))
    return bytes(data[:stroff]) + bytes(table)


def retag_catalyst(path, minimum=CATALYST_MIN):
    """Rebuild a thin macOS archive as a Mac Catalyst archive, byte-stable across Zig runs."""
    path = Path(path)
    data = path.read_bytes()
    if struct.unpack_from('>I', data, 0)[0] == FAT_MAGIC:
        raise RuntimeError('retag thin archives before lipo')
    version = _version(minimum)
    work = path.parent / (path.name + '.members')
    if work.exists():
        shutil.rmtree(work)
    objects = []
    for index, (name, start, end) in enumerate(_archive_members(data, 0, len(data))):
        member = bytearray(data[start:end])
        command = _build_versions(member, 0)
        platform = struct.unpack_from('<I', member, command + 8)[0]
        if platform != PLATFORM_MACOS:
            raise RuntimeError('expected a macOS object, found platform %d' % platform)
        struct.pack_into('<III', member, command + 8, PLATFORM_MACCATALYST, version, version)
        member = ZIG_BUILTIN_PATH.sub(ZIG_BUILTIN_STABLE, _renumber_anonymous_labels(member))
        destination = work / ('%03d' % index) / name
        destination.parent.mkdir(parents=True)
        destination.write_bytes(member)
        objects.append(destination)
    if not objects:
        raise RuntimeError('no objects in ' + str(path))
    path.unlink()
    run(['xcrun', 'libtool', '-static', '-o', path] + objects, env=deterministic_env())
    shutil.rmtree(work)
    return len(objects)


def sha256(path):
    return hashlib.sha256(Path(path).read_bytes()).hexdigest()


def run(args, **kwargs):
    subprocess.run([str(a) for a in args], check=True, **kwargs)


def output(args):
    return subprocess.check_output([str(a) for a in args]).decode().strip()


def curl_env():
    env = dict(os.environ)
    proxy = os.environ.get('SHINPHONY_PROXY', '').strip()
    if proxy:
        env.setdefault('HTTPS_PROXY', proxy)
        env.setdefault('HTTP_PROXY', proxy)
    return env


def download(name):
    url, digest = DOWNLOADS[name]
    destination = ROOT / name
    if not destination.exists() or sha256(destination) != digest:
        run(['curl', '-fL', '--retry', '3', '--max-time', '300', url, '-o', destination], env=curl_env())
    if sha256(destination) != digest:
        raise RuntimeError('checksum mismatch: ' + name)
    return destination


def extract(archive, destination):
    destination.mkdir(parents=True, exist_ok=True)
    with tarfile.open(archive) as source:
        source.extractall(destination, filter='data')
    candidates = sorted(p for p in destination.iterdir() if p.is_dir())
    if len(candidates) != 1:
        raise RuntimeError('unexpected archive layout: ' + str(archive))
    return candidates[0]


def zig_binary():
    target = ROOT / f'toolchain/zig-aarch64-macos-{ZIG_VERSION}'
    binary = target / 'zig'
    if not binary.exists():
        archive = ROOT / f'zig-aarch64-macos-{ZIG_VERSION}.tar.xz'
        if not archive.exists() or sha256(archive) != ZIG_SHA:
            run(['curl', '-fL', '--retry', '3', '--max-time', '300', ZIG_URL, '-o', archive], env=curl_env())
        if sha256(archive) != ZIG_SHA:
            raise RuntimeError('checksum mismatch: Zig %s' % ZIG_VERSION)
        archive.parent.joinpath('toolchain').mkdir(exist_ok=True)
        run(['tar', '-xJf', archive, '-C', ROOT / 'toolchain'])
    if output([binary, 'version']) != ZIG_VERSION:
        raise RuntimeError('pinned Zig %s is required' % ZIG_VERSION)
    return binary


def verify_provenance(source):
    """The release tarball must be the pinned commit's own files, byte for byte."""
    checkout = ROOT / 'checkout'
    if not (checkout / '.git').exists():
        run(['git', 'init', '-q', checkout])
        run(['git', '-C', checkout, 'remote', 'add', 'origin', 'https://github.com/ghostty-org/ghostty.git'])
    run(['git', '-C', checkout, 'config', 'core.autocrlf', 'false'])
    run(['git', '-C', checkout, 'fetch', '-q', '--depth', '1', 'origin', VT_COMMIT])
    actual = output(['git', '-C', checkout, 'rev-parse', 'FETCH_HEAD'])
    if actual != VT_COMMIT:
        raise RuntimeError('Ghostty source pin mismatch: ' + actual)
    run(['git', '-C', checkout, 'checkout', '-q', '--force', VT_COMMIT])
    allowed_extra = {'LIB_VERSION'}
    # Build outputs of an earlier run live in the unpacked tree, not the release.
    ignored_parts = {'.zig-cache', 'zig-out', '.zig-cache-journal'}
    differing = []
    checked = 0
    for path in sorted(p for p in source.rglob('*') if p.is_file()):
        relative = path.relative_to(source)
        if str(relative) in allowed_extra:
            continue
        if ignored_parts & set(relative.parts):
            continue
        pinned = checkout / relative
        if not pinned.exists():
            differing.append(str(relative) + ' (absent from ' + VT_COMMIT[:12] + ')')
            continue
        if sha256(pinned) != sha256(path):
            differing.append(str(relative) + ' (content differs)')
        checked += 1
    if differing:
        raise RuntimeError('release tarball does not match %s:\n  %s'
                           % (VT_COMMIT, '\n  '.join(differing[:10])))
    return checked


def notices(source, deps, zig):
    entries = [(source / 'LICENSE', 'libghostty-vt ' + VT_VERSION + ' (Ghostty, MIT)')]
    third_party = json.loads((source / 'deps/libghostty-vt-third-party.json').read_text(encoding='utf-8'))
    for item in third_party['third_party']:
        if item['use'] != 'linked':
            continue
        if item['kind'] == 'vendored':
            roots = [source / item['path']]
        else:
            roots = [deps / item['hash']]
        found = []
        for root in roots:
            found += sorted(p for p in root.rglob('*')
                            if p.is_file() and 'license' in p.name.lower()
                            and 'third_party' not in p.parts)
        if not found:
            found = sorted(p for p in roots[0].rglob('LICENSE*') if p.is_file())
        for path in found[:4]:
            entries.append((path, '%s %s (%s, %s)' % (item['name'], item['version'],
                                                     item['license'], item['use'])))
    entries.append((zig.parent / 'LICENSE', 'Zig %s runtime and standard library' % ZIG_VERSION))
    return '\n\n'.join('===== %s =====\n%s' % (title, path.read_text(encoding='utf-8', errors='replace'))
                       for path, title in entries)


def deterministic_env():
    return dict(os.environ, ZERO_AR_DATE='1')


def target_library(zig, source, deps, name, built):
    base = CATALYST_BASE.get(name, name)
    if base not in built:
        built[base] = build_target(zig, source, deps, base)
    if name not in CATALYST_BASE:
        return built[base]
    destination = ROOT / ('retag-' + name) / built[base].name
    destination.parent.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(built[base], destination)
    retag_catalyst(destination)
    return destination


def build_target(zig, source, deps, name):
    triple = TARGETS[name][0]
    prefix = ROOT / ('out-' + name)
    if prefix.exists():
        shutil.rmtree(prefix)
    cache = ROOT / ('cache-' + name)
    if cache.exists():
        shutil.rmtree(cache)
    env = dict(os.environ, ZIG_GLOBAL_CACHE_DIR=str(cache))
    run([zig, 'build', '--prefix', prefix, '--system', deps,
         '-Doptimize=ReleaseFast', '-Dstrip=true', '-Dtarget=' + triple],
        cwd=source, env=env)
    library = prefix / 'lib/libghostty-vt.a'
    if not library.exists():
        raise RuntimeError('missing static library for ' + name)
    return library


ANCHORED_SYMBOLS = POD / 'anchored_symbols.txt'


def wrapped_symbols():
    """Every `ghostty_*` symbol anchored in the vendored archive.

    The exact contracted symbol list is committed in
    `native/ghostty_vt/anchored_symbols.txt` (one `ghostty_*` identifier per
    line). Anchoring only this set keeps dead stripping effective while
    preventing release builds from dropping required symbols.
    """
    if not ANCHORED_SYMBOLS.is_file():
        raise RuntimeError('missing anchored symbol list: ' + str(ANCHORED_SYMBOLS))
    symbols = []
    for raw in ANCHORED_SYMBOLS.read_text(encoding='utf-8').splitlines():
        line = raw.split('#', 1)[0].strip()
        if not line:
            continue
        if not re.fullmatch(r'ghostty_[a-z0-9_]+', line):
            raise RuntimeError('invalid ghostty symbol in %s: %r' % (ANCHORED_SYMBOLS, line))
        symbols.append(line)
    if not symbols:
        raise RuntimeError('no anchored symbols found in ' + str(ANCHORED_SYMBOLS))
    return sorted(set(symbols))


def write_anchors(symbols):
    POD.mkdir(parents=True, exist_ok=True)
    table = ''.join('  SP_ANCHOR(%s)\n' % symbol for symbol in symbols)
    path = POD / 'GhosttyVTAnchors.c'
    path.write_text(ANCHORS_TEMPLATE % {
        'version': VT_VERSION, 'commit': VT_COMMIT, 'count': len(symbols),
        'entry': ANCHOR_ENTRY, 'table': table,
    })
    return path


def sdk_path(sdk):
    return Path(output(['xcrun', '--sdk', sdk, '--show-sdk-path']))


def verify_anchors(archive, symbols):
    """Every wrapped symbol must be defined by the archive we ship."""
    defined = set()
    for line in output(['xcrun', 'nm', '-gU', archive]).splitlines():
        parts = line.split()
        if parts and parts[-1].startswith('_'):
            defined.add(parts[-1][1:])
    missing = sorted(symbol for symbol in symbols if symbol not in defined)
    if missing:
        raise RuntimeError('%s is missing anchored symbols: %s'
                           % (archive, ', '.join(missing[:10])))


def anchor_object(name, anchors):
    sdk = TARGETS[name][1]
    triple = TARGETS[name][3]
    work = ROOT / ('anchors-' + name)
    work.mkdir(parents=True, exist_ok=True)
    obj = work / 'GhosttyVTAnchors.o'
    # This target's own headers: the anchors are compiled for every target, and
    # on a fresh checkout `out-macos` does not exist yet when iOS builds first.
    include = ROOT / ('out-' + CATALYST_BASE.get(name, name)) / 'include'
    run(['xcrun', '--sdk', sdk, 'clang', '-target', triple, '-isysroot', sdk_path(sdk),
         '-O2', '-fvisibility=default', '-I', include,
         '-c', anchors, '-o', obj])
    return obj


def merged_archive(name, library, anchors):
    """The archive the xcframework slice carries: library + the anchor object."""
    sdk = TARGETS[name][1]
    destination = ROOT / ('vendor-' + name) / ARCHIVE_NAME
    destination.parent.mkdir(parents=True, exist_ok=True)
    if destination.exists():
        destination.unlink()
    run(['xcrun', '--sdk', sdk, 'libtool', '-static', '-o', destination,
         library, anchor_object(name, anchors)], env=deterministic_env())
    # Strip DWARF debug sections so local build-host paths never leak into vendored archives.
    run(['xcrun', 'strip', '-S', destination], env=deterministic_env())
    return destination


def universal(name, slices):
    """lipo slices into the one archive the xcframework entry carries."""
    destination = ROOT / ('vendor-' + name) / ARCHIVE_NAME
    destination.parent.mkdir(parents=True, exist_ok=True)
    run(['xcrun', 'lipo', '-create', '-output', destination] + slices, env=deterministic_env())
    return destination


def keep_existing_slices(libraries):
    """Slices this run did not build are carried over byte for byte."""
    framework = POD / 'GhosttyVT.xcframework'
    for key, identifier in SLICES:
        if key in libraries:
            continue
        existing = framework / identifier / ARCHIVE_NAME
        if not existing.exists():
            continue
        kept = ROOT / 'kept' / identifier / ARCHIVE_NAME
        kept.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(existing, kept)
        libraries[key] = kept


def xcframework(libraries, headers):
    """Static XCFramework: iOS device, iOS simulator, macOS and Mac Catalyst universal."""
    keep_existing_slices(libraries)
    if POD.exists():
        for entry in POD.iterdir():
            if entry.name != 'GhosttyVT.xcframework':
                continue
            if entry.is_dir():
                shutil.rmtree(entry)
            else:
                entry.unlink()
    POD.mkdir(parents=True, exist_ok=True)
    pod_headers = ROOT / 'vendor-headers'
    if pod_headers.exists():
        shutil.rmtree(pod_headers)
    for header in sorted((headers / 'ghostty').rglob('*.h')):
        destination = pod_headers / 'ghostty' / header.relative_to(headers / 'ghostty')
        destination.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(header, destination)
    arguments = ['xcrun', 'xcodebuild', '-create-xcframework']
    for key, _ in SLICES:
        if key in libraries:
            arguments += ['-library', libraries[key], '-headers', pod_headers]
    arguments += ['-output', POD / 'GhosttyVT.xcframework']
    run(arguments)
    sort_framework_info(POD / 'GhosttyVT.xcframework')
    write_swiftpm_modulemaps(POD / 'GhosttyVT.xcframework')
    return POD / 'GhosttyVT.xcframework'


def sort_framework_info(framework):
    """xcodebuild lists the slices in a different order on every run."""
    path = framework / 'Info.plist'
    with open(path, 'rb') as handle:
        info = plistlib.load(handle)
    info['AvailableLibraries'].sort(key=lambda entry: entry['LibraryIdentifier'])
    with open(path, 'wb') as handle:
        plistlib.dump(info, handle, sort_keys=True)


def write_swiftpm_modulemaps(framework):
    """Write Headers/module.modulemap into every slice for SwiftPM."""
    for headers in sorted(framework.glob('*/Headers')):
        (headers / 'module.modulemap').write_text(SWIFTPM_MODULEMAP, encoding='utf-8', newline='\n')


def smoke(zig, archives, headers):
    work = ROOT / 'smoke'
    work.mkdir(exist_ok=True)
    (work / 'smoke.c').write_text(SMOKE_C, encoding='utf-8')
    binary = work / 'smoke'
    run([zig, 'cc', '-O1', '-o', binary, work / 'smoke.c', '-I', headers, archives])
    return subprocess.run([binary], check=True, capture_output=True, text=True).stdout


def catalyst_smoke(archive, headers):
    work = ROOT / 'smoke-catalyst'
    work.mkdir(exist_ok=True)
    (work / 'smoke.c').write_text(SMOKE_C, encoding='utf-8')
    binary = work / 'smoke'
    run(['xcrun', '--sdk', 'macosx', 'clang', '-target', TARGETS['catalyst'][3],
         '-isysroot', sdk_path('macosx'), '-O1', '-o', binary, work / 'smoke.c',
         '-I', headers, archive])
    if 'platform MACCATALYST' not in output(['xcrun', 'vtool', '-show-build', binary]):
        raise RuntimeError('catalyst smoke binary is not a Mac Catalyst binary')
    return subprocess.run([binary], check=True, capture_output=True, text=True).stdout


def verify_framework(framework):
    """Catalyst slice only Mac Catalyst objects; no other slice carries one."""
    with open(framework / 'Info.plist', 'rb') as handle:
        info = plistlib.load(handle)
    variants = {entry['LibraryIdentifier']: entry.get('SupportedPlatformVariant')
                for entry in info['AvailableLibraries']}
    catalyst = 'ios-arm64_x86_64-maccatalyst'
    if variants.get(catalyst) != 'maccatalyst':
        raise RuntimeError('Info.plist lists no maccatalyst variant')
    counts = {}
    for identifier in sorted(variants):
        platforms = archive_platforms(framework / identifier / ARCHIVE_NAME)
        tagged = {platform == PLATFORM_MACCATALYST for _, platform in platforms}
        if tagged != {identifier == catalyst}:
            raise RuntimeError('%s mixes Mac Catalyst and other objects' % identifier)
        counts[identifier] = len(platforms)
    return counts


def xcframework_files(framework):
    files = {}
    for path in sorted(framework.rglob('*')):
        if path.is_file() and path.name == ARCHIVE_NAME:
            files[str(path.relative_to(REPO))] = sha256(path)
    return files


WINDOWS_TRIPLE = 'x86_64-windows-msvc'
WINDOWS_OUT = POD / 'windows'
REX_POD = REPO / 'native/rex_snapshot'
REX_DLL = 'ShinphonyRexSnapshot.dll'
REX_EXPORTS = ('sp_rex_snapshot_vt', 'sp_rex_free')
REX_EXPORTS_C = """#include <stddef.h>
#include <stdint.h>
__declspec(dllexport) int sp_rex_snapshot_vt(const uint8_t *, size_t, uint8_t **, size_t *, size_t *);
__declspec(dllexport) void sp_rex_free(void *);
#include "RexSnapshotBridge.c"
"""


def update_sha_file(path, files):
    known = json.loads(path.read_text(encoding='utf-8')) if path.exists() else {}
    known.update(files)
    path.write_text(json.dumps(dict(sorted(known.items())), indent=2) + '\n', encoding='utf-8', newline='\n')


def windows_build(zig, source, deps, checked):
    if output([zig, 'version']) != ZIG_VERSION:
        raise RuntimeError('pinned Zig %s is required' % ZIG_VERSION)
    prefix = ROOT / 'out-windows'
    cache = ROOT / 'cache-windows'
    for directory in (prefix, cache):
        if directory.exists():
            shutil.rmtree(directory)
    env = dict(os.environ, ZIG_GLOBAL_CACHE_DIR=str(cache))
    run([zig, 'build', '--prefix', prefix, '--system', deps,
         '-Doptimize=ReleaseFast', '-Dstrip=true', '-Dtarget=' + WINDOWS_TRIPLE], cwd=source, env=env)
    dll = prefix / 'bin/ghostty-vt.dll'
    implib = prefix / 'lib/ghostty-vt.lib'
    for path in (dll, implib):
        if not path.exists():
            raise RuntimeError('missing Windows output ' + str(path))
    missing = sorted(set(wrapped_symbols()) - pe_symbols.exports(dll))
    if missing:
        raise RuntimeError('ghostty-vt.dll lacks FFI symbols: ' + ', '.join(missing))

    bridge = ROOT / 'windows-bridge'
    if bridge.exists():
        shutil.rmtree(bridge)
    bridge.mkdir(parents=True)
    (bridge / 'exports.c').write_text(REX_EXPORTS_C, encoding='utf-8')
    rex_dll = bridge / REX_DLL
    run([zig, 'cc', '-shared', '-O2', '-Wall', '-Werror', '-target', WINDOWS_TRIPLE,
         '-I', prefix / 'include', '-I', REX_POD, bridge / 'exports.c', implib, '-o', rex_dll],
        cwd=bridge, env=env)
    exported = pe_symbols.exports(rex_dll)
    if not set(REX_EXPORTS) <= exported or any(name.startswith('ghostty_') for name in exported):
        raise RuntimeError('unexpected bridge exports: ' + ', '.join(sorted(exported)))
    if not pe_symbols.imports(rex_dll).get('ghostty-vt.dll'):
        raise RuntimeError('the bridge must import Ghostty from ghostty-vt.dll')

    if WINDOWS_OUT.exists():
        shutil.rmtree(WINDOWS_OUT)
    (WINDOWS_OUT / 'include').mkdir(parents=True)
    shutil.copy2(dll, WINDOWS_OUT / dll.name)
    shutil.copy2(implib, WINDOWS_OUT / implib.name)
    shutil.copytree(prefix / 'include/ghostty', WINDOWS_OUT / 'include/ghostty')
    (WINDOWS_OUT / 'LICENSE.txt').write_text(notices(source, deps, zig), encoding='utf-8', newline='\n')
    rex_out = REX_POD / 'windows'
    rex_out.mkdir(exist_ok=True)
    shutil.copy2(rex_dll, rex_out / REX_DLL)

    def relative(path):
        return Path(path).relative_to(REPO).as_posix()

    shipped = [WINDOWS_OUT / dll.name, WINDOWS_OUT / implib.name]
    update_sha_file(POD / 'binary-sha256.json', {relative(p): sha256(p) for p in shipped})
    update_sha_file(REX_POD / 'binary-sha256.json', {relative(rex_out / REX_DLL): sha256(rex_out / REX_DLL)})
    manifest = {
        'version': VT_VERSION, 'commit': VT_COMMIT, 'target': WINDOWS_TRIPLE,
        'zig': ZIG_VERSION, 'zig_exe_sha256': sha256(zig),
        'archives': {name: digest for name, (_, digest) in DOWNLOADS.items()},
        'files_checked_against_commit': checked,
        'optimize': 'ReleaseFast', 'strip': True, 'ffi_symbols': len(wrapped_symbols()),
        'bridge_imports_from_ghostty_vt': sorted(pe_symbols.imports(rex_dll)['ghostty-vt.dll']),
        'files': {relative(p): sha256(p) for p in sorted(WINDOWS_OUT.rglob('*'))
                  if p.is_file() and p.name != 'manifest.json'} | {
            relative(rex_out / REX_DLL): sha256(rex_out / REX_DLL)},
    }
    (WINDOWS_OUT / 'manifest.json').write_text(json.dumps(manifest, indent=2) + '\n', encoding='utf-8', newline='\n')
    print(json.dumps(manifest, indent=2))


def verify_vendored():
    framework = POD / 'GhosttyVT.xcframework'
    counts = verify_framework(framework)
    pins = json.loads((POD / 'binary-sha256.json').read_text(encoding='utf-8'))
    files = xcframework_files(framework)
    stale = sorted(path for path, digest in files.items() if pins.get(path) != digest)
    if stale:
        raise RuntimeError('binary-sha256.json does not pin: ' + ', '.join(stale))
    for identifier, count in sorted(counts.items()):
        print('%-32s %3d objects  %s' % (identifier, count,
                                          files[str((framework / identifier / ARCHIVE_NAME).relative_to(REPO))]))
    print('verify: %d slices, maccatalyst only in ios-arm64_x86_64-maccatalyst, pins match' % len(counts))
    return 0


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--targets', default='device,sim,sim_x64,macos,macos_x64,catalyst,catalyst_x64')
    parser.add_argument('--verify', action='store_true',
                        help='check the vendored XCFramework (slice platforms, sha256 pins) and exit')
    parser.add_argument('--skip-smoke', action='store_true')
    parser.add_argument('--skip-provenance', action='store_true')
    parser.add_argument('--windows', action='store_true')
    parser.add_argument('--zig', type=Path)
    parser.add_argument('--work', type=Path, help='intermediates root; short on Windows (MAX_PATH)')
    args = parser.parse_args()
    if args.verify:
        return verify_vendored()
    if args.work:
        global ROOT
        ROOT = args.work.resolve()
    if args.windows and (sys.platform != 'win32' or not args.zig):
        parser.error('--windows runs on Windows and needs --zig <zig.exe 0.17.0>')
    ROOT.mkdir(parents=True, exist_ok=True)

    for name in DOWNLOADS:
        download(name)
    sums_path = ROOT / 'SHA256SUMS'
    if not sums_path.exists():
        run(['curl', '-fL', '--retry', '3', '--max-time', '300', SHA256SUMS_URL, '-o', sums_path])
    signature = ROOT / 'SHA256SUMS.minisig'
    if not signature.exists():
        run(['curl', '-fL', '--retry', '3', '--max-time', '120', SHA256SUMS_URL + '.minisig', '-o', signature])
    if shutil.which('minisign'):
        run(['minisign', '-V', '-P', MINISIGN_PUBLIC_KEY, '-m', sums_path])
        print('signature: SHA256SUMS verified with minisign')
    else:
        print('signature: minisign not installed, relying on the pinned SHA-256 digests')
    sums = sums_path.read_text(encoding='utf-8')
    for name in ('libghostty-vt-%s.tar.gz' % VT_VERSION, 'libghostty-vt-%s-deps.tar.gz' % VT_VERSION):
        expected = next(line.split()[0] for line in sums.splitlines() if line.endswith(name))
        if sha256(ROOT / name) != expected:
            raise RuntimeError('SHA256SUMS disagrees for ' + name)

    source = extract(ROOT / ('libghostty-vt-%s.tar.gz' % VT_VERSION), ROOT / 'unpacked-src')
    deps = extract(ROOT / ('libghostty-vt-%s-deps.tar.gz' % VT_VERSION), ROOT / 'unpacked-deps')
    if source.name != 'libghostty-vt-' + VT_VERSION or deps.name != 'libghostty-vt-' + VT_VERSION + '-deps':
        raise RuntimeError('unexpected archive contents')
    if (source / 'LIB_VERSION').read_text(encoding='utf-8').strip() != VT_VERSION:
        raise RuntimeError('unexpected LIB_VERSION')
    checked = None
    if args.skip_provenance:
        print('provenance: skipped')
    else:
        checked = verify_provenance(source)
        print('provenance: %d files identical to %s' % (checked, VT_COMMIT))
    if args.windows:
        return windows_build(args.zig.resolve(), source, deps, checked)
    zig = zig_binary()

    symbols = wrapped_symbols()
    anchors = write_anchors(symbols)
    print('anchors: %d symbols -> %s' % (len(symbols), anchors))

    results = {}
    libraries = {}
    built = {}
    for name in [t for t in args.targets.split(',') if t]:
        library = target_library(zig, source, deps, name, built)
        libraries[name] = merged_archive(name, library, anchors)
        results[name] = {'target': TARGETS[name][0], 'bytes': library.stat().st_size,
                         'sha256': sha256(library),
                         'archive_bytes': libraries[name].stat().st_size}
        print('%-10s %-30s %10d bytes  %s' % (name, TARGETS[name][0],
                                              results[name]['bytes'], results[name]['sha256']))

    if {'macos', 'macos_x64'} <= set(libraries):
        libraries['macos_universal'] = universal('macos-universal', [libraries['macos'], libraries['macos_x64']])
    if {'sim', 'sim_x64'} <= set(libraries):
        libraries['sim_universal'] = universal('sim-universal', [libraries['sim'], libraries['sim_x64']])
    if {'catalyst', 'catalyst_x64'} <= set(libraries):
        libraries['catalyst_universal'] = universal('catalyst-universal',
                                                    [libraries['catalyst'], libraries['catalyst_x64']])
    for name in ('macos', 'catalyst'):
        if name in libraries:
            verify_anchors(libraries[name], symbols)
            print('anchors verified: %d symbols defined in the %s archive' % (len(symbols), name))
    framework = xcframework(libraries, ROOT / 'out-macos/include')
    print('xcframework:', framework)
    print('objects per slice:', json.dumps(verify_framework(framework), sort_keys=True))

    (POD / 'LICENSE.txt').write_text(notices(source, deps, zig))

    smoke_output = None
    if not args.skip_smoke and 'macos' in libraries:
        smoke_output = smoke(zig, libraries['macos'], ROOT / 'out-macos/include')
        print(smoke_output.strip())
    if not args.skip_smoke and 'catalyst' in libraries:
        print('catalyst', catalyst_smoke(libraries['catalyst'], ROOT / 'out-macos/include').strip())

    sizes = {}
    for _, identifier in SLICES:
        directory = framework / identifier
        if not directory.exists():
            continue
        archive = next(directory.rglob(ARCHIVE_NAME))
        archs = output(['xcrun', 'lipo', '-archs', archive]).split()
        sizes[identifier] = {'bytes': archive.stat().st_size, 'archs': archs,
                             'sha256': sha256(archive)}
    manifest = {
        'libghostty_vt': {'version': VT_VERSION, 'tag': VT_TAG, 'commit': VT_COMMIT,
                          'source_sha256': sha256(ROOT / ('libghostty-vt-%s.tar.gz' % VT_VERSION)),
                          'deps_sha256': sha256(ROOT / ('libghostty-vt-%s-deps.tar.gz' % VT_VERSION)),
                          'zig': ZIG_VERSION, 'zig_sha256': ZIG_SHA,
                          'files_checked_against_commit': checked,
                          'optimize': 'ReleaseFast', 'strip': True,
                          'simd': True, 'vt_features': 'all (default, includes kitty-graphics)'},
        'anchors': {'entry': ANCHOR_ENTRY, 'symbols': len(symbols)},
        'slices': sizes,
        'artifacts': results,
        'smoke': smoke_output,
    }
    (ROOT / 'manifest.json').write_text(json.dumps(manifest, indent=2) + '\n')
    update_sha_file(POD / 'binary-sha256.json', xcframework_files(framework))
    print(json.dumps(sizes, indent=2))
    print('manifest:', ROOT / 'manifest.json')


if __name__ == '__main__':
    sys.exit(main())