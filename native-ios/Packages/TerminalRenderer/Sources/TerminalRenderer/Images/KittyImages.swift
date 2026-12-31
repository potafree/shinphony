import Foundation
import TerminalCore

/// Where one image placement is drawn, in device pixels from the grid's top
/// left (before the in-row scroll offset), and which part of the texture it
/// shows, in normalized texture coordinates.
public struct ImageQuad: Equatable {
    public var x: Float
    public var y: Float
    public var width: Float
    public var height: Float
    public var u0: Float
    public var v0: Float
    public var u1: Float
    public var v1: Float

    public init(x: Float, y: Float, width: Float, height: Float, u0: Float, v0: Float, u1: Float, v1: Float) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
        self.u0 = u0
        self.v0 = v0
        self.u1 = u1
        self.v1 = v1
    }
}

/// An image placement the last `apply` will draw, in draw order.
public struct DrawnImage: Equatable {
    public var imageId: UInt32
    public var layer: Int32
    public var z: Int32
    public var quad: ImageQuad
}

public enum ImageGeometry {
    /// The quad of a placement. Positions come from the renderer's cells;
    /// offsets and sizes are in the terminal's cell pixels and are scaled
    /// to the renderer's. `nil` when there is nothing to draw.
    public static func quad(for placed: PlacedImage, imageWidth: Int, imageHeight: Int, cellWidth: Int, cellHeight: Int,
                            terminalCellWidth: Int, terminalCellHeight: Int) -> ImageQuad? {
        guard imageWidth > 0, imageHeight > 0, placed.pixelWidth > 0, placed.pixelHeight > 0,
              placed.sourceWidth > 0, placed.sourceHeight > 0, terminalCellWidth > 0, terminalCellHeight > 0
        else { return nil }
        let scaleX = Float(cellWidth) / Float(terminalCellWidth)
        let scaleY = Float(cellHeight) / Float(terminalCellHeight)
        let width = Float(imageWidth)
        let height = Float(imageHeight)
        return ImageQuad(
            x: Float(Int(placed.col) * cellWidth) + Float(placed.offsetX) * scaleX,
            y: Float(Int(placed.row) * cellHeight) + Float(placed.offsetY) * scaleY,
            width: Float(placed.pixelWidth) * scaleX,
            height: Float(placed.pixelHeight) * scaleY,
            u0: Float(placed.sourceX) / width,
            v0: Float(placed.sourceY) / height,
            u1: min(1, Float(placed.sourceX + placed.sourceWidth) / width),
            v1: min(1, Float(placed.sourceY + placed.sourceHeight) / height))
    }

    /// Layer first (below background, below text, above text), then z,
    /// then the order libghostty listed them in.
    public static func drawOrder(_ placements: [PlacedImage]) -> [PlacedImage] {
        placements.enumerated().sorted {
            ($0.element.layer, $0.element.z, $0.offset) < ($1.element.layer, $1.element.z, $1.offset)
        }.map(\.element)
    }
}

/// The Kitty images of one capture: every placement on screen, the pixels
/// of images the renderer has not been sent at their current generation,
/// the storage generation and the terminal's cell size in pixels.
public struct ImageFrame {
    public var placements: [PlacedImage]
    public var pixels: [UInt32: KittyImagePixels]
    public var storageGeneration: UInt64
    public var cellWidth: Int
    public var cellHeight: Int

    public init(placements: [PlacedImage], pixels: [UInt32: KittyImagePixels], storageGeneration: UInt64,
                cellWidth: Int, cellHeight: Int) {
        self.placements = placements
        self.pixels = pixels
        self.storageGeneration = storageGeneration
        self.cellWidth = cellWidth
        self.cellHeight = cellHeight
    }

    /// A later frame keeps the earlier frame's pixels it does not replace:
    /// the feed sends each generation once.
    static func merged(_ older: ImageFrame?, _ newer: ImageFrame?) -> ImageFrame? {
        guard var result = newer else { return older }
        if let older { result.pixels.merge(older.pixels) { new, _ in new } }
        return result
    }
}

/// Copies Kitty placements and new image pixels out of a terminal, on the
/// terminal's context, sending each image generation to the renderer once.
/// The renderer calls `forget` for textures it lets go, so they are sent
/// again when they are placed. Thread-safe.
public final class KittyImageFeed {
    private let lock = NSLock()
    private var sent: [UInt32: UInt64] = [:]
    private var lastPlacements: [PlacedImage]? = []
    private var lastStorageGeneration: UInt64 = 0

    public init() {}

    /// The images of the terminal's last render-state update; `nil` when
    /// nothing changed since the previous call.
    public func collect(from terminal: Terminal) -> ImageFrame? {
        let placements = terminal.renderState.readImages()
        let storageGeneration = terminal.kittyGeneration
        lock.lock()
        defer { lock.unlock() }
        var pixels: [UInt32: KittyImagePixels] = [:]
        for placed in placements where pixels[placed.imageId] == nil && sent[placed.imageId] != placed.imageGeneration {
            guard var copy = terminal.kittyImage(Int(placed.imageId)) else { continue }
            copy.generation = placed.imageGeneration
            pixels[placed.imageId] = copy
            sent[placed.imageId] = placed.imageGeneration
        }
        if pixels.isEmpty && placements == lastPlacements && storageGeneration == lastStorageGeneration { return nil }
        lastPlacements = placements
        lastStorageGeneration = storageGeneration
        return ImageFrame(placements: placements, pixels: pixels, storageGeneration: storageGeneration,
                          cellWidth: terminal.cellWidth, cellHeight: terminal.cellHeight)
    }

    /// The renderer no longer holds this image (or this generation of it).
    public func forget(imageId: UInt32, generation: UInt64? = nil) {
        lock.lock()
        defer { lock.unlock() }
        if generation == nil || sent[imageId] == generation { sent[imageId] = nil }
    }

    /// Sends everything again: for a new renderer.
    public func reset() {
        lock.lock()
        defer { lock.unlock() }
        sent.removeAll()
        lastPlacements = nil
    }
}
