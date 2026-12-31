plugins {
    id("shinphony.android.library")
    id("shinphony.android.compose")
}

android {
    namespace = "net.potafree.shinphony.feature.terminal"
}

dependencies {
    implementation(project(":core:hc-format"))
    implementation(project(":core:models"))
    implementation(project(":platform:design-compose"))
    implementation(project(":platform:l10n"))
    implementation(libs.androidx.core.ktx)
    implementation(libs.coroutines.core)
    implementation(libs.lifecycle.runtime.compose)
    testImplementation(libs.coroutines.test)
    testImplementation(libs.junit4)
    testImplementation(libs.robolectric)
    testImplementation(libs.roborazzi)
    testImplementation(libs.roborazzi.compose)
    testImplementation(libs.compose.ui.test)
    testImplementation(libs.androidx.test.core)
    debugImplementation(libs.compose.ui.test.manifest)
}

tasks.withType<Test>().configureEach {
    systemProperty("roborazzi.test.record", "true")
    systemProperty(
        "roborazzi.result.dir",
        layout.buildDirectory.dir("test-results/roborazzi/results").get().asFile.absolutePath,
    )
    val hostReview = rootProject.rootDir.parentFile
        .resolve("build/ui-review/iter-20261228-android-m1-ui/round-01/host")
    val reviewDirectory = if (name == "testDebugUnitTest") hostReview else hostReview.resolve(name)
    systemProperty("shinphony.review.dir", reviewDirectory.absolutePath)
    outputs.dir(reviewDirectory)

    val m6HostReview = rootProject.rootDir.parentFile
        .resolve("build/ui-review/iter-20261229-android-m6-terminal/round-01/host")
    val m6ReviewDirectory = if (name == "testDebugUnitTest") m6HostReview else m6HostReview.resolve(name)
    systemProperty("shinphony.m6.review.dir", m6ReviewDirectory.absolutePath)
    outputs.dir(m6ReviewDirectory)

    val m7HostReview = rootProject.rootDir.parentFile
        .resolve("build/ui-review/iter-20261229-android-m7-ui-terminal/round-01/host")
    val m7ReviewDirectory = if (name == "testDebugUnitTest") m7HostReview else m7HostReview.resolve(name)
    systemProperty("shinphony.m7.review.dir", m7ReviewDirectory.absolutePath)
    outputs.dir(m7ReviewDirectory)

    val m8HostReview = rootProject.rootDir.parentFile
        .resolve("build/ui-review/iter-20261229-android-m8-terminal/round-01/host")
    val m8ReviewDirectory = if (name == "testDebugUnitTest") m8HostReview else m8HostReview.resolve(name)
    systemProperty("shinphony.m8.review.dir", m8ReviewDirectory.absolutePath)
    outputs.dir(m8ReviewDirectory)

    val m9HostReview = rootProject.rootDir.parentFile
        .resolve("build/ui-review/iter-20261229-android-m9-terminal/round-01/host")
    val m9ReviewDirectory = if (name == "testDebugUnitTest") m9HostReview else m9HostReview.resolve(name)
    systemProperty("shinphony.m9.review.dir", m9ReviewDirectory.absolutePath)
    outputs.dir(m9ReviewDirectory)

    val m11HostReview = rootProject.rootDir.parentFile
        .resolve("build/ui-review/iter-20261229-android-m11-terminal/round-01/host")
    val m11ReviewDirectory = if (name == "testDebugUnitTest") m11HostReview else m11HostReview.resolve(name)
    systemProperty("shinphony.m11.review.dir", m11ReviewDirectory.absolutePath)
    outputs.dir(m11ReviewDirectory)
}
