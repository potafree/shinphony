import CoreGraphics
import Foundation
import Metal
import TerminalCore

public struct FrameStats: Equatable {
    /// Rows whose quads were regenerated this frame (row-cache hits included).
    public var rowsRebuilt = 0
    public var rowCacheHits = 0
    public var glyphsRasterized = 0
    public var instances = 0
    /// Kitty image placements drawn, and the textures uploaded for them this frame.
    public var imagesDrawn = 0
    public var imageUploads = 0
    public var imageUploadBytes = 0
}

/// SwiftPM's command-line build does not compile `.metal` files, so the
/// shader ships as source and is compiled once per renderer.
private let shaderSource = """
#include <metal_stdlib>
using namespace metal;

struct Instance {
    packed_float2 position;
    packed_ushort2 size;
    packed_ushort2 texel;
    uint color;
    uint mode;
};

struct Uniforms {
    float2 viewport;
    float scrollY;
};

struct Varyings {
    float4 position [[position]];
    float2 texel;
    float4 color [[flat]];
    uint mode [[flat]];
};

vertex Varyings terminal_vertex(uint vertexID [[vertex_id]], uint instanceID [[instance_id]],
                                const device Instance *instances [[buffer(0)]],
                                constant Uniforms &uniforms [[buffer(1)]],
                                constant uint *palette [[buffer(2)]]) {
    Instance instance = instances[instanceID];
    float2 corner = float2(vertexID & 1, vertexID >> 1);
    float2 size = float2(instance.size);
    float2 pixel = float2(instance.position) + corner * size - float2(0.0, uniforms.scrollY);
    Varyings out;
    out.position = float4(pixel.x / uniforms.viewport.x * 2.0 - 1.0, 1.0 - pixel.y / uniforms.viewport.y * 2.0, 0.0, 1.0);
    out.texel = float2(instance.texel) + corner * size;
    uint packed = (instance.mode & 0x100u) != 0 ? palette[instance.color] : instance.color;
    out.color = float4(packed & 0xFF, (packed >> 8) & 0xFF, (packed >> 16) & 0xFF, packed >> 24) / 255.0;
    out.mode = instance.mode & 0xFFu;
    return out;
}

fragment float4 terminal_fragment(Varyings in [[stage_in]], texture2d<float> coverage [[texture(0)]],
                                  texture2d<float> colorGlyphs [[texture(1)]]) {
    if (in.mode == 0) {
        return float4(in.color.rgb * in.color.a, in.color.a);
    }
    uint2 texel = uint2(in.texel);
    if (in.mode == 1) {
        float alpha = coverage.read(texel).r * in.color.a;
        return float4(in.color.rgb * alpha, alpha);
    }
    return colorGlyphs.read(texel) * in.color.a;
}

struct ImageInstance {
    packed_float2 position;
    packed_float2 size;
    packed_float2 uvOrigin;
    packed_float2 uvEnd;
};

struct ImageVaryings {
    float4 position [[position]];
    float2 uv;
};

vertex ImageVaryings image_vertex(uint vertexID [[vertex_id]], uint instanceID [[instance_id]],
                                  const device ImageInstance *images [[buffer(3)]],
                                  constant Uniforms &uniforms [[buffer(1)]]) {
    ImageInstance image = images[instanceID];
    float2 corner = float2(vertexID & 1, vertexID >> 1);
    float2 pixel = float2(image.position) + corner * float2(image.size) - float2(0.0, uniforms.scrollY);
    ImageVaryings out;
    out.position = float4(pixel.x / uniforms.viewport.x * 2.0 - 1.0, 1.0 - pixel.y / uniforms.viewport.y * 2.0, 0.0, 1.0);
    out.uv = mix(float2(image.uvOrigin), float2(image.uvEnd), corner);
    return out;
}

fragment float4 image_fragment(ImageVaryings in [[stage_in]], texture2d<float> picture [[texture(2)]],
                               sampler linear [[sampler(0)]]) {
    float4 color = picture.sample(linear, in.uv);
    return float4(color.rgb * color.a, color.a);
}
"""

private struct ImageInstance {
    var x: Float
    var y: Float
    var width: Float
    var height: Float
    var u0: Float
    var v0: Float
    var u1: Float
    var v1: Float
}

/// Draws a terminal grid with Metal: CoreText glyphs in two atlases, one quad
/// per glyph, background run and decoration, kept per row so only the rows
/// libghostty reports dirty are rebuilt.
///
/// One renderer is used from one thread or serial queue at a time; `RenderLoop`
/// owns that queue in the app.
public final class TerminalRenderer {
    public let device: MTLDevice
    public let commandQueue: MTLCommandQueue
    public private(set) var fonts: FontSet
    public private(set) var theme: TerminalTheme
    public private(set) var cols = 0
    public private(set) var rows = 0
    public private(set) var lastStats = FrameStats()
    /// Rows whose quads the last `encode` copied to the GPU.
    public private(set) var lastUploadedRows = 0
    /// Device pixels the rows are drawn up by: the in-row scroll offset of
    /// the last snapshot with a placement (NR-16c).
    public private(set) var drawnOffsetPixels = 0
    /// Where the marked (composing) text is drawn, in pixels from the grid's top left.
    public private(set) var markedTextFrame: CGRect?

    /// Bytes held by the two atlas textures. Nothing is mirrored on the CPU.
    public var atlasBytes: Int { atlas.allocatedBytes }
    var atlasGeneration: Int { atlas.generation }
    var instanceOrigins: [SIMD2<Float>] {
        (rowBackground + rowForeground).flatMap { $0.map { SIMD2($0.x, $0.y) } }
    }

    private let pipeline: MTLRenderPipelineState
    private let imagePipeline: MTLRenderPipelineState
    private let imageSampler: MTLSamplerState
    private let imageCache: ImageTextureCache
    private var imagePlacements: [PlacedImage] = []
    private var imageCell = (width: 0, height: 0)
    private var imageStorageGeneration: UInt64 = 0
    private var drawnTextures: [MTLTexture] = []
    private var starvedImages: Set<UInt32> = []
    /// Image placements the last `apply` drew, in draw order.
    public private(set) var drawnImages: [DrawnImage] = []
    /// Told about every image texture the renderer lets go, so the image is sent again.
    public var imageFeed: KittyImageFeed?
    public var imageTextureBudget: Int { imageCache.budget }
    public var imageTextureBytes: Int { imageCache.totalBytes }
    public var imageTextureCount: Int { imageCache.count }
    private let atlas: GlyphAtlas
    private var resolvers: [String: GlyphResolver] = [:]
    private var resolverOrder: [String] = []
    private var resolver: GlyphResolver
    private var builder: RowBuilder
    private let table: ColorTable
    private var knownAtlasGeneration = 0
    private var needsFullRebuild = false
    private var tableChanged = false

    private var rowCells: [[CellData]] = []
    private var rowBaked: [Bool] = []
    private var rowBackground: [[Instance]] = []
    private var rowForeground: [[Instance]] = []
    private var rowVersions: [UInt64] = []
    private var versionCounter: UInt64 = 0
    private var defaultBackground: UInt32 { table.values[ColorTable.background] }
    private var cursor: CursorState?
    /// The blink phase: false hides the cursor without touching any row (NR-22).
    public var cursorBlinkOn = true
    /// Rows rebuilt since the renderer was made; a blink redraw adds none.
    public private(set) var rowsRebuiltTotal = 0
    private var selection: [SelectionSpan] = []
    private var marked: (cells: [CellData], col: Int, row: Int)?

    private struct CachedRow {
        var cells: [CellData]
        var built: BuiltRow
        var lastUsed: UInt64
    }

    private var rowCache: [UInt64: CachedRow] = [:]
    private var frameCounter: UInt64 = 0
    private var scratchRow = BuiltRow()

    private final class BufferSet {
        var background: MTLBuffer?
        var foreground: MTLBuffer?
        var overlay: MTLBuffer?
        var images: MTLBuffer?
        var backgroundCapacity = 0
        var foregroundCapacity = 0
        var overlayCapacity = 0
        var imageCapacity = 0
        var versions: [UInt64] = []
    }

    private let bufferSets = [BufferSet(), BufferSet(), BufferSet()]
    private var nextBufferSet = 0
    private let inFlight = DispatchSemaphore(value: 3)
    private var offscreen: MTLTexture?

    public convenience init(device: MTLDevice? = nil, fonts: FontSet, theme: TerminalTheme = .shinphonyDark) throws {
        try self.init(device: device, fonts: fonts, theme: theme, atlasLimits: AtlasLimits())
    }

    init(device: MTLDevice?, fonts: FontSet, theme: TerminalTheme, atlasLimits: AtlasLimits,
         imageBudget: Int = 64 << 20) throws {
        guard let device = device ?? MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else {
            throw TerminalRendererError.metalUnavailable("no Metal device")
        }
        self.device = device
        commandQueue = queue
        self.fonts = fonts
        self.theme = theme
        table = ColorTable(background: theme.background, foreground: theme.foreground, ansi: theme.ansi)
        atlas = try GlyphAtlas(device: device, queue: queue, limits: atlasLimits)
        resolver = GlyphResolver(fonts: fonts, atlas: atlas)
        builder = RowBuilder(metrics: fonts.metrics, resolver: resolver, table: table)
        resolvers[fonts.cacheKey] = resolver
        resolverOrder = [fonts.cacheKey]
        imageCache = ImageTextureCache(device: device, budget: imageBudget)

        let library: MTLLibrary
        do {
            library = try device.makeLibrary(source: shaderSource, options: nil)
        } catch {
            throw TerminalRendererError.metalUnavailable("shader: \(error)")
        }
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = library.makeFunction(name: "terminal_vertex")
        descriptor.fragmentFunction = library.makeFunction(name: "terminal_fragment")
        let attachment = descriptor.colorAttachments[0]!
        attachment.pixelFormat = .bgra8Unorm
        attachment.isBlendingEnabled = true
        attachment.sourceRGBBlendFactor = .one
        attachment.sourceAlphaBlendFactor = .one
        attachment.destinationRGBBlendFactor = .oneMinusSourceAlpha
        attachment.destinationAlphaBlendFactor = .oneMinusSourceAlpha
        do {
            pipeline = try device.makeRenderPipelineState(descriptor: descriptor)
            descriptor.vertexFunction = library.makeFunction(name: "image_vertex")
            descriptor.fragmentFunction = library.makeFunction(name: "image_fragment")
            imagePipeline = try device.makeRenderPipelineState(descriptor: descriptor)
        } catch {
            throw TerminalRendererError.metalUnavailable("pipeline: \(error)")
        }
        let sampler = MTLSamplerDescriptor()
        sampler.minFilter = .linear
        sampler.magFilter = .linear
        sampler.sAddressMode = .clampToEdge
        sampler.tAddressMode = .clampToEdge
        guard let imageSampler = device.makeSamplerState(descriptor: sampler) else {
            throw TerminalRendererError.metalUnavailable("image sampler")
        }
        self.imageSampler = imageSampler
    }

    /// The pixel size of the grid the last applied snapshot described.
    public var gridPixelSize: (width: Int, height: Int) {
        (cols * fonts.metrics.cellWidth, rows * fonts.metrics.cellHeight)
    }

    /// Takes a new theme. Only the colour table the shader reads changes: rows
    /// keep their quads, the atlas keeps its glyphs. The default foreground
    /// and background come from the terminal, so apply the theme to the
    /// terminal too (`TerminalTheme.apply(to:)`); the next snapshot carries them.
    public func setTheme(_ newTheme: TerminalTheme) {
        theme = newTheme
        if table.update(background: table.values[ColorTable.background],
                        foreground: table.values[ColorTable.foreground], ansi: newTheme.ansi) {
            tableChanged = true
        }
    }

    /// Takes a new font or font size. The atlas keeps its textures and the
    /// glyphs of earlier sizes; every row is rebuilt at the next `apply`.
    public func setFonts(_ newFonts: FontSet) {
        fonts = newFonts
        resolver = knownResolver(for: newFonts)
        builder = RowBuilder(metrics: newFonts.metrics, resolver: resolver, table: table)
        rowCache.removeAll(keepingCapacity: true)
        needsFullRebuild = true
        if let marked { setMarkedText(marked.cells, col: marked.col, row: marked.row) }
    }

    /// Rasterizes the glyphs the current rows need in `newFonts` without
    /// switching to it, so a later `setFonts(newFonts)` draws from warm
    /// caches (#512: the first switch to a font paid for every glyph).
    public func prewarm(_ newFonts: FontSet) {
        guard newFonts.cacheKey != fonts.cacheKey else { return }
        let warm = RowBuilder(metrics: newFonts.metrics, resolver: knownResolver(for: newFonts), table: table)
        var scratch = BuiltRow()
        for cells in rowCells where !cells.isEmpty {
            warm.build(cells, defaultBackground: ColorTable.ref(ColorTable.background), into: &scratch)
        }
        if let marked { warm.build(marked.cells, defaultBackground: ColorTable.ref(ColorTable.background), into: &scratch) }
    }

    private func knownResolver(for newFonts: FontSet) -> GlyphResolver {
        let key = newFonts.cacheKey
        let found: GlyphResolver
        if let known = resolvers[key] {
            found = known
            resolverOrder.removeAll { $0 == key }
        } else {
            found = GlyphResolver(fonts: newFonts, atlas: atlas)
            resolvers[key] = found
            if resolverOrder.count >= 8 {
                let dropped = resolverOrder.removeFirst()
                if dropped != fonts.cacheKey { resolvers[dropped] = nil } else { resolverOrder.append(dropped) }
            }
        }
        resolverOrder.append(key)
        return found
    }

    /// Shows the input method's marked (composing) text over the grid,
    /// starting at a cell, in the terminal font and size on the grid baseline,
    /// underlined. `nil` or an empty string removes it.
    public func setMarkedText(_ text: String?, col: Int, row: Int) {
        guard let text, !text.isEmpty else {
            marked = nil
            markedTextFrame = nil
            return
        }
        setMarkedText(MarkedText.cells(text), col: col, row: row)
    }

    private func setMarkedText(_ cells: [CellData], col: Int, row: Int) {
        marked = (cells, col, row)
        let metrics = fonts.metrics
        markedTextFrame = CGRect(x: col * metrics.cellWidth, y: row * metrics.cellHeight,
                                 width: cells.count * metrics.cellWidth, height: metrics.cellHeight)
    }

    // MARK: - Building

    /// Rebuilds the quads of the snapshot's dirty rows and takes its cursor
    /// and selection. Rows the snapshot does not mention keep their quads.
    @discardableResult
    public func apply(_ snapshot: FrameSnapshot) -> FrameStats {
        frameCounter += 1
        var stats = FrameStats()
        let rasterizedBefore = resolver.rasterizedGlyphs
        var stale = [Bool](repeating: false, count: snapshot.rows)

        if snapshot.cols != cols || snapshot.rows != rows {
            cols = snapshot.cols
            rows = snapshot.rows
            rowCells = [[CellData]](repeating: [], count: rows)
            rowBaked = [Bool](repeating: false, count: rows)
            rowBackground = [[Instance]](repeating: [], count: rows)
            rowForeground = [[Instance]](repeating: [], count: rows)
            versionCounter += 1
            rowVersions = [UInt64](repeating: versionCounter, count: rows)
        }
        if needsFullRebuild {
            needsFullRebuild = false
            for row in 0 ..< rows { stale[row] = true }
        }
        if table.update(background: snapshot.defaultBackground, foreground: snapshot.defaultForeground,
                        ansi: theme.ansi) || tableChanged {
            tableChanged = false
            rowCache = rowCache.filter { !$0.value.built.baked }
            for row in 0 ..< rows where rowBaked[row] { stale[row] = true }
        }
        for dirty in snapshot.dirtyRows where dirty.viewportRow >= 0 && dirty.viewportRow < rows {
            let translated = table.translate(dirty.cells, previous: rowCells[dirty.viewportRow])
            if translated != rowCells[dirty.viewportRow] {
                rowCells[dirty.viewportRow] = translated
                stale[dirty.viewportRow] = true
            }
        }
        for row in 0 ..< rows where stale[row] { rebuild(row, &stats) }

        var resets = 0
        while atlas.generation != knownAtlasGeneration && resets < 2 {
            knownAtlasGeneration = atlas.generation
            resets += 1
            for known in resolvers.values { known.forgetEverything() }
            rowCache.removeAll(keepingCapacity: true)
            for row in 0 ..< rows where !rowCells[row].isEmpty { rebuild(row, &stats) }
        }

        cursor = snapshot.cursor
        selection = snapshot.selection
        if let placement = snapshot.placement {
            // TF-239 §1.4.4: a whole-row window shift rides the same vertex
            // uniform as the in-row offset, so the layer never moves.
            drawnOffsetPixels = placement.drawnOffsetPixels(cellHeightPx: fonts.metrics.cellHeight)
        }
        applyImages(snapshot.images, &stats)
        trimRowCache()
        stats.glyphsRasterized = resolver.rasterizedGlyphs - rasterizedBefore
        stats.instances = (0 ..< rows).reduce(0) { $0 + rowBackground[$1].count + rowForeground[$1].count }
        lastStats = stats
        return stats
    }

    private func rebuild(_ row: Int, _ stats: inout FrameStats) {
        let cells = rowCells[row]
        let key = TerminalRenderer.fingerprint(cells)
        if var hit = rowCache[key], hit.cells == cells {
            hit.lastUsed = frameCounter
            rowCache[key] = hit
            place(hit.built, at: row)
            stats.rowCacheHits += 1
        } else {
            builder.build(cells, defaultBackground: ColorTable.ref(ColorTable.background), into: &scratchRow)
            rowCache[key] = CachedRow(cells: cells, built: scratchRow, lastUsed: frameCounter)
            place(scratchRow, at: row)
        }
        stats.rowsRebuilt += 1
        rowsRebuiltTotal += 1
    }

    private func place(_ built: BuiltRow, at row: Int) {
        rowBaked[row] = built.baked
        let offset = Float(row * fonts.metrics.cellHeight)
        rowBackground[row].removeAll(keepingCapacity: true)
        rowBackground[row].append(contentsOf: built.background)
        for index in rowBackground[row].indices { rowBackground[row][index].y += offset }
        rowForeground[row].removeAll(keepingCapacity: true)
        rowForeground[row].append(contentsOf: built.foreground)
        for index in rowForeground[row].indices { rowForeground[row][index].y += offset }
        versionCounter += 1
        rowVersions[row] = versionCounter
    }

    private func trimRowCache() {
        let limit = max(256, rows * 8)
        guard rowCache.count > limit else { return }
        let horizon = frameCounter > 2 ? frameCounter - 2 : 0
        rowCache = rowCache.filter { $0.value.lastUsed >= horizon }
        if rowCache.count > limit { rowCache.removeAll(keepingCapacity: true) }
    }

    private static func fingerprint(_ cells: [CellData]) -> UInt64 {
        var hash: UInt64 = 0xCBF2_9CE4_8422_2325
        @inline(__always) func mix(_ value: UInt64) {
            hash = (hash ^ value) &* 0x0000_0100_0000_01B3
        }
        for cell in cells {
            for byte in cell.graphemes.utf8 { mix(UInt64(byte)) }
            mix((UInt64(cell.foreground) << 32) | UInt64(cell.background))
            var flags: UInt64 = UInt64(cell.cellWidth) << 8
            if cell.bold { flags |= 1 }
            if cell.italic { flags |= 2 }
            if cell.underline { flags |= 4 }
            if cell.faint { flags |= 8 }
            if cell.strike { flags |= 16 }
            if cell.reverse { flags |= 32 }
            if cell.invisible { flags |= 64 }
            mix(flags | 0x8000)
        }
        return hash
    }

    // MARK: - Images

    /// Takes the placements and new pixels of a capture. A texture whose
    /// image is no longer placed is dropped when the image storage changed
    /// (delete, clear, reset, the other screen) and kept, least recently
    /// used first out, when the image only scrolled out of view. A placed
    /// image the budget has no room for waits, undrawn, until a texture is
    /// dropped, instead of being sent again with every capture.
    private func applyImages(_ incoming: ImageFrame?, _ stats: inout FrameStats) {
        if let incoming {
            imagePlacements = incoming.placements
            imageCell = (incoming.cellWidth, incoming.cellHeight)
            let placed = Set(incoming.placements.map(\.imageId))
            for id in starvedImages where !placed.contains(id) {
                starvedImages.remove(id)
                imageFeed?.forget(imageId: id)
            }
            if incoming.storageGeneration != imageStorageGeneration {
                imageStorageGeneration = incoming.storageGeneration
                let unplaced = imageCache.ids.filter { !placed.contains($0) }
                for id in unplaced { dropImage(id) }
                if !unplaced.isEmpty { releaseStarvedImages() }
            }
            for id in placed { imageCache.touch(id, frame: frameCounter) }
            for id in incoming.pixels.keys.sorted() {
                guard let pixels = incoming.pixels[id] else { continue }
                guard placed.contains(id) else {
                    imageFeed?.forget(imageId: id, generation: pixels.generation)
                    continue
                }
                if let existing = imageCache.entry(id), existing.generation == pixels.generation {
                    continue
                }
                let evicted = imageCache.store(id, pixels, frame: frameCounter)
                for victim in evicted {
                    if placed.contains(victim) { starvedImages.insert(victim) } else { imageFeed?.forget(imageId: victim) }
                }
                if !evicted.contains(id) {
                    stats.imageUploads += 1
                    stats.imageUploadBytes += Int(pixels.width) * Int(pixels.height) * 4
                }
            }
        }
        drawnImages = []
        drawnTextures = []
        let metrics = fonts.metrics
        for placed in ImageGeometry.drawOrder(imagePlacements) {
            guard let entry = imageCache.entry(placed.imageId),
                  let quad = ImageGeometry.quad(
                    for: placed, imageWidth: entry.texture.width, imageHeight: entry.texture.height,
                    cellWidth: metrics.cellWidth, cellHeight: metrics.cellHeight,
                    terminalCellWidth: imageCell.width, terminalCellHeight: imageCell.height)
            else { continue }
            drawnImages.append(DrawnImage(imageId: placed.imageId, layer: placed.layer, z: placed.z, quad: quad))
            drawnTextures.append(entry.texture)
        }
        stats.imagesDrawn = drawnImages.count
    }

    private func dropImage(_ id: UInt32) {
        imageCache.remove(id)
        imageFeed?.forget(imageId: id)
    }

    private func releaseStarvedImages() {
        for id in starvedImages { imageFeed?.forget(imageId: id) }
        starvedImages.removeAll()
    }

    /// Releases every image texture; the feed sends the placed ones again.
    public func removeAllImages() {
        for id in imageCache.ids { imageFeed?.forget(imageId: id) }
        releaseStarvedImages()
        imageCache.removeAll()
        drawnImages = []
        drawnTextures = []
    }

    private func encodeImages(_ encoder: MTLRenderCommandEncoder, layer: Int32, buffer: MTLBuffer) {
        var bound = false
        for (index, drawn) in drawnImages.enumerated() where drawn.layer == layer {
            if !bound {
                encoder.setRenderPipelineState(imagePipeline)
                encoder.setVertexBuffer(buffer, offset: 0, index: 3)
                encoder.setFragmentSamplerState(imageSampler, index: 0)
                bound = true
            }
            encoder.setFragmentTexture(drawnTextures[index], index: 2)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: 1,
                                   baseInstance: index)
        }
        if bound { encoder.setRenderPipelineState(pipeline) }
    }

    // MARK: - Overlays

    private func markedInstances() -> [Instance] {
        guard let marked else { return [] }
        let metrics = fonts.metrics
        let x = marked.col * metrics.cellWidth
        let y = marked.row * metrics.cellHeight
        var quads = [Instance.fill(x: x, y: y, width: marked.cells.count * metrics.cellWidth,
                                   height: metrics.cellHeight, value: ColorTable.ref(ColorTable.background))]
        var glyphs = BuiltRow()
        builder.build(marked.cells, defaultBackground: ColorTable.ref(ColorTable.background), into: &glyphs)
        for var glyph in glyphs.foreground {
            glyph.x += Float(x)
            glyph.y += Float(y)
            quads.append(glyph)
        }
        return quads
    }

    private func overlayInstances() -> (selection: [Instance], cursor: [Instance]) {
        let metrics = fonts.metrics
        let tint = Instance.pack(theme.selection)
        let selectionQuads = selection.filter { $0.row >= 0 && $0.row < rows && $0.endCol >= $0.startCol }.map {
            Instance.rect(
                x: $0.startCol * metrics.cellWidth, y: $0.row * metrics.cellHeight,
                width: (min($0.endCol, cols - 1) - $0.startCol + 1) * metrics.cellWidth,
                height: metrics.cellHeight, color: tint)
        }
        guard cursorBlinkOn, let cursor, cursor.visible, cursor.y >= 0, cursor.y < rows, cursor.x >= 0, cursor.x < cols else {
            return (selectionQuads, [])
        }
        let cell = cursor.x < rowCells[cursor.y].count ? rowCells[cursor.y][cursor.x] : CellData()
        let x = cursor.x * metrics.cellWidth
        let y = cursor.y * metrics.cellHeight
        let width = (cell.hasText && cell.cellWidth == 2 ? 2 : 1) * metrics.cellWidth
        let color = Instance.pack(theme.cursor, alpha: 0xFF)
        var quads: [Instance] = []
        switch cursor.style {
        case .block:
            quads.append(Instance.rect(x: x, y: y, width: width, height: metrics.cellHeight, color: color))
            var inverted = cell
            inverted.foreground = theme.background
            inverted.background = ColorTable.ref(ColorTable.background)
            inverted.reverse = false
            inverted.faint = false
            inverted.underline = false
            inverted.strike = false
            var glyphs = BuiltRow()
            builder.build([inverted], defaultBackground: defaultBackground, into: &glyphs)
            for var glyph in glyphs.foreground {
                glyph.x += Float(x)
                glyph.y += Float(y)
                quads.append(glyph)
            }
        case .bar:
            let bar = max(1, Int((Double(metrics.cellWidth) / 8).rounded()))
            quads.append(Instance.rect(x: x, y: y, width: bar, height: metrics.cellHeight, color: color))
        case .underline:
            let line = max(2, metrics.underlineThickness)
            quads.append(Instance.rect(
                x: x, y: y + metrics.cellHeight - line, width: width, height: line, color: color))
        case .blockHollow:
            let line = max(1, metrics.underlineThickness)
            quads.append(Instance.rect(x: x, y: y, width: width, height: line, color: color))
            quads.append(Instance.rect(x: x, y: y + metrics.cellHeight - line, width: width, height: line, color: color))
            quads.append(Instance.rect(x: x, y: y, width: line, height: metrics.cellHeight, color: color))
            quads.append(Instance.rect(x: x + width - line, y: y, width: line, height: metrics.cellHeight, color: color))
        }
        return (selectionQuads, quads)
    }

    // MARK: - Drawing

    /// Uploads the rows that changed since this buffer set was last used and
    /// encodes one render pass into `target`. Safe to call off the main thread.
    public func encode(commandBuffer: MTLCommandBuffer, target: MTLTexture) {
        inFlight.wait()
        let semaphore = inFlight
        commandBuffer.addCompletedHandler { _ in semaphore.signal() }

        let stride = MemoryLayout<Instance>.stride
        let set = bufferSets[nextBufferSet]
        nextBufferSet = (nextBufferSet + 1) % bufferSets.count
        var overlays = overlayInstances()
        overlays.cursor += markedInstances()
        let backgroundNeeded = rowBackground.reduce(1) { max($0, $1.count) }
        let foregroundNeeded = rowForeground.reduce(1) { max($0, $1.count) }
        if set.versions.count != rows || set.backgroundCapacity < backgroundNeeded
            || set.foregroundCapacity < foregroundNeeded || set.background == nil {
            set.backgroundCapacity = max(set.backgroundCapacity, (backgroundNeeded + 15) / 16 * 16)
            set.foregroundCapacity = max(set.foregroundCapacity, (foregroundNeeded + 63) / 64 * 64)
            set.background = device.makeBuffer(
                length: max(1, rows) * set.backgroundCapacity * stride, options: .storageModeShared)
            set.foreground = device.makeBuffer(
                length: max(1, rows) * set.foregroundCapacity * stride, options: .storageModeShared)
            set.versions = [UInt64](repeating: 0, count: rows)
        }
        let overlayCount = overlays.selection.count + overlays.cursor.count
        if set.overlayCapacity < overlayCount || set.overlay == nil {
            set.overlayCapacity = max(64, overlayCount * 2)
            set.overlay = device.makeBuffer(length: set.overlayCapacity * stride, options: .storageModeShared)
        }
        if set.imageCapacity < drawnImages.count || set.images == nil {
            set.imageCapacity = max(16, drawnImages.count * 2)
            set.images = device.makeBuffer(length: set.imageCapacity * MemoryLayout<ImageInstance>.stride,
                                           options: .storageModeShared)
        }
        guard let background = set.background, let foreground = set.foreground, let overlay = set.overlay,
              let imageBuffer = set.images else {
            return
        }
        let imageInstances = drawnImages.map {
            ImageInstance(x: $0.quad.x, y: $0.quad.y, width: $0.quad.width, height: $0.quad.height,
                          u0: $0.quad.u0, v0: $0.quad.v0, u1: $0.quad.u1, v1: $0.quad.v1)
        }
        imageInstances.withUnsafeBytes { bytes in
            guard let base = bytes.baseAddress else { return }
            imageBuffer.contents().copyMemory(from: base, byteCount: bytes.count)
        }
        var uploaded = 0
        for row in 0 ..< rows where set.versions[row] != rowVersions[row] {
            uploaded += 1
            rowBackground[row].withUnsafeBytes { bytes in
                guard let base = bytes.baseAddress else { return }
                background.contents().advanced(by: row * set.backgroundCapacity * stride)
                    .copyMemory(from: base, byteCount: bytes.count)
            }
            rowForeground[row].withUnsafeBytes { bytes in
                guard let base = bytes.baseAddress else { return }
                foreground.contents().advanced(by: row * set.foregroundCapacity * stride)
                    .copyMemory(from: base, byteCount: bytes.count)
            }
            set.versions[row] = rowVersions[row]
        }
        lastUploadedRows = uploaded
        (overlays.selection + overlays.cursor).withUnsafeBytes { bytes in
            guard let base = bytes.baseAddress else { return }
            overlay.contents().copyMemory(from: base, byteCount: bytes.count)
        }

        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        pass.colorAttachments[0].clearColor = MTLClearColor(
            red: Double((defaultBackground >> 16) & 0xFF) / 255, green: Double((defaultBackground >> 8) & 0xFF) / 255,
            blue: Double(defaultBackground & 0xFF) / 255, alpha: 1)
        guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: pass) else { return }
        encoder.setRenderPipelineState(pipeline)
        var uniforms = SIMD4<Float>(Float(target.width), Float(target.height), Float(drawnOffsetPixels), 0)
        encoder.setVertexBytes(&uniforms, length: MemoryLayout<SIMD4<Float>>.stride, index: 1)
        table.packed.withUnsafeBytes { bytes in
            encoder.setVertexBytes(bytes.baseAddress!, length: bytes.count, index: 2)
        }
        encoder.setFragmentTexture(atlas.gray, index: 0)
        encoder.setFragmentTexture(atlas.color, index: 1)

        encodeImages(encoder, layer: 0, buffer: imageBuffer)
        encoder.setVertexBuffer(background, offset: 0, index: 0)
        for row in 0 ..< rows where !rowBackground[row].isEmpty {
            encoder.drawPrimitives(
                type: .triangleStrip, vertexStart: 0, vertexCount: 4,
                instanceCount: rowBackground[row].count, baseInstance: row * set.backgroundCapacity)
        }
        encodeImages(encoder, layer: 1, buffer: imageBuffer)
        if !overlays.selection.isEmpty {
            encoder.setVertexBuffer(overlay, offset: 0, index: 0)
            encoder.drawPrimitives(
                type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: overlays.selection.count)
        }
        encoder.setVertexBuffer(foreground, offset: 0, index: 0)
        for row in 0 ..< rows where !rowForeground[row].isEmpty {
            encoder.drawPrimitives(
                type: .triangleStrip, vertexStart: 0, vertexCount: 4,
                instanceCount: rowForeground[row].count, baseInstance: row * set.foregroundCapacity)
        }
        encodeImages(encoder, layer: 2, buffer: imageBuffer)
        if !overlays.cursor.isEmpty {
            encoder.setVertexBuffer(overlay, offset: 0, index: 0)
            encoder.drawPrimitives(
                type: .triangleStrip, vertexStart: 0, vertexCount: 4,
                instanceCount: overlays.cursor.count, baseInstance: overlays.selection.count)
        }
        encoder.endEncoding()
    }

    /// Renders the current rows into a texture of the given pixel size and
    /// reads it back. The grid starts at the top left; the rest is background.
    public func renderOffscreen(width: Int, height: Int) throws -> RenderedImage {
        if offscreen?.width != width || offscreen?.height != height {
            offscreen = try OffscreenTarget(device: device, width: width, height: height).texture
        }
        guard let target = offscreen, let commandBuffer = commandQueue.makeCommandBuffer() else {
            throw TerminalRendererError.metalUnavailable("offscreen command buffer")
        }
        encode(commandBuffer: commandBuffer, target: target)
        commandBuffer.commit()
        commandBuffer.waitUntilCompleted()
        return OffscreenTarget.read(target)
    }
}
