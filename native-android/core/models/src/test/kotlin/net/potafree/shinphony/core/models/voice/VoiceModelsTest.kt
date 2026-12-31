package net.potafree.shinphony.core.models.voice

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test

class VoiceModelsTest {

    @Test
    fun voiceProviderModeParsesRawValuesWithOnDeviceDefault() {
        assertEquals(VoiceProviderMode.ON_DEVICE, VoiceProviderMode.byRawValue("on_device"))
        assertEquals(VoiceProviderMode.CLOUD_WHISPER, VoiceProviderMode.byRawValue("cloud_whisper"))
        assertEquals(VoiceProviderMode.CLOUD_WHISPER, VoiceProviderMode.byRawValue("  CLOUD_WHISPER  "))
        assertEquals(VoiceProviderMode.ON_DEVICE, VoiceProviderMode.byRawValue(null))
        assertEquals(VoiceProviderMode.ON_DEVICE, VoiceProviderMode.byRawValue(""))
        assertEquals(VoiceProviderMode.ON_DEVICE, VoiceProviderMode.byRawValue("bogus"))
        assertEquals("on_device", VoiceProviderMode.ON_DEVICE.rawValue)
        assertEquals("cloud_whisper", VoiceProviderMode.CLOUD_WHISPER.rawValue)
    }

    @Test
    fun voiceCloudConfigDefaultsNormalizesValidatesAndContainsNoSecrets() {
        val defaults = VoiceCloudConfig()
        assertEquals("https://api.openai.com/v1/audio/transcriptions", VoiceCloudConfig.DEFAULT_ENDPOINT_URL)
        assertEquals("whisper-1", VoiceCloudConfig.DEFAULT_MODEL)
        assertEquals(VoiceCloudConfig.DEFAULT_ENDPOINT_URL, defaults.endpointUrl)
        assertEquals(VoiceCloudConfig.DEFAULT_MODEL, defaults.model)
        assertEquals("", defaults.languageHint)
        assertTrue(defaults.isValidEndpoint())

        // Normalization trims whitespace, strips trailing slashes, falls back to default model
        val normalized = VoiceCloudConfig(
            endpointUrl = "  https://api.example.com/v1/audio/transcriptions///  ",
            model = "   ",
            languageHint = "  ja  ",
        ).normalized()
        assertEquals("https://api.example.com/v1/audio/transcriptions", normalized.endpointUrl)
        assertEquals(VoiceCloudConfig.DEFAULT_MODEL, normalized.model)
        assertEquals("ja", normalized.languageHint)
        assertTrue(normalized.isValidEndpoint())

        // Loopback HTTP allowed for local whisper servers
        assertTrue(VoiceCloudConfig(endpointUrl = "http://localhost:8000/v1/audio/transcriptions").isValidEndpoint())
        assertTrue(VoiceCloudConfig(endpointUrl = "http://127.0.0.1:9000/inference").isValidEndpoint())
        assertTrue(VoiceCloudConfig(endpointUrl = "http://[::1]:9000/inference").isValidEndpoint())

        // Insecure non-localhost or malformed endpoints rejected
        assertFalse(VoiceCloudConfig(endpointUrl = "http://api.example.com/v1/audio/transcriptions").isValidEndpoint())
        assertFalse(VoiceCloudConfig(endpointUrl = "ftp://api.example.com/audio").isValidEndpoint())
        assertFalse(VoiceCloudConfig(endpointUrl = "").isValidEndpoint())
        assertFalse(VoiceCloudConfig(endpointUrl = "https://").isValidEndpoint())
        assertFalse(VoiceCloudConfig(endpointUrl = "https://user:pass@localhost:8443/v1").isValidEndpoint())
        assertFalse(VoiceCloudConfig(endpointUrl = "not a url").isValidEndpoint())

        // Guard against secret fields ever being added to VoiceCloudConfig
        val propertyNames = VoiceCloudConfig::class.java.declaredFields.map { it.name.lowercase() }
        assertTrue(propertyNames.none { it.contains("key") || it.contains("secret") || it.contains("token") })
    }
}
