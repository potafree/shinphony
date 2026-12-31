plugins {
    id("shinphony.android.library")
    id("shinphony.android.compose")
}

android {
    namespace = "net.potafree.shinphony.feature.home"
}

dependencies {
    implementation(project(":core:inventory"))
    implementation(project(":core:models"))
    implementation(project(":core:routing"))
    implementation(project(":core:sessions"))
    implementation(project(":platform:design-compose"))
    implementation(project(":platform:l10n"))
    implementation(libs.coroutines.core)
    implementation(libs.lifecycle.runtime.compose)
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
        .resolve("build/ui-review/iter-20261229-android-m9-home/round-01/host")
    val reviewDirectory = if (name == "testDebugUnitTest") hostReview else hostReview.resolve(name)
    systemProperty("shinphony.review.dir", reviewDirectory.absolutePath)
    outputs.dir(reviewDirectory)
    val wave11Review = rootProject.rootDir.parentFile
        .resolve("build/ui-review/iter-20261229-android-m11-home/round-01/host")
    systemProperty("shinphony.wave11.review.dir", wave11Review.absolutePath)
    outputs.dir(wave11Review)
}
