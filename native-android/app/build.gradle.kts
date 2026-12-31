import java.io.File
import java.util.Properties
import groovy.json.JsonSlurper
import groovy.json.JsonOutput
import org.gradle.api.GradleException

plugins {
    id("shinphony.android.app")
    id("shinphony.android.compose")
}

val releaseKeystorePathRaw = System.getenv("SHINPHONY_ANDROID_KEYSTORE_PATH") ?: ""
val releaseKeystorePassword = System.getenv("SHINPHONY_ANDROID_KEYSTORE_PASSWORD") ?: ""
val releaseKeyAlias = System.getenv("SHINPHONY_ANDROID_KEY_ALIAS") ?: ""
val releaseKeyPassword = System.getenv("SHINPHONY_ANDROID_KEY_PASSWORD") ?: ""
val releaseSigningVars = linkedMapOf(
    "SHINPHONY_ANDROID_KEYSTORE_PATH" to releaseKeystorePathRaw,
    "SHINPHONY_ANDROID_KEYSTORE_PASSWORD" to releaseKeystorePassword,
    "SHINPHONY_ANDROID_KEY_ALIAS" to releaseKeyAlias,
    "SHINPHONY_ANDROID_KEY_PASSWORD" to releaseKeyPassword,
)
val anyReleaseSigningVarSet = releaseSigningVars.values.any { it.isNotEmpty() }
val releaseKeystoreFile: File? = if (anyReleaseSigningVarSet) {
    val missing = releaseSigningVars.filterValues { it.isEmpty() }.keys
    if (missing.isNotEmpty()) {
        throw GradleException(
            "Incomplete external release signing configuration; missing environment variable(s): ${missing.joinToString(", ")}",
        )
    }
    val candidate = File(releaseKeystorePathRaw)
    val resolved = if (candidate.isAbsolute) candidate else rootProject.projectDir.resolve(releaseKeystorePathRaw)
    if (!resolved.isFile) {
        throw GradleException(
            "External release signing keystore file does not exist on disk (verify SHINPHONY_ANDROID_KEYSTORE_PATH)",
        )
    }
    resolved
} else {
    null
}
val hasExternalReleaseSigning = releaseKeystoreFile != null

val firebaseConfigPath = providers.environmentVariable("SHINPHONY_FIREBASE_CONFIG").orNull?.takeIf { it.isNotBlank() }
    ?: providers.gradleProperty("shinphony.firebaseConfig").orNull?.takeIf { it.isNotBlank() }
val firebaseFields = listOf("project_id", "mobilesdk_app_id", "current_key", "project_number")
val firebaseConfig = if (firebaseConfigPath == null) {
    firebaseFields.associateWith { "" }
} else {
    val file = rootProject.file(firebaseConfigPath)
    if (!file.isFile) throw GradleException("External Firebase config file missing")
    try {
        val values = if (file.extension == "properties") {
            val properties = Properties().apply { file.inputStream().use { load(it) } }
            firebaseFields.associateWith { properties.getProperty(it).orEmpty() }
        } else {
            val json = JsonSlurper().parse(file) as Map<*, *>
            val project = json["project_info"] as Map<*, *>
            val clients = json["client"] as List<*>
            val client = clients.filterIsInstance<Map<*, *>>().single { candidate ->
                val info = candidate["client_info"] as? Map<*, *>
                val android = info?.get("android_client_info") as? Map<*, *>
                android?.get("package_name") == "net.potafree.shinphony"
            }
            val info = client["client_info"] as Map<*, *>
            val key = (client["api_key"] as List<*>).first() as Map<*, *>
            mapOf(
                "project_id" to project["project_id"],
                "mobilesdk_app_id" to info["mobilesdk_app_id"],
                "current_key" to key["current_key"],
                "project_number" to project["project_number"],
            ).mapValues { (key, value) ->
                if (key == "project_number") {
                    require(value is String || value is Number)
                    value.toString()
                } else {
                    require(value is String)
                    value
                }
            }
        }.mapValues { (_, value) -> value.trim() }
        require(values.values.all { it.isNotBlank() })
        require(values.getValue("project_number").all(Char::isDigit))
        values
    } catch (_: Exception) {
        throw GradleException("Malformed external Firebase client configuration")
    }
}

android {
    namespace = "net.potafree.shinphony"
    buildFeatures { buildConfig = true }
    defaultConfig {
        applicationId = "net.potafree.shinphony"
        mapOf(
            "SHINPHONY_FCM_PROJECT_ID" to "project_id",
            "SHINPHONY_FCM_APP_ID" to "mobilesdk_app_id",
            "SHINPHONY_FCM_API_KEY" to "current_key",
            "SHINPHONY_FCM_SENDER_ID" to "project_number",
        ).forEach { (field, source) ->
            buildConfigField("String", field, JsonOutput.toJson(firebaseConfig.getValue(source)))
        }
        versionCode = providers.gradleProperty("shinphony.versionCode").orNull?.toIntOrNull() ?: 10000
        versionName = providers.gradleProperty("shinphony.versionName").orNull?.takeIf { it.isNotBlank() } ?: "1.0.0"
        testInstrumentationRunner = "androidx.test.runner.AndroidJUnitRunner"
        // Match the native Ghostty targets and the ELF64 packaging gate.
        ndk { abiFilters += setOf("arm64-v8a", "x86_64") }
    }
    signingConfigs {
        if (releaseKeystoreFile != null) {
            create("release") {
                storeFile = releaseKeystoreFile
                storePassword = releaseKeystorePassword
                keyAlias = releaseKeyAlias
                keyPassword = releaseKeyPassword
            }
        }
    }
    buildTypes {
        release {
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro",
            )
            if (hasExternalReleaseSigning) {
                signingConfig = signingConfigs.getByName("release")
            }
        }
        create("benchmark") {
            initWith(getByName("release"))
            signingConfig = signingConfigs.getByName("debug")
            matchingFallbacks += listOf("release")
            isDebuggable = false
        }
    }
    sourceSets {
        getByName("androidTest") {
            assets.srcDir(rootProject.projectDir.parentFile.resolve("fixtures/rex"))
            java.srcDir(rootProject.projectDir.resolve("native/markdown/src/testFixtures/kotlin"))
        }
    }
}
dependencies {
    implementation(project(":core:auth"))
    implementation(project(":core:connect"))
    implementation(project(":core:files"))
    implementation(project(":core:git"))
    implementation(project(":core:hc-format"))
    implementation(project(":core:inventory"))
    implementation(project(":core:kit"))
    implementation(project(":core:markdown"))
    implementation(project(":core:models"))
    implementation(project(":core:mosh"))
    implementation(project(":core:notify"))
    implementation(project(":core:pairing"))
    implementation(project(":core:routing"))
    implementation(project(":core:screen-proto"))
    implementation(project(":core:sessions"))
    implementation(project(":core:store"))
    implementation(project(":feature:files-git"))
    implementation(project(":feature:home"))
    implementation(project(":feature:onboarding"))
    implementation(project(":feature:screen"))
    implementation(project(":feature:settings"))
    implementation(project(":feature:terminal"))
    implementation(project(":native:markdown"))
    implementation(project(":native:ghostty-vt"))
    implementation(project(":native:rex"))
    implementation(project(":native:screen-codec"))
    implementation(project(":native:ssh"))
    implementation(project(":native:terminal-gl"))
    implementation(project(":platform:design-compose"))
    implementation(project(":platform:l10n"))
    implementation(project(":platform:network"))
    implementation(project(":platform:push"))
    implementation(project(":platform:storage"))
    implementation(libs.activity.compose)
    implementation(libs.androidx.fragment)
    implementation(libs.androidx.profileinstaller)
    implementation(libs.androidx.window)
    implementation(libs.biometric)
    implementation(libs.coroutines.android)
    implementation(libs.coroutines.core)
    implementation(libs.lifecycle.runtime.compose)
    testImplementation(libs.junit4)
    testImplementation(libs.coroutines.test)
    testImplementation(libs.robolectric)
    testImplementation(libs.roborazzi.compose)
    testImplementation(libs.roborazzi)
    testImplementation(libs.compose.ui.test)
    testImplementation(libs.androidx.test.core)
    debugImplementation(libs.compose.ui.test.manifest)
    androidTestImplementation(libs.junit4)
    androidTestImplementation(libs.coroutines.test)
    androidTestImplementation(libs.androidx.test.core)
    androidTestImplementation(libs.androidx.test.ext.junit)
    androidTestImplementation(libs.androidx.test.runner)
}
tasks.withType<Test>().configureEach {
    systemProperty("roborazzi.test.record", "true")
    systemProperty(
        "roborazzi.result.dir",
        layout.buildDirectory.dir("test-results/roborazzi/results").get().asFile.absolutePath,
    )
    val hostReview = rootProject.rootDir.parentFile
        .resolve("build/ui-review/iter-20261228-android-m4b-wiring/round-02/host")
    val reviewDirectory = if (name == "testDebugUnitTest") hostReview else hostReview.resolve(name)
    systemProperty("shinphony.review.dir", reviewDirectory.absolutePath)
    outputs.dir(reviewDirectory)
}
