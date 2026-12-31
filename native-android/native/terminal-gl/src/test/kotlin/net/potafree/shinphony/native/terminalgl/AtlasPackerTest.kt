package net.potafree.shinphony.native.terminalgl

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

class AtlasPackerTest {
    @Test
    fun rejectsInvalidAtlasDimensions() {
        assertThrows(IllegalArgumentException::class.java) {
            AtlasPacker(width = 0, height = 128)
        }
        assertThrows(IllegalArgumentException::class.java) {
            AtlasPacker(width = 128, height = 0)
        }
    }

    @Test
    fun packsGlyphsIntoNonOverlappingShelvesWithPadding() {
        val packer = AtlasPacker(width = 64, height = 64, paddingPx = 1)
        val rects = mutableListOf<AtlasRegion>()
        for (i in 0 until 9) {
            val region = packer.allocate(16, 16)
            assertNotNull("Expected allocation #$i to fit", region)
            rects += region!!
        }
        assertEquals(9, packer.entryCount)
        for (i in rects.indices) {
            val a = rects[i]
            assertTrue(a.x >= 0 && a.y >= 0)
            assertTrue(a.x + a.width <= 64)
            assertTrue(a.y + a.height <= 64)
            for (j in i + 1 until rects.size) {
                val b = rects[j]
                val disjoint =
                    a.x + a.width + 1 <= b.x ||
                        b.x + b.width + 1 <= a.x ||
                        a.y + a.height + 1 <= b.y ||
                        b.y + b.height + 1 <= a.y
                assertTrue("Regions $a and $b overlap or violate padding", disjoint)
            }
        }
    }

    @Test
    fun returnsNullWhenFullAndRecoversAfterResetEviction() {
        val packer = AtlasPacker(width = 40, height = 40, paddingPx = 1)
        assertNotNull(packer.allocate(18, 18))
        assertNotNull(packer.allocate(18, 18))
        assertNotNull(packer.allocate(18, 18))
        assertNotNull(packer.allocate(18, 18))
        assertNull("Fifth 18x18 glyph must not fit in 40x40 atlas", packer.allocate(18, 18))
        assertEquals(0, packer.evictionCount)

        packer.resetForEviction()
        assertEquals(1, packer.evictionCount)
        assertEquals(0, packer.entryCount)
        assertNotNull(packer.allocate(18, 18))
        assertEquals(1, packer.entryCount)
    }

    @Test
    fun rejectsGlyphLargerThanAtlas() {
        val packer = AtlasPacker(width = 32, height = 32, paddingPx = 1)
        assertNull(packer.allocate(33, 16))
        assertNull(packer.allocate(16, 33))
        assertNull(packer.allocate(0, 16))
        assertNull(packer.allocate(16, -2))
    }
}
