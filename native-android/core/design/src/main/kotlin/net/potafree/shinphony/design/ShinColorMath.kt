package net.potafree.shinphony.design

import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow
import kotlin.math.roundToInt

/** Pure-JVM sRGB luminance, alpha compositing, and WCAG contrast helpers matching iOS ShinColor. */
object ShinColorMath {

    fun luminance(argb: Long): Double {
        val r = ((argb shr 16) and 0xFF) / 255.0
        val g = ((argb shr 8) and 0xFF) / 255.0
        val b = (argb and 0xFF) / 255.0
        return 0.2126 * linearChannel(r) + 0.7152 * linearChannel(g) + 0.0722 * linearChannel(b)
    }

    fun compositeOver(fgArgb: Long, bgArgb: Long): Long {
        val a = ((fgArgb ushr 24) and 0xFF) / 255.0
        if (a >= 1.0) return fgArgb
        val fr = ((fgArgb shr 16) and 0xFF) / 255.0
        val fg = ((fgArgb shr 8) and 0xFF) / 255.0
        val fb = (fgArgb and 0xFF) / 255.0
        val br = ((bgArgb shr 16) and 0xFF) / 255.0
        val bg = ((bgArgb shr 8) and 0xFF) / 255.0
        val bb = (bgArgb and 0xFF) / 255.0
        val r = ((fr * a + br * (1.0 - a)) * 255.0).roundToInt().coerceIn(0, 255).toLong()
        val g = ((fg * a + bg * (1.0 - a)) * 255.0).roundToInt().coerceIn(0, 255).toLong()
        val b = ((fb * a + bb * (1.0 - a)) * 255.0).roundToInt().coerceIn(0, 255).toLong()
        return (0xFFL shl 24) or (r shl 16) or (g shl 8) or b
    }

    fun contrastRatio(fgArgb: Long, bgArgb: Long): Double {
        val resolvedFg = compositeOver(fgArgb, bgArgb)
        val l1 = luminance(resolvedFg)
        val l2 = luminance(bgArgb)
        return (max(l1, l2) + 0.05) / (min(l1, l2) + 0.05)
    }

    fun withAlpha(argb: Long, alpha: Double): Long {
        val a = (alpha.coerceIn(0.0, 1.0) * 255.0).roundToInt().toLong()
        return (a shl 24) or (argb and 0x00FFFFFFL)
    }

    private fun linearChannel(v: Double): Double =
        if (v <= 0.03928) v / 12.92 else ((v + 0.055) / 1.055).pow(2.4)
}
