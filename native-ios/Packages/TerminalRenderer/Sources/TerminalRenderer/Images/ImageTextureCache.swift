import Metal
import TerminalCore

/// Image textures by Kitty image id, at most `budget` bytes in total; the
/// least recently used go first.
final class ImageTextureCache {
    struct Entry {
        var texture: MTLTexture
        var generation: UInt64
        var bytes: Int
        var lastUsed: UInt64
        var sequence: UInt64
    }

    let budget: Int
    private(set) var totalBytes = 0
    private var entries: [UInt32: Entry] = [:]
    private var sequence: UInt64 = 0
    private let device: MTLDevice

    init(device: MTLDevice, budget: Int) {
        self.device = device
        self.budget = budget
    }

    var ids: [UInt32] { entries.keys.sorted() }
    var count: Int { entries.count }

    func entry(_ id: UInt32) -> Entry? { entries[id] }

    func touch(_ id: UInt32, frame: UInt64) {
        entries[id]?.lastUsed = frame
    }

    /// Uploads the pixels as a new texture and returns the ids evicted to
    /// stay within the budget, least recently used first. Textures used in
    /// `frame` are never evicted: `[id]` alone when there is no room without
    /// them, when the image is larger than the whole budget, or when it
    /// cannot be uploaded.
    func store(_ id: UInt32, _ pixels: KittyImagePixels, frame: UInt64) -> [UInt32] {
        let width = Int(pixels.width)
        let height = Int(pixels.height)
        let bytes = width * height * 4
        remove(id)
        let evictable = entries.values.filter { $0.lastUsed < frame }.reduce(0) { $0 + $1.bytes }
        guard width > 0, height > 0, pixels.rgba.count >= bytes, totalBytes - evictable + bytes <= budget,
              let texture = makeTexture(width: width, height: height, rgba: pixels.rgba)
        else { return [id] }
        var evicted: [UInt32] = []
        while totalBytes + bytes > budget,
              let victim = entries.filter({ $0.value.lastUsed < frame })
                .min(by: { ($0.value.lastUsed, $0.value.sequence) < ($1.value.lastUsed, $1.value.sequence) }) {
            remove(victim.key)
            evicted.append(victim.key)
        }
        sequence += 1
        entries[id] = Entry(texture: texture, generation: pixels.generation, bytes: bytes, lastUsed: frame, sequence: sequence)
        totalBytes += bytes
        return evicted
    }

    func remove(_ id: UInt32) {
        guard let entry = entries.removeValue(forKey: id) else { return }
        totalBytes -= entry.bytes
    }

    func removeAll() {
        entries.removeAll()
        totalBytes = 0
    }

    private func makeTexture(width: Int, height: Int, rgba: [UInt8]) -> MTLTexture? {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .rgba8Unorm, width: width, height: height, mipmapped: false)
        descriptor.usage = .shaderRead
        guard let texture = device.makeTexture(descriptor: descriptor) else { return nil }
        rgba.withUnsafeBytes { bytes in
            texture.replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0,
                            withBytes: bytes.baseAddress!, bytesPerRow: width * 4)
        }
        return texture
    }
}
