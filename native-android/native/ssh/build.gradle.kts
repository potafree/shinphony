plugins { id("shinphony.android.library") }

android {
    namespace = "net.potafree.shinphony.jni.ssh"
    defaultConfig {
        ndk { abiFilters += setOf("arm64-v8a", "x86_64") }
        externalNativeBuild {
            cmake {
                arguments += listOf(
                    "-DANDROID_STL=none",
                    "-DSHINPHONY_REPO_ROOT=${rootProject.projectDir.parentFile.absolutePath}",
                )
            }
        }
    }
    externalNativeBuild {
        cmake {
            path = file("src/main/cpp/CMakeLists.txt")
            version = "3.22.1"
            buildStagingDirectory = rootProject.layout.buildDirectory
                .dir("cxx/${project.path.trim(':').replace(':', '/')}").get().asFile
        }
    }
}
dependencies {
    api(project(":core:connect"))
    implementation(libs.coroutines.android)
    testImplementation(libs.junit4)
    testImplementation(libs.coroutines.test)
}
