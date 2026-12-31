import ActivityKit
import AppKit
import SwiftUI
import UserNotifications
import WidgetKit

// Shadow SwiftUI.Link on macOS ImageRenderer so QuestionOptions buttons rasterize
// their real styled labels instead of SwiftUI's macOS Link placeholder.
struct Link<Label: View>: View {
  let destination: URL
  let label: () -> Label

  init(destination: URL, @ViewBuilder label: @escaping () -> Label) {
    self.destination = destination
    self.label = label
  }

  var body: some View {
    label()
  }
}

extension D3ActivityPalette {
  static var lockSurfaceAdaptive: Color { D3ActivityPalette.dark.surface }
  static var textPrimaryAdaptive: Color { D3ActivityPalette.dark.textPrimary }
}

@main
struct RenderExtensionsCatalog {
  @MainActor
  static func main() throws {
    guard CommandLine.arguments.count >= 2 else {
      fputs("usage: render_extensions_catalog <output-dir>\n", stderr)
      exit(2)
    }
    let out = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
    try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

    let now = 1_798_171_200
    let recent = Int(Date().timeIntervalSince1970) - 45

    func writePNG<V: View>(
      _ relPath: String,
      _ view: V,
      scheme: ColorScheme = .dark,
      typeSize: DynamicTypeSize = .large,
      aod: Bool = false,
      scale: CGFloat = 3
    ) throws {
      let target = out.appendingPathComponent(relPath)
      try FileManager.default.createDirectory(
        at: target.deletingLastPathComponent(),
        withIntermediateDirectories: true
      )
      let wrapped = view
        .environment(\.colorScheme, scheme)
        .environment(\.dynamicTypeSize, typeSize)
        .environment(\.isLuminanceReduced, aod)
        .environment(\.locale, Locale(identifier: "en_US"))
      let renderer = ImageRenderer(content: wrapped)
      renderer.scale = scale
      guard let image = renderer.cgImage,
            let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
        fatalError("ImageRenderer failed for \(relPath)")
      }
      try data.write(to: target)
      print("\(relPath) \(image.width)x\(image.height)")
    }

    // MARK: - Fixtures

    let singleWorking = TaskActivityAttributes.ContentState(
      status: "working",
      agent: "claude",
      title: "Refactoring widget snapshot codec",
      summary: "Updating bounded UTF-8 truncation rules",
      project: "Shinphony",
      updatedAt: recent
    )

    let question4Opt = TaskActivityAttributes.ContentState(
      status: "attention",
      category: "question",
      agent: "codex",
      title: "Which mailbox should the daily report go to?",
      summary: "1. Work inbox\n2. Personal\n3. Both\n4. Skip today",
      project: "spendflare",
      updatedAt: recent
    )

    let questionReadOnly = TaskActivityAttributes.ContentState(
      status: "attention",
      category: "question",
      agent: "agy",
      title: "Which release track should receive TF 260?",
      summary: "1. Internal beta group\n2. External testers\n3. Hold for review",
      project: "Shinphony",
      updatedAt: recent
    )

    let boardState = TaskActivityAttributes.ContentState(
      status: "attention",
      updatedAt: recent,
      counts: .init(working: 3, attention: 1, failed: 1, completed: 0),
      items: [
        .init(id: "s1", status: "attention", agent: "claude", title: "Approve deploy to staging?", project: "Shinphony", updatedAt: recent),
        .init(id: "s2", status: "failed", agent: "codex", title: "Unit tests failed in AuthKit", project: "AuthKit", updatedAt: recent - 60),
        .init(id: "s3", status: "working", agent: "agy", title: "Refactoring widget snapshot", project: "Shinphony", updatedAt: recent - 180),
        .init(id: "s4", status: "working", agent: "pi", title: "Reviewing PR 1042 diffs", project: "Core", updatedAt: recent - 240),
      ],
      totalCount: 5
    )

    let privateBoardState = TaskActivityAttributes.ContentState(
      status: "attention",
      updatedAt: recent,
      hostRef: "private-ref-opaque-001",
      counts: .init(working: 3, attention: 1, failed: 1, completed: 0),
      totalCount: 5
    )

    let hcLinesState = TaskActivityAttributes.ContentState(
      status: "working",
      agent: "codex",
      project: "Shinphony",
      updatedAt: recent,
      lines: [
        "<hc from='t7 reviewer'>Checks passed on host build.</hc>",
        "<hc from='t8 worker'>Ready for final merge",
        "42 packages, 0 violations",
      ]
    )

    let staleState = TaskActivityAttributes.ContentState(
      status: "working",
      agent: "dsh",
      title: "Build landing page assets",
      project: "fieldnotes",
      updatedAt: recent - 7800
    )

    let answerURL: (Int) -> URL? = { URL(string: "shinphony://activity?host=preview&answer=\($0)") }

    // MARK: - 1. Live Activity — Lock Screen (10 states)

    func lockCard(
      _ host: String,
      _ state: TaskActivityAttributes.ContentState,
      stale: Bool = false,
      answers: Bool = false,
      scheme: ColorScheme = .dark,
      width: CGFloat = 393
    ) -> some View {
      let palette = D3ActivityPalette.resolve(scheme)
      return TaskActivityView(
        host: host,
        state: state,
        stale: stale,
        answerURL: answers ? answerURL : nil
      )
      .frame(width: width, alignment: .leading)
      .background(palette.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
      .overlay {
        RoundedRectangle(cornerRadius: 20, style: .continuous)
          .stroke(palette.hairline, lineWidth: 0.75)
      }
    }

    try writePNG("task-activity-lock-screen/single-working.png",
                 lockCard("Mac mini", singleWorking, scheme: .dark), scheme: .dark)
    try writePNG("task-activity-lock-screen/single-question-4opt.png",
                 lockCard("Mac mini", question4Opt, answers: true, scheme: .dark), scheme: .dark)
    try writePNG("task-activity-lock-screen/single-question-readonly-ax3.png",
                 lockCard("Mac mini", questionReadOnly, answers: true, scheme: .dark), scheme: .dark, typeSize: .accessibility3)
    try writePNG("task-activity-lock-screen/board-3row-dark.png",
                 lockCard("Mac mini", boardState, scheme: .dark), scheme: .dark)
    try writePNG("task-activity-lock-screen/board-3row-light.png",
                 lockCard("Mac mini", boardState, scheme: .light), scheme: .light)
    try writePNG("task-activity-lock-screen/board-3row-ax3.png",
                 lockCard("Mac mini", boardState, scheme: .dark), scheme: .dark, typeSize: .accessibility3)
    try writePNG("task-activity-lock-screen/board-private-dark.png",
                 lockCard("Mac mini", privateBoardState, scheme: .dark), scheme: .dark)
    try writePNG("task-activity-lock-screen/board-private-aod.png",
                 lockCard("Mac mini", privateBoardState, scheme: .dark), scheme: .dark, aod: true)
    try writePNG("task-activity-lock-screen/hc-cleaned-lines.png",
                 lockCard("Mac mini", hcLinesState, scheme: .dark), scheme: .dark)
    try writePNG("task-activity-lock-screen/stale.png",
                 lockCard("Home Lab", staleState, stale: true, scheme: .dark), scheme: .dark)

    // MARK: - 2. Dynamic Island — actual TaskActivityWidget.makeConfiguration() (6 states)

    let config = TaskActivityWidget.makeConfiguration()
    func island(for host: String, state: TaskActivityAttributes.ContentState, stale: Bool = false) -> DynamicIsland {
      let attrs = TaskActivityAttributes(hostId: "preview", hostName: host)
      let ctx = ActivityViewContext(attributes: attrs, state: state, isStale: stale)
      return config.makeIsland(ctx)
    }

    func compactPill(_ island: DynamicIsland) -> some View {
      let keyline = island.keylineTintColor ?? Color.white.opacity(0.20)
      return HStack(spacing: 0) {
        island.compactLeading
        Spacer(minLength: 56)
        island.compactTrailing
      }
      .padding(.horizontal, 12)
      .frame(width: 210, height: 36)
      .background(D3ActivityPalette.islandOLED, in: Capsule())
      .overlay {
        Capsule().stroke(keyline, lineWidth: 1)
      }
      .padding(6)
    }

    func minimalBubble(_ island: DynamicIsland) -> some View {
      let keyline = island.keylineTintColor ?? Color.white.opacity(0.20)
      return ZStack {
        Circle().fill(D3ActivityPalette.islandOLED)
        island.minimal
      }
      .frame(width: 36, height: 36)
      .overlay {
        Circle().stroke(keyline.opacity(0.35), lineWidth: 0.75)
      }
      .padding(4)
    }

    func expandedCard(_ island: DynamicIsland) -> some View {
      let keyline = island.keylineTintColor ?? Color.white.opacity(0.20)
      return VStack(alignment: .leading, spacing: 10) {
        HStack(alignment: .center, spacing: 8) {
          island.expandedLeading
          Spacer(minLength: 8)
          island.expandedTrailing
        }
        island.expandedBottom
      }
      .padding(.horizontal, 18)
      .padding(.vertical, 14)
      .frame(width: 371, alignment: .leading)
      .background(D3ActivityPalette.islandOLED, in: RoundedRectangle(cornerRadius: 34, style: .continuous))
      .overlay {
        RoundedRectangle(cornerRadius: 34, style: .continuous)
          .stroke(keyline, lineWidth: 1)
      }
    }

    let urgentIsland = island(for: "Mac mini", state: boardState)
    let workingIsland = island(for: "Mac mini", state: singleWorking)
    let privateIsland = island(for: "Mac mini", state: privateBoardState)

    try writePNG("task-activity-dynamic-island/compact-urgent.png", compactPill(urgentIsland))
    try writePNG("task-activity-dynamic-island/compact-working.png", compactPill(workingIsland))
    try writePNG("task-activity-dynamic-island/minimal-urgent.png", minimalBubble(urgentIsland))
    try writePNG("task-activity-dynamic-island/expanded-single.png", expandedCard(workingIsland))
    try writePNG("task-activity-dynamic-island/expanded-board.png", expandedCard(urgentIsland))
    try writePNG("task-activity-dynamic-island/expanded-private.png", expandedCard(privateIsland))

    // MARK: - 3. Watch Smart Stack (.small) (3 states)

    func watchCard(
      _ host: String,
      _ state: TaskActivityAttributes.ContentState,
      stale: Bool = false
    ) -> some View {
      TaskActivityWatchView(host: host, state: state, stale: stale)
        .frame(width: 172, height: 68, alignment: .leading)
        .background(D3ActivityPalette.islandOLED, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay {
          RoundedRectangle(cornerRadius: 16, style: .continuous)
            .stroke(Color.white.opacity(0.14), lineWidth: 0.75)
        }
    }

    try writePNG("task-activity-watch-small/watch-board.png", watchCard("Mac mini", boardState))
    try writePNG("task-activity-watch-small/watch-private.png", watchCard("Mac mini", privateBoardState))
    try writePNG("task-activity-watch-small/watch-aod.png", watchCard("Mac mini", boardState), aod: true)

    // MARK: - 4. Host Pulse Widgets — 5 families (15 states)

    let activePulse = WidgetPulseSnapshot(
      updatedAt: now,
      privateMode: false,
      totalWorking: 3,
      totalNeedsYou: 1,
      totalFailed: 1,
      totalCompleted: 0,
      hosts: [
        .init(hostId: "studio", name: "Mac mini", working: 1, needsYou: 1, failed: 0),
        .init(hostId: "book", name: "MacBook", working: 1, needsYou: 0, failed: 1),
        .init(hostId: "lab", name: "Linux lab", working: 1, needsYou: 0, failed: 0),
      ],
      items: [
        .init(id: "one", hostId: "studio", status: "attention", agent: "claude", title: "Review the deployment plan", project: "Example", updatedAt: now - 60),
        .init(id: "two", hostId: "book", status: "failed", agent: "codex", title: "Run the smoke tests", project: nil, updatedAt: now - 180),
        .init(id: "three", hostId: "studio", status: "working", agent: "agy", title: "Update the documentation", project: nil, updatedAt: now - 240),
        .init(id: "four", hostId: "lab", status: "working", agent: "pi", title: "Build the sample project", project: nil, updatedAt: now - 360),
      ]
    )
    var privatePulse = activePulse
    privatePulse.privateMode = true
    privatePulse.items = []
    let emptyPulse = WidgetPulseSnapshot(updatedAt: 0, privateMode: true)
    var workingPulse = activePulse
    workingPulse.totalNeedsYou = 0
    workingPulse.totalFailed = 0
    workingPulse.items = activePulse.items.filter { $0.status == "working" }

    func pulse(
      _ name: String,
      _ surface: HostPulseSurface,
      _ snapshot: WidgetPulseSnapshot,
      scheme: ColorScheme = .dark,
      typeSize: DynamicTypeSize = .large,
      monochrome: Bool = false,
      width: CGFloat,
      height: CGFloat,
      inset: CGFloat = 0
    ) throws {
      let palette = D3ActivityPalette.resolve(scheme)
      let corner: CGFloat = (surface == .circular) ? 29 : ((surface == .medium || surface == .small) ? 20 : 8)
      let view = HostPulseContent(snapshot: snapshot, surface: surface, monochrome: monochrome)
        .padding(inset)
        .frame(width: width, height: height)
        .background(palette.surface, in: RoundedRectangle(cornerRadius: corner, style: .continuous))
      try writePNG("host-pulse-widget/\(name).png", view, scheme: scheme, typeSize: typeSize)
    }

    try pulse("medium-active-dark", .medium, activePulse, scheme: .dark, width: 338, height: 158, inset: 16)
    try pulse("medium-active-light", .medium, activePulse, scheme: .light, width: 338, height: 158, inset: 16)
    try pulse("medium-ax3", .medium, activePulse, scheme: .dark, typeSize: .accessibility3, width: 338, height: 158, inset: 16)
    try pulse("medium-private-dark", .medium, privatePulse, scheme: .dark, width: 338, height: 158, inset: 16)
    try pulse("medium-empty-dark", .medium, emptyPulse, scheme: .dark, width: 338, height: 158, inset: 16)
    try pulse("small-urgent-dark", .small, activePulse, scheme: .dark, width: 158, height: 158, inset: 16)
    try pulse("small-active-light", .small, workingPulse, scheme: .light, width: 158, height: 158, inset: 16)
    try pulse("small-ax3", .small, activePulse, scheme: .dark, typeSize: .accessibility3, width: 158, height: 158, inset: 16)
    try pulse("small-empty-dark", .small, emptyPulse, scheme: .dark, width: 158, height: 158, inset: 16)
    try pulse("rectangular-active", .rectangular, activePulse, monochrome: true, width: 160, height: 70, inset: 4)
    try pulse("rectangular-private", .rectangular, privatePulse, monochrome: true, width: 160, height: 70, inset: 4)
    try pulse("circular-urgent", .circular, activePulse, monochrome: true, width: 58, height: 58)
    try pulse("circular-quiet", .circular, emptyPulse, monochrome: true, width: 58, height: 58)
    try pulse("inline-active", .inline, activePulse, monochrome: true, width: 300, height: 24)
    try pulse("inline-private", .inline, privatePulse, monochrome: true, width: 300, height: 24)

    // MARK: - 5. Notification Service Payload Mock Banners (real NotificationService.project output, 3 states)

    func mockBanner(_ preview: String, fields: [String: Any], label: String) -> some View {
      let projected = NotificationService.project(
        fields,
        hostRef: "ref-opaque-1",
        name: "Mac mini",
        preview: preview
      )
      let palette = D3ActivityPalette.dark
      let urgencyText = projected.interruptionLevel == .timeSensitive ? "TIME SENSITIVE" : "ACTIVE"
      let urgencyColor = projected.interruptionLevel == .timeSensitive ? palette.statusAttention : palette.textTertiary

      return VStack(alignment: .leading, spacing: 6) {
        HStack(alignment: .top, spacing: 11) {
          ZStack {
            RoundedRectangle(cornerRadius: 9, style: .continuous)
              .fill(palette.surfaceRaised)
              .frame(width: 38, height: 38)
            ShinGlyph(palette: palette)
              .frame(width: 20, height: 13)
          }
          .padding(.top, 2)

          VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
              Text(projected.data.title)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(palette.textPrimary)
                .lineLimit(2)
              Spacer(minLength: 6)
              Text("now")
                .font(.system(size: 11))
                .foregroundStyle(palette.textTertiary)
            }
            if !projected.subtitle.isEmpty {
              Text(projected.subtitle)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(palette.textSecondary)
                .lineLimit(1)
            }
            if !projected.data.body.isEmpty {
              Text(projected.data.body)
                .font(.system(size: 13))
                .foregroundStyle(palette.textPrimary.opacity(0.92))
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
            }
          }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(width: 373, alignment: .leading)
        .background(palette.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay {
          RoundedRectangle(cornerRadius: 20, style: .continuous)
            .stroke(palette.hairline, lineWidth: 0.75)
        }

        VStack(alignment: .leading, spacing: 2) {
          HStack(spacing: 8) {
            Text(label)
              .font(.system(size: 10, weight: .medium, design: .monospaced))
              .foregroundStyle(palette.textTertiary)
              .lineLimit(1)
            Spacer(minLength: 4)
            Text(urgencyText)
              .font(.system(size: 9, weight: .bold, design: .monospaced))
              .foregroundStyle(urgencyColor)
              .lineLimit(1)
          }
          HStack(spacing: 8) {
            Text("thread:\(projected.threadIdentifier)")
              .font(.system(size: 10, design: .monospaced))
              .foregroundStyle(palette.textTertiary)
              .lineLimit(1)
            Spacer(minLength: 4)
            Text(String(format: "rel:%.2f", projected.relevanceScore))
              .font(.system(size: 10, design: .monospaced))
              .foregroundStyle(palette.textTertiary)
              .lineLimit(1)
          }
        }
        .padding(.horizontal, 6)
        .frame(width: 373)
      }
      .padding(10)
      .background(Color(red: 0x11 / 255, green: 0x11 / 255, blue: 0x11 / 255))
    }

    try writePNG(
      "notification-service-payload/banner-full-hc.png",
      mockBanner(
        "full",
        fields: [
          "category": "question",
          "title": "<hc from='t7 reviewer'>Approve staging deploy?</hc>",
          "body": "<hc from='t8 worker'>All 42 checks passed. Ready to promote TF 260.</hc>",
          "agent": "codex",
          "project": "Shinphony",
        ],
        label: "MOCK · preview=full"
      )
    )
    try writePNG(
      "notification-service-payload/banner-title-only.png",
      mockBanner(
        "title",
        fields: [
          "category": "question",
          "title": "Mac mini · Approve staging deploy",
          "body": "Sensitive command output",
          "agent": "claude",
          "project": "SecretRepo",
        ],
        label: "MOCK · preview=title"
      )
    )
    try writePNG(
      "notification-service-payload/banner-private-none.png",
      mockBanner(
        "none",
        fields: [
          "category": "question",
          "title": "<hc from='t8 worker'>TopSecretTitle</hc>",
          "body": "TopSecretBody",
          "agent": "claude",
          "project": "SecretRepo",
        ],
        label: "MOCK · preview=none"
      )
    )
  }
}
