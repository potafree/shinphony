<div align="center">
  <img src="assets/app-icon.png" width="112" height="112" alt="Shinphony App Icon" />
  <h1>Shinphony</h1>
  <p><strong>Native mobile SSH, Mosh, Files, Git, Remote Screen, and coding-agent workspace for iOS, iPadOS, and Android — with the open-source Shinphony Hook host companion.</strong></p>
  <p>
    <a href="https://github.com/potafree/shinphony/actions/workflows/ci.yml"><img src="https://github.com/potafree/shinphony/actions/workflows/ci.yml/badge.svg" alt="CI" /></a>
    <a href="LICENSE"><img src="https://img.shields.io/badge/License-AGPL--3.0--or--later-blue.svg" alt="License: AGPL-3.0-or-later" /></a>
    <a href="hook/LICENSE"><img src="https://img.shields.io/badge/Hook-Apache--2.0-blue.svg" alt="Hook: Apache-2.0" /></a>
    <a href="https://apps.apple.com/app/id6774558021"><img src="https://img.shields.io/badge/App%20Store-Download-0D96F6?logo=apple&logoColor=white" alt="App Store" /></a>
    <a href="https://github.com/potafree/shinphony/releases/latest"><img src="https://img.shields.io/badge/Android%20APK-GitHub%20Releases-3DDC84?logo=android&logoColor=white" alt="Android APK" /></a>
    <a href="https://github.com/sponsors/chux0519"><img src="https://img.shields.io/badge/Sponsor-GitHub-ea4aaa?logo=githubsponsors" alt="GitHub Sponsors" /></a>
  </p>
</div>

Shinphony is built for developers working with remote servers and terminal-based coding agents (Claude Code, Codex, pi, and standard tmux / shell sessions) away from their desk. It connects directly over SSH/Mosh with GPU-accelerated terminal rendering (`libghostty-vt`), native Markdown & Mermaid previews, visual Git, Remote Screen streaming, and end-to-end encrypted task notifications.

## Platforms & Components

| Component | Path | Stack | License |
|---|---|---|---|
| **Shinphony iOS & iPadOS** | [`native-ios/`](native-ios/) | Swift 5, UIKit, Metal, SwiftPM (41 local packages), Live Activities, Widgets, NSE | AGPL-3.0-or-later |
| **Shinphony Android** | [`native-android/`](native-android/) | Kotlin, Jetpack Compose, OpenGL ES 3.0, JNI/C++20, adaptive Phone / Tablet / Foldable UI | AGPL-3.0-or-later |
| **Shared Native Engines** | [`native/`](native/), [`apple/RemoteScreen/`](apple/RemoteScreen/) | `libghostty-vt` (VT + Kitty graphics), `rex_snapshot`, `libssh2` + OpenSSL 3.x, Remote Screen codec | AGPL-3.0-or-later (see [`NOTICE`](NOTICE)) |
| **Shinphony Hook** | [`hook/`](hook/) | Go CLI/daemon, desktop Hook App, Cloudflare Worker push relay, TUF reproducible builds | **Apache-2.0** ([`hook/LICENSE`](hook/LICENSE)) |
| **CMermaid** *(standalone companion)* | [`potafree/cmermaid`](https://github.com/potafree/cmermaid) *(vendored in `ShinMarkdown`)* | Zero-dependency pure C99 Sugiyama Mermaid flowchart layout engine (POD drawlist ABI, no C++ runtime) | **MPL-2.0** |

## Key Capabilities

- **GPU-Accelerated Terminal (`libghostty-vt`)**: Full VT100/xterm/Kitty graphics support, Metal renderer on iOS and OpenGL ES 3.0 renderer on Android, customizable KeyBar, native touch selection, OSC 52 clipboard, and tmux/Herdr session integration.
- **Direct SSH, ProxyJump & Mosh**: Hardware-backed device SSH keys (Secure Enclave / StrongBox), biometric credential protection, jump chains, and UDP Mosh sessions for flaky mobile networks.
- **Agent-First Home & Notifications**: Unified session dashboard across hosts, nested helper inspection, Lock Screen / Dynamic Island Live Activities, Home Screen widgets, and E2E-encrypted push alerts powered by `hook/`.
- **Files, Markdown, Mermaid & Git**: SFTP browser with native `md4c` Markdown + pure C99 `CMermaid` diagram rendering, code preview/editing, screenshot markup upload, and structured Git status/diff/history review.
- **Remote Screen**: Low-latency adaptive remote desktop streaming with trackpad/direct-touch controls and floating toolbar.
- **8-Locale Native Localization**: English, Simplified Chinese, Traditional Chinese, Japanese, Korean, German, French, and Spanish.

## Architecture & Maps

```mermaid
flowchart LR
    iOS["iOS / iPadOS"] <--> Engines
    Android["Android"] <--> Engines
    subgraph Engines["Shared native engines and protocol implementations"]
        Terminal["libghostty-vt"]
        Markdown["MD4C / CMermaid"]
        Transport["libssh2 / OpenSSL"]
        Mosh["Mosh"]
    end
    Engines <--> Protocols["SSH / Mosh / Screen"]
    Protocols <--> Hook["Remote host / Shinphony Hook"]
```

Start here to navigate the codebase across iOS and Android:

- **[DESIGN.md](DESIGN.md)** — Visual design tokens, layout geometry, and interaction rules
- **[docs/maps/README.md](docs/maps/README.md)** — Cross-platform map index
- **[docs/maps/FEATURE_MAP.md](docs/maps/FEATURE_MAP.md)** — Feature parity matrix (Phone, Tablet, Foldable)
- **[docs/maps/UI_MAP.md](docs/maps/UI_MAP.md)** — Scene and form-factor layout map
- **[docs/maps/INTERACTION_MAP.md](docs/maps/INTERACTION_MAP.md)** — Ground-truth IA and interaction specification
- **[docs/maps/ENGINE_MAP.md](docs/maps/ENGINE_MAP.md)** — Shared native engines and performance budgets

## Quick Start: Building & Testing

### Repository Guardrails

```bash
python3 tool/check_maps.py
python3 tool/review_lint.py
python3 tool/sync_cmermaid.py --check
python3 tool/scrub_public.py . --commits HEAD --scan-binaries
```

### Native iOS / iPadOS (Unsigned Simulator Build)

Requires macOS with **Xcode 26+** (**Xcode 26.3+** on GitHub Actions `macos-15` for iOS 26 SDK APIs) and [XcodeGen](https://github.com/yonaskolb/XcodeGen) for unsigned Simulator builds, or **Xcode 27.2+** (Swift 6.4+) for optional iOS 27 SDK APIs (`UINavigationItem.navigationBarMinimization` and `UIBarButtonItem.visibilityPriority` are `#if compiler(>=6.4)` guarded). No Apple Developer Team is required for Simulator builds:

```bash
bash native-ios/tool/checks.d/10-package-graph.sh
bash native-ios/tool/checks.d/31-app-assets-parity.sh
bash native-ios/tool/checks.d/66-extension-ids.sh
bash native-ios/tool/checks.d/66-extensions-kit.sh
bash native-ios/tool/checks.d/79-l10n-coverage.sh

(cd native-ios && xcodegen generate)
xcodebuild -project native-ios/Shinphony.xcodeproj \
  -scheme Shinphony \
  -destination 'generic/platform=iOS Simulator' \
  CODE_SIGNING_ALLOWED=NO \
  build
```

For physical device signing, copy `native-ios/Config/Local.xcconfig.example` to `native-ios/Config/Local.xcconfig` (git-ignored) and configure your own team and bundle identifier.

### Native Android

Requires JDK 17, Android SDK 36, build-tools 36.0.0, and NDK r28 (`28.2.13676358`).

By default, Android builds in **pure-FOSS AGPLv3 mode** (`shinphony.enableFcm=false`) with **zero** `com.google.firebase:firebase-messaging` or `com.google.android.gms:play-services-*` dependencies:

```bash
bash native-android/tool/check.sh
cd native-android
./gradlew :platform:push:testDebugUnitTest :feature:settings:testDebugUnitTest :app:testDebugUnitTest :native:markdown:testDebugUnitTest :core:screen-proto:test :app:assembleDebug
```

**Optional FCM push build** (used by Potafree LLC's official Google Play release, or self-hosted forks supplying their own Firebase project): enable Firebase Cloud Messaging by passing `-Pshinphony.enableFcm=true` or providing an untracked config via `SHINPHONY_FIREBASE_CONFIG=/path/to/google-services.json` / `-Pshinphony.firebaseConfig=...`:

```bash
cd native-android
./gradlew -Pshinphony.enableFcm=true :platform:push:testDebugUnitTest :app:testDebugUnitTest
```

### Shinphony Hook (`hook/`)

Requires Go (see `hook/go.mod`):

```bash
cd hook
go vet ./...
go test -short -race -timeout 300s -skip 'TestGeneratedScenarios|TestGeneratedLessons|TestGeneratedResolved$|TestLabReplayRecorded' ./...
```

## Licensing & Trademarks

- **Root monorepo:** [GNU Affero General Public License v3.0 or later (AGPL-3.0-or-later)](LICENSE)
- **`hook/` subtree:** [Apache License 2.0](hook/LICENSE) (see [hook/NOTICE](hook/NOTICE))
- **Vendored `CMermaid`:** [Mozilla Public License 2.0 (MPL-2.0)](native-ios/Packages/ShinMarkdown/Sources/CMermaid/LICENSE)
- **Bundled fonts & third-party libraries:** Separate works under their upstream licenses; see [NOTICE](NOTICE) and `assets/fonts/LICENSES/`.
- **Trademarks:** **"Potafree"**, **"Shinphony"**, **"Shinphony Hook"**, app icons, logos, marketing screenshots, and `net.potafree.*` bundle/package identifiers are reserved trademarks of Potafree LLC and are **not** licensed under AGPL-3.0 or Apache-2.0. See [TRADEMARKS.md](TRADEMARKS.md).

## Contributing, Governance & Security

- Contributions are welcome under our [Contributor License Agreement](CLA.md). See [CONTRIBUTING.md](CONTRIBUTING.md) and [GOVERNANCE.md](GOVERNANCE.md).
- Report security issues privately per [SECURITY.md](SECURITY.md).
- Read our [Code of Conduct](CODE_OF_CONDUCT.md) and [Changelog](CHANGELOG.md).

## Supporting Shinphony

Shinphony is developed independently by **Potafree LLC**. If Shinphony saves you time, you can support ongoing development by:

- Downloading the official signed builds on the [Apple App Store](https://apps.apple.com/app/id6774558021) or [Android FOSS APK (GitHub Releases)](https://github.com/potafree/shinphony/releases/latest) (see <https://shinphony.app/download/>)
- Sponsoring the project on [GitHub Sponsors](https://github.com/sponsors/chux0519)
