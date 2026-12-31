plugins { id("shinphony.jvm.library") }

dependencies {
    api(project(":core:kit"))
    testImplementation(libs.junit.jupiter)
    testRuntimeOnly(libs.junit.launcher)
}
