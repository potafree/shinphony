---
name: Shinphony
description: "A quiet, precise instrument for working on remote computers from a phone, tablet or foldable."
colors:
  # Shinphony Dark (default). canvas = terminal/content, frame = chrome, raised = overlays and selection.
  dark-canvas: "#101211"
  dark-frame: "#151716"
  dark-raised: "#1c1f1d"
  dark-text: "#e4e8e5"
  dark-text-secondary: "#b1bbb4"
  dark-text-tertiary: "#858d87"
  dark-hairline: "rgba(228, 232, 229, 0.08)"
  dark-border: "#303831"
  dark-accent: "#80c69a"
  dark-accent-subtle: "#354c3d"
  dark-success: "#a6d189"
  dark-warning: "#e5c890"
  dark-danger: "#e78284"
  dark-conflict: "#ca9ee6"
  # Nord (secondary dark)
  nord-canvas: "#2e3440"
  nord-frame: "#333b49"
  nord-raised: "#3b4252"
  nord-text: "#eceff4"
  nord-text-secondary: "#b6bfce"
  nord-hairline: "rgba(236, 239, 244, 0.08)"
  nord-accent: "#88c0d0"
  nord-success: "#a3be8c"
  nord-warning: "#ebcb8b"
  nord-danger: "#e9a4ac"
  # Solarized Light (the only built-in light theme)
  light-canvas: "#fdf6e3"
  light-frame: "#eee8d5"
  light-raised: "#fffbf0"
  light-text: "#4c6168"
  light-text-secondary: "#51656d"
  light-hairline: "rgba(76, 97, 104, 0.12)"
  light-accent: "#206889"
  light-success: "#647500"
  light-warning: "#916d00"
  light-danger: "#c12b29"
  # Server identity (never status): cool hues only, no red/yellow/green.
  identity-blue: "#8caaee"
  identity-lavender: "#ca9ee6"
  identity-teal: "#81c8be"
  identity-sky: "#99d1db"
  identity-slate: "#a5adce"
typography:
  page-title:
    fontFamily: "system-ui"
    fontSize: "17px"
    fontWeight: 600
    lineHeight: 1.3
  title:
    fontFamily: "system-ui"
    fontSize: "15px"
    fontWeight: 600
    lineHeight: 1.35
  body:
    fontFamily: "system-ui"
    fontSize: "15px"
    fontWeight: 400
    lineHeight: 1.4
  secondary:
    fontFamily: "system-ui"
    fontSize: "13px"
    fontWeight: 400
    lineHeight: 1.35
  caption:
    fontFamily: "system-ui"
    fontSize: "12px"
    fontWeight: 400
    lineHeight: 1.3
  section-label:
    fontFamily: "system-ui"
    fontSize: "11px"
    fontWeight: 600
    letterSpacing: "0.6px"
  mono-meta:
    fontFamily: "ui-monospace"
    fontSize: "12px"
    fontWeight: 400
rounded:
  control: "10px"
  canvas: "12px"
  card: "14px"
  sheet: "28px"
  pill: "999px"
spacing:
  xs: "4px"
  sm: "8px"
  md: "12px"
  lg: "16px"
  xl: "24px"
  touch: "44px"
components:
  button-primary:
    backgroundColor: "{colors.dark-accent}"
    textColor: "{colors.dark-canvas}"
    rounded: "{rounded.control}"
    height: "44px"
    padding: "0 16px"
  button-secondary:
    backgroundColor: "{colors.dark-raised}"
    textColor: "{colors.dark-text}"
    rounded: "{rounded.control}"
    height: "44px"
    padding: "0 16px"
  button-text:
    textColor: "{colors.dark-text}"
    height: "44px"
  icon-button:
    textColor: "{colors.dark-text-secondary}"
    size: "44px"
  toolbar-item:
    # Header, rail, key bar and Files/Git/Web toolbars: plain, no container.
    textColor: "{colors.dark-text}"
    size: "44px"
  toolbar-item-active:
    backgroundColor: "raised + text 8%"
    rounded: "{rounded.pill}"
    height: "36px"
  pill-group:
    # Related icons sit together; no container in toolbars.
    height: "44px"
  tab:
    textColor: "{colors.dark-text-secondary}"
    typography: "{typography.secondary}"
    rounded: "{rounded.control} {rounded.control} 0 0"
    height: "row height − 4px, flush with the row bottom"
    padding: "0 12px"
  tab-active:
    # Folder tab: canvas colour, joins the canvas lip below. No outline.
    backgroundColor: "{colors.dark-canvas}"
    textColor: "{colors.dark-text}"
    typography: "{typography.title}"
    rounded: "{rounded.control} {rounded.control} 0 0"
  segment:
    textColor: "{colors.dark-text-secondary}"
    rounded: "{rounded.pill}"
    height: "32px"
    padding: "0 12px"
  segment-active:
    # Selection is a fill one step above raised (raised + text 8%), no outline.
    backgroundColor: "raised + text 8%"
    textColor: "{colors.dark-text}"
    rounded: "{rounded.pill}"
  list-row:
    textColor: "{colors.dark-text}"
    typography: "{typography.body}"
    padding: "10px 16px"
  list-row-selected:
    backgroundColor: "{colors.dark-raised}"
    rounded: "{rounded.control}"
  card:
    backgroundColor: "{colors.dark-frame}"
    rounded: "{rounded.card}"
    padding: "16px"
  sheet:
    backgroundColor: "{colors.dark-raised}"
    rounded: "{rounded.sheet}"
  menu:
    backgroundColor: "{colors.dark-raised}"
    rounded: "{rounded.card}"
  input:
    backgroundColor: "{colors.dark-raised}"
    textColor: "{colors.dark-text}"
    rounded: "{rounded.control}"
    height: "44px"
    padding: "0 12px"
  key:
    backgroundColor: "{colors.dark-raised}"
    textColor: "{colors.dark-text}"
    typography: "{typography.secondary}"
    rounded: "{rounded.control}"
    height: "36px"
  badge-provider:
    backgroundColor: "{colors.dark-accent-subtle}"
    textColor: "{colors.dark-text}"
    typography: "{typography.caption}"
    rounded: "{rounded.pill}"
    padding: "2px 8px"
---

# Design System: Shinphony

> Specification status: finalized on 2026-11-03 as the basis for **all subsequent UI work**. Revision approved on 2026-11-10: selection uses fill without outlines, session tabs return to the 1.0.6 folder-tab design, and toolbars remain quiet (no background fill or border; see Toolbar and Selection). The glass capsule design was withdrawn after device review. See git history `0f4d24b` for the previous specification extracted from the Material implementation. Where code diverges from this document, new work follows this document and existing UI aligns progressively under §7, Migration. The legacy companion file `.impeccable/design.json` should be regenerated when the component layer is complete.
>
> Review process: internal `docs/ui_review_process.md` (capture, comparison against this specification, and screenshot retention).
>
> Related historical records: research, screenshot review, and navigation plans from 2026-11-03 (internal iteration records).
>
> **Native iOS (`native-ios/`) follows the next section, Native iOS 2026 (D1–D5 approved on 2026-12-15).** In case of conflict, native code follows the next section. The remaining Flutter-era rules still govern details not addressed there (Duo hinge, RECENT, Needs you capsule behavior, terminal selection menu, Face ID, and other interactions) and guide maintenance of the Flutter version (see internal iteration `iter-20261215-apple-ui-redesign`).

## Native iOS 2026 (D1–D5, approved 2026-12-15)

References: Apple HIG 2026 and the two-layer Liquid Glass model ([`dickwu/apple-design-skill`](https://github.com/dickwu/apple-design-skill)). The north star remains a quiet precision instrument. **Quietness comes from native system hierarchy**, with full-size type and system materials. Applies exclusively to `native-ios/` (pure Swift + UIKit + Metal, NR10: no SwiftUI). Deployment target is iOS 17. Guard iOS 26+ APIs (`UIGlassEffect`, `UIScrollEdgeEffect`, etc.) with `if #available(iOS 26, *)`; earlier systems fall back to opaque semantic surfaces (D2). **Test both paths.**

### D1 Typography: the full iOS Dynamic Type scale

Supersedes the Quiet Hierarchy Rule (no UI type above 20pt) and 15pt body text. Bind each role to a system text style and scale with `UIFontMetrics(forTextStyle:)`, eliminating the approximate custom scale.

| Role (`ShinTextRole`) | System style | Large size / weight | Usage |
| --- | --- | --- | --- |
| `largeTitle` | `.largeTitle` | 34 / Bold | Home and Settings navigation titles (system collapses on scroll) |
| `title1` | `.title1` | 28 / Bold | Welcome hero title |
| `title2` | `.title2` | 22 / Bold | Empty states, iPad Quick Launcher title |
| `title3` | `.title3` | 20 / Semibold | Step titles in sheets |
| `headline` | `.headline` | 17 / Semibold | List row titles, computer names, current tab |
| `body` | `.body` | 17 / Regular | Body text, button labels |
| `callout` | `.callout` | 16 / Regular | Card descriptions |
| `subheadline` | `.subheadline` | 15 / Regular | Secondary row text, supporting text, unselected tabs |
| `footnote` | `.footnote` | 13 / Regular | Section footers, status and key labels |
| `caption` | `.caption1` | 12 / Regular | Badges, counts, timestamps |
| `monoMeta` | `.footnote` monospaced | 13 / Regular SF Mono | Paths, hosts, ports, diff `+N −M` (monospaced/tabular digits) |

- Use system group headers in `.insetGrouped` for section titles, replacing handwritten uppercase 11pt `section-label`.
- Express hierarchy with size, weight, and color (`label` / `secondaryLabel` / `tertiaryLabel`). At most one `largeTitle` or `title1` per screen.
- Invariants: system type scaling, no truncation or overlap at AX3/AX5, controls grow with type (`max(44, …)`), no shrinking text to fit a line. Switch horizontal arrangements to vertical at large sizes.

### D2 Liquid Glass two-layer model

| Layer | Includes | Material |
| --- | --- | --- |
| **Content** | Metal terminal canvas, `.insetGrouped` lists and cards, code/diff previews, forms, web content | **Always opaque, never blurred.** Semantic grouped surfaces (D3) and `.continuous` corners: cards/groups 16, controls 12 |
| **Functional** | Navigation bars, toolbars, floating capsules (Needs you, voice, upload), primary/secondary buttons, key bar, web address bar | iOS 26+: system Liquid Glass, native `UINavigationBar` / `UIToolbar` / `UIBarButtonItem` (automatic glass), `UIGlassEffect` (`.regular`, primary action may have brand tint), `UIButton.Configuration.glass()` / `.prominentGlass()`, and system `UIScrollEdgeEffect` for scroll edges. iOS 17–25: opaque semantic surface (`app-surface`, the card color; light surface-raised matches the background and secondary buttons would disappear), 0.5pt hairline |

- Remove manual navigation bar materials. In `ShellNavigationController`, remove `.systemChromeMaterial` and opaque `frame` fills from standard / scrollEdge / compact appearances. Use system defaults (automatic glass on iOS 26+), setting only tint and title color.
- Keep glass layers separate. Text and icons on glass use system vibrancy or `label` color with contrast ≥ 4.5:1.
- With **Reduce Transparency**, replace all glass with opaque `secondarySystemGroupedBackground` plus hairline. With **Increase Contrast**, use opaque `separator` for stronger borders. With **Reduce Motion**, glass morphing and capsule expansion use only a 160ms fade.
- Supersedes the no-frosted-glass and quiet-toolbar-without-fill-or-capsules rules in Elevation & Depth. System glass carries the functional layer; individual toolbar buttons still have no custom fills or outlines.
- System glass morphing is permitted. Custom animation remains governed by Elevation (160ms / `ShinMotion.capsule`).

### D3 Decouple app appearance from the terminal palette

> **Revision approved 2026-12-15**: minimalist monochrome, inspired by ChatGPT, replacing Emerald Pine. No brand accent: primary buttons invert the foreground and background (black with white text in light mode, white with black text in dark mode). Color is reserved for status dots and labels (green success, amber Needs You, red errors).

- **App appearance** (all non-terminal UI) **follows system light/dark mode** by default. Settings offer Light / Dark / System.

| Token | Light | Dark | Measured WCAG contrast |
| --- | --- | --- | --- |
| `app-background` (page) | `#FFFFFF` | `#212121` | — |
| `app-sidebar` (iPad sidebar, split background) | `#F9F9F9` | `#171717` | — |
| `app-surface` (cards, grouped rows) | `#FFFFFF` + 0.5pt `#E5E5E5` outline (light cards use a fine line) | `#2F2F2F` (no outline) | — |
| `app-surface-raised` (controls within cards, inputs, selection fill) | `#F4F4F4` | `#3A3A3A` | — |
| `app-hairline` | `#E5E5E5` | `rgba(255,255,255,0.10)` | — |
| `app-text` / secondary / tertiary | `#0D0D0D` / `#5D5D5D` / `#6E6E6E` | `#ECECEC` / `#B4B4B4` / `#A3A3A3` | Light on white: 19.4 / 6.58 / 5.1, tertiary on `#F4F4F4`: 4.64. Dark on `#2F2F2F`: 11.3 / 6.46 / 5.31, tertiary on `#3A3A3A`: 4.51 |
| `app-accent` (primary button fill, focus ring, progress) | `#0D0D0D` | `#FFFFFF` | Text color, inverted buttons |
| `app-on-accent` | `#FFFFFF` | `#0D0D0D` | 19.4:1 |
| Status success / warning / danger | `#1F7A35` / `#A35600` / `#C62828` | `#30D158` / `#F0B455` / `#FF8A80` | On white: 5.39 / 5.40 / 5.62 (warning on `#F4F4F4`: 4.91). On `#2F2F2F`: 6.62 / 7.25 / 5.86. Status always includes an icon or text and occupies a small area |

- **Grouped pages (2026-12-16 Astra decision):** `.insetGrouped` lists, forms, settings, and panel pages use `app-surface-raised` `#F4F4F4` for the light page background and `app-surface` `#FFFFFF` for grouped cards without outlines (like iOS Settings, using gray-white contrast). Dark pages remain `#212121` with `#2F2F2F` cards. Card outlines are reserved for standalone cards against white (Home snapshots, Files/diff previews). Implement with `UIBackgroundConfiguration.listGroupedCell()`; UIKit handles first/last row corners, without per-row borders. Light-mode inputs within cards use white `app-background` plus hairline.
- Links, selections, and enabled switches are monochrome. Switch on = `app-text` track. Selection = `app-surface-raised` fill + weight 600. Text link = `app-text` + underline or weight 600.
- Glass (D2) uses the default system tint over these neutral colors.
- **Terminal palette** (selected separately in Terminal settings): Shinphony Dark, Nord, Solarized Light, and imported palettes apply only to the terminal canvas (including code colors in Files previews/diffs where applicable). An always-dark terminal option is available. App appearance and terminal palette are independent.
- Implementation (R1): `ShinTheme` provides two built-in app appearances, `appLight` / `appDark`; the `terminal` field holds the user's selected terminal palette. UI `apply(theme:)` receives app appearance; terminal rendering reads only `theme.terminal`. Migration preserves the meaning of old `appColorMode` / theme choices: a dark theme becomes Dark app appearance with that terminal palette, Solarized Light becomes Light app appearance with Solarized Light terminal, and Follow System becomes System.
- Identity colors remain cool-hued dots or badge backgrounds (Identity ≠ Status Rule); terminal ANSI colors are reserved for terminal content.
- Supersedes the legacy Themes rules regarding default Shinphony Dark, new installations ignoring system appearance, and Solarized Light as the only built-in light appearance.

### D4 Home information architecture

> **Revision approved 2026-12-15:** Home defaults to **snapshot cards** (retaining Flutter-era snapshot cards), with List as an option. **iPad must use its full width**, avoiding an empty detail area.

- Navigation bar: large title **Home**. Pull down to reveal `UISearchController` (search session title, directory, computer name). Upper-right `UIBarButtonItemGroup` contains the `+` menu (New session / Add computer) and Settings gear.
- **Home layout preference** (Settings › Home layout: **Cards** by default / **List**). Both layouts share data, ordering, and actions.
- Content in order of intent:
  1. **Needs You** (when relevant): horizontal card strip on iPhone or first grid row on iPad. Card = agent mark · title · two lines of question text · warning status dot + "Needs you". At most three cards + "N more".
  2. **Continue Working**: **snapshot card grid**. Card = terminal snapshot thumbnail (top, 16:10, `app-surface` container with 16pt corners on `app-background`) + agent mark · headline title · status dot and word · relative time (bottom), then second-line `monoMeta` directory · host. **Snapshot Honesty Rule:** show capture time. Without a snapshot, show title, provider, and last status alone. Limits: iPhone four cards (2×2, or two in one column at AX sizes). iPad adaptive columns (**2026-12-21 decision**: minimum card width 196, AX 320, 1–5 columns; portrait two rows = `3×2`, six cards; landscape three rows = split `4×3`, 12 cards, or full-width `5×3`, 15 cards). Show all opens the full list. List layout shows 2–3 list rows.
  3. **Computers**: `.insetGrouped` list in both layouts. One group per computer: identity badge (28×28 continuous corners, neutral background + initials, identity color only as a small dot) · computer name (headline) · status dot and word / latency · trailing **44pt `+` (new session)** and disclosure chevron. Session rows use existing Computers tree ordering and folding (Other terminals (n), Older (n)). Remove the full-width New session text row. Rows support swipe (Pin / Close) and context menu. Offline computers show one compact `Reconnect` row.
- **Snapshot source:** capture the terminal when leaving/switching sessions or backgrounding the app. Downsample longest edge to ≤ 640px and save under Caches (session ID, timestamp, LRU limit 50 images / 30 MB). Sessions never opened locally have no snapshot.
- **iPad / unfolded iPhone Duo (split view) = sidebar + card dashboard** (2026-12-21 decision):
  - **Collapsible left sidebar** (`app-sidebar` background): Home heading (iPad large title and top search; compact height `< 760pt`, including unfolded Duo, uses a single 44pt inline Home title aligned to the right `TerminalTopBar`, with a floating system Liquid Glass Search sessions control at bottom), **`[ ⚙ Settings | + Add ]` action capsule** (remains accessible in terminal), and Computers and session lists.
  - **Right card dashboard:** hide the empty 50pt navigation bar and avoid duplicate title/search. Single-row Needs You cards above, adaptive Continue Working snapshot grid centered (portrait `3×2`, landscape `4×3` / full-width `5×3`), then Pinned and Working. Computers appears only in the sidebar. The dashboard occupies the detail area until a session opens. ⌘N creates a session; ⌘F searches.
- **iPhone Duo:** follow geometry rules (Workspace navigation). Unfolded uses the iPad dashboard, with columns on each side of the hinge and cards never crossing it. Vertical tools use `UIBarButtonItemGroup` and visibility priority; excess items go into overflow.
- Supersedes the Home navigation bar description and the legacy Shinphony title on iPhone Home. Needs you / Continue working / Computers tree data and ordering remain unchanged.

### D5 First-use flow

- Empty Home (no computers): centered **Welcome Hero** with a multicolor SF Symbol or vector (≤ 120pt, no decorative bitmap), `title1` heading, one `callout` value statement, and one full-width primary **Pair a Computer** button (inverted, neutral `prominentGlass` / opaque `app-accent` fallback). Below are two quiet text links, **Connect with SSH instead** and **How it works**. Replaces the five-item Getting started list.
- Pairing uses native `UISheetPresentationController` (`.medium` / `.large` detents, grabber), in **two steps**: (1) copy installation command (monospaced command card, one-tap copy + haptic confirmation); (2) scan QR / select QR from photos / paste link, with live connection confirmation. Manual SSH is a secondary path.
- After pairing the first computer, Home shows a dismissible compact **Next Step** capsule (progress ring `1/4` + the single most relevant action, e.g. Start a session). Completion or dismissal hides it permanently.
- Supersedes the illustrative-diagram exception (2026-11-18) for native iOS.

### Shared components (native)

- Shapes: `.continuous` corners; cards/groups 16, controls 12, system sheets, capsules = half the height. Retain the Concentric Corner Rule.
- Buttons: primary = neutral `prominentGlass` (iOS 26+) or opaque inverted `app-accent`; secondary = `glass` or `tertiary` surface; text action = plain. At most one primary per screen. 44pt hit area.
- Lists use `UICollectionView` list `.insetGrouped` (or `UITableView.Style.insetGrouped`), with system separators. Selection uses the system selection fill, with no outline.
- Settings rows: 28×28 continuous rounded colored icon badge + title + trailing current value + disclosure chevron (Apple Settings style).
- Segmented selection: native `UISegmentedControl` supersedes the sole-app-style `PillSegment` rule on native. More than five options use a "Title · Current value ›" row and selection list.
- **Terminal cursor energy convergence (2026-12-23 decision, #979 D2):** after 15 seconds of inactivity (no input or output), the blinking cursor becomes steady until the next input or output. In Low Power Mode it is always steady, avoiding idle ProMotion and Metal wakeups.
- Screenshot acceptance (native): iPhone, iPad, Duo × App Light and App Dark × default and AX3. Include a non-default terminal palette screenshot for the terminal page.

## Overview

**Creative North Star: The Quiet Instrument**

Shinphony is a tool developers carry with them. Its refinement comes from restraint and precision: few colors, clear hierarchy, and controls placed exactly where they belong, like a well-made instrument. The terminal and content take center stage; the UI communicates the machine, session, tool, and status, then recedes.

Moshi and Alma remote clients offer examples of restrained design: near-black surfaces, compact type, grouped capsule buttons, and color reserved for status. Shinphony applies these principles through its own palette, the green-gray neutrals and mint accent of Shinphony Dark.

Avoid default Material appearance (ripples, large tonal fills, floating input labels, oversized page headings), decorative gradients, shadows, illustrations, and encoding both identity and status with color.

Exception (2026-11-18 onboarding iteration): **instructional illustrations** may appear on empty Home and in the two Add computer steps. They depict what the user will actually see (terminal, QR code, phone). Use neutrals only (`onSurfaceVariant` / `hairline`), no accent or animation, height ≤ 96pt, drawn with Flutter rather than bitmaps. Other screens use no illustrations.

**Key Characteristics:**

- A frame, a canvas, and an overlay: three surface levels distinguish regions without dividing lines.
- One accent per screen.
- Compact typographic hierarchy, with subdued monospaced secondary information.
- **Quiet toolbars:** header, rail, key bar, and Files/Git/Web tools use plain icons or text, with no fill, border, or capsule container.
- **Selection uses fill:** a raised neutral surface + weight 600 (plus a checkmark for capsule options), without outline.
- A dedicated component layer, with Material as infrastructure.

## Colors

The palette serves three purposes: **surfaces** distinguish regions, **text** establishes hierarchy, and **accent and status** communicate the current item or required attention.

### Primary

- **Accent** (`dark-accent` mint green / `nord-accent` frost blue / `light-accent` ocean blue): reserved for the current tool, primary action, focus ring, and active progress. **One occurrence per screen** (One Accent Rule).
- **Subtle accent** (`dark-accent-subtle`): small labels such as provider badges, never large backgrounds.

### Neutral (surface hierarchy)

| Role | Usage | Dark |
| --- | --- | --- |
| `canvas` | Terminal, Files, Git, Web content, and bottommost window surface | `#101211` |
| `frame` | Header, tab row, Duo rail, key bar, iPad sidebar, Home cards, bottom navigation | `#151716` |
| `raised` | Bottom sheets, menus, dialogs, inputs, capsule groups, selected rows, keys | `#1c1f1d` |
| `hairline` | 0.5pt line between elements on the same layer and overlay edges | Foreground 8% |

**The Frame & Canvas Rule:** unite navigation and tools with one `frame` color (top + bottom on phones, top + right rail + bottom on Duo, plus left sidebar on iPad). Content is a `canvas` inset within that frame, with `rounded.canvas` top corners and full width. On iOS, horizontal content insets caused semantic-tree errors when switching tools (observed 2026-11-03). Draw corners in a separate lip above the content without clipping or obscuring content; clipping/masking content containing native views also causes errors. Use one background per region, avoiding a gray toolbar strip.

### Text

`text` for primary text, `text-secondary` for addresses, status, descriptions, and `text-tertiary` for time, counts, and section labels. Establish hierarchy with color and weight, keeping sizes restrained.

### Status & Identity

- **Status colors:** success / warning / danger / conflict, confined to 6pt status dots, error icons, and destructive actions, always accompanied by text or icon.
- **Identity colors** (`identity-*`): distinguish servers using only 8pt dots before names. Exclude red, yellow, and green to prevent status ambiguity (The Identity ≠ Status Rule).
- **Terminal ANSI colors** belong to terminal content alone.

Solarized Light UI error text uses `#c12b29`: 5.34:1 on canvas `#fdf6e3` and 5.57:1 on raised. The former `#dc322f` (4.29:1 on canvas) remains terminal ANSI red. The change affects only ColorScheme.error; identity and other status colors are unchanged.

Nord UI error text uses `#e9a4ac`: 6.17:1 on canvas `#2e3440` and 4.97:1 on raised `#3b4252`. The former `#bf616a` (3.05:1 on canvas) remains ANSI red. This button hierarchy adjustment preserves primary accents and all terminal ANSI values across the three themes.

### Themes

- **Default: Shinphony Dark.** New installations default to it; Follow System remains an option.
- Built-in themes: Shinphony Dark, Nord, **Solarized Light** (the sole built-in light theme). VS Code Light Modern is available via import.
- **Import is a core feature:** accept Moshi v1 JSON (`v / name / mode / colors{background, foreground, cursor, 16 colors, selectionBackground, bold}`), with `.itermcolors` support to follow. Imported palettes supply terminal colors and background/foreground/accent; derive `frame`, `raised`, and `hairline` algorithmically:
  - dark: `frame` = background OKLCH L +0.02, `raised` = L +0.045, `hairline` = foreground 8%.
  - light: `frame` = background L −0.03, `raised` = background L +0.015 (capped at white), `hairline` = foreground 12%.
  - Require an explicit `mode`.
- **Reverse the 256-color grayscale in light themes** for legibility in htop, btop, Neovim status lines, and reverse-video text.
- New themes require 4.5:1 contrast for every normal text/background pair and 3:1 for icons and large text.

## Typography

**UI typeface:** system font (SF Pro on iOS). **Metadata typeface:** system monospaced (`ui-monospace`, SF Mono on iOS) for paths, addresses, ports, times, and session IDs. **Terminal typeface:** selected in Terminal settings, independent of UI type sizes.

| Role | Specification | Usage |
| --- | --- | --- |
| `page-title` | 17 / 600 | Page or panel title (at most one per screen) |
| `title` | 15 / 600 | List row title, current tab, server name |
| `body` | 15 / 400 | Body and button text |
| `secondary` | 13 / 400 | Supporting text, unselected tabs, key labels |
| `caption` | 12 / 400 | Status labels, badges, counts |
| `section-label` | 11 / 600, uppercase, tracking 0.6 | Section labels (`SERVERS`, `RECENT`) using `text-tertiary` |
| `mono-meta` | 12 monospaced | Paths, addresses, times |

**The Quiet Hierarchy Rule:** no UI type above 20pt (except terminal and web content). Establish hierarchy with color, weight, and the contrast of monospaced and proportional type.

All UI text scales with system Dynamic Type. Controls grow with font size (`max(44, fontSize×1.4+16)`). **Never shrink user-selected text to fit a line.** Truncate paths in the middle, retaining the start and final component; truncate names at the end.

## Layout

### Spacing

4 / 8 / 12 / 16 / 24. Horizontal page margins 16 (24 on wide iPad). Space elements within a group by 8 and groups by 16–24. Minimum hit area 44×44, with smaller visible size permitted (36 for icon buttons).

### Workspace navigation (layout based on geometry)

| Layout | Condition | Structure |
| --- | --- | --- |
| compact | Width < 700 | Top row: Home · centered Server ▾ · current tool ▾. Second row: same-server tabs · `+` · `⋯` |
| regular | Width ≥ 700 | First row: Home · server name · inline tool segments. Second row: tabs · `+` · `⋯` |
| sideRail | One side safe area ≥ 60, other 0, top < 30 (Duo outer screen, landscape inner display) | One top row: Server ▾ + tabs. System sidebar column: Home, `+`, `⋯`, then separator and four tools |

- iPad / unfolded Duo: left sidebar contains servers (status and tab count). Title is inactive when sidebar is expanded. If sidebar includes Home, omit duplicate Home in rail.
- **Duo rule:** interactive controls and text must never overlap the hinge (division region). Book posture aligns sidebar width with the hinge's left edge. Laptop posture places content above and actions and keyboard below. Overlays remain wholly on one side of the hinge.
- **Terminal in laptop posture (horizontal hinge):** terminal canvas ends at the upper hinge edge (`HorizontalFoldSplit`). Below the hinge is the Tap to type keyboard area, occupied by the keyboard when visible, with key bar at the bottom. Terminal row count decreases and fullscreen programs such as tmux reflow to the new size.
- When the keyboard is visible, move the entire rail tool group upward or collapse it into current tool + menu to avoid keyboard clipping.

**RECENT (2026-11-27, option A approved):** place `RECENT` at the top of the session switcher sheet (iPhone / folded Duo) and sidebar (iPad / unfolded Duo / desktop, workspace only). Include open tabs across computers excluding the current tab, in Needs you → connected → other order, each sorted by last focus, at most four rows. Hide if fewer than three tabs are open. Row = agent mark · title · time. Second line = status dot and word, connection dot and word, host chip (omit with one computer). With RECENT, open sheet at top; otherwise scroll to current session. Long-press title returns to previous session on any computer; keyboard ⌘[ (macOS / iPad), Alt+← (Windows). ⌘K panel uses the same order. Duo laptop/desktop posture sheet stays below hinge. Tabs remain grouped by computer.

**Terminal selection menu (2026-11-27; refined 2026-12-25):** after Copy, multiline selections offer **Copy as one line** (join wrapped lines, remove continuation indentation and newlines, with no inserted space inside broken words), followed by Select All, Paste, Clean up & copy. If selection contains a recognizable `<hc>` message, include **Read Message** (2026-12-24). Unprotected paste sends newlines as Enter (CR). Consolidate command-output items into `UIEditMenuInteraction` and header `⋯`, removing the separate long-press `UIContextMenuInteraction` on the canvas (2026-12-24). Tapping to dismiss selection clears it (`[.clearSelection]`) without automatically opening the system keyboard (2026-12-25 approval).

**Terminal quick switcher and gestures (2026-12-24; v2 refinement and removal of redundant right-edge swipe approved 2026-12-25):**
- **Left-edge back gesture:** restore native left-edge swipe back in compact stacks / collapsed split view. On iOS 26+, disable fullscreen content swipe back on terminal pages (`interactiveContentPopGestureRecognizer`). Run exit side effects only when gesture commits.
- **Key bar task-switcher entry (tap to morph open, long-press/upward thumb scrubbing; former right-edge swipe entry retired 2026-12-25):**
  - Default position is innermost item in the right fixed key bar (reorderable in KeyBar settings), alongside title tap/long-press and external keyboard `⌘[` / `⌘K`. Tap and long-press 180 ms / upward swipe ≥ 10 pt share the same **Previous-at-bottom (closest to thumb)** mapping, positioning `All Sessions` / `+ New` in the header so the finger does not cross New. Even with only one active session, display the compact empty-state card (Current pinned above, gentle explanation, `All Sessions` & `+ New`). Glass card uses `trailingSafeInset` to avoid Dynamic Island in landscape. Dismiss via backdrop, Current, `Esc`, or release in the cancel zone while scrubbing. On iPad with visible sidebar, keep the button-anchored popover. In Duo laptop posture with horizontal hinge, retain the below-hinge switcher sheet (`M06`).
- **Pinned Current + active filtering + compact 68pt thumbnail rows:** when at least one other switchable active primary workspace exists (exclude confirmed finished, manually disconnected, and unverified old pages at cold start; full history remains in full Switcher), pin a compact Current card on top (incorporating leaf ancestry, tap to dismiss). The Switch to list below uses **68pt horizontal compact cards + right-aligned 80×50pt GPU bottom-cropped thumbnails** (hide thumbnails automatically at AX1–AX5, very narrow width, or short landscape to preserve font size). With only Current, use compact single-session card. Existing `SessionSwitcher` RECENT and Home `Continue Working` rules remain unchanged.
- **Name-First titles:** consistently prioritize session `name` across switcher cards, header, full Switcher, Home, Needs you capsule, and question panel (manual rename → explicit `hc` `name` → task name/space/directory → address). Harnesses such as `Claude / Codex / agy / Pi` become secondary marks with search aliases. Preserve routing, snapshot, and pin identity keys; retain historic titles of uncertain ownership.
- **Preserve reading position during terminal quick switching (`#818` refinement):** key bar quick switcher, long-press title, `⌘[`, and `[↩ Parent]` preserve manual scroll position when returning to an already mounted page that is not following the bottom. Home, push, Needs you, and cold start continue to open at the bottom.
- **Direct push navigation to `blocked` leaves:** verified still-blocked leaf helper alerts open that leaf terminal directly (header subtitle `↳ Parent` and one-tap `[↩ Parent]`). For `done`/`failed` reports with parent tab already open, retain `#913` parent page + Helpers Peek.

**D3 Minimal Dynamic Island, notifications, and zero-polling widgets (approved 2026-12-25):**
- **Independent of App Icon theme:** Live Activity, Dynamic Island, Apple Watch `.small`, Lock Screen Accessory, and Home Screen widgets use the D3 monochrome palette (dark `#212121`/`#2F2F2F`/`#000000` OLED, light `#FFFFFF`/`#F4F4F4`; `>_` and six monochrome agent badges `Cl`/`Cx`/`Ag`/`ds`/`π`/`om` in neutral grays). Semantic colors (Amber / Red / Green) are reserved for status dots and key counts. No Gaussian shadows or looping `.pulse` animation. AOD reduces to a hollow ring and static time.
- **Concurrent session dashboard and privacy fallback:** all new `v2 ContentState` fields use `decodeIfPresent` (`M73` compatibility), `staleDate = 2 h`. Single task uses rich detail (including 2×2 option grid); multiple tasks use concurrent dashboard (at most 3–4 rows + `+N more`). Privacy mode (`preview == "none"`) shows only numeric counts and local host name, with no plaintext detail leakage. Push uses three levels (Name-First title / host and agent subtitle / detail body) and separate `:attention`/`:done` grouping.
- **Zero-polling widgets (`ShinphonyWidgetBundle`):** reuse `TaskActivityExtension` for Lock Screen `circular`/`rectangular`/`inline` and Home Screen `systemSmall`/`systemMedium` (no new `.appex`, no App Group, `PlugIns/*.framework == 0`). Transfer snapshots via shared Keychain `widget.pulse.v1` (≤ 4 KB). Timeline uses strict `.never`; app state changes and background events trigger deduplicated refreshes (`#979` / `M129` zero polling).

**Face ID (2026-11-28):** Settings › Security › Ask again offers Every connection, Once per unlock (default), and Keep unlocked while the app is open (1/4/8/24 h, row displays "Keep unlocked · 4 h"). Each option has a one-line explanation. Weaker options include risk information and require Face ID to select. Restarting app prompts again. Passwords saved with Face ID always prompt. Choose Face ID for a device key at creation only (default on; turning off requires Face ID and displays risk information).

### Home

Section labels such as `SERVERS`, `RECENT` + card grid (two columns on iPhone, single column at large sizes; iPad shows workspaces, servers in sidebar). Cards use real snapshots + provider badge + title + monospace metadata. Without a snapshot, display workspace title and provider without a load-failure-like placeholder.

- **No bottom navigation or Status page** (phone, iPad; desktop see Desktop). Server status appears on cards (dot + text). Host metrics are in server `⋯` → **Server info**. Pull to refresh all servers.
- **Single-page Home (approved 2026-11-16, replacing Agents | Machines):** top to bottom (1) **Needs you** (when present, up to three rows with question text, N more expands); (2) **Continue working** (recent workspace cards); (3) **Computers tree** (computer → project / herdr space / tmux session → session; helpers nested under parent; plain shells folded into Other terminals (n) at computer bottom; idle over 24 hours folded into Older (n)). Expanding tree uses relay snapshots and push without SSH; pull to refresh connects.
- **Home navigation bar:** small title left, `+` (New workspace / Add computer menu when computers exist) and `⋯` right. Omit view switching and Prefer the classic view? prompt. iPad/desktop sidebar = Computers tree (individual rows mark Needs you, without dedicated section); main area = Needs you cards then Continue working. Tree hierarchy: computer row strongest (title + status dot + metadata + `⋯`), project/space row secondary, Other terminals (n) and Older (n) collapsible rows within computer, without uppercase section labels. Computer `⋯` contains the old server-card actions (edit, Server info, Hook).
- Upper-right menu contains **Settings** and **Help & privacy**, each a separate page. Settings gathers all preferences in section labels + Title · Current value › rows (General / Terminal / Voice input / Connection / Notifications / About).

### Session rows in the Computers tree (former Agents list)

See `docs/design/agent_first_layout_20261115.md` §3.
- Group ordering: Needs you (question / approval) → Failed → unread Done → Working → Idle, most recent `since` first within each state. Home's top Needs you section aggregates all computers.
- Row: agent mark (monochrome letter square) · title · status word + relative time; second row directory + host. Unread = leading accent dot + semibold title. Needs you adds one line of question text (≤120 characters). Coarse (mux) status uses only Active / Quiet.
- Unrouted push (computer only): computer name title, Open the session list on second line, no host chip.
- Relay snapshot host rows older than 60 seconds display as of 3m (metaTertiary). At over 24 hours show only Not seen recently · Last seen 1d ago + Open.

### Desktop (macOS / Windows)

> **Retired (2026-12-10 decision):** Shinphony desktop client development has ended. This section is historical, and new work neither follows it nor requires desktop evidence. Other desktop references in this document are likewise historical. Mac / Windows SSH host support continues. See `docs/iterations/iter-20261210-native-ios/desktop_winddown.md`.

Approved 2026-11-11 (`docs/iterations/iter-20261111-1110-desktop/plan.md` D1–D6). macOS and Windows share layout, themes, and components. Platform differences are window chrome, menus and shortcut modifiers (⌘ / Ctrl), system fonts (SF Pro / Segoe UI), and underlying keyboard and IME behavior. Retire the former Windows theme (`_buildWindowsDesktopTheme`) and icon rail. Use `isDesktop` (non-mobile platforms) for layout; Windows-specific checks (`_isWindowsDesktopPlatform()`) are reserved for keyboard, IME, scroll wheel, and diagnostics.

**Desktop density** (`desktop` density provided by inherited scope, mobile default unchanged):

| Role | Mobile | Desktop |
| --- | --- | --- |
| `page-title` | 17 / 600 | 15 / 600 |
| `title` | 15 / 600 | 13 / 600 |
| `body` | 15 / 400 | 13 / 400 |
| `secondary` | 13 / 400 | 12 / 400 |
| `caption`, `mono-meta` | 12 | 11 |
| `section-label` | 11 / 600 uppercase | Unchanged |
| Control height | `max(44, fontSize×1.4+16)` | 28, list rows and inputs 32 |
| Hit area | 44 | At least 24, with hover state on all clickable elements |
| Page margin | 16 / 24 | 20, sidebar interior 12 |

Color and radius tokens, Concentric Corner Rule, and Quiet Hierarchy Rule remain. Derive radii from control height using the same tokens. Terminal font is independent of UI font size. Controls grow with system type without truncation.

**Layout = iPad layout** (2026-11-11 approval: follow iPad behavior first). Desktop shares the iPad (regular width) code and components for Home, sidebar, workspace, tabs, Files, Git, and Web, with only the differences below. Same iPad concepts: **server → workspace → tab**, title Server · Workspace, tab row containing only current workspace tabs, with no cross-server tab strip. Minimum window 900×600.

```
┌───────────────────────────────────────────────────────────────┐
│ ● ● ●                     (transparent native title bar 28, frame fill)
├──────────────┬────────────────────────────────────────────────┤
│ ⌂ Home       │ ⌂ ● Mac mini · Workspace lab   [Terminal Files Git Web] │ First row (as on iPad)
│ SERVERS      │ ui-tmux   build   Shell                    +  ⋯ │ Second row: current workspace tabs
│ ● Mac mini   │                                                │
│   3 tabs ·   │   Terminal / Files / Git / Web                  │
│   Connected  │                                                │
│ ⚙  +         │ 📎  ✎                                      🎙  │ Compact bar: iPad key bar without keys
└──────────────┴────────────────────────────────────────────────┘
```

| Aspect | iPad | Desktop variation |
| --- | --- | --- |
| Density | Mobile | Desktop density (above) |
| Sidebar | Collapsible Home + Servers (rows include N tabs · Connected) | Same content; width 240, draggable 200–320, ⌘\\ collapses. Settings and `+` at bottom. Window title bar supplies the Shinphony title |
| Workspace | Two header rows + content | Same, with `frame` header background connected to the transparent macOS title bar |
| Tabs | Current workspace tabs, long-press to reorder | Same component, direct drag to reorder, hover reveals close, middle-click closes, context menu matches `⋯` |
| Key bar | Modifiers + shortcuts + attachments / Compose / microphone | Remove keys (physical keyboard), retain compact 28pt attachments, Compose, microphone bar. No keyboard toggle, folding keyboard area, or tmux touch scrolling |
| Choosers / dialogs | Bottom sheet on narrow widths, centered on wide | Always centered and content-sized, avoiding full window height |
| Shortcuts, menu bar, ⌘K panel | — | See below |

- **Minimum system version:** macOS 13.0 (from 2026-11-11, minimum target for libghostty-vt 1.0; desktop was unreleased, so no user impact).
- **macOS v1 title bar:** native transparent title bar, height 28, window background themed as `frame`; system handles traffic lights, dragging, and double-click zoom. Windows v1 retains system title bar.
- **Settings:** modal panel within window (⌘, / Ctrl+,), same content as mobile Settings.
- **Three platform checks** (implementation rule): (1) layout and visuals always follow iPad paths, size variations only through `WorkspaceMetrics`; (2) input differences (touch keyboard, long-press drag versus direct drag, hover, context menu, touch scroll) use `isDesktopPlatform()`; (3) Windows-specific checks only for OS behavior (key codes, IME, wheel, diagnostics).

**Pointer interactions**
- Hover uses `WorkspaceControls` fill (`raised` with 4% foreground overlay), no outline or ripple.
- Context menus on terminal, tabs, sidebar and file rows use the same source and items as `⋯`.
- Tooltip gives name and shortcut, e.g. `New tab ⌘T`.
- Files and Git follow iPad (v1 has no additional desktop split).

**Keyboard shortcuts** (macOS ⌘, Windows Ctrl; terminal copy/paste Ctrl+Shift+C / V on Windows). macOS also supplies native menu bar (App, File, Edit, View, Window, Help), matching the table:

| Action | macOS |
| --- | --- |
| New tab / close tab | ⌘T / ⌘W |
| Next / previous tab | ⌘⇧] / ⌘⇧[ |
| Jump to tab N | ⌘1–⌘9 |
| Workspace switcher | ⌘K |
| Settings | ⌘, |
| Collapse sidebar | ⌘\\ |
| Terminal copy / paste | ⌘C / ⌘V (selection rules unchanged) |

## Elevation & Depth

**Flat, layered surfaces.** Depth comes only from canvas → frame → raised and the 0.5pt `hairline`. Shadows are prohibited, except for an extremely subtle shadow on bottom sheets and menus (black 20%, blur 24, y 8). Avoid surface tint or frosted glass for performance and readability; if added later, fall back to opaque with Reduce Transparency. Exception requested 2026-12-06: the Remote Screen key bar and keyboard overlay the image using translucent solid color (`surfaceContainer` about 72%, no blur because the underlying image is live). Keys themselves are opaque for legibility. Reduce Transparency uses solid color.

**Animation:** 160ms ease-out, for UI only (expansion, selection, sheet entry/exit). No terminal output or scrolling animation. Reduce Motion sets duration to 0. Sheet entry uses translation and opacity, with instantaneous exit so the menu action takes effect after dismissal without native-view conflict.

**Animation exception: Needs you capsule (approved 2026-11-16).** This is the sole morphing animation in the app; all others follow the preceding rule.
- One critically damped, non-bouncing spring, approximately 350ms (`ShinMotion.capsule`). Content fades in around one-third of the transformation.
- No blur, glow, looping, or breathing animation (the upload capsule may rotate its ring when progress is indeterminate). Shadows at most menu-level (`raised`).
- Reduce Motion: no morphing or translation, only 160ms fade.
- See Needs you capsule for behavior. Additional morphing animations require user approval.

**Animation exception: quick switcher bookmark entry and button-anchored morph (D5-A simplified E1 & S1+, approved 2026-12-25).**
- **Right-edge entry:** outer `ShinGlass` uses only 2D trailing translation, with all glass ancestors at `alpha = 1`. Apply a single interactive trailing-hinge Y-axis perspective entry (maximum 14°, `m34 = -1/900`) and neutral bookmark spine to the owned foreground stage inside glass. On release, flatten to `CATransform3DIdentity` in 160 ms ease-out. Resting content is fully flat and legible.
- **Key bar button entry (S1+):** keep `glassView.layer.anchorPoint == (0.5, 0.5)` and all glass ancestors at `alpha = 1`. Use button-centered 2D affine `CGAffineTransform` for brief spring expansion (`0.24 s`, falling back to 2D glass translation + foreground scaling if hardware clips). During thumb scrubbing apply restrained lift only to the focused card's owned inner surface (`1.025×` + X-axis tilt `≤ 4°`), leaving hit container unchanged. Haptic sequence: `prepare` → `.rigid(0.65)` unlock → selection with 10pt hysteresis / ≥40ms throttle → `.soft(0.4)` cancel → one `.light(0.85)` commit after confirmed routing.
- No additional external shadows (strictly follow this section), card cascade delays, scroll tilt, looping highlights, or custom Metal shader.
- Reduce Motion (highest priority), Low Power Mode, thermal state `.serious`/`.critical`, and AX1–AX5 fall back to purely 2D entry without perspective or lift (`D5-D`). Hardware validation identifying glass edge clipping or dropped frames also falls back to `D5-D`.

**Animation exception: peer terminal session transitions (approved 2026-12-25, #1041).**
- When switching between terminal peer pages (task manager, quick switcher, `⌘[`, notification, Helper switching, etc., where both `from` and `to` stack entries are terminal pages), replace right-to-left system push with a subtle depth crossfade (`PeerTerminalTransitionAnimator`). `fromView` stays at `alpha = 1` and `.identity`; only `toView` transitions `alpha 0 → 1` and `scale 0.985 → 1.0` through a critically damped spring (`0.20 s`, `dampingRatio = 0.94`, zero horizontal translation). Covers both iPhone and iPad/Duo `.splitView` peer transitions.
- `Home ↔ Terminal` retains native Push/Pop and left-edge swipe back. Reduce Motion uses `0 s` (instant, no scale).
- Zero extra Metal redraws, screenshot readbacks, or new Timer / DisplayLink.

**Needs you capsule** (workspace, all sizes)
- Appears when any session on any host newly enters question / approval state and is neither current foreground session nor while user is on Agents list. Once per session and `since`. Coarse tmux activity never triggers it; herdr-reported blocked counts as Needs you and triggers (2026-11-17 decision, state invariants B4).
- Shape: expand from small dot at top center (safe area bottom) into capsule, agent mark · Claude needs you · title, second line question text (one line, truncated). Maximum width 360pt, `raised` background, `pill` corners. One light impact haptic on appearance. Screen reader announces "<agent> needs you: <question>".
- Tapping opens the session via the same path as notification tap or Agents row. With multiple sessions, display 2 agents need you and open Agents list. Swipe up dismisses immediately.
- After about four seconds of inactivity, shrink into Home button, leaving an accent dot on Home until user views the session or enters Agents list.

**Upload capsule** (2026-11-17, replacing full-width card above key bar)
- Same shape system as Needs you: `raised` background, `pill` corners, 0.5pt outline, menu-level shadow. Horizontally centered 8pt above key bar, content-sized up to 360pt, covering at most the final terminal line.
- Left: thin determinate progress ring (22pt, 2pt stroke, foreground `onSurface`, no accent because microphone already uses sole accent, 2026-11-17 decision). Ring may rotate during preparation/compression when progress cannot be computed (sole permitted looping animation, indeterminate progress, 2026-11-17). Center: primary line `Uploading 2 of 3` (`body` 15/500), secondary line `4.8 of 12 MB` (`mono-meta`); single file uses middle-truncated filename. Right: circular × cancel (28pt visible, 44pt hit), no text button.
- Result: success ring shrinks into checkmark, then entire capsule fades after 0.6s. Cancel removes ring, changes text to `Upload cancelled`, fades after 2s. Failure shows one sentence explaining cause for 2s. Morph via `ShinMotion.capsule`; Reduce Motion fades only.
- No full-width card, edge-aligned linear progress bar, or SnackBar.

**Feedback:** **The No Ripple Rule.** Pressed uses `raised` with 4% foreground overlay. Discrete selection (tool, tab, server) uses `selectionClick` haptic. Typing, scrolling, and terminal output use no haptics.

## Shapes

| Name | Radius | Usage |
| --- | --- | --- |
| `control` | 10 | Buttons, inputs, tabs, keys, selected rows |
| `canvas` | 12 | Canvas corners |
| `card` | 14 | Cards, menus |
| `sheet` | 28 | Top two bottom-sheet corners |
| `pill` | 999 | Capsule groups, segments, badges |

**The Concentric Corner Rule:** where rounded child and parent corners lie close together, derive the child's radius from the parent's radius: `r_inner = r_outer − gap`. This keeps arcs parallel and the gap uniform. Do not independently select the inner radius. Approved 2026-11-10.

- **Applicability:** gap is smaller than parent radius (`gap < r_outer`). When gap ≥ parent radius, child arc lies entirely on the parent's straight edge and inner radius is free (typically 0 or `control`).
- **Only overlapping corners:** bottom sheet `sheet` radius constrains the first child near the top corners. Lower content and list rows keep `control` radius; do not enlarge them to satisfy the formula.
- **Tokens stay fixed:** 10 / 12 / 14 / 28 / 999 are the only radius constants. Derive inner radius without adding tokens.
- **Clipping exposes discrepancies:** when panels or cards use `Clip.antiAlias`, inner fill must be concentric with outer arc to avoid visibly uneven gaps and bulbous inner corners.

Borders are consistently 0.5pt `hairline`. Focus rings alone use 2pt accent. Use a consistent outlined icon set (currently Material Symbols Outlined, uniform stroke width). Sizes: 20 toolbar, 18 inline rows, 16 inside badges.

## Components

All components are implemented in `lib/src/ui/` (dedicated component layer, planned). New code uses these components exclusively. Each requires a 44pt hit area, VoiceOver label and selected state, large text behavior, and disabled appearance (38% opacity).

### Buttons

- **Primary** (`button-primary`): at most one per screen, solid accent background.
- **Secondary** (`button-secondary`): `raised` background, no outline.
- **Text actions** (`button-text`): transparent background, neutral `onSurface` text. Cancel regular, header Save/Done/Next/Insert confirmations weight 600. Preserve 44pt hit areas and discernible disabled/pressed/focus/busy. Genuine external links with explicit link role can use primary; ordinary Cancel is not a link.
- **Action hierarchy:** headers and normal form saves use textual confirmation without rearranging dialog navigation. High-commitment actions in content (Verify/Allow/install/purchase) may retain the single primary. Destructive removal/revocation uses error color and confirmation.
- **Destructive actions:** danger text and secondary confirmation, never first in frequently used menus.
- **Icon buttons:** visible 36, hit 44. Related icons share one capsule (`pill-group`), with no dividers between icons (The Group, Don't Scatter Rule).

### Toolbar (quiet toolbars)

As in key bar, place icons and text directly on frame (or canvas tool row) without background, border, or capsule container. Foreground is body color, disabled 38%. Applies to workspace header (phone current tool, `+`, `⋯`), Terminal / Files / Git / Web on iPad/wide screens, Duo rail, key bar, and Files/Git/Web actions (Browse, refresh, up, `⋯`, Open).

- Tool selection uses `ToolSegmented` in `lib/src/ui/toolbar.dart`. Only selected item has `selectedSurface` capsule fill (height 36) + weight 600. Transition 160ms (0 with Reduce Motion). At large text sizes show icons only.
- Text tool actions (Browse, Open) use text buttons, optionally with icon. High-commitment form confirmation follows Buttons.
- Breadcrumbs: plain text, current folder weight 600; overflow `…` is a plain icon.

### Selection (global)

- Selection = **fill**: `selectedSurface` (whichever of frame and raised is closer to text color + text color 8%; lighter than both in dark themes and darker in light themes, distinguishable on both parent surfaces; 2026-11-10 decision that light theme selection cannot become lighter) + weight 600 + body color. Capsule choices also have checkmark. **No outlines for selection.**
- Unselected: transparent background + `text-secondary`. Tappable capsules may keep a 0.5pt `hairline` to signal interactivity.
- Canonical source: `WorkspaceControls` (`selectedSurface`, `selectionBorder`, `selectionStyle`) and `ToolSegmented`. Avoid per-page hand-coded selection color/border. Theme `secondaryContainer` is `selectedSurface`, inherited by Material components (Chip, ListTile, tonal backgrounds). It must remain distinguishable from raised. ANSI, identity, Git content, recording, and switch states are separate categories.

### Tabs (sessions)

The 1.0.6 folder-tab design: unselected `text-secondary` on transparent background. Selected tab uses **canvas color**, `control` top corners, square lower corners, and extends to the tab row bottom, joining the canvas lip below, with `title` weight. No border, underline, or accent. Left start leaves 12pt for canvas corner so first tab lands on straight edge. Fade masks at scrolling ends rather than hard clipping. Default shell displays `Shell` / `Shell N`; append provider when names coincide.

### Segments / Filters

A capsule row (`segment`, `PillSegment`): unselected transparent + onSurfaceVariant + 0.5pt hairline. Selected `selectedSurface` fill + onSurface + weight 600 + checkmark, no outline (see Selection). Selection must remain visible over raised parent. Preserve selected semantics and disabled/pressed/focus states. Display only available options. Switches, destructive actions, recording, Git content, and identity have separate states.

**This is the only segmented style app-wide** (approved 2026-11-10). Form choices (e.g. Password / SSH Key, appearance, custom action type) use `PillSegment` rows, wrapping at narrow widths without truncating labels. Avoid Material `SegmentedButton`. View switches (tools, Git Changes / History) belong to Toolbar and use `ToolSegmented`.

### Tool Switch

compact uses plain current-tool icon ▾ button + menu. regular uses `ToolSegmented` (no container, selected fill, icons only at large sizes). sideRail uses vertical `ToolSegmented`. `+` and `⋯` are adjacent plain icons (with Home on rail). All three share Toolbar and Selection rules.

**Beta features:** features available to App Store users but still evolving carry Beta in the name where selected (e.g. Screen · Beta), and a small primary-color β badge at bottom-right of icon. No dialogs or banners. Lab (flask badge) is reserved for TestFlight / development experiments and never appears in App Store builds.

### List Rows

At most two lines: first `title` + trailing status dot/text; second `mono-meta` or `secondary` (e.g. `tmux · ~/…/workspace · 1m`). Selected row uses `selectedSurface` fill + weight 600 + trailing checkmark, no accent fill. Spacing separates rows without dividers.

**Multi-select lists** (e.g. terminal toolbar keys) use `CheckRow` (`lib/src/ui/check_row.dart`): whole row is tappable, 44pt, selected means trailing neutral checkmark only. No checkbox (iOS lacks checkboxes and several accent-colored checks violate One Accent Rule), no fill. Approved 2026-11-10.

### Cards

`frame` background, `card` corners, padding 16 (gap 16 ≥ radius 14, so child corners are unconstrained). Selection uses `selectedSurface` fill without outline. Cards are actionable targets.

### Sheets / Menus / Dialogs

- **Sheets:** `raised` background, top `sheet` corners and grabber. Left-aligned `page-title`. Width ≥ 700 uses floating panel (`showAdaptivePanel`), height limit, `card` corners; anchor below triggering button while avoiding its card, otherwise center. Panel manages keyboard avoidance.
- **Menus:** `raised` background, `card` corners, icon + text per item, trailing checkmark for current item. Destructive items grouped separately at bottom. Dismiss without exit animation; apply result after dismissal stabilizes.
- **Task sheets:** independent tasks with title, long scrollable content, and actions (e.g. Terminal Toolbar, Clean up & copy) use `ShinTaskDialog` + `showTaskDialog` (`lib/src/ui/task_dialog.dart`). Narrow = bottom sheet, wide and Duo = centered dialog. Approved 2026-11-10.
- **Dialogs:** for destructive or irreversible confirmation only. Other cases use sheets or inline hints.

Password entry is a focused independent task: page on narrow width, existing subscreen overlay on wide. Top cancel and explicit keyboard dismissal, scrollable content, sole confirmation stays above keyboard. Done/blank area removes focus, temporarily hides keyboard, preserves entered text, and clears on exit. At 320pt with large type, move heading into scrolling body, use short Verify label without shrinking, retain full accessibility action label. Only Scaffold or overlay performs keyboard avoidance once.

**Readable Width:** on wide displays (iPad, unfolded Duo when one side is wide enough), detail/settings pages (Settings, Voice input, Host Enhancements, SSH login, Notifications, App info, and all pages using `ShinSettingsPage`) have centered body maximum `readableWidth` = 640pt, full-width header. Content pages (terminal workspace, Files, Git, Web) and iPad Home are unrestricted. Avoid ad hoc 420 / 520 widths per page. Approved 2026-11-10.

**iPad and iPhone share the same type scale.** iPad uses more width without increasing density. Desktop uses Desktop Density (see Desktop). iPhone Home uses Shinphony header as title, with no duplicate Home in body. iPad retains Home without a header title. Approved 2026-11-10.

Saved connection settings group Connection, SSH login, Notifications, and Hook alongside one another. Terminal Settings Host group opens the same saved connection. Home has no previews-specific title row; Workspace previews is in global App Appearance, preserving the existing hidden preference and cache clearing semantics.

### Inputs

6% translucent text-color background (approximately `raised` on frame; also one step toward text color on raised dialogs or canvas, making it visible against parent, 2026-11-10), no outline, `control` corners. Labels above inputs (`caption`, `text-secondary`), no floating labels. Focus uses 2pt accent ring. Error message below with danger color + icon.

- **Input component** (`ShinTextField` / `ShinField`, `lib/src/ui/shin_text_field.dart`, 2026-11-13): all labeled inputs and dropdowns use it. `labelText` banned in `lib/` (lint R26). Adjacent fields align at top. Fields with and without icons have equal heights (44pt touch, compact row height for pointer).
- **Switch** (`ShinSwitch` / `SwitchRow`, `lib/src/ui/switch_row.dart`): enabled uses theme accent; disabled track uses neutral `onSurfaceVariant` 24% plus fine border, visible on raised panels (changed 2026-12-02 because former `raised` track disappeared against overlays). Whole row tappable.
- **More than five choices** (e.g. language) use Title · Current value › row + selection panel (`showChoiceSheet`), avoiding multi-row capsules. Wrapped capsule rows have spacing 8; sections 24.

### Key Bar (terminal)

Desktop removes keys, retaining compact attachments, Compose, microphone strip (see Desktop). One bar only. Keys use `key`: `raised` background, `secondary` text. Locked modifiers have fine accent border. Left horizontally scrolling keys (default `Keyboard · Esc · Tab · Paste · Ctrl · Alt · Attachments · Arrows and shortcuts · Compose · ⚙`). **Right fixed area holds at most three frequent tools/keys** (default `[Task switcher, Voice, Enter]`, `140 pt`, within thumb reach without displacing `Paste` on the `393 pt` initial viewport). In KeyBar settings, drag (`≡`) to reorder fixed items or move freely between fixed and scrolling areas without preset restrictions. At three fixed items, adding another moves last to beginning of scrolling area. Attachments also remain at Composer left. Microphone is sole highlighted action (accent circle, visible 40). Task switcher and attachments use monochrome `textSecondary`; task switcher adds a small static amber dot only when current host has unread Needs you. Copy previous output is a long-press copy action.

### Status

6pt status dot + `caption` text (`● Connected`, `● Focused`), provider badge (`badge-provider`). Connection status appears on tab or server row, without a dedicated toolbar.

### Workspace Snapshot

Retain the **Snapshot Honesty Rule**: display capture time and clearly indicate hidden, unavailable, or disconnected state. Never present a snapshot as live.

## Do's and Don'ts

### Do:

- **Do** use frame / canvas / raised surfaces to distinguish regions and inset the content canvas within frame.
- **Do** use the accent once per screen; selection uses a raised surface and fine line.
- **Do** group related icons into a single capsule and use neutral raised surfaces and explicit markers for segmented selection.
- **Do** convey secondary information with compact monospaced low-contrast text; middle-truncate paths.
- **Do** accompany status with text or icon and confine identity color to small dots.
- **Do** derive layout from geometry (width, safe area, hinge); keep Duo controls off hinge.
- **Do** derive inner corner radii from outer radii (concentric corners): `r_inner = r_outer − gap`; gap ≥ outer radius is unconstrained.
- **Do** use only `lib/src/ui/` components for new screens; verify VoiceOver, large type, 44pt per component.
- **Do** review screenshots for all UI changes following review process (iPhone, iPad, Duo folded and postures × Shinphony Dark and Solarized Light).

### Don't:

- Do not use an outline for selection (approved 2026-11-10).
- Do not add fill, border, or capsule containers to toolbar buttons, or use solid buttons for tool actions (approved 2026-11-10).

- **Don't** choose arbitrary child corner radii or enlarge sheet/card row corners to satisfy the formula (gap ≥ outer radius is unconstrained).
- **Don't** use ripples, floating label inputs, or default Material Chip / ListTile / NavigationBar appearance (direct use banned in new code).
- **Don't** add a second background within a region (e.g. gray toolbar strip above terminal).
- **Don't** use large accent fill or underline to indicate selection.
- **Don't** use red, yellow, or green for server identity, or color alone for status.
- **Don't** use UI type above 20pt or shrink user font sizes to fit layout.
- **Don't** add decorative shadows, gradients, illustrations, or space-filling panels.
- **Don't** display noisy full temporary paths or raw IDs in UI; place full information in details.
- **Don't** perform actions creating native views during menu dismissal animation.

## 7. Migration (non-normative)

- **Dedicated component layer** `lib/src/ui/`: buttons, icon buttons, capsule groups, tabs, segments, list rows, cards, sheets, menus, dialogs, input appearance, keys, status dots, badges.
- **Retained Material infrastructure:** `TextField` editing/selection/IME, `Scaffold` keyboard avoidance, `Navigator` routing, semantics, Tooltip, localization. Continue using Material infrastructure instead of migrating to Cupertino.
- **Color roles in code** (`WorkspacePalette.colorScheme`, `lib/src/workspace_theme.dart`): `surface` = canvas, `surfaceContainerLow` = frame, `surfaceContainer` (and High / Highest) = raised, `outlineVariant` = hairline, `secondaryContainer` = `selectedSurface` (selection inherited by Material components, also used by `listTileTheme` / `chipTheme`), `primaryContainer` = accent-subtle (only accent block, provider badges). New components use these roles without hardcoded colors.
- **Token constants:** `WorkspaceDesign` (`lib/src/workspace_design.dart`) provides `controlRadius` / `canvasRadius` / `radius` (cards) / `sheetRadius` and `monoMeta(context)`.
- **Identity colors:** automatic assignment cool hues only (`_automaticServerColors`); user-selected server colors remain honored.
- **ThemeData fallback:** until migration completes, configure ThemeData per specification (no ripples, common radii/type/hairlines, default Shinphony Dark) so unmigrated screens remain cohesive.
- **Sequence:** P1 fixes → zoned surfaces and ThemeData → replace each component category (header and tabs → choice panels → key bar → Home → remaining screens). Capture and review screenshots after each step.
