plugins { id("shinphony.android.library") }

android {
    namespace = "net.potafree.shinphony.jni.screencodec"
    defaultConfig {
        ndk { abiFilters += setOf("arm64-v8a", "x86_64") }
        externalNativeBuild {
            cmake {
                arguments += listOf(
                    "-DANDROID_STL=c++_static",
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
    api(project(":core:screen-proto"))
    testImplementation(libs.junit4)
}
