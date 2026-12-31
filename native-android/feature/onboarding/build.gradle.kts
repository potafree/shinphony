plugins {
    id("shinphony.android.library")
    id("shinphony.android.compose")
}

android {
    namespace = "net.potafree.shinphony.feature.onboarding"
}

dependencies {
    implementation(project(":core:auth"))
    implementation(project(":core:models"))
    implementation(project(":core:pairing"))
    implementation(project(":platform:design-compose"))
    implementation(project(":platform:l10n"))
    implementation(libs.coroutines.core)
    implementation(libs.activity.compose)
    implementation(libs.lifecycle.runtime.compose)
    implementation(libs.camera.core)
    implementation(libs.camera.camera2)
    implementation(libs.camera.lifecycle)
    implementation(libs.camera.view)
    implementation(libs.zxing.core)
    testImplementation(libs.junit4)
    testImplementation(libs.coroutines.test)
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
