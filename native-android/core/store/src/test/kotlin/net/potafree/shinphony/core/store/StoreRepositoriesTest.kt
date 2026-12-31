package net.potafree.shinphony.core.store

import kotlinx.coroutines.flow.first
import kotlinx.coroutines.test.runTest
import net.potafree.shinphony.core.models.server.HardwareKeyPolicy
import net.potafree.shinphony.core.models.server.HostKeyTrustResult
import net.potafree.shinphony.core.models.server.KnownHostEntry
import net.potafree.shinphony.core.models.server.ServerPlatform
import net.potafree.shinphony.core.models.server.ServerProfile
import net.potafree.shinphony.core.models.server.SshAuthMethod
import net.potafree.shinphony.core.models.server.SshJumpHost
import net.potafree.shinphony.core.models.session.HomePinSource
import net.potafree.shinphony.core.models.session.SessionProvider
import net.potafree.shinphony.core.models.session.SessionTarget
import net.potafree.shinphony.core.models.terminal.BuiltInTerminalPaletteId
import net.potafree.shinphony.core.models.terminal.KeyBarConfig
import net.potafree.shinphony.core.models.terminal.TerminalAccessoryAction
import net.potafree.shinphony.core.models.terminal.TerminalAppearance
import net.potafree.shinphony.core.models.terminal.TerminalAutoPalettePair
import net.potafree.shinphony.core.models.terminal.TerminalBundledFont
import net.potafree.shinphony.core.models.terminal.TerminalCursorStyle
import net.potafree.shinphony.core.models.terminal.TerminalCustomAction
import net.potafree.shinphony.core.models.terminal.TerminalCustomActionKind
import net.potafree.shinphony.core.models.terminal.TerminalFrameRateMode
import net.potafree.shinphony.core.models.terminal.TerminalPaletteChoice
import net.potafree.shinphony.core.models.terminal.TerminalShortcutKey
import net.potafree.shinphony.core.models.terminal.TerminalShortcutModifiers
import org.junit.jupiter.api.Assertions.assertArrayEquals
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test

class StoreRepositoriesTest {

    @Test
    fun inMemoryKeyValueStoreAndSecretVaultIsolateAndObserve() = runTest {
        val kv = InMemoryKeyValueStore()
        assertNull(kv.getString("k1"))
        kv.setString("k1", "v1")
        assertEquals("v1", kv.getString("k1"))
        assertEquals("v1", kv.observeString("k1").first())
        assertEquals(setOf("k1"), kv.allKeys())
        kv.remove("k1")
        assertNull(kv.getString("k1"))
        assertTrue(kv.allKeys().isEmpty())

        val vault = InMemorySecretVault()
        val secret = byteArrayOf(1, 2, 3, 4)
        vault.putSecret("s1", secret)
        secret[0] = 99 // mutating caller buffer must not mutate vault copy
        assertTrue(vault.hasSecret("s1"))
        val read = vault.getSecret("s1")!!
        assertArrayEquals(byteArrayOf(1, 2, 3, 4), read)
        read[0] = 88 // mutating returned buffer must not mutate vault copy
        assertArrayEquals(byteArrayOf(1, 2, 3, 4), vault.getSecret("s1"))
        vault.removeSecret("s1")
        assertFalse(vault.hasSecret("s1"))
        assertNull(vault.getSecret("s1"))

        vault.putSecretString("s2", "top-secret-pass")
        assertEquals("top-secret-pass", vault.getSecretString("s2"))
        vault.clearAll()
        assertFalse(vault.hasSecret("s2"))
    }

    @Test
    fun serverPlatformStoreNormalizesAndSkipsRedundantWrites() = runTest {
        val kv = InMemoryKeyValueStore()
        val platformStore = ServerPlatformStore(kv)

        assertTrue(platformStore.record("srv-1", "macOS"))
        assertEquals(ServerPlatform.DARWIN, platformStore.read("srv-1"))
        val writesAfterFirst = kv.writeCount

        // Recording equivalent platform skips disk write (0 redundant writes!)
        assertFalse(platformStore.record("srv-1", "darwin"))
        assertFalse(platformStore.record("srv-1", ServerPlatform.DARWIN))
        assertEquals(writesAfterFirst, kv.writeCount)

        // Invalid token is ignored without writing
        assertFalse(platformStore.record("srv-1", "invalid token with spaces"))
        assertEquals(writesAfterFirst, kv.writeCount)

        // Switching platform writes once
        assertTrue(platformStore.record("srv-1", "MINGW64_NT-10.0"))
        assertEquals(ServerPlatform.WINDOWS, platformStore.read("srv-1"))
        assertEquals(writesAfterFirst + 1, kv.writeCount)

        assertTrue(platformStore.record("srv-2", "Linux"))
        assertTrue(platformStore.keepOnly(setOf("srv-2")))
        assertNull(platformStore.read("srv-1"))
        assertEquals(ServerPlatform.LINUX, platformStore.read("srv-2"))

        // Second keepOnly with same set skips write
        val writesBeforeNoopKeep = kv.writeCount
        assertFalse(platformStore.keepOnly(setOf("srv-2")))
        assertEquals(writesBeforeNoopKeep, kv.writeCount)
    }

    @Test
    fun knownHostStoreEnforcesTofuVerifyTrustReplaceAndCaseInsensitiveHostKey() = runTest {
        val kv = InMemoryKeyValueStore()
        val hosts = KnownHostStore(kv)

        assertEquals(
            HostKeyTrustResult.UNKNOWN,
            hosts.verify("BuildBox", 22, "ecdsa-sha2-nistp256", "SHA256:fp1"),
        )

        val entry1 = KnownHostEntry(
            host = "BuildBox",
            port = 22,
            keyType = "ecdsa-sha2-nistp256",
            fingerprintSha256 = "SHA256:fp1",
            trustedAtIso = "2026-12-28T01:00:00Z",
        )
        hosts.trust(entry1)

        // Case-insensitive host match
        assertEquals(
            HostKeyTrustResult.MATCHED,
            hosts.verify("buildbox", 22, "ecdsa-sha2-nistp256", "SHA256:fp1"),
        )

        // Different port is independent
        assertEquals(
            HostKeyTrustResult.UNKNOWN,
            hosts.verify("buildbox", 2222, "ecdsa-sha2-nistp256", "SHA256:fp1"),
        )

        // Changed fingerprint returns MISMATCHED(expected, actual)
        val mismatch = hosts.verify("buildbox", 22, "ecdsa-sha2-nistp256", "SHA256:fp2")
        assertTrue(mismatch is HostKeyTrustResult.MISMATCHED)
        val mm = mismatch as HostKeyTrustResult.MISMATCHED
        assertEquals("SHA256:fp1", mm.expected.fingerprintSha256)
        assertEquals("SHA256:fp2", mm.actual.fingerprintSha256)

        // Replace updates pinned fingerprint
        val entry2 = entry1.copy(fingerprintSha256 = "SHA256:fp2", trustedAtIso = "2026-12-28T02:00:00Z")
        hosts.replace(entry2)
        assertEquals(
            HostKeyTrustResult.MATCHED,
            hosts.verify("BUILDBOX", 22, "ecdsa-sha2-nistp256", "SHA256:fp2"),
        )
        assertEquals(1, hosts.list().size)
        assertEquals(hosts.list(), hosts.listAll())

        assertTrue(hosts.remove("buildbox", 22))
        assertFalse(hosts.remove("buildbox", 22))
        assertTrue(hosts.listAll().isEmpty())

        // removeByKey handles case-insensitive host keys and bracketed IPv6 canonical keys
        hosts.trust(entry2)
        val ipv6Entry = KnownHostEntry(
            host = "2001:DB8::1",
            port = 2222,
            keyType = "ssh-ed25519",
            fingerprintSha256 = "SHA256:v6fp",
            trustedAtIso = "2026-12-28T03:00:00Z",
        )
        hosts.trust(ipv6Entry)
        assertEquals(2, hosts.listAll().size)
        assertTrue(hosts.removeByKey("  BUILDBOX:22  "))
        assertFalse(hosts.removeByKey("buildbox:22"))
        assertTrue(hosts.removeByKey("[2001:DB8::1]:2222"))
        assertFalse(hosts.removeByKey("   "))
        assertTrue(hosts.listAll().isEmpty())
    }

    @Test
    fun serverRepositoryM35InvalidatesPlatformHostKeyAndTitlesOnEndpointEditOrDelete() = runTest {
        val kv = InMemoryKeyValueStore()
        val platformStore = ServerPlatformStore(kv)
        val knownHostStore = KnownHostStore(kv)
        val customTitleStore = SessionCustomTitleStore(kv)
        val homePinStore = HomePinStore(kv)
        val events = mutableListOf<ServerInvalidationEvent>()

        val repo = ServerRepository(
            store = kv,
            platformStore = platformStore,
            knownHostStore = knownHostStore,
            customTitleStore = customTitleStore,
            homePinStore = homePinStore,
            onServerInvalidated = { events += it },
        )

        val srv1 = ServerProfile(
            id = "srv-1",
            name = "Mac Mini",
            host = "203.0.113.10",
            port = 22,
            username = "ops",
            authMethod = SshAuthMethod.DEVICE_KEY,
            identityKeyId = "dev-key-1",
            hardwareKeyPolicy = HardwareKeyPolicy.BIOMETRIC_BURST,
            jumpChain = listOf(SshJumpHost(id = "j1", host = "198.51.100.5", port = 2222, username = "jump")),
        )
        repo.add(srv1)
        platformStore.record("srv-1", ServerPlatform.DARWIN)
        knownHostStore.trust(
            KnownHostEntry("203.0.113.10", 22, "ecdsa-sha2-nistp256", "SHA256:old", "2026-12-28T00:00:00Z"),
        )
        customTitleStore.setByKey("srv-1", "hc:t1", "Build Agent")
        homePinStore.pin("srv-1", "hc:t1", HomePinSource.HOST_HC, "Build Agent")

        // Editing non-endpoint field (name) preserves platform, host key, and custom titles!
        repo.update(srv1.copy(name = "Mac Mini Renamed"))
        assertEquals(ServerPlatform.DARWIN, platformStore.read("srv-1"))
        assertEquals(HostKeyTrustResult.MATCHED, knownHostStore.verify("203.0.113.10", 22, "ecdsa-sha2-nistp256", "SHA256:old"))
        assertEquals("Build Agent", customTitleStore.getByKey("srv-1", "hc:t1"))
        assertTrue(events.isEmpty())

        // Editing host or port triggers M35 invalidation: clears platform, purges old host key, clears custom titles & pins, fires callback
        repo.update(srv1.copy(name = "Mac Mini Renamed", host = "203.0.113.20", port = 2222))
        assertNull(platformStore.read("srv-1"))
        assertEquals(HostKeyTrustResult.UNKNOWN, knownHostStore.verify("203.0.113.10", 22, "ecdsa-sha2-nistp256", "SHA256:old"))
        assertNull(customTitleStore.getByKey("srv-1", "hc:t1"))
        assertTrue(homePinStore.list().isEmpty(), "M35 EndpointChanged must clear stale home pins for that server")
        assertEquals(1, events.size)
        assertTrue(events[0] is ServerInvalidationEvent.EndpointChanged)

        // Re-record platform and delete server -> M35 invalidation removes platform, titles, pins, and fires Deleted
        platformStore.record("srv-1", ServerPlatform.LINUX)
        knownHostStore.trust(
            KnownHostEntry("203.0.113.20", 2222, "ecdsa-sha2-nistp256", "SHA256:new", "2026-12-28T01:00:00Z"),
        )
        assertTrue(repo.delete("srv-1", purgeHostKey = true))
        assertNull(repo.get("srv-1"))
        assertNull(platformStore.read("srv-1"))
        assertEquals(HostKeyTrustResult.UNKNOWN, knownHostStore.verify("203.0.113.20", 2222, "ecdsa-sha2-nistp256", "SHA256:new"))
        assertTrue(homePinStore.list().isEmpty())
        assertEquals(2, events.size)
        assertTrue(events[1] is ServerInvalidationEvent.Deleted)
    }

    @Test
    fun sessionCustomTitleStoreHandlesPartialHcKeysAndCleansStalePartialEntries() = runTest {
        val kv = InMemoryKeyValueStore()
        val titles = SessionCustomTitleStore(kv)

        val partialTarget = SessionTarget(
            provider = SessionProvider.HC,
            identity = "",
            name = "t7a",
            hcSession = "default",
            hcCoreId = "core-1",
        )
        val fullTarget = partialTarget.copy(
            hcSocket = "/tmp/hc.sock",
            hcCreatedMs = 1700000001234L,
        )

        assertTrue(titles.set("srv-1", partialTarget, "  Alpha\u0007 Task  "))
        // Full target resolves partial title
        assertEquals("Alpha Task", titles.get("srv-1", fullTarget))

        // Renaming full target removes stale partial key and stores exact key
        assertTrue(titles.set("srv-1", fullTarget, "Beta Task"))
        assertEquals("Beta Task", titles.get("srv-1", fullTarget))
        val all = titles.readAll()["srv-1"]!!
        assertEquals(1, all.size)
        assertTrue(all.containsKey(fullTarget.canonicalIdentity))
    }

    @Test
    fun homePinStoreSupportsPinUnpinReorderAndProtectsUnknownVersion() = runTest {
        val kv = InMemoryKeyValueStore()
        val pins = HomePinStore(kv)

        pins.pin("srv-1", "id-a", HomePinSource.HOST_HC, "Alpha")
        pins.pin("srv-1", "id-b", HomePinSource.LOCAL, "Beta")
        pins.pin("srv-2", "id-c", HomePinSource.LOCAL, "Gamma")

        val initial = pins.list()
        assertEquals(listOf("Alpha", "Beta", "Gamma"), initial.map { it.shortTitle })
        assertEquals(listOf(0, 1, 2), initial.map { it.rank })

        // Reorder
        val reordered = pins.reorder(listOf("target:srv-2/id-c", "target:srv-1/id-a", "target:srv-1/id-b"))
        assertEquals(listOf("Gamma", "Alpha", "Beta"), reordered.map { it.shortTitle })
        assertEquals(listOf(0, 1, 2), reordered.map { it.rank })

        // Unpin
        val afterUnpin = pins.unpin("srv-1", "id-a")
        assertEquals(listOf("Gamma", "Beta"), afterUnpin.map { it.shortTitle })

        // Future version document is protected (not overwritten)
        val kvFuture = InMemoryKeyValueStore()
        kvFuture.setString("shinphony.homePins.v1", """{"version":99,"records":[]}""")
        val futurePins = HomePinStore(kvFuture)
        assertTrue(futurePins.list().isEmpty())
        val writesBefore = kvFuture.writeCount
        futurePins.pin("srv-1", "id-x", HomePinSource.LOCAL, "ShouldNotOverwrite")
        assertEquals(writesBefore, kvFuture.writeCount)
    }

    @Test
    fun terminalAppearanceStoreRoundTripsAppearanceAndKeyBarConfig() = runTest {
        val kv = InMemoryKeyValueStore()
        val store = TerminalAppearanceStore(kv)

        assertEquals(TerminalAppearance.DEFAULT, store.loadAppearance())

        val appearance = TerminalAppearance(
            fontFamily = TerminalBundledFont.FIRA_CODE,
            fontSize = 15.5,
            cursorStyle = TerminalCursorStyle.BAR,
            cursorBlink = false,
            palette = TerminalPaletteChoice.TOKYO_NIGHT,
            frameRateMode = TerminalFrameRateMode.HZ_120,
            autoPalettePair = TerminalAutoPalettePair(
                enabled = true,
                light = BuiltInTerminalPaletteId.GITHUB_LIGHT,
                dark = BuiltInTerminalPaletteId.CATPPUCCIN_MOCHA,
            ),
        )
        store.saveAppearance(appearance)
        assertEquals(appearance, store.loadAppearance())
        assertEquals(appearance, store.observeAppearance().first())

        val keyBar = KeyBarConfig(
            actions = listOf(
                TerminalAccessoryAction.ESCAPE,
                TerminalAccessoryAction.TAB,
                TerminalAccessoryAction.TMUX,
                TerminalAccessoryAction.PAGE_UP,
                TerminalAccessoryAction.PAGE_DOWN,
                TerminalAccessoryAction.CTRL_C,
            ),
            pinnedActions = listOf(
                TerminalAccessoryAction.SWITCHER,
                TerminalAccessoryAction.VOICE,
                TerminalAccessoryAction.ENTER,
            ),
            customActions = listOf(
                TerminalCustomAction(
                    id = "c1",
                    label = "Git Status",
                    kind = TerminalCustomActionKind.TEXT,
                    text = "git status",
                    appendEnter = true,
                ),
                TerminalCustomAction(
                    id = "c2",
                    label = "Find",
                    kind = TerminalCustomActionKind.SHORTCUT,
                    shortcutKey = TerminalShortcutKey.R,
                    shortcutModifiers = TerminalShortcutModifiers(control = true),
                ),
            ),
        )
        store.saveKeyBarConfig(keyBar)
        assertEquals(keyBar.withNormalized(), store.loadKeyBarConfig())
    }
}
