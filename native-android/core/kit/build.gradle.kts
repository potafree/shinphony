plugins { id("shinphony.jvm.library") }
dependencies {
    testImplementation(libs.junit.jupiter)
    testRuntimeOnly(libs.junit.launcher)
}
dependencies { api(libs.coroutines.core) }
