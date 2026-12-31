plugins { id("shinphony.jvm.library") }

dependencies {
    api(project(":core:kit"))
    api(libs.coroutines.core)
    testImplementation(libs.junit.jupiter)
    testRuntimeOnly(libs.junit.launcher)
    testImplementation(libs.coroutines.test)
}
