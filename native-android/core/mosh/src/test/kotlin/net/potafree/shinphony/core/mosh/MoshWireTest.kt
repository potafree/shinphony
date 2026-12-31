package net.potafree.shinphony.core.mosh

import org.junit.jupiter.api.Assertions.assertArrayEquals
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertThrows
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test

class MoshWireTest {

    @Test
    fun parsesMoshConnectWithBannerCrlfAndPid() {
        val key = MoshKey.fromRaw(MoshCrypto.hexToBytes("000102030405060708090A0B0C0D0E0F"))
        val printable = key.printable()
        val raw = "Welcome to host\r\nmosh-server (mosh 1.4.0)\r\n" +
            "Warning: MOSH CONNECT malformed\r\n" +
            "MOSH CONNECT 60001 $printable\r\n" +
            "[mosh-server detached, pid = 12345]\r\n"

        val info = MoshConnectParser.parse(raw)
        assertEquals(60001, info.port)
        assertEquals(key, info.key)
        assertEquals(12345, info.serverPid)
        assertFalse(info.toString().contains(printable))
        assertFalse(info.rawOutput.contains(printable), "MoshConnectInfo.rawOutput must redact secret key token")
    }

    @Test
    fun rejectsInvalidConnectLinesPortsKeysAndClassifiesErrors() {
        val validKey = MoshKey.fromRaw(ByteArray(16) { 0x42 }).printable()

        val badPort = assertThrows(MoshBootstrapException::class.java) {
            MoshConnectParser.parse("MOSH CONNECT 70000 $validKey")
        }
        assertEquals(MoshBootstrapErrorKind.INVALID_PORT, badPort.kind)

        val zeroPort = assertThrows(MoshBootstrapException::class.java) {
            MoshConnectParser.parse("MOSH CONNECT 0 $validKey")
        }
        assertEquals(MoshBootstrapErrorKind.INVALID_PORT, zeroPort.kind)

        val badKey = assertThrows(MoshBootstrapException::class.java) {
            MoshConnectParser.parse("MOSH CONNECT 60001 short")
        }
        assertEquals(MoshBootstrapErrorKind.INVALID_KEY, badKey.kind)

        val missing = assertThrows(MoshBootstrapException::class.java) {
            MoshConnectParser.parse("sh: 1: mosh-server: command not found")
        }
        assertEquals(MoshBootstrapErrorKind.MISSING_SERVER, missing.kind)

        val marker = assertThrows(MoshBootstrapException::class.java) {
            MoshConnectParser.parse(MOSH_SERVER_MISSING_MARKER)
        }
        assertEquals(MoshBootstrapErrorKind.MISSING_SERVER, marker.kind)

        val denied = assertThrows(MoshBootstrapException::class.java) {
            MoshConnectParser.parse("Permission denied (publickey).")
        }
        assertEquals(MoshBootstrapErrorKind.PERMISSION_DENIED, denied.kind)

        val bannerOnly = assertThrows(MoshBootstrapException::class.java) {
            MoshConnectParser.parse("just a banner")
        }
        assertEquals(MoshBootstrapErrorKind.INVALID_CONNECT_LINE, bannerOnly.kind)
    }

    @Test
    fun buildsSafeServerCommandWithHomebrewPathMissingMarkerAndLocaleSanitization() {
        val defaultCmd = MoshServerCommand.build()
        assertTrue(defaultCmd.startsWith("sh -lc '"), "Expected sh -lc wrapper, got: $defaultCmd")
        assertTrue(defaultCmd.contains("export PATH=\"\$PATH:/opt/homebrew/bin:/usr/local/bin\""))
        assertTrue(defaultCmd.contains("export LANG=\"\${LANG:-en_US.UTF-8}\""))
        assertTrue(defaultCmd.contains("export LC_ALL=\"\${LC_ALL:-en_US.UTF-8}\""))
        assertTrue(defaultCmd.contains("command -v mosh-server"))
        assertTrue(defaultCmd.contains(MOSH_SERVER_MISSING_MARKER))
        assertTrue(defaultCmd.contains("exit 127"))
        assertTrue(defaultCmd.contains("mosh-server new -s -c 256 -l LANG=en_US.UTF-8 2>&1"))

        val customCmd = MoshServerCommand.build(
            serverBinary = "/opt/homebrew/bin/mosh-server",
            portRangeStart = 60100,
            portRangeEnd = 60000,
            locale = "C.UTF-8",
            startupCommand = "exec /bin/zsh -l",
        )
        assertTrue(customCmd.startsWith("sh -lc '"))
        assertTrue(customCmd.contains("export PATH=\"\$PATH:/opt/homebrew/bin:/usr/local/bin\""))
        assertTrue(customCmd.contains("export LANG=\"\${LANG:-C.UTF-8}\""))
        assertTrue(customCmd.contains("export LC_ALL=\"\${LC_ALL:-C.UTF-8}\""))
        assertTrue(customCmd.contains("/opt/homebrew/bin/mosh-server"))
        assertTrue(customCmd.contains("new -s -c 256 -l LANG=C.UTF-8 -p 60000:60100"))
        assertTrue(customCmd.contains("-- /bin/sh -lc"))
        assertTrue(customCmd.contains("exec /bin/zsh -l"))
        assertTrue(customCmd.contains("2>&1"))

        // Unsafe locale, binary, and startupCommand injection attempts are neutralized.
        val injectedLocale = MoshServerCommand.build(locale = "en_US.UTF-8; rm -rf /")
        assertTrue(injectedLocale.contains("-l LANG=en_US.UTF-8"))
        assertTrue(injectedLocale.contains("export LANG=\"\${LANG:-en_US.UTF-8}\""))
        assertFalse(injectedLocale.contains("rm -rf"))

        val injectedBinary = MoshServerCommand.build(serverBinary = "mosh-server; id")
        val quotedBinaryInOuterSh = MoshServerCommand.quotePosixShell(
            MoshServerCommand.quotePosixShell("mosh-server; id"),
        ).removeSurrounding("'")
        assertTrue(
            injectedBinary.contains(quotedBinaryInOuterSh),
            "Expected injected binary to be safely double-quoted inside sh -lc, got: $injectedBinary",
        )

        val injectedStartup = MoshServerCommand.build(startupCommand = "tmux attach -t 'a; id'")
        val quotedStartupInOuterSh = MoshServerCommand.quotePosixShell(
            MoshServerCommand.quotePosixShell("tmux attach -t 'a; id'"),
        ).removeSurrounding("'")
        assertTrue(
            injectedStartup.contains(quotedStartupInOuterSh),
            "Expected injected startupCommand to be safely double-quoted inside sh -lc, got: $injectedStartup",
        )
    }

    @Test
    fun fragmentsAndReassemblesInOrderOutOfOrderAndWithDuplicates() {
        val fragmenter = MoshFragmenter()
        val payload = ByteArray(100) { (it * 3).toByte() }

        val fragments = fragmenter.makeFragments(messageId = 7L, encodedInstruction = payload, mtu = 30)
        assertEquals(5, fragments.size)
        assertTrue(fragments.last().finalFragment)
        assertFalse(fragments.first().finalFragment)

        // Round-trip encode/decode wire fragment + out-of-order & duplicate assembly.
        val wireFragments = fragments.map { MoshFragment.decode(it.encoded()) }
        val assembly = MoshFragmentAssembly()
        assertFalse(assembly.add(wireFragments[4]))
        assertFalse(assembly.add(wireFragments[2]))
        assertFalse(assembly.add(wireFragments[2])) // duplicate
        assertFalse(assembly.add(wireFragments[0]))
        assertFalse(assembly.add(wireFragments[3]))
        assertTrue(assembly.add(wireFragments[1]))
        assertArrayEquals(payload, assembly.assembled())

        // Empty payload produces single final fragment.
        val emptyFrags = fragmenter.makeFragments(messageId = 8L, encodedInstruction = ByteArray(0), mtu = 64)
        assertEquals(1, emptyFrags.size)
        assertTrue(emptyFrags[0].finalFragment)
        assertTrue(assembly.add(emptyFrags[0]))
        assertEquals(0, assembly.assembled().size)
    }

    @Test
    fun rejectsOutOfRangeFragmentsAndInvalidMtu() {
        val fragmenter = MoshFragmenter()
        assertThrows(MoshWireException.InvalidMtu::class.java) {
            fragmenter.makeFragments(messageId = 1L, encodedInstruction = byteArrayOf(1), mtu = 10)
        }

        // Out-of-range fragment index before or after final fragment must be ignored/rejected.
        fun part(n: Int) = MoshFragment(id = 1L, fragmentNumber = n, finalFragment = (n == 1), contents = byteArrayOf(n.toByte()))
        for (order in listOf(listOf(1, 2), listOf(2, 1))) {
            val assembly = MoshFragmentAssembly()
            for (n in order) {
                assertFalse(assembly.add(part(n)))
            }
            assertTrue(assembly.add(part(0)))
            assertArrayEquals(byteArrayOf(0, 1), assembly.assembled())
        }

        // Bounded maxFragments rejects oversized fragment index.
        val bounded = MoshFragmentAssembly(maxFragments = 4, maxAssembledBytes = 16)
        assertFalse(bounded.add(MoshFragment(id = 99L, fragmentNumber = 5, finalFragment = true, contents = byteArrayOf(1))))
        assertThrows(MoshWireException.FragmentIncomplete::class.java) {
            bounded.assembled()
        }
    }
}
