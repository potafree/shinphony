plugins { id("shinphony.jvm.library") }
dependencies {
    api(project(":core:kit"))
    api(project(":core:models"))
    api(project(":core:auth"))
    testImplementation(libs.junit.jupiter)
    testImplementation(libs.coroutines.test)
    testRuntimeOnly(libs.junit.launcher)
}
