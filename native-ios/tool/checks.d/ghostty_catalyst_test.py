import importlib.util
import os
from pathlib import Path
import plistlib
import shutil
import subprocess
import tempfile
import unittest

REPO = Path(__file__).resolve().parents[3]
SPEC = importlib.util.spec_from_file_location('build_libghostty_vt', REPO / 'tool/build_libghostty_vt.py')
build = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(build)

SOURCES = {
    'one.c': 'int sp_one(void) { return 1; }\n',
    'two.c': 'int sp_two(void) { return 2; }\n',
}
MAIN_C = 'int sp_one(void); int sp_two(void);\nint main(void) { return sp_one() + sp_two() == 3 ? 0 : 1; }\n'


def xcrun(*args, env=None):
    return subprocess.run(['xcrun', *[str(a) for a in args]], check=True, capture_output=True,
                          text=True, env=env).stdout


class RetagCatalystTest(unittest.TestCase):
    def setUp(self):
        self.work = Path(tempfile.mkdtemp(prefix='ghostty-catalyst-', dir=os.environ.get('TMPDIR')))
        self.sdk = xcrun('--sdk', 'macosx', '--show-sdk-path').strip()

    def tearDown(self):
        shutil.rmtree(self.work, ignore_errors=True)

    def macos_archive(self, name, arch='arm64', sources=SOURCES):
        directory = self.work / name
        directory.mkdir()
        objects = []
        for source, text in sorted(sources.items()):
            (directory / source).write_text(text)
            obj = directory / source.replace('.c', '.o')
            xcrun('clang', '-target', '%s-apple-macos%s' % (arch, build.MACOS_MIN), '-isysroot', self.sdk,
                  '-c', directory / source, '-o', obj)
            objects.append(obj)
        archive = directory / 'lib.a'
        xcrun('libtool', '-static', '-o', archive, *objects, env=build.deterministic_env())
        return archive

    def test_every_member_becomes_mac_catalyst(self):
        archive = self.macos_archive('a')
        self.assertEqual({p for _, p in build.archive_platforms(archive)}, {build.PLATFORM_MACOS})
        self.assertEqual(build.retag_catalyst(archive), 2)
        platforms = build.archive_platforms(archive)
        self.assertEqual(sorted(name for name, _ in platforms), ['one.o', 'two.o'])
        self.assertEqual({p for _, p in platforms}, {build.PLATFORM_MACCATALYST})
        listing = xcrun('otool', '-l', archive)
        self.assertEqual(listing.count('platform 6'), 2)
        self.assertEqual(listing.count('minos 16.0'), 2)

    def test_rerun_gives_identical_bytes(self):
        first = self.macos_archive('first')
        second = self.macos_archive('second')
        build.retag_catalyst(first)
        build.retag_catalyst(second)
        self.assertEqual(build.sha256(first), build.sha256(second))

    def test_per_run_zig_builtin_paths_are_normalized(self):
        def sources(digest):
            path = 'b/%s/builtin.zig' % digest
            return dict(SOURCES, **{'three.c': 'const char *sp_path(void) { return "%s"; }\n' % path})
        first = self.macos_archive('run1', sources=sources('33955a4c9a98bd7953b1043b4f6b491d'))
        second = self.macos_archive('run2', sources=sources('3862bffcd67b89b267b7869b1baf0b1b'))
        self.assertNotEqual(build.sha256(first), build.sha256(second))
        build.retag_catalyst(first)
        build.retag_catalyst(second)
        self.assertEqual(build.sha256(first), build.sha256(second))
        self.assertIn(build.ZIG_BUILTIN_STABLE, first.read_bytes())

    def test_per_run_anonymous_labels_are_renumbered(self):
        def sources(first, second):
            text = ('static int a __asm__("l___anon_%d") = 1;\nstatic int b __asm__("l___anon_%d") = 2;\n'
                    'int sp_anon(void) { return a + b; }\n' % (first, second))
            return dict(SOURCES, **{'anon.c': text})
        first = self.macos_archive('anon1', sources=sources(67113383, 67114771))
        second = self.macos_archive('anon2', sources=sources(9, 1234567890))
        self.assertIn('l___anon_67113383', xcrun('nm', '-a', first))
        build.retag_catalyst(first)
        build.retag_catalyst(second)
        self.assertEqual(build.sha256(first), build.sha256(second))
        self.assertIn('l___anon_0', xcrun('nm', '-a', first))
        self.assertEqual({p for _, p in build.archive_platforms(first)}, {build.PLATFORM_MACCATALYST})

    def test_framework_info_lists_slices_in_identifier_order(self):
        framework = self.work / 'X.xcframework'
        framework.mkdir()
        identifiers = ['macos-arm64_x86_64', 'ios-arm64', 'ios-arm64_x86_64-maccatalyst']
        info = {'AvailableLibraries': [{'LibraryIdentifier': i} for i in identifiers],
                'CFBundlePackageType': 'XFWK'}
        (framework / 'Info.plist').write_bytes(plistlib.dumps(info, sort_keys=False))
        build.sort_framework_info(framework)
        written = plistlib.loads((framework / 'Info.plist').read_bytes())
        self.assertEqual([e['LibraryIdentifier'] for e in written['AvailableLibraries']], sorted(identifiers))

    def test_refuses_an_archive_that_is_not_macos(self):
        archive = self.macos_archive('twice')
        build.retag_catalyst(archive)
        with self.assertRaises(RuntimeError):
            build.retag_catalyst(archive)

    def test_universal_archive_reports_every_arch(self):
        arm = self.macos_archive('arm')
        intel = self.macos_archive('intel', arch='x86_64')
        build.retag_catalyst(arm)
        build.retag_catalyst(intel)
        fat = self.work / 'fat.a'
        xcrun('lipo', '-create', '-output', fat, arm, intel)
        platforms = build.archive_platforms(fat)
        self.assertEqual(len(platforms), 4)
        self.assertEqual({p for _, p in platforms}, {build.PLATFORM_MACCATALYST})

    def test_retagged_archive_links_and_runs_as_mac_catalyst(self):
        archive = self.macos_archive('link')
        build.retag_catalyst(archive)
        (self.work / 'main.c').write_text(MAIN_C)
        binary = self.work / 'main'
        xcrun('clang', '-target', build.TARGETS['catalyst'][3], '-isysroot', self.sdk,
              self.work / 'main.c', archive, '-o', binary)
        self.assertIn('platform MACCATALYST', xcrun('vtool', '-show-build', binary))
        subprocess.run([binary], check=True)


class VendoredFrameworkTest(unittest.TestCase):
    def test_catalyst_slice_is_the_only_mac_catalyst_slice(self):
        counts = build.verify_framework(build.POD / 'GhosttyVT.xcframework')
        self.assertEqual(sorted(counts), ['ios-arm64', 'ios-arm64_x86_64-maccatalyst',
                                          'ios-arm64_x86_64-simulator', 'macos-arm64_x86_64'])
        self.assertEqual(counts['ios-arm64_x86_64-maccatalyst'], counts['macos-arm64_x86_64'])


if __name__ == '__main__':
    unittest.main()
