#if canImport(UIKit)
import CoreText
import ShinDesign
import ShinL10n
import ShinMarkdown
import UIKit

/// Maps the Mermaid core's semantic colour roles to theme tokens.
struct MermaidPalette {
    let theme: ShinTheme

    func color(_ role: MermaidColorRole) -> ShinColor {
        switch role {
        case .surface: theme.raised
        case .subgraphFill: theme.canvas.withAlpha(theme.isDark ? 0.45 : 0.7)
        case .subgraphStroke: theme.hairline
        case .subgraphTitle: theme.textSecondary
        case .nodeFill: theme.surfaceRaised
        case .nodeStroke: theme.border
        case .nodeText: theme.text
        case .accentFill: theme.info.withAlpha(theme.isDark ? 0.22 : 0.12)
        case .accentStroke: theme.info
        case .accentText: theme.text
        case .edgeStroke: theme.textSecondary.withAlpha(0.75)
        case .edgeArrow: theme.textSecondary
        case .edgeLabelBackground: theme.raised
        case .edgeLabelText: theme.textSecondary
        }
    }
}

/// CoreText measurement and drawing for Mermaid labels; measuring and drawing share one attributed string so a
/// label always fits the box the layout gave it.
struct MermaidTextMeasurer {
    static let weight = UIFont.Weight.medium
    let category: UIContentSizeCategory

    /// Node labels follow `.subheadline` and edge labels `.footnote` at the category, so diagrams scale with text.
    @MainActor
    static func layoutOptions(category: UIContentSizeCategory) -> MermaidLayoutOptions {
        let node = ShinTypography.font(for: .subheadline, category: category).pointSize
        let edge = ShinTypography.font(for: .footnote, category: category).pointSize
        let scale = node / CGFloat(ShinTypography.spec(.subheadline).baseSize)
        return MermaidLayoutOptions(
            fontSize: Float(node), edgeLabelFontSize: Float(edge),
            nodePaddingX: Float(CGFloat(ShinSpacing.md) * scale), nodePaddingY: Float(CGFloat(ShinSpacing.sm) * scale),
            rankGap: Float(44 * scale), nodeGap: Float(28 * scale), maxLabelWidth: Float(200 * scale),
            padding: Float(ShinSpacing.sm))
    }

    static func attributed(_ text: String, fontSize: CGFloat, alignment: CTTextAlignment) -> CFAttributedString {
        let font = UIFont.systemFont(ofSize: max(1, fontSize), weight: weight) as CTFont
        var align = alignment
        var wrap = CTLineBreakMode.byWordWrapping
        let settings = [
            CTParagraphStyleSetting(spec: .alignment, valueSize: MemoryLayout<CTTextAlignment>.size, value: &align),
            CTParagraphStyleSetting(spec: .lineBreakMode, valueSize: MemoryLayout<CTLineBreakMode>.size, value: &wrap),
        ]
        let style = CTParagraphStyleCreate(settings, settings.count)
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTParagraphStyleAttributeName as String): style,
            NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String): true,
        ]
        return NSAttributedString(string: text, attributes: attributes) as CFAttributedString
    }

    static func frameSize(_ framesetter: CTFramesetter, width: CGFloat) -> CGSize {
        CTFramesetterSuggestFrameSizeWithConstraints(
            framesetter, CFRange(location: 0, length: 0), nil,
            CGSize(width: width, height: CGFloat.greatestFiniteMagnitude), nil)
    }

    func measure(_ text: String, fontSize: Float, maxWidth: Float) -> (width: Float, height: Float, lines: Int) {
        let size = CGFloat(fontSize)
        let framesetter = CTFramesetterCreateWithAttributedString(Self.attributed(text, fontSize: size, alignment: .left))
        let limit = maxWidth > 0 ? CGFloat(maxWidth) : CGFloat.greatestFiniteMagnitude
        let suggested = Self.frameSize(framesetter, width: limit)
        let pathWidth = maxWidth > 0 ? limit : ceil(suggested.width) + 1
        let path = CGPath(rect: CGRect(x: 0, y: 0, width: pathWidth, height: ceil(suggested.height) + size), transform: nil)
        let frame = CTFramesetterCreateFrame(framesetter, CFRange(location: 0, length: 0), path, nil)
        let lines = max(1, CFArrayGetCount(CTFrameGetLines(frame)))
        let font = UIFont.systemFont(ofSize: max(1, size), weight: Self.weight)
        let height = max(ceil(suggested.height), ceil(font.lineHeight))
        return (Float(min(ceil(suggested.width), limit)), Float(height), lines)
    }
}

/// Mermaid layouts keyed by source and size category; reuse and theme changes never re-run the C++ layout.
@MainActor
final class MermaidLayoutCache {
    private struct Key: Hashable {
        let code: String
        let category: UIContentSizeCategory
    }

    private var entries: [Key: Result<MermaidDiagram, MermaidLayoutError>] = [:]
    private(set) var layoutRuns = 0

    func layout(_ code: String, category: UIContentSizeCategory) -> Result<MermaidDiagram, MermaidLayoutError> {
        let key = Key(code: code, category: category)
        if let cached = entries[key] { return cached }
        layoutRuns += 1
        let measurer = MermaidTextMeasurer(category: category)
        let result = MermaidLayoutEngine.layout(
            code, options: MermaidTextMeasurer.layoutOptions(category: category),
            measure: { measurer.measure($0, fontSize: $1, maxWidth: $2) })
        if entries.count > 64 { entries.removeAll() }
        entries[key] = result
        return result
    }
}

/// Draws a laid-out Mermaid diagram with CoreGraphics and CoreText, aspect-fit into its bounds.
final class MermaidDiagramView: UIView {
    static let dash: [CGFloat] = [5, 4]

    var theme: ShinTheme {
        didSet { setNeedsDisplay() }
    }

    var diagram: MermaidDiagram? {
        didSet {
            guard diagram != oldValue else { return }
            invalidateIntrinsicContentSize()
            setNeedsDisplay()
        }
    }

    private(set) var drawCount = 0
    private(set) var drawnCommandCount = 0
    var palette: MermaidPalette { MermaidPalette(theme: theme) }

    var naturalSize: CGSize {
        guard let bounds = diagram?.bounds else { return .zero }
        return CGSize(width: ceil(CGFloat(bounds.width)), height: ceil(CGFloat(bounds.height)))
    }

    override var intrinsicContentSize: CGSize { naturalSize }

    init(theme: ShinTheme) {
        self.theme = theme
        super.init(frame: .zero)
        isOpaque = false
        backgroundColor = .clear
        contentMode = .redraw
        isAccessibilityElement = true
        accessibilityTraits = .image
        accessibilityLabel = L10n.Files.mermaidDiagram
        accessibilityIdentifier = "preview.markdown.mermaid.diagram"
    }

    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ rect: CGRect) {
        guard let context = UIGraphicsGetCurrentContext() else { return }
        draw(diagramIn: context)
    }

    func draw(diagramIn context: CGContext) {
        drawCount += 1
        drawnCommandCount = 0
        guard let diagram, diagram.bounds.width > 0, diagram.bounds.height > 0 else { return }
        let natural = CGSize(width: CGFloat(diagram.bounds.width), height: CGFloat(diagram.bounds.height))
        let scale = min(bounds.width / natural.width, bounds.height / natural.height)
        guard scale.isFinite, scale > 0 else { return }
        context.saveGState()
        defer { context.restoreGState() }
        context.translateBy(
            x: (bounds.width - natural.width * scale) / 2 - CGFloat(diagram.bounds.x) * scale,
            y: (bounds.height - natural.height * scale) / 2 - CGFloat(diagram.bounds.y) * scale)
        context.scaleBy(x: scale, y: scale)
        context.setLineCap(.round)
        context.setLineJoin(.round)
        let palette = palette
        for command in diagram.commands {
            if command.role == .surface { drawnCommandCount += 1; continue }
            draw(command, color: palette.color(command.role).uiColor.cgColor, in: context)
            drawnCommandCount += 1
        }
    }

    private func draw(_ command: MermaidCommand, color: CGColor, in context: CGContext) {
        let rect = CGRect(
            x: CGFloat(command.rect.x), y: CGFloat(command.rect.y),
            width: CGFloat(command.rect.width), height: CGFloat(command.rect.height))
        switch command.kind {
        case .fillRoundedRect, .strokeRoundedRect:
            let radius = min(CGFloat(command.radius), min(rect.width, rect.height) / 2)
            let path = CGPath(roundedRect: rect, cornerWidth: max(0, radius), cornerHeight: max(0, radius), transform: nil)
            command.kind == .fillRoundedRect ? fill(path, color, context) : stroke(path, command, color, context)
        case .fillEllipse:
            fill(CGPath(ellipseIn: rect, transform: nil), color, context)
        case .strokeEllipse:
            stroke(CGPath(ellipseIn: rect, transform: nil), command, color, context)
        case .fillPolygon, .strokePolygon, .strokePolyline:
            guard let first = command.points.first else { return }
            let path = CGMutablePath()
            path.move(to: cgPoint(first))
            for point in command.points.dropFirst() { path.addLine(to: cgPoint(point)) }
            if command.kind != .strokePolyline { path.closeSubpath() }
            command.kind == .fillPolygon ? fill(path, color, context) : stroke(path, command, color, context)
        case .strokeCubic:
            guard let first = command.points.first else { return }
            let path = CGMutablePath()
            path.move(to: cgPoint(first))
            var index = 1
            while index + 2 < command.points.count {
                path.addCurve(
                    to: cgPoint(command.points[index + 2]), control1: cgPoint(command.points[index]),
                    control2: cgPoint(command.points[index + 1]))
                index += 3
            }
            stroke(path, command, color, context)
        case .text:
            drawText(command, rect: rect, color: color, in: context)
        }
    }

    private func cgPoint(_ point: MermaidPoint) -> CGPoint { CGPoint(x: CGFloat(point.x), y: CGFloat(point.y)) }

    private func fill(_ path: CGPath, _ color: CGColor, _ context: CGContext) {
        context.addPath(path)
        context.setFillColor(color)
        context.fillPath()
    }

    private func stroke(_ path: CGPath, _ command: MermaidCommand, _ color: CGColor, _ context: CGContext) {
        context.saveGState()
        defer { context.restoreGState() }
        var width = CGFloat(command.lineWidth)
        if width <= 0 { width = command.strokeStyle == .thick ? 1.6 : 1 }
        context.setLineWidth(width)
        if command.strokeStyle == .dashed { context.setLineDash(phase: 0, lengths: Self.dash) }
        context.addPath(path)
        context.setStrokeColor(color)
        context.strokePath()
    }

    private func drawText(_ command: MermaidCommand, rect: CGRect, color: CGColor, in context: CGContext) {
        guard !command.text.isEmpty else { return }
        let alignment: CTTextAlignment = switch command.textAlign {
        case .center: .center
        case .left: .left
        case .right: .right
        }
        let fontSize = CGFloat(command.fontSize > 0 ? command.fontSize : 14)
        let framesetter = CTFramesetterCreateWithAttributedString(
            MermaidTextMeasurer.attributed(command.text, fontSize: fontSize, alignment: alignment))
        let width = ceil(rect.width) + 2
        let suggested = MermaidTextMeasurer.frameSize(framesetter, width: width)
        let originX: CGFloat = switch command.textAlign {
        case .center: rect.midX - width / 2
        case .left: rect.minX
        case .right: rect.maxX - width
        }
        let top = rect.midY - suggested.height / 2
        let frameHeight = ceil(suggested.height) + fontSize
        let path = CGPath(rect: CGRect(x: 0, y: 0, width: width, height: frameHeight), transform: nil)
        let frame = CTFramesetterCreateFrame(framesetter, CFRange(location: 0, length: 0), path, nil)
        context.saveGState()
        defer { context.restoreGState() }
        context.translateBy(x: originX, y: top + frameHeight)
        context.scaleBy(x: 1, y: -1)
        context.textMatrix = .identity
        context.setFillColor(color)
        CTFrameDraw(frame, context)
    }
}
#endif
