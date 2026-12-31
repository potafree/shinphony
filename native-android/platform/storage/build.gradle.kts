plugins { id("shinphony.android.library") }
android { namespace = "net.potafree.shinphony.platform.storage" }
dependencies {
    api(project(":core:auth"))
    api(project(":core:store"))
    implementation(libs.datastore.preferences)
    implementation(libs.tink.android)
    implementation(libs.biometric)
    implementation(libs.coroutines.android)
    testImplementation(libs.junit4)
    testImplementation(libs.robolectric)
    testImplementation(libs.androidx.test.core)
    testImplementation(libs.coroutines.test)
}
