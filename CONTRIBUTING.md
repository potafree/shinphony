# Contributing to Shinphony

Thank you for your interest in contributing to Shinphony!

Before starting substantial work, please read:

- [CLA.md](CLA.md) — Contributor License Agreement (all contributions are
  accepted under the CLA so Potafree LLC can distribute official App Store and
  Google Play releases alongside the open-source codebase)
- [TRADEMARKS.md](TRADEMARKS.md) — Trademark & brand asset policy
- [GOVERNANCE.md](GOVERNANCE.md) — BDFL governance model (please open an issue
  before large architectural or UX changes)
- [SECURITY.md](SECURITY.md) — Private vulnerability disclosure
- [DESIGN.md](DESIGN.md) and [docs/maps/README.md](docs/maps/README.md) — UI
  design contract and cross-platform feature/engine/interaction maps

## Repository Layout

- `native-ios/` — Native iOS & iPadOS app (Swift 5, UIKit, Metal, SwiftPM local packages, XcodeGen)
- `native-android/` — Native Android app (Kotlin, Jetpack Compose, OpenGL ES 3.0, Gradle)
- `apple/RemoteScreen/` — Shared Apple Remote Screen transport & codec package
- `native/` — Shared native engines & libraries (`ghostty_vt`, `rex_snapshot`, `ssh_android`)
- `hook/` — Shinphony Hook companion CLI/daemon, desktop app, and push relay Worker (**Apache-2.0**)
- `docs/maps/` — Cross-platform Feature, UI, Interaction, and Engine maps
- `tool/` — Repository lint, map checks, CMermaid sync verifier, and 6-layer scrub gate

## Building & Testing Locally

### 1. Repository Checks (Maps, Lint, CMermaid Sync, Scrub Gate)

```bash
python3 tool/check_maps.py
python3 tool/review_lint.py
python3 tool/sync_cmermaid.py --check
python3 tool/scrub_public.py . --commits HEAD --scan-binaries
python3 tool/test_scrub_public.py
python3 tool/test_export_oss_staging.py
```

### 2. Native iOS / iPadOS (`native-ios/`)

Requires macOS with **Xcode 26+** (**Xcode 26.3+** on GitHub Actions `macos-15` for iOS 26 SDK APIs) and [XcodeGen](https://github.com/yonaskolb/XcodeGen) for unsigned Simulator builds, or **Xcode 27.2+** (Swift 6.4+) for optional iOS 27 SDK APIs.
Unsigned Simulator builds require **zero signing configuration**:

```bash
# Static architecture, assets, extension, and localization checks
bash native-ios/tool/checks.d/10-package-graph.sh
bash native-ios/tool/checks.d/31-app-assets-parity.sh
bash native-ios/tool/checks.d/66-extension-ids.sh
bash native-ios/tool/checks.d/66-extensions-kit.sh
bash native-ios/tool/checks.d/79-l10n-coverage.sh

# Regenerate Shinphony.xcodeproj if project.yml changed
(cd native-ios && xcodegen generate)

# Unsigned iOS Simulator build (no Apple Developer team required)
xcodebuild -project native-ios/Shinphony.xcodeproj \
  -scheme Shinphony \
  -destination 'generic/platform=iOS Simulator' \
  CODE_SIGNING_ALLOWED=NO \
  build
```

To run unit tests for an individual Swift package (for example `ShinMarkdown` or `ShinHcFormat`):

```bash
swift test --package-path native-ios/Packages/ShinMarkdown
swift test --package-path native-ios/Packages/ShinHcFormat
swift test --package-path native-ios/Extensions/Kit
```

To sign a build for your own physical device, copy
`native-ios/Config/Local.xcconfig.example` to `native-ios/Config/Local.xcconfig`
(git-ignored) and set your own `DEVELOPMENT_TEAM` and custom bundle identifier
(never reuse `net.potafree.*` for distributed builds; see [TRADEMARKS.md](TRADEMARKS.md)).

### 3. Native Android (`native-android/`)

Requires JDK 17 and Android SDK / NDK r28 (`28.2.13676358`).

By default, Android builds in **pure-FOSS AGPLv3 mode** (`shinphony.enableFcm=false`) with zero Firebase / Google Play Services dependencies:

```bash
# Guardrails (module graph, 16 KB ELF alignment, l10n parity, power ledger, crypto, scrub)
bash native-android/tool/check.sh

# Pure-FOSS unit tests and debug APK build (zero Play Services / Firebase)
cd native-android
./gradlew :platform:push:testDebugUnitTest :feature:settings:testDebugUnitTest :app:testDebugUnitTest :native:markdown:testDebugUnitTest :core:screen-proto:test :app:assembleDebug
```

To build or test the **optional FCM push variant** (used by Potafree LLC's official Google Play build, or self-hosted builds supplying an untracked Firebase config):

```bash
cd native-android
./gradlew -Pshinphony.enableFcm=true :platform:push:testDebugUnitTest :app:testDebugUnitTest
# Or set SHINPHONY_FIREBASE_CONFIG=/path/to/google-services.json (enables FCM automatically)
```

### 4. Shinphony Hook (`hook/`, Apache-2.0)

Requires Go (version pinned in `hook/go.mod`):

```bash
cd hook
go vet ./...
go test -short -race -timeout 300s -skip 'TestGeneratedScenarios|TestGeneratedLessons|TestGeneratedResolved$|TestLabReplayRecorded' ./...
```

## Engineering Standards

- **Event-driven energy efficiency:** Do not introduce polling loops or
  unregistered timers; idle terminals and screens must have zero background
  wakeups. Both platforms enforce power-ledger checks (`NR15` on iOS, `AR15` on
  Android).
- **8-locale parity:** User-visible strings must be localized across all 8
  supported locales (`en`, `zh-Hans`, `zh-Hant`, `ja`, `ko`, `de`, `fr`, `es`),
  verified by `79-l10n-coverage.sh` (iOS) and `30-l10n-coverage` (Android).
- **Public-repo hygiene:** Never commit private hostnames, personal paths,
  private IP addresses outside RFC 5737 documentation ranges, or secrets. Run
  `python3 tool/scrub_public.py .` before opening a PR.
- **CMermaid changes:** `native-ios/Packages/ShinMarkdown/Sources/CMermaid/` is
  vendored from `potafree/cmermaid` (`MPL-2.0`). Upstream changes belong in
  `potafree/cmermaid` and are synced with `tool/sync_cmermaid.py`.

## Pull Request Checklist

1. Open an issue first for non-trivial changes.
2. Add or update unit tests covering the behavior change.
3. Verify the relevant platform tests, lint checks, and `tool/scrub_public.py`.
4. Confirm acceptance of [CLA.md](CLA.md) in your pull request.
