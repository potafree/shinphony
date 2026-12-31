pluginManagement {
    includeBuild("build-logic")
    repositories {
        google()
        mavenCentral()
        gradlePluginPortal()
    }
}
dependencyResolutionManagement {
    repositoriesMode.set(RepositoriesMode.FAIL_ON_PROJECT_REPOS)
    repositories {
        google()
        mavenCentral()
    }
}
rootProject.name = "ShinphonyAndroid"
include(
    ":core:kit",
    ":core:design",
    ":core:hc-format",
    ":core:models",
    ":core:routing",
    ":core:store",
    ":core:auth",
    ":core:connect",
    ":core:sessions",
    ":core:inventory",
    ":core:pairing",
    ":core:files",
    ":core:git",
    ":core:screen-proto",
    ":core:notify",
    ":core:markdown",
    ":core:mosh",
    ":native:markdown",
    ":native:ghostty-vt",
    ":native:rex",
    ":native:screen-codec",
    ":native:ssh",
    ":native:terminal-gl",
    ":platform:design-compose",
    ":platform:l10n",
    ":platform:storage",
    ":platform:network",
    ":platform:push",
    ":feature:files-git",
    ":feature:home",
    ":feature:onboarding",
    ":feature:screen",
    ":feature:settings",
    ":feature:terminal",
    ":app",
    ":baselineprofile",
)
