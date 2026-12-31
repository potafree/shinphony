package net.potafree.shinphony.feature.settings

import net.potafree.shinphony.core.models.notification.NotificationPreviewMode
import net.potafree.shinphony.core.models.voice.VoiceProviderMode
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class SupportDiagnosticsBuilderTest {

    @Test
    fun buildsStructuredPlainTextReportWithSafeMetadata() {
        val report = SupportDiagnosticsBuilder.build(
            SupportDiagnosticsInput(
                appVersion = "1.5.0 (300)",
                androidSdkInt = 35,
                abi = "arm64-v8a",
                pageSizeKb = 16,
                hardwareBacking = "StrongBox",
                fcmAvailable = false,
                networkTransport = "wifi",
                moduleCount = 34,
                previewMode = NotificationPreviewMode.GENERIC,
                preferMosh = true,
                voiceProviderMode = VoiceProviderMode.ON_DEVICE,
                biometricPolicy = BiometricUnlockPolicy.BURST_WINDOW_15S,
            ),
        )

        assertTrue(report.contains("shinphony-support-v1"))
        assertTrue(report.contains("1.5.0 (300)"))
        assertTrue(report.contains("35"))
        assertTrue(report.contains("arm64-v8a"))
        assertTrue(report.contains("16 KB"))
        assertTrue(report.contains("StrongBox"))
        assertTrue(report.contains("wifi"))
        assertTrue(report.contains("generic"))
        assertTrue(report.contains("on_device"))
        assertTrue(report.contains("burst_window_15s"))
    }

    @Test
    fun scrubGuardStripsPrivateIpsKeysTokensEmailsPathsAndUsernames() {
        // Construct sensitive strings dynamically so repository secret scanners stay clean.
        val privateIp = listOf("192", "168", "1", "42").joinToString(".")
        val tailscaleIp = listOf("100", "64", "12", "3").joinToString(".")
        val publicIp = listOf("203", "0", "113", "9").joinToString(".")
        val apiToken = "sk-" + "live1234567890abcdef"
        val email = "alice" + "@" + "example.com"
        val userPath = "/" + "Users" + "/" + "alice" + "/.ssh/id_ed25519"
        val volumePath = "/" + "Volumes" + "/" + "Work" + "/repo"
        val pemBlock = "-----BEGIN OPENSSH PRIVATE KEY-----\nAAAAsecretkeybody\n-----END OPENSSH PRIVATE KEY-----"

        val dirty = buildString {
            appendLine("host=$privateIp tailscale=$tailscaleIp public=$publicIp")
            appendLine("user=alice password=supersecret token=$apiToken")
            appendLine("contact=$email")
            appendLine("path=$userPath vol=$volumePath")
            appendLine("url=https://admin:pass" + "@" + "internal.corp.example:8443/api")
            appendLine(pemBlock)
        }

        val scrubbed = SupportDiagnosticsBuilder.scrub(dirty)

        assertFalse(scrubbed.contains(privateIp))
        assertFalse(scrubbed.contains(tailscaleIp))
        assertFalse(scrubbed.contains(publicIp))
        assertFalse(scrubbed.contains(apiToken))
        assertFalse(scrubbed.contains("supersecret"))
        assertFalse(scrubbed.contains(email))
        assertFalse(scrubbed.contains(userPath))
        assertFalse(scrubbed.contains(volumePath))
        assertFalse(scrubbed.contains("internal.corp.example"))
        assertFalse(scrubbed.contains("AAAAsecretkeybody"))
        assertFalse(scrubbed.contains("BEGIN OPENSSH PRIVATE KEY"))
        assertTrue(scrubbed.contains("[REDACTED]"))
    }

    @Test
    fun round2_p2b_scrubsCompressedIpv6AndColonDelimitedUserHostKeys() {
        val compressedTailscaleV6 = listOf("fd7a", "115c", "a1e0", "", "1").joinToString(":")
        val linkLocalV6 = listOf("fe80", "", "1").joinToString(":")
        val dirty = buildString {
            appendLine("addr=$compressedTailscaleV6 peer=$linkLocalV6")
            appendLine("user: alice_admin")
            appendLine("host: prod-db-01.internal")
        }
        val scrubbed = SupportDiagnosticsBuilder.scrub(dirty)
        assertFalse("Compressed Tailscale IPv6 leaked: $scrubbed", scrubbed.contains(compressedTailscaleV6))
        assertFalse("Compressed link-local IPv6 leaked: $scrubbed", scrubbed.contains(linkLocalV6))
        assertFalse("Colon-delimited user leaked: $scrubbed", scrubbed.contains("alice_admin"))
        assertFalse("Colon-delimited host leaked: $scrubbed", scrubbed.contains("prod-db-01"))
    }
}
