plugins { id("shinphony.android.library") }

android {
    namespace = "net.potafree.shinphony.jni.terminalgl"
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
    sourceSets {
        getByName("main") {
            assets.srcDir(rootProject.projectDir.parentFile.resolve("assets/fonts"))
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
    implementation(project(":core:kit"))
    implementation(project(":native:ghostty-vt"))
    testImplementation(libs.junit4)
}
