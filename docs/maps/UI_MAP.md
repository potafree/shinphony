# Shinphony Cross-Platform UI & Adaptive Layout Map

Visual-architecture contract aligning `native-ios` (iPhone / iPad / iPhone Duo) and `native-android` (Phone / Tablet Portrait & Landscape / Foldable Book & Tabletop) across one shared breakpoint, posture, and presentation grammar. Machine-readable scene matrix: [`ui-map-android.json`](ui-map-android.json).

## 1. Canonical Form-Factor Breakpoints & Test Profiles

Note: Android covers **4 form-factor classes** via **5 canonical Roborazzi test profiles** (Foldable splits into Book vertical hinge and Tabletop horizontal hinge).

| Profile ID | Class | Dimensions | Hinge / `FoldingFeature` | Breakpoint | iOS Counterpart |
|---|---|---|---|---|---|
| `phone-portrait` | `compact` | `393×852dp` (`xxhdpi`) | None (`FLAT`) | `<600dp` | iphone (portrait) |
| `tablet-portrait` | `medium` | `820×1180dp` (`xhdpi`) | None (`FLAT`) | `600-839dp` | ipad (portrait) |
| `tablet-landscape` | `expanded` | `1180×820dp` (`xhdpi`) | None (`FLAT`) | `>=840dp` | ipad (landscape) |
| `foldable-book` | `foldable-book` | `840×700dp` (`xxhdpi`) | Vertical `x=408..432dp` (`24dp`, `BOOK`) | `>=840dp + vertical hinge` | duo (book unfolded) |
| `foldable-tabletop` | `foldable-tabletop` | `700×840dp` (`xxhdpi`) | Horizontal `y=408..432dp` (`24dp`, `TABLETOP`) | `600-839dp + horizontal hinge` | duo (tabletop flex) |

### Breakpoint Rules
1. **Compact (`<600dp`) — Phone Portrait:** Single-pane full-bleed stack. Bottom-aligned/in-window sheets cover the lower viewport or full screen. 48dp minimum touch targets (`ShinSpacing.androidTouch`).
2. **Medium (`600–839dp`) — Tablet Portrait / Unfolded Square:**
   - **Home** activates `HomeWideTwoPaneLayout` (`300dp` sidebar + flexible dashboard pane — implemented in `HomeScreen.kt:413`).
   - **Forms / Settings / Single-pane sheets** center inside a readable max-width column (`SettingsReadableMaxWidth = 640dp` / `ShinReadableWidth = 640dp` for settings and forms; `480–560dp` for modals/pickers; `420–560dp` for confirmations).
3. **Expanded (`>=840dp`) — Tablet Landscape / Desktop Window:**
   - True 2-pane master-detail splits are active for **Home**, **Files** (`>=700dp`, `FilesBrowserSheet.kt:695`), **Git** (`>=700dp`, `GitWorkspaceSheet.kt:354`), and **Settings** (`SettingsScreen.kt:222-230`).
   - **Host Monitor** expands Bento cards into a **4-column** grid (`maxContentWidth = 1120dp`, `HostMonitorSheet.kt:198-199`).
4. **Foldable (`FoldingFeature` via event-driven `WindowInfoTracker`, ZERO polling):**
   - **`BOOK` (vertical separating or `HALF_OPENED` hinge):** Split seam snaps strictly to `[hingeLeftPx, hingeRightPx]` with a non-interactive monochrome crease clearance band (`>=24dp` rendered or actual hinge width). Center-placed dialogs must NEVER straddle the crease — anchor to the widest pane (usually right pane for secondary inspectors, or left/right per `ShellFold.widestSlot`).
   - **`TABLETOP` (horizontal `HALF_OPENED` hinge):** Live viewport content (Terminal, Remote Screen) stays strictly above `hingeTopPx`; interactive controls (KeyBar, Voice pill, Screen toolbar & key strip) stay strictly below `hingeBottomPx` with a `>=12dp` (actual `24dp` in test profile) hinge clearance band. Lower-deck IME produces **0px resize** on the upper terminal (`FoldablePostureCalculator.computeTerminalImeOverlapPx`).

## 2. Per-Domain Adaptive Layout Matrix

| Domain | Compact (`<600dp`) | Medium (`600–839dp`) | Expanded (`>=840dp`) | Foldable `BOOK` | Foldable `TABLETOP` |
|---|---|---|---|---|---|
| **Home** | Single scroll: Needs You `LazyRow` → 2-col Continue Working (capped) → Pinned/Working → Computers | **Live:** 300dp sidebar (`HomeScreen.kt:413`) + dashboard 2-col grids | **Live:** 300dp sidebar + adaptive `1–5` col Continue Working grid (`HomeScreen.kt:153,566,651`) | **Live:** Sidebar=`hingeLeftDp` + `home-book-hinge-gap` + dashboard pane | Standard flat/stacked layout; empty hero centered above crease |
| **Terminal** | Full-bleed GL surface + TopBar + KeyBar + bottom IME | Full-bleed GL surface + centered KeyBar max 640dp | **Live:** Full-bleed GL surface + destination-aware hardware shortcuts (`MainActivity.kt:1178`) | **Live:** Full-bleed terminal + pane-aware modals, Helper sheet & QuickSwitcher clear of Book hinge | **Live:** Upper terminal strictly `< hingeTopPx` · monochrome hinge band · Lower `TerminalTabletopDeck` (`> hingeBottomPx`) |
| **Files** | Single pane Browser → pushes Preview/Editor/Markdown | **Live:** Adaptive 2-pane (`>=700dp`, `FilesGitAdaptive.kt:31-32`); single-pane `fillMaxSize()` below `700dp` (`FilesBrowserSheet.kt:716-720`) with `640dp` `MarkdownViewerSheet` | **Live:** 2-pane split — `320–360dp` Browser (left) + Preview/Editor/Markdown `640dp` readable column (right) | **Live:** Browser left of crease · Preview/Editor right of crease (`FilesBrowserSheet.kt:695`) | Upper Preview/Editor · Lower scroll/action controls *(Optional)* |
| **Git** | Single pane Changes/History → pushes Diff/Commit Detail | **Live:** Adaptive 2-pane (`>=700dp`, `FilesGitAdaptive.kt:31-32`); single-pane `fillMaxSize()` list/detail below `700dp` or at large font scale (`MainActivity.kt:1616-1621`, `GitWorkspaceSheet.kt:352-365`) | **Live:** 2-pane split — `300–400dp` Changes/History (left) + Multi-hunk Diff/Commit Detail (right) | **Live:** Changes/History left of crease · Diff right of crease (`GitWorkspaceSheet.kt:354`) | Standard stacked view |
| **Host Monitor** | Single/2-column Bento cards + sparklines (`1` col at `fontScale >= 1.5f`) | **Live:** 2-column Bento grid centered max `640dp` | **Live:** 4-column Bento grid centered max `1120dp` (`HostMonitorSheet.kt:198-199`) | **Live:** Independent Book columns clear of vertical crease | Upper CPU/Mem/GPU sparklines · Lower process list *(Optional)* |
| **Remote Screen** | Full-bleed HEVC surface + HUD capsule + floating toolbar + key strip | Full-bleed HEVC surface + centered toolbar/key strip | **Live:** Full-bleed HEVC surface + physical keyboard/mouse forwarding + wide dock & capped modals (`560dp`) | **Live:** Full-bleed HEVC canvas; HUD, Status/Quality sheets & controls clear of vertical crease | **Live:** Remote desktop strictly above hinge · Trackpad, control dock & KeyStrip strictly below hinge |
| **Settings** | Single-pane pushed subpages | **Live:** Single-pane centered `SettingsReadableMaxWidth = 640dp` | **Live:** 2-pane split — `320dp` Settings Root (left) + Active Subpage max `640dp` (right, `SettingsScreen.kt:222-230`) | **Live:** Root left of crease · Subpage right of crease (`SettingsTwoPaneLayout`) | Standard stacked settings |
| **Onboarding & Server** | Full-screen QR scanner / full-width ServerForm | **Live:** Centered readable `ServerFormScreen` (`ShinReadableWidth`); adaptive QR scan container | **Live:** Centered readable `ServerFormScreen` + `560dp` adaptive SAS/Connected/Import sheets | **Live:** Centered in widest unobstructed pane (never straddles vertical crease) | QR/SAS summary above crease · controls/manual fallback below *(Optional)* |

## 3. Sheet vs Centered Dialog vs Popover Rules (Cross-Platform)

Android enforces a **zero child-window rule** for terminal-coexisting overlays (`Box` overlays instead of `Popup`/`Dialog`/`ModalBottomSheet`) so IME focus and `TerminalInputConnection` are never disrupted. On iOS, UIKit uses `UISheetPresentationController`, `UIPopoverPresentationController`, and `ShinAdaptivePanelLayout` (`maxWidth = 440pt`, `maxHeight = min(680, areaHeight * 0.85)`).

| Presentation Class | Phone (`<600dp`) | Tablet (`>=600dp`) | Foldable `BOOK` | Examples & Current Android Status |
|---|---|---|---|---|
| **Anchored Compact Menu / Popover** | Anchored `DropdownMenu` near trigger | Anchored `DropdownMenu` (`196–264dp` wide) — **never** full-width sheet | Anchored inside same pane as trigger; never crosses crease | Terminal `⋯` More menu (**Live**), Home `+` menu (**Live**), Files Sort/`+`/Context menus (**Live**), Git Repo/More menus (**Live**) |
| **Confirmation / Trust Dialog** | Bottom/centered in-window `Box` card w/ scrim | Centered in-window `Box` card, `widthIn(max = 420–560dp)` | Centered inside widest pane (avoid crease) | **Live:** `DeleteComputerOverlay`, `SessionRenameOverlay`, `ConnectionFailureOverlay`, `TofuHostKeyOverlay`, `NotificationPermissionPromptOverlay`, `QuestionPanelOverlay` (`ShinAdaptiveModalCard` with Book hinge clearance) |
| **Inspector / Picker Sheet** | Full-width or large bottom in-window sheet | Centered floating dialog `widthIn(max = 480–560dp)` (or popover near button on iPad) | Docked in right pane / widest pane (`<=560dp`) | **Live:** `QuickSwitcherOverlay` (`480dp`, `QuickSwitcherOverlay.kt:133-135`), `PairingVerificationSheet` (`520dp`), `ScreenHostStatusSheet`, `ScreenQualitySheet`, Terminal sheets (`Appearance`, `KeyBarReorder`, `ReadMessage`, `CleanUpCopy`, `LinkOverlay`, `PasteConfirm`), and `DirectoryPickerSheet` (`520–560dp` cap + Book pane geometry) |
| **Form / Editor Modal** | Full-screen sheet | Centered readable form card, `widthIn(max = 600–640dp)` | Centered in widest pane or 2-pane detail | **Live:** `SettingsScreen` (`640dp`), `ServerFormScreen` (`ShinReadableWidth`), `MarkdownViewerSheet` (`640dp` readable column) |
| **Workspace Tool (Files / Git / Host Monitor)** | Full-screen overlay | Medium: adaptive 2-pane (`>=700dp`) / `640dp` centered · Expanded: **2-pane split / 4-col Bento** | Split at `hingeLeftPx` + `hingeWidthPx` | **Live:** `FilesBrowserSheet` (`FilesBrowserSheet.kt:695`), `GitWorkspaceSheet` (`GitWorkspaceSheet.kt:354`), and `HostMonitorSheet` (`HostMonitorSheet.kt:198`) |
| **Transient Status Capsule** | Top/bottom floating pill | Top/bottom floating pill `widthIn(max = 360dp)` | Aligned inside active pane (avoid crease) | `NeedsYouCapsuleOverlay` (`360dp`), `UploadCapsuleView` (`360dp`) |

## 4. Android Roborazzi ↔ iOS `page-map.json` Coverage Summary

- **Canonical profiles:** 5
- **Mapped Android scenes:** 88 (86 linked to iOS `page-map.json` scene IDs)
- **With existing Roborazzi test:** 82
- **Needing new Roborazzi test:** 6 (`SessionRenameOverlay`, `HelperTreePeekBar`, `LicensesSheet`, `TofuHostKeyOverlay`, `NotificationPermissionPromptOverlay`, `QuestionPanelOverlay`)

| Scene ID | Domain | iOS `page-map.json` ID | Android Module | Composable | Existing Roborazzi Test | Required Form Factors |
|---|---|---|---|---|---|---|
| `android-home-dashboard` | `home` | `home-dashboard` | `:feature:home` | `HomeScreen` | `HomeRoborazziRenderTest` | phone-portrait, tablet-portrait, tablet-landscape, foldable-book, foldable-tabletop |
| `android-home-tablet-2pane` | `home` | `home-dashboard` | `:feature:home` | `HomeScreen` | `HomeRoborazziRenderTest` | tablet-portrait, tablet-landscape, foldable-book |
| `android-home-empty` | `home` | `home-empty` | `:feature:home` | `HomeScreen` | `HomeRoborazziRenderTest` | phone-portrait, tablet-portrait, tablet-landscape, foldable-book |
| `android-home-quick-switcher` | `home` | `home-session-switcher` | `:feature:home` | `QuickSwitcherOverlay` | `HomeRoborazziRenderTest` | phone-portrait, tablet-portrait, tablet-landscape, foldable-book |
| `android-home-session-rename` | `home` | `home-session-switcher` | `:feature:home` | `SessionRenameOverlay` | **MISSING** | phone-portrait, tablet-portrait, tablet-landscape, foldable-book |
| `android-terminal-active` | `terminal` | `terminal-active` | `:feature:terminal` | `TerminalWorkspaceOverlay` | `TerminalWave8BParityTest` | phone-portrait, tablet-portrait, tablet-landscape, foldable-book, foldable-tabletop |
| `android-terminal-foldable-tabletop` | `terminal` | `terminal-active` | `:app` | `FoldableTabletopTerminalFrame` | `FoldableTabletopRoborazziTest` | foldable-tabletop |
| `android-terminal-more-menu` | `terminal` | `terminal-active` | `:feature:terminal` | `TerminalWorkspaceOverlay` | `TerminalWave8BParityTest` | phone-portrait, tablet-portrait, tablet-landscape, foldable-book |
| `android-terminal-capsule` | `terminal` | `terminal-capsule` | `:feature:terminal` | `NeedsYouCapsuleOverlay` | `TerminalWave8BParityTest` | phone-portrait, tablet-portrait, tablet-landscape, foldable-book, foldable-tabletop |
| `android-terminal-appearance-sheet` | `terminal` | `settings-terminal` | `:feature:terminal` | `TerminalAppearanceSheet` | `TerminalWave8BParityTest` | phone-portrait, tablet-portrait, tablet-landscape, foldable-book |
| `android-terminal-keybar-settings-sheet` | `terminal` | `terminal-keybar-settings` | `:feature:terminal` | `KeyBarReorderSheet` | `TerminalWave8BParityTest` | phone-portrait, tablet-portrait, tablet-landscape, foldable-book |
| `android-terminal-cleanup-copy-sheet` | `terminal` | `terminal-cleanup-copy` | `:feature:terminal` | `SelectionActionOverlay` | `TerminalWave8BParityTest` | phone-portrait, tablet-portrait, tablet-landscape, foldable-book |
| `android-terminal-read-message-sheet` | `terminal` | `terminal-hc-inspect-sheet` | `:feature:terminal` | `ReadMessageSheet` | `TerminalWave8BParityTest` | phone-portrait, tablet-portrait, tablet-landscape, foldable-book |
| `android-terminal-link-overlay` | `terminal` | `terminal-active` | `:feature:terminal` | `TerminalLinkActionOverlay` | `TerminalWave8BParityTest` | phone-portrait, tablet-portrait, tablet-landscape, foldable-book |
| `android-terminal-selection-paste-overlay` | `terminal` | `terminal-active` | `:feature:terminal` | `PasteConfirmationOverlay` | `TerminalRoborazziRenderTest` | phone-portrait, tablet-portrait, tablet-landscape, foldable-book |
| `android-terminal-helper-tree-peek` | `terminal` | `terminal-herdr-helpers` | `:feature:files-git` | `HelperTreePeekBar` | **MISSING** | phone-portrait, tablet-portrait, tablet-landscape, foldable-book |
| `android-files-browser` | `files` | `files-browser-rich` | `:feature:files-git` | `FilesBrowserSheet` | `M8FilesGitRoborazziRenderTest` | phone-portrait, tablet-portrait, tablet-landscape, foldable-book |
| `android-files-create` | `files` | `files-create` | `:feature:files-git` | `FilesBrowserSheet` | `M8FilesGitRoborazziRenderTest` | phone-portrait, tablet-portrait, tablet-landscape, foldable-book |
| `android-files-directory-picker` | `files` | `files-directory-picker` | `:feature:files-git` | `DirectoryPickerSheet` | `M8FilesGitRoborazziRenderTest` | phone-portrait, tablet-portrait, tablet-landscape, foldable-book |
| `android-files-editor-code` | `files` | `files-preview-code-line-highlight` | `:feature:files-git` | `FilePreviewEditorSheet` | `M8FilesGitRoborazziRenderTest` | phone-portrait, tablet-portrait, tablet-landscape, foldable-book |
| `android-files-editor-editing` | `files` | `files-editor` | `:feature:files-git` | `FilePreviewEditorSheet` | `M8FilesGitRoborazziRenderTest` | phone-portrait, tablet-portrait, tablet-landscape, foldable-book |
| `android-files-markdown-mermaid` | `files` | `files-preview-markdown-rich` | `:feature:files-git` | `MarkdownViewerSheet` | `M8FilesGitRoborazziRenderTest` | phone-portrait, tablet-portrait, tablet-landscape, foldable-book |
| `android-files-mermaid-fullscreen` | `files` | `files-mermaid-fullscreen` | `:feature:files-git` | `MermaidFullscreenSheet` | `M8FilesGitRoborazziRenderTest` | phone-portrait, tablet-portrait, tablet-landscape, foldable-book, foldable-tabletop |
| `android-git-workspace-changes` | `git` | `git-workspace` | `:feature:files-git` | `GitWorkspaceSheet` | `M8FilesGitRoborazziRenderTest` | phone-portrait, tablet-portrait, tablet-landscape, foldable-book |
| `android-git-workspace-diff` | `git` | `git-workspace-diff-rich` | `:feature:files-git` | `GitWorkspaceSheet` | `M8FilesGitRoborazziRenderTest` | phone-portrait, tablet-portrait, tablet-landscape, foldable-book |
| `android-git-workspace-history` | `git` | `git-workspace-history` | `:feature:files-git` | `GitWorkspaceSheet` | `M8FilesGitRoborazziRenderTest` | phone-portrait, tablet-portrait, tablet-landscape, foldable-book |
| `android-git-commit-detail` | `git` | `git-workspace-history` | `:feature:files-git` | `GitCommitDetailSheet` | `M8FilesGitRoborazziRenderTest` | phone-portrait, tablet-portrait, tablet-landscape, foldable-book |
| `android-host-monitor` | `settings` | `settings-host-monitor` | `:feature:files-git` | `HostMonitorSheet` | `M8FilesGitRoborazziRenderTest` | phone-portrait, tablet-portrait, tablet-landscape, foldable-book |
| `android-screen-setup-ready` | `screen` | `screen-host-status-ready` | `:feature:screen` | `ScreenHostStatusSheet` | `ScreenRoborazziRenderTest` | phone-portrait, tablet-portrait, tablet-landscape, foldable-book |
| `android-screen-setup-windows` | `screen` | `screen-host-status-setup-gap` | `:feature:screen` | `ScreenHostStatusSheet` | `ScreenRoborazziRenderTest` | phone-portrait, tablet-portrait, tablet-landscape, foldable-book |
| `android-screen-viewer-toolbar` | `screen` | `screen-live-toolbar` | `:feature:screen` | `ScreenViewerOverlay` | `ScreenRoborazziRenderTest` | phone-portrait, tablet-portrait, tablet-landscape, foldable-book, foldable-tabletop |
| `android-screen-viewer-keystrip` | `screen` | `screen-live-keystrip-keyboard` | `:feature:screen` | `ScreenKeyStrip` | `ScreenRoborazziRenderTest` | phone-portrait, tablet-portrait, tablet-landscape, foldable-book, foldable-tabletop |
| `android-screen-quality-sheet` | `screen` | `screen-live-toolbar` | `:feature:screen` | `ScreenQualitySheet` | `ScreenRoborazziRenderTest` | phone-portrait, tablet-portrait, tablet-landscape, foldable-book |
| `android-settings-main` | `settings` | `settings-root` | `:feature:settings` | `SettingsScreen` | `SettingsRoborazziRenderTest` | phone-portrait, tablet-portrait, tablet-landscape, foldable-book |
| `android-settings-security` | `settings` | `settings-security` | `:feature:settings` | `SettingsScreen` | `SettingsRoborazziRenderTest` | phone-portrait, tablet-portrait, tablet-landscape, foldable-book |
| `android-settings-notifications` | `settings` | `settings-notifications` | `:feature:settings` | `SettingsScreen` | `SettingsRoborazziRenderTest` | phone-portrait, tablet-portrait, tablet-landscape, foldable-book |
| `android-settings-language` | `settings` | `settings-language` | `:feature:settings` | `LanguagePickerSheet` | `SettingsRoborazziRenderTest` | phone-portrait, tablet-portrait, tablet-landscape, foldable-book |
| `android-settings-ssh-keys` | `settings` | `server-device-keys` | `:feature:settings` | `SshKeysSheet` | `SettingsRoborazziRenderTest` | phone-portrait, tablet-portrait, tablet-landscape, foldable-book |
| `android-settings-push-setup` | `settings` | `settings-hook-host` | `:feature:settings` | `PushSetupSheet` | `SettingsRoborazziRenderTest` | phone-portrait, tablet-portrait, tablet-landscape, foldable-book |
| `android-settings-known-hosts` | `settings` | `server-known-hosts` | `:feature:settings` | `KnownHostsSheet` | `SettingsRoborazziRenderTest` | phone-portrait, tablet-portrait, tablet-landscape, foldable-book |
| `android-settings-voice-cloud` | `settings` | `settings-voice` | `:feature:settings` | `VoiceSettingsSheet` | `SettingsRoborazziRenderTest` | phone-portrait, tablet-portrait, tablet-landscape, foldable-book |
| `android-settings-diagnostics` | `settings` | `settings-support-diagnostics` | `:feature:settings` | `SupportDiagnosticsSheet` | `SettingsRoborazziRenderTest` | phone-portrait, tablet-portrait, tablet-landscape, foldable-book |
| `android-settings-licenses` | `settings` | `settings-licences` | `:feature:settings` | `LicensesSheet` | **MISSING** | phone-portrait, tablet-portrait, tablet-landscape, foldable-book |
| `android-server-editor` | `server` | `server-editor` | `:feature:onboarding` | `ServerFormScreen` | `OnboardingRoborazziRenderTest` | phone-portrait, tablet-portrait, tablet-landscape, foldable-book |
| `android-onboarding-pairing` | `onboarding` | `onboarding-pairing-install` | `:feature:onboarding` | `QrScannerScreen` | `OnboardingRoborazziRenderTest` | phone-portrait, tablet-portrait, tablet-landscape, foldable-book |
| `android-onboarding-sas-verify` | `onboarding` | `onboarding-pairing-sas` | `:feature:onboarding` | `PairingVerificationSheet` | `OnboardingRoborazziRenderTest` | phone-portrait, tablet-portrait, tablet-landscape, foldable-book |
| `android-server-connection-failure` | `server` | `server-connection-failure` | `:feature:onboarding` | `ConnectionFailureOverlay` | `OnboardingRoborazziRenderTest` | phone-portrait, tablet-portrait, tablet-landscape, foldable-book |
| `android-server-delete` | `server` | `server-delete` | `:feature:onboarding` | `DeleteComputerOverlay` | `OnboardingRoborazziRenderTest` | phone-portrait, tablet-portrait, tablet-landscape, foldable-book |
| `android-server-tofu-host-key` | `server` | `server-host-key-confirm` | `:app` | `TofuHostKeyOverlay` | **MISSING** | phone-portrait, tablet-portrait, tablet-landscape, foldable-book |
| `android-notify-permission-prompt` | `notify` | `notify-permission-prompt` | `:app` | `NotificationPermissionPromptOverlay` | **MISSING** | phone-portrait, tablet-portrait, tablet-landscape, foldable-book |
| `android-notify-question-panel` | `notify` | `notify-question-panel` | `:app` | `QuestionPanelOverlay` | **MISSING** | phone-portrait, tablet-portrait, tablet-landscape, foldable-book |
| `android-design-showcase` | `settings` | *(Android-only / internal)* | `:platform:design-compose` | `ShinTopBar` | `ShinDesignShowcaseRoborazziTest` | phone-portrait, tablet-portrait, tablet-landscape |
| `android-shell-render` | `home` | *(Android-only / internal)* | `:app` | `HomeScreen` | `ShellRenderTest` | phone-portrait |
| `android-home-tablet-portrait` | `home` | `home-dashboard` | `:feature:home` | `HomeScreen` | `HomeRoborazziRenderTest` | tablet-portrait |
| `android-home-tablet-landscape` | `home` | `home-dashboard` | `:feature:home` | `HomeScreen` | `HomeRoborazziRenderTest` | tablet-landscape |
| `android-home-book-hinge` | `home` | `home-dashboard` | `:feature:home` | `HomeScreen` | `HomeRoborazziRenderTest` | foldable-book |
| `android-server-editor-tablet-landscape` | `server` | `server-editor` | `:feature:onboarding` | `ServerFormScreen` | `OnboardingRoborazziRenderTest` | tablet-landscape |
| `android-onboarding-failure-tablet` | `server` | `server-connection-failure` | `:feature:onboarding` | `ConnectionFailureOverlay` | `OnboardingRoborazziRenderTest` | tablet-landscape |
| `android-terminal-tablet-landscape` | `terminal` | `terminal-active` | `:feature:terminal` | `TerminalWorkspaceOverlay` | `TerminalWave9BAdaptiveRoborazziTest` | tablet-landscape |
| `android-terminal-tablet-hw-keyboard` | `terminal` | `terminal-active` | `:feature:terminal` | `TerminalWorkspaceOverlay` | `TerminalWave9BAdaptiveRoborazziTest` | tablet-landscape |
| `android-terminal-tabletop-deck` | `terminal` | `terminal-active` | `:app` | `FoldableTabletopTerminalFrame` | `TerminalWave9BAdaptiveRoborazziTest` | foldable-tabletop |
| `android-terminal-appearance-tablet` | `terminal` | `settings-terminal` | `:feature:terminal` | `TerminalAppearanceSheet` | `TerminalWave9BAdaptiveRoborazziTest` | tablet-landscape |
| `android-files-2pane-tablet-landscape` | `files` | `files-browser-rich` | `:feature:files-git` | `FilesBrowserSheet` | `Wave9FilesGitRoborazziRenderTest` | tablet-landscape |
| `android-git-2pane-tablet-landscape` | `git` | `git-workspace-diff-rich` | `:feature:files-git` | `GitWorkspaceSheet` | `Wave9FilesGitRoborazziRenderTest` | tablet-landscape |
| `android-host-monitor-4col-tablet` | `settings` | `settings-host-monitor` | `:feature:files-git` | `HostMonitorSheet` | `Wave9FilesGitRoborazziRenderTest` | tablet-landscape |
| `android-files-book-hinge` | `files` | `files-browser-rich` | `:feature:files-git` | `FilesBrowserSheet` | `Wave9FilesGitRoborazziRenderTest` | foldable-book |
| `android-git-book-hinge` | `git` | `git-workspace-diff-rich` | `:feature:files-git` | `GitWorkspaceSheet` | `Wave9FilesGitRoborazziRenderTest` | foldable-book |
| `android-host-monitor-book-hinge` | `settings` | `settings-host-monitor` | `:feature:files-git` | `HostMonitorSheet` | `Wave9FilesGitRoborazziRenderTest` | foldable-book |
| `android-screen-tablet-landscape` | `screen` | `screen-live-toolbar` | `:feature:screen` | `ScreenViewerOverlay` | `ScreenRoborazziRenderTest` | tablet-landscape |
| `android-screen-book-hinge` | `screen` | `screen-live-toolbar` | `:feature:screen` | `ScreenViewerOverlay` | `ScreenRoborazziRenderTest` | foldable-book |
| `android-screen-tabletop` | `screen` | `screen-live-toolbar` | `:feature:screen` | `ScreenViewerOverlay` | `ScreenRoborazziRenderTest` | foldable-tabletop |
| `android-settings-2pane-tablet-landscape` | `settings` | `settings-root` | `:feature:settings` | `SettingsScreen` | `SettingsRoborazziRenderTest` | tablet-landscape |
| `android-settings-book-hinge` | `settings` | `settings-root` | `:feature:settings` | `SettingsScreen` | `SettingsRoborazziRenderTest` | foldable-book |
| `android-home-new-session-sheet` | `home` | `home-new-session` | `:feature:home` | `NewSessionSheet` | `NewSessionSheetRenderTest` | phone-portrait |
| `android-home-new-session-tablet` | `home` | `home-new-session` | `:feature:home` | `NewSessionSheet` | `NewSessionSheetRenderTest` | tablet-landscape |
| `android-onboarding-connected-summary-sheet` | `onboarding` | `onboarding-connected-sheet` | `:feature:onboarding` | `ConnectedSummarySheet` | `ConnectedAndOpenSshImportRenderTest` | phone-portrait |
| `android-onboarding-openssh-import-sheet` | `onboarding` | `onboarding-openssh-import` | `:feature:onboarding` | `OpenSshImportSheet` | `ConnectedAndOpenSshImportRenderTest` | phone-portrait |
| `android-onboarding-openssh-import-book` | `onboarding` | `onboarding-openssh-import` | `:feature:onboarding` | `OpenSshImportSheet` | `ConnectedAndOpenSshImportRenderTest` | foldable-book |
| `android-terminal-voice-preview-sheet` | `terminal` | `terminal-voice-preview` | `:feature:terminal` | `VoicePreviewSheet` | `Wave11TerminalProductivityRoborazziTest` | phone-portrait |
| `android-terminal-custom-action-editor` | `terminal` | `terminal-custom-action-editor` | `:feature:terminal` | `CustomActionEditorSheet` | `Wave11TerminalProductivityRoborazziTest` | phone-portrait |
| `android-terminal-image-annotator-quality` | `terminal` | `terminal-image-editor` | `:feature:terminal` | `ImageAnnotatorAndQualitySheet` | `Wave11TerminalProductivityRoborazziTest` | phone-portrait |
| `android-terminal-image-annotator-tablet` | `terminal` | `terminal-image-editor` | `:feature:terminal` | `ImageAnnotatorAndQualitySheet` | `Wave11TerminalProductivityRoborazziTest` | tablet-landscape |
| `android-terminal-needs-you-capsule-book` | `terminal` | `terminal-active` | `:feature:terminal` | `NeedsYouCapsuleOverlay` | `Wave11TerminalProductivityRoborazziTest` | foldable-book |
| `android-terminal-herdr-helpers-sheet` | `terminal` | `terminal-herdr-helpers` | `:feature:files-git` | `HerdrHelpersSheet` | `Wave11HelpersAndHistoryRenderTest` | phone-portrait |
| `android-terminal-herdr-helpers-2pane-tablet` | `terminal` | `terminal-herdr-helpers` | `:feature:files-git` | `HerdrHelpersSheet` | `Wave11HelpersAndHistoryRenderTest` | tablet-landscape |
| `android-terminal-herdr-helpers-book` | `terminal` | `terminal-herdr-helpers` | `:feature:files-git` | `HerdrHelpersSheet` | `Wave11HelpersAndHistoryRenderTest` | foldable-book |
| `android-terminal-hc-history-sheet` | `terminal` | `terminal-hc-history` | `:feature:files-git` | `HcHistorySheet` | `Wave11HelpersAndHistoryRenderTest` | phone-portrait |
| `android-files-upload-capsule-book` | `files` | `terminal-attach-states` | `:feature:files-git` | `UploadCapsuleView` | `Wave11HelpersAndHistoryRenderTest` | foldable-book |

## 5. Verification Status

1. All 82 tested Android scenes in [`ui-map-android.json`](ui-map-android.json) have Tier A Roborazzi host-render coverage across Phone, Tablet, and Foldable Book/Tabletop profiles.
2. The remaining 6 scenes (`SessionRenameOverlay`, `HelperTreePeekBar`, `LicensesSheet`, `TofuHostKeyOverlay`, `NotificationPermissionPromptOverlay`, `QuestionPanelOverlay`) are tracked in `ui-map-android.json` with `roborazziTest: null` for follow-up Tier A snapshot expansion.
3. Physical device posture transitions and hardware keyboard/pointer ergonomics remain tracked for Tier B/C acceptance.
