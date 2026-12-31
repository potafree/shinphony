import java.security.MessageDigest

val checkoutHash = MessageDigest.getInstance("SHA-1")
    .digest(rootDir.canonicalPath.toByteArray(Charsets.UTF_8))
    .joinToString("") { "%02x".format(it) }.take(8)
val externalBuildRoot = System.getenv("SHINPHONY_ANDROID_BUILD_ROOT")
    ?.takeIf { it.isNotBlank() }?.let(::File)
    ?: providers.gradleProperty("shinphony.android.buildRoot")
        .orNull?.takeIf { it.isNotBlank() }?.let(::File)
    ?: rootDir.canonicalFile.parentFile?.parentFile?.parentFile
        ?.resolve("tmp")?.takeIf { it.isDirectory }
        ?.resolve("shinphony-android-build-$checkoutHash")
    ?: System.getenv("TMPDIR")
        ?.takeIf { it.isNotBlank() }?.let(::File)
        ?.takeIf { it.isDirectory }
        ?.resolve("shinphony-android-build-$checkoutHash")

allprojects {
    externalBuildRoot?.let {
        val relative = path.trim(':').replace(':', '/').ifEmpty { "root" }
        layout.buildDirectory.set(it.resolve(relative))
    }
}
