plugins { id("shinphony.jvm.library") }
dependencies {
    api(project(":core:kit"))
    api(project(":core:models"))
    api(project(":core:sessions"))
    testImplementation(libs.junit.jupiter)
    testImplementation(libs.coroutines.test)
    testRuntimeOnly(libs.junit.launcher)
}
