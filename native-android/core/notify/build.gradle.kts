plugins { id("shinphony.jvm.library") }

dependencies {
    api(project(":core:kit"))
    api(project(":core:models"))
    api(project(":core:routing"))
    testImplementation(libs.junit.jupiter)
    testRuntimeOnly(libs.junit.launcher)
}
