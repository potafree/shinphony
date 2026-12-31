import SwiftUI
import WidgetKit

#if os(iOS)
struct HostPulseEntry: TimelineEntry {
  let date: Date
  let snapshot: WidgetPulseSnapshot
}

struct HostPulseProvider: TimelineProvider {
  func placeholder(in context: Context) -> HostPulseEntry {
    let now = Date()
    return HostPulseEntry(date: now, snapshot: .init(
      updatedAt: Int(now.timeIntervalSince1970), privateMode: true,
      totalWorking: 3, totalNeedsYou: 1,
      hosts: [.init(hostId: "preview", name: "Mac", working: 3, needsYou: 1, failed: 0)]))
  }

  private func entry() -> HostPulseEntry {
    let now = Date()
    return HostPulseEntry(date: now, snapshot: WidgetPulseStore.load()
      ?? .init(updatedAt: 0, privateMode: true))
  }

  func getSnapshot(in context: Context, completion: @escaping (HostPulseEntry) -> Void) {
    completion(entry())
  }

  func getTimeline(in context: Context, completion: @escaping (Timeline<HostPulseEntry>) -> Void) {
    completion(Timeline(entries: [entry()], policy: .never))
  }
}

struct HostPulseWidget: Widget {
  var body: some WidgetConfiguration {
    StaticConfiguration(kind: WidgetPulseConstants.widgetKind, provider: HostPulseProvider()) { entry in
      HostPulseWidgetView(snapshot: entry.snapshot)
    }
    .configurationDisplayName(String(localized: "Host pulse"))
    .description(String(localized: "Glance at session activity on your computers."))
    .supportedFamilies([.accessoryCircular, .accessoryRectangular, .accessoryInline, .systemSmall, .systemMedium])
  }
}

private struct HostPulseWidgetView: View {
  let snapshot: WidgetPulseSnapshot
  @Environment(\.widgetFamily) private var family
  @Environment(\.widgetRenderingMode) private var renderingMode

  private var surface: HostPulseSurface {
    switch family {
    case .accessoryCircular: return .circular
    case .accessoryRectangular: return .rectangular
    case .accessoryInline: return .inline
    case .systemMedium: return .medium
    default: return .small
    }
  }

  var body: some View {
    HostPulseContent(snapshot: snapshot, surface: surface, monochrome: renderingMode != .fullColor)
      .containerBackground(for: .widget) {
        renderingMode == .fullColor ? D3ActivityPalette.lockSurfaceAdaptive : Color.clear
      }
      .widgetURL(HostPulseContent.url(host: snapshot.hosts.first?.hostId))
  }
}
#endif

// The same view is rendered offscreen on macOS for Tier A appearance checks.
enum HostPulseSurface {
  case circular, rectangular, inline, small, medium
}

struct HostPulseContent: View {
  let snapshot: WidgetPulseSnapshot
  let surface: HostPulseSurface
  var monochrome = false

  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.dynamicTypeSize) private var typeSize

  private var palette: D3ActivityPalette {
    if monochrome {
      return D3ActivityPalette(surface: .clear, surfaceRaised: .clear, surfaceControl: .clear,
                               hairline: Color.primary.opacity(0.15), textPrimary: .primary,
                               textSecondary: Color.primary.opacity(0.85), textTertiary: Color.primary.opacity(0.75),
                               statusWorking: .primary, statusAttention: .primary, statusFailed: .primary,
                               statusMuted: Color.primary.opacity(0.7))
    }
    return D3ActivityPalette.resolve(colorScheme)
  }

  private func adaptiveFont(_ normal: Font, accessibilitySize: CGFloat, weight: Font.Weight = .regular) -> Font {
    typeSize.isAccessibilitySize ? .system(size: accessibilitySize, weight: weight) : normal
  }

  private var quiet: Bool {
    snapshot.totalNeedsYou == 0 && snapshot.totalWorking == 0 && snapshot.totalFailed == 0 && snapshot.totalCompleted == 0
  }

  private var dominant: String {
    if snapshot.totalNeedsYou > 0 { return "attention" }
    if snapshot.totalFailed > 0 { return "failed" }
    if snapshot.totalWorking > 0 { return "working" }
    return snapshot.totalCompleted > 0 ? "completed" : "quiet"
  }

  private var heroCount: Int {
    switch dominant {
    case "attention": return snapshot.totalNeedsYou
    case "failed": return snapshot.totalFailed
    case "working": return snapshot.totalWorking
    case "completed": return snapshot.totalCompleted
    default: return 0
    }
  }

  private func statusWord(_ status: String) -> String {
    switch status {
    case "attention": return String(localized: "Needs you")
    case "failed": return String(localized: "Failed")
    case "working": return String(localized: "Working")
    case "completed": return String(localized: "Done")
    default: return String(localized: "All quiet")
    }
  }

  static func url(host: String?) -> URL {
    if let host, PrivateNotificationShared.identifier(host) {
      return URL(string: "shinphony://activity?host=\(host)")!
    }
    return URL(string: "shinphony://home")!
  }

  var body: some View {
    Group {
      switch surface {
      case .circular: circular
      case .rectangular: rectangular
      case .inline: inline
      case .small: small
      case .medium: medium
      }
    }
    .foregroundStyle(palette.textPrimary)
    .lineLimit(1)
    .minimumScaleFactor(0.65)
  }

  private var glyph: some View {
    ShinGlyph(palette: palette)
      .frame(width: 20, height: 13)
      .widgetAccentable()
  }

  private func mark(_ agent: String?) -> some View {
    D3AgentMarkTile(agent: agent, size: 18, palette: palette)
      .widgetAccentable()
  }

  private func count(_ value: Int, status: String) -> some View {
    HStack(spacing: 3) {
      D3StatusDot(status: status, palette: palette, compact: true)
      Text(countLabel(value, status: status)).monospacedDigit()
    }
    .foregroundStyle(palette.textSecondary)
    .accessibilityLabel(Text(countLabel(value, status: status)))
  }

  private func countLabel(_ value: Int, status: String) -> String {
    switch status {
    case "attention": return String(localized: "\(String(value)) needs")
    case "failed": return String(localized: "\(String(value)) fail")
    case "working": return String(localized: "\(String(value)) run")
    default: return String(localized: "\(String(value)) done")
    }
  }

  private func summary(needs: Int, failed: Int, working: Int) -> String {
    var parts: [String] = []
    if needs > 0 { parts.append(String(localized: "\(String(needs)) needs")) }
    if failed > 0 { parts.append(String(localized: "\(String(failed)) fail")) }
    if working > 0 { parts.append(String(localized: "\(String(working)) working")) }
    return parts.isEmpty ? String(localized: "All quiet") : parts.joined(separator: " · ")
  }

  private var countsText: String {
    if dominant == "completed" { return countLabel(snapshot.totalCompleted, status: "completed") }
    return summary(needs: snapshot.totalNeedsYou, failed: snapshot.totalFailed, working: snapshot.totalWorking)
  }

  private var secondaryCounts: String {
    [("attention", snapshot.totalNeedsYou), ("failed", snapshot.totalFailed),
     ("working", snapshot.totalWorking), ("completed", snapshot.totalCompleted)]
      .filter { $0.0 != dominant && $0.1 > 0 }
      .map { countLabel($0.1, status: $0.0) }.joined(separator: " · ")
  }

  private var total: Int {
    [snapshot.totalNeedsYou, snapshot.totalFailed, snapshot.totalWorking, snapshot.totalCompleted]
      .reduce(0) { sum, next in sum.addingReportingOverflow(next).overflow ? Int.max : sum + next }
  }

  private var timestamp: String {
    guard snapshot.updatedAt > 0 else { return String(localized: "No recent update") }
    return Date(timeIntervalSince1970: TimeInterval(snapshot.updatedAt)).formatted(date: .omitted, time: .shortened)
  }

  private var updated: some View {
    Text(String(localized: "Updated ") + timestamp)
      .font(adaptiveFont(.caption2, accessibilitySize: 13))
      .foregroundStyle(palette.textTertiary)
      .monospacedDigit()
  }

  private var hostTitle: String {
    snapshot.hosts.first?.name ?? String(localized: "Sessions")
  }

  private var circular: some View {
    ZStack(alignment: .bottomTrailing) {
      Circle()
        .stroke(palette.statusColor(for: dominant), lineWidth: 1.5)
        .padding(4)
      ShinGlyph(palette: palette)
        .frame(width: 22, height: 15)
        .offset(x: quiet ? 0 : -2, y: quiet ? 0 : -3)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .widgetAccentable()
      Group {
        if quiet {
          D3StatusDot(status: "quiet", palette: palette)
        } else {
          Text(String(heroCount))
            .font(.caption.weight(.bold))
            .monospacedDigit()
            .padding(1)
        }
      }
      .padding(11)
    }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(Text(quiet ? statusWord(dominant) : countLabel(heroCount, status: dominant)))
  }

  private var rectangular: some View {
    VStack(alignment: .leading, spacing: 3) {
      HStack(spacing: 5) {
        glyph
        Text(hostTitle).font(adaptiveFont(.caption.weight(.semibold), accessibilitySize: 16, weight: .semibold))
        Spacer(minLength: 4)
        Text(timestamp).font(.caption2).foregroundStyle(palette.textTertiary)
      }
      HStack(spacing: 6) {
        if snapshot.totalNeedsYou > 0 { count(snapshot.totalNeedsYou, status: "attention") }
        if snapshot.totalFailed > 0 { count(snapshot.totalFailed, status: "failed") }
        if snapshot.totalWorking > 0 { count(snapshot.totalWorking, status: "working") }
        if dominant == "completed" || quiet { Text(countsText) }
      }
      .font(.caption.weight(.semibold))
      if !snapshot.privateMode, let item = snapshot.items.first {
        HStack(spacing: 5) {
          mark(item.agent)
          Text(item.title).font(.caption2)
        }
        .privacySensitive()
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
  }

  private var inline: some View {
    let text = quiet ? statusWord(dominant) : countsText
    let host = !snapshot.privateMode && snapshot.totalNeedsYou == 0 && snapshot.totalFailed == 0
      && snapshot.totalWorking > 0 ? snapshot.hosts.first?.name : nil
    return Text(">_ " + [text, host].compactMap { $0 }.joined(separator: " · "))
      .monospacedDigit()
  }

  private var small: some View {
    VStack(alignment: .leading, spacing: 4) {
      HStack(spacing: 5) {
        glyph
        Text(hostTitle).font(adaptiveFont(.caption.weight(.semibold), accessibilitySize: 16, weight: .semibold))
        Spacer(minLength: 0)
        D3StatusDot(status: dominant, palette: palette)
      }
      Spacer(minLength: 2)
      if quiet {
        Text(String(localized: "All quiet")).font(.title3.bold())
        Text(String(localized: "No active sessions")).font(.caption)
          .foregroundStyle(palette.textSecondary)
      } else {
        Text(String(heroCount))
          .font(.system(size: 32, weight: .bold))
          .monospacedDigit()
        Text(statusWord(dominant)).font(adaptiveFont(.subheadline.weight(.semibold), accessibilitySize: 19, weight: .semibold))
        if total > heroCount {
          Text(secondaryCounts).font(adaptiveFont(.caption2, accessibilitySize: 13)).foregroundStyle(palette.textSecondary)
        }
      }
      Spacer(minLength: 2)
      if snapshot.updatedAt > 0 { updated }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
  }

  private var medium: some View {
    VStack(alignment: .leading, spacing: 4) {
      ViewThatFits(in: .horizontal) {
        HStack(spacing: 5) {
          heading
          Spacer(minLength: 4)
          if !quiet { countTrio }
        }
        VStack(alignment: .leading, spacing: 3) {
          heading
          if !quiet { countTrio }
        }
      }
      if quiet {
        Spacer()
        Text(String(localized: "All quiet")).font(.title3.bold())
        Text(String(localized: "No active sessions")).font(.caption)
          .foregroundStyle(palette.textSecondary)
        Spacer()
      } else if snapshot.privateMode {
        let shown = snapshot.hosts.prefix(typeSize.isAccessibilitySize ? 2 : 3)
        ForEach(Array(shown), id: \.hostId) { host in
          pulseLink(host: host.hostId) {
            HStack(spacing: 5) {
              Text(host.name).font(.caption.weight(.semibold))
              Spacer(minLength: 4)
              HStack(spacing: 5) {
                if host.needsYou > 0 { count(host.needsYou, status: "attention") }
                if host.failed > 0 { count(host.failed, status: "failed") }
                if host.working > 0 { count(host.working, status: "working") }
                if host.needsYou == 0 && host.failed == 0 && host.working == 0 {
                  Text(String(localized: "All quiet"))
                }
              }
              .font(.caption2)
            }
          }
          .foregroundStyle(palette.textPrimary)
        }
        Spacer(minLength: 0)
      } else {
        let shown = snapshot.items.prefix(typeSize.isAccessibilitySize ? 2 : 4)
        ForEach(Array(shown)) { item in
          pulseLink(host: item.hostId) { itemRow(item) }
            .foregroundStyle(palette.textPrimary)
        }
        Spacer(minLength: 0)
        let overflow = total - shown.count
        if overflow > 0 {
          Text(String(localized: "+\(String(overflow)) more"))
            .font(adaptiveFont(.caption2, accessibilitySize: 13))
            .foregroundStyle(palette.textTertiary)
            .monospacedDigit()
        }
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
  }

  @ViewBuilder
  private func pulseLink<Content: View>(host: String, @ViewBuilder content: () -> Content) -> some View {
    #if os(iOS)
    Link(destination: Self.url(host: host), label: content)
    #else
    // ImageRenderer can draw the row but cannot rasterize a native Link.
    content()
    #endif
  }

  private var heading: some View {
    HStack(spacing: 5) {
      glyph
      Text(String(localized: "Sessions")).font(adaptiveFont(.subheadline.weight(.semibold), accessibilitySize: 18, weight: .semibold))
    }
  }

  private var countTrio: some View {
    HStack(spacing: 9) {
      count(snapshot.totalNeedsYou, status: "attention")
      count(snapshot.totalFailed, status: "failed")
      count(snapshot.totalWorking, status: "working")
    }
    .font(adaptiveFont(.caption.weight(.semibold), accessibilitySize: 13, weight: .semibold))
  }

  private func itemRow(_ item: WidgetPulseSnapshot.PulseItem) -> some View {
    HStack(spacing: 5) {
      mark(item.agent)
      Text(item.title).font(adaptiveFont(.caption.weight(.medium), accessibilitySize: 16, weight: .medium))
      Spacer(minLength: 3)
      D3StatusDot(status: item.status, palette: palette, compact: true)
      Text(statusWord(item.status))
        .font(adaptiveFont(.caption2, accessibilitySize: 13))
        .foregroundStyle(palette.textSecondary)
      if item.updatedAt > 0 && !typeSize.isAccessibilitySize {
        Text(Date(timeIntervalSince1970: TimeInterval(item.updatedAt)).formatted(date: .omitted, time: .shortened))
          .font(.caption2)
          .monospacedDigit()
          .foregroundStyle(palette.textTertiary)
      }
    }
    .privacySensitive()
  }
}
