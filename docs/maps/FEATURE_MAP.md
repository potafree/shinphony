# Shinphony Cross-Platform Feature Map (iOS ↔ Android)

Code-verified inventory generated from `native-ios/` (`Packages/`, `App/`, `Extensions/`), `native-android/` (36 active Gradle modules + 1 planned graph node `:core:kit-testing`), `docs/ui-atlas/page-map.json` (114 scenes), and `docs/ui-atlas/extensions-map.json` (5 surfaces / 37 states). Machine-readable source: [`feature-map.json`](feature-map.json).

**Total concrete user-facing features audited:** **80** across **10 domains**.

## Overall Form-Factor Scorecard

| Form Factor | Parity | Platform-Native | Gap | iOS-Only | Android-Only | Total |
|---|---:|---:|---:|---:|---:|---:|
| Phone (Compact `<600dp`) | 57 | 18 | 0 | 3 | 2 | 80 |
| Tablet (Medium/Expanded `>=600dp`) | 59 | 16 | 0 | 3 | 2 | 80 |
| Foldable (Book & Tabletop) | 60 | 15 | 0 | 3 | 2 | 80 |

## Per-Domain Scorecard (Phone / Tablet / Foldable)

| Domain | Total | Phone (P/PN/G/iO/aO) | Tablet (P/PN/G/iO/aO) | Foldable (P/PN/G/iO/aO) |
|---|---:|---:|---:|---:|
| `home` | 8 | 6 / 2 / 0 / 0 / 0 | 8 / 0 / 0 / 0 / 0 | 8 / 0 / 0 / 0 / 0 |
| `terminal` | 19 | 15 / 3 / 0 / 0 / 1 | 15 / 3 / 0 / 0 / 1 | 16 / 2 / 0 / 0 / 1 |
| `files` | 8 | 7 / 1 / 0 / 0 / 0 | 7 / 1 / 0 / 0 / 0 | 7 / 1 / 0 / 0 / 0 |
| `git` | 4 | 4 / 0 / 0 / 0 / 0 | 4 / 0 / 0 / 0 / 0 | 4 / 0 / 0 / 0 / 0 |
| `screen` | 6 | 5 / 1 / 0 / 0 / 0 | 5 / 1 / 0 / 0 / 0 | 5 / 1 / 0 / 0 / 0 |
| `settings` | 11 | 7 / 4 / 0 / 0 / 0 | 7 / 4 / 0 / 0 / 0 | 7 / 4 / 0 / 0 / 0 |
| `server` | 9 | 6 / 3 / 0 / 0 / 0 | 6 / 3 / 0 / 0 / 0 | 6 / 3 / 0 / 0 / 0 |
| `onboarding` | 5 | 3 / 1 / 0 / 1 / 0 | 3 / 1 / 0 / 1 / 0 | 3 / 1 / 0 / 1 / 0 |
| `notify` | 5 | 4 / 1 / 0 / 0 / 0 | 4 / 1 / 0 / 0 / 0 | 4 / 1 / 0 / 0 / 0 |
| `extensions` | 5 | 0 / 2 / 0 / 2 / 1 | 0 / 2 / 0 / 2 / 1 | 0 / 2 / 0 / 2 / 1 |

*Legend: `P` = parity, `PN` = platform-native, `G` = gap, `iO` = ios-only, `aO` = android-only.*

## Verified Android Repository Snapshot

- Gradle modules: **36** active (`native-android/settings.gradle.kts`) + **1** planned graph node (`:core:kit-testing` in `native-android/tool/module_graph.json`)
- Source files: **268** Kotlin main, **198** Kotlin test/androidTest (`185` unit + `13` androidTest), **21** Kotlin files using Roborazzi capture
- Power ledger (`native-android/tool/power_ledger.json`, AR15): **2 entries** (`PL-A01` demand-driven `AChoreographer`, `PL-A02` user-approved foreground-only `HostMonitorPoller`)
- Port ledger (`native-android/tool/port_ledger_android.csv`): **18 items** (`A01`–`A18`)
- Manifest flags (`AndroidManifest.xml`): `android:enableOnBackInvokedCallback="true"`, `configChanges="orientation|screenSize|screenLayout|smallestScreenSize|uiMode|density|keyboard|keyboardHidden"`

## Wave 11 Full Parity Closure (Zero Gaps Across Phone, Tablet, Foldable)

Wave 11.0, 11A, 11B, 11C, and 11.2 closed **all remaining Phone, Tablet, and Foldable gaps (`G = 0` across all three form factors)** and promoted four previously iOS-only features (`terminal.custom-keybar-action-editor`, `terminal.composer-and-image-editor`, `terminal.hc-lazy-history`, `onboarding.openssh-import`) to full cross-form-factor parity (`P/P/P`), registering **15** new Tier A Roborazzi scenes in [`ui-map-android.json`](ui-map-android.json). Physical device posture and hardware input verification remain tracked for Tier B/C acceptance.

## Full Feature Catalog by Domain

### `home`

| ID | Title | Phone | Tablet | Foldable | iOS Packages | Android Modules | Notes |
|---|---|---|---|---|---|---|---|
| `home.continue-working-grid` | Continue Working Card Grid | `parity` | `parity` | `parity` | `HomeUI` | `:feature:home`, `:core:inventory` | Wave 9A: 2 columns on portrait, 4 on landscape, one inside Book dashboard pane; host renders at all three widths. |
| `home.needs-you-carousel` | Needs You Priority Section | `parity` | `parity` | `parity` | `HomeUI` | `:feature:home`, `:core:inventory` | Wave 9A: persistent wide sidebar and Needs You grid, with exact Book hinge clearance and shared mouse context actions. |
| `home.computers-sidebar-groups` | Computers & Conversation Tree | `parity` | `parity` | `parity` | `HomeUI`, `Sessions` | `:feature:home`, `:core:inventory` | Wave 9A: persistent wide sidebar and Needs You grid, with exact Book hinge clearance and shared mouse context actions. |
| `home.empty-welcome-hero` | Empty Home Welcome Hero | `parity` | `parity` | `parity` | `HomeUI`, `OnboardingUI` | `:feature:home`, `:platform:design-compose`, `:app` | Wave 9A/9W: readable hero or capped modal centered in widest unobstructed Book pane; horizontal Tabletop-specific placement remains pending device acceptance. |
| `home.quick-switcher-overlay` | Quick Switcher & Scrub Rail | `platform-native` | `parity` | `parity` | `HomeUI`, `TerminalScreen` | `:feature:home`, `:core:routing`, `:app` | Wave 9A/9W: readable hero or capped modal centered in widest unobstructed Book pane; horizontal Tabletop-specific placement remains pending device acceptance. |
| `home.session-rename` | Session Rename Overlay | `parity` | `parity` | `parity` | `HomeUI`, `ShinStore` | `:feature:home`, `:core:routing`, `:app` | Wave 9A/9W: readable hero or capped modal centered in widest unobstructed Book pane; horizontal Tabletop-specific placement remains pending device acceptance. |
| `home.new-session-sheet` | New Session Sheet | `parity` | `parity` | `parity` | `HomeUI` | `:feature:home`, `:core:models`, `:app` | Wave 11A/11W: dedicated NewSessionSheet with server/directory/tool preset selector, buildNewSessionCommand routing, tablet 560dp modal and Book hinge clearance. |
| `home.adaptive-two-pane-shell` | Adaptive 2-Pane Split Shell | `platform-native` | `parity` | `parity` | `AppShell`, `HomeUI` | `:app`, `:feature:home` | Wave 9: Home uses measured two panes, Files/Git and Settings have their own adaptive master/detail containers; the app supplies live hinge bounds. |

### `terminal`

| ID | Title | Phone | Tablet | Foldable | iOS Packages | Android Modules | Notes |
|---|---|---|---|---|---|---|---|
| `terminal.ghostty-vt-core` | Ghostty VT Emulation & DSR | `parity` | `parity` | `parity` | `TerminalCore`, `GhosttyVT` | `:native:ghostty-vt`, `:app` | Shared libghostty-vt core; JNI bridge handles DSR/CPR queries deterministically. |
| `terminal.demand-driven-renderer` | Demand-Driven 120Hz GPU Renderer | `platform-native` | `platform-native` | `platform-native` | `TerminalRenderer`, `TerminalUI` | `:native:terminal-gl` | Power ledger PL-A01: AChoreographer demand-driven VSYNC, 530ms blink inside 15s window, 0 draws when idle or power-save. |
| `terminal.ime-and-direct-input` | Composing & Direct IME Input | `parity` | `parity` | `parity` | `TerminalUI` | `:feature:terminal`, `:core:models` | Hardware Ctrl/Alt/Shift/Meta terminal sequences encoded via TerminalKeyEncoder. |
| `terminal.hardware-app-shortcuts` | Hardware Keyboard App Shortcuts | `platform-native` | `platform-native` | `platform-native` | `TerminalUI` | `:feature:terminal`, `:app` | Wave 9B/9W: app keyboard router preserves raw shell chords, uses PasteSafety, and routes local actions by destination. Find and Select All operate on visible terminal rows; full scrollback search and selection remain pending. |
| `terminal.keybar-and-locks` | Focus-Preserving Key Bar & Modifier Locks | `parity` | `parity` | `parity` | `TerminalScreen` | `:feature:terminal`, `:core:models`, `:app` | Wave 9B/9W: centered wide key groups, event-driven physical-keyboard slim rail and expanded Tabletop deck; modifier locks and paste/attachment actions preserved. |
| `terminal.keybar-reorder-settings` | Key Bar Customization & Reorder | `parity` | `parity` | `parity` | `TerminalScreen` | `:feature:terminal`, `:app` | Wave 9B/9W: wide modal caps at 560dp; app supplies Book geometry for pane-relative sheet and selection placement. |
| `terminal.custom-keybar-action-editor` | Custom Key Bar Action Editor | `parity` | `parity` | `parity` | `TerminalScreen` | `:feature:terminal`, `:core:models`, `:core:store`, `:app` | Wave 11B/11W: promoted from ios-only; CustomActionEditorSheet embedded in KeyBarReorderSheet with live chip preview, send-return toggle, Book hinge clearance, and persisted KeyBarConfig storage. |
| `terminal.appearance-sheet` | Terminal Appearance Sheet | `parity` | `parity` | `parity` | `TerminalScreen`, `SettingsUI` | `:feature:terminal`, `:app` | Wave 9B/9W: wide modal caps at 560dp; app supplies Book geometry for pane-relative sheet and selection placement. |
| `terminal.selection-and-cleanup-copy` | Selection, Paste Guard & Clean Up Copy | `parity` | `parity` | `parity` | `TerminalUI` | `:feature:terminal`, `:app` | Wave 9B/9W: wide modal caps at 560dp; app supplies Book geometry for pane-relative sheet and selection placement. |
| `terminal.buffer-links` | Interactive URL & File Link Overlay | `parity` | `parity` | `parity` | `TerminalUI` | `:feature:terminal`, `:app` | Wave 9B/9W: wide modal caps at 560dp; app supplies Book geometry for pane-relative sheet and selection placement. |
| `terminal.needs-you-capsule` | Needs You Floating Capsule | `parity` | `parity` | `parity` | `HomeUI`, `TerminalScreen` | `:feature:terminal`, `:app` | Wave 11B/11W: capped at 360dp on tablet and anchored inside widest unobstructed Book pane with zero vertical hinge overlap. |
| `terminal.read-hc-message-sheet` | Read <hc> Message Sheet | `parity` | `parity` | `parity` | `TerminalScreen`, `ShinHcFormat` | `:feature:terminal`, `:core:hc-format`, `:app`, `:native:markdown` | Wave 9B/9W: wide modal caps at 560dp; app supplies Book geometry for pane-relative sheet and selection placement. Wave 10: shared iOS CHcMessage C99 engine via :native:markdown. |
| `terminal.herdr-helper-tree` | Herdr Helper Tree & Lineage Peek | `parity` | `parity` | `parity` | `TerminalScreen`, `Sessions` | `:feature:files-git`, `:core:inventory`, `:core:models`, `:app` | Wave 11C/11W: inline HelperTreePeekBar plus adaptive 2-pane HerdrHelpersSheet with lineage tree, transcript preview, jump/send actions, and exact Book hinge split. |
| `terminal.tabletop-foldable-frame` | Foldable Tabletop Split Frame | `platform-native` | `platform-native` | `parity` | `AppShell`, `TerminalScreen` | `:app`, `:feature:terminal` | Wave 9B/9W: event-driven WindowInfoTracker feeds the upper viewport and lower TerminalTabletopDeck; movable terminal composition preserves state during posture changes. |
| `terminal.mosh-udp-roaming` | Mosh UDP Roaming Transport | `parity` | `parity` | `parity` | `ShinMosh`, `Sessions` | `:core:mosh`, `:app` | Full pure-Kotlin Mosh wire/crypto/transport parity. |
| `terminal.voice-dictation` | Voice Dictation & Cloud Rewrite | `parity` | `parity` | `parity` | `ShinVoice`, `TerminalScreen` | `:app`, `:feature:terminal`, `:feature:settings`, `:core:models` | Wave 11B/11W: VoiceDictationBridge routes completed transcripts through in-window VoicePreviewSheet with raw/rewritten toggle, editable draft, rerecord, Book hinge clearance, and optional cloud rewrite. |
| `terminal.composer-and-image-editor` | Rich Composer, Attachment Picker & Image Editor | `parity` | `parity` | `parity` | `TerminalScreen` | `:feature:terminal`, `:core:files`, `:core:models`, `:app` | Wave 11B/11W: promoted from ios-only; SAF image picker routes to ImageAnnotatorAndQualitySheet (box/arrow/crop + Original/Balanced/Compact presets), renders via ImageAnnotationRenderer, and uploads via SftpAttachmentUploadBackend + UploadCapsuleView. |
| `terminal.hc-lazy-history` | hc Lazy History Overlay | `parity` | `parity` | `parity` | `TerminalScreen` | `:feature:files-git`, `:core:hc-format`, `:core:models`, `:app` | Wave 11C/11W: promoted from ios-only; HcHistorySheet parses <hc> logs with sender filters, clean copy, lazy Load Older pagination, and Book hinge clearance. |
| `terminal.local-sandbox` | Local Offline Terminal Sandbox | `android-only` | `android-only` | `android-only` | — | `:app` | Android-only utility launched via EXTRA_START_SANDBOX intent for offline verification. |

### `files`

| ID | Title | Phone | Tablet | Foldable | iOS Packages | Android Modules | Notes |
|---|---|---|---|---|---|---|---|
| `files.sftp-browser` | SFTP Remote File Browser | `parity` | `parity` | `parity` | `FilesUI`, `ShinFiles` | `:feature:files-git`, `:core:files`, `:app` | Wave 9C/9W: persistent browser + detail at >=700dp with large-font collapse; exact Book hinge split with controller state retained. |
| `files.create-rename-delete` | Create, Rename & Delete Entries | `parity` | `parity` | `parity` | `FilesUI`, `ShinFiles` | `:feature:files-git`, `:core:files`, `:app` | Wave 9C/9W: capped action cards and directory picker in adaptive file browser; Book pane geometry is supplied by app. |
| `files.directory-picker` | Remote Directory Picker | `parity` | `parity` | `parity` | `FilesUI` | `:feature:files-git`, `:app` | Wave 9C/9W: capped action cards and directory picker in adaptive file browser; Book pane geometry is supplied by app. |
| `files.code-preview-and-editor` | Code Preview, Line Highlight & Editor | `parity` | `parity` | `parity` | `FilesUI`, `ShinFiles` | `:feature:files-git`, `:core:markdown`, `:app` | Wave 9C/9W: persistent browser + detail at >=700dp with large-font collapse; exact Book hinge split with controller state retained. |
| `files.markdown-native-renderer` | Offline Markdown Viewer | `parity` | `parity` | `parity` | `FilesUI`, `ShinMarkdown` | `:feature:files-git`, `:core:markdown`, `:app`, `:native:markdown` | Wave 9C/9W: Markdown has a 640dp readable column and Book detail-pane placement; standalone Markdown Book placement is handled by app. Wave 10: shared iOS md4c C99 engine via :native:markdown. |
| `files.mermaid-diagram-fullscreen` | Mermaid Diagram Engine & Fullscreen | `parity` | `parity` | `parity` | `FilesUI`, `ShinMarkdown` | `:feature:files-git`, `:core:markdown`, `:app`, `:native:markdown` | Wave 9C/9W: Mermaid fullscreen remains within the preview pane in Book and within standalone Markdown Book pane; tablet canvas scales to available space. Wave 10: shared iOS CMermaid C99 engine via :native:markdown. |
| `files.image-and-pdf-preview` | Image & PDF Local Preview | `platform-native` | `platform-native` | `platform-native` | `FilesUI` | `:feature:files-git`, `:app` | Wave 9C/9W: native image/PdfRenderer previews share the persistent wide/Book detail pane. |
| `files.atomic-upload-capsule` | Atomic SFTP Transfers & Upload Capsule | `parity` | `parity` | `parity` | `ShinFiles`, `TerminalScreen` | `:feature:files-git`, `:core:files`, `:platform:network`, `:app` | Wave 11C/11W: atomic SFTP upload capsule capped at 360dp with UIDT background transfers and live Book hinge clearance. |

### `git`

| ID | Title | Phone | Tablet | Foldable | iOS Packages | Android Modules | Notes |
|---|---|---|---|---|---|---|---|
| `git.workspace-changes-and-staging` | Git Changes, Repo Switcher & Stage/Unstage | `parity` | `parity` | `parity` | `GitUI`, `ShinGit` | `:feature:files-git`, `:core:git`, `:app` | Wave 9C/9W: persistent Changes/History + Diff/Commit Detail panes with selected-row fill, actions and exact Book hinge split. |
| `git.diff-viewer` | Multi-Hunk Unified Diff Viewer | `parity` | `parity` | `parity` | `GitUI`, `ShinGit` | `:feature:files-git`, `:core:git`, `:app` | Wave 9C/9W: persistent Changes/History + Diff/Commit Detail panes with selected-row fill, actions and exact Book hinge split. |
| `git.commit-history-and-detail` | Commit History & Commit Detail | `parity` | `parity` | `parity` | `GitUI`, `ShinGit` | `:feature:files-git`, `:core:git`, `:app` | Wave 9C/9W: persistent Changes/History + Diff/Commit Detail panes with selected-row fill, actions and exact Book hinge split. |
| `git.posix-and-windows-channel` | POSIX & Windows Remote Git Channel | `parity` | `parity` | `parity` | `ShinGit` | `:core:git` | Cross-platform protocol layer parity. |

### `screen`

| ID | Title | Phone | Tablet | Foldable | iOS Packages | Android Modules | Notes |
|---|---|---|---|---|---|---|---|
| `screen.hevc-udp-handoff` | HEVC Video Decoder & TCP→UDP Handoff | `platform-native` | `platform-native` | `platform-native` | `ScreenUI` | `:native:screen-codec`, `:core:screen-proto`, `:feature:screen` | Golden vector verified cross-platform UDP crypto/FEC/handoff. |
| `screen.viewer-hud-and-toolbar` | Remote Screen HUD & Floating Toolbar | `parity` | `parity` | `parity` | `ScreenUI` | `:feature:screen`, `:app` | Wave 9D/9W: wide tablet dock, Book-aware controls, and Tabletop split with video/HUD above the hinge and trackpad, KeyStrip and controls below. |
| `screen.touch-gestures-and-magnifier` | Trackpad, Direct Touch & HD Region Zoom | `parity` | `parity` | `parity` | `ScreenUI` | `:feature:screen`, `:core:screen-proto`, `:app` | Wave 9D: direct and trackpad gestures plus hover, secondary-click and wheel forwarding. |
| `screen.key-strip` | Remote Desktop Key Strip | `parity` | `parity` | `parity` | `ScreenUI` | `:feature:screen`, `:app` | Wave 9D/9W: wide tablet dock, Book-aware controls, and Tabletop split with video/HUD above the hinge and trackpad, KeyStrip and controls below. |
| `screen.quality-sheet` | Quality Presets & UDP Fast Path Sheet | `parity` | `parity` | `parity` | `ScreenUI` | `:feature:screen`, `:core:screen-proto`, `:app` | Wave 9D/9W: 560dp wide modal cap and Book hinge-aware placement. |
| `screen.host-status-setup-sheet` | Hook Host Status & Setup Guide Sheet | `parity` | `parity` | `parity` | `ScreenUI` | `:feature:screen`, `:app` | Wave 9D/9W: 560dp wide modal cap and Book hinge-aware placement. |

### `settings`

| ID | Title | Phone | Tablet | Foldable | iOS Packages | Android Modules | Notes |
|---|---|---|---|---|---|---|---|
| `settings.root-hub` | Settings Root Hub | `parity` | `parity` | `parity` | `SettingsUI` | `:feature:settings`, `:app` | Wave 9D/9W: persistent Settings sidebar/detail on expanded or Book widths; readable 640dp content on medium widths and large-font fallback. |
| `settings.appearance-and-theme` | Appearance & Theme Mode | `parity` | `parity` | `parity` | `SettingsUI`, `ShinDesign` | `:feature:settings`, `:core:design`, `:platform:design-compose`, `:app` | Wave 9D/9W: persistent Settings sidebar/detail on expanded or Book widths; readable 640dp content on medium widths and large-font fallback. |
| `settings.language-picker` | In-App Language Picker (8 Locales) | `platform-native` | `platform-native` | `platform-native` | `SettingsUI`, `ShinL10n` | `:feature:settings`, `:app`, `:platform:l10n` | Wave 9D/9W: Android-native settings actions in wide or Book master/detail with readable content and nested detail navigation. |
| `settings.terminal-prefs` | Terminal Font, Palette & Frame Rate | `parity` | `parity` | `parity` | `SettingsUI` | `:feature:settings`, `:app` | Wave 9D/9W: persistent Settings sidebar/detail on expanded or Book widths; readable 640dp content on medium widths and large-font fallback. |
| `settings.notifications-and-preview` | Notifications & Privacy Preview Mode | `parity` | `parity` | `parity` | `SettingsUI` | `:feature:settings`, `:app` | Wave 9D/9W: persistent Settings sidebar/detail on expanded or Book widths; readable 640dp content on medium widths and large-font fallback. |
| `settings.push-relay-setup` | Push Relay & Host Registration Sheet | `platform-native` | `platform-native` | `platform-native` | `SettingsUI`, `ShinNotify` | `:feature:settings`, `:platform:push`, `:app` | Wave 9D/9W: Android-native settings actions in wide or Book master/detail with readable content and nested detail navigation. |
| `settings.security-and-biometrics` | Security & Biometric Unlock Policy | `platform-native` | `platform-native` | `platform-native` | `SettingsUI`, `ShinAuth` | `:feature:settings`, `:core:auth`, `:platform:storage`, `:app` | Wave 9D/9W: Android-native settings actions in wide or Book master/detail with readable content and nested detail navigation. |
| `settings.voice-cloud` | Voice Dictation & Cloud Endpoint Settings | `parity` | `parity` | `parity` | `SettingsUI`, `ShinVoice` | `:feature:settings`, `:app` | Wave 9D/9W: persistent Settings sidebar/detail on expanded or Book widths; readable 640dp content on medium widths and large-font fallback. |
| `settings.host-monitor` | Live Host Monitor & Sparklines | `parity` | `parity` | `parity` | `SettingsUI` | `:feature:files-git`, `:core:git`, `:app` | Wave 9C/9W: centered Bento monitor with four columns on landscape and independent Book columns; PL-A02 foreground poller unchanged. |
| `settings.support-diagnostics-and-licences` | Help, Support Diagnostics, Source Code & Open-Source Licences | `parity` | `parity` | `parity` | `SettingsUI` | `:feature:settings`, `:app` | Wave 9D/9W: persistent Settings sidebar/detail on expanded or Book widths; readable 640dp content on medium widths and large-font fallback. Includes neutral Source Code link (`https://github.com/potafree/shinphony`) in iOS Help & Privacy (`AppInfo.swift`) and Android Support & Diagnostics (`SupportDiagnosticsSheet.kt`). |
| `settings.background-keepalive` | Background Keep-Alive Policy | `platform-native` | `platform-native` | `platform-native` | `SettingsUI`, `ShinConnect` | `:core:connect`, `:platform:network` | Android enforces bounded event-driven shortService FGS grace (Android 14+ spec); no separate settings subpage yet. |

### `server`

| ID | Title | Phone | Tablet | Foldable | iOS Packages | Android Modules | Notes |
|---|---|---|---|---|---|---|---|
| `server.ssh-editor-form` | Add / Edit Computer (SSH Form) | `parity` | `parity` | `parity` | `ServerUI`, `ShinConnect` | `:feature:onboarding`, `:core:connect`, `:app` | Wave 9A/9W: centered readable server form inside Onboarding Book pane; tablet host evidence available. |
| `server.proxy-jump` | ProxyJump / Jump Host Chaining | `platform-native` | `platform-native` | `platform-native` | `ServerUI`, `ShinConnect` | `:native:ssh`, `:core:connect`, `:feature:onboarding`, `:app` | Wave 9A/9W: inline JumpHostGroupedPicker and libssh2 jump tunneling inside the centered adaptive ServerFormScreen. |
| `server.delete-confirmation` | Delete Computer Confirmation | `parity` | `parity` | `parity` | `ServerUI` | `:feature:onboarding`, `:app` | Wave 9A/9W: adaptive modal card with Book hinge geometry supplied by app/OnboardingScreen. |
| `server.connection-failure-diagnosis` | Connection Failure Diagnostics Overlay | `parity` | `parity` | `parity` | `ServerUI`, `ShinConnect` | `:feature:onboarding`, `:app` | Wave 9A/9W: adaptive modal card with Book hinge geometry supplied by app/OnboardingScreen. |
| `server.device-ssh-keys` | Device SSH Keys List & Detail | `platform-native` | `platform-native` | `platform-native` | `ServerUI`, `ShinAuth` | `:feature:settings`, `:core:auth`, `:app` | Wave 9D/9W: Android Keystore key management inside Settings master/detail and nested Book detail pane. |
| `server.ssh-key-import` | Import SSH Private Key | `parity` | `parity` | `parity` | `ServerUI`, `ShinAuth` | `:feature:settings`, `:app` | Wave 9D/9W: nested Settings detail within Book or expanded right pane. |
| `server.tofu-host-key-trust` | TOFU Host Key Confirmation & Changed-Key Refusal | `parity` | `parity` | `parity` | `ServerUI`, `ShinConnect` | `:app`, `:core:connect`, `:platform:design-compose` | Wave 11W: ShinAdaptiveModalCard wrapper with live Book hinge clearance (zero overlap with vertical fold crease). |
| `server.known-hosts` | Known Hosts Management | `parity` | `parity` | `parity` | `ServerUI`, `ShinConnect` | `:feature:settings`, `:app` | Wave 9D/9W: nested Settings detail within Book or expanded right pane. |
| `server.ssh-libssh2-transport` | SSH Session, Exec, SFTP & Lease Pool | `platform-native` | `platform-native` | `platform-native` | `ShinConnect`, `ShinSSH` | `:native:ssh`, `:core:connect` | Android uses libssh2 JNI; iOS uses ShinSSH (Swift). |

### `onboarding`

| ID | Title | Phone | Tablet | Foldable | iOS Packages | Android Modules | Notes |
|---|---|---|---|---|---|---|---|
| `onboarding.qr-scanner` | QR Pairing Scanner | `platform-native` | `platform-native` | `platform-native` | `OnboardingUI` | `:feature:onboarding`, `:app` | Wave 9A/9W: native CameraX scanner inside 640dp readable container and widest unobstructed Book pane. |
| `onboarding.pairing-sas-relay` | Pairing Relay & SAS Verification Sheet | `parity` | `parity` | `parity` | `OnboardingUI`, `ShinPairing` | `:feature:onboarding`, `:core:pairing`, `:app` | Wave 9A/9W: adaptive modal card with Book hinge geometry supplied by app/OnboardingScreen. |
| `onboarding.connected-sheet` | Post-Pair Connected Summary Sheet | `parity` | `parity` | `parity` | `OnboardingUI` | `:feature:onboarding`, `:app` | Wave 11A/11W: post-pair and new-server ConnectedSummarySheet with notification primer handoff, Open Terminal and Done actions, adaptive modal card and Book hinge clearance. |
| `onboarding.openssh-import` | OpenSSH Config Import | `parity` | `parity` | `parity` | `OnboardingUI` | `:feature:onboarding`, `:core:models`, `:app` | Wave 11.0/11A/11W: promoted from ios-only; OpenSshConfigParser + OpenSshImportSheet wired into OnboardingScreen and SAF file picker with batch ServerRepository import and Book hinge clearance. |
| `onboarding.migration-recovery` | Legacy Store Migration & Recovery | `ios-only` | `ios-only` | `ios-only` | `MigrationUI`, `ShinStore` | — | iOS legacy upgrade path only; greenfield Android app has no legacy store to migrate. |

### `notify`

| ID | Title | Phone | Tablet | Foldable | iOS Packages | Android Modules | Notes |
|---|---|---|---|---|---|---|---|
| `notify.e2e-encrypted-push` | End-to-End Encrypted Push Pipeline | `platform-native` | `platform-native` | `platform-native` | `ShinNotify`, `ShinShared` | `:core:notify`, `:platform:push` | APNs NotificationServiceExtension (iOS) vs FCM ShinphonyFirebaseMessagingService (Android) sharing identical crypto/privacy contract. |
| `notify.permission-primer` | Notification Permission Primer Overlay | `parity` | `parity` | `parity` | `NotifyUI` | `:app`, `:platform:push`, `:platform:design-compose` | Wave 11W: ShinAdaptiveModalCard wrapper with live Book hinge clearance and post-pair ConnectedSummarySheet handoff. |
| `notify.agent-question-panel` | Agent Question Panel Overlay | `parity` | `parity` | `parity` | `NotifyUI` | `:app`, `:platform:push`, `:core:notify`, `:platform:design-compose` | Wave 11W: ShinAdaptiveModalCard wrapper with live Book hinge clearance (zero overlap with vertical fold crease). |
| `notify.foreground-presence-dedupe` | Foreground Presence & Delivered Sweep | `parity` | `parity` | `parity` | `NotifyUI`, `ShinNotify` | `:core:notify` | Event-driven foreground presence tracker. |
| `notify.deep-link-tap-routing` | Notification Deep-Link Routing | `parity` | `parity` | `parity` | `NotifyUI` | `:app`, `:platform:push` | Handled via onNewIntent + ShinphonyAppCoordinator deep-link router. |

### `extensions`

| ID | Title | Phone | Tablet | Foldable | iOS Packages | Android Modules | Notes |
|---|---|---|---|---|---|---|---|
| `extensions.live-activity-and-updates` | Live Activity / Live Update Notifications | `platform-native` | `platform-native` | `platform-native` | `ShinShared` | `:core:notify`, `:platform:push` | Privacy-aware board/private modes match extensions-map.json contract. |
| `extensions.host-pulse-widget` | Host Pulse Home-Screen Widget | `platform-native` | `platform-native` | `platform-native` | `ShinShared` | `:core:notify`, `:platform:push` | iOS provides 5 WidgetKit families (Small/Medium/Rectangular/Circular/Inline); Android provides AppWidgetProvider. |
| `extensions.dynamic-island` | Dynamic Island Compact & Expanded | `ios-only` | `ios-only` | `ios-only` | `ShinShared` | — | Apple Dynamic Island hardware surface; Android equivalent is status-bar Live Update chip (covered by extensions.live-activity-and-updates). |
| `extensions.watch-smart-stack` | Watch Smart Stack Complication | `ios-only` | `ios-only` | `ios-only` | `ShinShared` | — | No Wear OS module in native-android. |
| `extensions.baseline-profile` | Startup Baseline Profile & Benchmarks | `android-only` | `android-only` | `android-only` | — | `:baselineprofile` | Android ART AOT optimization module; no iOS analogue required. |
