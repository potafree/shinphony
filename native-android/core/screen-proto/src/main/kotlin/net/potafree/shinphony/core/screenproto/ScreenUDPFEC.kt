package net.potafree.shinphony.core.screenproto

/**
 * Systematic Cauchy Reed-Solomon erasure code over GF(2^8)
 * (primitive polynomial x^8 + x^4 + x^3 + x^2 + 1, 0x11D).
 * Byte-for-byte parity with `ScreenUDPFEC.swift` and `udp_media_v1.json`.
 */
object ScreenUDPFEC {
    const val MAX_DATA_SHARDS: Int = 32
    const val MAX_PARITY_SHARDS: Int = 12

    private val expTable = IntArray(512)
    private val logTable = IntArray(256)
    private val mulTable = ByteArray(256 * 256)

    init {
        var x = 1
        for (i in 0 until 255) {
            expTable[i] = x
            logTable[x] = i
            x = x shl 1
            if ((x and 0x100) != 0) x = x xor 0x11D
        }
        for (i in 255 until 512) {
            expTable[i] = expTable[i - 255]
        }
        for (a in 1 until 256) {
            val row = a shl 8
            val logA = logTable[a]
            for (b in 1 until 256) {
                mulTable[row or b] = expTable[logA + logTable[b]].toByte()
            }
        }
    }

    fun mul(a: Int, b: Int): Int = mulTable[((a and 0xFF) shl 8) or (b and 0xFF)].toInt() and 0xFF

    fun div(a: Int, b: Int): Int {
        val ua = a and 0xFF
        val ub = b and 0xFF
        if (ua == 0 || ub == 0) return 0
        return expTable[logTable[ua] + 255 - logTable[ub]]
    }

    fun inv(a: Int): Int = div(1, a)

    fun coefficient(parityRow: Int, dataShard: Int): Int = inv(dataShard xor (MAX_DATA_SHARDS + parityRow))

    private fun mulAdd(dst: ByteArray, src: ByteArray, coeff: Int, n: Int) {
        val c = coeff and 0xFF
        if (c == 0 || n == 0) return
        if (c == 1) {
            for (i in 0 until n) {
                dst[i] = (dst[i].toInt() xor src[i].toInt()).toByte()
            }
            return
        }
        val row = c shl 8
        for (i in 0 until n) {
            val prod = mulTable[row or (src[i].toInt() and 0xFF)].toInt()
            dst[i] = (dst[i].toInt() xor prod).toByte()
        }
    }

    private fun validShape(k: Int, m: Int): Boolean =
        k in 1..MAX_DATA_SHARDS && m in 0..MAX_PARITY_SHARDS

    fun encode(k: Int, m: Int, data: List<ByteArray>, length: Int): List<ByteArray>? {
        if (!validShape(k, m) || data.size < k || length < 0) return null
        val parity = ArrayList<ByteArray>(m)
        for (j in 0 until m) {
            val p = ByteArray(length)
            for (i in 0 until k) {
                mulAdd(p, data[i], coefficient(j, i), minOf(data[i].size, length))
            }
            parity.add(p)
        }
        return parity
    }

    fun decode(
        k: Int,
        m: Int,
        shards: MutableList<ByteArray>,
        present: BooleanArray,
        length: Int,
    ): Boolean {
        if (!validShape(k, m) || shards.size < k + m || present.size < k + m || length < 0) return false
        val missing = ArrayList<Int>()
        for (i in 0 until k) {
            if (!present[i]) missing.add(i)
        }
        if (missing.isEmpty()) return true

        val rows = ArrayList<Int>(missing.size)
        for (j in 0 until m) {
            if (rows.size < missing.size && present[k + j]) rows.add(j)
        }
        if (rows.size != missing.size) return false

        val n = missing.size
        val a = Array(n) { IntArray(n) }
        val invm = Array(n) { IntArray(n) }
        for (r in 0 until n) {
            invm[r][r] = 1
            for (c in 0 until n) {
                a[r][c] = coefficient(rows[r], missing[c])
            }
        }

        for (col in 0 until n) {
            var pivot = col
            while (pivot < n && a[pivot][col] == 0) pivot++
            if (pivot == n) return false
            if (pivot != col) {
                val tmpA = a[pivot]; a[pivot] = a[col]; a[col] = tmpA
                val tmpI = invm[pivot]; invm[pivot] = invm[col]; invm[col] = tmpI
            }
            val scale = inv(a[col][col])
            for (c in 0 until n) {
                a[col][c] = mul(a[col][c], scale)
                invm[col][c] = mul(invm[col][c], scale)
            }
            for (r in 0 until n) {
                if (r != col && a[r][col] != 0) {
                    val f = a[r][col]
                    for (c in 0 until n) {
                        a[r][c] = a[r][c] xor mul(f, a[col][c])
                        invm[r][c] = invm[r][c] xor mul(f, invm[col][c])
                    }
                }
            }
        }

        val b = Array(n) { r ->
            val br = ByteArray(length)
            val src = shards[k + rows[r]]
            src.copyInto(br, destinationOffset = 0, startIndex = 0, endIndex = minOf(length, src.size))
            for (i in 0 until k) {
                if (present[i]) {
                    mulAdd(br, shards[i], coefficient(rows[r], i), minOf(length, shards[i].size))
                }
            }
            br
        }

        for (d in 0 until n) {
            val out = ByteArray(length)
            for (r in 0 until n) {
                mulAdd(out, b[r], invm[d][r], length)
            }
            shards[missing[d]] = out
        }
        return true
    }
}
