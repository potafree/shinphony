package net.potafree.shinphony.native.markdown

import net.potafree.shinphony.core.hcformat.HcMessageFormatter
import net.potafree.shinphony.core.markdown.MarkdownParser
import net.potafree.shinphony.core.markdown.MermaidLayoutEngine
import net.potafree.shinphony.core.markdown.MermaidTextMeasurer
import java.nio.ByteBuffer
import java.nio.ByteOrder

object NativeMarkdownRuntime {
    fun install() {
        MarkdownParser.nativeBackend = NativeMarkdownBackend
        MermaidLayoutEngine.nativeBackend = NativeMermaidBackend
        HcMessageFormatter.nativeBackend = NativeHcMessageBackend
    }
}

internal object NativeMarkdownBridge {
    @Volatile private var loaded = false

    fun ensureLoaded() {
        if (loaded) return
        synchronized(this) {
            if (loaded) return
            val hostLibrary = System.getProperty("shinphony.markdown.hostLibrary")
            if (hostLibrary != null) System.load(hostLibrary) else System.loadLibrary("shin_markdown_jni")
            loaded = true
        }
    }

    external fun parseMarkdown(source: ByteArray): ByteArray
    external fun layoutMermaid(source: ByteArray, options: FloatArray, callback: NativeTextMeasurer?): ByteArray
    external fun parseHc(source: ByteArray, options: Int, segmentCapacity: Int, attributeCapacity: Int): ByteArray
    external fun summarizeHc(source: ByteArray, options: Int, senderCapacity: Int, bodyCapacity: Int, reachCapacity: Int): ByteArray
    external fun cleanHc(source: ByteArray, capacity: Int): ByteArray
}

internal class NativeTextMeasurer(private val measurer: MermaidTextMeasurer) {
    fun measure(text: ByteArray, fontSize: Float, maxWidth: Float): FloatArray {
        val measured = measurer.measure(text.toString(Charsets.UTF_8), fontSize, maxWidth)
        return floatArrayOf(measured.width, measured.height, measured.lineCount.toFloat())
    }
}

internal class WireReader(val bytes: ByteArray) {
    val buffer: ByteBuffer = ByteBuffer.wrap(bytes).order(ByteOrder.LITTLE_ENDIAN)
    fun int(): Int = buffer.int
    fun float(): Float = buffer.float
    fun string(): String = string(int())
    fun string(length: Int): String {
        val start = buffer.position()
        buffer.position(start + length)
        return String(bytes, start, length, Charsets.UTF_8)
    }
    fun at(offset: Int, length: Int): String = String(bytes, offset, length, Charsets.UTF_8)
}
