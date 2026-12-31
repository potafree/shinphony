package net.potafree.shinphony.core.routing

import net.potafree.shinphony.core.models.session.SessionProvider
import net.potafree.shinphony.core.models.session.SessionTarget
import net.potafree.shinphony.core.models.session.SessionTitleSanitizer

/**
 * Presentation-only display title resolution (exact iOS PR #1056 Name-First parity).
 * The caller retains the binding, persisted custom title, and route separately.
 */
data class SessionDisplayTitle(
    val primary: String,
    val harness: String? = null,
    val disambiguator: String? = null,
) {
    val metadata: List<String>
        get() = listOfNotNull(secondaryHarness(harness, primary), disambiguator)
            .filter { it != primary }

    data class Sibling(
        val id: String,
        val title: SessionDisplayTitle,
        val host: String,
        val address: String,
        val space: String? = null,
    )

    companion object {
        private val shellNoise: Set<String> = setOf(
            "terminal", "shell", "zsh", "bash", "fish", "sh", "dash", "ksh",
            "cmd", "cmd.exe", "powershell", "pwsh", "node", "python", "python3",
        )

        fun secondaryHarness(harness: String?, beside: String): String? {
            if (harness == null) return null
            val name = beside.lowercase()
            val aliases = harnessAliases(harness)
            val alreadyPresent = aliases.any { alias ->
                val lower = alias.lowercase()
                name == lower || name.startsWith("$lower — ") || name.startsWith("$lower · ")
            }
            return if (alreadyPresent) null else harness
        }

        fun boundedName(value: String?, max: Int = 512): String? {
            if (value == null || value.length > max) return null
            var i = 0
            while (i < value.length) {
                val cp = value.codePointAt(i)
                if (cp < 32 || cp == 127 || cp in 0x202A..0x202E || cp in 0x2066..0x2069) {
                    return null
                }
                i += Character.charCount(cp)
            }
            val trimmed = value.trim()
            return trimmed.ifEmpty { null }
        }

        fun harnessAliases(raw: String?): List<String> {
            val bounded = boundedName(raw) ?: return emptyList()
            return when (val value = bounded.lowercase()) {
                "claude", "claude code", "claude-code" -> listOf("Claude Code", "claude", "claude-code")
                "codex" -> listOf("Codex")
                "agy", "antigravity" -> listOf("Antigravity", "agy")
                "pi", "π" -> listOf("Pi", "π")
                "dsh" -> listOf("dsh")
                "omp" -> listOf("omp")
                else -> if (value in shellNoise) emptyList() else listOf(raw!!)
            }
        }

        fun matchesHarness(raw: String?, query: String): Boolean {
            val needle = query.lowercase()
            return harnessAliases(raw).any { it.lowercase().contains(needle) }
        }

        fun isShellNoise(raw: String?): Boolean {
            val bounded = boundedName(raw)?.lowercase() ?: return false
            return bounded in shellNoise
        }

        fun folder(directory: String?): String? {
            if (directory == null) return null
            val segments = directory.split('/', '\\').filter { it.isNotEmpty() }
            return segments.lastOrNull()?.let { boundedName(it) }
        }

        fun hasVerifiedHcIdentity(target: SessionTarget): Boolean =
            target.provider == SessionProvider.HC &&
                target.hcSession.isNotBlank() &&
                !target.hcSocket.isNullOrBlank() &&
                !target.hcCoreId.isNullOrBlank() &&
                target.name.isNotBlank() &&
                target.hcCreatedMs != null

        fun sameVerifiedHcBinding(a: SessionTarget, b: SessionTarget): Boolean =
            hasVerifiedHcIdentity(a) &&
                hasVerifiedHcIdentity(b) &&
                a.canonicalIdentity == b.canonicalIdentity

        /**
         * Resolves a Name-First display title:
         * - For [SessionProvider.HC]:
         *   1. Manual Shinphony rename (`hasCustomTitle == true` openTitle or persisted `customTitle`)
         *   2. `hcName` (Herdr custom name — prefers live snapshot when incarnation matches & known)
         *   3. `hcSpace` (Herdr Space name)
         *   4. `folder(directory)` (last non-empty POSIX or Windows path segment)
         *   5. `target.name` (Herdr address fallback)
         *   NEVER uses auto-generated `hcTitle` or raw agent prompt text as primary session title.
         * - For `.TMUX`, `.REX`, `.SSH`:
         *   1. Manual rename (`hasCustomTitle == true` openTitle or persisted `customTitle`)
         *   2. `target.name` / `folder(directory)` / fallback.
         */
        fun resolve(
            openTitle: String? = null,
            hasCustomTitle: Boolean? = null,
            customTitle: String? = null,
            target: SessionTarget? = null,
            liveTarget: SessionTarget? = null,
            liveHcNameKnown: Boolean = false,
            agent: String? = null,
            serverName: String? = null,
        ): SessionDisplayTitle {
            val live = liveTarget?.takeIf { candidate ->
                target != null && sameVerifiedHcBinding(target, candidate)
            }
            val facts = live ?: target
            val harness = harnessAliases(agent).firstOrNull()

            // 1. Manual Shinphony rename always wins.
            if (hasCustomTitle == true) {
                SessionTitleSanitizer.sanitize(openTitle)?.let {
                    return SessionDisplayTitle(primary = it, harness = harness)
                }
            }
            SessionTitleSanitizer.sanitize(customTitle)?.let {
                return SessionDisplayTitle(primary = it, harness = harness)
            }

            if (target == null || target.provider != SessionProvider.HC) {
                val primary = boundedName(target?.name)
                    ?: folder(target?.directory)
                    ?: boundedName(openTitle)
                    ?: boundedName(serverName)
                    ?: ""
                return SessionDisplayTitle(primary = primary, harness = harness)
            }

            // 2. Herdr custom name (prefer live snapshot when incarnation matches and hcNameKnown is true).
            val explicitName = when {
                live != null && liveHcNameKnown -> boundedName(live.hcName)
                hasVerifiedHcIdentity(target) -> boundedName(target.hcName)
                else -> boundedName(facts?.hcName)
            }
            // 3. hcSpace -> 4. folder(directory) -> 5. target.name (never hcTitle).
            val primary = explicitName
                ?: boundedName(facts?.hcSpace)
                ?: folder(facts?.directory)
                ?: target.name
            return SessionDisplayTitle(primary = primary, harness = harness)
        }

        /**
         * Disambiguates colliding siblings (same primary title and same harness) before filtering.
         * - Different hosts -> disambiguator is host name.
         * - Same host, distinct addresses -> disambiguator is address (e.g. `t1`, `t2`).
         * - Same host and identical address -> disambiguator is `<address> #<ordinal>`.
         */
        fun disambiguate(siblings: List<Sibling>): Map<String, SessionDisplayTitle> {
            val result = LinkedHashMap<String, SessionDisplayTitle>(siblings.size)
            val groups = siblings.groupBy { it.title.primary }
            for (group in groups.values) {
                for (sibling in group) {
                    var title = sibling.title
                    val sameHarness = group.filter { it.title.harness == title.harness }
                    if (sameHarness.size > 1) {
                        val sameHost = sameHarness.filter { it.host == sibling.host }
                        if (sameHost.size == 1) {
                            title = title.copy(disambiguator = sibling.host)
                        } else {
                            val sameAddress = sameHost
                                .filter { it.address == sibling.address }
                                .sortedBy { it.id }
                            val address = sibling.address
                            val disambiguator = if (sameAddress.size > 1) {
                                val ordinal = sameAddress.indexOfFirst { it.id == sibling.id }
                                listOf(address, "#${ordinal + 1}")
                                    .filter { it.isNotEmpty() }
                                    .joinToString(" ")
                            } else {
                                address
                            }
                            title = title.copy(disambiguator = disambiguator)
                        }
                    }
                    result[sibling.id] = title
                }
            }
            return result
        }
    }
}
