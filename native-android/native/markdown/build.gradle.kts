plugins { id("shinphony.android.library") }

android {
    namespace = "net.potafree.shinphony.jni.markdown"
    sourceSets.getByName("test").java.srcDir("src/testFixtures/kotlin")
    defaultConfig {
        ndk { abiFilters += setOf("arm64-v8a", "x86_64") }
        externalNativeBuild {
            cmake {
                arguments += listOf(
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
    implementation(project(":core:kit"))
    implementation(project(":core:markdown"))
    implementation(project(":core:hc-format"))
    testImplementation(libs.junit4)
}

val hostBuild = layout.buildDirectory.dir("host-jni")
val hostLibrary = hostBuild.map { it.file(System.mapLibraryName("shin_markdown_jni")) }
val compileHostJni by tasks.registering(Exec::class) {
    val repo = rootProject.projectDir.parentFile
    val source = file("src/main/cpp")
    inputs.dir(source)
    inputs.dir(repo.resolve("native-ios/Packages/ShinMarkdown/Sources/CMarkdown"))
    inputs.dir(repo.resolve("native-ios/Packages/ShinMarkdown/Sources/CMermaid"))
    inputs.dir(repo.resolve("native-ios/Packages/ShinHcFormat/Sources/CHcMessage"))
    outputs.file(hostLibrary)
    val runtimeHome = file(System.getProperty("java.home"))
    doFirst {
        val environmentHome = System.getenv("JAVA_HOME")?.let(::file)
        val jdkHome = listOfNotNull(runtimeHome, environmentHome).firstOrNull { it.resolve("include/jni.h").isFile }
            ?: if (System.getProperty("os.name").startsWith("Mac")) {
                file(providers.exec { commandLine("/usr/libexec/java_home") }.standardOutput.asText.get().trim())
            } else error("Set JAVA_HOME to a JDK with JNI headers")
        check(jdkHome.resolve("include/jni.h").isFile) { "A JDK with JNI headers is required for host tests" }
        environment("JAVA_HOME", jdkHome.absolutePath)
    }
    commandLine("cmake", "-S", source.absolutePath, "-B", hostBuild.get().asFile.absolutePath,
        "-DSHINPHONY_REPO_ROOT=${repo.absolutePath}", "-DCMAKE_BUILD_TYPE=Release")
    doLast {
        project.exec { commandLine("cmake", "--build", hostBuild.get().asFile.absolutePath, "--parallel", "2") }
    }
}
tasks.withType<Test>().configureEach {
    dependsOn(compileHostJni)
    systemProperty("shinphony.markdown.hostLibrary", hostLibrary.get().asFile.absolutePath)
}
