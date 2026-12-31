import ActivityKit
import SwiftUI
import WidgetKit

@main
enum TaskActivityExtensionEntryPoint {
  @MainActor
  static func main() {
    #if SHIN_HOST_PULSE_WIDGET
    if #available(iOS 18.0, *) {
      TaskActivityWatchEnabledWidgetBundle.main()
    } else {
      TaskActivityLegacyWidgetBundle.main()
    }
    #else
    if #available(iOS 18.0, *) {
      TaskActivityWatchEnabledWidget.main()
    } else {
      TaskActivityWidget.main()
    }
    #endif
  }
}

#if SHIN_HOST_PULSE_WIDGET
@available(iOS 18.0, *)
struct TaskActivityWatchEnabledWidgetBundle: WidgetBundle {
  var body: some Widget {
    TaskActivityWatchEnabledWidget()
    HostPulseWidget()
  }
}

struct TaskActivityLegacyWidgetBundle: WidgetBundle {
  var body: some Widget {
    TaskActivityWidget()
    HostPulseWidget()
  }
}

#endif

@available(iOS 18.0, *)
struct TaskActivityWatchEnabledWidget: Widget {
  var body: some WidgetConfiguration {
    TaskActivityWidget.makeConfiguration().supplementalActivityFamilies([.small])
  }
}

struct TaskActivityWidget: Widget {
  /// Private mode sends only a hostRef; the name stays on this phone.
  private static func hostName(_ context: ActivityViewContext<TaskActivityAttributes>) -> String {
    PrivateNotificationShared.hostName(context.state.hostRef) ?? context.attributes.hostName
  }

  var body: some WidgetConfiguration {
    Self.makeConfiguration()
  }

  @MainActor
  static func makeConfiguration() -> ActivityConfiguration<TaskActivityAttributes> {
    ActivityConfiguration(for: TaskActivityAttributes.self) { context in
      TaskActivitySurfaceRouter(
        host: Self.hostName(context),
        state: context.state,
        stale: context.isStale,
        answerURL: { context.attributes.url(for: context.state, answer: $0) }
      )
      .activityBackgroundTint(D3ActivityPalette.lockSurfaceAdaptive)
      .activitySystemActionForegroundColor(D3ActivityPalette.textPrimaryAdaptive)
      .widgetURL(context.attributes.url(for: context.state))
    } dynamicIsland: { context in
      let palette = D3ActivityPalette.dark
      let host = Self.hostName(context)
      let state = context.state
      let stale = context.isStale
      let dominant = palette.dominantStatus(for: state, stale: stale)
      let counts = state.effectiveCounts
      let pillLabel: String = {
        if stale { return D3ActivityCopy.shortStatusWord(for: "stale", stale: true) }
        if state.isBoardMode {
          if counts.attention > 0 { return String(localized: "\(String(counts.attention)) needs") }
          if counts.failed > 0 { return String(localized: "\(String(counts.failed)) fail") }
          if counts.working > 0 { return String(localized: "\(String(counts.working)) run") }
        }
        return D3ActivityCopy.shortStatusWord(for: state.status, stale: false)
      }()

      return DynamicIsland {
        DynamicIslandExpandedRegion(.leading) {
          HStack(spacing: 6) {
            ShinGlyph(palette: palette)
              .frame(width: 18, height: 12)
            Text(host)
              .font(.caption.weight(.medium))
              .foregroundStyle(palette.textSecondary)
              .lineLimit(1)
          }
        }
        DynamicIslandExpandedRegion(.trailing) {
          D3StatusPill(status: dominant, label: pillLabel, stale: stale, palette: palette)
        }
        DynamicIslandExpandedRegion(.bottom) {
          DynamicIslandExpandedBottom(
            state: state,
            stale: stale,
            answerURL: { context.attributes.url(for: context.state, answer: $0) }
          )
        }
      } compactLeading: {
        CompactLeadingGlyph(status: dominant, stale: stale, palette: palette)
          .accessibilityLabel(stale ? TaskActivityAttributes.ContentState.noRecentUpdate : state.label)
      } compactTrailing: {
        CompactTrailingBadge(host: host, state: state, stale: stale, palette: palette)
      } minimal: {
        MinimalRingGlyph(status: dominant, stale: stale, palette: palette)
          .accessibilityLabel(stale ? TaskActivityAttributes.ContentState.noRecentUpdate : state.label)
      }
      .keylineTint(palette.keylineColor(for: state, stale: stale))
      .widgetURL(context.attributes.url(for: state))
    }
  }
}

/// Routes `.small` (Apple Watch Smart Stack on iOS 18+) to the compact 3-line Watch view.
@available(iOS 16.2, *)
private struct TaskActivitySurfaceRouter: View {
  let host: String
  let state: TaskActivityAttributes.ContentState
  let stale: Bool
  let answerURL: (Int) -> URL?

  var body: some View {
    if #available(iOS 18.0, *) {
      TaskActivityFamilyRouter(host: host, state: state, stale: stale, answerURL: answerURL)
    } else {
      TaskActivityView(host: host, state: state, stale: stale, answerURL: answerURL)
    }
  }
}

@available(iOS 18.0, *)
private struct TaskActivityFamilyRouter: View {
  let host: String
  let state: TaskActivityAttributes.ContentState
  let stale: Bool
  let answerURL: (Int) -> URL?
  @Environment(\.activityFamily) private var activityFamily

  var body: some View {
    if activityFamily == .small {
      TaskActivityWatchView(host: host, state: state, stale: stale)
    } else {
      TaskActivityView(host: host, state: state, stale: stale, answerURL: answerURL)
    }
  }
}

/// Compact Leading: monochrome `>_` with a 5 pt status cutout dot ringed in pure black OLED.
private struct CompactLeadingGlyph: View {
  let status: String
  let stale: Bool
  let palette: D3ActivityPalette

  var body: some View {
    ZStack(alignment: .bottomTrailing) {
      ShinGlyph(palette: palette)
        .frame(width: 20, height: 13)
      Circle()
        .fill(D3ActivityPalette.islandOLED)
        .frame(width: 8, height: 8)
        .overlay {
          Circle()
            .fill(palette.statusColor(for: status, stale: stale))
            .frame(width: 5, height: 5)
        }
        .offset(x: 3, y: 2)
    }
    .padding(.trailing, 3)
  }
}

/// Compact Trailing: concise `monospacedDigit()` count/status token, zero shadows or looping pulses.
@available(iOS 16.2, *)
private struct CompactTrailingBadge: View {
  let host: String
  let state: TaskActivityAttributes.ContentState
  let stale: Bool
  let palette: D3ActivityPalette

  var body: some View {
    let c = state.effectiveCounts
    Group {
      if stale {
        Text("…")
          .font(.caption.weight(.semibold))
          .foregroundStyle(palette.textTertiary)
          .accessibilityLabel(TaskActivityAttributes.ContentState.noRecentUpdate)
      } else if c.attention > 0 {
        Text("\(c.attention)!")
          .font(.caption.weight(.bold))
          .monospacedDigit()
          .foregroundStyle(palette.statusAttention)
          .accessibilityLabel(String(localized: "Needs you"))
      } else if c.failed > 0 {
        HStack(spacing: 3) {
          D3StatusDot(status: "failed", palette: palette, compact: true)
          Text("\(c.failed)")
            .font(.caption.weight(.bold))
            .monospacedDigit()
            .foregroundStyle(palette.statusFailed)
        }
        .accessibilityLabel(String(localized: "Failed"))
      } else if c.working > 0 {
        HStack(spacing: 3) {
          D3StatusDot(status: "working", palette: palette, compact: true)
          Text("\(c.working)")
            .font(.caption.weight(.semibold))
            .monospacedDigit()
            .foregroundStyle(palette.textPrimary)
        }
        .accessibilityLabel(String(localized: "Running"))
      } else if state.status == "completed" || c.completed > 0 {
        Image(systemName: "checkmark")
          .font(.caption2.weight(.bold))
          .foregroundStyle(palette.textSecondary)
          .accessibilityLabel(String(localized: "Done"))
      } else {
        D3StatusDot(status: state.status, palette: palette, compact: true)
          .accessibilityLabel(String(localized: "Following \(host)"))
      }
    }
    .lineLimit(1)
    .contentTransition(.opacity)
  }
}

/// Minimal: `16×11 pt` monochrome `>_` inside a crisp `1.25 pt` status-colored ring.
private struct MinimalRingGlyph: View {
  let status: String
  let stale: Bool
  let palette: D3ActivityPalette

  var body: some View {
    ZStack {
      Circle()
        .stroke(palette.statusColor(for: status, stale: stale), lineWidth: 1.25)
        .frame(width: 22, height: 22)
      ShinGlyph(palette: palette)
        .frame(width: 14, height: 9)
    }
  }
}

/// Expanded Dynamic Island bottom region: up to 3 concurrent rows, Private count summary,
/// or Name-First single-session details + `[Mark] agent · project` metadata.
@available(iOS 16.2, *)
private struct DynamicIslandExpandedBottom: View {
  let state: TaskActivityAttributes.ContentState
  let stale: Bool
  let answerURL: (Int) -> URL?
  @Environment(\.dynamicTypeSize) private var typeSize
  @Environment(\.isLuminanceReduced) private var isLuminanceReduced

  private let palette = D3ActivityPalette.dark

  var body: some View {
    let presentation = state.presentation(stale: stale, accessibilitySize: typeSize.isAccessibilitySize)
    let isPrivateBoard = D3ActivityCopy.isPrivateBoard(state: state, presentation: presentation)
    let isConcurrentBoard = !isPrivateBoard && state.isBoardMode && D3ActivityCopy.hasPlaintextItems(state)

    VStack(alignment: .leading, spacing: 6) {
      if isPrivateBoard, let counts = state.counts {
        Text(D3ActivityCopy.countsInlineText(counts))
          .font(.subheadline.weight(.semibold))
          .monospacedDigit()
          .foregroundStyle(palette.textPrimary)
          .lineLimit(1)
        HStack(spacing: 6) {
          Text(String(localized: "Open Shinphony to view details"))
            .font(.caption2)
            .foregroundStyle(palette.textTertiary)
            .lineLimit(1)
          Spacer(minLength: 6)
          expandedTime
        }
      } else if isConcurrentBoard {
        let maxRows = typeSize.isAccessibilitySize ? 2 : 3
        let overflow = state.overflowCount(maxRows: maxRows)
        D3BoardRowsView(items: state.items ?? [], stale: stale, palette: palette, maxRows: maxRows)
        HStack(spacing: 6) {
          if overflow > 0 {
            Text(String(localized: "+\(String(overflow)) more"))
              .font(.caption2.weight(.medium))
              .monospacedDigit()
              .foregroundStyle(palette.textTertiary)
              .lineLimit(1)
          }
          Spacer(minLength: 6)
          expandedTime
        }
      } else {
        let headline: String = {
          if stale { return TaskActivityAttributes.ContentState.noRecentUpdate }
          if !presentation.title.isEmpty { return presentation.title }
          if state.status == "waiting" { return String(localized: "Following · waiting for the next task") }
          return state.label
        }()

        Text(headline)
          .font(.subheadline.weight(.semibold))
          .foregroundStyle(palette.textPrimary)
          .lineLimit(2)
          .contentTransition(.opacity)

        TaskActivityDetails(state: state, stale: stale, answerURL: answerURL,
                            palette: palette, headlineAlreadyShown: !presentation.title.isEmpty)

        expandedMetadataRow
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  private var expandedMetadataRow: some View {
    let mark = AgentMark.known(state.agent)
    let hasAgent = mark != nil || !state.agent.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    let metaParts = [mark?.name, state.project.isEmpty ? nil : state.project].compactMap { $0 }

    return HStack(spacing: 6) {
      if hasAgent {
        D3AgentMarkTile(agent: state.agent, size: 18, palette: palette)
      }
      if !metaParts.isEmpty {
        Text(metaParts.joined(separator: " · "))
          .font(.caption2)
          .foregroundStyle(palette.textTertiary)
          .lineLimit(1)
      }
      Spacer(minLength: 6)
      expandedTime
    }
  }

  @ViewBuilder
  private var expandedTime: some View {
    let date = Date(timeIntervalSince1970: TimeInterval(state.updatedAt))
    if stale {
      Text(String(localized: "Open to check"))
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
