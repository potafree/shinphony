plugins { id("shinphony.jvm.library") }

dependencies {
    api(project(":core:kit"))
    api(project(":core:models"))
    testImplementation(libs.junit.jupiter)
    testRuntimeOnly(libs.junit.launcher)
}
