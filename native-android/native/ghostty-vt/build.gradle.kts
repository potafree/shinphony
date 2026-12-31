plugins { id("shinphony.android.library") }

android {
    namespace = "net.potafree.shinphony.jni.ghostty"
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
    sourceSets {
        getByName("main") {
            jniLibs.srcDir(rootProject.projectDir.parentFile.resolve("native/ghostty_vt/android"))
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
    testImplementation(libs.junit4)
}
