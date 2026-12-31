package net.potafree.shinphony.core.store

import kotlinx.coroutines.flow.first
import kotlinx.coroutines.test.runTest
import net.potafree.shinphony.core.models.notification.PushRelayBinding
import net.potafree.shinphony.core.models.notification.RelayInventoryItem
import net.potafree.shinphony.core.models.notification.RelayOfflineInventorySnapshot
import net.potafree.shinphony.core.models.voice.VoiceCloudConfig
import net.potafree.shinphony.core.models.voice.VoiceProviderMode
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test

class RelayAndVoiceRepositoriesTest {

    @Test
    fun pushRelayBindingRepositoryStoresLoadsObservesClearsAndSkipsRedundantWrites() = runTest {
        val kv = InMemoryKeyValueStore()
        val repo = PushRelayBindingRepository(kv)

        assertNull(repo.load())
        assertNull(repo.observe().first())
        assertEquals(0, kv.writeCount, "Reading empty binding must not write")

        // Invalid binding is rejected without writing
        val invalid = PushRelayBinding(
            relayUrl = "http://relay.example.com",
            deviceId = "dev-1",
            fcmTokenHash = "sha256:abc",
            registeredAtEpochMs = 1000L,
        )
        assertFalse(repo.save(invalid))
        assertEquals(0, kv.writeCount)
        assertNull(repo.load())

        val valid = PushRelayBinding(
            relayUrl = "  https://relay.example.com/  ",
            deviceId = "  dev-1  ",
            fcmTokenHash = "  sha256:abc123  ",
            registeredAtEpochMs = 1700000000000L,
            transport = "fcm",
        )
        assertTrue(repo.save(valid))
        val expected = valid.normalized()
        assertEquals(expected, repo.load())
        assertEquals(expected, repo.observe().first())
        val writesAfterSave = kv.writeCount

        // Saving identical binding skips write
        assertFalse(repo.save(expected))
        assertEquals(writesAfterSave, kv.writeCount)

        // Verify persisted JSON contains only non-secret metadata fields
        val raw = kv.getString(PushRelayBindingRepository.KEY)!!
        assertFalse(raw.contains("privateKey"))
        assertFalse(raw.contains("secret"))

        assertTrue(repo.clear())
        assertNull(repo.load())
        assertNull(repo.observe().first())
        assertFalse(repo.clear())
    }

    @Test
    fun pushRelayBindingRepositoryRejectsCorruptOrInvalidStoredJsonWithoutWriting() = runTest {
        val kv = InMemoryKeyValueStore()
        kv.setString(
            PushRelayBindingRepository.KEY,
            """{"relayUrl":"http://relay.example.com","deviceId":"d","fcmTokenHash":"h","registeredAtEpochMs":1,"transport":"fcm"}""",
        )
        val repo = PushRelayBindingRepository(kv)
        val writesBefore = kv.writeCount
        assertNull(repo.load())
        assertEquals(writesBefore, kv.writeCount, "Read side must not perform disk writes")

        kv.setString(PushRelayBindingRepository.KEY, "{not-valid-json")
        val writesBeforeCorrupt = kv.writeCount
        assertNull(repo.load())
        assertEquals(writesBeforeCorrupt, kv.writeCount)
    }

    @Test
    fun relayOfflineInventoryRepositoryCachesPerServerAndEnforces64x64Bounds() = runTest {
        val kv = InMemoryKeyValueStore()
        val repo = RelayOfflineInventoryRepository(kv)

        assertTrue(repo.loadAll().isEmpty())
        assertNull(repo.load("srv-1"))
        assertEquals(0, kv.writeCount)

        val snap1 = RelayOfflineInventorySnapshot(
            serverId = "srv-1",
            capturedAtEpochMs = 1000L,
            items = listOf(
                RelayInventoryItem("hc:1", "Agent 1", "working", "Running tests", 100L),
                RelayInventoryItem("hc:2", "Agent 2", "waiting", "Needs review", 200L),
                RelayInventoryItem("  ", "Invalid", "idle", "", 300L),
                RelayInventoryItem("hc:2", "Agent 2 Updated", "done", "Finished", 250L),
            ),
        )
        assertTrue(repo.save(snap1))
        val loaded1 = repo.load("srv-1")!!
        assertEquals(2, loaded1.items.size)
        // Newest updatedAtEpochMs comes first, duplicate sessionKey deduplicated to latest
        assertEquals("hc:2", loaded1.items[0].sessionKey)
        assertEquals("Agent 2 Updated", loaded1.items[0].title)
        assertEquals("hc:1", loaded1.items[1].sessionKey)
        assertEquals(loaded1, repo.observe("srv-1").first())

        val writesAfterFirst = kv.writeCount
        assertFalse(repo.save(loaded1))
        assertEquals(writesAfterFirst, kv.writeCount)

        // Cap items per server at 64 (keep freshest by updatedAtEpochMs)
        val manyItems = (1..80).map { i ->
            RelayInventoryItem("k:$i", "Item $i", "working", "", i.toLong())
        }
        assertTrue(repo.save(RelayOfflineInventorySnapshot("srv-many", 2000L, manyItems)))
        val loadedMany = repo.load("srv-many")!!
        assertEquals(RelayOfflineInventoryRepository.MAX_ITEMS_PER_SERVER, loadedMany.items.size)
        assertEquals("k:80", loadedMany.items.first().sessionKey)
        assertEquals("k:17", loadedMany.items.last().sessionKey)

        // Cap total servers at 64 (evict oldest capturedAtEpochMs)
        for (i in 1..70) {
            repo.save(
                RelayOfflineInventorySnapshot(
                    serverId = "s-$i",
                    capturedAtEpochMs = 10_000L + i,
                    items = listOf(RelayInventoryItem("item:$i", "Title $i", "idle")),
                ),
            )
        }
        val all = repo.loadAll()
        assertEquals(RelayOfflineInventoryRepository.MAX_SERVERS, all.size)
        assertNull(all["srv-1"], "Oldest snapshot must be evicted")
        assertNull(all["srv-many"], "Second oldest snapshot must be evicted")
        assertEquals("s-70", all.values.maxByOrNull { it.capturedAtEpochMs }?.serverId)
        assertEquals(64, repo.observeAll().first().size)

        assertTrue(repo.remove("s-70"))
        assertFalse(repo.remove("s-70"))
        assertEquals(63, repo.loadAll().size)

        assertTrue(repo.clear())
        assertTrue(repo.loadAll().isEmpty())
        assertFalse(repo.clear())
    }

    @Test
    fun voiceConfigRepositoryPersistsNonSecretModeAndCloudConfigWithValidation() = runTest {
        val kv = InMemoryKeyValueStore()
        val repo = VoiceConfigRepository(kv)

        assertEquals(VoiceProviderMode.ON_DEVICE, repo.loadProviderMode())
        assertEquals(VoiceCloudConfig(), repo.loadCloudConfig())
        assertEquals(0, kv.writeCount)

        assertTrue(repo.saveProviderMode(VoiceProviderMode.CLOUD_WHISPER))
        assertEquals(VoiceProviderMode.CLOUD_WHISPER, repo.loadProviderMode())
        assertEquals(VoiceProviderMode.CLOUD_WHISPER, repo.observeProviderMode().first())
        val writesAfterMode = kv.writeCount
        assertFalse(repo.saveProviderMode(VoiceProviderMode.CLOUD_WHISPER))
        assertEquals(writesAfterMode, kv.writeCount)

        // Reject invalid endpoint without writing
        assertFalse(repo.saveCloudConfig(VoiceCloudConfig(endpointUrl = "http://whisper.example.com/v1")))
        assertEquals(writesAfterMode, kv.writeCount)
        assertEquals(VoiceCloudConfig(), repo.loadCloudConfig())

        val cfg = VoiceCloudConfig(
            endpointUrl = "  https://whisper.example.com/v1/audio/transcriptions/  ",
            model = "  whisper-large-v3  ",
            languageHint = "  zh  ",
        )
        assertTrue(repo.saveCloudConfig(cfg))
        val expected = cfg.normalized()
        assertEquals(expected, repo.loadCloudConfig())
        assertEquals(expected, repo.observeCloudConfig().first())
        val writesAfterCfg = kv.writeCount
        assertFalse(repo.saveCloudConfig(expected))
        assertEquals(writesAfterCfg, kv.writeCount)

        assertTrue(repo.clear())
        assertEquals(VoiceProviderMode.ON_DEVICE, repo.loadProviderMode())
        assertEquals(VoiceCloudConfig(), repo.loadCloudConfig())
        assertFalse(repo.clear())
    }
}
