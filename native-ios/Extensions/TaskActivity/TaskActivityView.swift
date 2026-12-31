import ActivityKit
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// D3 Monochrome Minimalist palette decoupled from the green App Icon.
/// Semantic colors appear ONLY on status dots, status pills, and Dynamic Island keylines.
struct D3ActivityPalette {
  let surface: Color
  let surfaceRaised: Color
  let surfaceControl: Color
  let hairline: Color
  let textPrimary: Color
  let textSecondary: Color
  let textTertiary: Color
  let statusWorking: Color
  let statusAttention: Color
  let statusFailed: Color
  let statusMuted: Color

  var glyphChevron: Color { textPrimary }
  var glyphCursor: Color { textSecondary }

  static let dark = D3ActivityPalette(
    surface: Color(red: 0x21 / 255, green: 0x21 / 255, blue: 0x21 / 255),
    surfaceRaised: Color(red: 0x2F / 255, green: 0x2F / 255, blue: 0x2F / 255),
    surfaceControl: Color(red: 0x3A / 255, green: 0x3A / 255, blue: 0x3A / 255),
    hairline: Color.white.opacity(0.10),
    textPrimary: Color(red: 0xEC / 255, green: 0xEC / 255, blue: 0xEC / 255),
    textSecondary: Color(red: 0xB4 / 255, green: 0xB4 / 255, blue: 0xB4 / 255),
    textTertiary: Color(red: 0xA3 / 255, green: 0xA3 / 255, blue: 0xA3 / 255),
    statusWorking: Color(red: 0x30 / 255, green: 0xD1 / 255, blue: 0x58 / 255),
    statusAttention: Color(red: 0xF0 / 255, green: 0xB4 / 255, blue: 0x55 / 255),
    statusFailed: Color(red: 0xFF / 255, green: 0x8A / 255, blue: 0x80 / 255),
    statusMuted: Color(red: 0xA3 / 255, green: 0xA3 / 255, blue: 0xA3 / 255)
  )

  static let light = D3ActivityPalette(
    surface: Color.white,
    surfaceRaised: Color(red: 0xF4 / 255, green: 0xF4 / 255, blue: 0xF4 / 255),
    surfaceControl: Color(red: 0xE8 / 255, green: 0xE8 / 255, blue: 0xE8 / 255),
    hairline: Color(red: 0xE5 / 255, green: 0xE5 / 255, blue: 0xE5 / 255),
    textPrimary: Color(red: 0x0D / 255, green: 0x0D / 255, blue: 0x0D / 255),
    textSecondary: Color(red: 0x5D / 255, green: 0x5D / 255, blue: 0x5D / 255),
    textTertiary: Color(red: 0x6E / 255, green: 0x6E / 255, blue: 0x6E / 255),
    statusWorking: Color(red: 0x1F / 255, green: 0x7A / 255, blue: 0x35 / 255),
    statusAttention: Color(red: 0xA3 / 255, green: 0x56 / 255, blue: 0x00 / 255),
    statusFailed: Color(red: 0xC6 / 255, green: 0x28 / 255, blue: 0x28 / 255),
    statusMuted: Color(red: 0x6E / 255, green: 0x6E / 255, blue: 0x6E / 255)
  )

  static let islandOLED = Color.black

  static func resolve(_ colorScheme: ColorScheme) -> D3ActivityPalette {
    colorScheme == .dark ? .dark : .light
  }

  #if canImport(UIKit)
  static var lockSurfaceAdaptive: Color {
    Color(uiColor: UIColor { traits in
      traits.userInterfaceStyle == .dark
        ? UIColor(red: 0x21 / 255, green: 0x21 / 255, blue: 0x21 / 255, alpha: 1)
        : UIColor.white
    })
  }

  static var textPrimaryAdaptive: Color {
    Color(uiColor: UIColor { traits in
      traits.userInterfaceStyle == .dark
        ? UIColor(red: 0xEC / 255, green: 0xEC / 255, blue: 0xEC / 255, alpha: 1)
        : UIColor(red: 0x0D / 255, green: 0x0D / 255, blue: 0x0D / 255, alpha: 1)
    })
  }
  #endif

  func statusColor(for status: String, stale: Bool = false) -> Color {
    if stale { return statusMuted }
    switch status {
    case "working": return statusWorking
    case "attention": return statusAttention
    case "failed": return statusFailed
    default: return statusMuted
    }
  }

  @available(iOS 16.2, *)
  func dominantStatus(for state: TaskActivityAttributes.ContentState, stale: Bool) -> String {
    if stale { return "stale" }
    let c = state.effectiveCounts
    if c.attention > 0 { return "attention" }
    if c.failed > 0 { return "failed" }
    if c.working > 0 { return "working" }
    return state.status
  }

  @available(iOS 16.2, *)
  func keylineColor(for state: TaskActivityAttributes.ContentState, stale: Bool) -> Color {
    if stale { return Color.white.opacity(0.20) }
    let c = state.effectiveCounts
    if c.attention > 0 { return statusAttention }
    if c.failed > 0 { return statusFailed }
    if c.working > 0 { return statusWorking }
    return Color.white.opacity(0.20)
  }
}

/// Neutral monochrome `>_` glyph on the 1024 icon grid:
/// chevron 236,418 → 366,512 → 236,606; cursor 432 → 572 at y 606; stroke 70.
struct ShinGlyph: View {
  var tint: Color = D3ActivityPalette.dark.glyphChevron
  var cursor: Color = D3ActivityPalette.dark.glyphCursor

  init(tint: Color = D3ActivityPalette.dark.glyphChevron, cursor: Color = D3ActivityPalette.dark.glyphCursor) {
    self.tint = tint
    self.cursor = cursor
  }

  init(palette: D3ActivityPalette) {
    self.tint = palette.glyphChevron
    self.cursor = palette.glyphCursor
  }

  var body: some View {
    GeometryReader { geo in
      // Glyph box (stroke included): x 201…607, y 383…641 on the icon grid.
      let s = min(geo.size.width / 406, geo.size.height / 258)
      let ox = (geo.size.width - 406 * s) / 2 - 201 * s
      let oy = (geo.size.height - 258 * s) / 2 - 383 * s
      let p = { (x: CGFloat, y: CGFloat) in CGPoint(x: ox + x * s, y: oy + y * s) }
      let style = StrokeStyle(lineWidth: 70 * s, lineCap: .round, lineJoin: .round)
      ZStack {
        Path { path in
          path.move(to: p(236, 418)); path.addLine(to: p(366, 512)); path.addLine(to: p(236, 606))
        }.stroke(tint, style: style)
        Path { path in
          path.move(to: p(432, 606)); path.addLine(to: p(572, 606))
        }.stroke(cursor, style: style)
      }
    }
    .aspectRatio(406 / 258, contentMode: .fit)
    .accessibilityHidden(true)
  }
}

/// Pure-vector concentric status dot: zero Gaussian shadows, zero looping animations, AOD-safe.
struct D3StatusDot: View {
  let status: String
  var stale: Bool = false
  var palette: D3ActivityPalette = .dark
  var compact: Bool = false
  @Environment(\.isLuminanceReduced) private var isLuminanceReduced

  var body: some View {
    let color = palette.statusColor(for: status, stale: stale)
    let outerSize: CGFloat = compact ? 6 : 8
    let coreSize: CGFloat = compact ? 4 : 5

    ZStack {
      if isLuminanceReduced {
        Circle()
          .stroke(color.opacity(0.75), lineWidth: 1.25)
          .frame(width: outerSize - 1, height: outerSize - 1)
      } else if stale {
        Circle()
          .stroke(palette.textTertiary.opacity(0.55), lineWidth: 1)
          .frame(width: 6, height: 6)
      } else if status == "working" {
        Circle()
          .stroke(color.opacity(0.28), lineWidth: 1)
          .frame(width: outerSize, height: outerSize)
        Circle()
          .fill(color)
          .frame(width: coreSize, height: coreSize)
      } else if status == "attention" {
        Circle()
          .stroke(color.opacity(0.30), lineWidth: 1)
          .frame(width: outerSize, height: outerSize)
        Circle()
          .fill(color)
          .frame(width: coreSize, height: coreSize)
      } else if status == "failed" {
        Circle()
          .fill(color)
          .frame(width: compact ? 5 : 6, height: compact ? 5 : 6)
      } else {
        Circle()
          .stroke(palette.statusMuted.opacity(0.65), lineWidth: 1)
          .frame(width: 6, height: 6)
      }
    }
    .frame(width: outerSize, height: outerSize)
    .accessibilityHidden(true)
  }
}

/// Neutral monochrome monogram tile matching `ShinAgentMarkInfo`.
struct D3AgentMarkTile: View {
  let agent: String?
  var size: CGFloat = 18
  var palette: D3ActivityPalette = .dark

  var body: some View {
    let mark = AgentMark.known(agent)
    ZStack {
      RoundedRectangle(cornerRadius: 5, style: .continuous)
        .fill(palette.surfaceRaised)
      if let mark {
        Text(mark.monogram)
          .font(.system(size: 10, weight: .semibold, design: .monospaced))
          .foregroundStyle(palette.textSecondary)
      } else {
        Image(systemName: "terminal")
          .font(.system(size: 10, weight: .semibold))
          .foregroundStyle(palette.textSecondary)
      }
    }
    .frame(width: size, height: size)
    .accessibilityHidden(true)
  }
}

struct D3StatusPill: View {
  let status: String
  let label: String
  var stale: Bool = false
  var palette: D3ActivityPalette = .dark
  @Environment(\.isLuminanceReduced) private var isLuminanceReduced

  var body: some View {
    let color = palette.statusColor(for: status, stale: stale)
    let textColor: Color = {
      if isLuminanceReduced { return palette.textSecondary }
      if stale { return palette.textTertiary }
      switch status {
      case "working", "attention", "failed": return color
      default: return palette.textSecondary
      }
    }()

    HStack(spacing: 5) {
      D3StatusDot(status: status, stale: stale, palette: palette, compact: true)
      Text(label)
        .font(.caption2.weight(.semibold))
        .monospacedDigit()
        .foregroundStyle(textColor)
        .lineLimit(1)
    }
    .padding(.horizontal, 8)
    .padding(.vertical, 3)
    .background {
      if isLuminanceReduced {
        Capsule().stroke(palette.hairline, lineWidth: 1)
      } else {
        let fill: Color = (!stale && (status == "working" || status == "attention" || status == "failed"))
          ? color.opacity(0.14) : palette.surfaceRaised
        Capsule().fill(fill)
      }
    }
  }
}

@available(iOS 16.2, *)
enum D3ActivityCopy {
  static func shortStatusWord(for status: String, stale: Bool) -> String {
    if stale { return String(localized: "Stale") }
    switch status {
    case "working": return String(localized: "Working")
    case "attention": return String(localized: "Needs you")
    case "failed": return String(localized: "Failed")
    case "completed": return String(localized: "Done")
    case "ended": return String(localized: "Session ended")
    default: return String(localized: "Waiting")
    }
  }

  static func compactRowWord(for status: String) -> String {
    switch status {
    case "attention": return String(localized: "Needs you")
    case "failed": return String(localized: "Failed")
    case "working": return String(localized: "Working")
    case "completed": return String(localized: "Done")
    default: return String(localized: "Waiting")
    }
  }

  static func countsInlineText(_ counts: TaskActivityAttributes.ContentState.SessionCounts) -> String {
    var parts: [String] = []
    if counts.attention > 0 { parts.append(String(localized: "\(String(counts.attention)) needs")) }
    if counts.failed > 0 { parts.append(String(localized: "\(String(counts.failed)) fail")) }
    if counts.working > 0 { parts.append(String(localized: "\(String(counts.working)) run")) }
    if parts.isEmpty {
      return counts.completed > 0 ? String(localized: "Done") : String(localized: "Waiting")
    }
    return parts.joined(separator: " · ")
  }

  static func hasPlaintextItems(_ state: TaskActivityAttributes.ContentState) -> Bool {
    (state.items ?? []).contains { item in
      !(item.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        || !(item.agent ?? "").isEmpty
        || !(item.project ?? "").isEmpty
    }
  }

  static func isPrivateBoard(state: TaskActivityAttributes.ContentState,
                             presentation: TaskActivityAttributes.ContentState.Presentation) -> Bool {
    state.counts != nil
      && !hasPlaintextItems(state)
      && presentation.title.isEmpty
      && presentation.summary.isEmpty
      && presentation.displayLines.isEmpty
  }
}

/// Shared concurrent session rows used by Lock Screen Mode B and Expanded Dynamic Island.
@available(iOS 16.2, *)
struct D3BoardRowsView: View {
  let items: [TaskActivityAttributes.ContentState.SessionItem]
  let stale: Bool
  let palette: D3ActivityPalette
  let maxRows: Int
  @Environment(\.dynamicTypeSize) private var typeSize
  @Environment(\.isLuminanceReduced) private var isLuminanceReduced

  var body: some View {
    let ordered = TaskActivityAttributes.ContentState.stabilizeOrder(previous: [], incoming: items, maxCount: maxRows)
    VStack(alignment: .leading, spacing: 5) {
      ForEach(ordered) { item in
        let isUrgent = !stale && (item.status == "attention" || item.status == "failed")
        let cleaned = TaskActivityAttributes.ContentState.cleanText(
          (item.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines))
        let rowTitle = cleaned.isEmpty ? D3ActivityCopy.compactRowWord(for: item.status) : cleaned
        let statusTextColor: Color = {
          if isLuminanceReduced { return palette.textSecondary }
          return isUrgent ? palette.statusColor(for: item.status, stale: stale) : palette.textTertiary
        }()

        HStack(spacing: 6) {
          D3AgentMarkTile(agent: item.agent, size: 18, palette: palette)
          Text(rowTitle)
            .font(.system(size: 13, weight: isUrgent ? .semibold : .medium))
            .foregroundStyle(isUrgent ? palette.textPrimary : palette.textSecondary)
            .lineLimit(1)
            .truncationMode(.tail)
            .layoutPriority(1)
          Spacer(minLength: 4)
          D3StatusDot(status: item.status, stale: stale, palette: palette, compact: true)
          Text(D3ActivityCopy.compactRowWord(for: item.status))
            .font(.caption2.weight(.medium))
            .foregroundStyle(statusTextColor)
            .lineLimit(1)
          if !typeSize.isAccessibilitySize {
            rowTime(item.updatedAt)
          }
        }
      }
    }
  }

  @ViewBuilder
  private func rowTime(_ updatedAt: Int) -> some View {
    let date = Date(timeIntervalSince1970: TimeInterval(updatedAt))
    if isLuminanceReduced {
      Text(date, style: .time)
        .font(.caption2)
        .monospacedDigit()
        .foregroundStyle(palette.textTertiary)
        .lineLimit(1)
    } else {
      Text(date, style: .relative)
        .font(.caption2)
        .monospacedDigit()
        .foregroundStyle(palette.textTertiary)
        .lineLimit(1)
    }
  }
}

@available(iOS 16.2, *)
struct TaskActivityView: View {
  let host: String
  let state: TaskActivityAttributes.ContentState
  var stale = false
  /// Set on the live surfaces: each option of a question becomes a button.
  var answerURL: ((Int) -> URL?)? = nil
  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.dynamicTypeSize) private var typeSize
  @Environment(\.isLuminanceReduced) private var isLuminanceReduced

  private var palette: D3ActivityPalette { D3ActivityPalette.resolve(colorScheme) }

  var body: some View {
    let presentation = state.presentation(stale: stale, accessibilitySize: typeSize.isAccessibilitySize)
    let isPrivateBoard = D3ActivityCopy.isPrivateBoard(state: state, presentation: presentation)
    let isConcurrentBoard = !isPrivateBoard && state.isBoardMode && D3ActivityCopy.hasPlaintextItems(state)

    Group {
      if isPrivateBoard, let counts = state.counts {
        privateBoardBody(counts: counts)
      } else if isConcurrentBoard {
        concurrentBoardBody
      } else {
        singleSessionBody(presentation: presentation)
      }
    }
    .accessibilityElement(children: .contain)
    .accessibilityHint(stale
      ? String(localized: "Open to check the latest task status.")
      : String(localized: "Open the host workspace."))
  }

  // MARK: - Mode A: Single-Session Rich

  private func singleSessionBody(presentation: TaskActivityAttributes.ContentState.Presentation) -> some View {
    let headline = !presentation.title.isEmpty
      ? presentation.title
      : (stale ? TaskActivityAttributes.ContentState.noRecentUpdate : state.label)
    let pillLabel = D3ActivityCopy.shortStatusWord(for: state.status, stale: stale)

    return VStack(alignment: .leading, spacing: 6) {
      HStack(alignment: .center, spacing: 8) {
        HStack(spacing: 6) {
          ShinGlyph(palette: palette).frame(width: 18, height: 12)
          Text(host)
            .font(.caption.weight(.medium))
            .foregroundStyle(palette.textSecondary)
            .lineLimit(1)
        }
        Spacer(minLength: 8)
        D3StatusPill(status: state.status, label: pillLabel, stale: stale, palette: palette)
      }

      Text(headline)
        .font(.subheadline.weight(.semibold))
        .foregroundStyle(palette.textPrimary)
        .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
        .fixedSize(horizontal: false, vertical: true)

      TaskActivityDetails(state: state, stale: stale, answerURL: answerURL,
                          palette: palette, headlineAlreadyShown: !presentation.title.isEmpty)

      footerRow
    }
    .padding(.horizontal, 16)
    .padding(.vertical, 12)
  }

  // MARK: - Mode B: Multi-Session Concurrent Board (<= 155 pt)

  private var concurrentBoardBody: some View {
    let counts = state.effectiveCounts
    let maxRows = typeSize.isAccessibilitySize ? 2 : 3
    let overflow = state.overflowCount(maxRows: maxRows)

    return VStack(alignment: .leading, spacing: 6) {
      HStack(alignment: .center, spacing: 6) {
        ShinGlyph(palette: palette).frame(width: 18, height: 12)
        Text(host)
          .font(.caption.weight(.medium))
          .foregroundStyle(palette.textSecondary)
          .lineLimit(1)
        Spacer(minLength: 6)
        compactHeaderCounts(counts)
      }

      Rectangle()
        .fill(palette.hairline)
        .frame(height: 0.5)

      D3BoardRowsView(items: state.items ?? [], stale: stale, palette: palette, maxRows: maxRows)

      if typeSize.isAccessibilitySize {
        VStack(alignment: .leading, spacing: 2) {
          if overflow > 0 {
            Text(String(localized: "+\(String(overflow)) more"))
              .font(.caption2.weight(.medium))
              .monospacedDigit()
              .foregroundStyle(palette.textTertiary)
          }
          updateText
            .font(.caption2)
            .foregroundStyle(palette.textTertiary)
        }
      } else {
        HStack(spacing: 6) {
          if overflow > 0 {
            Text(String(localized: "+\(String(overflow)) more"))
              .font(.caption2.weight(.medium))
              .monospacedDigit()
              .foregroundStyle(palette.textTertiary)
              .lineLimit(1)
          }
          Spacer(minLength: 8)
          updateText
            .font(.caption2)
            .foregroundStyle(palette.textTertiary)
        }
      }
    }
    .padding(.horizontal, 14)
    .padding(.vertical, 12)
  }

  @ViewBuilder
  private func compactHeaderCounts(_ counts: TaskActivityAttributes.ContentState.SessionCounts) -> some View {
    if stale {
      D3StatusPill(status: "stale", label: D3ActivityCopy.shortStatusWord(for: "stale", stale: true),
                   stale: true, palette: palette)
    } else {
      HStack(spacing: 6) {
        if counts.attention > 0 {
          countToken(status: "attention", text: String(localized: "\(String(counts.attention)) needs"))
        }
        if counts.failed > 0 {
          countToken(status: "failed", text: String(localized: "\(String(counts.failed)) fail"))
        }
        if counts.working > 0 {
          countToken(status: "working", text: String(localized: "\(String(counts.working)) run"))
        }
        if counts.activeTotal == 0 {
          D3StatusPill(status: state.status, label: D3ActivityCopy.shortStatusWord(for: state.status, stale: false),
                       stale: false, palette: palette)
        }
      }
    }
  }

  private func countToken(status: String, text: String) -> some View {
    HStack(spacing: 3) {
      D3StatusDot(status: status, stale: stale, palette: palette, compact: true)
      Text(text)
        .font(.caption2.weight(.semibold))
        .monospacedDigit()
        .foregroundStyle(palette.textSecondary)
        .lineLimit(1)
    }
  }

  // MARK: - Mode C: Private Mode Board (Numeric Counts Only, 0 Plaintext)

  private func privateBoardBody(counts: TaskActivityAttributes.ContentState.SessionCounts) -> some View {
    let dominant = palette.dominantStatus(for: state, stale: stale)
    let pillText = stale
      ? D3ActivityCopy.shortStatusWord(for: "stale", stale: true)
      : (counts.activeTotal > 0
        ? String(localized: "\(String(counts.activeTotal)) active")
        : D3ActivityCopy.shortStatusWord(for: state.status, stale: false))

    return VStack(alignment: .leading, spacing: 10) {
      HStack(alignment: .center, spacing: 8) {
        HStack(spacing: 6) {
          ShinGlyph(palette: palette).frame(width: 18, height: 12)
          Text(host)
            .font(.caption.weight(.medium))
            .foregroundStyle(palette.textSecondary)
            .lineLimit(1)
        }
        Spacer(minLength: 8)
        D3StatusPill(status: dominant, label: pillText, stale: stale, palette: palette)
      }

      if typeSize.isAccessibilitySize {
        VStack(alignment: .leading, spacing: 6) {
          privateCountColumn(count: counts.attention, status: "attention", label: String(localized: "Needs you"))
          privateCountColumn(count: counts.working, status: "working", label: String(localized: "Working"))
          privateCountColumn(count: counts.failed, status: "failed", label: String(localized: "Failed"))
        }
      } else {
        HStack(spacing: 12) {
          privateCountColumn(count: counts.attention, status: "attention", label: String(localized: "Needs you"))
          privateCountColumn(count: counts.working, status: "working", label: String(localized: "Working"))
          privateCountColumn(count: counts.failed, status: "failed", label: String(localized: "Failed"))
        }
      }

      if typeSize.isAccessibilitySize {
        VStack(alignment: .leading, spacing: 2) {
          Text(String(localized: "Open Shinphony to view details"))
            .font(.caption2)
            .foregroundStyle(palette.textTertiary)
            .fixedSize(horizontal: false, vertical: true)
          updateText
            .font(.caption2)
            .foregroundStyle(palette.textTertiary)
        }
      } else {
        HStack(spacing: 8) {
          Text(String(localized: "Open Shinphony to view details"))
            .font(.caption2)
            .foregroundStyle(palette.textTertiary)
            .lineLimit(1)
          Spacer(minLength: 8)
          updateText
            .font(.caption2)
            .foregroundStyle(palette.textTertiary)
        }
      }
    }
    .padding(.horizontal, 16)
    .padding(.vertical, 14)
  }

  private func privateCountColumn(count: Int, status: String, label: String) -> some View {
    VStack(alignment: .leading, spacing: 2) {
      Text("\(count)")
        .font(.system(size: 22, weight: .bold))
        .monospacedDigit()
        .foregroundStyle(count > 0 ? palette.textPrimary : palette.textTertiary)
      HStack(spacing: 4) {
        D3StatusDot(status: status, stale: stale || count == 0, palette: palette, compact: true)
        Text(label)
          .font(.caption2.weight(.medium))
          .foregroundStyle(count > 0 ? palette.textSecondary : palette.textTertiary)
          .lineLimit(1)
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  // MARK: - Footer & Timestamps

  private var footerRow: some View {
    let mark = AgentMark.known(state.agent)
    let hasAgent = mark != nil || !state.agent.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    let metaParts = [mark?.name, state.project.isEmpty ? nil : state.project].compactMap { $0 }

    return Group {
      if typeSize.isAccessibilitySize {
        VStack(alignment: .leading, spacing: 2) {
          if !metaParts.isEmpty {
            HStack(spacing: 6) {
              if hasAgent { D3AgentMarkTile(agent: state.agent, size: 20, palette: palette) }
              Text(metaParts.joined(separator: " · "))
                .fixedSize(horizontal: false, vertical: true)
            }
          }
          updateText
        }
      } else {
        HStack(spacing: 6) {
          if hasAgent {
            D3AgentMarkTile(agent: state.agent, size: 20, palette: palette)
          }
          if !metaParts.isEmpty {
            Text(metaParts.joined(separator: " · "))
              .lineLimit(1)
          }
          Spacer(minLength: 8)
          updateText
        }
      }
    }
    .font(.caption)
    .foregroundStyle(palette.textTertiary)
  }

  private var updateText: some View {
    Group {
      if stale {
        Text(String(localized: "Open to check"))
      } else if isLuminanceReduced {
        Text(Date(timeIntervalSince1970: TimeInterval(state.updatedAt)), style: .time)
          .monospacedDigit()
          .accessibilityLabel(String(localized: "Updated "))
          .accessibilityValue(Text(Date(timeIntervalSince1970: TimeInterval(state.updatedAt)), style: .time))
      } else {
        Text(Date(timeIntervalSince1970: TimeInterval(state.updatedAt)), style: .relative)
          .monospacedDigit()
          .accessibilityLabel(String(localized: "Updated "))
          .accessibilityValue(Text(Date(timeIntervalSince1970: TimeInterval(state.updatedAt)), style: .relative))
      }
    }
    .lineLimit(1)
  }
}

/// Lock Screen and expanded Dynamic Island render (and speak) the same
/// classified projection. Compact/minimal Island regions only show status.
@available(iOS 16.2, *)
struct TaskActivityDetails: View {
  let state: TaskActivityAttributes.ContentState
  let stale: Bool
  var answerURL: ((Int) -> URL?)? = nil
  var palette: D3ActivityPalette = .dark
  var headlineAlreadyShown: Bool = false
  @Environment(\.dynamicTypeSize) private var typeSize

  var body: some View {
    let presentation = state.presentation(stale: stale, accessibilitySize: typeSize.isAccessibilitySize)
    if !presentation.questionOptions.isEmpty {
      if !headlineAlreadyShown, !presentation.title.isEmpty {
        Text(presentation.title)
          .font(.subheadline.weight(.semibold))
          .foregroundStyle(palette.textPrimary)
          .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
          .fixedSize(horizontal: false, vertical: true)
          .accessibilityLabel(presentation.speechText)
      }
      if presentation.allowsQuickAnswer, let answerURL {
        QuestionOptions(options: presentation.questionOptions, url: answerURL, palette: palette)
      } else {
        VStack(alignment: .leading, spacing: 6) {
          ReadOnlyOptions(options: presentation.questionOptions, palette: palette)
          tapToOpenPill(String(localized: "Open to answer"))
        }
      }
    } else if stale && state.status == "attention" && state.category == "question" {
      tapToOpenPill(String(localized: "Open to check"))
    } else if !presentation.displayLines.isEmpty {
      VStack(alignment: .leading, spacing: 2) {
        ForEach(Array(presentation.displayLines.enumerated()), id: \.offset) { _, line in
          Text(line)
            .font(.system(.caption, design: .monospaced))
            .foregroundStyle(palette.textSecondary)
            .lineLimit(1)
        }
      }
      .accessibilityElement(children: .ignore)
      .accessibilityLabel(presentation.speechText)
    } else if headlineAlreadyShown {
      if !presentation.summary.isEmpty {
        Text(presentation.summary)
          .font(.footnote)
          .foregroundStyle(palette.textSecondary)
          .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
          .fixedSize(horizontal: false, vertical: true)
      }
    } else if !presentation.speechText.isEmpty {
      Text(presentation.speechText)
        .font(.footnote)
        .foregroundStyle(palette.textSecondary)
        .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
    }
  }

  private func tapToOpenPill(_ text: String) -> some View {
    HStack(spacing: 5) {
      Image(systemName: "arrow.up.forward.square")
        .font(.caption2.weight(.semibold))
      Text(text)
        .font(.caption.weight(.medium))
    }
    .foregroundStyle(palette.textSecondary)
    .padding(.horizontal, 10)
    .padding(.vertical, 6)
    .background(palette.surfaceRaised, in: Capsule())
  }
}

/// A question's options as plain lines, for a source whose answer cannot be
/// typed anywhere yet. Same numbering and order as the tappable list, without
/// a control that would promise an action.
struct ReadOnlyOptions: View {
  let options: [String]
  var palette: D3ActivityPalette = .dark
  @Environment(\.dynamicTypeSize) private var typeSize

  var body: some View {
    VStack(alignment: .leading, spacing: 2) {
      ForEach(Array(options.enumerated()), id: \.offset) { index, option in
        Text("\(index + 1). \(option)")
          .font(.footnote)
          .foregroundStyle(palette.textSecondary)
          .lineLimit(typeSize.isAccessibilitySize ? nil : 3)
          .fixedSize(horizontal: false, vertical: true)
      }
    }
  }
}

/// A question's options as buttons; each opens the app, which types the
/// digit into the agent's own pane. 1-2 options use an HStack, 3-4 options
/// use a 2x2 LazyVGrid (`minHeight: 44`), and AX sizes use a single-column VStack.
struct QuestionOptions: View {
  let options: [String]
  let url: (Int) -> URL?
  var palette: D3ActivityPalette = .dark
  @Environment(\.dynamicTypeSize) private var typeSize

  private let twoColumnGrid = [
    GridItem(.flexible(), spacing: 6),
    GridItem(.flexible(), spacing: 6),
  ]

  var body: some View {
    if typeSize.isAccessibilitySize {
      VStack(spacing: 6) {
        ForEach(Array(options.enumerated()), id: \.offset) { index, option in
          optionButton(index: index, option: option)
        }
      }
    } else if options.count <= 2 {
      HStack(spacing: 8) {
        ForEach(Array(options.enumerated()), id: \.offset) { index, option in
          optionButton(index: index, option: option)
        }
      }
    } else {
      LazyVGrid(columns: twoColumnGrid, spacing: 6) {
        ForEach(Array(options.enumerated()), id: \.offset) { index, option in
          optionButton(index: index, option: option)
        }
      }
    }
  }

  @ViewBuilder
  private func optionButton(index: Int, option: String) -> some View {
    if let destination = url(index + 1) {
      Link(destination: destination) {
        HStack(spacing: 6) {
          Text("\(index + 1)")
            .font(.caption2.weight(.semibold))
            .monospacedDigit()
            .foregroundStyle(palette.textTertiary)
            .frame(width: 16, height: 16)
            .background(palette.surfaceControl, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
          Text(option)
            .font(.footnote.weight(.medium))
            .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
            .multilineTextAlignment(.leading)
            .foregroundStyle(palette.textPrimary)
          Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .background(palette.surfaceRaised, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
      }
      .buttonStyle(.plain)
      .tint(palette.textPrimary)
      .accessibilityLabel(String(localized: "Answer \(option)"))
    }
  }
}

/// Dedicated compact 3-line Apple Watch Smart Stack (`.small`) Live Activity layout.
/// Omits option buttons, raw terminal lines, and all plaintext in Private Mode.
@available(iOS 16.2, *)
struct TaskActivityWatchView: View {
  let host: String
  let state: TaskActivityAttributes.ContentState
  var stale: Bool = false
  @Environment(\.isLuminanceReduced) private var isLuminanceReduced

  private let palette = D3ActivityPalette.dark

  var body: some View {
    let presentation = state.presentation(stale: stale, accessibilitySize: false)
    let isPrivateBoard = D3ActivityCopy.isPrivateBoard(state: state, presentation: presentation)
    let isBoard = state.counts != nil || state.isBoardMode
    let topItemTitle: String = {
      if isPrivateBoard { return "" }
      if let items = state.items, !items.isEmpty {
        let ordered = TaskActivityAttributes.ContentState.stabilizeOrder(previous: [], incoming: items, maxCount: 1)
        return TaskActivityAttributes.ContentState.cleanText(
          (ordered.first?.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines))
      }
      return presentation.title
    }()

    VStack(alignment: .leading, spacing: 3) {
      HStack(spacing: 4) {
        ShinGlyph(palette: palette).frame(width: 14, height: 9)
        Text(host)
          .font(.caption2.weight(.medium))
          .foregroundStyle(palette.textSecondary)
          .lineLimit(1)
        Spacer(minLength: 4)
        watchTime
      }

      HStack(spacing: 4) {
        D3StatusDot(status: palette.dominantStatus(for: state, stale: stale), stale: stale,
                    palette: palette, compact: true)
        Text(stale
          ? TaskActivityAttributes.ContentState.noRecentUpdate
          : (isBoard ? D3ActivityCopy.countsInlineText(state.effectiveCounts) : state.label))
          .font(.caption.weight(.semibold))
          .monospacedDigit()
          .foregroundStyle(palette.textPrimary)
          .lineLimit(1)
      }

      if !topItemTitle.isEmpty {
        Text(topItemTitle)
          .font(.caption2)
          .foregroundStyle(palette.textSecondary)
          .lineLimit(1)
      }
    }
    .padding(.horizontal, 10)
    .padding(.vertical, 8)
  }

  @ViewBuilder
  private var watchTime: some View {
    let date = Date(timeIntervalSince1970: TimeInterval(state.updatedAt))
    if stale {
      Text("…")
        .font(.caption2)
        .foregroundStyle(palette.textTertiary)
    } else if isLuminanceReduced {
      Text(date, style: .time)
        .font(.caption2)
        .monospacedDigit()
        .foregroundStyle(palette.textTertiary)
    } else {
      Text(date, style: .relative)
        .font(.caption2)
        .monospacedDigit()
        .foregroundStyle(palette.textTertiary)
    }
  }
}

#if DEBUG && canImport(UIKit)
/// Native render harness: same shipping view, synthetic data, no APNs request.
@available(iOS 16.2, *)
struct TaskActivityPreview: View {
  private let timestamp = Int(Date().timeIntervalSince1970) - 45
  var body: some View {
    NavigationStack {
      ScrollView {
        VStack(alignment: .leading, spacing: 24) {
          Text("Synthetic data · Native ActivityKit view")
            .font(.subheadline).foregroundStyle(.secondary)
          surface("Mac mini", .init(status: "attention", category: "question", agent: "codex",
                                    title: "Which mailbox should the daily report go to?",
                                    summary: "1. Work inbox\n2. Personal\n3. Both\n4. Skip today",
                                    project: "spendflare", updatedAt: timestamp), answers: true)
          surface("Mac mini", .init(
            status: "attention", updatedAt: timestamp,
            counts: .init(working: 3, attention: 1, failed: 1, completed: 0),
            items: [
              .init(id: "s1", status: "attention", agent: "claude", title: "Approve deploy to staging?", project: "Shinphony", updatedAt: timestamp),
              .init(id: "s2", status: "failed", agent: "codex", title: "Unit tests failed in AuthKit", project: "AuthKit", updatedAt: timestamp - 60),
              .init(id: "s3", status: "working", agent: "agy", title: "Refactoring widget snapshot", project: "Shinphony", updatedAt: timestamp - 180),
              .init(id: "s4", status: "working", agent: "pi", title: "Reviewing PR 1042 diffs", project: "Core", updatedAt: timestamp - 240),
            ],
            totalCount: 5))
          surface("Mac mini", .init(
            status: "attention", updatedAt: timestamp, hostRef: "private-ref",
            counts: .init(working: 3, attention: 1, failed: 1, completed: 0),
            totalCount: 5))
          surface("Test host", .init(status: "working", agent: "codex", updatedAt: timestamp,
                                     lines: ["<hc from='t7 reviewer'>Checks passed.</hc>", "<hc from='t8 worker'>Ready"]))
          surface("Mac mini", .init(status: "attention", category: "question", agent: "agy",
                                    title: "Which mailbox should the daily report go to?",
                                    summary: "1. Work inbox\n2. Personal\n3. Both",
                                    project: "spendflare", updatedAt: timestamp), answers: true)
          surface("Home Lab", .init(status: "working", agent: "dsh", title: "Build a landing page", updatedAt: timestamp), stale: true)
        }.padding(20).frame(maxWidth: 540)
          .frame(maxWidth: .infinity)
      }.background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle("Task status preview").navigationBarTitleDisplayMode(.inline)
    }
  }
  private func surface(_ host: String, _ state: TaskActivityAttributes.ContentState, stale: Bool = false, answers: Bool = false) -> some View {
    TaskActivityView(host: host, state: state, stale: stale,
      answerURL: answers ? { URL(string: "shinphony://activity?host=preview&answer=\($0)") } : nil)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(D3ActivityPalette.lockSurfaceAdaptive, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
  }
}
#endif
