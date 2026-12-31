package net.potafree.shinphony.native.terminalgl

data class AtlasRegion(
    val x: Int,
    val y: Int,
    val width: Int,
    val height: Int,
)

/**
 * Shelf/row rectangle packer mirroring the C++ Dual-Atlas `ShelfPacker` for deterministic JVM tests.
 */
class AtlasPacker(
    val width: Int,
    val height: Int,
    val paddingPx: Int = 1,
) {
    init {
        require(width > 0) { "width must be > 0, got $width" }
        require(height > 0) { "height must be > 0, got $height" }
        require(paddingPx >= 0) { "paddingPx must be >= 0, got $paddingPx" }
    }

    private data class Shelf(
        val y: Int,
        val height: Int,
        var nextX: Int,
    )

    private val shelves = mutableListOf<Shelf>()
    private var nextY: Int = 0

    var entryCount: Int = 0
        private set

    var evictionCount: Int = 0
        private set

    fun allocate(glyphWidth: Int, glyphHeight: Int): AtlasRegion? {
        if (glyphWidth <= 0 || glyphHeight <= 0) return null
        if (glyphWidth + paddingPx * 2 > width || glyphHeight + paddingPx * 2 > height) return null

        val reqW = glyphWidth + paddingPx
        val reqH = glyphHeight + paddingPx

        var bestIndex = -1
        var bestWaste = Int.MAX_VALUE
        for (i in shelves.indices) {
            val shelf = shelves[i]
            if (shelf.height >= reqH && shelf.nextX + reqW <= width) {
                val waste = shelf.height - reqH
                if (waste < bestWaste) {
                    bestWaste = waste
                    bestIndex = i
                }
            }
        }

        if (bestIndex >= 0) {
            val shelf = shelves[bestIndex]
            val region = AtlasRegion(shelf.nextX, shelf.y, glyphWidth, glyphHeight)
            shelf.nextX += reqW
            entryCount++
            return region
        }

        val startX = paddingPx
        val startY = if (nextY == 0) paddingPx else nextY
        if (startX + reqW > width || startY + reqH > height) {
            return null
        }
        shelves += Shelf(y = startY, height = reqH, nextX = startX + reqW)
        nextY = startY + reqH
        entryCount++
        return AtlasRegion(startX, startY, glyphWidth, glyphHeight)
    }

    fun resetForEviction() {
        shelves.clear()
        nextY = 0
        entryCount = 0
        evictionCount++
    }
}
