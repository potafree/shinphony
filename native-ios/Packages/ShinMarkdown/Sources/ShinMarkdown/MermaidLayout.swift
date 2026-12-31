import CMermaid

public enum MermaidColorRole: Int32, Sendable, Equatable, CaseIterable {
    case surface, subgraphFill, subgraphStroke, subgraphTitle
    case nodeFill, nodeStroke, nodeText
    case accentFill, accentStroke, accentText
    case edgeStroke, edgeArrow, edgeLabelBackground, edgeLabelText
}

public enum MermaidStrokeStyle: Int32, Sendable, Equatable, CaseIterable {
    case solid, dashed, thick
}

public enum MermaidTextAlign: Int32, Sendable, Equatable, CaseIterable {
    case center, left, right
}

public struct MermaidPoint: Sendable, Equatable {
    public var x: Float
    public var y: Float

    public init(x: Float, y: Float) {
        self.x = x
        self.y = y
    }
}

public struct MermaidRect: Sendable, Equatable {
    public var x: Float
    public var y: Float
    public var width: Float
    public var height: Float

    public init(x: Float, y: Float, width: Float, height: Float) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    public var maxX: Float { x + width }
    public var maxY: Float { y + height }

    public func intersects(_ other: MermaidRect) -> Bool {
        x < other.maxX && other.x < maxX && y < other.maxY && other.y < maxY
    }

    public func contains(_ other: MermaidRect, tolerance: Float = 0.01) -> Bool {
        other.x >= x - tolerance && other.y >= y - tolerance
            && other.maxX <= maxX + tolerance && other.maxY <= maxY + tolerance
    }
}

public struct MermaidCommand: Sendable, Equatable {
    public enum Kind: Int32, Sendable, Equatable, CaseIterable {
        case fillRoundedRect, strokeRoundedRect, fillPolygon, strokePolygon
        case fillEllipse, strokeEllipse, strokePolyline, strokeCubic, text
    }

    public var kind: Kind
    public var role: MermaidColorRole
    public var strokeStyle: MermaidStrokeStyle
    public var textAlign: MermaidTextAlign
    public var rect: MermaidRect
    public var radius: Float
    public var lineWidth: Float
    public var fontSize: Float
    public var points: [MermaidPoint]
    public var text: String

    public init(
        kind: Kind, role: MermaidColorRole, strokeStyle: MermaidStrokeStyle = .solid,
        textAlign: MermaidTextAlign = .center, rect: MermaidRect = .init(x: 0, y: 0, width: 0, height: 0),
        radius: Float = 0, lineWidth: Float = 0, fontSize: Float = 0, points: [MermaidPoint] = [], text: String = ""
    ) {
        self.kind = kind
        self.role = role
        self.strokeStyle = strokeStyle
        self.textAlign = textAlign
        self.rect = rect
        self.radius = radius
        self.lineWidth = lineWidth
        self.fontSize = fontSize
        self.points = points
        self.text = text
    }
}

public struct MermaidDiagram: Sendable, Equatable {
    public var bounds: MermaidRect
    public var commands: [MermaidCommand]
    public var nodeCount: Int
    public var edgeCount: Int

    public init(bounds: MermaidRect, commands: [MermaidCommand], nodeCount: Int, edgeCount: Int) {
        self.bounds = bounds
        self.commands = commands
        self.nodeCount = nodeCount
        self.edgeCount = edgeCount
    }
}

public struct MermaidLayoutOptions: Sendable, Equatable {
    public var fontSize: Float
    public var edgeLabelFontSize: Float
    public var nodePaddingX: Float
    public var nodePaddingY: Float
    public var rankGap: Float
    public var nodeGap: Float
    public var maxLabelWidth: Float
    public var padding: Float

    public init(
        fontSize: Float = 14, edgeLabelFontSize: Float = 12, nodePaddingX: Float = 12, nodePaddingY: Float = 8,
        rankGap: Float = 44, nodeGap: Float = 28, maxLabelWidth: Float = 200, padding: Float = 8
    ) {
        self.fontSize = fontSize
        self.edgeLabelFontSize = edgeLabelFontSize
        self.nodePaddingX = nodePaddingX
        self.nodePaddingY = nodePaddingY
        self.rankGap = rankGap
        self.nodeGap = nodeGap
        self.maxLabelWidth = maxLabelWidth
        self.padding = padding
    }
}

public enum MermaidLayoutError: Error, Sendable, Equatable {
    case unsupportedDiagram(String)
    case parseError(String)
}

public enum MermaidLayoutEngine {
    public typealias Measure = (_ text: String, _ fontSize: Float, _ maxWidth: Float) -> (
        width: Float, height: Float, lines: Int
    )

    private final class MeasureBox {
        let measure: Measure
        init(_ measure: @escaping Measure) { self.measure = measure }
    }

    public static func layout(
        _ source: String, options: MermaidLayoutOptions = .init(), measure: Measure? = nil
    ) -> Result<MermaidDiagram, MermaidLayoutError> {
        var source = source
        let box = measure.map(MeasureBox.init)
        return source.withUTF8 { buffer in
            withExtendedLifetime(box) {
                var opts = MMOptions(
                    measure: nil, measure_ctx: nil, font_size: options.fontSize,
                    edge_label_font_size: options.edgeLabelFontSize, node_padding_x: options.nodePaddingX,
                    node_padding_y: options.nodePaddingY, rank_gap: options.rankGap, node_gap: options.nodeGap,
                    max_label_width: options.maxLabelWidth, padding: options.padding)
                if let box {
                    opts.measure_ctx = Unmanaged.passUnretained(box).toOpaque()
                    opts.measure = { ctx, utf8, length, fontSize, maxWidth, outWidth, outHeight in
                        guard let ctx, let utf8, length >= 0 else { return 0 }
                        let box = Unmanaged<MeasureBox>.fromOpaque(ctx).takeUnretainedValue()
                        let bytes = UnsafeRawBufferPointer(start: utf8, count: Int(length))
                        let size = box.measure(String(decoding: bytes, as: UTF8.self), fontSize, maxWidth)
                        outWidth?.pointee = size.width
                        outHeight?.pointee = size.height
                        return Int32(clamping: size.lines)
                    }
                }
                let base = buffer.baseAddress.map { UnsafeRawPointer($0).assumingMemoryBound(to: CChar.self) }
                guard let list = mm_layout(base, Int32(clamping: buffer.count), &opts) else {
                    return .failure(.parseError("layout failed"))
                }
                defer { mm_drawlist_free(list) }
                return diagram(from: list)
            }
        }
    }

    private static func diagram(from list: OpaquePointer) -> Result<MermaidDiagram, MermaidLayoutError> {
        switch mm_drawlist_status(list) {
        case Int32(MM_STATUS_OK.rawValue):
            break
        case Int32(MM_STATUS_UNSUPPORTED_DIAGRAM.rawValue):
            return .failure(.unsupportedDiagram(String(cString: mm_drawlist_unsupported_kind(list))))
        default:
            return .failure(.parseError(String(cString: mm_drawlist_error(list))))
        }
        let count = Int(mm_drawlist_command_count(list))
        let pointCount = Int(mm_drawlist_point_count(list))
        let textCount = Int(mm_drawlist_text_len(list))
        let raw = UnsafeBufferPointer(start: mm_drawlist_commands(list), count: count)
        let points = UnsafeBufferPointer(start: mm_drawlist_points(list), count: pointCount)
        let text = UnsafeRawBufferPointer(start: mm_drawlist_text(list), count: textCount)
        var commands: [MermaidCommand] = []
        commands.reserveCapacity(count)
        for command in raw {
            guard let kind = MermaidCommand.Kind(rawValue: command.op),
                  let role = MermaidColorRole(rawValue: command.role) else { continue }
            let pointRange = clamp(Int(command.point_off), Int(command.point_count), to: pointCount)
            let textRange = clamp(Int(command.text_off), Int(command.text_len), to: textCount)
            commands.append(MermaidCommand(
                kind: kind, role: role,
                strokeStyle: MermaidStrokeStyle(rawValue: command.stroke_style) ?? .solid,
                textAlign: MermaidTextAlign(rawValue: command.text_align) ?? .center,
                rect: MermaidRect(x: command.x, y: command.y, width: command.w, height: command.h),
                radius: command.radius, lineWidth: command.line_width, fontSize: command.font_size,
                points: pointRange.map { MermaidPoint(x: points[$0].x, y: points[$0].y) },
                text: textRange.isEmpty ? "" : String(decoding: UnsafeRawBufferPointer(rebasing: text[textRange]), as: UTF8.self)))
        }
        let bounds = mm_drawlist_bounds(list)
        return .success(MermaidDiagram(
            bounds: MermaidRect(x: bounds.x, y: bounds.y, width: bounds.w, height: bounds.h),
            commands: commands,
            nodeCount: Int(mm_drawlist_node_count(list)),
            edgeCount: Int(mm_drawlist_edge_count(list))))
    }

    private static func clamp(_ offset: Int, _ length: Int, to limit: Int) -> Range<Int> {
        let start = min(max(offset, 0), limit)
        return start..<min(start + max(length, 0), limit)
    }
}
