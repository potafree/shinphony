plugins { id("shinphony.android.library") }

val explicitEnableFcm = providers.gradleProperty("shinphony.enableFcm").orNull?.trim()
val firebaseConfigPath = providers.environmentVariable("SHINPHONY_FIREBASE_CONFIG").orNull?.takeIf { it.isNotBlank() }
    ?: providers.gradleProperty("shinphony.firebaseConfig").orNull?.takeIf { it.isNotBlank() }
val enableFcm = when {
    explicitEnableFcm != null -> explicitEnableFcm.equals("true", ignoreCase = true)
    firebaseConfigPath != null -> true
    else -> false
}

android {
    namespace = "net.potafree.shinphony.platform.push"
    sourceSets {
        getByName("main") {
            if (enableFcm) {
                java.srcDir("src/fcm/kotlin")
                manifest.srcFile("src/fcm/AndroidManifest.xml")
            } else {
                java.srcDir("src/foss/kotlin")
            }
        }
        getByName("test") {
            if (enableFcm) {
                java.srcDir("src/testFcm/kotlin")
            } else {
                java.srcDir("src/testFoss/kotlin")
            }
        }
    }
}

dependencies {
    api(project(":core:notify"))
    api(project(":core:routing"))
    implementation(libs.androidx.core.ktx)
    if (enableFcm) {
        implementation(libs.firebase.messaging)
    }
    implementation(libs.coroutines.core)
    testImplementation(libs.junit4)
    testImplementation(libs.robolectric)
    testImplementation(libs.androidx.test.core)
}
