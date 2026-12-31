"""Build the Rex snapshot bridge against the libghostty-vt 1.0.0 the app ships.

The bridge (native/rex_snapshot/RexSnapshotBridge.c) is the only code in the
ShinphonyRexSnapshot pod; its ghostty_* calls resolve to the ShinphonyGhosttyVT
pod, so the app links one Ghostty copy (iter-20261126-rex R3 bug 2).
The XCFramework has iOS device, iOS simulator and macOS slices.
--host builds the same bridge as a macOS dylib linked with the macOS slice, for
host tools and tests (SHINPHONY_REX_SNAPSHOT_LIBRARY). Requires macOS/Xcode.
"""
import argparse
import hashlib
import json
from pathlib import Path
import shutil
import subprocess

REPO = Path(__file__).resolve().parents[1]
ROOT = REPO / 'build/rex-snapshot-native'
HOST = ROOT / 'host/libShinphonyRexSnapshot.dylib'
POD = REPO / 'native/rex_snapshot'
VT = REPO / 'native/ghostty_vt/GhosttyVT.xcframework'
BRIDGE = POD / 'RexSnapshotBridge.c'


def run(args, **kwargs):
    subprocess.run([str(a) for a in args], check=True, **kwargs)


def host():
    HOST.parent.mkdir(parents=True, exist_ok=True)
    slice_ = VT / 'macos-arm64_x86_64'
    run(['xcrun', 'clang', '-dynamiclib', '-arch', 'arm64', '-mmacosx-version-min=13.0', '-O2', '-Wall', '-Werror',
         '-I', slice_ / 'Headers', BRIDGE, slice_ / 'libShinphonyGhosttyVT.a', '-o', HOST])
    print('Built', HOST)


def ios():
    builds = {}
    for name, sdk, slice_, arches, target in [
        ('device', 'iphoneos', 'ios-arm64', ['arm64'], 'apple-ios15.0'),
        ('simulator', 'iphonesimulator', 'ios-arm64_x86_64-simulator', ['arm64', 'x86_64'], 'apple-ios15.0-simulator'),
        ('macos', 'macosx', 'macos-arm64_x86_64', ['arm64', 'x86_64'], 'apple-macos13.0'),
    ]:
        out = ROOT / name
        out.mkdir(parents=True, exist_ok=True)
        sdk_path = subprocess.check_output(['xcrun', '--sdk', sdk, '--show-sdk-path']).decode().strip()
        thin = []
        for arch in arches:
            obj = out / f'bridge-{arch}.o'
            run(['xcrun', '--sdk', sdk, 'clang', '-target', f'{arch}-{target}', '-isysroot', sdk_path,
                 '-O2', '-Wall', '-Werror', '-I', VT / slice_ / 'Headers', '-c', BRIDGE, '-o', obj])
            lib = obj.with_suffix('.a')
            run(['xcrun', 'libtool', '-static', '-o', lib, obj])
            thin.append(lib)
        library = out / 'libShinphonyRexSnapshot.a'
        if len(thin) == 1:
            shutil.copy2(thin[0], library)
        else:
            run(['xcrun', 'lipo', '-create', *thin, '-output', library])
        builds[name] = library
    headers = ROOT / 'headers'
    headers.mkdir(parents=True, exist_ok=True)
    shutil.copy2(POD / 'RexSnapshot.h', headers / 'RexSnapshot.h')
    framework = POD / 'ShinphonyRexSnapshot.xcframework'
    if framework.exists():
        shutil.rmtree(framework)
    run(['xcodebuild', '-create-xcframework', '-library', builds['device'], '-headers', headers,
         '-library', builds['simulator'], '-headers', headers, '-library', builds['macos'], '-headers', headers,
         '-output', framework])
    sha_file = POD / 'binary-sha256.json'
    known = json.loads(sha_file.read_text()) if sha_file.exists() else {}
    known.update({str(p.relative_to(REPO)): hashlib.sha256(p.read_bytes()).hexdigest()
                  for p in sorted(framework.rglob('*.a'))})
    sha_file.write_text(json.dumps(dict(sorted(known.items())), indent=2) + '\n')
    print('Built', framework)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--host', action='store_true')
    args = parser.parse_args()
    host() if args.host else ios()


if __name__ == '__main__':
    main()
