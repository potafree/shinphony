package net.potafree.shinphony.design.compose

import org.junit.Assert.*
import org.junit.Test

class ThemeTest {
    @Test fun monochromeThemeDisablesDynamicColor() {
        assertFalse(ShinThemePolicy.dynamicColor)
        assertEquals(0.04f, ShinThemePolicy.pressAlpha, 0.0001f)
    }
}
