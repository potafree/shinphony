plugins { id("shinphony.jvm.library") }
dependencies {
    api(project(":core:auth"))
    api(project(":core:connect"))
    api(project(":core:kit"))
    api(project(":core:models"))
    testImplementation(libs.junit.jupiter)
    testImplementation(libs.coroutines.test)
    testRuntimeOnly(libs.junit.launcher)
}
