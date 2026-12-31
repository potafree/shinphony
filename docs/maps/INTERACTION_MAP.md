# Shinphony iOS → Android Interaction & Information Architecture Map

> **Single Source of Truth for True 1:1 UX Parity (`native-android/` ↔ `native-ios/`).**
> Extracted directly from `native-ios/Packages/*UI/` Swift UIKit source code (~150+ files, zero guesswork).
> Use alongside the 45 rendered iOS reference PNGs in `build/ui-atlas/` and `DESIGN.md`.

## Android M8 Structural & Interaction Parity Contract (Mandatory)

Visual styling alone (icons/colors/hairlines) is **NOT** 1:1 parity if cards/rows still flatten secondary actions into inline "button soup". Every Android feature module MUST match iOS's **information hierarchy, layout skeleton, and interaction model**:

### 1. Gesture & Control Mapping (iOS UIKit → Android Compose Native)
| iOS UIKit Pattern | Android Compose Native Equivalent | Accessibility & Testing |
|---|---|---|
| `UIContextMenuConfiguration` (Long-press card/row) | `combinedClickable(onClick = ..., onLongClick = ...)` + `HapticFeedbackType.LongPress` + monochrome `DropdownMenu` anchored to card/row | Expose `semantics { customActions = [...] }` so TalkBack & Compose UI tests can invoke every menu action cleanly |
| `UISwipeActionsConfiguration` (Trailing/Leading swipe) | Horizontal swipe-to-reveal action (e.g. `Stage`/`Unstage`, `Close`, `Delete`/`Rename`, `Monitor`) + mirrored in long-press menu | Same actions reachable via `customActions` |
| `UIMenu` (`showsMenuAsPrimaryAction = true` on `+`, `⋯`, Sort, Repo) | Compact monochrome `DropdownMenu` anchored directly to the trigger icon/pill (NEVER a half-screen bottom sheet hiding the terminal!) | Standard clickable trigger + menu items with `ShinIcons` |
| `UISheetPresentationController` (`[.medium(), .large()]` + grabber) | `ModalBottomSheet` / overlay sheet with `ShinSheetHeader` (grabber + compact pill Cancel/Done + title) | Android predictive back dismisses cleanly |
| Hardware / System Conventions (**Keep Android-Native**) | Edge-to-edge system bars, 48dp minimum touch targets, Android IME / KeyBar transitions, SAF file picker, `BiometricPrompt`, Android 16 Promoted Live Updates, Adaptive/Monet icon, zero idle timers (`PL-A01` + `PL-A02` only) | — |

### 2. Mandatory Structural Fixes by Wave (Eliminating Inline Button Soup)
- **Wave 8A (`:feature:home` + `:feature:onboarding`)**:
  1. **Home Top Bar**: Single combined `[⚙ | +]` pill (`Settings` + `+` `DropdownMenu` containing `New session`, `Remote screen`, `Add computer`, `Add manually`, `Edit/Delete computer`, `Host Monitor`). Remove the extra standalone `Layers` icon from Home top bar!
  2. **Needs You**: Horizontal scrollable carousel (`LazyRow`, ~280dp cards) with **ZERO inline buttons** and **NO thumbnail**. Tap = open; Long-press = Context Menu `[Open, Rename, Pin/Unpin, Close]`.
  3. **Continue Working**: **2-column visual grid** (cap 4 cards on phone = `2×2`, 16:10 dark terminal preview on top with `Just now` badge, agent monogram + title + status dot + `dir · host` below, **ZERO inline buttons!**) + full-width **`Show all >` / `Show less ^`** footer row. Tap = open; Long-press = Context Menu `[Open, Rename, Pin/Unpin, Close]`.
  4. **Computers**: **REMOVE ALL 7 inline pills** (`New Shell`, `Remote Screen`, `Files`, `Git`, `Host Monitor`, `Refresh`, `Edit`)! Render compact `.computerHeader` grouped row (`28dp` monogram badge + status dot + name + status subtitle + ONLY trailing `+` when connected & collapse chevron). Tap = connect/expand; **Long-press = Context Menu `[New Shell, Remote Screen, Files, Git, Host Monitor, Refresh, Edit, Delete (destructive)]`**; Leading swipe = `Host Monitor`.
  5. **Session Switcher (`QuickSwitcherOverlay`)**: Clean rows with **ZERO inline buttons**; Long-press = `[Open, Rename, Copy address, Close (destructive)]`.
- **Wave 8B (`:feature:terminal`)**:
  1. **Terminal Top Bar**: `[< Back | title + ● subtitle (tap -> Switcher, long-press -> Previous session) | [>_ ↕] Switcher/Tools pill | ⋯ compact DropdownMenu]`. Convert `⋯` from half-screen bottom sheet into an anchored `DropdownMenu` matching iOS section groups (`Host Monitor`, `Remote Screen`, `Files`, `Git` | `Paste`, `Customize KeyBar` | `Rename`, `Appearance`, `Read Message`, `Clean Up & Copy` | `Disconnect`, `Close`).
  2. **Terminal KeyBar**: Fixed far-left **Keyboard toggle** (`keyboard.down`/`keyboard`) + scrollable keys (`Esc · Tab · Paste · Ctrl · Alt · Attach · ↑ ↓ ← → ...`) + fixed right `trailingStack` `[Switcher | Mic | Return]`. Modifier keys (`Ctrl`, `Alt`): tap = `.once` (outline), long-press/double-tap = `.locked` (accent fill + 4dp dot).
- **Wave 8C (`:feature:files-git`)**:
  1. **Files Browser**: **REMOVE the extra 3-pill toolbar row** (`Upload | New folder | Hidden`) AND **REMOVE inline Download & Delete icons from every row**! Inline `toolRow` = `[scrollable breadcrumbs | Sort DropdownMenu | + DropdownMenu (New Folder, New File, Upload, Show Hidden)]` + search field. Row = icon + name + `size · date` + `>` chevron (**directories only**). **Long-press = Context Menu `[Rename, Copy path, Download (files only), Delete (destructive)]`** + trailing swipe `[Delete, Rename]`.
  2. **Git Workspace**: **REMOVE inline `Fetch | Pull | Push` pills**! Header = `[repoCapsule DropdownMenu | read-only branchCapsule | ⋯ DropdownMenu (Refresh, Fetch, Pull, Push)]` + `[Changes | History]` segmented control. Changes section header has inline `Stage All` / `Unstage All`; Changes rows have **ZERO inline buttons** (trailing swipe = `Stage`/`Unstage`, long-press = `[Stage/Unstage, Copy path]`). History rows keep ONLY trailing copy-hash icon (`doc.on.doc`). Diff detail cards support long-press `Copy path` / `Copy hunk` / `Copy message` / `Copy hash`.
  3. **Host Monitor**: Tappable Identity card (copies address!), 2×2 Bento grid (CPU sparkline, Memory bar, Network ↓/↑, Disk bar), `Top Processes` + `CPU | Memory` segmented control with **read-only process rows** (remove non-iOS red trash kill buttons!) + `Open top in Terminal >`.
- **Wave 8D (`:feature:screen` + `:feature:settings`)**:
  1. **Remote Screen Floating Toolbar**: Collapsed = single centered compact capsule (`[Mode icon + Controls]`); Expanded = **2 compact rows**: Row 1 `[Mode toggle (Trackpad / Direct Touch) | Quality cycle (Auto → Sharp → Balanced → Data Saver) | Collapse v]`, Row 2 6 crisp icon-only buttons `[Keyboard/KeyStrip | Clipboard | Voice | Fit/Reset Zoom | Host Status | Disconnect (destructive)]`. Key strip = 2 rows (`Esc Tab Ctrl Alt Cmd` + `← ↑ ↓ →`) with `0.35s` long-press modifier lock.
  2. **Settings Root**: **REMOVE inline biometric radio list & inline push toggles from Settings Root!** Group cleanly into iOS's 4 applicable categories: **General** (`Appearance >`, `Language >`, `Terminal >`, `Voice input >`), **Notifications** (`Notifications >` subpage holding Private mode, Notification preview, Push setup), **Security** (`Security >` subpage holding Biometric unlock policy + Known hosts, `SSH Keys >`), **Support** (`Support & Diagnostics >`, `Open-Source Licences >`).

---

# Shinphony `native-ios` Ground-Truth IA, Layout Geometry & Interaction Map (Part A)

> Scope: **HomeUI**, **OnboardingUI**, **ServerUI**, **TerminalUI**, **TerminalScreen** (plus `App/AppCoordinator.swift` where Home's `barItemGroups` / `+` menu are wired, and `ShinModels/Settings/TerminalAccessoryActions.swift` for KeyBar default arrays).
> Source root: `native-ios/`
> Read-only extraction from Swift source code. All counts, limits, durations, thresholds, SF Symbol names, menu orders, and destructive flags are quoted verbatim from source.

---

## 1. HomeUI (`Packages/HomeUI/Sources/`)

### 1.1 `HomeListViewController` — Home / iPad Sidebar / iPad Dashboard
Files: `List/HomeListViewController.swift`, `List/HomeListModel.swift`, `List/HomeCards.swift`, `List/HomeCardCells.swift`, `List/HomeListCell.swift`, `App/AppCoordinator.swift`.

#### Presentation modes (`HomeCards.swift:7-13`, `HomeListViewController.swift:448-460`)
- `.full`: phone Home and collapsed iPad column (`theme.canvas`).
- `.sidebar`: primary column of expanded `UISplitViewController` (`theme.sidebar`). Shows **Computers** + optional host notes only (`HomeListModel.swift:735, 932-941`).
- `.dashboard`: detail column of expanded split view (`theme.canvas`). Shows **Needs You**, **Continue Working** (or Start a session / offline computer cards), **Pinned**, **Working** (`HomeListModel.swift:735-930`).

#### Visual Layout Skeleton & Chrome
- **Top bar** (`HomeListViewController.swift:145-162, 463-544`, `AppCoordinator.swift:2106-2129`):
  - **`.full` mode**: Large Title `"Home"` (`prefersLargeTitles = true`, `largeTitleDisplayMode = .always`), stacked `UISearchController` (`preferredSearchBarPlacement = .stacked`, `searchBarPlacementAllowsToolbarIntegration = false`, `hidesSearchBarWhenScrolling = true`, placeholder `L10n.Home.searchAll`).
  - **`.sidebar` (standard height ≥ 760 pt, iPad)**: Large Title `"Home"`, stacked persistent search bar (`hidesSearchBarWhenScrolling = false`, placeholder `L10n.Home.searchSessions`).
  - **`.sidebar` (compact height < 760 pt or `.phone` idiom)**: `largeTitleDisplayMode = .never`, `prefersLargeTitles = false`, `navigationItem.title = nil`; custom inline title label in `leftBarButtonItem` (`hidesSharedBackground = true`, 20 pt leading offset inside container, `accessibilityIdentifier = "home.sidebar.inline-title"`). Top safe area adjusted via `additionalSafeAreaInsets.top = max(0, 4 - inheritedTop)` (`HomeListViewController.swift:500-509`).
  - **`.dashboard` beside `.sidebar` (`horizontalSizeClass != .compact`)**: Navigation bar **completely hidden** (`setNavigationBarHidden(true, animated: false)`), `trailingItemGroups = []`, no search controller (linked to sidebar via `linkSearch(sidebar:dashboard:)`, `HomeListViewController.swift:622-625`).
  - **Trailing bar items** (`.full` and `.sidebar` only; **hidden on `.dashboard` beside `.sidebar`**): Single combined pill (`ShellBarItems.group([settings, add], priority: .high)`) with **exact order left-to-right**:
    1. **Settings** (`gearshape`) — tap opens `showSettings()` (`AppCoordinator.swift:2107-2114`).
    2. **Add** (`.add` / `+`) — opens `UIMenu` dropdown (never a bottom sheet directly) (`AppCoordinator.swift:726-783`).
  - **What is NOT in the top bar**: No separate Edit button, no Refresh button (pull-to-refresh `UIRefreshControl` only, `HomeListViewController.swift:262-264`), no separate Host Monitor / Remote Screen buttons, no filter chips.
  - **Top accessory slot** (`HomeListViewController.swift:387-428`): Optional scrollable view placed at `y = -height` inside `collectionView` (hosts `OnboardingStartViewController`'s `NextStepPillView` when computers exist).
  - **Bottom inset**: When `.full` + iOS 26+ integrated bottom search capsule, reserves `dockedBottomSearchClearance = 88` pt (`HomeListViewController.swift:357-382`).
  - **Side margins**: `16 pt` when width `< 600 pt`, `20 pt` when width `>= 600 pt` (`HomeListViewController.swift:563`).
  - **Pull-to-refresh**: `UIRefreshControl` calls `onRefresh?()` (`HomeListViewController.swift:262-264`).
  - **Horizontal constraint**: Pinned to `view.safeAreaLayoutGuide.leadingAnchor`/`trailingAnchor` so iPad secondary column never runs under the sidebar (`HomeListViewController.swift:268-273`).

- **Exact Section Order & Layout Types** (`HomeListModel.swift:735-990`, `HomeListViewController.swift:815-862`):
  1. **Needs You** (`"needs-you"`):
     - Omitted in `.sidebar` or when empty.
     - Style: `.list` when `layout == .list` (phone List mode); **`.strip`** (horizontal orthogonal carousel, `.continuous`, `12 pt` spacing, single card fills width, multi-card width `min(300, max(220, width * 0.82))`) in `.full` Cards mode; **`.grid(columns: cardColumns)`** in `.dashboard` (`HomeListModel.swift:835-838`, `HomeListViewController.swift:870-885`).
     - Cap (unexpanded): `.dashboard` with `cardColumns >= 2`: caps to **1 exact row** (`cardColumns` items total; if `needsSources.count > cardColumns`, shows `cardColumns - 1` cards + 1 `"N more"` card `.needsYouMore`, width `140 pt` in `.strip`). Otherwise caps to **`min(3, count)`** + optional `.needsYouMore` (`HomeListModel.swift:775-792`).
     - Section dedupe: claims IDs in `topClaimedIds` (scoped by `(serverId, id)`).
  2. **Continue Working** (`"recent"`, or `"start"` / `"computers-offline"` in empty `.dashboard`):
     - Omitted in `.sidebar`.
     - Style (Cards mode): **`.grid(columns: cardColumns)`**, `12 pt` spacing, Duo hinge-aware (`homeGridColumns` ensures no card crosses a vertical hinge, `HomeCards.swift:54-75`).
     - **Grid columns & caps (`HomeCards.swift:19-51`)**:
       - Phone `.phone(accessibility: false)`: **`2` columns, cap `4` cards** (`2 × 2`).
       - Phone `.phone(accessibility: true)`: **`1` column, cap `2` cards**.
       - Dashboard `.dashboard(width:accessibility:)`: min card width `196 pt` (stride `208 pt`, clamped `1…5`; special case `390 <= width < 404` -> `2` cols for iPad mini portrait split). AX min width `320 pt` (stride `332 pt`, clamped `1…3`). Row-aligned limit: **`2` rows for `<= 3` cols** (e.g., `3 × 2 = 6` on 13" portrait split), **`3` rows for `4…5` cols** (e.g., `4 × 3 = 12` landscape split, `5 × 3 = 15` landscape full).
     - List mode (`layout == .list`): `.list`, capped at **`3` rows** (`HomeListModel.swift:848, 886-888`).
     - Footer toggle item when `recentItems.count > limit`: `.showAll` (`"Show all"` with `chevron.right`) or `.showLess` (`"Show less"` with `chevron.up`) spanning full grid width (`HomeListModel.swift:861-866`, `HomeCardCells.swift:167-169, 916-920`). Only rendered rows claim `topClaimedIds` so hidden sessions can appear in Working.
     - Empty `.dashboard` fallback (`HomeListModel.swift:870-884`):
       - If any computer is connected → `"start"` section (`Start a session` `.startSessionCard` per connected machine).
       - Else if saved computers exist → `"computers-offline"` section (one `.computerCard` per offline computer with `Connect` / `Reconnect` / `Retry`).
  3. **Pinned** (`"pinned"`):
     - Omitted in `.sidebar` or when `pinIndex.isEmpty`.
     - Style: **Always `.list`** (compact rows on **both** phone and iPad Dashboard — never placeholder cards, `HomeListModel.swift:890-911`). Authoritative: includes opened Pinned sessions even if also promoted to Continue Working cards above. Supports expandable `.helperSummary` / `.helperRow` underneath.
  4. **Working** (`"working"`):
     - Omitted in `.sidebar` or when empty.
     - Style: **Always `.list`** (compact rows, never placeholder cards, `HomeListModel.swift:913-939`). Excludes `.pinned` and `.shells` groups and any ID in `topClaimedIds`. Sorted by recency, title, host, id.
  5. **Computers** (`"computers:<serverId>"` — **one inset-grouped `.list` section per computer**; only the first section carries the `"Computers"` header, `HomeListModel.swift:942-950, 1138-1149`):
     - Omitted in `.dashboard`.
     - Each section has a `HomeGroupBackgroundView` (`raised`, `cardBorder` 0.5 pt border, `ShinRadius.cardContinuous` corners) drawn behind its rows (`HomeListViewController.swift:846-848`, `HomeCardCells.swift:662-682`).
     - First row: `.computerHeader` (`minHeight = ShinHitSize.touch + 12 = 56 pt`).
     - If connecting with detail → `.listNote`. If disconnected and not `asksToConnect` → `.reconnect` row (`Retry` or `Reconnect`).
     - If expanded: groups (`groupHeader`, depth 1, collapsible) with session rows (`.treeRow` / `.agentRow`, depth 2) and optional `.helperSummary` / `.helperRow` (depth 3). `shells` group defaults **collapsed** (`otherTerminals` row); other groups default **expanded**. `.pinned` group inside Computers is hidden outside `.sidebar` (`HomeListModel.swift:1203`).
     - Optional `"host-notes"` section (`.hostNote` rows, no header) after Computers (`HomeListModel.swift:944-951`).
  6. **History** (`"history"`):
     - Shown **only in `.full`** when `allHistory` non-empty (`HomeListModel.swift:954-982`).
     - Style: `.list`. First row is `.historyHeader` (`"Finished (N)"`, collapsed by default). When expanded, shows up to **`50`** most recent finished `.treeRow` items (`allHistory.prefix(50)`).
  7. **Empty / Search No-Results**:
     - Loading (`isLoading == true`, no sections) → blank (`sections: []`).
     - Empty Home → `.emptyHome` (`"Add computer"`).
     - Non-empty query matching nothing → `.listNote` (`noResults(query)`).

#### Card & Row Anatomy — What Inline Buttons DO vs DO NOT Appear
- **Continue Working `.sessionCard`** (`HomeCardCells.swift:64-280, 390-540`):
  - **Shows**: Top `16:10` terminal snapshot (`thumbnailView`, bottom-anchored crop only if legacy aspect differs > 12%, dimmed `alpha = 0.78` if offline or danger) OR `placeholderView` (`surfaceRaised`, 44 pt monogram/icon, `"No preview yet"`); top-right `captureLabel` pill (11 pt semibold white on `black 0.72` scrim, e.g., `"Just now"` / `"2m ago"`, hidden when no snapshot); footer row with agent monogram/terminal icon (`20 pt` scaled up to `1.5×`) + optional small `pin.fill` (`11 pt`) + title (`headline`, 2 lines max, wrapping at AX); status dot (`8 pt`, replaced by `UIActivityIndicatorView` when connecting) + `"Status · time"` (`subheadline`); bottom `monoMeta` `"directory · host"` (directory truncates tail so `" · host"` stays intact).
  - **DOES NOT have**: **NO inline close button, NO inline pin button, NO inline more (`⋯`) button, NO inline rename button, NO inline action buttons of any kind.** Entire card is one `UIButton`-trait target.
- **Needs You `.needsYouCard`** (`HomeCardCells.swift:171-226, 462-538`):
  - **Shows**: Same header (no top snapshot), `questionLabel` (`subheadline`, 2 lines max), status dot + `"Status · time"`.
  - **DOES NOT have**: **NO inline Approve/Deny/Reply/Close/`⋯` buttons, NO thumbnail.**
- **`.computerHeader` row** (`HomeListCell.swift:150-191, 376-432`):
  - **DOES have inline buttons**:
    1. Trailing **`addButton`** (`plus`, `44×44 pt`, `accessibilityIdentifier = "home.computer.add"`) — **only when `computer.canAddSession == true` (connected)**. Opens new session on that computer.
    2. Far-trailing **`foldButton`** (`chevron.right` rotated 90° when expanded, `44×44 pt`, `accessibilityIdentifier = "home.computer.fold"`). Toggles computer expand/collapse independently of row tap.
  - Shows neutral `28×28 pt` initial badge with `8 pt` identity-color dot (bottom-right, 1.5 pt border), computer name (`headline`), status dot (or `statusSpinner` when connecting) + status word (`subheadline`).
  - **DOES NOT have**: NO inline Monitor, Edit, Delete, or `⋯` buttons.
- **Session list rows (`.treeRow`, `.agentRow`, `.helperRow`)** (`HomeListCell.swift:283-375`):
  - **Shows**: Optional `6 pt` accent unread dot, `20 pt` monogram or `terminal` icon, optional `6 pt` open-in-tab ring, title (`title`), trailing relative time (`monoMeta`), line 2 status dot (or spinner) + status/context/host (`secondary`), optional message line (`secondary`).
  - **DOES NOT have**: **NO inline Close, Pin, Keep-Alive, Rename, or `⋯` buttons.**
- **`.showAll` / `.showLess` / `.needsYouMore` card**: Title + trailing `chevron.right` (or `chevron.up` for `.showLess`). No other controls.
- **`.startSessionCard`**: `28×28 pt` circular `plus` badge + title + computer name subtitle. No other controls.
- **`.computerCard`** (offline dashboard card): `28×28 pt` initial badge + wrapping name + status dot/spinner + status word + optional detail + bold action text (`Connect` / `Reconnect` / `Retry`). Whole card is tappable; no nested buttons.

#### Complete Interaction Table — HomeUI
| Element | Gesture | Exact Behavior / Menu Items (Order, Icon, Flags) | Source |
|---|---|---|---|
| Top bar `Settings` | Tap | Opens Settings sheet (`showSettings()`) | `AppCoordinator.swift:2107-2114` |
| Top bar `+` (no servers yet) | Tap (`UIMenu` dropdown) | `Add computer` (`desktopcomputer`), `Add manually` (`square.and.pencil`), `Import SSH config` (`doc.text`), `Import key` (`key`) | `AppCoordinator.swift:732-734, 786-812` |
| Top bar `+` (servers exist) | Tap (uncached `UIDeferredMenuElement` `UIMenu`) | 1. `New session` submenu (`plus.rectangle.on.rectangle`) → per server<br>2. Optional `Remote screen` submenu (`remoteScreenMenu()`)<br>3. `Add computer` / `Add manually` / `Import SSH config` / `Import key`<br>4. Inline manage group: `Edit computer` (`pencil`), `Duplicate computer` (`plus.square.on.square`), `Delete computer` (`trash`, children `.destructive`)<br>5. `deviceKeyLoginMenu()`, `hookHostMenu()`, `connectionDetailsMenu()`, `hostMonitorMenu()` | `AppCoordinator.swift:735-782` |
| Session card / row (`.needsYouCard`, `.sessionCard`, `.needsYouRow`, `.recentRow`, `.agentRow`, `.treeRow`, `.helperRow`) | Tap | Opens / focuses session (`onSelectScoped(serverId, selection)`) | `HomeListViewController.swift:1158-1166` |
| Session card / row | Long-press (`UIContextMenuConfiguration`) | Exact order:<br>1. `Open` (`arrow.up.forward.app`)<br>2. `Rename` (`pencil`) — omitted if finished or `!canRenameSession` (defaults `!rowId.hasPrefix("push:")`)<br>3. `Copy address` (`doc.on.doc`)<br>4. `Show helpers` (`person.2`) — only if `helperCount > 0`<br>5. `Pin to Home` / `Pin session to Home` (`pin`) OR `Unpin from Home` (`pin.slash`) — only if `pin.isPinnable`; subtitle says host-synced vs local-only<br>6. `Keep in background` (`bolt.horizontal`, checkmark `.on`/`.off`) — only if not finished & `state.keptInBackground != nil` (never a pin)<br>7. `Close` (`xmark`, **`.destructive`**) — only if not finished & `openState != nil` | `HomeListViewController.swift:1027-1085` |
| Session list row (NOT cards) | Trailing swipe (left) | 1 action: `Close` (`.destructive`, red) — only if `!isCard(item.kind)`, not finished, and `openState != nil` | `HomeListViewController.swift:1096-1105` |
| Session list row | Leading swipe (right) | None (`nil`) | `HomeListViewController.swift:1108-1117` |
| `.computerHeader` | Tap (row body) | If `asksToConnect` → `onConnectComputer(machineId)`; else toggles expand/collapse | `HomeListViewController.swift:1132-1138` |
| `.computerHeader` inline `+` | Tap | `onSelect("new-session:<serverId>")` (connected only) | `HomeListViewController.swift:281` |
| `.computerHeader` inline chevron | Tap | Always toggles expand/collapse (even if `asksToConnect`) | `HomeListViewController.swift:279-280`, `HomeListCell.swift:150-154` |
| `.computerHeader` | Long-press (`UIContextMenuConfiguration`) | `HomeComputerAction.allCases` exact order:<br>1. `New session` (`plus`)<br>2. `Host Monitor` (`gauge.with.dots.needle.33percent`)<br>3. `Edit` (`pencil`)<br>4. `Copy address` (`doc.on.doc`)<br>5. `Delete` (`trash`, **`.destructive`**) | `HomeListModel.swift:591-619`, `HomeListViewController.swift:1013-1025` |
| `.computerHeader` (connected, `!asksToConnect`) | Leading swipe (right) | 1 action: `Monitor` (`gauge.with.dots.needle.33percent`, background `theme.surfaceRaised`) → `.hostMonitor` | `HomeListViewController.swift:1108-1117` |
| `.computerHeader` | Trailing swipe (left) | None (`nil`) | `HomeListViewController.swift:1096-1105` |
| `.groupHeader` / `.otherTerminals` | Tap | Toggle collapse/expand group | `HomeListViewController.swift:1139-1151` |
| `.historyHeader` | Tap | Toggle finished history (up to 50 rows) | `HomeListViewController.swift:1152-1154` |
| `.helperSummary` | Tap | Toggle helper rows under parent | `HomeListViewController.swift:1155-1160` |
| `.needsYouMore` | Tap | Sets `needsYouExpanded = true`, rebuilds | `HomeListViewController.swift:1120-1123` |
| `.showAll` / `.showLess` | Tap | Toggles `expansion.continueExpanded`, rebuilds | `HomeListViewController.swift:1124-1129` |
| `.reconnect` / `.computerCard` | Tap | `onConnectComputer(serverId)` | `HomeListViewController.swift:1132-1135` |
| `.startSessionCard` | Tap | `onSelect("new-session:<serverId>")` | `HomeListViewController.swift:1158-1159` |
| `.emptyHome` | Tap | `onAddComputer?()` | `HomeListViewController.swift:1130-1131` |
| `.hostNote` | Tap | If `note.canOpen` → `onOpenHostNote(hostId)`; always `onSelect(hostId)` | `HomeListViewController.swift:1161-1165` |
| Home `UICollectionView` | Pull down | `UIRefreshControl` → `onRefresh?()` | `HomeListViewController.swift:262-264` |
| Home `UICollectionView` | Drag | Dismisses keyboard (`keyboardDismissMode = .onDrag`); pauses live snapshot refresher (`onScrollStateChanged`) | `HomeListViewController.swift:259, 1200-1210` |
| Hardware keyboard | `⌘N` / `⌘F` | `onNewSession?()` / `focusSearch()` (forwards to sidebar on dashboard) | `HomeListViewController.swift:635-642` |

---

### 1.2 `NeedsYouCapsuleViewController` & `NeedsYouCapsuleView`
Files: `Capsule/NeedsYouCapsuleViewController.swift`, `Capsule/NeedsYouCapsuleView.swift`, `Capsule/NeedsYouCapsuleModel.swift`.

- **Visual Layout Skeleton**:
  - Floating glass capsule (`ShinCapsuleSurface`, `minHeight = ShinCapsuleSurface.minimumHeight`, `maxWidth = 360 pt`, centred horizontally with `>= 16 pt` side margin, `8 pt` top margin).
  - Left-to-right row (`spacing = 10`): circular `markView` (`>= 22 pt`, count for multiple else agent monogram/2-char prefix, 0.5 pt border) → vertical stack of (`6 pt` `warning` `statusDot` + 1-line `headlineLabel` + optional 1-line `messageLabel`, wrapping at AX) → trailing `chevron.right`.
  - No close `×` button, no inline reply/approve buttons.
  - Auto-hides after **`holdFor = 6 s`** (default) on injected scheduler (`NeedsYouCapsuleViewController.swift:89`).
  - Entrance: spring (`0.38 s`, damping `1.0`, `y: -18 -> 0`) or fade (`0.16 s`) under Reduce Motion (`NeedsYouCapsuleViewController.swift:165-179`). Fires one warning haptic + VoiceOver announcement per unique `identityKey`.
- **Interactions**:
  - **Tap / Primary Action** (`[.touchUpInside, .primaryActionTriggered]`): Marks seen (`markAllSeen()` if `opensList`, else `markSeen(newest.id)`), hides capsule immediately, calls `onOpenList?()` or `onOpen?(id)` (`NeedsYouCapsuleViewController.swift:115, 211-225`).
  - **Swipe Up (`UIPanGestureRecognizer`, `.ended`)**: Dismisses if `translation.y < -24 || velocity.y < -300` — collapses immediately and **leaves announcement unseen** so Home unread dot stays (`NeedsYouCapsuleViewController.swift:116-117, 229-240`).
  - Swipe left/right/down: No action.

---

### 1.3 `NewSessionViewController` — New Session / New Window Sheet
Files: `NewSession/NewSessionViewController.swift`, `NewSession/NewSessionModel.swift`.

- **Presentation Style** (`NewSessionViewController.swift:208-237`):
  - Compact width (iPhone): `.pageSheet`, detents `[.medium(), .large()]`, **opens at `.large`**, grabber visible, `prefersScrollingExpandsWhenScrolledToEdge = true`. Stays `.large` when keyboard hides (`#856`).
  - Regular width (iPad): centred `.formSheet`, `formSheetWidth = 540`, `formSheetHeight = 648` (nav bar 54 pt deducted from root `preferredContentSize`).
- **Visual Layout Skeleton**:
  - **Top bar**: Left `Cancel` (`newSession.cancel`); centred title `"New session"`; **no right bar button** (primary action is pinned at bottom).
  - **Mode control** above table: `UISegmentedControl` — `["New session", "New window"]` (`New window` disabled if no tmux sessions offered).
  - **Inset-grouped `UITableView`** sections (`NewSessionViewController.swift:48-55, 60-71`):
    1. `.fields`: optional `Computer` (read-only value row), `Name` (`ShinTextField` with keyboard `Done` toolbar), `Folder` (disclosure row, mono path, truncates head), optional `Space` (only when `herdr` + New session; full-row clear button with `showsMenuAsPrimaryAction` `UIMenu` listing existing spaces + optional `New space` + `None`, checkmark state).
    2. `.kinds` (`"Run with"`, hidden in New window mode or `<= 1` kind): checkmark rows for `herdr`, `Rex`, `tmux`.
    3. `.tmuxSessions` (`"tmux session"`, only in New window mode): checkmark rows for existing tmux sessions.
    4. `.failure` (when error present): error label row + `Retry` button row.
    5. `.creating` (when creating): spinner row.
  - **Bottom pinned primary action**: `ShinGlassButton` `"Start"` (`prominent: true`), rides above keyboard (`keyboardWillShow`).
- **Interactions**: Tap `Folder` → `DirectoryPicker` modal; tap `Space` → native `UIMenu` pull-down; tap kind/tmux session → checkmark selection; Return in Name field → triggers `createTapped()`; swipe/Cancel → dismisses. No context menus or swipe actions.

---

### 1.4 `QuickSwitcherRailOverlayController` — Anchored Quick Switcher Rail & Button Scrub Overlay
Files: `Switcher/QuickSwitcherRailOverlayController.swift`, `Switcher/QuickSwitcherRailLayout.swift`, `Switcher/QuickSwitcherRailMotion.swift`.

- **Visual Layout Skeleton**:
  - Full-host overlay (`view.accessibilityViewIsModal = true`) with dimming `scrim` (`black 0.14` alpha) + `ShinGlass` panel (`ShinRadius.cardContinuous`).
  - Panel width: `284 pt` phone, `312 pt` iPad, `344 pt` AX (`QuickSwitcherRailOverlayController.swift:329-330`).
  - Disabled on Duo laptop (`allowsAnchoredCard = !isDuoLaptop && isTerminalVisible`, line `30`).
  - **Panel contents**:
    - `currentCard` (top, `raised`, `48–56 pt` min height): current session with `"Current · "` prefix.
    - `header`: `"Switch to (N)"` + optional `" · Needs you M"`.
    - Utility buttons (inline side-by-side if room, else stacked): `All sessions` + `New`.
    - Vertical `scrollView` of switchable primary session cards (`rowHeight`: `68 pt` default/AX, `60 pt` if height `< 420`, `48 pt` landscape `< 300`; thumbnail `80×50 pt` or `64×40 pt` when height `>= 300` & width `>= 212`, hidden at AX). Card shows title, status dot + metadata + optional `arrow.uturn.backward` (previous) + `person.2 N` (helpers) + relative age.
    - **Button-anchored ordering** (`QuickSwitcherRailLayout.swift:31-45`): Places `Previous` session at the **bottom nearest the thumb**; panel hugs content height bottom-aligned above KeyBar; long lists start pre-scrolled to bottom.
    - **Anchored (non-button) ordering**: Top-down pin-first order, full available height, vertical `spine` hairline at trailing edge.
- **Complete Interaction Table**:
  - **Button Tap** (`reveal(from:)`): Spring pivot morph (`0.24 s`, damping `0.94`, scale `0.88 -> 1.0`, `translateY +14 -> 0`), `.light(0.70)` impact.
  - **Button Hold/Upward-Scrub** (`beginScrub`/`updateScrub`/`endScrub`): Driven by `SwitcherPressScrubRecognizer` (see §4.2). `.rigid(0.65)` impact on begin.
    - Moving finger over cards highlights card (`selectedSurface`, `1.5 pt` `accent` border, inner-surface lift `1.025×` + `4°` X-pitch with `m34 = -1/900` — shed under Reduce Motion / Reduce Transparency / AX / constrained power).
    - Boundary hysteresis: **`10 pt`** (`scrubBoundaryHysteresis = 10`); selection haptic cooldown **`40 ms`** (`0.040 s`).
    - **Cancel zone**: `point.y >= anchorRect.minY` or outside horizontal corridor (`44 pt` beyond card / `24 pt` beyond anchor). Fires `.soft(0.40)` haptic once when re-entering cancel zone.
    - **Release on card**: Dismisses overlay, confirms route, fires single `.light(0.85)` impact.
    - **Release in empty 1-session card**: Settles into interactive tap mode (never accidentally triggers `New`).
  - **Tap card** (non-scrub mode): Selects session, closes overlay immediately.
  - **Tap `currentCard` or `scrim`**: Dismisses overlay (`cancel()`, `0.16 s` easeOut).
  - **Tap `All sessions` / `New`**: Closes overlay, invokes callback.
  - **Escape key / VoiceOver Escape**: Dismisses overlay.
  - No long-press context menus or swipe actions on rail cards.

---

### 1.5 `SessionSwitcherViewController` — Full Sessions Sheet (`All sessions` / Title Tap / `⌘K`)
Files: `Switcher/SessionSwitcherViewController.swift`, `Switcher/SwitcherModel.swift`.

- **Presentation Style** (`SessionSwitcherViewController.swift:136-152, 166-176`):
  - Regular width (iPad): `.formSheet`, `480 × 640 pt`.
  - Compact width (iPhone): `.pageSheet`, detents `[.medium(), .large()]`, opens at `.medium`, grabber visible.
- **Visual Layout Skeleton**:
  - **Top bar**: `largeTitleDisplayMode = .never`, `shinNeverMinimizeBar()`, title `"Sessions"`, right bar button **`.close`** (`switcher.close`). No left bar button.
  - **Pinned `UISearchTextField`** (`44 pt` min height, grows with AX, `keyboardDismissMode = .onDrag`) directly under top bar.
  - **Inset-grouped `UITableView`** sections (`SwitcherModel.swift:66-92`):
    1. **Recent** (hidden when searching OR `< 3` open tabs): up to **`4`** non-current open sessions sorted `needsYou → connected → other`, then `focusedAt` descending. Shows host chip only if `> 1` computer has open tabs.
    2. **One section per computer** (order of first appearance, includes current session): helpers indented `1` level with `"↳ "` prefix when not searching.
  - Row anatomy (`SwitcherRowCell`): `24 pt` `ShinAgentMark` (hidden at AX), title (`headline`), status dot + `"status · disambiguator · time [· host] · ancestry"` (`subheadline`), trailing **`.checkmark`** for `isCurrent`. **No inline buttons.**
- **Complete Interaction Table**:
  - **Tap row**: Switches to session, updates `PreviousSessionTracker`, dismisses sheet.
  - **Long-press row (`UIContextMenuConfiguration`)** (`SessionSwitcherViewController.swift:284-307`):
    1. `Open` (`arrow.up.forward.app`)
    2. `Rename` (`pencil`) → opens `UIAlertController` text-field alert (`Cancel` / `Rename`)
    3. `Copy address` (`doc.on.doc`) — if `onCopyAddress != nil`
    4. `Close` (`xmark`, **`.destructive`**) — if `onClose != nil`; removes row immediately
  - **Swipe actions**: None implemented.
  - **Hardware keyboard** (`SwitcherModel.swift:201-210`): `⌘K` (focus search), `⌘[` (previous session), `↑` / `↓` (move selection highlight), `Return` (open selected).
  - **`SessionSwitcherTitleControl`** (`SessionSwitcherViewController.swift:529-554`): Long-press (`0.35 s`) triggers `onLongPressPrevious?()`.

---

## 2. OnboardingUI (`Packages/OnboardingUI/Sources/`)

### 2.1 `OnboardingStartViewController` — Empty-Home Hero / Post-Pair Accessories
Files: `Start/StartPages.swift`, `Start/StartViews.swift`, `Start/InlinePairingStartView.swift`, `Start/NextStepPillView.swift`, `Start/GettingStarted.swift`, `Start/OnboardingStartModel.swift`.

- **Layout Modes** (`StartPages.swift:492-498`):
  - `computers == 0` (`showsHero == true`):
    - Width `< 700 pt` (`.compactHero`): Single centred vertical column — `EmptyHomeHeroView`.
    - Width `>= 700 pt` (`.wideColumns`): Two equal horizontal columns (`spacing = 40`, max width `1100 pt`) — **Left**: `EmptyHomeHeroView`, **Right**: `InlinePairingStartView`.
    - Width `>= 700 pt` + AX (`.wideSingleColumn`): Single vertical stack — hero, then inline start.
  - `computers > 0` (`isListAccessory == true`): Mounted inside Home's top accessory slot; renders `NextStepPillView`.
- **View Details**:
  - **`EmptyHomeHeroView`** (`StartViews.swift:12-66`): Multitone SF Symbol (`96–120 pt`), `title1` headline, `callout` body, **one full-width prominent `ShinGlassButton` `"Pair a Computer"`**, and two quiet centred links: `"Connect with SSH instead"` and `"How it works"` (docs link).
  - **`InlinePairingStartView`** (`InlinePairingStartView.swift:11-84`): Two raised cards (`ShinRadius.cardContinuous`, 0.5 pt hairline):
    - Card 1 (Step 1): Title, body, `PlatformSegmentedControl` (`["macOS / Linux", "Windows"]`, scrolls sideways at AX), `PairingCommandCardView` (1-line horizontal-scrolling mono command + trailing 44 pt `doc.on.doc` copy icon → `checkmark` + `"Copied"` for **`1.5 s`** + success haptic).
    - Card 2 (Step 2): Title, body, two **secondary** glass buttons (`Scan code`, `Paste link`).
  - **`NextStepPillView`** (`NextStepPillView.swift:56-168`): Glass capsule (`radius 28`, becomes `.rounded(cardContinuous)` at AX) — `20 pt` `NextStepProgressRing` + `"n/total"` count + spacer + link-style `actionButton` + trailing `xmark` `closeButton`. Dismissible (persisted in `OnboardingPrefs`).

### 2.2 `PairingFlowViewController` — Pairing Navigation Stack
Files: `Pairing/PairingFlowViewController.swift`, `Pairing/PairingInstallScanPastePages.swift`, `Pairing/PairingConfirmResultPages.swift`, `Pairing/PairingCommandCardView.swift`, `Pairing/PairingPageSupport.swift`.

- **Presentation Style** (`PairingFlowViewController.swift:69-75`): `.formSheet` (`540 × 640 pt`), detents `[.medium(), .large()]`, grabber visible, `prefersScrollingExpandsWhenScrolledToEdge = true`, `prefersLargeTitles = true`.
- **Pages (standard `UINavigationController` push/pop stack; no context menus or swipe actions)**:
  1. **Install (`PairingInstallViewController`)**: Large title `"Pair a Computer"`, Step 1 of 2 title, body, `PlatformSegmentedControl` (`macOS / Linux` | `Windows`), `PairingCommandCardView` (copy → `checkmark` + `"Copied"` `1.5 s`), prominent **`Next`**, quiet link `"Connect with SSH instead"` (calls `onManualSSH` or falls back to Paste), hidden error label.
  2. **Scan (`PairingScanViewController`)**: Large title `"Scan or paste"`, Step 2 of 2 title, camera status message, availability-dependent button (**`Scan code`** primary when `.available` → presents **`.fullScreen`** `DataScannerViewController` with `Cancel`; **`Open Settings`** secondary when `.denied`; none when `.unavailable`), **`Choose photo`** secondary (`PHPickerViewController` single image → QR detect), **`Paste link`** secondary (reads clipboard immediately & submits), error label.
  3. **Paste / Pick (`PairingPastePickViewController`)**: Large title `"Paste a link"`, Step 2 of 2 title, body, `ShinTextField` (`shinphony://ssh-pair#…`), error label, **`Use pasted link`** (primary), **`Paste from clipboard`** (secondary), **`Choose code image`** (secondary).
  4. **Confirm (`PairingConfirmViewController`)**: Grouped `OnboardingForm` (`insetGrouped`). Large title `"Confirm computer"`. Intro header. Sections: `Computer` (Name, Address, Port with numberPad + `Done` toolbar, User — disabled until login failure), `SSH host fingerprint` (tappable row with `"Copy"`/`"Copied"` 1.5 s status, **tap row copies fingerprint**), dynamic `SAS code` section (`title1` grouped `749 286` shown after key exchange, auto-scrolls into view). Footer: error label, validation label, prominent **`Allow this [device]`** (changes to **`Try again`** on error, shows inline activity spinner when busy), hidden **`Save and verify later`** (secondary, reachability error only). Tap outside field dismisses keyboard.
  5. **Connected (`PairingConnectedViewController`)**: Large title `"Connected"`, `28 pt` `checkmark.circle.fill` (`success`) + ready title + mono `user@host:port` subtitle, optional `Open terminal` (secondary), optional `Turn on notifications` (secondary, hidden if Hook already requested), prominent **`Done`**.
  6. **Notification Hand-off (`PairingNotificationHandoffViewController`)**: Large title `"Notifications"`, explanation body, prominent **`Open notification settings`**. Back returns to Connected page (never root).

### 2.3 `ConnectedSheetViewController` — Post-First-Pair One-Time Sheet
File: `Start/StartPages.swift:12-192`.
- **Presentation**: `.formSheet`, `width = 480`, custom fit detent (`360–640 pt`, default `420`) + `.large()`, grabber visible, **`isModalInPresentation = true`** (cannot swipe-dismiss).
- **Layout**: Scrollable feature rows (`bell.badge` Needs You, optional `platter.filled.top.iphone` Live Activity, `list.bullet.indent` Every session) + pinned bottom action(s): `.turnOnNotifications` (prominent **`Turn on task notifications`** + **`Later`** text link) or `.done` (prominent **`Done`**).

### 2.4 `OpenSshImportViewController` — Import OpenSSH Config Form
File: `Start/StartPages.swift:198-386`.
- **Top bar**: `largeTitleDisplayMode = .never`, `shinNeverMinimizeBar()`, title `"Import SSH config"`, left **`Cancel`**, right **`Import`** (`.plain` disabled until `plan.parsed > 0`, then `.done`).
- **Layout**: Inset-grouped `OnboardingForm`:
  1. `OpenSSH config` section: multiline mono `UITextView` (`.codeEditor`, min height `132 pt`, keyboard `Done` toolbar, example placeholder), dynamic footer status line (`"No hosts"` / `"1 computer"` / `"N computers"`).
  2. Action rows (disclosure-less tap rows): **`Paste from clipboard`** (`doc.on.clipboard`), **`Choose file`** (`folder` → `UIDocumentPickerViewController` `[.item]`, max `1 MB` UTF-8).

---

## 3. ServerUI (`Packages/ServerUI/Sources/`)

All ServerUI tables use `style: .insetGrouped`, `theme.groupedListBackground`, readable width cap on iPad.

### 3.1 `ServerEditorViewController` — Add / Edit Computer
File: `Editor/ServerEditorViewController.swift`, `Editor/ServerEditorModel.swift`.
- **Top bar**: `largeTitleDisplayMode = .never`, `shinNeverMinimizeBar()`, `pinSheetNavigationBar()`, left **`Cancel`**, centred headline title (`"Add computer"` / `"Edit computer"`), right **`Save`** (`.done`, enabled iff `draft.canSave`).
- **Sections & Rows**:
  1. **Computer**: optional `saveFailure` banner, `Name`, `Address` (`.URL`), `Port` (`.numberPad`), `User`.
  2. **Authentication**: `ServerSegmentedScrollHost` (`[Password | SSH key]`). If `remoteSshLastHop` (jump host + jump keys), shows only segmented control. Else SSH key → `Stored key` (`UIMenu` row: `None` + stored keys with checkmarks) + `Identity file`; Password → secure field with inline `eye`/`eye.slash` (`44×44 pt`) toggle.
  3. **Jump hosts**: One row per jump host (name/address + inline destructive **`Remove`** text button + **`.disclosureIndicator`** — tap opens `JumpHostEditorViewController` sheet to edit in place); `Add jump host` secondary button (`plus` — opens JumpHostEditor sheet); when jump list non-empty, `Last hop mode` segmented (`[This device | The jump host]`).
  4. **Advanced**: `Workspace path`, `tmux prefix`, `Nested tmux command`.
  5. **Colour**: `UIMenu` row (`ServerColorTag.allCases` with tinted `circle.fill` swatches and checkmarks).
  6. **Remove** (editing existing only, untitled): full-row `Remove computer` (`ShinDestructiveTextButton`).
- **Interactions**: Return advances focus through visible fields; tap `Stored key` / `Colour` opens inline `UIMenu`; no swipe actions or context menus; `HostCredentialAutoFill.optOut` applied on credential fields.

### 3.2 `JumpHostEditorViewController` — Add / Edit Jump Host
File: `Editor/JumpHostEditorViewController.swift`.
- **Top bar**: `largeTitleDisplayMode = .never`, `shinNeverMinimizeBar()`, `pinSheetNavigationBar()`, left **`Cancel`**, right **`Save`** (`.done`, enabled when host non-empty & port `1…65535`).
- **Single section (`"Jump host"`)**: `Name`, `Host`, `Port` (`.numberPad`), `Username`, `Remote identity file`, `Password` (secure + inline eye toggle). No context menus or swipe actions.

### 3.3 `DeleteComputerViewController`
File: `Editor/DeleteComputerViewController.swift`.
- **Header**: `sheetOwnsHeader == true` (no navigation bar).
- **Layout**: Centred scroll stack — `40 pt` `trash` (`danger`), `title2` question, `body` explanation, optional `Revoke device key` (`ShinDestructiveTextButton`, shown only if `showsRevokeEntryPoint && revocation != nil`), `ShinDangerButton` **`Delete computer`**, secondary **`Cancel`**.

### 3.4 `ConnectionFailureViewController`, `DiagnosticsSummaryViewController`, `BrowserFallbackViewController`
File: `Failure/ConnectionFailureViewController.swift`.
- **`ConnectionFailureViewController`** (`sheetOwnsHeader == true`, no nav bar):
  - `40 pt` symbol (`key.slash` warning for `.hostKey`, `person.crop.circle.badge.exclamationmark` / `wifi.exclamationmark` / `lock.trianglebadge.exclamationmark` / `exclamationmark.triangle` danger), `title2` title, `body` explanation.
  - Info card: `Which hop`, `Problem`, `What to do next`, mono error code, optional `"Already retried once"`.
  - Progress spinner row (hidden until retry), result label, optional primary `ShinGlassButton` (`Retry` / `Review host key` / `Edit sign-in` / `Set jump password`), secondary **`Close`**, quiet link **`Diagnostics summary`** (presents `DiagnosticsSummaryViewController` or app diagnostics page).
- **`DiagnosticsSummaryViewController`**: `title2`, privacy note, mono card, primary **`Copy summary`**, hidden `"Copied"` label, secondary **`Close`**.
- **`BrowserFallbackViewController`**: `safari` icon, title, body, mono address card, secondary **`Close`**.

### 3.5 Keys & Trust Screens
- **`DeviceKeyListViewController`** (`Keys/DeviceKeyListViewController.swift`):
  - **Top bar**: Large title `"Keys"`, **right bar items** (Back stays on left): `[+ (add), Edit/Done]` (`rightBarButtonItems = [addButton, editButton]`).
  - **Empty state**: `key` icon, title, body, primary `Import key` (`plus`).
  - **Rows**: `.subtitle` style (`headline` name, `subheadline` subtitle in `error` if `needsReimport`), `.disclosureIndicator`.
  - **Swipe actions**: Trailing destructive **`Delete`** → `UIAlertController` confirmation (`Cancel` / `Delete key`). Same in Edit mode.
  - **Context menu**: None.
- **`DeviceKeyDetailViewController`** (`Keys/DeviceKeyDetailViewController.swift`):
  - Large title = key name. Sections: optional `Recovery` (`Needs re-import`, explanation, primary `Import again`), `Key` (`Key type`, `Fingerprint`, `Installed on`), `Public key` (selectable read-only mono `UITextView`), Actions (`Copy public key` + inline `"Public key copied."` note, `Share public key` → `UIActivityViewController` popover), optional `Face ID` (`Always ask for key` `ShinSwitchRow` gated by biometric auth + footer caption).
- **`HostKeySetupViewController`** (`Keys/HostKeySetupViewController.swift`):
  - Large title = computer name. Sections: `Login` (`Method`, `Device key` value rows), optional `Connection order` (route nodes; tap non-current node calls `onSelectNode`), `Device key` (optional `Ask for Face ID` switch + `Enroll` action row + optional status message), optional `Connection` (`Connection settings` disclosure row). Footer shows unsupported reason / Face ID unavailable / Face ID risk.
- **`KeyImportViewController`** (`Keys/KeyImportViewController.swift`):
  - **Top bar**: `largeTitleDisplayMode = .never`, `shinNeverMinimizeBar()`, left **`Cancel`**, right **`Hide keyboard`** (hidden unless editing).
  - **Body**: Intro, explanation, error label, mono `PrivateKeyTextView` (min `150 pt`, `accessibilityValue = nil` for privacy, Return moves to passphrase), secondary **`Choose from Files`** (`folder` → full-screen `UIDocumentPickerViewController`), secure `Passphrase` field + eye toggle, passphrase error label.
  - **Pinned bottom bar**: Primary **`Import key`** over opaque `groupedListBackground` band tracking `keyboardLayoutGuide`.
- **`PublicKeyViewController`** (`Keys/PublicKeyViewController.swift`):
  - **Top bar**: `largeTitleDisplayMode = .never`, `shinNeverMinimizeBar()`, right **`Done`**.
  - Sections: Header (`Key imported`), Values (`Algorithm`, `Fingerprint`, `Public key`), Copy (`Copy public key` + inline `"Copied"` note).
- **`HostKeyConfirmationViewController`** (`Trust/HostKeyConfirmationViewController.swift`):
  - **`sheetOwnsHeader == true`**, **`isModalInPresentation = true`** (only Trust/Reject can dismiss!).
  - Sections: Header (`key.horizontal` / `key.slash`, title, explanation), Host (address, key type), `Presented now` (fingerprint), optional `Previously trusted` (previous type + fingerprint), optional Warning note.
  - **Bottom action bar**: `Reject` (secondary) + `Trust` (primary) — OR single `Understood` (secondary) when `!showsTrustButton`.
  - **Long-press context menu** on `Presented now` / `Previously trusted` rows ONLY: 1 item `Copy Fingerprint` (`doc.on.doc`). No swipe actions.
- **`KnownHostsViewController`** (`Trust/KnownHostsViewController.swift`):
  - **Top bar**: `largeTitleDisplayMode = .never`, title `"Known hosts"`, no bar buttons.
  - Empty state (`checkmark.shield`) or single section `"Trusted host keys"` (title + date stacked at AX, wrapped mono fingerprint, caption key type).
  - **Long-press context menu** on every row: 1 item `Copy Fingerprint` (`doc.on.doc`). No swipe actions.
- **`PasswordEntryViewController`** (`Trust/PasswordEntryViewController.swift`):
  - **Top bar**: `largeTitleDisplayMode = .never`, `shinNeverMinimizeBar()`, `pinSheetNavigationBar()`, left **`Cancel`**, right **`Hide keyboard`** (hidden when not editing).
  - Table sections: Section 0 (`target` mono host, optional `error`, optional `Retry` primary, optional `Set jump password` secondary, secure `passwordField`); Section 1 (optional `Save password on this device` `ShinSwitchRow`, **off by default**).
  - **Pinned bottom primary button**: `model.actionLabel` (disabled styling while empty). Secrets cleared from field before dismiss (`HostCredentialAutoFill.clearSecrets`).
- **`KeyboardInteractiveViewController`** (`Trust/PasswordEntryViewController.swift:387-558`):
  - **Top bar**: `largeTitleDisplayMode = .never`, `shinNeverMinimizeBar()`, `pinSheetNavigationBar()`, left **`Cancel`**.
  - Section 0: mono target host. Section 1 (`"Sign in"`): dynamic fields per `drafts` (secret or non-secret, all opted out of AutoFill).
  - **Pinned bottom primary button**: `Continue` (enabled when all fields non-empty).

---

## 4. TerminalScreen (`Packages/TerminalScreen/Sources/`)

### 4.1 `TerminalPageViewController` & `TerminalTopBar`
Files: `Page/TerminalPageViewController.swift`, `Page/Header/TerminalTopBar.swift`, `Page/Header/HerdrHelpersBarButton.swift`, `Page/Status/ConnectionStatusBar.swift`, `Page/TerminalPageViewController.swift` (overlays).

#### Visual Layout Skeleton (vertical `UIStackView` column, `spacing = 0`)
1. **`TerminalTopBar`** (`minHeight = 52 pt`, solid `theme.frame`, **single row — never a second toolbar row**): Exact order **left-to-right**:
   1. **`backButton`** (`chevron.left`, `44×44 pt`, `terminal-back`) → `onBack?()`.
   2. **`titleButton`** (`TerminalTitleButton`, flexible width, yields space to pills): `titleLabel` (`headline`, 1 line; wraps at AX) over `8 pt` status dot + `subtitleLabel` (`monoMeta`, `"host · path"` or `lineage?.subtitle`).
   3. **`helpersButton`** (`HerdrHelpersBarButton`, `36 pt` glass capsule in `44 pt` hit target, **hidden at `0 pt` unless hc terminal with helpers or child helper**):
      - Parent mode: `[● 👥 N]` (status dot `6 pt` hidden when `.quiet`, `person.2`, tabular count).
      - Child mode: `[● ↩ Parent]` (`arrow.uturn.backward`, max width `88 pt` narrow / `140 pt` panes `>= 490 pt`).
   4. **`ownHelpersButton`** (`HerdrHelpersBarButton`, hidden unless child helper itself has sub-helpers).
   5. **`toolPill`** (liquid-glass capsule, omitted if `tools.count <= 1`): adapts via `ToolSwitchStyle`: `.icons` (`ShinToolSegmented` icons), `.labels` (icon + text on wide panes), or `.menu` (compact `toolMenuButton` with icon + `.popup` chevron, `7 pt` horizontal insets, opening `UIMenu` with checkmarks).
   6. **`moreButton`** (`ellipsis`, `44×44 pt`, `terminal-more`, `showsMenuAsPrimaryAction = true`).
   - **What is NOT in the top bar**: No separate Close/Disconnect buttons, no separate Key Bar button, no separate Host Monitor icon, no Paste icon.
2. **`ConnectionStatusBar`** (collapses to `0 pt` when connected; solid `theme.frame`, never overlays terminal): `20 pt` indicator slot (`6 pt` dot or spinner when connecting) + wrapping `messageLabel` (`subheadline`) + trailing **`Retry`** OR **`Cancel`** (`ShinTextAction`).
3. **`ShinFrameCanvasView`** (flexible height, `theme.canvas`):
   - Hosts `terminalView` (or selected tool VC: Files / Git / Web — terminal height is held frozen while another tool is front so grid never resizes).
   - **Non-interactive overlays**:
     - `connectingPreviewView`: dimmed (`alpha = 0.32`) last snapshot while `.connecting` before live bytes arrive, with top-right pill `"Last snapshot · <age>"`. Fades out in `160 ms` on first byte or state change.
     - `replaySyncPill`: top-centre raised pill (`spinner` + `"Syncing…"` / `"Syncing… X.X MB"` when `>= 100 KB`), appears after `700 ms` of bulk replay. `isUserInteractionEnabled = false`.
4. **Floating capsules** (anchored `keyBar.topAnchor - barSpacing`):
   - `AttachmentUploadCapsuleView` (max `360 pt`, min `120 pt`): optional `28 pt` thumbnail + `22 pt` `AttachmentUploadRingView` (indeterminate spin `0.9 s` / determinate arc / full / checkmark `0.35 s`) + primary/detail labels + round `×` (`44×44 pt`, shown only during `.preparing` / `.uploading`).
   - `VoiceCapsuleView` (max `360 pt`, min `160 pt`): `clockLabel` (`0:00`, ticks `0.5 s` only when visible + recording) + `VoiceWaveformView` (`36 pt` tall) + `cancelButton` (`xmark`, `44×44 pt`) + optional 3-line `partialLabel` + `hintLabel` + `doneButton` (`"Done"`, shown only in tap-to-toggle mode).
5. **Bottom Input Bar** (mutually exclusive, hidden when non-terminal tool selected):
   - **`TerminalKeyBarView`** (default; see §4.2), OR
   - **`ComposerView`** (when composing; see §4.3).

#### Top Bar & `⋯` Menu Interactions — Exact Order
| Control | Gesture | Exact Behavior / Menu Items | Source |
|---|---|---|---|
| `backButton` | Tap | `onBack?()` | `TerminalTopBar.swift:129` |
| `titleButton` | Tap | `onTitle?()` (opens `SessionSwitcherViewController`) | `TerminalTopBar.swift:130` |
| `titleButton` | Long-press (`UILongPressGestureRecognizer`, default `0.5 s`) | `onTitleLongPress?()` (goes to previous session) | `TerminalTopBar.swift:131, 487-488` |
| `helpersButton` | Tap | In parent mode → `onInspectHelpers?()`; in child breadcrumb → `onReturnToParent?()` | `TerminalPageViewController.swift:1141-1144` |
| `helpersButton` | Long-press | Without `contextMenuBuilder` → `onInspectHelpers?()`. In child breadcrumb with `onHelperContext`/`onPinHelper` → `UIContextMenuInteraction` with: `Return to <parent>` (`arrow.uturn.backward`), `Sibling Helpers` (`person.2`), `Return & Close Helper Tab` (`xmark.square`), plus optional `Helper context` & `Pin to Home` | `TerminalTopBar.swift:146-150, 344-361` |
| `ownHelpersButton` | Tap | `onOwnHelpers?()` | `TerminalTopBar.swift:152` |
| `toolPill` (`.icons`/`.labels`) | Tap segment | Switches tool (Terminal / Files / Git / Web) | `TerminalTopBar.swift:283-295` |
| `toolPill` (`.menu`) | Tap (`UIMenu` dropdown) | All offered tools with SF Symbol + `.on`/`.off` checkmark | `TerminalTopBar.swift:320-324` |
| `moreButton` (`⋯`) | Tap (`UIMenu` dropdown) | Exact inline-grouped section order:<br>1. **Host section** (if non-empty): `Host Monitor` (`gauge.with.dots.needle.33percent`) + `hostMenuActions` (Connection Details, Remote screen, etc.)<br>2. **Helpers section** (hc only): if parent: `Helpers` / `Helpers (N)` / `Finished helpers (N)` (`person.2`); if child: `Return to <parent>` (`arrow.uturn.backward`), `Sibling Helpers` (`person.2`), `Return & Close Helper Tab` (`xmark.square`)<br>3. `Paste` (`doc.on.clipboard`), `Customize key bar` (`slider.horizontal.3`)<br>4. `Rename` (`pencil`), `Session details` (`info.circle`), `Terminal appearance` (`textformat.size`)<br>5. `Disconnect` (`bolt.horizontal`)<br>6. `Close session` (`xmark`, **`.destructive`**)<br>7. Optional context inline group (`Helper context`, `Pin to Home`, `Helpers (N)`)<br>8. **`Output` submenu** (uncached deferred): `Copy last output` (`doc.on.doc`), `Previous output` (`chevron.up`), `Next output` (`chevron.down`), `Copy whole buffer` (`doc.plaintext`), and when no OSC 133 marks: `Command output setup` (`terminal`) | `TerminalTopBar.swift:363-432`, `CommandOutputMenu.swift:28-55` |
| `Host Monitor` presentation | Sheet / Popover | Compact width: `.pageSheet`, `[.medium(), .large()]`, opens at `.medium`, grabber visible. Regular width: **`.popover`**, `420 × 600 pt`, `.up` arrow anchored to `moreButton`, kept right of left folds | `TerminalPageViewController.swift:329-358` |
| Hardware keyboard | `⌘⇧I` / `⌘⇧H` / `⌘⌥↑` | Host Monitor / Inspect Helpers (hc only) / Return to Parent (child helper only) | `TerminalPageViewController.swift:307-325` |

---

### 4.2 `TerminalKeyBarView`, `KeyBarSwitcherButton`, `VoiceMicButton`, Key Bar Settings
Files: `Page/Keys/TerminalKeyBarView.swift`, `Page/Keys/KeyBarItem.swift`, `Page/Keys/KeyBarInput.swift`, `Page/Keys/KeyBarSwitcherButton.swift`, `Page/Keys/SwitcherPressScrubRecognizer.swift`, `Voice/VoiceMicButton.swift`, `KeyBar/KeyBarSettingsViewController.swift`, `KeyBar/CustomActionEditorViewController.swift`, `ShinModels/Settings/TerminalAccessoryActions.swift`.

#### Visual Layout Skeleton (`TerminalKeyBarView`, `minHeight = 48 pt`, solid `theme.frame`)
- **Left — Horizontally scrolling `KeyBarScrollView`** (no scrollbar, `alwaysBounceHorizontal = true`, centred on regular width when keys fit, `trailingFade` gradient when overflowing):
  - **Fixed item #0 (non-removable, non-movable)**: **Keyboard toggle button** (`keyboard.chevron.compact.down` when keyboard visible, `keyboard` when hidden; `44 pt` min width, `.zero` side insets).
  - **Default Active keys** (`TerminalAccessoryActions.swift:56-59` + `KeyBarItem.swift:17-34`):
    `Esc · Tab · Paste ·` **`Ctrl · Alt`** `(inserted at modifierSlot = 3)` `· Attach · ↑ · ↓ · ← · → · Ctrl+C · Ctrl+D · Ctrl+Z · Ctrl+L · ⌫ · Home · End · PgUp · PgDn · tmux`
    (Max `28` active items; required defaults: `[.tmux, .pageUp, .pageDown]`.)
  - Custom actions (runnable, filling remaining slots up to `28`).
  - Trailing **Compose** text button (`terminal-key-compose`, `44 pt` min) + **Customize** button (`slider.horizontal.3`, `44 pt` min).
- **Right — Fixed `trailingStack`** (max `3` user-arranged pinned items, `TerminalAccessoryActions.swift:49-52`):
  - Default exact order: **`[Switcher (square.stack) | Voice (mic) | Return (↵)]`**.
- **Modifier visual states** (`TerminalKeyBarView.swift:577-592`):
  - `.off`: `surfaceRaised` fill.
  - `.once` (single tap): `1.5 pt` **`accent` outline**.
  - `.locked` (long-press or double-tap): **`accent` fill + `onAccent` text + `4 pt` dot below label**.

#### Complete Interaction Table — KeyBar
| Control | Gesture | Exact Behavior | Source |
|---|---|---|---|
| **Keyboard toggle button** | Tap | Calls `toggleKeyboard()` — resigns first responder if focused, else calls `terminalView.focusInput()`. Key bar stays docked above bottom safe area when keyboard hides. | `TerminalKeyBarView.swift:180-192`, `TerminalPageViewController.swift:698-706` |
| **Modifier keys (`Ctrl`, `Alt`)** | Tap | Latches for 1 key (`.once`), or locks on quick double-tap via `ModifierLock.tap`. | `KeyBarInput.swift:32-49` |
| **Modifier keys (`Ctrl`, `Alt`)** | Long-press (`UILongPressGestureRecognizer`, `0.5 s` default) | Locks modifier (`.locked`, accent fill + dot). | `TerminalKeyBarView.swift:535-537`, `KeyBarInput.swift:44-50` |
| **Non-modifier keys (arrows, `⌫`, `Esc`, `Tab`, etc.)** | Tap | Fires `onPress` (`touchUpInside`) → libghostty encoder. **NO hold-to-repeat on software KeyBar!** (Only hardware keyboard has `KeyRepeater` — see §5.) | `TerminalKeyBarView.swift:409, 535` |
| **`KeyBarSwitcherButton` (`square.stack`)** | Tap (`< 180 ms`, `< 10 pt` travel) | Opens bottom-anchored `QuickSwitcherRailOverlayController` (`reveal(from:)`). Static `6 pt` amber dot when `needsYouCount > 0`. | `SwitcherPressScrubRecognizer.swift:14-20, 237-247`, `KeyBarSwitcherButton.swift:141-144` |
| **`KeyBarSwitcherButton`** | Hold (`180 ms`, `< 8 pt` travel) OR upward cone drag (`up >= 10 pt` & `up >= 1.25 * \|dx\|`) | Opens Quick Switcher Rail in **scrub mode** (`beginScrub`). Fails cleanly to scroll on horizontal drag `>= 6 pt` or downward drag `>= 10 pt`. VoiceOver custom actions: `Previous session`, `All sessions`. | `SwitcherPressScrubRecognizer.swift:14-20, 189-235`, `KeyBarSwitcherButton.swift:161-180` |
| **`VoiceMicButton` (`mic` / `mic.fill`)** | Tap | Toggles recording on/off (shows `Done` in capsule). Circle is `40 pt` when pinned, `36 pt` in scroll row. | `VoiceMicButton.swift:39-41, 145-147` |
| **`VoiceMicButton`** | Hold (`0.22 s`) + optional drag up | Starts recording immediately; dragging up **`> 72 pt`** (`cancelDistance = 72`) arms cancel (waveform & hint turn `error` red); releasing cancels or finishes. | `VoiceMicButton.swift:14-16, 152-174` |
| **`Compose` / `Customize`** | Tap | Opens `ComposerView` / pushes `KeyBarSettingsViewController`. | `TerminalKeyBarView.swift:201, 213` |
| **`KeyBarSettingsViewController`** | Always `.isEditing = true` | Top bar: title `"Key bar"`, right bar items `[Done, +]`. Sections: `Pinned Right` (max 3), `Active keys` (max 28), `Available keys` (`.insert`), `Custom actions` (`.delete` + disclosure to edit), `Reset` (`Reset toolbar`, danger text). Supports **drag reordering within AND across `Pinned Right <-> Active keys`** (spills 4th pinned item to top of Active). Required actions (`tmux`, `PgUp`, `PgDn`) have `.none` editing style. | `KeyBarSettingsViewController.swift:12-386` |
| **`CustomActionEditorViewController`** | Form | Top bar: `Cancel`, `Save` (enabled when valid). Segmented type: `[Text | Shortcut | Paste]`. Details: Text field + `Append Return` switch; Shortcut key `UIMenu` + 4 modifier switches (`Ctrl`, `Alt`, `Shift`, `Cmd`); or Paste info row. | `CustomActionEditorViewController.swift:10-418` |

---

### 4.3 `ComposerView` & `ComposerAttachmentPreviewViewController`
Files: `Composer/ComposerView.swift`, `Composer/ComposerAttachmentPreviewViewController.swift`.
- **Visual Layout Skeleton**: Replaces KeyBar above keyboard. Optional top `56 pt` horizontal `attachmentTrayScrollView` of `ComposerAttachmentChipView`s (tap chip → full-screen `ComposerAttachmentPreviewViewController` with `Close`, `"Preview"`, `Share`; tap chip `×` → removes/cancels upload). Main bottom-aligned row (`top 1 pt` hairline):
  - `attachButton` (`paperclip`, hidden if `onAttachRequested == nil`)
  - Multiline `textView` (`.agentPrompt`, grows `1→5` lines, `1→3` at AX; subtracts `56 pt` when tray visible at non-AX)
  - `dismissButton` (`chevron.down` — hides composer & returns to KeyBar, keeping draft & ready chips)
  - `sendButton` (`"Send"`, `accent`)
- **Interactions**:
  - **Tap `Send`**: Sends draft (refuses if marked IME text or read-only/disconnected token mismatch).
  - **Long-press `Send` (`UIContextMenuInteraction`)**: Menu title `"Send"` with: `Send` (`paperplane`), `Send with Return` (`return.left`, checkmark `.on`/`.off` toggles `appendReturn`) (`ComposerView.swift:360-377`).

---

### 4.4 `HerdrHelpersViewController` & Related Helper Overlays
Files: `Helpers/HerdrHelpersViewController.swift`, `Helpers/HerdrHelperStripView.swift`, `Helpers/HerdrHelperActionBarView.swift`, `Helpers/HerdrQuickSendBarView.swift`, `Helpers/HerdrOrientationPopoverController.swift`, `Helpers/HcMessageInspectSheet.swift`.
- **`HerdrHelpersViewController` Presentation** (`HerdrHelpersViewController.swift:875-918`):
  - Compact width: `.pageSheet`, detents `[.medium(), .large()]`, grabber visible, `prefersScrollingExpandsWhenScrolledToEdge = false`, `largestUndimmedDetentIdentifier = .medium` (opens at `.large` if height `< 760 pt`).
  - Regular width: `.popover` anchored to `helpersButton` (or `moreButton` if hidden), `.up` arrow; size **`460 × 640 pt`** if container width `>= 1000 pt`, else **`420 × 560 pt`**, clamped clear of vertical folds.
- **Layout Skeleton**: Header row (`Helpers` + `Live` status, trailing `Refresh` `arrow.clockwise`, `Close` `xmark`) → optional peer-disconnected banner → horizontal `HerdrHelperStripView` (chips with status dot + `18 pt` mark + name + trailing `Finished (N)` toggle) → scrollable body (`HerdrHelperHeaderCardView` + read-only `HerdrPeekTranscriptCardView`, min `140 pt` tall) → floating `commandFeedbackLabel` toast → bottom **`HerdrHelperActionBarView`** (at most 1 prominent glass button + secondary glass + trailing `⋯` menu: `Copy output`, `Send…`, `Interrupt`, `Kill Helper` `.destructive` with alert, `Remove Record` `.destructive` for finished) OR **`HerdrQuickSendBarView`** (cancel `xmark`, message field, prominent `Send`; on `.blocked` refusal reveals `Open Terminal` + `Send Anyway`).
- **Auto-seen**: Selecting an unread non-working helper marks seen after **`1.0 s`** (`seenDelay = 1.0`).
- **Hardware keyboard**: `⌘[` / `⌘⇧[` / `⌘]` / `⌘⇧]` (prev/next), `⌘Return` (open in terminal), `⌘R` (refresh), `⌘1…⌘9` (jump to chip), `Esc` / `⌘W` (close).
- **`HerdrOrientationPopoverController`**: `.popover` (`420 × 480 pt`) on iPad or `.pageSheet` (`[.medium(), .large()]` / custom `lower-half`) on compact; shows `Done`, ancestry tree, optional activity, sibling buttons, actions (`Return to parent` primary, `Peek` secondary, `Pin to Home` secondary, `Return & Close Helper Tab` destructive).
- **`HcMessageInspectSheet`** (opened from terminal edit menu `"Read message"` when selection contains an `hc` envelope): `.pageSheet`, `[.medium(), .large()]`, grabber visible; sender header + `Done`, selectable read-only `bodyView`, collapsible `Reach details`, `Copy body` (primary), `Copy original` (secondary). Escape dismisses.

---

### 4.5 `HcHistoryViewController`, `CommandOutputSetupViewController`, Attachment Sheets, `VoicePreviewSheetViewController`
- **`HcHistoryViewController`** (`History/HcHistoryViewController.swift`): Read-only TextKit 1 `UITextView` on opaque `theme.terminal.background`; top `Load older history` glass button (`clock.arrow.circlepath`, hidden when `!hasMore`); bottom-right floating **`Back to Live`** glass pill (`arrow.down`) with `8 pt` accent dot when `newOutput == true`. Preserves scroll row when older history prepends.
- **`CommandOutputSetupViewController`** (`Composer/CommandOutputSetupViewController.swift`): `.formSheet` (`540 × 560 pt` custom fit detent + `.large()`), grabber visible, `Done` right bar button; body explanation + Bash & Zsh horizontal-scrolling mono snippet cards with `Copy setup snippet` buttons.
- **`AttachmentPickerSheetViewController`** (`Attachments/AttachmentPickerSheetViewController.swift`): `AttachmentSheetViewController` (`.formSheet`, custom `attachment.fit` detent + `.large()`, grabber, left `Cancel`). Inset-grouped rows (`.disclosureIndicator`): `Clipboard image` (`doc.on.clipboard`, only when clipboard has image), `Photos & videos` (`photo.on.rectangle`), `Edit image` (`crop`), `Files` (`folder`).
- **`AttachmentQualitySheetViewController`** (`Attachments/AttachmentQualitySheetViewController.swift`): Same sheet shell; left `Cancel`, right `Done`; `SheetSegmentedControl` (`[Smaller | Original]`), video size estimate (`monoMeta`), detail text, footer.
- **`ImageEditorViewController`** (`Attachments/ImageEdit/ImageEditorViewController.swift`): `.fullScreen` nav controller. Left `Cancel`, right `Done` (uploads edited PNG). Fixed `PKCanvasView` (`minimumZoomScale = 1, maximumZoomScale = 1` — **no pinch zoom**). Bottom bar: hint label, scrollable `SheetSegmentedControl` (`[Crop | Draw | Cover | Arrow | Box]`), `ImageInkPickerView` (ink/width when Draw/Arrow/Box), actions row (`Undo`, `Redo`, `Reset`). Pan gestures drive crop handles and Cover/Arrow/Box shapes.
- **`VoicePreviewSheetViewController`** (`Voice/VoicePreviewSheetViewController.swift`): `.formSheet` (`520 pt` wide, custom `voicePreview.fit` detent + `.large()`, grabber, left `Cancel`/discard). Target label, optional horizontal-scrolling `SheetSegmentedControl` style switcher (with edge fade masks), editable multiline transcript (`156–260 pt` resting height), optional error note, bottom button pair (`Insert & Enter` secondary leading, **`Insert`** prominent trailing; stacked with `Insert` first at AX). Swipe down discards unless `inserting == true`.

---

## 5. TerminalUI (`Packages/TerminalUI/Sources/`)

Files: `TerminalView.swift`, `TerminalView+Selection.swift`, `TerminalView+Scroll.swift`, `TerminalView+TextInput.swift`, `Wiring/TerminalView+Links.swift`, `Wiring/TerminalView+TapSelection.swift`, `Wiring/TerminalView+Paste.swift`, `Pointer/TerminalView+PointerInput.swift`, `Keyboard/TerminalView+HardwareKeyboard.swift`, `Keyboard/KeyRepeater.swift`, `Keyboard/TerminalCommand.swift`, `Selection/SelectionMenu.swift`, `Selection/TerminalSelectionPressRecognizer.swift`, `Selection/CleanUpCopyPanel.swift`, `Links/TerminalLinkActions.swift`, `TouchPolicy.swift`.

### Complete Gesture, Pointer & Input Table — `TerminalView`
| Interaction / Gesture | Recognizer / Threshold | Exact Behavior | Source |
|---|---|---|---|
| **Pinch / Zoom** | **NONE** | No `UIPinchGestureRecognizer` exists anywhere in `TerminalUI` (or the other 4 packages). Font size changes only via Settings / Appearance. | Verified via package-wide grep |
| **Single Tap** | `UITapGestureRecognizer` (`require(toFail: longPress)` & `require(toFail: doubleTap)`) | Priority order:<br>1. **Prompt click** (only if keyboard focused, no selection, no mouse reporting, not alt screen, no IME marked text, following bottom, visible cursor inside window): tapping editable prompt region sends horizontal arrow steps to move cursor + selection haptic.<br>2. **High-confidence link** (`singleTapOpens(link)` — no selection, `link.activation != nil`, `.opensOnSingleTap`, structured handler present for relative paths): opens immediately (`performLinkAction(.open)`).<br>3. **`TouchPolicy.onTap`**: if `hasSelection` → clears selection only; else reports mouse click (if mouse reporting enabled) and raises keyboard. Touch-down itself changes nothing (M65/M101). | `TerminalView+Links.swift:87-143`, `TouchPolicy.swift:24-27` |
| **Double Tap** | `UITapGestureRecognizer` (2 taps, `require(toFail: tripleTap)`) | Selects **word** (`SelectionTapGestures.wordRange`), fires selection haptic, shows handles + edit menu. | `TerminalView+TapSelection.swift:8-22, 30-37` |
| **Triple Tap** | `UITapGestureRecognizer` (3 taps) | Selects **logical line** (wrapped rows joined via `logicalLineRange`), fires selection haptic, shows handles + edit menu. | `TerminalView+TapSelection.swift:13-28, 30-37` |
| **Long Press** | `TerminalSelectionPressRecognizer` (direct touch only, **`0.28 s`**, `allowableMovement = 14 pt`; fails early on vertical flick `abs(dy) > 10 && abs(dy) > abs(dx)*1.2` or `abs(vy) > 70`) | Local even when mouse reporting is on (`SelectionGesturePolicy.longPressIsLocal == true`). Selects **whole link** if over a link, else **word**; starts `UITextLoupeSession`, fires selection haptic. Dragging extends selection + edge-scrolls (`40 pt` band, max `20 rows/s`). Release dismisses loupe & presents `UIEditMenuInteraction`. | `TerminalSelectionPressRecognizer.swift:6-39`, `TerminalView+Selection.swift:16-43, 102-122` |
| **Selection Handles** (`startHandle` / `endHandle`) | `UIPanGestureRecognizer` (`44 pt` target) | Drags selection edge with grab offset + `±0.5 row` nudge, shows loupe, edge-scrolls in `40 pt` band; release re-presents edit menu. | `TerminalView.swift:593-600`, `TerminalView+Selection.swift:45-68` |
| **Scroll (scrollback)** | Invisible `UIScrollView` (`alwaysBounceVertical`, `keyboardDismissMode = .interactive`, `scrollsToTop = true`) | Native momentum & bounce. Reaching top of local scrollback fires `onReachedHistoryTop` once per drag (`#898`, triggers `HcHistoryViewController`). Status bar tap scrolls to top. | `TerminalView.swift:577-590`, `TerminalView+Scroll.swift:150-241` |
| **Scroll (alt screen / mouse app)** | `scrollPan` (`1` touch) + `scrollTouch` (`0 s` simultaneous) | Converts pan/fling to wheel events through `TouchScroller`. Native `scrollView` scrolling is disabled. | `TerminalView+Scroll.swift:38-100` |
| **Spacebar Trackpad** | `beginFloatingCursor` / `updateFloatingCursor` / `endFloatingCursor` (plus 3rd-party keyboard `adjustTextPosition` fallback) | Freezes caret rect; sends arrow keys (`hStep: 6–14 pt`, `vStep: 14–24 pt`, vertical dominance on non-alt screen); haptic cooldown `40 ms`. No-op while IME `markedText` is active. | `TerminalView+TextInput.swift:109-120, 260-303` |
| **Indirect Pointer / Trackpad / Mouse** | `UIPointerInteraction` (`.verticalBeam`), drag (`indirectPointer`), secondary click (`.secondary`), hover, wheel (`allowedScrollTypesMask = .all`) | Drag selects or reports mouse drag; secondary click reports mouse or opens edit menu; wheel scrolls scrollback or reports wheel. | `TerminalView+PointerInput.swift:52-142` |
| **Hardware Keyboard** | `pressesBegan`/`pressesEnded` + `KeyRepeater` | Consumed keys repeat after **`0.5 s` initial delay**, every **`1/30 s` (`33.3 ms`)**, capped at `8` catch-up ticks. Registered `⌘` commands (`TerminalCommand.all`): `⌘K` (switch), `⌘[` (previous), `⌘N` (new), `⌘1…⌘5` (tools), `⌘W` (close), `⌘C` (copy), `⌘V` (paste), `⌘A` (select all). | `KeyRepeater.swift:7-42`, `TerminalCommand.swift:18-45`, `TerminalView+HardwareKeyboard.swift:41-95` |
| **Paste Safety** | `requestPaste` (edit menu, `⌘V`, KeyBar Paste) | Single-line or bracketed pastes go immediately; unbracketed multi-line paste triggers confirmation dialog (`services.confirmPaste`). Drops duplicates while dialog open. | `TerminalView+Paste.swift:14-31` |

### Selection Edit Menu (`UIEditMenuInteraction`) & Link Submenu
- **Link detection**: Only URL links are underlined (`TerminalView+Links.swift:184-199`, scan debounced `120 ms` normal / `400 ms` streaming); file links are NOT underlined but still respond to tap (`.high` confidence) and long-press.
- **No selection** (e.g., pointer secondary click / programmatic menu):
  1. `Paste` (only if `clipboardHasText`)
  2. `Select All`
  3. Plus `extraEditMenuBuilder` (see below).
- **With selection** (`SelectionMenu.swift:41-56`, `TerminalView+Selection.swift:241-258`):
  1. `Copy`
  2. `Copy as One Line` — only if `selectionIsMultiRow`
  3. **Link actions (inline in place of `Open`)** if selection covers an exact link (`TerminalLinkActions.swift:53-64`):
     - **File link**: `Open`, `Copy`, `Show in Files`
     - **URL link**: `Preview via SSH` (HTTP only, no credentials/whitespace/`%`), `Open in Browser`, `Copy`
  4. `Select All`
  5. `Paste` — only if `clipboardHasText`
  6. `Clean Up & Copy` — opens `CleanUpCopyPanelViewController`
  7. **Appended by `TerminalPageViewController.extraEditMenuBuilder`** (`CommandOutputMenu.swift:8-24`):
     - **`Output` submenu**: `Copy last output`, `Previous output`, `Next output`, `Copy whole buffer`, optional `Command output setup` (when no OSC 133 marks).
     - **`Read message`** (`text.alignleft`) — only when selection contains a parseable `hc` message envelope; opens `HcMessageInspectSheet`.

### `CleanUpCopyPanelViewController` (`Selection/CleanUpCopyPanel.swift`)
- **Presentation**: `.pageSheet` inside `UINavigationController`, detents `[.medium(), .large()]`, grabber visible.
- **Top bar**: `largeTitleDisplayMode = .never`, left **`Cancel`**, right **`Copy`** (`.done`).
- **Inset-grouped `UITableView`** (3 sections):
  1. **Options**: 3 `ShinSwitch` rows — `Join paragraphs`, `Remove quote prefixes`, `Repair links`.
  2. **Preview**: Editable mono `UITextView` (base height `180 pt`, Dynamic Type scaled; starts from agent-reflowed text while raw source kept for Restore).
  3. **Actions**: 3 tap rows — `Apply cleanup`, `Restore original`, `Undo` (disabled when `undoText == nil`).
- Copying dismisses sheet and clears terminal selection.

---

# Shinphony `native-ios` Ground-Truth Interaction Map — Part B

Scope: Read-only audit of Swift UIKit source code under `native-ios/Packages/{FilesUI,GitUI,ScreenUI,SettingsUI,NotifyUI}/Sources/`.

## Exact Source Inventory (via `find ... | xargs wc -l`)

| Package | Swift Files | Total Lines |
| --- | ---: | ---: |
| `FilesUI` | 18 | 6,574 |
| `GitUI` | 4 | 2,566 |
| `ScreenUI` | 19 | 11,441 |
| `SettingsUI` | 43 | 12,581 |
| `NotifyUI` | 7 | 1,172 |
| **Total** | **91** | **34,334** |

## Cross-Cutting Verified Facts (Zero-Assumption Highlights)

- **FilesUI row chrome:** `FileBrowserCell` contains ONLY monochrome file-type icon + wrapping file/folder name + tabular `monoMeta` (`size · modified`) + system `.disclosureIndicator` (directories only). **Zero inline download/delete/rename/more icons.**
- **GitUI top bar:** `repoCapsule` (`UIButton`, `showsMenuAsPrimaryAction = true`) and `moreButton` (`ellipsis`, `showsMenuAsPrimaryAction = true`) are dropdown menus. **`branchCapsule` is a plain `UIView` (`GitCapsuleView`), NOT interactive.**
- **GitUI rows:** Changes rows have **zero inline buttons** (no stage/unstage/discard icons) and **no context menu**; only a single trailing swipe (`Stage`/`Unstage`, neutral `theme.swipeNeutral`, **NO discard**). Changes section headers have inline `Stage All` / `Unstage All` text action buttons. History rows **DO** have an inline trailing `doc.on.doc` copy-hash button (44×44 pt). Context menus (`UIContextMenuInteraction`) live on **`GitDetailView`** (file header, hunk card, commit header), NOT on table rows.
- **ScreenUI toolbar:** `qualityButton` does **NOT** open a `UIMenu` dropdown — tapping it **cycles** `ScreenQualityChoice.allCases` (`.auto → .sharp → .balanced → .dataSaver → .auto`). `modeButton` toggles directly between `.trackpad` and `.directTouch`.
- **ScreenUI key strip:** `UILongPressGestureRecognizer` (`0.35s`) is attached **ONLY** to modifier keys (`Ctrl`, `Alt`, `Cmd`) to lock them (`stickyModifiers.lock`). **Arrow keys (`←`, `↑`, `↓`, `→`) have NO hold-to-repeat recognizer.**
- **SettingsUI Host Monitor:** Process rows (`HostMonitorProcessRow`) are **read-only** (`isAccessibilityElement = true`, no tap handler, no swipe actions, no context menu). `identityControl` IS tappable to copy the host address.
- **SettingsUI / HostMonitor polling note:** `HostMonitorPoller` polls (`firstDeltaDelay: 1s`, `interval: 3s`, `tickTimeout: 10s`, `idlePauseTicks: 200`), stopped synchronously on `viewWillDisappear`/`viewDidDisappear`/non-`.active` lifecycle. `ServerInfoViewController` polls Live Activity every `2s` (max 20 ticks). `NotificationsViewController` & `NotificationHostViewController` poll host progress every `5s` while foregrounded and `.queued`/`.running`.

---

## 1. FilesUI (`native-ios/Packages/FilesUI/Sources/`)

### 1.1 `FileBrowserViewController` (`Browser/FileBrowserViewController.swift`, `Browser/FileBrowserCell.swift`, `Browser/FileBrowserModel.swift`)

#### Visual Layout Skeleton & Chrome
- **Background:** `theme.groupedListBackground` (`FileBrowserViewController.swift:83, 307`).
- **Optional Navigation Bar (when presented modally via `FileBrowser.show`):**
  - Left: `.close` system bar button dismissing the modal (`FileBrowserViewController.swift:84-85`).
  - Title: last path segment of `model.currentPath`, or `"/"` (`FileBrowserViewController.swift:447`).
  - Note: Sort and Add/Upload are **explicitly NOT nav bar items** — they sit inside the page's inline `toolRow` so they remain visible when embedded as a child VC (`FileBrowserViewController.swift:102-104`).
- **Split-view threshold:** Two columns active ONLY when `previewBackend != nil && view.bounds.width >= 700 && !(AX && view.bounds.width < 1000)` (`FileBrowserViewController.swift:133-139`).
  - Left `listPane`: `40%` of safe area width (`multiplier: 0.40`, line `158`).
  - Center `columnSeparator`: `0.5 pt` `theme.hairline` (line `169`).
  - Right `previewPane`: remaining `60%`, hosting either `previewEmptyState` (`doc.text` 48×48 pt icon + `selectAFile` title2 + `"{items} · {folders}, {files} · {path}"` summary, lines `382-422, 790-798`) or embedded `FilePreviewViewController` / `FilePreviewEditorViewController` (lines `809-849`).
- **List Header (`headerStack`, vertical, spacing `ShinSpacing.sm`, lines `268-281`):**
  1. **Row 1 — `toolRow` (horizontal stack, spacing `ShinSpacing.xs`, lines `275-279`):**
     - `pathContainer` / `pathScroll` (`files.pathBar`, horizontal scroll, height `max(44, ceil(subheadline.lineHeight + 16))`, lines `216-226, 513`): capsule pill buttons for each ancestor directory (`theme.surfaceRaised`, continuous pill radius, current segment bold `theme.text`, parents regular `theme.textSecondary`, min width `44 pt`, lines `515-540`). Edge gradient fade mask (`pathFadeMask`, `24 pt` stop) when overflowing (`FileBrowserViewController.swift:564-589`).
     - `sortButton` (`files.sort`, `44×44 pt`, SF Symbol `arrow.up.arrow.down`, **`showsMenuAsPrimaryAction = true`**, lines `86-94`).
     - `uploadButton` (`files.upload`, `44×44 pt`, SF Symbol `plus`, **`showsMenuAsPrimaryAction = true`**, lines `95-101`).
  2. **Row 2 — `searchField` (`files.search`, `ShinContextSearchTextField`, height `>= 44 pt`, `theme.groupedFieldBackground`, 0.5pt `cardBorder`, lines `228-242`):** live case-insensitive name filter (`.editingChanged`).
  3. **Row 3 — `bannerRow` (hidden unless `model.state == .failed`, lines `248-266`):** `bannerLabel` (`files.banner`, `theme.error`) + `ShinTextAction` Retry button (`files.retry`, `link: true`, calls `model.retry()` which reconnects backend first).
- **Body Table (`files.table`, `.insetGrouped`, lines `303-336`):**
  - Pull-to-refresh `UIRefreshControl` (`files.refresh`, lines `311-314`).
  - Empty label (`files.empty`): `noFilesHere` or `noMatchingFiles`.
  - Centered `UIActivityIndicatorView` (`spinner`) when `.loading`.
- **Bottom `transferBar` (`files.transferBar`, height `0` hidden / `64 pt` active / `44 pt` failed or cancelled, lines `340-380, 483-504`):**
  - `transferLabel` (`subheadline`), `transferProgress` (`UIProgressView`, hidden if fraction is nil), trailing `transferCancel` text button (`44×44 pt` min, hidden when failed/cancelled).
  - When download completes, automatically presents `UIActivityViewController` for `lastDownloadedURL` (`FileBrowserViewController.swift:498-502, 506-510`).
- **Row Layout (`FileBrowserCell`, `Browser/FileBrowserCell.swift:12-147`):**
  - `iconView` (24×24 pt, SF Symbol pointSize 20, `theme.textSecondary`: `folder` for dir, `link` for symlink, extension-mapped monochrome symbol otherwise — `FileBrowserModel.swift:426-447`).
  - `nameLabel` (`body`, `theme.text`, wrapping `numberOfLines = 0`).
  - `metadataLabel` (`monoMeta`, `theme.textSecondary`, `size · yyyy-MM-dd HH:mm` with non-breaking spaces/hyphens). Hidden if empty.
    - **Inline trailing (right-aligned)** when `wide && !AX && inlineMetadata` (single-column `≥ 700 pt` or two-column `≥ 975 pt`, line `884`).
    - **Stacked beneath name (left-aligned)** when compact, AX, or narrow two-column.
  - `accessoryType`: **`.disclosureIndicator` for directories, `.none` for files** (`FileBrowserCell.swift:92`).
  - Selection surface: `theme.selectedSurface` over `theme.raised` grouped card (`FileBrowserCell.swift:59-64`).
- **Inline Buttons Audit:**
  - **DO appear on row:** None (whole row is selectable; trailing chevron only for directories).
  - **DO NOT appear on row:** No inline download button, no inline delete button, no inline rename button, no inline `⋯` menu button, no inline share/terminal button.

#### Complete Interaction Table (`FileBrowserViewController`)

| Trigger | Action / Items (Exact Order) | Icon / Color / Flags | Presentation / Target | Source Ref |
| --- | --- | --- | --- | --- |
| Tap row (directory) | Deselects row, calls `model.open(entry)` | — | Replaces current listing in place | `FileBrowserViewController.swift:891-895` |
| Tap row (file, wide split) | Keeps selection, embeds `FilePreviewViewController` in right `previewPane` | — | Inline right column | `FileBrowserViewController.swift:896-899` |
| Tap row (file, compact) | Deselects row, calls `onOpenFile(entry)` (or `startDownload(entry)` if `onOpenFile == nil`) | — | Delegated to parent (app pushes/sheets preview) | `FileBrowserViewController.swift:900-905` |
| Tap breadcrumb pill | Navigates to ancestor directory (`model.goToAncestor(path)`) | — | In-place listing load | `FileBrowserViewController.swift:591-595` |
| Pull-to-refresh | `model.refresh()` | — | In-place | `FileBrowserViewController.swift:743-745` |
| Search text change | Live filter `model.setSearch(text)` | — | In-place filter | `FileBrowserViewController.swift:614-616` |
| Tap Retry banner button | `model.retry()` (reconnects backend then reloads) | `theme.accent` link text | In-place | `FileBrowserViewController.swift:256-258` |
| Tap Transfer Cancel | `model.cancelTransfer()` | `theme.accent` plain text | Cancels active Task | `FileBrowserViewController.swift:747-749` |
| Tap `+` (`uploadButton`) `UIMenu` | 1. New Folder<br>2. New File<br>3. Upload from Files<br>4. Upload from Photos | 1. `folder.badge.plus`<br>2. `doc.badge.plus`<br>3. `folder`<br>4. `photo.on.rectangle` | 1–2: `FileBrowserCreateViewController` `.formSheet` (`440×300`, custom fit detent + `.large()`, grabber)<br>3: `UIDocumentPickerViewController(.data, asCopy: true)`<br>4: `PHPickerViewController([.images, .videos], limit: 0)` | `FileBrowserViewController.swift:694-699, 707-720, 759-764, 1234-1252` |
| Tap Sort (`sortButton`) `UIMenu` | Title: `Sort`<br>1. Name (A→Z, asc)<br>2. Name (Z→A, desc)<br>3. Size (smallest first, asc)<br>4. Size (largest first, desc)<br>5. Date (oldest first, asc)<br>6. Date (newest first, desc) | Checkmark `state: .on/.off` on active item (no SF Symbols) | In-place sort (directories always first, `FileBrowserModel.swift:409-412`) | `FileBrowserViewController.swift:689-704` |
| Long-press row (`contextMenuConfigurationForRowAt`) | 1. Rename<br>2. Copy path<br>3. Download *(files only; omitted for directories)*<br>4. Delete | 1. `pencil`<br>2. `doc.on.doc`<br>3. `arrow.down`<br>4. `trash`, **`.destructive`** | 1: Rename `.formSheet`<br>2: Copies `entry.path`<br>3: Temp download → `UIActivityViewController`<br>4: Delete `.alert` confirmation | `FileBrowserViewController.swift:908-925` |
| Trailing swipe row | 1. Delete (outermost/rightmost in `actions: [delete, rename]`)<br>2. Rename | 1. `.destructive` (system red, no icon)<br>2. `.normal`, `bg: theme.swipeNeutral` (no icon) | 1: Delete `.alert`<br>2: Rename `.formSheet` | `FileBrowserViewController.swift:928-939` |
| Leading swipe row | **None** | — | — | Not implemented |
| Delete confirmation alert | Title: Delete `"name"`? / Cancel, Delete | Cancel `.cancel`, Delete `.destructive` | `UIAlertController(.alert)` | `FileBrowserViewController.swift:775-786` |

### 1.2 `FileBrowserRenameViewController` & `FileBrowserCreateViewController` (`Browser/FileBrowserViewController.swift:942-1290`)

- **Presentation:** `.formSheet` (`UINavigationController`), `shinNeverMinimizeBar()`.
  - Rename size: `440×280 pt`, compact detents `[custom fit, .large()]`, grabber visible, `prefersScrollingExpandsWhenScrolledToEdge = false` (lines `1027-1062`).
  - Create size: `440×300 pt`, compact detents `[custom fit, .large()]`, grabber visible (lines `1215-1251`).
- **Top bar:** Left `Cancel` (`.plain`); Right `Rename` (`files.renameConfirm`, `.done`) or `Create` (`files.createConfirm`, `.done`).
- **Body:**
  - Rename: single `ShinContextTextField(.searchAndNaming)` (`files.renameField`, auto-focuses and selects stem before extension on `viewDidAppear`, lines `1019-1024`) + `errorLabel` (`theme.error`).
  - Create: `subtitleLabel` (`files.createPath`, `"In {path}"`, middle-truncated) + `ShinContextTextField(.searchAndNaming)` (`files.createField`, auto-focuses on `viewDidAppear`) + `errorLabel` (`files.createError`, `theme.error`).
- **Inline buttons:** None.

### 1.3 `DirectoryPickerViewController` (`DirectoryPicker.swift`, `DirectoryPickerViewController.swift`)

- **Presentation:** `UINavigationController` `.formSheet`, `preferredContentSize: 540×620` (`DirectoryPicker.swift:16-17`), `shinNeverMinimizeBar()`.
- **Top bar:** Left `Cancel` (`.plain`), Title = last path component or `"/"`, Right `Choose` (`.done`) (`DirectoryPickerViewController.swift:54-67`).
- **Stacked header controls above `.insetGrouped` table (`dirpicker.table`):**
  1. `pathScroll` (horizontal breadcrumb text buttons in `theme.accent` separated by `"/"` labels, height `>= 44 pt`, lines `83-89, 297-327`).
  2. `hiddenRow` (`ShinSwitchRow`, `dirpicker.hiddenToggle`, "Show hidden", height `>= 44 pt`, lines `91-98`).
  3. `filterField` (`dirpicker.filter`, `ShinContextSearchTextField`, prefix filter `lowercased().hasPrefix`, `DirectoryPickerModel.swift:115`, lines `100-113`).
  4. `bannerLabel` (`dirpicker.banner`, `theme.error`) + `retryButton` (`dirpicker.retry`, inline or stacked at AX sizes, lines `115-134, 199-209`).
- **Table sections:**
  - Section 0 (only when `isAtStart && !recentsVisible.isEmpty`, max 5 recents): header `"Recent"`, rows show `clock.arrow.circlepath` + full path + `.disclosureIndicator`.
  - Listing section: header = `model.currentPath`, rows show `folder`/`doc` icon + name + `.disclosureIndicator` (only directories/symlinks are selectable).
- **Interactions:**
  - Tap recent row → `model.jumpToAncestor(path)` in place.
  - Tap directory/symlink row → `model.open(entry)` and **pushes** a new `DirectoryPickerViewController` onto `navigationController` (`DirectoryPickerViewController.swift:386-399`).
  - Tap breadcrumb pill → `navigationController?.popToRootViewController(animated: true)` then `model.jumpToAncestor(path)`.
  - Tap `Choose` → resolves `realPath`, saves to recents, dismisses with path.
  - Tap `Cancel` → dismisses with `nil`.
  - **No swipe actions, no context menu, no `UIMenu`, no inline row buttons.**

### 1.4 `FilePreviewViewController` (`Preview/FilePreviewViewController.swift`)

#### Visual Layout Skeleton & Chrome
- **Background:** `theme.canvas` (`FilePreviewViewController.swift:72`).
- **Header (`headerStack`, lines `137-205`):**
  1. `titleRow` (horizontal): `kindLabel` (`preview.kind`, `.headline`, file name) + `copyButton` (`preview.copy`, `ShinIconButton`, `doc.on.doc`, 44×44 pt min; visible ONLY for loaded non-empty `.code`, `.text`, `.empty`, `.markdown` — hidden for images/binary/media/loading, lines `424-428`).
  2. `metadataScroll` (`preview.metadata`, horizontal scroll, hidden if empty): `monoMeta` chips (`lineTarget` chip like `"L42"` in `theme.accent`, file kind label, size, image `WxH`, octal mode, formatted date).
  3. `pathLabel` (`preview.path`, `monoMeta`, middle-truncated, wraps at AX).
  4. `errorLabel` (`preview.error`, `subheadline`, `theme.error`, hidden on `notFound`).
- **Content Area (`contentContainer`, lines `207-288`):**
  - `.code` / `.text` / `.empty`: read-only selectable `UITextView` (`preview.code`) on `theme.raised` card (`0.5pt cardBorder`, continuous card radius). Highlights `lineTarget` range with `theme.accent` alpha `0.16` and centers it once on layout (lines `467-498`).
  - `.markdown`: `MarkdownDocumentView` (`preview.markdown`, `UICollectionView` diffable data source, 1 cell per top-level block, lines `217-230`).
  - `.image`: `UIImageView` (`preview.image`, `.scaleAspectFit`, `theme.raised` card).
  - `.video` / `.audio` / `.pdf` / `.archive` / `.media`: centered `placeholderStack` (`preview.placeholder`) with SF Symbol (`play.rectangle` / `waveform` / `doc.richtext` / `archivebox` / `doc`), title, `"downloads temp copy"` message, and `openLocallyButton` (`preview.openLocally`, `ShinTextAction`, `link: true`).
  - `.binary` or `notFound`: centered placeholder without `openLocallyButton`.
  - Centered `spinner` while loading or async-parsing Markdown (`> 64 KB`, line `19, 526`).
- **Bottom Floating Glass Action Bar (`actionBar`, `preview.actionBar`, `ShinGlass` capsule max radius 20, lines `306-367`):**
  - Plain `ShinTextAction` buttons (NO glass-on-glass), height `>= 44 pt`.
  - **Order (left→right, or vertical stack if AX / `width < 370` / scaled body `> 21 pt`):**
    1. `Share` (`preview.share`)
    2. `Open in Terminal` (`preview.openTerminal`)
    3. `Edit` (`preview.edit`, `confirm: true`; hidden when `!model.isEditable`, disabled while loading)
  - Note: No inline row buttons inside the bar other than these 3 actions.

#### Preview → Edit Transition & Markdown Interactions
- **Preview → Edit transition:**
  - Tapping `Edit` invokes `onEdit?()`. When embedded in `FileBrowserViewController` split view, `installEmbedded(FilePreviewEditorViewController(...), editing: true)` swaps the right pane seamlessly sharing the same `FilePreviewModel` (`FileBrowserViewController.swift:817-833`).
  - Tapping `Done` in editor returns to preview via `onDone?()` (`FileBrowserViewController.swift:834-837`). If `model.isDirty`, shows a `UIAlertController(.alert)`: `"Discard changes?"` with **Discard changes** (`.destructive`) and **Keep editing** (`.cancel`) (`FilePreviewEditorViewController.swift:306-322`).
- **Markdown Block Interactions (`Preview/Markdown/MarkdownBlockViews.swift`, `MarkdownDocumentView.swift`):**
  - Links (`MarkdownTextView`, lines `161-164`): `UITextViewDelegate.primaryActionFor` invokes `onOpenLink(url)` (app hook or `UIApplication.shared.open`).
  - Task list checkboxes (`MarkdownListView`, lines `207-227`): **Read-only** static `UIImageView` (`checkmark.square.fill` / `square`), **not interactive**.
  - Tables (`MarkdownTableView`, lines `657-793`): horizontally scrollable `UIScrollView` grid; no cell actions.
  - Code blocks (`MarkdownCodeBlockView`, lines `379-654`):
    - Header buttons (trailing order): `sourceToggleButton` (only when Mermaid diagram parsed), `expandButton` (only when Mermaid diagram parsed), `copyButton` (`doc.on.doc` → flips to `checkmark` for `1.5s`, lines `629-653`).
    - Code body: horizontally scrollable `UIScrollView`.
    - Mermaid diagram body: horizontally scrollable `diagramScrollView`; **tap anywhere on `diagramView` OR tap `expandButton` (`arrow.up.left.and.arrow.down.right`)** presents `MermaidFullscreenViewController` (`MarkdownBlockViews.swift:462-464, 622-627`).
    - `sourceToggleButton` toggles between rendered diagram (`chevron.left.forwardslash.chevron.right`) and source code (`point.3.connected.trianglepath.dotted`) and invalidates collection layout (`MarkdownBlockViews.swift:599-620`).

### 1.5 `MermaidFullscreenViewController` (`Preview/Markdown/MermaidFullscreenViewController.swift`)

- **Presentation:** `.fullScreen` modal (`MermaidFullscreenViewController.swift:33`).
- **Top bar:** `titleLabel` (`"Mermaid"`, `.headline`) · spacer · `copyButton` (`doc.on.doc`, copies Mermaid source) · `doneButton` (`ShinTextAction`, `confirm: true`, dismisses), followed by 1px hairline divider (`lines 42-65`).
- **Body:** `UIScrollView` (`minimumZoomScale: 0.5`, `maximumZoomScale: 4.0`, `bouncesZoom: true`, lines `69-72`).
  - Initial zoom: `fitScale` (clamped `[0.5, 1.0]`, lines `111-118`).
  - **Double-tap (`UITapGestureRecognizer`, `numberOfTapsRequired = 2`, lines `80-82, 134-152`):** toggles between `1.0x` (if `> 1.01`) and `2.2x` centered on tapped diagram point; dynamically updates `diagramView.contentScaleFactor` up to `8x` (budgeted at `16,000,000` backing pixels, lines `10-12, 161-169`).
  - **Pinch & Pan:** native `UIScrollView` zoom + scroll panning; centered via `contentInset` (`lines 154-159`).

### 1.6 `FilePreviewEditorViewController` (`Preview/FilePreviewEditorViewController.swift`)

- **Header:** `titleLabel` (`editor.title`, appends edited suffix when `model.isDirty`) + trailing `doneButton` (`editor.done`, `44×44 pt` min); below it `statusLabel` (`editor.status`, saving/error) + `spinner` (`lines 108-143`).
- **Body:** Editable `ShinContextTextView(inputContext: .codeEditor)` (`editor.text`), autocorrection/autocap/smart quotes/dashes/insert-delete/spellcheck all `.no`, `keyboardDismissMode = .interactive` (`lines 19, 145-163`). Auto-places cursor at `lineTarget` on `viewDidAppear` (`lines 275-282`).
- **Bottom Floating Glass Action Bar (`editor.actionBar`, pinned above `keyboardLayoutGuide` while visible, lines `191-241`):**
  1. `Share` (`editor.share`)
  2. `Open in Terminal` (`editor.openTerminal`)
  3. `Save` (`editor.save`, `confirm: true`, enabled only when `model.canSave`)
- **Discard alert:** On `Done` while dirty → `UIAlertController(.alert)` with `Discard changes` (`.destructive`) and `Keep editing` (`.cancel`) (`lines 306-322`).

---

## 2. GitUI (`native-ios/Packages/GitUI/Sources/`)

### 2.1 `GitWorkspaceViewController` (`GitWorkspaceViewController.swift`, `GitWorkspaceModel.swift`, `GitRootHandoff.swift`)

#### Visual Layout Skeleton & Chrome
- **Background:** `theme.gitGroupedPage` (`surfaceRaised` in App Light, `canvas` in Dark, `lines 941-943`).
- **Layout Breakpoint:** Two-column side-by-side when `usableContentWidth >= 700` (list sidebar `34%` clamped `300–420 pt`, or `46%` at AX; 1 pt hairline divider; `detailView` fills remainder). Narrow (`< 700 pt`) shows either list OR `detailView` with `detailNavBar` replacing header (`lines 422-447, 504-522`).
- **Top Chrome (`chromeStack`, lines `226-234`):**
  - **Narrow Detail Mode ONLY — `GitDetailNavBarView` (`git.detailNavBar`, height `44 pt`, lines `1347-1486`):**
    - Leading: `Close` button (`git.detailNavClose`, calls `model.dismissDetail()`).
    - Center: `titleLabel` (file basename or commit `shortHash`).
    - Trailing: `Stage` / `Unstage` button (`git.detailNavStage`, 600 weight, visible only in `.changes` with selected file).
    - AX sizes: title spans full top row, Close and Stage/Unstage sit underneath.
  - **List / Two-Column Mode — `headerContainer` (`lines 117-224`):**
    1. **Row 1 — `headerBar` (`git.header`, `ShinGlass`, rounded `controlContinuous`, lines `172-192`):**
       - `repoCapsule` (`git.repoCapsule`, **`UIButton`, `showsMenuAsPrimaryAction = true`**, `folder` 20×20 icon + `repoLabel` middle-truncated). Disabled while `workspaceLoading`.
       - `branchCapsule` (`git.branchCapsule`, **`GitCapsuleView: UIView` — NOT a button, NO menu, NO tap handler**; `theme.surfaceRaised` pill, `arrow.triangle.branch` 16×16 icon + `monoMeta` `branchLabel` or `"—"`).
       - `moreButton` (`git.moreMenu`, `44×44 pt`, SF Symbol `ellipsis`, **`UIButton`, `showsMenuAsPrimaryAction = true`**). Disabled while `workspaceLoading || remoteBusy != nil`.
       - At AX sizes, `headerInnerStack` stacks vertically.
    2. **Row 2 — `modeScroll` / `modeControl` (`git.mode`, `UISegmentedControl`, max width `360 pt`, height `>= 44 pt`, lines `194-213`):**
       - Segment 0: `Changes`
       - Segment 1: `History`
- **List Pane (`tableView`, `git.table`, `.insetGrouped`, `UIRefreshControl` `git.refresh`, lines `292-313`):**
  - Centered `emptyView` (`git.empty`): `checkmark.circle` (Changes) or `clock` (History) + `emptyTitle` + `modeStatus`.
  - Centered `spinner` when loading / remote busy.
  - Table footer (`tableFooter`, lines `533-570`): middle-ellipsized 1-line `statusLabel` (`git.status`) + centered `Load more commits` text link button (`git.loadMore`, shown only when `mode == .history && historyHasMore`).
- **Changes Section Headers (`GitChangesHeaderView`, lines `748-776, 886-930`):**
  - Non-empty groups only, **Staged first**, then **Changes** (unstaged).
  - Header layout: `titleLabel` (`.footnote`, `theme.textSecondary`) + **inline trailing `ShinTextAction` link button**:
    - Staged group: `Unstage All` (`git.unstageAll`)
    - Changes group: `Stage All` (`git.stageAll`)
  - At AX sizes, action button stacks under title.
- **Changes Row Layout (`GitChangeCell`, lines `1011-1163`):**
  - `badgeBackground` (min 28×28 rounded square, semantic tone tint 14% alpha) + single-letter `badgeLabel`:
    - `M` warning (modified/ignored/unknown), `A` success (added/untracked), `D` danger (deleted), `R` neutral (renamed/copied), `U` danger (unmerged) (`GitWorkspaceModel.swift:58-72`).
  - `labels`: `pathLabel` (`monoMeta`, middle-ellipsis on 1 line, wraps at AX) + optional `originalLabel` (`footnote`, `"from {path}"`, hidden if nil).
  - `summaryLabel` (`monoMeta`, right-aligned; `+{additions}` in `theme.success`, `−{deletions}` in `theme.danger`; hidden if both 0; stacks under path at AX).
  - **DO appear on Changes row:** None (pure display row).
  - **DO NOT appear on Changes row:** **NO inline stage/unstage button, NO inline discard button, NO inline copy button, NO chevron.**
- **History Row Layout (`GitCommitCell`, lines `1165-1343`):**
  - `labels`:
    - `refsStack` (horizontal capsules, vertical at AX; `theme.surfaceRaised` pills displaying cleaned `--decorate` refs, hidden if empty).
    - `subjectLabel` (`body`, wrapping).
    - `metaRow`: `shaLabel` (`monoMeta`, `shortHash`, `theme.textTertiary`) + `metaLabel` (`footnote`, `"{author} · {relativeDate}"`).
  - **Trailing inline button (`copyButton`, `44×44 pt`, SF Symbol `doc.on.doc`, `theme.textSecondary`):** copies full `commit.hash` to pasteboard and updates `statusLabel` (`lines 831-835, 1221-1226, 1327-1333`).
  - **DO appear on History row:** Inline `doc.on.doc` copy-hash button (44×44 pt).
  - **DO NOT appear on History row:** No chevron, no checkout/revert/cherry-pick/more button.
- **Detail Pane (`GitDetailView`, `git.detail`, lines `1496-1873`):**
  - Vertical `UIScrollView` stack (`ShinSpacing.md` spacing).
  - **Changes diff:**
    - Optional file header (`git.detail.fileHeader`, `.headline`, hidden on narrow single-file diffs where `detailNavBar` already shows the name, line `624`). On wide two-column layout, inline `stageButton` (`git.stageAction`, `ShinTextAction`, `"Stage"`/`"Unstage"`) sits trailing beside header (or in a trailing spacer row when header is hidden, lines `1554-1565, 1656-1666`).
    - Hunk cards (`git.diff.hunk`, `theme.raised`, continuous card radius):
      - Hunk header band (`git.diff.hunkHeader`, `theme.text` at 8% alpha, `monoMeta`).
      - Diff lines (`git.diff.line.{added|removed|context|metadata}`): `oldLine newLine` (4-char padded `monoMeta`) + marker (`+` / `−` / `\` / space) + `line.content`. Added bg `theme.success` 12% alpha; Removed bg `theme.danger` 12% alpha. At AX sizes line numbers + marker stack above content.
  - **Commit detail (`renderCommitDetail`, lines `1824-1873`):**
    - `headStack` (`git.detail.commitHead`): title (`title2`), `"{hash8} · {author} · {date}"` (`monoMeta`), body (`body`), stat lines (`monoMeta`), followed by parsed diff hunk cards for every changed file.

#### Complete Interaction Table (`GitWorkspaceViewController`)

| Trigger | Action / Items (Exact Order) | Icon / Color / Flags | Notes / Presentation | Source Ref |
| --- | --- | --- | --- | --- |
| Tap `repoCapsule` `UIMenu` | Title: `Repository`<br>1..N: each `model.pathOptions` (`label` + `subtitle: path`)<br>Last: `Parent folder` | Options: `folder`<br>Parent folder: `arrow.up` | Switches root & reloads workspace | `GitWorkspaceViewController.swift:636-656` |
| Tap `branchCapsule` | **None** | — | Read-only `UIView` | `GitWorkspaceViewController.swift:23, 141-162` |
| Tap `moreButton` (`⋯`) `UIMenu` | Title: `Repository actions`<br>1. Refresh<br>2. Fetch<br>3. Pull<br>4. Push | 1. `arrow.clockwise`<br>2. `arrow.down.to.line`<br>3. `arrow.down`<br>4. `arrow.up` | Executes workspace reload or remote verb (`performRemote`) | `GitWorkspaceViewController.swift:658-677` |
| Tap segmented control | Switch `Changes` ↔ `History` | — | In-place list switch (no network call) | `GitWorkspaceViewController.swift:625-628` |
| Tap section header action | `Stage All` (unstaged section) / `Unstage All` (staged section) | `ShinTextAction` (`link: true`) | Iterates files, stops at first error, reloads status | `GitWorkspaceViewController.swift:802-819` |
| Tap Change row | Select file, load diff (`presentDetail: !isTwoColumnLayout`) | — | Wide: updates right pane; Narrow: hides list & header, shows `detailNavBar` + `detailView` | `GitWorkspaceViewController.swift:841-844` |
| Tap Commit row | Select commit, load `git show` (`presentDetail: !isTwoColumnLayout`) | — | Same wide/narrow behavior | `GitWorkspaceViewController.swift:845-848` |
| Tap inline `copyButton` on Commit row | Copies full `commit.hash`, updates `statusLabel` | `doc.on.doc`, `44×44 pt` | Immediate pasteboard write | `GitWorkspaceViewController.swift:831-835` |
| Tap `Stage`/`Unstage` (`detailNavStage` or `git.stageAction`) | Calls `model.unstageSelected()` or `model.stageSelected()` | 600 weight `theme.text` | Reloads status | `GitWorkspaceViewController.swift:580-588, 608-622` |
| Tap `Close` (`detailNavClose`) | `model.dismissDetail()` | `theme.text` | Returns narrow view to list + header | `GitWorkspaceViewController.swift:224` |
| Tap `Load more commits` | `model.loadMoreHistory()` | `ShinTextAction` (`link: true`) | Also auto-triggers on scroll within `120 pt` of bottom | `GitWorkspaceViewController.swift:536-539, 878-884` |
| Trailing swipe on Change row | 1. `Unstage` (if staged) or `Stage` (if unstaged) | `.normal`, `bg: theme.swipeNeutral` (no icon) | **NO discard action exists in GitUI** | `GitWorkspaceViewController.swift:854-875` |
| Trailing swipe on History row | **None** | — | Returns `nil` | `GitWorkspaceViewController.swift:857` |
| Leading swipe on any row | **None** | — | Not implemented | — |
| Long-press on list rows | **None** | — | Not implemented | — |
| Long-press `GitDetailView` file header (`UIContextMenuInteraction`) | 1. Copy path<br>2. Copy file diff *(if hunks non-empty)* | `doc.on.doc` | Writes to pasteboard | `GitWorkspaceViewController.swift:1652-1655` |
| Long-press `GitDetailView` hunk card (`UIContextMenuInteraction`) | 1. Copy hunk | `doc.on.doc` | Writes unified patch of hunk | `GitWorkspaceViewController.swift:1670` |
| Long-press `GitDetailView` commit head (`UIContextMenuInteraction`) | 1. Copy message<br>2. Copy hash | `doc.on.doc` | Writes message (`title` + `\n\n` + `body`) or full hash | `GitWorkspaceViewController.swift:1864-1867` |
| Pull-to-refresh | `model.loadWorkspace()` | — | Disabled while `workspaceLoading` | `GitWorkspaceViewController.swift:630-634, 709` |

*(No commit compose sheet, no branch switcher, no discard confirmation alert, no stash/rebase/merge UI in `GitUI`.)*

---

## 3. ScreenUI (`native-ios/Packages/ScreenUI/Sources/`)

### 3.1 `ScreenViewController` (`UI/ScreenViewController.swift`, `UI/ScreenSetupCardView.swift`)

#### Layer Stack & Visual Layout Skeleton
Pinned inside `safeAreaLayoutGuide` (with vertical fold clearance via `folds: [CGRect]` and `ScreenHUDPlacement.slot`, `ScreenViewController.swift:1430-1442`):
1. **`videoStageView` (`screen.stage`, clipped to safe area):**
   - `videoView` (`screen.video`, `CAMetalLayer` off-main serial render loop, `CADisplayLink` demand-driven 30–120 Hz, `lines 323-650`).
     - `cursorOverlayView` (`screen.cursor`, vector arrow or host PNG cursor, `lines 13-96`).
   - `magnifierLensView` (`screen.magnifierLens`, hidden unless active; 180×120 pt rounded card, `1.5pt` border, top-trailing magnification badge `"{mag}x"`, `ScreenControlsToolbarView.swift:928-1072`).
   - `touchSurfaceView` (`screen.touchSurface`, transparent multi-touch surface, `isMultipleTouchEnabled = true`, forwards raw touches + attaches `UIPinchGestureRecognizer(cancelsTouchesInView: false)`, `ScreenViewController.swift:147-191, 1141-1143`).
2. **`keyboardBridgeView` (`screen.keyboardBridge`, 1×1 pt hidden `UITextInput` first responder, `ScreenKeyboardBridgeView.swift:180-217`).**
3. **Top HUD — `hudCapsule` (`screen.hud`, `ShinCapsuleSurface`, `isUserInteractionEnabled = false`, lines `1307-1347`):**
   - 6×6 pt `hudDotView` (`theme.success` normal, `theme.warning` dataSaver, `theme.textSecondary` reconnecting hold).
   - `hudLabel` (`screen.hud.label`, `monoMeta`): `"{server} · {W}×{H} · {quality}"` / `"Region HD · {quality}"` / `"Paused"` / `"Reconnecting…"`. Non-breaking spaces before `·`.
4. **Input Blocked Banner — `inputBlockedCapsule` (`screen.inputBlockedBanner`, stacked below `hudCapsule`, lines `1349-1391`):**
   - `lock.shield` 18×18 pt (`theme.warning`) + platform-specific `inputBlockedMessage` (`footnote`). Hidden unless `controller.isInputBlocked && desktopState == .active`.
5. **Bottom Floating Controls Stack — `controlsStackView` (`screen.controlsStack`, max width `420 pt`, pinned above `keyboardLayoutGuide.topAnchor - ShinSpacing.sm`, lines `1393-1425`):**
   - Top (when visible): **`ScreenKeyStripView`** (`screen.keyStrip`, `ShinGlass` card radius).
   - Bottom: **`ScreenControlsToolbarView`** (`screen.controlsToolbar`, `ShinGlass` capsule when collapsed / card radius when expanded).
6. **Full-Screen State Views (mutually exclusive with live controls):**
   - **Desktop Overlay (`screen.desktopOverlay`, 86% `canvas` scrim, centered card max `340 pt`, lines `1457-1511`):**
     - `.locked`: `lock.fill` + `"Locked"` + `"Unlock to continue"`.
     - `.secure`: `exclamationmark.shield.fill` + `"Secure screen"` + `"System prompt"`.
     - Controls & touch surface hidden while active.
   - **Connecting / Reconnecting (`screen.connecting`, lines `1513-1554, 1940-1988`):**
     - `ShinSourceBadge` + spinner + title + stage description + `Cancel` (`screen.connecting.cancel`, `ShinGlassButton`, calls `controller.close()`).
     - **Reconnect Hold (OD-7):** during automatic retry 1 with an existing frame (max `2.0s`), keeps last frame visible at `alpha = 0.55` behind `"Reconnecting…"` HUD; hides toolbar/touch/keyStrip (`lines 1957-1974`).
   - **Error (`screen.error`, centered `raised` card, lines `1556-1607`):**
     - `exclamationmark.triangle` (`theme.danger`) + title (timed out / disconnected) + message + full-width prominent `Reconnect` button (`screen.error.reconnect`, `arrow.clockwise`).
   - **Setup Card (`screen.setup`, `ScreenSetupCardView`, preferred width `360 pt`, `UI/ScreenSetupCardView.swift`):**
     - `display` icon + title + platform subtitle.
     - Optional checklist (when `phase != .idle`): rows `hook`, `app`, and (macOS/Linux) `permission` with dot / spinner / checkmark indicator.
     - Phase buttons:
       - `.idle`: single prominent primary button (`screen.setup.primary`: Install / Turn on / Permissions).
       - `.failed`: red message + primary button.
       - `.timedOut`: secondary message + prominent `Check again` (`screen.setup.checkAgain`) + `Open settings again` (`screen.setup.openSettings`).
       - `.waitingForPermission`: `Open settings again` text action.
   - **Closed (`screen.closed`, lines `1689-1731`):**
     - `ShinSourceBadge` + title + subtitle + prominent `Connect` (`screen.closed.connect`, min width `180 pt`).

#### `ScreenControlsToolbarView` — Exact Collapsed vs Expanded Controls (`Controls/ScreenControlsToolbarView.swift:440-926`)

- **Collapsed state (`controls.isCollapsed == true`, capsule glass, centered):**
  - **1 control:** `expandButton` (`screen.toolbar.expand`, chromeless, current mode symbol + `"Controls"` title). Tap expands (`setCollapsed(false)`).
- **Expanded state (`controls.isCollapsed == false`, card glass, max 420 pt wide):**
  - **Standard layout (2 rows):**
    - **Row 1 (topRow):**
      1. `modeButton` (`screen.toolbar.mode`, flexible width, `rectangle.and.hand.point.up.left` or `hand.point.up.left` + `"Trackpad"` / `"Direct Touch"`). Tap toggles mode directly.
      2. `qualityButton` (`screen.toolbar.quality`, equal width with modeButton, `sparkles.tv` + `"Auto"` / `"Sharp"` / `"Balanced"` / `"Data Saver"`). **Tap cycles enum** (NO menu dropdown!).
      3. `collapseButton` (`screen.toolbar.collapse`, fixed hug, `chevron.down`, icon-only). Tap collapses toolbar.
    - **Row 2 (bottomRow, `fillEqually`, 6 icon-only 44×44 pt buttons):**
      1. `keysButton` (`screen.toolbar.keys`, `keyboard`) — toggles `ScreenKeyStripView` **AND** soft keyboard (`syncSoftKeyboardRequest`).
      2. `clipboardButton` (`screen.toolbar.clipboard`, `doc.on.clipboard`) — sends local pasteboard string to remote.
      3. `voiceButton` (`screen.toolbar.voice`, `mic`) — triggers `onVoiceRequested`, chunks transcript `<= 200` UTF-16 units via `sendText`.
      4. `fitButton` (`screen.toolbar.fit`, `arrow.down.right.and.arrow.up.left`) — resets zoom to fit & clears Region HD request; active state when `zoom > 1.01`.
      5. `hostStatusButton` (`screen.toolbar.hostStatus`, `server.rack`) — opens `ScreenHostStatusViewController` sheet.
      6. `disconnectButton` (`screen.toolbar.disconnect`, `xmark.circle`, **`destructive: true`**, `theme.danger`) — clears modifiers, closes session.
  - **AX layout (`category.isAccessibilityCategory`, 4 rows):**
    1. `[modeButton]`
    2. `[qualityButton, collapseButton]`
    3. `[keysButton, clipboardButton, voiceButton]`
    4. `[fitButton, hostStatusButton, disconnectButton]`

#### `ScreenKeyStripView` — Exact Keys & Rows (`Controls/ScreenControlsToolbarView.swift:267-438`, `Controls/ScreenKeyStrip.swift:50-108`)
- **9 keys (each `>= 44×44 pt`):**
  - Standard (2 rows, `fillEqually`): Row 1 = `[Esc, Tab, Ctrl, Alt, Cmd]`; Row 2 = `[←, ↑, ↓, →]`.
  - AX (3 rows, `fillEqually`): Row 1 = `[Esc, Tab, Ctrl]`; Row 2 = `[Alt, Cmd, ←]`; Row 3 = `[↑, ↓, →]`.
- **Sticky modifier visual:** `.once` = `theme.accent` fill + `theme.onAccent` text; `.locked` = same fill + 4×4 pt dot at bottom center.
- **Tap modifier (`Ctrl`, `Alt`, `Cmd`):** `off → once → off`, or `locked → off` (`ScreenKeyStrip.swift:129-141`).
- **Long-press modifier (`0.35s`):** locks modifier (`.locked`, medium haptic) (`ScreenControlsToolbarView.swift:60-63`, `ScreenViewController.swift:1176-1180`).
- **Tap non-modifier (`Esc`, `Tab`, arrows):** consumes `.once` modifiers (keeps `.locked`), emits key chord (press mods → press key → release key → release mods reversed).
- **Hold on arrow keys:** **NO key-repeat gesture exists.**

#### Complete Gesture Table (`Input/ScreenGestureEngine.swift` & `UI/ScreenViewController.swift`)

Constants (`ScreenGestureEngine.swift:107-120`): `slop = 8 pt`, `tapJitter = 4 pt`, `tapMax = 300 ms`, `doubleTapWindow = 300 ms`, `holdTime = 350 ms`, `multiTapMax = 500 ms`, `grabRadius = 28 pt`, `scrollStart = 10 pt`, `scrollStep = 24 pt`, `threeFingerSwipeThreshold = 40 pt`, `regionSettle = 400 ms`.

| Gesture | Trackpad Mode | Direct Touch Mode | Haptic / Side Effect | Source Ref |
| --- | --- | --- | --- | --- |
| 1-finger tap (`< 300 ms`) | Left click at **cursor** (delayed `300 ms` to distinguish double-tap) | Left click immediately at **tapped pixel** | Light haptic | `ScreenGestureEngine.swift:593-613` |
| 1-finger double-tap (`<= 300 ms`) | Double left click at cursor | *(No special double-tap — emits two left clicks)* | Light haptic | `ScreenGestureEngine.swift:603-609` |
| 1-finger hold (`350 ms`) & lift | Right click at cursor | Right click at touch pixel | Medium haptic on hold + on right click | `ScreenGestureEngine.swift:583-591, 697-701` |
| 1-finger hold + move (`> 4 pt`) | Drag (left button down) moving cursor | Drag (left button down) from down pixel to current pixel + edge-follow pan if zoomed | Medium haptic | `ScreenGestureEngine.swift:329-375` |
| 1-finger grab near cursor (`<= 28 pt`) + move | Immediate drag at 1.0x gain (no acceleration) | N/A | Medium haptic after `4 pt` | `ScreenGestureEngine.swift:283-286, 330, 710-721` |
| 1-finger double-tap-and-drag | Immediate drag (left button down) | N/A | Medium haptic after `4 pt` | `ScreenGestureEngine.swift:330-338` |
| 1-finger drag (`> 8 pt`, no hold) | Moves virtual cursor with speed acceleration (`1.0x–3.0x`) + edge-follow pan if zoomed | If `zoom > 1.01`: elastic viewport pan; else moves pointer without clicking | Debounced Region HD (`400 ms`) | `ScreenGestureEngine.swift:340-375, 377-390` |
| 2-finger tap (`< 300 ms`) | Right click at cursor (delayed `300 ms` for 2-finger double-tap) | Immediate right click at centroid pixel | Medium haptic | `ScreenGestureEngine.swift:668-685` |
| 2-finger double-tap | **Toggle zoom** at focal point *(if `!isZoomLocked`)* | N/A | Viewport change + debounced Region HD | `ScreenGestureEngine.swift:674-681` |
| 2-finger pinch (`stretch > max(16, 8% spread)` & `> travel`) | Zoom anchored at centroid (`UIPinchGestureRecognizer` also active with `cancelsTouchesInView = false`) | Same | Viewport change + debounced Region HD | `ScreenGestureEngine.swift:923-956`, `ScreenViewController.swift:1141-1143` |
| 2-finger drag (`travel > 10 pt`) | Scroll wheel steps (`24 pt` / step, gain `1.0x–4.0x`) with exponential momentum decay (`tau = 0.35s`) | Same, after moving cursor to start centroid | Sends `.scroll(dx: -sx, dy: -sy)` | `ScreenGestureEngine.swift:928-969, 987-1017` |
| 3-finger tap (`< 500 ms`, unmoved) | Middle click at cursor | Middle click at cursor | Light haptic | `ScreenGestureEngine.swift:665-666` |
| 3-finger swipe up / down (`|dy| > 40 pt`) | Up: shows key strip + soft keyboard; Down: hides both | Same | Toggles `isKeyStripVisible` | `ScreenGestureEngine.swift:415-418`, `ScreenViewController.swift:1272-1273, 2221-2232` |
| 4-finger tap (`< 500 ms`, unmoved) | Toggle toolbar collapsed/expanded | Same | Calls `controlsController.toggleCollapsed()` | `ScreenGestureEngine.swift:662-663` |
| Hardware keyboard (`UIKey`) | Special keys (`Esc/Tab/Return/Del/arrows/Home/End/PgUp/PgDn/F1–F12`) always map; chars only with `Ctrl`/`Cmd`. Leaves `Cmd+Tab`, `Cmd/Ctrl+Space`, bare modifiers, plain/Shift/Option IME keys to OS. | Same | Active chord tracked until key-up | `ScreenKeyboardBridgeView.swift:72-151`, `ScreenViewController.swift:2270-2315` |
| Soft keyboard caret auto-lift | When keyboard overlaps stage & `CaretWatch` reports caret: zooms to caret height `>= 9 pt` (min `1.5x`), pans caret `>= 24 pt` above keyboard/toolbar, translates `videoView` & `touchSurfaceView` if edge-clamped; restores viewport on hide. | Same | Animated with keyboard duration | `ScreenViewController.swift:2376-2485` |

### 3.2 `ScreenHostStatusViewController` (`Controls/ScreenHostStatusViewController.swift`)

- **Presentation:** `UINavigationController` sheet, `detents: [.medium(), .large()]`, `prefersGrabberVisible = true` (`ScreenViewController.swift:1046-1051`). Right bar button: system `.done` (`screenHost.done`).
- **Layout:** `.insetGrouped` table (`screenHost.table`), **2 sections**:
  - **Section 0 (`hostName` header):**
    1. `Hook App` status value row (`screenHost.status`, colored by state: ready=`success`, update/grants/off=`warning`, noHook/tooOld=`danger`).
    2. `Permissions` value row (`screenHost.permissions`, only when `screenStatus.running`).
    3. `Connection` value row (`screenHost.transport`, only when connected, neutral secondary color).
    4. `UDP Acceleration` switch row (`screenHost.udpMode`, `ShinSwitch` accessory, only when connected & wired).
    5. Optional `progress` row (`screenHost.progress`).
    6. Optional `outcome` row (`screenHost.outcome`).
    - Footer: platform-specific status explanation + permission grant location + headless guidance if `desktop == "none"`.
  - **Section 1 (untitled actions):**
    - Conditional primary action (`screenHost.primaryAction`, 600 weight): `Install Hook App` / `Update Hook App` / `Update Hook first`.
    - Conditional setup action (`screenHost.setupAction`, 600 weight): `Install Hook and App` / `Turn on` / `Show permission prompt`.
    - `Check again` (`screenHost.checkAgain`).
- **Interactions:** Tap rows only; no swipe actions, no context menu, no `UIMenu`.

---

## 4. SettingsUI (`native-ios/Packages/SettingsUI/Sources/`)

### 4.1 `SettingsRootViewController` (`General/SettingsViewControllers.swift`, `General/SettingsChrome.swift`)

#### Visual Layout Skeleton & Chrome
- **Background:** `surfaceRaised` (App Light) / `canvas` (Dark). Readable width `640 pt` centered (`SettingsViewControllers.swift:92`).
- **Title:** Large Title `"Settings"` (`prefersLargeTitles = true`). All pushed subpages use `.never` (inline title).
- **Responsive split (`SettingsViewControllers.swift:329-350`):**
  - Regular width (`view.bounds.width >= 700 && !(AX && view.bounds.width < 1000)`): persistent left `SettingsSidebarView` (`300 pt`, or `420 pt` at AX; 0.5 pt right hairline; `Categories` footnote header + 5 category rows with 28×28 monochrome rounded badges) + right single-section `.insetGrouped` table for selected category.
  - Compact width: single `.insetGrouped` table grouped by `SettingsCategory` in exact order below.
- **Exact Sections & Row Order (Compact):**
  1. **General** (`.general`, `gearshape`):
     - `Appearance` (`circle.lefthalf.filled`, trailing value `System`/`Dark`/`Light`, chevron)
     - `Language` (`globe`, conditional on `language != nil`, trailing endonym, chevron)
     - `Home layout` (`rectangle.grid.2x2`, conditional on `homeLayout != nil`, trailing `Cards`/`List`, chevron)
     - `Terminal` (`terminal`, trailing summary, chevron)
     - `Keepalive` (`bolt.horizontal`, conditional on `backgroundKeepAlive != nil`, trailing scope shortSummary, chevron)
     - `Voice input` (`waveform`, conditional on `onVoice != nil`, chevron)
  2. **Notifications** (`.notifications`, `bell`):
     - `Notifications` (`bell`, chevron)
  3. **Security** (`.security`, `lock.shield`):
     - `Security` (`lock.shield`, conditional on `onSecurity != nil`, chevron)
     - `SSH Keys` (`key`, conditional on `onDeviceKeys != nil`, chevron)
  4. **Support** (`.support`, `questionmark.circle`):
     - `Help` (`questionmark.circle`, conditional on `onHelp != nil`, chevron)
     - **Footer (last section on phone, or `.support`/`.general` on split):** version & build string (`"Version {ver} ({build})"`).
- **Note:** At AX sizes on compact width, row 28×28 badges hide to yield full width to hyphenated wrapping titles (`SettingsViewControllers.swift:412-422`).
- **Interactions:** Tap row pushes subpage or fires app callback. **Zero inline buttons, zero swipe actions, zero context menus, zero `UIMenu`.**

### 4.2 General Subpages (`General/` & `Background/`)

| Screen | Layout / Sections / Rows (Exact Order) | Footer | Interactions | Source Ref |
| --- | --- | --- | --- | --- |
| `AppearanceViewController` | 1 section, 3 radio rows: `System`, `Dark`, `Light` (checkmark on current) | None | Tap selects immediately & refreshes open Settings stack theme | `SettingsViewControllers.swift:603-649`, `AppearanceModel.swift:36` |
| `LanguageSettingsViewController` | 1 section: `Follow System` (endonym subtitle) + explicit language rows (endonym primary, exonym subtitle if different; checkmark) | `languageFooter` | Tap selects, haptic, live-relabels open Settings stack | `LanguageSettingsViewController.swift:11-98` |
| `HomeLayoutViewController` | 1 section: `HomeLayout.allCases` radio rows (`Cards`, `List`; checkmark) | `homeLayoutFooter` | Tap selects immediately | `SettingsViewControllers.swift:653-699` |
| `BackgroundKeepAliveViewController` | **3 sections:**<br>1. `Scope`: `BackgroundKeepAliveScope.allCases` radio rows (subtitle + checkmark)<br>2. `Output`: `BackgroundTerminalStrategy.allCases` radio rows (subtitle + checkmark)<br>3. `Options`: `Expiry warning` switch row + `Reconnect on return` switch row | Section 1 (`Scope`): `keepaliveFooter` (explains iOS background window) | Tap radio selects; toggle switches persist immediately | `BackgroundKeepAliveViewController.swift:14-164` |
| `LicencesViewController` | 1 section: 1 row per `LicenceEntry` (name + subtitle + chevron) | None | Tap pushes `LicenceDetailViewController` | `SettingsViewControllers.swift:704-742` |
| `LicenceDetailViewController` | Full-page non-editable selectable `UITextView` (`monoMeta`, max 640 pt wide) | None | Select / copy text | `SettingsViewControllers.swift:746-804` |
| `SettingsPlaceholderViewController` | Centered message label | None | None | `SettingsViewControllers.swift:169-212` |

### 4.3 Terminal Subpages (`Terminal/`)

| Screen | Layout / Sections / Rows (Exact Order) | Footer | Interactions | Source Ref |
| --- | --- | --- | --- | --- |
| `TerminalSettingsViewController` | **Up to 4 sections:**<br>1. `Text`: `Font` (value + chevron), `Colors` (value + chevron), `Size` (label + value + inline 44×44 `−`/`+` `TerminalFontSizeStepper`), `Preview` (3-line live `TerminalPreviewView`)<br>2. `Cursor`: `TerminalCursorStyle.allCases` radio checkmarks + `Blink` (`ShinSwitch`)<br>3. *(optional)* untitled: `Key Bar` (chevron)<br>4. *(optional)* `Performance`: `Frame rate` (value + chevron) | None | Push Font/Palette/FrameRate pickers, invoke `onCustomizeKeyBar`, step font size, select cursor style, toggle blink | `TerminalSettingsViewControllers.swift:180-467` |
| `TerminalFontPickerViewController` | 1 section: bundled fonts, each rendered in its own typeface with sample subtitle + checkmark | None | Tap selects immediately | `TerminalSettingsViewControllers.swift:472-538` |
| `TerminalPalettePickerViewController` | 1 section: `Automatic` + palettes; each row = `TerminalPaletteSwatchView` (bg + 6 ANSI dots) + name + checkmark | `colorsFooter` | Tap applies immediately to open terminals | `TerminalPalettePickerViewController.swift:12-66` |
| `TerminalFrameRatePickerViewController` | 1 section: `TerminalFrameRateSetting.allCases` (`Auto`/`60`/`120`/`30`) with detail subtitle + checkmark | `frameRateFooter` | Tap selects immediately | `TerminalFrameRatePickerViewController.swift:10-63` |

### 4.4 Notifications Subpages (`Notifications/`)

- **`NotificationsViewController` (`NotificationsViewController.swift:14-534`):**
  - **Sections (up to 5):**
    1. *(untitled device section)*: conditional rows — `Open Settings` (`permissionDenied`), OR `[invite secure text field (conditional), Enable notifications, device message (when non-empty)]`, OR `[background setup notice, device message]`. Footer: alerts summary / denied message.
    2. `Computers`: empty caption row OR 1 row per host (name + status headline + chevron → pushes `NotificationHostViewController`).
    3. `Notifications` (options): `Notification preview` (value + chevron → pushes `NotificationPreviewPickerViewController`) + `Live Activity lines` (`ShinSwitch`) + conditional `olderHook` warning caption. Footer: `liveActivityLinesCaption`.
    4. `Troubleshooting` *(only when `allowed && configured`)*: `Re-register device` action row.
    5. `Device settings` *(only when `canDisableDevice`)*: destructive red `Disable & remove all` row → `.alert` (`Cancel` / `Disable` `.destructive`).
  - No swipe actions, no context menu.
- **`NotificationHostViewController` (`NotificationHostViewController.swift:12-449`):**
  - **Sections (up to 2):**
    1. *(status section)*: `Status` value row, conditional `backgroundNotice`, `progressDetail`, `View progress`, `Set up` / `Retry setup` (`.alert` consent before install), `Check status`, `Other pairings` (count + chevron), `Generate code`, `Copy code` (trailing `doc.on.doc` → `"Copied"`). Footer: failure detail if `.failed`.
    2. *(destructive, only when `allowed && configured`)*: `Turn off for this computer` → `.alert` (`Cancel` / `Turn off` `.destructive`), pops back on confirm.
- **`NotificationPreviewPickerViewController` (`NotificationPreviewPickerViewController.swift:10-63`):**
  - 1 section: `NotificationPreviewLevel.allCases` (`Full`/`Title`/`None`, title + detail + checkmark). Footer: `previewFooter`.

### 4.5 Security & Pairing Subpages (`Security/`)

| Screen | Layout / Sections / Rows (Exact Order) | Footer | Interactions / Alerts / Swipes | Source Ref |
| --- | --- | --- | --- | --- |
| `SecurityViewController` | **Up to 3 sections:**<br>1. `Security`: `Require Face ID` (`ShinSwitch` + subtitle); when enabled: `Ask again` (value + chevron) + conditional `Stay unlocked in background` (value + chevron) or `Keep unlocked for` (value + chevron)<br>2. `Trusted computers` *(if wired)*: `Known hosts` (chevron)<br>3. `Privacy` *(if wired)*: `Workspace previews` (chevron) | Section 1: `model.footerText` | Tap pushes policy/choice/preview subpages or calls `onKnownHosts` | `SecurityViewControllers.swift:203-453` |
| `BiometricPolicyViewController` | 1 section: `BiometricKeyPolicy.allCases` (title + detail + checkmark) | `policyFooter` | Tap sets policy (may trigger Face ID) & pops on success | `SecurityViewControllers.swift:459-532` |
| `SecurityChoiceViewController` | 1 section: checkmarked choice rows | None | Tap selects & pops | `SecurityViewControllers.swift:536-600` |
| `PreviewPreferenceViewController` | Nav bar: Left `Cancel` (`.plain`), Right `Save` (`.done`). 1 row: `Workspace previews` (`ShinSwitch` + subtitle) | None | Cancel discards draft & pops; Save commits & pops | `SecurityViewControllers.swift:604-670` |
| `HookHostViewController` | **2 sections:**<br>1. `Hook`: `Status` value row, optional `progress`, `Continue` OR action (`Install`/`Update`/`Check Hook`)<br>2. *(untitled computer)*: `Task notifications` (chevron), `SSH login / cleanup` (subtitle + chevron) | Section 1: caption / `notReadyAfterInstall` / error / local-network guidance | `Install`/`Update` shows `.alert` (`Cancel` / `Install`). No swipe/context menu. | `HookHostViewController.swift:15-272` |
| `PairedDevicesViewController` | Nav bar: Right `Edit`/`Done` toggle (when `sheet != nil`). 1 section: paired device rows (title + subtitle) OR empty text row | `"Swipe a pairing to remove it."` | **Trailing swipe:** `Remove` (`.destructive`, **`performsFirstActionWithFullSwipe = false`**). Also standard table Edit-mode `.delete`. Both present `.alert` (`Cancel` / `Remove` `.destructive`). Leaving with Back calls `sheet.keepAll()`. | `PairedDevicesViewController.swift:15-161` |
| `PhoneSettingsViewController` | Read-only 1 section: Row 0 `Notifications` permission value (tap opens system settings); remaining rows = hosts (chevron) or empty caption | None | Tap only | `PairedDevicesViewController.swift:167-237` |

### 4.6 Voice Subpage (`Voice/`)

- **`VoiceSettingsViewController` (`Voice/VoiceSettingsViewController.swift`):**
  - Nav bar: `shinNeverMinimizeBar()`, Right `Save` (`style: .done` when `model.dirty`, disabled otherwise). Also auto-saves on `viewWillDisappear`.
  - **6 sections:**
    1. Intro caption (+ save error in red if failed).
    2. `Speech engine`: `ShinPillSegment` flow grid (`VoiceEngine.allCases`), conditional fields (`OpenAI base/model/key`, `Bailian model/key`, `Soniox model/key`). Secret key fields have an inline `44×44 pt` `eye`/`eye.slash` reveal toggle! Footer: engine description.
    3. `Language`: `ShinValueRow` (tap opens **`UIAlertController(.actionSheet)`** with popover anchored to row). Footer: auto language note.
    4. `Post-processing`: `Enable post-processing` (`ShinSwitch`); when on: endpoint caption + `base/model/key` fields + inline `"Default style"` title + `ShinPillSegment` flow grid + style caption + custom style rows (tap opens edit `.alert`) + `Add style` text action (max 12 styles; tap opens `.alert` with Name + Prompt fields, Cancel, Save/Add, and Delete `.destructive` when editing existing).
    5. `Preview`: `Skip preview` (`ShinSwitch`). Footer: insert caption.
    6. `Privacy`: footer caption only.

### 4.7 **Host Monitor** (`Support/HostMonitorViewController.swift`, `HostMonitorCardsView.swift`, `HostMonitorSparklineView.swift`)

#### Visual Layout Skeleton & Chrome
- **Background:** `surfaceRaised` (App Light) / `canvas` (Dark). Readable width `640 pt` centered inside vertical `UIScrollView` (`hostMonitor.scroll`).
- **Nav Bar:**
  - Title: `poller.target.name` (inline `.never`).
  - Left: custom `liveLabel` (`hostMonitor.live`): `"● Live"` (`theme.success`), `"● Waiting"` (`textSecondary`), `"● Paused"` (`theme.warning`), or `"● Stopped"` (`textSecondary`).
  - Right (only when modal root): system `.done` (`hostMonitor.done`), `shinNeverMinimizeBar()`.
- **Vertical Content Stack (`HostMonitorViewController.swift:355-397`):**
  1. **Identity Card (`hostMonitor.identity`, `UIControl` — tappable!):**
     - Top row: 8×8 pt status dot (hidden at AX) + `statusLabel` (`"Online · {uptime}"` / `"Connecting…"` / `"Paused"` / error / `"Copied"`).
     - Bottom line: `addressLabel` (`monoMeta`: `"{address} · {platform} · {cores}"`).
  2. **Conditional Resume Button (`hostMonitor.resume`):** plain button, visible ONLY when paused due to idle timeout (`200` ticks ≈ 10 min without touch).
  3. **2×2 Bento Card Grid (`HostMonitorCardsView`, collapses to **1 column at AX1+**):**
     - **Row 1:**
       - `CPU` (`hostMonitor.cpu`): header (`CPU` + right-aligned tabular `%` value) + optional severity word (`High` >= 75% warning / `Critical` >= 90% danger) + **30-pt `HostMonitorSparklineView`** (60 samples ≈ 3 min, `1.5pt` stroke + 10% area fill, Reduce Motion disables implicit animations) + load average `monoMeta` detail.
       - `Memory` (`hostMonitor.memory`): header (`Memory` + tabular `%`) + optional severity word (`High`/`Critical`) + **6-pt `HostMonitorBarView`** + `"{used} / {total} · Swap …"` `monoMeta` detail.
     - **Row 2:**
       - `Network` (`hostMonitor.network`): header (`Network` + interface name `footnote`) + `monoMeta` `"↓ {rxRate}\n↑ {txRate}"` (no graphic).
       - `Disk` (`hostMonitor.disk`): header (`Disk {mount}` + tabular `%`) + optional severity word (`High` >= 85% / `Full` >= 95%) + **6-pt `HostMonitorBarView`** + primary disk used/total/avail + any extra physical mounts.
  4. **Top Processes Header (`processHeader`, stacks vertically at AX):**
     - Leading: `"Top Processes"` section label (`.header` trait).
     - Trailing: `UISegmentedControl` (`hostMonitor.processSort`, height `>= 44 pt`): Segment 0 = `"CPU"`, Segment 1 = `"Memory"`.
  5. **Top Processes Card (`processCard`, `theme.raised` 16pt continuous card):**
     - Empty message (`hostMonitor.process.empty`) OR 1 `HostMonitorProcessRow` per process separated by 0.5pt hairlines:
       - Top line: `command` (`headline`) + right-aligned tabular `%CPU` + resident memory (`callout` monospaced digits; stacks vertically at AX).
       - Bottom line: `PID · user` (`monoMeta`, `textTertiary`).
     - **Final row in card:** `terminal` icon + `"Open top in Terminal"` (`hostMonitor.openTop`) + trailing `chevron.right`.
  6. **Footer Section (`footerTitle` + `footerCard`):**
     - Conditional Live Activity rows (if `liveModel.isVisible`): other-host message + Switch action OR status message + error + `Show Live Activity automatically` (`ShinSwitch`, `hostMonitor.live.auto`) + toggle action row.
     - `Connection details` (`hostMonitor.connectionDetails`, trailing `chevron.right`).
     - `Hook setup` (`hostMonitor.hookSetup`, trailing `chevron.right`).

#### Complete Interaction Table (`HostMonitorViewController`)

| Trigger | Action | Inline Buttons / Menu / Swipe | Source Ref |
| --- | --- | --- | --- |
| Tap Identity card (`hostMonitor.identity`) | Copies `poller.target.address`, shows `"Copied"` in `statusLabel`, VoiceOver announcement | Whole card is a `UIControl` | `HostMonitorViewController.swift:83, 211-216` |
| Tap `Resume` button | `poller.resume()` (restarts polling with `allowAuthorization: true`) | Shown only when `.paused(.idleTimeout)` | `HostMonitorViewController.swift:84, 187-191`, `HostMonitorCardsView.swift:318-326` |
| Tap `CPU \| Memory` segmented control | Re-sorts Top Processes & resets idle counter | — | `HostMonitorViewController.swift:85-93` |
| Tap / touch anywhere in view | Passive `UITapGestureRecognizer(cancelsTouchesInView: false)` resets idle timeout | — | `HostMonitorViewController.swift:103-108` |
| Tap Top Process row | **None (read-only)** | **Zero inline buttons, zero swipe actions, zero context menu** | `HostMonitorViewController.swift:525-590` |
| Tap `Open top in Terminal` | `onOpenTopInTerminal?()` | Trailing chevron | `HostMonitorViewController.swift:241-243` |
| Tap Live Activity switch / row | `live.setAuto(on)` / `live.change()` | Inline `ShinSwitch` on auto row | `HostMonitorViewController.swift:252-315` |
| Tap `Connection details` | `onConnectionDetails?()` | Trailing chevron | `HostMonitorViewController.swift:278-280` |
| Tap `Hook setup` | `onHookSetup?()` | Trailing chevron | `HostMonitorViewController.swift:281-283` |
| Tap `Done` (modal root) | `onClose?()` / `dismiss(animated: true)` | Bar button | `HostMonitorViewController.swift:141-155` |

### 4.8 `ServerInfoViewController` & `SupportDiagnosticsViewController` (`Support/`)

- **`ServerInfoViewController` (`Support/ServerInfoViewController.swift`):**
  - `.insetGrouped` with `UIRefreshControl` (`serverInfo.refresh`). Optional Done button when modal root.
  - **Up to 3 sections:**
    1. Status (untitled): server name + status color text, `Address` (copyable, `doc.on.doc` → `"Copied"`), optional loading spinner row, optional error + `Try again` row (`arrow.clockwise`).
    2. `Host`: `Host` (copyable), `OS`, `Uptime`, `CPU load`, `Memory`, `Disk`, optional `Working dir` (copyable).
    3. `Live Activity` *(if `liveModel.isVisible`)*: message/error + `Show automatically` (`ShinSwitch`) + toggle/switch action row.
  - **No swipe actions, no context menu.**
- **`SupportDiagnosticsViewController` (`Support/SupportDiagnosticsViewController.swift`):**
  - `.insetGrouped`, optional Done button when modal root.
  - **2 sections:**
    1. `Summary`: scrollable non-editable selectable `UITextView` (`monoMeta`, 8 lines / 5 AX) + `Copy summary` (`doc.on.doc` → `"Copied"`) + destructive `Clear summary` (`trash` → `"Cleared"`). Footer: `summaryNote`.
    2. `Tap trace`: embedded `UISegmentedControl` (`support.window`, `showsLargeContentViewer = true`) + `traceCount` text row + `Copy trace` (`doc.on.doc`, disabled when empty) + `Export trace` (`square.and.arrow.up`, disabled when empty/busy, presents `UIActivityViewController` as `.popover` on regular width). Footer: `traceNote`.
  - **No swipe actions, no context menu.**
- **`HelpAndPrivacyViewController` (`Support/AppInfo.swift`):**
  - `.insetGrouped` with 3 sections: Brand/version card (footer: `privacyNote`), External links (`Privacy policy`, `Support`, `Source Code` → `https://github.com/potafree/shinphony`, plus fallback copy row if browser open fails), and Tools (`Support diagnostics`, `Open-source licenses`).

---

## 5. NotifyUI (`native-ios/Packages/NotifyUI/Sources/`)

### 5.1 `NotificationPermissionPromptViewController` (`NotificationPermissionPromptViewController.swift`)

- **Presentation:** Intended for a form sheet; centered readable width `640 pt` scroll stack (`NotifyStyle.scrollStack`, `NotifyStyle.swift:154-174`).
- **Layout:** Single `theme.raised` card (`cornerRadius: cardContinuous`, `0.5pt cardBorder`), vertically stacked and centered:
  1. `bell.badge` SF Symbol (40 pt, `theme.textSecondary`, `notify-permission.symbol`).
  2. Title (`title2`, `notify-permission.title`).
  3. Body (`body`, `theme.textSecondary`, `notify-permission.body`).
  4. Full-width prominent `ShinGlassButton`: `Allow notifications` (`notify-permission.allow`).
  5. Full-width quiet secondary `ShinGlassButton`: `Not now` (`notify-permission.later`).
- **Interactions:** Tap Allow (`onAllow`) or Not now (`onLater`). No menus, swipes, or context menus.

### 5.2 `QuestionPanelViewController` (`QuestionPanelViewController.swift`, `Question.swift`)

- **Presentation:** Native compose-style `.insetGrouped` sheet (`shinNeverMinimizeBar()`).
- **Top bar:**
  - Left: `Cancel` (`.plain`, calls `onCancel` or `dismiss(animated: true)`).
  - Title: `"Question"` (inline `.never`).
  - Right: `Send` (`sendItem`, `.done` when `panelAnswerable && !trimmedAnswerText.isEmpty`, else `.plain` disabled at 42% alpha).
- **Table (`question.table`, single-line `theme.hairline` separators, adjusts `contentInset.bottom` for keyboard, lines `147-187`):**
  - **Sections (dynamic order):**
    1. `.question`: Row 0 = `question.text` (`.headline`); optional Row 1 = `contextText` (`.subheadline`, `theme.textSecondary`).
    2. `.status` *(shown when `.connecting` / `.unlock` / `.reconnect`)*: Row 0 = status message; optional Row 1 (if `onConnect != nil` and `.unlock`/`.reconnect`) = tinted `Unlock` / `Reconnect` action row (`question.connect-cell`).
    3. `.body` *(multi-question payloads only — `"N questions"`)*: read-only `question.body` text. No quick options or free-text input.
       - **OR** `.options` *(when `!question.multiple && !question.options.isEmpty`, up to 9 options)*: `"1. label"` rows (`question.option.{i}`). When `panelAnswerable`: 600 weight `theme.accent` + trailing **`arrow.up.circle`** (`question.option.arrow`, capped at `XXXLarge` at AX sizes) — **tapping sends that option immediately** (single-fire `didSend = true`). When `.elsewhere`: plain text. When unavailable: disabled secondary text.
    4. `.answer` *(when `onPane && !question.multiple`)*: Section header `"Your answer"` / `"Your own answer"`. Single row containing persistent growing `ShinContextTextView(inputContext: .agentPrompt)` (`question.text.input`, autocorrect/smart quotes/dashes `.no`, min height `>= 44 pt`) with placeholder `"Type an answer"`.
  - **Footer (last section):** `"Answer typed into {target}"` when answerable, or `"Answer in terminal"` when `.elsewhere`.
- **Interactions:**
  - Tap option row → `onSend(eventId, .option(index))` (once).
  - Tap `Send` bar button → `onSend(eventId, .text(trimmed))` (once).
  - Tap `Unlock` / `Reconnect` row → `onConnect?()`.
  - Tap `Cancel` → `onCancel?()` or dismiss (sends nothing).
  - **No swipe actions, no context menus, no `UIMenu`, no inline buttons other than the trailing `arrow.up.circle` indicator on answerable option rows.**

### 5.3 Non-UI Support (`Foreground.swift`, `TapHandling.swift`)
- `ForegroundPresentationDelegate` (`UNUserNotificationCenterDelegate`): suppresses foreground banner when `decideForegroundPresentation` proves the push matches the viewed session (`sessionKey` → `routeEvent` → `paneKey`); otherwise shows `[.banner]`. Forwards taps via `PushTap.parse` to `onTap`.
- `NotificationTapCoordinator`: resolves plaintext / sealed `RouteEnvelope` / NSE `contextJSON`, calls `onDestination(destination)` once, and invokes `onQuestion?(question, destination)` only when `tapLandsOnAgentPane(destination)` is true.

---

# Shinphony Cross-Platform Adaptive Interaction Addendum (Sections 11 & 12)

> Ready to append to `docs/maps/INTERACTION_MAP.md` (upgrading `docs/android/INTERACTION_MAP.md`).
> Grounded strictly in verified source audits of `native-ios/` and `native-android/` (no guessed values).
> Where the cross-platform target contract extends beyond current iOS source (e.g., `Ctrl/Meta+T`, `Ctrl/Meta+,`, `Ctrl/Meta+F` in Terminal, Tabletop split for Remote Screen, direct subpage master-detail in Settings), the row explicitly marks **Target Contract** vs **iOS Verified Baseline**.

---

## Section 11: Tablet & Large-Screen Interaction Contract (`>= 600dp` Medium / `>= 840dp` Expanded)

### 11.1 Breakpoints, Containers & Width Tokens

| Window Width Class | Android Breakpoint | iOS Verified Equivalent | Container Rule |
|---|---|---|---|
| **Compact** | `< 600dp` | `horizontalSizeClass == .compact` (slab phones, `shortEdge <= 440pt`, folded Duo, iPad Slide Over) | Single-column navigation stack; bottom-aligned in-window sheets |
| **Medium** | `600–839dp` | `ShellLayout.container(for:screenSize:)` promotes foldable phones at `shortEdge >= 600, longEdge >= 700` (e.g. Duo `951×669pt`); domain split panes activate at `>= 700pt` (`FileBrowserViewController`, `GitWorkspaceViewController`, `SettingsRootViewController`) | 2-pane where list+detail fits (`Home >= 600dp`, `Files/Git >= 700dp`), centered readable forms (`maxWidth = 640dp`) for Settings/ServerEditor/Onboarding |
| **Expanded** | `>= 840dp` | iPad Regular SplitView (`UISplitViewController(style: .doubleColumn)`, `.tile`, `.oneBesideSecondary`, `presentsWithGesture = false`) | Persistent master-detail 2-pane across Home, Files, Git, Settings; centered modal cards & anchored popovers; multi-column Bento/Dashboard grids |

**Shared width & spacing tokens (code-verified):**
- **Readable form / document max width:** `640dp` (iOS `ShinLayout.readableWidth = 640` in `ShinTypography.swift:171`; Android `SettingsReadableMaxWidth = 640.dp` in `SettingsChrome.kt:52`; target cap `<= 680dp` for centered inset-grouped forms: Settings, ServerEditor, Onboarding, DirectoryPicker, Markdown reader, License detail, KeyImport).
- **Horizontal outer margin:** `16dp` below `600dp`, `20dp` at `>= 600dp` (iOS `HomeListViewController.sideMargin(width:)`).
- **Sidebar / master column widths:**
  - Home Computers sidebar: `300–320dp` (current Android `HomeWideTwoPaneLayout` uses `300.dp`, `HomeScreen.kt:413`; iOS uses `UISplitViewController.automaticDimension` unless constrained by Book hinge).
  - Files Directory Browser pane: `320–360dp` (target fixed/clamped range; iOS uses `0.40 × safe.width` at `>= 700pt`, inline metadata column at `>= 975pt`).
  - Git Changes / History pane: `320–360dp` (iOS uses `clamp(usableWidth * 0.34, 300, 420)`, or `0.46` at AX Dynamic Type).
  - Settings Root pane (`>= 840dp`): `320dp` (iOS `SettingsRootViewController` uses `300pt`, or `420pt` at AX Dynamic Type).
- **Modal / floating panel max widths:**
  - Centered modal cards (confirmations, TOFU, Delete Computer, Connection Failure, Rename, Create File/Folder, Pairing SAS): `maxWidth = 560dp` (target ceiling; iOS specifics: `PairingFlowViewController.formSheetSize = 540×640`, `AppHostMonitor.formSheetSize = 520×680`, `SessionSwitcherViewController.panelWidth = 480×640`, `FileBrowserCreate = 440×280`, `FileBrowserRename = 440×300`, `ShinAdaptivePanelLayout` default `maxWidth = 440`, `maxHeight = min(680, areaHeight * 0.85)`).
  - Terminal/Screen floating controls & capsules: `controlsStack maxWidth = 420dp` standard / `560dp` wide tablet (Android `ScreenViewerOverlay.kt:415`, `460dp` in Tabletop at `:246`; iOS `ScreenViewController.swift:1463`), HUD/banner capsules `maxWidth = 360dp` (`ShinCapsuleSurface.maxWidth`), desktop-locked/error/setup cards `340–360dp`.

**AX / large-font safety valve (iOS-verified):**
- If font scale is accessibility-large (`AX1+` on iOS / `fontScale >= 1.5f` on Android) AND container width `< 1000dp`, collapse Files/Git/Settings splits back to a single centered readable column to prevent cramped panes (matches `FileBrowserViewController.swift:129` and `SettingsViewControllers.swift:331`).

**`ToolSwitchStyle` width thresholds (iOS-verified, `TerminalTool.swift:34-56`):**
- Below `430dp` (`490dp` with leading helpers pill): collapse tool switcher to single current-tool menu icon.
- `>= 490dp` and `< 680dp` with leading accessory (or compact width non-AX): icons only.
- `>= 680dp` regular non-AX: icons + labels.

---

### 11.2 Domain-by-Domain Large-Screen Layout & Interaction Rules

#### Home (`HomeScreen.kt` / `HomeListViewController.swift`)
- **Persistent 2-pane (`>= 600dp` Medium & Expanded):**
  - Left pane: Computers + Pinned sidebar (`300–320dp`, `palette.sidebar` background, `0.5dp` trailing hairline). Owns the `[Settings | +]` header pill and search bar (`HomeListViewController.linkSearch`).
  - Right pane: Dashboard (`palette.groupedBackground`, no duplicate large title or duplicate search field, matching iOS `isDetailBesideSidebar`).
- **Dashboard grid density:**
  - `Needs You`: 2-column grid (`>= 600dp`).
  - `Continue Working`: 2-column grid on Medium `600–839dp`; scale by `196dp`-min card / `208dp` stride clamped `1…5` cols on Expanded `>= 840dp` (iOS `homeDashboardColumns`: `3×2 = 6` portrait split, `4×3 = 12` landscape split, `5×3 = 15` landscape full; AX `320dp`-min / `332dp` stride clamped `1…3` cols × 2 rows).
- **Filtering:** Selecting a computer in the sidebar filters the right dashboard (`selectedComputerId`).
- **Current Android status:** **Implemented** (Wave 9A/9W) — `HomeWideTwoPaneLayout` (`HomeScreen.kt:150-160,413`) activates at `maxWidth >= 600.dp` with a `300.dp` sidebar (or `bookHingeLeftDp` in Book posture), passes `expanded = widthClass == ShinWindowWidthClass.EXPANDED` (`HomeScreen.kt:153`) to `DashboardCardGrid` (`HomeScreen.kt:566,651`, `shinDashboardColumns` `1…5` cols / `1…3` at `fontScale >= 1.5f` via `ShinAdaptive.kt:64-68`), and wires pointer hover and secondary-click context menus (`HomeScreen.kt:1180-1181`).

#### Onboarding & Server Editor (`OnboardingScreen.kt` / `ServerFormScreen.kt`)
- **Width cap:** Both forms MUST center horizontally inside `widthIn(max = 640.dp)` (never stretch text fields across `1180dp` tablet width). Matches iOS `ServerDesignSupport.swift:590` (`ShinLayout.readableWidth = 640`).
- **Modals / overlays:** `PairingVerificationSheet` / `StatusBannerOverlay` / `DeleteComputerOverlay` / `ConnectionFailureOverlay` render as centered modal cards (`maxWidth = 560dp`, `20dp` rounded corners, `0.5dp` hairline border) on `>= 600dp`.
- **Current Android status:** **Implemented** (Wave 9A/9W) — `ServerFormScreen.kt:118-120` centers inside `widthIn(max = ShinReadableWidth)` (`640.dp`, `ShinAdaptive.kt:61`), `OnboardingScreen.kt:67-72` wraps content in `ShinBookPane` with `ShinReadableWidth`, and `StatusBannerOverlay` (`OnboardingScreen.kt:156-171`) renders via `ShinAdaptiveModalCard` (`560.dp`, `ShinAdaptive.kt:62,94-95,126`) alongside Book-aware `PairingVerificationSheet` (`520.dp`), `DeleteComputerOverlay` (`420.dp`), `ConnectionFailureOverlay`, `TofuHostKeyOverlay`, `NotificationPermissionPromptOverlay`, and `QuestionPanelOverlay`.

#### Terminal (`TerminalWorkspaceOverlay.kt` / `TerminalKeyBar.kt` / `TerminalPageViewController.swift`)
- **Layout:** Optional sidebar / quick-switcher overlay (`480dp` wide centered panel on `>= 600dp` matching `SessionSwitcherViewController.panelWidth = 480`). Live Ghostty surface remains full-bleed inside the active content pane.
- **Hardware-keyboard-aware `TerminalKeyBar`:**
  - Wide screens center key groups inside the scrollable strip when `contentWidth < availableWidth` (iOS `TerminalKeyBarView.centresKeys = !compact`, line 160).
  - **Target Contract (Android):** Detect attached physical keyboard via `Configuration.keyboard == KEYBOARD_QWERTY` / `hardKeyboardHidden == HARDKEYBOARDHIDDEN_NO` (delivered event-driven via `configChanges="keyboard|keyboardHidden"`, zero polling). When physical keyboard is attached and posture is NOT `TABLETOP`, auto-compact KeyBar to a toggleable minimal slim rail (preserving `Switcher`, `Voice`, `Attach`, and an explicit expand/collapse chip so touch-only actions remain 1 tap away).
- **Exact iOS `UIKeyCommand` → Android `onPreviewKeyEvent` Shortcut Parity Table:**

| Shortcut (iOS `UIKeyCommand`) | Android Binding (`onPreviewKeyEvent`) | Action | iOS Source Status |
|---|---|---|---|
| `⌘K` | `Ctrl/Meta + K` | Open Quick Switcher / Sessions list | **Verified:** `AppWindow.swift:10`, `TerminalCommand.swift:26` |
| `⌘[` | `Ctrl/Meta + [` | Switch to previous session | **Verified:** `AppWindow.swift:12`, `TerminalCommand.swift:27` |
| `⌘N` | `Ctrl/Meta + N` | New session / New shell | **Verified:** `HomeListViewController.swift:692`, `TerminalCommand.swift:28` |
| `⌘T` | `Ctrl/Meta + T` | New shell tab (alias alongside `⌘N`) | **Target Contract** (not bound in iOS `TerminalCommand.swift`) |
| `⌘1…⌘5` | `Ctrl/Meta + 1…5` | Switch workspace tool (iOS: tools 1–5; Android target: switch session 1–9 when not in Helpers) | **Verified (tool 1–5):** `TerminalCommand.swift:29` |
| `⌘1…⌘9` | `Ctrl/Meta + 1…9` | Switch open session 1–9 (in Helpers viewer: select helper chip 1–9) | **Verified (Helpers):** `HerdrHelpersViewController.swift:811`; **Target (Sessions)** |
| `⌘W` | `Ctrl/Meta + W` | Close active tab / close Helpers viewer | **Verified:** `TerminalCommand.swift:30`, `HerdrHelpersViewController.swift:808` |
| `⌘,` | `Ctrl/Meta + ,` | Open Settings | **Target Contract** (not bound in iOS) |
| `⌘F` | `Ctrl/Meta + F` | Find / focus search (Home sidebar or Terminal buffer) | **Verified (Home):** `HomeListViewController.swift:693`; **Target (Terminal)** |
| `⌘+` / `⌘-` / `⌘0` | `Ctrl/Meta + =/+` / `-` / `0` | Terminal font zoom in / out / reset | **Target Contract** (not bound in iOS) |
| `⌘C` | `Ctrl/Meta + C` (only when selection non-empty; else pass `^C` SIGINT to PTY!) | Copy selected text | **Verified:** `TerminalCommand.swift:31` |
| `⌘V` | `Ctrl/Meta + Shift + V` (and `Meta + V` when hardware Meta pressed; **never** swallow raw `Ctrl+V` in Vim/shell!) | Paste clipboard (goes through `PasteSafety`) | **Verified (`⌘V`):** `TerminalCommand.swift:32`; **Target (`Ctrl+Shift+V`)** |
| `⌘A` | `Ctrl/Meta + Shift + A` (or `Meta + A`; keep raw `Ctrl+A` for readline/tmux!) | Select all terminal buffer | **Verified (`⌘A`):** `TerminalCommand.swift:33` |
| `⌘⇧I` | `Ctrl/Meta + Shift + I` | Open Host Monitor | **Verified:** `TerminalPageViewController.swift:325` |
| `⌘⇧H` | `Ctrl/Meta + Shift + H` | Inspect Herdr Helpers (`hc` sessions only) | **Verified:** `TerminalPageViewController.swift:331` |
| `⌘⌥↑` | `Ctrl/Meta + Alt + ↑` | Return to parent session (helper breadcrumb only) | **Verified:** `TerminalPageViewController.swift:336` |
| `Esc` | `Esc` | Dismiss active rail / sheet / overlay (else forward to PTY) | **Verified:** `AppCoordinator.swift:2618`, `HcMessageInspectSheet.swift:129` |

> **Important terminal chord rule:** Raw `Ctrl+A/C/D/F/K/L/N/R/T/V/W/Z` conflict with shell/readline/tmux/Vim. On Android hardware keyboards where `Ctrl` is the primary app modifier, either: (a) bind app-level shortcuts to `Meta` + key AND `Ctrl+Shift` + key when `AppDestination.TERMINAL` is focused, OR (b) offer a user-facing preference (default: `Ctrl+Shift` / `Meta` inside Terminal; bare `Ctrl/Meta` outside Terminal on Home/Files/Git/Settings). Copy (`Ctrl+Shift+C`) and Paste (`Ctrl+Shift+V`) always respect selection & `PasteSafety`.

- **Current Android status:** **Implemented** (Wave 9B/9W) — `MainActivity.kt:1178` wires `.onPreviewKeyEvent { handleShortcutKeyEvent(event.nativeKeyEvent) }` to the destination-aware keyboard shortcut router while preserving raw PTY shell chords and `PasteSafety`.

#### Files (`FilesBrowserSheet.kt` / `FileBrowserViewController.swift`)
- **2-pane split (`>= 700dp` / Target `>= 840dp` & Medium Book):**
  - Left pane (`320–360dp`, or `40%` capped to `[300, 420]`): Directory Browser (breadcrumbs, sort/add tool row, search bar, inset-grouped list with selected-row highlight).
  - Hairline vertical divider (`0.5dp`, `palette.hairline`).
  - Right pane (`weight(1f)`): Live File Preview / Code Editor / Markdown+Mermaid / Image / PDF viewer. When no file is selected, displays centered empty state (`doc.text` icon, `"Select a file"`, directory summary `"N items · M folders, K files · /path"`, matching `FileBrowserViewController.swift:417-480`).
  - **In-place rule:** Tapping a file updates the right pane **in place** — it MUST NOT replace the directory browser pane on wide/Book layouts.
  - **Narrow / Compact (`< 700dp` non-Book):** Keeps current single-pane push replacement.
  - Inline metadata columns appear when container width `>= 975dp` (`FileBrowserViewController.swift:200`).
  - Create File / Create Folder / Rename cards render as centered modal cards (`maxWidth = 440–560dp`) instead of full-width banners.
- **Current Android status:** **Implemented** (Wave 9C/9W) — `FilesBrowserSheet.kt:694-705` uses `usesTwoPanes(maxWidth, fontScale, book)` (`FilesGitAdaptive.kt:31-32`, `book || (width >= 700.dp && !(fontScale >= 1.5f && width < 1000.dp))`) for persistent 2-pane Browser + Detail and exact Book hinge splitting, with `560dp` capped action cards and `DirectoryPickerSheet`.

#### Git (`GitWorkspaceSheet.kt` / `GitWorkspaceViewController.swift`)
- **2-pane split (`>= 700dp` / Target `>= 840dp` & Medium Book):**
  - Left pane (`320–360dp`, matching iOS `clamp(usableWidth * 0.34, 300, 420)`): `[Changes | History]` segmented control + Changes or History list with selected-row highlight.
  - Hairline vertical divider (`0.5–1dp`, `palette.hairline`).
  - Right pane (`weight(1f)`): Live Unified Diff or Commit Detail view with inline trailing `Stage`/`Unstage` action button in the detail header (matching `GitWorkspaceViewController.swift:562-566`).
  - **In-place rule:** Tapping a changed file or commit updates the right pane **in place** — it MUST NOT hide the Changes/History list or replace the whole screen.
  - **Narrow / Compact (`< 700dp` non-Book):** Keeps current single-pane detail replacement (`GitDetailNavBar` / `GitCommitDetailSheet`).
- **Current Android status:** **Implemented** (Wave 9C/9W) — `GitWorkspaceSheet.kt:353-361` uses `usesTwoPanes(maxWidth, fontScale, book)` (`FilesGitAdaptive.kt:31-32`) for persistent Changes/History + Diff/Commit Detail panes with exact Book hinge splitting.

#### Host Monitor (`HostMonitorSheet.kt` / `HostMonitorViewController.swift`)
- **Wide layout:**
  - Centered readable width (`maxWidth = 640–680dp`) when presented as sheet/page on Medium (`600–839dp`).
  - **2-column Bento grid** (`CPU | Memory`, `Network | Disk`) on Compact/Medium (`< 840dp`); **4-column Bento row** (`CPU | Memory | Network | Disk`) inside `maxWidth <= 1120dp` centered container on Expanded (`>= 840dp`).
  - Falls back to 1 column at AX/large font scale (`fontScale >= 1.5f`, matching `HostMonitorCardsView.swift:503`).
  - From Terminal on `>= 840dp`, may present as anchored `420 × 600dp` popover below `⋯` (matching `TerminalPageViewController.hostMonitorPopoverSize`).
  - **Power invariant:** Keeps `PL-A02` (`HostMonitorPoller`) untouched — 0 new timers.
- **Current Android status:** **Implemented** (Wave 9C/9W) — `HostMonitorSheet.kt:197-199` switches Bento columns adaptively (`1` at `fontScale >= 1.5f`, `4` at `maxWidth >= 840.dp` inside `maxContentWidth = 1120.dp`, `2` below `840.dp` inside `640.dp`) and renders independent Book columns clear of the vertical hinge while keeping `PL-A02` unchanged.

#### Remote Screen (`ScreenViewerOverlay.kt` / `ScreenViewController.swift`)
- **Wide layout (`>= 600dp` / Landscape):**
  - Full-viewport aspect-fit desktop video canvas respecting landscape system bar & display cutout insets.
  - Floating HUD capsule (`maxWidth = 360dp`) stays clear of system bars and remote menu bar edge (`ScreenHUDPlacement.position` shifts HUD to top-leading when letterboxed horizontally on wide viewports).
  - Floating controls dock (`maxWidth = 420dp` standard, or single-row wide floating pill dock on `>= 840dp` landscape with generous safe margins) never obscures the center of the desktop canvas.
  - **Pointer / Mouse / Trackpad on Remote Screen:**
    - Hover moves remote cursor directly (when pointer device detected via `PointerType.Mouse` / `ACTION_HOVER_MOVE`).
    - Primary click/drag maps to remote left click/drag (bypassing relative trackpad acceleration in direct pointer mode).
    - Secondary click (right-click, `BUTTON_SECONDARY`) sends remote right-click (`ScreenPointerButtons.RIGHT` down+up).
    - Scroll wheel (`ACTION_SCROLL`) sends remote scroll deltas (`ScreenGestureEvent.Scroll`).
    - Explicit `Trackpad` vs `Direct Touch` toggle remains on Row 1 of dock.
- **Current Android status:** **Implemented** (Wave 9D/9W) — full-bleed aspect-fit canvas, wide landscape dock, Book hinge clearance, Tabletop upper-video/lower-controls split, and mouse hover/secondary-click/scroll-wheel forwarding (`ScreenSessionController.kt:1374,1533`).

#### Settings (`SettingsScreen.kt` / `SettingsViewControllers.swift`)
- **Medium (`600–839dp`, non-Book):** Centered single-column inset-grouped list with `widthIn(max = 640.dp)` (already implemented via `SettingsReadableMaxWidth = 640.dp`).
- **Expanded (`>= 840dp`) & Foldable Book:** 2-pane master-detail:
  - Left pane (`320dp`, `palette.sidebar`, `0.5dp` trailing hairline): Full 4-group Settings Root (General / Notifications / Security / Support) with persistent selected-row highlight (`palette.raised` / `palette.surfaceRaised` rounded rect, semibold text — matching `SettingsSidebarRow`).
  - Right pane (`weight(1f)`, inner content centered at `widthIn(max = 640.dp)`): Live active subpage (`Language`, `Terminal & KeyBar`, `Voice Input`, `Notifications` + `Push Setup` + `Notification Preview`, `Security` + `Known Hosts`, `Device SSH Keys` + `Detail` + `Import`, `Diagnostics`, `Licenses`). Default right pane on entry = `Terminal & KeyBar` or `Language`.
  - Confirm overlays (`SettingsInlineConfirmOverlay`) render as centered modal cards (`maxWidth = 560dp`).
- **Current Android status:** **Implemented** (Wave 9D/9W) — `SettingsScreen.kt:222-230` resolves `SettingsTwoPaneLayout` for persistent 2-pane master-detail on expanded (`>= 840dp`) and Book widths, keeping `SettingsReadableMaxWidth = 640.dp` on Medium/large-font layouts; confirmation overlays use `SettingsInlineConfirmOverlay` (`SettingsChrome.kt:501,525-529`, `KnownHostsSheet.kt:141`, `DeviceKeyDetailSheet.kt:243`), which renders a `ShinGroupedSection` capped at `560.dp`.

---

### 11.3 Adaptive Modal, Sheet & Popover Rule

| Pattern | Compact (`< 600dp`) | Medium / Expanded (`>= 600dp`) / Foldable |
|---|---|---|
| **Bottom sheets / overlays** (Create, Rename, Quality, Host Status, Pairing SAS, TOFU, Delete, Failure, Question Panel, Clean Copy, Appearance, KeyBar Reorder) | Full-width bottom-anchored in-window sheet (`padding = 0..16dp`, top rounded corners `20dp`) | Centered in-window modal card (`widthIn(max = 560.dp)`, all corners rounded `20dp`, `0.5dp` `palette.hairline` border, translucent scrim behind). **Zero** OS `Dialog`/`AlertDialog`/`Popup`/`ModalBottomSheet` windows so IME & continuous touch handoff stay intact. |
| **Quick actions / menus** (Home `+`, Computer row menu, Session row menu, Terminal `⋯`, Files Sort/`+`/row menu, Git Repo/`⋯`/row menu) | Anchored monochrome `DropdownMenu` / in-window menu | Anchored monochrome `DropdownMenu` / popover (`0.5dp` hairline border, `palette.surface` fill, `rounded 14–16dp`) positioned clear of vertical hinge |

---

### 11.4 Pointer, Mouse & Trackpad Rules (Desktop-Class Tablet UX)

1. **Cursor icons (`PointerIcon`):**
   - Terminal canvas: `PointerIcon.TYPE_TEXT` (matches iOS `TerminalView+PointerInput.swift:19-22` vertical text beam).
   - Interactive cards, rows, pills, icon buttons: `PointerIcon.TYPE_HAND`.
   - Split-pane divider (if resizable later): `PointerIcon.TYPE_HORIZONTAL_DOUBLE_ARROW`.
2. **Hover feedback:** Subtle monochrome hover tint (`palette.text.copy(alpha = 0.06f)` in Dark, `0.04f` in Light) on interactive rows/cards/buttons via `Modifier.hoverable(...)` / `PointerEventType.Enter`/`Exit`. Zero rainbow glow or elevation pop.
3. **Secondary click (right-click, `BUTTON_SECONDARY`):**
   - Home session/computer cards & rows → opens the **exact same** monochrome Context Menu as long-press.
   - Files rows → opens the **exact same** monochrome Context Menu (`Rename`, `Copy path`, `Download`, `Delete`).
   - Git changed file / commit / diff hunk → opens the **exact same** monochrome Context Menu (`Stage/Unstage`, `Copy path`, `Copy file diff`, `Copy hunk`, `Copy hash`).
   - Terminal canvas → if mouse reporting active, sends remote button 2 report; else opens the **exact same** Selection/Paste Context Menu as long-press (matches `TerminalView+PointerInput.swift:100-116`).
   - Remote Screen canvas → sends remote right-click (`ScreenPointerButtons.RIGHT`).
4. **Mouse wheel (`PointerEventType.Scroll`):**
   - Terminal canvas: scrolls scrollback buffer or forwards wheel escape sequence in alternate screen / mouse mode (matches `TerminalView+PointerInput.swift:123-139`).
   - Remote Screen canvas: sends `ScreenGestureEvent.Scroll` directly at pointer position.

---

## Section 12: Foldable & Multi-Posture Interaction Contract

### 12.1 Posture Model & Hinge Exclusion Parameters

Source of truth: `FoldablePostureCalculator` (`native-android/app/src/main/kotlin/net/potafree/shinphony/m4b/FoldablePosture.kt`) driven event-driven by `WindowInfoTracker.getOrCreate(activity).windowLayoutInfo(activity)` (**0 polling**). iOS equivalent: `ShellFold` (`ShellFold.swift:44-87`).

| Posture | Trigger Condition (`FoldingFeature`) | Exposed Parameters | Dead-Zone Rule |
|---|---|---|---|
| **Flat Unfolded** | No separating/half-opened fold, or `FLAT` non-separating | `posture = FLAT`, all hinge values `0` | Uses standard Section 11 breakpoints (`>= 600dp` / `>= 840dp`) |
| **Book (Vertical Hinge)** | Vertical `FoldingFeature` with `isSeparating || state == HALF_OPENED`, strictly inside `(0, windowWidth)` | `bookHingeLeftDp`, `bookHingeWidthDp` (`hingeRightPx = left + width`) | Non-interactive clearance band (`>= max(rawHingeDp, 8dp)` visual separator, `0.5dp` hairlines, `palette.sidebar` fill). **0 interactive controls or cards may intersect `[hingeLeft, hingeRight]`.** |
| **Tabletop (Horizontal Hinge)** | Horizontal `FoldingFeature` with `state == HALF_OPENED`, strictly inside `(0, windowHeight)` | `tabletopHingeTopDp`, `tabletopHingeHeightDp` (`hingeBottomPx = top + height`, `lowerDeckHeightPx = windowHeight - hingeBottom`) | Non-interactive clearance band (`effectiveHingeDp = raw >= 8.dp ? raw : 12.dp`, `0.5dp` top/bottom hairlines, `44×3.dp` handle). **0 interactive controls may intersect `[hingeTop, hingeBottom]`.** |

> Verified iOS hinge reference geometry (`ScreenAtlasAndHingeUIKitTests.swift:18-20`): Duo unfolded `951×669pt`, vertical hinge rect `(x: 455.5, y: 0, w: 40, h: 669)`.

---

### 12.2 Per-Screen Posture Matrix

| Screen | Flat Unfolded (`>= 600dp` / `>= 840dp`) | Book (Vertical Hinge) | Tabletop (Horizontal Hinge) | Current Android Status |
|---|---|---|---|---|
| **Home** | Left `300–320dp` Computers sidebar + Right Dashboard (2–5 cols) | Left pane (Computers + Pinned) strictly `<= bookHingeLeftDp`; Hinge = dead zone (`bookHingeWidthDp`); Right pane (Dashboard) strictly `>= bookHingeLeftDp + bookHingeWidthDp` | Optional: Upper pane Dashboard, Lower pane Computers / quick launch (or standard flat if height tight) | **Book: Implemented** (`HomeScreen.kt:421-518`) |
| **Terminal** | Full viewport Ghostty + KeyBar (auto-compacts if physical keyboard attached) | Terminal content avoids hinge via split/safe-area or single-pane widest slot; top bar splits into hinge-safe header slots (matching `ShellTopBar.swift:58-76`) | **Upper pane** (`0..tabletopHingeTopDp`): live Ghostty terminal + top bar (`0px` IME shrink via `computeTerminalImeOverlapPx`); **Hinge**: dead zone; **Lower pane** (`hingeBottom..bottom`): expanded Tabletop deck = **2-row / expanded KeyBar + Quick Controls strip (Files/Git/Monitor/Screen/Switcher/Voice) + Trackpad pad + live status strip** | **Implemented** (Wave 9B/9W: `FoldableTabletopTerminalFrame` + `TerminalTabletopDeck` in `MainActivity.kt:910`) |
| **Files** | 2-pane (`>= 700dp`): Left `320–360dp` Browser + Right Preview/Editor | Left pane = Directory Browser strictly `< bookHingeLeftDp`; Hinge = dead zone; Right pane = Preview / Code Editor / Markdown+Mermaid / Image / PDF strictly `> bookHingeRightDp` | Optional: Upper pane Preview, Lower pane Browser (target P2) | **Implemented** (Wave 9C/9W: adaptive 2-pane + Book hinge split) |
| **Git** | 2-pane (`>= 700dp`): Left `320–360dp` Changes/History + Right Diff/Commit Detail | Left pane = Changes/History strictly `< bookHingeLeftDp`; Hinge = dead zone; Right pane = Diff / Commit Detail strictly `> bookHingeRightDp` | Optional: Upper pane Diff, Lower pane Changes list (target P2) | **Implemented** (Wave 9C/9W: adaptive 2-pane + Book hinge split) |
| **Host Monitor** | Centered `<= 640–680dp` (Medium) or 4-col Bento (`>= 840dp`) | Identity + CPU/Mem on left pane; Net/Disk + Processes on right pane — 0 cards crossing hinge | Upper pane Bento gauges, Lower pane Top Processes list | **Implemented** (Wave 9C/9W: 4-col landscape Bento + independent Book columns) |
| **Remote Screen** | Full aspect-fit video canvas + floating HUD & bottom dock (clear of system bars) | Video canvas fits cleanly in primary pane or unobstructed viewport; HUD capsule, desktop-locked/input-blocked banners, toolbar dock, and `ScreenKeyStrip` stay strictly clear of vertical hinge (matching `ScreenHUDPlacement.slot` + `ScreenViewController.applyFoldClearance`) | **Upper pane** (`0..tabletopHingeTopDp`): live 16:9 / aspect-fit desktop video canvas (strictly above hinge); **Hinge**: dead zone; **Lower pane** (`hingeBottom..bottom`): dedicated **Trackpad surface + 2-row Control Dock + `ScreenKeyStrip`** (always visible, never overlaps video!) | **Implemented** (Wave 9D/9W: wide dock, Book-aware controls, Tabletop split) |
| **Settings** | Medium centered `640dp`; Expanded (`>= 840dp`) 2-pane (`320dp` Root + Right subpage) | Left pane = Settings Root categories strictly `< bookHingeLeftDp`; Hinge = dead zone; Right pane = active Detail subpage strictly `> bookHingeRightDp` | Standard centered readable layout (avoid splitting short form fields mid-input) | **Implemented** (Wave 9D/9W: persistent sidebar/detail on expanded & Book widths) |
| **Modals / Popovers** | Centered card `maxWidth = 560dp` | Never straddle hinge: anchor/center inside the **widest unobstructed pane** (matching `ScreenHUDPlacement.slot` & `TerminalPageViewController.swift:366-374` `popoverLayoutMargins`) | Anchor inside upper or lower unobstructed pane (never overlap crease) | **Implemented** (Wave 9/11W: `ShinAdaptiveModalCard` + Book hinge clearance) |

---

### 12.3 Fold / Unfold / Rotation Continuity & Zero-Drop Rule

1. **No Activity recreation:** `MainActivity` retains `android:configChanges="orientation|screenSize|screenLayout|smallestScreenSize|uiMode|density|keyboard|keyboardHidden"` (`AndroidManifest.xml:16`).
2. **State survival across posture transitions (`FLAT ↔ BOOK ↔ TABLETOP`, rotation, physical keyboard attach/detach):**
   - Live SSH / Mosh / Remote Screen TCP/UDP connections MUST NOT drop or re-dial.
   - Ghostty terminal scrollback buffer, alternate screen mode, selection range, and composing/draft text MUST remain intact.
   - Current navigation selections MUST persist: `Home.selectedComputerId`, `Files.currentPath` + `previewPath` + `editorDraft`, `Git.selectedTab` + `selectedDiffPath` + `selectedCommit`, `Settings` active category/subpage/drafts.
   - Viewport resize propagates cleanly once through layout change listeners (`terminalBridge.resizeGridForPixels`, `ScreenGestureMapper.resize`).
3. **Zero timers added (Power Ledger Invariant):**
   - Posture detection, keyboard-attach detection, pointer hover, and adaptive breakpoints MUST be 100% event-driven (`WindowInfoTracker` Flow, `LocalConfiguration`, Compose pointer/key callbacks, `onGloballyPositioned`).
   - `native-android/tool/checks.d/40-power-lint.sh` and `native-android/tool/power_ledger.json` MUST remain strictly at **2 entries**: `PL-A01` (`AChoreographer` in `render_thread.cpp`) and `PL-A02` (`while-delay` in `HostMonitorPoller.kt`).
