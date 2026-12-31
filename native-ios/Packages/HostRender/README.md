# HostRender (NR-03): UIKit tests and renders on the Mac host

Tier A entry for UIKit code. UIKit tests run on the Mac through **Mac Catalyst**, with no simulator.

## Convention (approved by Astra 2026-12-11)

- A package's UIKit tests live in a test target whose name ends in **`UIKitTests`**
  (e.g. `ShinDesignUIKitTests` in `Tests/ShinDesignUIKitTests/`), depending on the package and `HostRender`.
- Every file in such a target is wrapped in `#if canImport(UIKit)`, so plain `swift test` on macOS
  (`check.sh`) compiles it out; `tool/host_ui_test.sh <Package>` runs it under Mac Catalyst.
- `tool/checks.d/20-host-ui.sh` runs `host_ui_test.sh` for every package with a `*UIKitTests` target.
- A package whose UIKit tests need a binary target without a Catalyst slice (GhosttyVT, CLibssh2,
  COpenSSLCrypto: `TerminalUI`, `TerminalScreen`) cannot use this route; those run through
  `tool/sim_test.sh` (Astra only) until NR-105 adds Catalyst slices.

## Commands

| Command | Who | What |
| --- | --- | --- |
| `native-ios/tool/host_ui_test.sh <Package> [--only-testing T] [--print-command]` | anyone | `xcodebuild test` on `platform=macOS,variant=Mac Catalyst`; non-zero on a failing test or if the booted-simulator count changes |
| `HOSTRENDER_OUT=<dir> host_ui_test.sh …` | anyone | tests that call `HostRender.write` / `TrustSnapshot.write` export PNG (and JSON) there |
| `native-ios/tool/sim_test.sh <Package> --udid <UDID> [--only-testing T] [--print-command]` | **Astra only** (`SIM_TEST_ASTRA=1`) | the same tests on one dedicated simulator; refuses `booted` and non-UUID values |
| `Packages/HostRender/tool/trust_check.sh --udid <UDID> [--out dir]` | **Astra only** | trust set on host + simulator, then `trust_compare.py` prints the verdict |

## API

```swift
let data = try HostRender.png(of: controller, size: HostRender.Device.iPhone.size,   // 393×852; .iPad = 1024×1366
                              theme: .dark, contentSizeCategory: .accessibilityExtraLarge)  // scale 2, opaque, sRGB
HostRender.host(controller, size:theme:contentSizeCategory:)   // lay out for assertions without rendering
HostRender.geometry(of: controller.view)                       // [accessibilityIdentifier: frame (+ label baseline)]
if let dir = HostRender.outputDirectory { try HostRender.write(data, name: "…", to: dir) }
```

Width < 600 pt gets compact horizontal size class, otherwise regular.

## Known host differences (Mac Catalyst vs iOS)

- **Dynamic Type**: Catalyst returns Large sizes for every content size category. HostRender installs a
  Catalyst-only emulation from Apple's iOS Dynamic Type size table (`DynamicTypeEmulation.swift`, HIG source
  cited there) covering `UIFont.preferredFont`, `UIFontDescriptor.preferredFontDescriptor`, `UIFontMetrics`
  and `adjustsFontForContentSizeCategory`. AX geometry on host is **host-approximate**; confirm once at B.
- **Colors**: dark `systemBackground` is `#1E1E1E` on Catalyst (iOS: `#000000`). Host renders are for layout,
  not system-colour fidelity; ShinDesign tokens use explicit colours.
- **Accessibility traits**: `UIButton.isSelected` does not add `.selected` to `accessibilityTraits` in the
  Catalyst test process. Components set selection traits explicitly (see `ShinDesignUIKitTests`).
- Idiom is `.pad`; there is no window, so safe-area insets are zero.

## Trust check (B, Astra)

Three reference views (`ReferenceView.textRoles`, `.controls`, `.groupedList`) × three variants
(iPhone dark L, iPhone light AX-XL, iPad dark L) are rendered by `TrustExportTests` on host and simulator.
`trust_compare.py` reports per view the max text-baseline and control-frame deviation in points.
Verdict: **trusted** when baseline ≤ 1 pt and frame ≤ 2 pt on all three; otherwise **not trusted** and UIKit
tests move to the `sim_test.sh` queue (plan §2.5).
