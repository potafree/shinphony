import java.security.MessageDigest

plugins { `kotlin-dsl` }
dependencies {
    implementation(libs.android.gradle)
    implementation(libs.kotlin.gradle)
    implementation(libs.compose.gradle)
}

// Included builds have their own layout and do not inherit root allprojects.
val androidRoot = rootDir.parentFile.canonicalFile
val checkoutHash = MessageDigest.getInstance("SHA-1")
    .digest(androidRoot.path.toByteArray(Charsets.UTF_8))
    .joinToString("") { "%02x".format(it) }.take(8)
val externalBuildRoot = System.getenv("SHINPHONY_ANDROID_BUILD_ROOT")
    ?.takeIf { it.isNotBlank() }?.let(::File)
    ?: providers.gradleProperty("shinphony.android.buildRoot")
        .orNull?.takeIf { it.isNotBlank() }?.let(::File)
    ?: androidRoot.parentFile?.parentFile?.parentFile
        ?.resolve("tmp")?.takeIf { it.isDirectory }
        ?.resolve("shinphony-android-build-$checkoutHash")
    ?: System.getenv("TMPDIR")
        ?.takeIf { it.isNotBlank() }?.let(::File)
        ?.takeIf { it.isDirectory }
        ?.resolve("shinphony-android-build-$checkoutHash")
externalBuildRoot?.let { layout.buildDirectory.set(it.resolve("build-logic")) }
