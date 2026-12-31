package net.potafree.shinphony

import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.io.DataInputStream
import java.io.File
import java.util.zip.InflaterInputStream
import javax.xml.parsers.DocumentBuilderFactory
import kotlin.math.abs
import kotlin.math.hypot
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.w3c.dom.Element

/**
 * Verifies Android M5.1 Track 1A launcher icon, Android 13+ monochrome themed icon,
 * legacy mipmap density fallback, and Android 12+ monochrome SplashScreen contracts.
 */
class LauncherIconContractTest {

    private class DecodedPng(val width: Int, val height: Int, private val rgba: ByteArray) {
        fun alpha(x: Int, y: Int): Int = rgba[(y * width + x) * 4 + 3].toInt() and 0xFF
        fun red(x: Int, y: Int): Int = rgba[(y * width + x) * 4].toInt() and 0xFF
        fun green(x: Int, y: Int): Int = rgba[(y * width + x) * 4 + 1].toInt() and 0xFF
        fun blue(x: Int, y: Int): Int = rgba[(y * width + x) * 4 + 2].toInt() and 0xFF
    }

    private fun decodePng(file: File): DecodedPng {
        val bytes = file.readBytes()
        require(bytes.size >= 8 &&
            (bytes[0].toInt() and 0xFF) == 0x89 &&
            bytes[1].toInt().toChar() == 'P' &&
            bytes[2].toInt().toChar() == 'N' &&
            bytes[3].toInt().toChar() == 'G') {
            "Not a valid PNG file: ${file.path}"
        }
        val input = DataInputStream(ByteArrayInputStream(bytes, 8, bytes.size - 8))
        var width = 0
        var height = 0
        var bitDepth = 0
        var colorType = 0
        val idat = ByteArrayOutputStream()
        while (input.available() >= 8) {
            val length = input.readInt()
            val typeBytes = ByteArray(4)
            input.readFully(typeBytes)
            val type = String(typeBytes, Charsets.US_ASCII)
            val data = ByteArray(length)
            input.readFully(data)
            input.readInt() // CRC
            when (type) {
                "IHDR" -> {
                    val hdr = DataInputStream(ByteArrayInputStream(data))
                    width = hdr.readInt()
                    height = hdr.readInt()
                    bitDepth = hdr.readUnsignedByte()
                    colorType = hdr.readUnsignedByte()
                }
                "IDAT" -> idat.write(data)
                "IEND" -> break
            }
        }
        require(bitDepth == 8 && (colorType == 6 || colorType == 2)) {
            "Expected 8-bit RGB/RGBA PNG in ${file.path}, got bitDepth=$bitDepth colorType=$colorType"
        }
        val bpp = if (colorType == 6) 4 else 3
        val stride = width * bpp
        val raw = InflaterInputStream(ByteArrayInputStream(idat.toByteArray())).use { it.readBytes() }
        require(raw.size == (stride + 1) * height) {
            "Unexpected inflated PNG size in ${file.path}: ${raw.size} vs ${(stride + 1) * height}"
        }
        val recon = ByteArray(stride * height)
        fun paeth(a: Int, b: Int, c: Int): Int {
            val p = a + b - c
            val pa = abs(p - a)
            val pb = abs(p - b)
            val pc = abs(p - c)
            return when {
                pa <= pb && pa <= pc -> a
                pb <= pc -> b
                else -> c
            }
        }
        for (y in 0 until height) {
            val filter = raw[y * (stride + 1)].toInt() and 0xFF
            val srcOff = y * (stride + 1) + 1
            val dstOff = y * stride
            for (x in 0 until stride) {
                val rawByte = raw[srcOff + x].toInt() and 0xFF
                val a = if (x >= bpp) recon[dstOff + x - bpp].toInt() and 0xFF else 0
                val b = if (y > 0) recon[dstOff - stride + x].toInt() and 0xFF else 0
                val c = if (y > 0 && x >= bpp) recon[dstOff - stride + x - bpp].toInt() and 0xFF else 0
                val v = when (filter) {
                    0 -> rawByte
                    1 -> rawByte + a
                    2 -> rawByte + b
                    3 -> rawByte + ((a + b) ushr 1)
                    4 -> rawByte + paeth(a, b, c)
                    else -> error("Unsupported PNG filter $filter in ${file.path}")
                }
                recon[dstOff + x] = (v and 0xFF).toByte()
            }
        }
        val rgba = if (bpp == 4) {
            recon
        } else {
            ByteArray(width * height * 4).also { out ->
                for (i in 0 until width * height) {
                    out[i * 4] = recon[i * 3]
                    out[i * 4 + 1] = recon[i * 3 + 1]
                    out[i * 4 + 2] = recon[i * 3 + 2]
                    out[i * 4 + 3] = 0xFF.toByte()
                }
            }
        }
        return DecodedPng(width, height, rgba)
    }

    private fun resolveAppMain(): File {
        val cwd = File(System.getProperty("user.dir") ?: ".").canonicalFile
        val candidates = listOf(
            File(cwd, "app/src/main"),
            File(cwd, "src/main"),
            File(cwd, "native-android/app/src/main"),
        )
        return candidates.firstOrNull { dir ->
            File(dir, "AndroidManifest.xml").isFile && File(dir, "res").isDirectory
        } ?: error("Could not locate native-android/app/src/main from $cwd")
    }

    private fun parseXml(file: File): Element {
        assertTrue("Missing XML file: ${file.path}", file.isFile)
        val factory = DocumentBuilderFactory.newInstance().apply {
            isNamespaceAware = true
        }
        return factory.newDocumentBuilder().parse(file).documentElement
    }

    @Test
    fun manifestDeclaresAdaptiveAndRoundLauncherIcons() {
        val manifest = parseXml(File(resolveAppMain(), "AndroidManifest.xml"))
        val app = manifest.getElementsByTagName("application").item(0) as? Element
        assertNotNull("Expected <application> element in AndroidManifest.xml", app)
        app!!
        val androidNs = "http://schemas.android.com/apk/res/android"
        assertEquals(
            "@mipmap/ic_launcher",
            app.getAttributeNS(androidNs, "icon"),
        )
        assertEquals(
            "@mipmap/ic_launcher_round",
            app.getAttributeNS(androidNs, "roundIcon"),
        )
    }

    @Test
    fun adaptiveIconXmlsReferenceBackgroundForegroundAndMonochrome() {
        val resDir = File(resolveAppMain(), "res")
        val androidNs = "http://schemas.android.com/apk/res/android"
        val bgFile = File(resDir, "drawable/ic_launcher_background.xml")
        assertTrue("Missing adaptive background drawable: ${bgFile.path}", bgFile.isFile)

        for (name in listOf("ic_launcher.xml", "ic_launcher_round.xml")) {
            val file = File(resDir, "mipmap-anydpi-v26/$name")
            val root = parseXml(file)
            assertEquals("Root tag of $name must be adaptive-icon", "adaptive-icon", root.tagName)

            val expectedLayers = mapOf(
                "background" to "@drawable/ic_launcher_background",
                "foreground" to "@drawable/ic_launcher_foreground",
                "monochrome" to "@drawable/ic_launcher_monochrome",
            )
            for ((tag, expectedDrawable) in expectedLayers) {
                val nodes = root.getElementsByTagName(tag)
                assertTrue("$name must declare <$tag>", nodes.length == 1)
                val el = nodes.item(0) as Element
                assertEquals(
                    "$name <$tag> android:drawable mismatch",
                    expectedDrawable,
                    el.getAttributeNS(androidNs, "drawable"),
                )
            }
        }
    }

    @Test
    fun adaptiveForegroundAndMonochromeRespectSafeZoneAndAlphaContracts() {
        val resDir = File(resolveAppMain(), "res")
        val size = 432
        val center = size / 2.0
        // 66dp inner safe zone out of 108dp adaptive icon viewport => radius 132px at 432px.
        val safeRadiusPx = size * (66.0 / 108.0) / 2.0

        val fgFile = File(resDir, "drawable-nodpi/ic_launcher_foreground.png")
        assertTrue("Missing foreground icon: ${fgFile.path}", fgFile.isFile)
        val fg = decodePng(fgFile)
        assertEquals("Foreground width must be 432", size, fg.width)
        assertEquals("Foreground height must be 432", size, fg.height)

        var fgOpaqueCount = 0
        var fgMaxDist = 0.0
        for (y in 0 until fg.height) {
            for (x in 0 until fg.width) {
                if (fg.alpha(x, y) >= 16) {
                    fgOpaqueCount++
                    val dist = hypot((x + 0.5) - center, (y + 0.5) - center)
                    if (dist > fgMaxDist) fgMaxDist = dist
                }
            }
        }
        assertEquals("Foreground corner (0,0) must be transparent", 0, fg.alpha(0, 0))
        assertTrue("Foreground must contain visible artwork", fgOpaqueCount > 1000)
        assertTrue(
            "Foreground artwork (maxRadius=%.2fpx) exceeds 66/108 safe zone (%.2fpx)".format(fgMaxDist, safeRadiusPx),
            fgMaxDist <= safeRadiusPx,
        )

        val monoFile = File(resDir, "drawable-nodpi/ic_launcher_monochrome.png")
        assertTrue("Missing monochrome icon: ${monoFile.path}", monoFile.isFile)
        val mono = decodePng(monoFile)
        assertEquals("Monochrome width must be 432", size, mono.width)
        assertEquals("Monochrome height must be 432", size, mono.height)

        var monoVisibleCount = 0
        var monoMaxDist = 0.0
        var nonWhiteCount = 0
        for (y in 0 until mono.height) {
            for (x in 0 until mono.width) {
                val alpha = mono.alpha(x, y)
                if (alpha >= 16) {
                    monoVisibleCount++
                    val dist = hypot((x + 0.5) - center, (y + 0.5) - center)
                    if (dist > monoMaxDist) monoMaxDist = dist
                    if (mono.red(x, y) < 250 || mono.green(x, y) < 250 || mono.blue(x, y) < 250) {
                        nonWhiteCount++
                    }
                }
            }
        }
        assertEquals("Monochrome corner (0,0) must be transparent", 0, mono.alpha(0, 0))
        assertTrue("Monochrome must contain visible glyph artwork", monoVisibleCount > 1000)
        assertTrue(
            "Monochrome glyph (maxRadius=%.2fpx) exceeds 66/108 safe zone (%.2fpx)".format(monoMaxDist, safeRadiusPx),
            monoMaxDist <= safeRadiusPx,
        )
        assertEquals(
            "Monochrome visible pixels must be pure white alpha mask (found $nonWhiteCount non-white pixels)",
            0,
            nonWhiteCount,
        )
    }

    @Test
    fun legacyMipmapDensitiesProvideExactDimensionsAndRoundAlphaMask() {
        val resDir = File(resolveAppMain(), "res")
        val densities = listOf(
            "mipmap-mdpi" to 48,
            "mipmap-hdpi" to 72,
            "mipmap-xhdpi" to 96,
            "mipmap-xxhdpi" to 144,
            "mipmap-xxxhdpi" to 192,
        )
        for ((dirName, expectedPx) in densities) {
            for (fileName in listOf("ic_launcher.png", "ic_launcher_round.png")) {
                val file = File(resDir, "$dirName/$fileName")
                assertTrue("Missing mipmap asset: ${file.path}", file.isFile)
                val img = decodePng(file)
                assertEquals("$dirName/$fileName width mismatch", expectedPx, img.width)
                assertEquals("$dirName/$fileName height mismatch", expectedPx, img.height)

                assertEquals("$dirName/$fileName center must be opaque", 255, img.alpha(expectedPx / 2, expectedPx / 2))

                if (fileName == "ic_launcher_round.png") {
                    for ((cx, cy) in listOf(0 to 0, expectedPx - 1 to 0, 0 to expectedPx - 1, expectedPx - 1 to expectedPx - 1)) {
                        assertEquals("$dirName/$fileName corner ($cx,$cy) must be transparent", 0, img.alpha(cx, cy))
                    }
                }
            }
        }
    }

    @Test
    fun splashScreenV31StylesMatchLightAndDarkMonochromeSpec() {
        val resDir = File(resolveAppMain(), "res")
        fun styleItems(relativePath: String): Map<String, String> {
            val root = parseXml(File(resDir, relativePath))
            val styles = root.getElementsByTagName("style")
            var launchStyle: Element? = null
            for (i in 0 until styles.length) {
                val el = styles.item(i) as Element
                if (el.getAttribute("name") == "ShinLaunchTheme") {
                    launchStyle = el
                    break
                }
            }
            assertNotNull("ShinLaunchTheme missing in $relativePath", launchStyle)
            val items = launchStyle!!.getElementsByTagName("item")
            val result = linkedMapOf<String, String>()
            for (i in 0 until items.length) {
                val item = items.item(i) as Element
                result[item.getAttribute("name")] = item.textContent.trim()
            }
            return result
        }

        val lightBase = styleItems("values/styles.xml")
        assertEquals("#FFFFFF", lightBase["android:windowBackground"])

        val darkBase = styleItems("values-night/styles.xml")
        assertEquals("#212121", darkBase["android:windowBackground"])

        val lightV31 = styleItems("values-v31/styles.xml")
        assertEquals("#FFFFFF", lightV31["android:windowSplashScreenBackground"])
        assertEquals("@drawable/ic_launcher_foreground", lightV31["android:windowSplashScreenAnimatedIcon"])

        val darkV31 = styleItems("values-night-v31/styles.xml")
        assertEquals("#212121", darkV31["android:windowSplashScreenBackground"])
        assertEquals("@drawable/ic_launcher_foreground", darkV31["android:windowSplashScreenAnimatedIcon"])
    }
}
