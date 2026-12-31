plugins { id("shinphony.android.library") }
android { namespace = "net.potafree.shinphony.platform.network" }
dependencies {
    api(project(":core:connect"))
    implementation(libs.coroutines.android)
    testImplementation(libs.junit4)
    testImplementation(libs.robolectric)
    testImplementation(libs.androidx.test.core)
    testImplementation(libs.coroutines.test)
}
