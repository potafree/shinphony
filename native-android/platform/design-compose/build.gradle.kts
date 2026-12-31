plugins {
    id("shinphony.android.library")
    id("shinphony.android.compose")
}
android { namespace = "net.potafree.shinphony.design.compose" }
dependencies {
    api(project(":core:design"))
    api(platform(libs.compose.bom))
    api(libs.compose.foundation)
    api(libs.compose.material3)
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
        .resolve("build/ui-review/iter-20261229-android-m7-design/round-01/host")
    val reviewDirectory = if (name == "testDebugUnitTest") hostReview else hostReview.resolve(name)
    systemProperty("shinphony.review.dir", reviewDirectory.absolutePath)
    outputs.dir(reviewDirectory)
}
