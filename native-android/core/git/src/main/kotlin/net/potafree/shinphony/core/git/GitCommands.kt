package net.potafree.shinphony.core.git

object GitCommands {
    private val COMMIT_HASH_REGEX = Regex("^[0-9a-fA-F]{4,64}$")

    private fun validateCommitHash(hash: String): String {
        require(COMMIT_HASH_REGEX.matches(hash)) { "Invalid git commit hash" }
        return hash
    }

    fun inRoot(root: String, body: String): String =
        "cd ${GitQuoting.posixQuote(root)} && export GIT_CEILING_DIRECTORIES=\"\${HOME:-/}\" && $body"

    fun status(root: String): String =
        inRoot(root, "git status --porcelain=v1 -b -z --ignored")

    fun windowsStatus(root: String): String =
        GitQuoting.powerShellEncodedCommand(
            "\$ErrorActionPreference = 'Stop'\n" +
                "git -C ${GitQuoting.windowsQuote(root)} status --porcelain=v1 -b -z --ignored\n" +
                "exit \$LASTEXITCODE\n",
        )

    fun diff(root: String, path: String? = null): String {
        if (path == null) {
            return inRoot(root, "git diff --no-ext-diff --find-renames")
        }
        val quotedPath = GitQuoting.posixQuote(path)
        return inRoot(
            root,
            "if git ls-files --error-unmatch -- $quotedPath >/dev/null 2>&1; then " +
                "git diff --no-ext-diff --find-renames -- $quotedPath; " +
                "else " +
                "git diff --no-ext-diff --no-index -- /dev/null $quotedPath || true; " +
                "fi",
        )
    }

    fun windowsDiff(root: String, path: String? = null): String {
        val quotedRoot = GitQuoting.windowsQuote(root)
        if (path == null) {
            return GitQuoting.powerShellEncodedCommand(
                "\$ErrorActionPreference = 'Stop'\n" +
                    "git -C $quotedRoot diff --no-ext-diff --find-renames\n" +
                    "exit \$LASTEXITCODE\n",
            )
        }
        val quotedPath = GitQuoting.windowsQuote(path)
        return GitQuoting.powerShellEncodedCommand(
            "\$ErrorActionPreference = 'Stop'\n" +
                "\$Path = $quotedPath\n" +
                "\$PreviousErrorActionPreference = \$ErrorActionPreference\n" +
                "\$ErrorActionPreference = 'Continue'\n" +
                "try {\n" +
                "  git -C $quotedRoot ls-files --error-unmatch -- \$Path *> \$null\n" +
                "  \$LsFilesExitCode = \$LASTEXITCODE\n" +
                "} finally {\n" +
                "  \$ErrorActionPreference = \$PreviousErrorActionPreference\n" +
                "}\n" +
                "if (\$LsFilesExitCode -eq 0) {\n" +
                "  git -C $quotedRoot diff --no-ext-diff --find-renames -- \$Path\n" +
                "  exit \$LASTEXITCODE\n" +
                "}\n" +
                "\$Empty = New-TemporaryFile\n" +
                "try {\n" +
                "  git -C $quotedRoot diff --no-ext-diff --no-index -- \$Empty.FullName \$Path\n" +
                "  if (\$LASTEXITCODE -eq 1) { exit 0 }\n" +
                "  exit \$LASTEXITCODE\n" +
                "} finally {\n" +
                "  Remove-Item -LiteralPath \$Empty.FullName -Force -ErrorAction SilentlyContinue\n" +
                "}\n",
        )
    }

    fun branches(root: String): String =
        inRoot(root, "git branch -a --format='%(HEAD)%x1f%(refname:short)%x1f%(upstream:short)%x1f%(upstream:track)%x1f%(refname)'")

    fun windowsBranches(root: String): String =
        GitQuoting.powerShellEncodedCommand(
            "\$ErrorActionPreference = 'Stop'\n" +
                "git -C ${GitQuoting.windowsQuote(root)} branch -a " +
                "--format='%(HEAD)%x1f%(refname:short)%x1f%(upstream:short)%x1f%(upstream:track)%x1f%(refname)'\n" +
                "exit \$LASTEXITCODE\n",
        )

    fun recentCommits(root: String, limit: Int = 50, skip: Int = 0): String =
        inRoot(
            root,
            "git log --graph --decorate=short --date=short --all " +
                "--skip $skip -n $limit " +
                "--pretty=format:'%x1f%H%x1f%h%x1f%an%x1f%ad%x1f%D%x1f%s'",
        )

    fun windowsRecentCommits(root: String, limit: Int = 50, skip: Int = 0): String =
        GitQuoting.powerShellEncodedCommand(
            "\$ErrorActionPreference = 'Stop'\n" +
                "git -C ${GitQuoting.windowsQuote(root)} log --graph --decorate=short --date=short --all " +
                "--skip $skip -n $limit " +
                "--pretty=format:'%x1f%H%x1f%h%x1f%an%x1f%ad%x1f%D%x1f%s'\n" +
                "exit \$LASTEXITCODE\n",
        )

    fun showCommit(root: String, hash: String): String {
        val valid = validateCommitHash(hash)
        return inRoot(
            root,
            "git show --stat --patch --find-renames --date=short --pretty=fuller " +
                "--no-ext-diff ${GitQuoting.posixQuote(valid)} --",
        )
    }

    fun windowsShowCommit(root: String, hash: String): String {
        val valid = validateCommitHash(hash)
        return GitQuoting.powerShellEncodedCommand(
            "\$ErrorActionPreference = 'Stop'\n" +
                "git -C ${GitQuoting.windowsQuote(root)} show --stat --patch --find-renames " +
                "--date=short --pretty=fuller --no-ext-diff ${GitQuoting.windowsQuote(valid)} --\n" +
                "exit \$LASTEXITCODE\n",
        )
    }

    fun stage(root: String, path: String): String =
        inRoot(root, "git add -f -- ${GitQuoting.posixQuote(path)}")

    fun windowsStage(root: String, path: String): String =
        GitQuoting.powerShellEncodedCommand(
            "\$ErrorActionPreference = 'Stop'\n" +
                "git -C ${GitQuoting.windowsQuote(root)} add -f -- ${GitQuoting.windowsQuote(path)}\n" +
                "exit \$LASTEXITCODE\n",
        )

    fun unstage(root: String, path: String): String {
        val quotedPath = GitQuoting.posixQuote(path)
        return inRoot(
            root,
            "if git rev-parse --verify HEAD >/dev/null 2>&1; then " +
                "git reset -q HEAD -- $quotedPath; " +
                "else " +
                "git rm --cached -q -- $quotedPath; " +
                "fi",
        )
    }

    fun windowsUnstage(root: String, path: String): String {
        val quotedRoot = GitQuoting.windowsQuote(root)
        val quotedPath = GitQuoting.windowsQuote(path)
        return GitQuoting.powerShellEncodedCommand(
            "\$ErrorActionPreference = 'Stop'\n" +
                "\$Path = $quotedPath\n" +
                "\$PreviousErrorActionPreference = \$ErrorActionPreference\n" +
                "\$ErrorActionPreference = 'Continue'\n" +
                "try {\n" +
                "  git -C $quotedRoot rev-parse --verify HEAD *> \$null\n" +
                "  \$HasHeadExitCode = \$LASTEXITCODE\n" +
                "} finally {\n" +
                "  \$ErrorActionPreference = \$PreviousErrorActionPreference\n" +
                "}\n" +
                "if (\$HasHeadExitCode -eq 0) {\n" +
                "  git -C $quotedRoot reset -q HEAD -- \$Path\n" +
                "  exit \$LASTEXITCODE\n" +
                "}\n" +
                "git -C $quotedRoot rm --cached -q -- \$Path\n" +
                "exit \$LASTEXITCODE\n",
        )
    }

    fun remoteVerb(root: String, verb: String): String =
        inRoot(root, "GIT_TERMINAL_PROMPT=0 git $verb 2>&1")

    fun windowsRemoteVerb(root: String, verb: String): String =
        GitQuoting.powerShellEncodedCommand(
            "\$ErrorActionPreference = 'Continue'\n" +
                "\$env:GIT_TERMINAL_PROMPT = '0'\n" +
                "git -C ${GitQuoting.windowsQuote(root)} $verb 2>&1 | ForEach-Object { \"\$_\" }\n" +
                "exit \$LASTEXITCODE\n",
        )
}
