# libghostty-vt pod

Pinned **libghostty-vt 1.0.0** (the VT engine of Ghostty), vendored as a static
XCFramework for the app's terminals. S1 links it behind
`--dart-define=SHINPHONY_GHOSTTY=true`; with the flag off nothing calls it, but
the library is still linked (it costs ~1.2 MB on macOS with dead stripping).

- Upstream: <https://github.com/ghostty-org/ghostty> at
  `0fa3d577a5614150ff8e2c152de5fb9d5c6d2dec` (`vt-1.0.0`), MIT.
- Built by [tool/build_libghostty_vt.py](../../tool/build_libghostty_vt.py) from
  the release tarball, whose SHA-256 is pinned in the script and whose 1 394
  files are checked byte for byte against the pinned commit. Zig 0.17.0 is
  unpacked under `build/`; no global toolchain is changed.
- Slices: `ios-arm64`, `ios-arm64-simulator`, `macos-arm64_x86_64` (universal,
  built as `aarch64-macos.13.0` + `x86_64-macos.13.0` and `lipo`-ed).
- `ios-arm64_x86_64-maccatalyst` is test-only (host UIKit tests,
  `native-ios/tool/host_ui_test.sh`); no app links it. Zig 0.17.0 has no
  `macabi` ABI, so the script retags the macOS 13.0 objects as Mac Catalyst
  16.0 (`retag_catalyst`); drop that once the pinned Zig accepts `-macabi`.
  `python3 tool/build_libghostty_vt.py --verify` checks every slice's object
  platforms and the `binary-sha256.json` pins.
  `ReleaseFast`, `-Dstrip=true`, all VT features (Kitty graphics included),
  SIMD on.
- `binary-sha256.json` identifies the archives in this checkout;
  `manifest.json` under `build/libghostty-vt-native/` records the full run.
- `LICENSE.txt` carries the upstream and dependency notices and ships in the
  pod's resource bundle. `DESIGN.md`/`docs/` own the release-notice copy.

## Linking: anchors, not `-force_load`

Dart reaches the C API only through `dlsym`, so nothing references the archive
at link time and a release link would drop all of it. `GhosttyVTAnchors.c`
(generated, one line per wrapped symbol — currently 209) takes the address of
every function, and the podspec forces that single object in with
`-Wl,-u,_sp_ghostty_vt_anchors`. Dead stripping stays on.

`-force_load` is not used on purpose: Rex's snapshot archive and libghostty-vt
both define the Zig compiler-rt symbols (`___addtf3`, `_fmaf128`, …), so
force-loading either one duplicates them. `tool/build_libghostty_vt.py` links a
macOS smoke binary against the merged archive and calls the anchor entry, which
fails if any anchored symbol is missing.

## Rebuild

```sh
DEVELOPER_DIR="$(xcode-select -p)" \
python3 tool/build_libghostty_vt.py
```

Add `--skip-provenance` to skip the commit comparison, `--skip-smoke` to skip
the link test. `--targets catalyst,catalyst_x64` rebuilds only the Catalyst
slice and carries the other slices over byte for byte. The script writes only `build/libghostty-vt-native/` and the
generated files in this directory.

## Not proven here

Kitty image decoding is the host's job: libghostty-vt calls back synchronously
for PNG pixels. S1 does not install a decoder (S3 does); `packages/ghostty_vt`
keeps S0's synchronous decoder for tests and the parity fixture.
## Android preview

Android defaults to the same Ghostty FFI API and Flutter painter; the existing
xterm terminal model, input/selection and dual-feed compatibility remain shared
infrastructure. This is not an engine rewrite and not an Android xterm fallback.
A failed native load blocks the terminal canvas with a visible recovery message.
Apple opt-in semantics are unchanged.

`tool/build_libghostty_android.py --inputs <verified-cache> --ndk <ndk-r27c>`
builds `aarch64-linux-android.24` and `x86_64-linux-android.24` from the same
SHA-pinned 1.0.0 release and Zig 0.17.0. `android/manifest.json` records the pins
and output hashes; every wrapped FFI symbol is checked. The upstream build sets
16KB ELF alignment. Gradle packages both libraries and `licenses/` notices.
`tool/build_android_preview.sh` rebuilds the internal debug APK using ZT caches
and a local JDK, without changing global Flutter/Java settings. Native runtime,
IME, system Back and 16KB-device acceptance remain separate from static checks.

## Windows

`windows/` holds `ghostty-vt.dll`, its import library `ghostty-vt.lib`, the 1.0.0
headers, `LICENSE.txt` and `manifest.json`, built natively on a Windows x64
machine (never cross-compiled):

```bat
python tool\build_libghostty_vt.py --windows --zig <zig 0.17.0 zig.exe> --work C:\<short dir>
```

Target `x86_64-windows-msvc` (UCRT, as Flutter). `--work` keeps the build tree
short: the unpacked dependencies exceed MAX_PATH under `build\`. The same run
builds the Rex bridge `native/rex_snapshot/windows/ShinphonyRexSnapshot.dll`,
which imports Ghostty from `ghostty-vt.dll`. `windows/CMakeLists.txt` installs
both DLLs beside `shinphony.exe` and the notices under `data/licenses/`.
