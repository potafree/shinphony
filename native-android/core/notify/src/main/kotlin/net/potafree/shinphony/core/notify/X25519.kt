package net.potafree.shinphony.core.notify

/**
 * Pure-Kotlin constant-time RFC 7748 Curve25519 (X25519) implementation (TweetNaCl 16-limb arithmetic).
 * Works identically on JDK 21 and Android API 30-36 without external crypto dependencies.
 */
object X25519 {
    const val KEY_SIZE_BYTES: Int = 32

    private val BASE_POINT = ByteArray(KEY_SIZE_BYTES).also { it[0] = 9 }
    private val _121665 = longArrayOf(0xDB41L, 1L, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)

    fun publicKeyFromPrivate(privateKey: ByteArray): ByteArray =
        scalarMult(privateKey, BASE_POINT)

    fun scalarMult(scalar: ByteArray, uCoordinate: ByteArray): ByteArray {
        require(scalar.size == KEY_SIZE_BYTES) { "Expected $KEY_SIZE_BYTES-byte scalar" }
        require(uCoordinate.size == KEY_SIZE_BYTES) { "Expected $KEY_SIZE_BYTES-byte u-coordinate" }

        val z = scalar.copyOf()
        val x = LongArray(80)
        val a = LongArray(16)
        val b = LongArray(16)
        val c = LongArray(16)
        val d = LongArray(16)
        val e = LongArray(16)
        val f = LongArray(16)

        try {
            // RFC 7748 Section 5 clamping
            z[31] = ((z[31].toInt() and 127) or 64).toByte()
            z[0] = (z[0].toInt() and 248).toByte()

            unpack25519(x, uCoordinate)
            for (i in 0 until 16) {
                b[i] = x[i]
                d[i] = 0L
                a[i] = 0L
                c[i] = 0L
            }
            a[0] = 1L
            d[0] = 1L

            for (i in 254 downTo 0) {
                val r = (z[i ushr 3].toInt() ushr (i and 7)) and 1
                sel25519(a, b, r)
                sel25519(c, d, r)
                add(e, a, c)
                sub(a, a, c)
                add(c, b, d)
                sub(b, b, d)
                square(d, e)
                square(f, a)
                mult(a, c, a)
                mult(c, b, e)
                add(e, a, c)
                sub(a, a, c)
                square(b, a)
                sub(c, d, f)
                mult(a, c, _121665)
                add(a, a, d)
                mult(c, c, a)
                mult(a, d, f)
                mult(d, b, x)
                square(b, e)
                sel25519(a, b, r)
                sel25519(c, d, r)
            }

            for (i in 0 until 16) {
                x[i + 16] = a[i]
                x[i + 32] = c[i]
                x[i + 48] = b[i]
                x[i + 64] = d[i]
            }

            val x32 = x.copyOfRange(32, 48)
            val x16 = x.copyOfRange(16, 32)
            inv25519(x32, x32)
            mult(x16, x16, x32)
            val out = ByteArray(KEY_SIZE_BYTES)
            pack25519(out, x16)
            return out
        } finally {
            z.fill(0)
            x.fill(0)
            a.fill(0)
            b.fill(0)
            c.fill(0)
            d.fill(0)
            e.fill(0)
            f.fill(0)
        }
    }

    private fun unpack25519(o: LongArray, n: ByteArray) {
        for (i in 0 until 16) {
            o[i] = ((n[2 * i].toInt() and 0xFF) + ((n[2 * i + 1].toInt() and 0xFF) shl 8)).toLong()
        }
        // RFC 7748 Section 5: mask the most significant bit of the final byte.
        o[15] = o[15] and 0x7FFFL
    }

    private fun car25519(o: LongArray) {
        for (i in 0 until 16) {
            o[i] += 1L shl 16
            val c = o[i] shr 16
            val next = (c - 1L) + if (i == 15) 37L * (c - 1L) else 0L
            o[if (i == 15) 0 else i + 1] += next
            o[i] -= c shl 16
        }
    }

    private fun sel25519(p: LongArray, q: LongArray, b: Int) {
        val c = -(b.toLong())
        for (i in 0 until 16) {
            val t = c and (p[i] xor q[i])
            p[i] = p[i] xor t
            q[i] = q[i] xor t
        }
    }

    private fun pack25519(o: ByteArray, n: LongArray) {
        val t = n.copyOf(16)
        val m = LongArray(16)
        car25519(t)
        car25519(t)
        car25519(t)
        for (j in 0 until 2) {
            m[0] = t[0] - 0xFFEDL
            for (i in 1 until 15) {
                m[i] = t[i] - 0xFFFFL - ((m[i - 1] shr 16) and 1L)
                m[i - 1] = m[i - 1] and 0xFFFFL
            }
            m[15] = t[15] - 0x7FFFL - ((m[14] shr 16) and 1L)
            val b = ((m[15] shr 16) and 1L).toInt()
            m[14] = m[14] and 0xFFFFL
            sel25519(t, m, 1 - b)
        }
        for (i in 0 until 16) {
            o[2 * i] = (t[i] and 0xFFL).toByte()
            o[2 * i + 1] = ((t[i] shr 8) and 0xFFL).toByte()
        }
    }

    private fun add(o: LongArray, a: LongArray, b: LongArray) {
        for (i in 0 until 16) o[i] = a[i] + b[i]
    }

    private fun sub(o: LongArray, a: LongArray, b: LongArray) {
        for (i in 0 until 16) o[i] = a[i] - b[i]
    }

    private fun mult(o: LongArray, a: LongArray, b: LongArray) {
        val t = LongArray(31)
        for (i in 0 until 16) {
            for (j in 0 until 16) {
                t[i + j] += a[i] * b[j]
            }
        }
        for (i in 0 until 15) {
            t[i] += 38L * t[i + 16]
        }
        for (i in 0 until 16) {
            o[i] = t[i]
        }
        car25519(o)
        car25519(o)
    }

    private fun square(o: LongArray, a: LongArray) {
        mult(o, a, a)
    }

    private fun inv25519(o: LongArray, i: LongArray) {
        val c = i.copyOf(16)
        for (a in 253 downTo 0) {
            square(c, c)
            if (a != 2 && a != 4) {
                mult(c, c, i)
            }
        }
        for (a in 0 until 16) {
            o[a] = c[a]
        }
    }
}
