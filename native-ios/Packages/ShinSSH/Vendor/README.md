# ShinSSH vendored libraries

One static XCFramework used by the `ShinSSH` package (SP-05, merged in NR-01),
built the same way as `native/ghostty_vt`: pinned release tarballs, a script,
and output hashes.

| Library | Version | Licence |
| --- | --- | --- |
| [libssh2](https://libssh2.org) | 1.11.1 | BSD-3-Clause |
| [OpenSSL](https://openssl-library.org) libcrypto | 3.5.10 (LTS) | Apache-2.0 |

`CLibssh2.xcframework` holds one archive per slice, `libCLibssh2.a` (libssh2
plus libcrypto), and `Headers/CLibssh2/` with the three libssh2 headers and
the `CLibssh2` module map. The module map sits in a subdirectory named after
the module: SwiftPM copies every binary target's `Headers/` into one
`include/` directory, and `GhosttyVT` already owns `include/module.modulemap`.
Clang finds `include/CLibssh2/module.modulemap` by module name, so one graph
can link both (`native-ios/tool/checks.d/40-link-graph.sh`).

No GPL or LGPL code. `LICENSE.txt` carries both upstream licence texts and
must ship with the app's notices.

- Slices: `ios-arm64`, `ios-arm64_x86_64-simulator`, `macos-arm64_x86_64`
  (iOS 17, macOS 14 minimum — the package platforms).
- libssh2: CMake `MinSizeRel`, `CRYPTO_BACKEND=OpenSSL`, zlib off.
- OpenSSL: `no-shared no-tests no-apps no-docs no-dso no-engine no-module
  no-ui-console no-comp no-async no-legacy`; only libcrypto ships (libssh2
  does not use libssl).
- `binary-sha256.json`: SHA-256 of every archive, header, module map and
  Info.plist here. `manifest.json`: sources, pins, options, Xcode version and
  the smoke-test output of the run that produced them.

## Rebuild

```sh
DEVELOPER_DIR="$(xcode-select -p)" \
python3 native-ios/Packages/ShinSSH/tool/build_vendor.py
```

Takes about 3 minutes on the Mac mini (`--jobs 4`, run it under `nice`).
The script downloads both tarballs (or reuses `--cache`), refuses any whose
SHA-256 differs from the pin in the script, builds every slice, repacks each
archive with sorted members and zero dates (`ZERO_AR_DATE=1`), merges
libssh2 and libcrypto into one archive per slice, sorts the
XCFramework Info.plist, links a macOS smoke binary that initialises libssh2
and checks the OpenSSL backend, and writes the hashes.

## Reproducibility

`--verify` rebuilds into the work directory and compares every file with
`binary-sha256.json` without touching this directory. With the same Xcode
and the default work directory (`/tmp/shinssh-vendor-build`, which appears in
OpenSSL's build-info string) the outputs are byte-identical; OpenSSL's
build date comes from a fixed `SOURCE_DATE_EPOCH`.

## Upgrading

Change the version, URL and `sha256` in `tool/build_vendor.py` (check the
hash against the upstream `.sha256` / signed announcement), rebuild, run
`native-ios/tool/check.sh`, and — because this is a native dependency
(M103) — pass a signed release archive before merging.
