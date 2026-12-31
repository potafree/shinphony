package net.potafree.shinphony.core.models.server

import java.util.Base64
import org.junit.jupiter.api.Assertions.*
import org.junit.jupiter.api.Test

class OpenSshConfigParserTest {
    @Test
    fun parsesProxyJumpIdentityAndRemoteCommand() {
        val host = OpenSshConfigParser.parse("""
            Host prod
              HostName prod.example.com
              User deploy
              Port 2222
              IdentityFile ~/.ssh/prod
              ProxyJump root@jump1:2200,jump2.example.com
              RemoteCommand cd /srv/app
        """.trimIndent(), "alice").single()
        assertEquals("prod", host.name)
        assertEquals("prod.example.com", host.host)
        assertEquals("deploy", host.username)
        assertEquals(2222, host.port)
        assertTrue(host.usesIdentityFile)
        assertEquals("~/.ssh/prod", host.identityFile)
        assertEquals("/srv/app", host.workspacePath)
        assertEquals(listOf("root@jump1:2200", "jump2.example.com"), host.jumpChain.map { it.displayAddress })
    }

    @Test
    fun quotedValuesInlineCommentsAndEquals() {
        val host = OpenSshConfigParser.parse("""
            # Leading comment
            Host="prod app" # Display name
              HostName = "prod.example.com"
              User=deploy
              Port "2222"
              IdentityFile "~/.ssh/prod key"
              IdentityFile='~/.ssh/another#key'
              ProxyJump="ops@[2001:db8::10]:2200,jump.example.com"
              RemoteCommand=cd -- "/srv/app prod"; exec "${'$'}SHELL" -l
        """.trimIndent().replace("\n", "\r\n"), "alice").single()
        assertEquals("prod app", host.name)
        assertEquals("prod.example.com", host.host)
        assertEquals("deploy", host.username)
        assertEquals(2222, host.port)
        assertEquals(listOf("~/.ssh/prod key", "~/.ssh/another#key"), host.identityFiles)
        assertEquals("/srv/app prod", host.workspacePath)
        assertEquals(listOf("ops@[2001:db8::10]:2200", "jump.example.com"), host.jumpChain.map { it.displayAddress })
    }

    @Test
    fun importsConcreteAliasesWithAndWithoutExplicitHostNames() {
        val hosts = OpenSshConfigParser.parse("""
            Host prod prod-short *.example.com !blocked ?-only
              HostName prod.example.com
              User deploy
              Port 2200
              IdentityFile ~/.ssh/prod
              ProxyJump bastion.example.com
              RemoteCommand cd /srv/prod
            Host staging qa-host
              User qa
        """.trimIndent(), "alice")
        assertEquals(listOf("prod", "prod-short", "staging", "qa-host"), hosts.map { it.name })
        assertEquals(listOf("prod.example.com", "prod.example.com", "staging", "qa-host"), hosts.map { it.host })
        assertEquals(listOf("deploy", "deploy", "qa", "qa"), hosts.map { it.username })
        assertEquals(listOf(2200, 2200, 22, 22), hosts.map { it.port })
        assertEquals("~/.ssh/prod", hosts[1].identityFile)
        assertEquals("/srv/prod", hosts[1].workspacePath)
        assertEquals("bastion.example.com", hosts[1].jumpChain.single().host)
    }

    @Test
    fun skipsInvalidProfilesAndUsesLocalUsername() {
        val config = """
            Host bad-port
              Port 70000
            Host zero-port
              Port 0
            Host empty-user
              User
            Host empty-host
              HostName ""
            Host good
              Port 2200
            Host non-numeric
              Port invalid
        """.trimIndent()
        val hosts = OpenSshConfigParser.parse(config, "localuser")
        assertEquals(listOf("good", "non-numeric"), hosts.map { it.name })
        assertEquals(listOf(2200, 22), hosts.map { it.port })
        assertTrue(hosts.all { it.username == "localuser" })
        assertTrue(OpenSshConfigParser.parse(config, "").isEmpty())
    }

    @Test
    fun skipsWildcardOnlyBlocksAndInheritsStandaloneDefaults() {
        val hosts = OpenSshConfigParser.parse("""
            Host *
              User default-user
              Port 2200
              IdentityFile ~/.ssh/default
            Host * prod
              HostName prod.example.com
              User deploy
            Host ?-only *.example.com !blocked
              HostName ignored.example.com
            Host staging
              Port 65535
            Host *
              ProxyJump jump.example.com
        """.trimIndent(), "alice")
        assertEquals(listOf("prod", "staging"), hosts.map { it.name })
        assertEquals(listOf("deploy", "default-user"), hosts.map { it.username })
        assertEquals(listOf(2200, 65535), hosts.map { it.port })
        assertTrue(hosts.all { it.identityFile == "~/.ssh/default" })
        assertTrue(hosts.all { it.jumpChain.single().host == "jump.example.com" })
    }

    @Test
    fun deduplicatesRepeatedAliasesAndAccumulatesIdentityFiles() {
        val host = OpenSshConfigParser.parse("""
            Host prod prod
              User deploy
              IdentityFile ~/.ssh/first
            Host PROD
              User ignored
              HostName prod.example.com
              IdentityFile ~/.ssh/second
              IdentityFile ~/.ssh/first
        """.trimIndent(), "alice").single()
        assertEquals("prod", host.name)
        assertEquals("deploy", host.username)
        assertEquals("prod.example.com", host.host)
        assertEquals(listOf("~/.ssh/first", "~/.ssh/second"), host.identityFiles)
    }

    @Test
    fun preservesProxyCommandAndConvertsProfileDraft() {
        val host = OpenSshConfigParser.parse("""
            Host prod
              User deploy
              IdentityFile ~/.ssh/id
              ProxyCommand ssh -W "%h:%p" jump.example.com # Comment
              RemoteCommand cd /srv/app
        """.trimIndent(), "alice").single()
        assertEquals("ssh -W \"%h:%p\" jump.example.com", host.proxyCommand)
        val draft = host.toServerProfile("draft-id")
        assertEquals("draft-id", draft.id)
        assertEquals("prod", draft.name)
        assertEquals("deploy", draft.username)
        assertEquals(SshAuthMethod.PRIVATE_KEY, draft.authMethod)
        assertNull(draft.identityKeyId)
        assertEquals("/srv/app", draft.workspacePath)
        val withJump = OpenSshConfigParser.parse("Host direct\n ProxyJump ops@jump:2200", "alice")
            .single().toServerProfile("other")
        assertEquals("jump", withJump.jumpChain.single().host)
        assertEquals("ops", withJump.jumpChain.single().username)
        assertEquals(2200, withJump.jumpChain.single().port)
    }

    @Test
    fun parsesWindowsWorkspacePaths() {
        val encoded = Base64.getEncoder().encodeToString("Set-Location -LiteralPath 'C:\\Encoded Repo'".toByteArray(Charsets.UTF_16LE))
        val hosts = OpenSshConfigParser.parse("""
            Host win-cmd
              RemoteCommand cd /d "C:\Users\tester\Repo Cmd"
            Host win-ps
              RemoteCommand powershell -NoExit -Command "Set-Location -LiteralPath 'C:\Users\tester\Repo PS'"
            Host win-direct
              RemoteCommand Set-Location -LiteralPath "C:\Users\tester\Repo Direct"
            Host win-encoded
              RemoteCommand powershell -NoExit -EncodedCommand $encoded
        """.trimIndent(), "alice")
        assertEquals(listOf("C:\\Users\\tester\\Repo Cmd", "C:\\Users\\tester\\Repo PS", "C:\\Users\\tester\\Repo Direct", "C:\\Encoded Repo"), hosts.map { it.workspacePath })
    }

    @Test
    fun parsesAndFormatsProxyJumpIncludingIpv6() {
        val jumps = OpenSshConfigParser.parseProxyJump("ops@[2001:db8::10]:2200, [fe80::1], 2001:db8::20, jump.example.com:2022, none@ ")
        assertEquals(listOf("2001:db8::10", "fe80::1", "2001:db8::20", "jump.example.com"), jumps.map { it.host })
        assertEquals(listOf(2200, 22, 22, 2022), jumps.map { it.port })
        assertEquals("ops", jumps.first().username)
        assertEquals("ops@[2001:db8::10]:2200, [fe80::1], [2001:db8::20], jump.example.com:2022", OpenSshConfigParser.formatProxyJump(jumps))
        assertTrue(OpenSshConfigParser.parseProxyJump("none").isEmpty())
    }

    @Test
    fun resolvesIdentityPathsAcrossPlatformsAndExpandsTokens() {
        val unix = mapOf("HOME" to "/home/alice", "USER" to "alice")
        for (path in listOf(" ~/.ssh/id ", "${'$'}{HOME}/.ssh/id", "${'$'}HOME/.ssh/id", "\"/home/alice/.ssh/id\"")) {
            assertEquals("/home/alice/.ssh/id", OpenSshConfigParser.resolveLocalIdentityFilePath(path, unix, false))
        }
        val windows = mapOf("USERPROFILE" to "C:\\Users\\Alice")
        for (path in listOf("~\\.ssh\\id", "%USERPROFILE%\\.ssh\\id")) {
            assertEquals("C:\\Users\\Alice\\.ssh\\id", OpenSshConfigParser.resolveLocalIdentityFilePath(path, windows, true))
        }
        assertEquals("D:\\Users\\Alice\\.ssh\\id", OpenSshConfigParser.resolveLocalIdentityFilePath(
            "~\\.ssh\\id", mapOf("HOMEDRIVE" to "D:", "HOMEPATH" to "\\Users\\Alice"), true))
        assertEquals("/home/alice/.ssh/deploy@prod:2200-prod-%-alice-/home/alice",
            OpenSshConfigParser.resolveLocalIdentityFilePath("~/.ssh/%r@%h:%p-%n-%%-%u-%d", unix, false, "prod", 2200, "deploy", "prod"))
        assertEquals("C:\\Users\\Alice\\.ssh\\Administrator@win-22-win-prod",
            OpenSshConfigParser.resolveLocalIdentityFilePath("~\\.ssh\\%r@%h-%p-%n", windows, true, "win", 22, "Administrator", "win-prod"))
    }
}
