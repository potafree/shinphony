package net.potafree.shinphony

import java.io.File
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Verifies R8 full-mode release hardening invariants across `:app` and all 6 `:native:*` modules:
 * - `app/proguard-rules.pro` exists and is wired into release minification in `app/build.gradle.kts`.
 * - Every `FindClass`, `GetMethodID`, `GetStaticMethodID`, `GetFieldID`, and `GetStaticFieldID`
 *   referenced from C/C++ under `native-android/native/` is explicitly protected in `proguard-rules.pro`.
 * - All JNI native method holders, Android entry points, and crash-mapping attributes are kept.
 */
class R8KeepRulesContractTest {

    private fun resolveAndroidRoot(): File {
        val cwd = File(System.getProperty("user.dir") ?: ".").canonicalFile
        val candidates = listOf(
            cwd,
            cwd.parentFile,
            File(cwd, "native-android"),
        ).filterNotNull()
        return candidates.firstOrNull { dir ->
            File(dir, "settings.gradle.kts").isFile && File(dir, "app/build.gradle.kts").isFile
        } ?: error("Could not locate native-android root from $cwd")
    }

    @Test
    fun releaseBuildEnablesR8FullModeMinificationAndReferencesProguardRules() {
        val androidRoot = resolveAndroidRoot()
        val appBuild = File(androidRoot, "app/build.gradle.kts")
        val proguardRules = File(androidRoot, "app/proguard-rules.pro")

        assertTrue("Missing ${proguardRules.path}", proguardRules.isFile)
        val rulesText = proguardRules.readText()
        assertTrue("proguard-rules.pro must not be empty", rulesText.isNotBlank())

        val buildText = appBuild.readText()
        assertTrue("app/build.gradle.kts must enable isMinifyEnabled = true", buildText.contains("isMinifyEnabled = true"))
        assertTrue("app/build.gradle.kts must enable isShrinkResources = true", buildText.contains("isShrinkResources = true"))
        assertTrue("app/build.gradle.kts must reference proguard-rules.pro", buildText.contains("\"proguard-rules.pro\""))
        assertTrue(
            "app/build.gradle.kts must reference proguard-android-optimize.txt",
            buildText.contains("proguard-android-optimize.txt"),
        )
    }

    @Test
    fun everyNativeJniLookupInCppAndCIsCoveredByProguardRules() {
        val androidRoot = resolveAndroidRoot()
        val proguardRules = File(androidRoot, "app/proguard-rules.pro")
        assertTrue("Missing ${proguardRules.path}", proguardRules.isFile)
        val rulesText = proguardRules.readText()

        // Strip single-line comments from proguard-rules.pro so comments cannot mask missing rules.
        val activeRules = rulesText
            .lineSequence()
            .map { line ->
                val hash = line.indexOf('#')
                if (hash >= 0) line.substring(0, hash) else line
            }
            .joinToString("\n")

        assertFalse(activeRules.contains("-keep class net.potafree.shinphony.platform.network.ShortGraceService"))
        val manifest = File(androidRoot, "app/src/main/AndroidManifest.xml").readText()
        assertTrue(manifest.contains("android:name=\"firebase_messaging_auto_init_enabled\" android:value=\"false\""))
        assertTrue(manifest.contains("android:name=\"firebase_analytics_collection_enabled\" android:value=\"false\""))
        assertTrue(
            "proguard-rules.pro must preserve all native methods via -keepclasseswithmembernames",
            activeRules.contains("-keepclasseswithmembernames") && activeRules.contains("native <methods>"),
        )

        val nativeRoot = File(androidRoot, "native")
        val nativeSources = nativeRoot.walkTopDown()
            .filter { it.isFile && it.extension in setOf("c", "cpp", "cc", "h", "hpp") }
            .sortedBy { it.path }
            .toList()
        assertFalse("Expected C/C++ sources under ${nativeRoot.path}", nativeSources.isEmpty())

        val findClassRegex = Regex("""FindClass\s*\([^,]+,\s*"([^"]+)"\s*\)""")
        val memberLookupRegex = Regex(
            """Get(?:Static)?(?:Method|Field)ID\s*\([^,]+,(?:[^,]+,)?\s*"([^"]+)"\s*,\s*"([^"]+)"\s*\)""",
            setOf(RegexOption.MULTILINE),
        )
        val descriptorClassRegex = Regex("""L(net/potafree/shinphony/[^;]+);""")

        val foundClasses = linkedSetOf<String>()
        val foundMembers = linkedSetOf<Pair<String, String>>()

        for (file in nativeSources) {
            val content = file.readText()
            for (match in findClassRegex.findAll(content)) {
                val fqcn = match.groupValues[1].replace('/', '.')
                foundClasses.add(fqcn)
            }
            for (match in memberLookupRegex.findAll(content)) {
                val memberName = match.groupValues[1]
                val signature = match.groupValues[2]
                foundMembers.add(memberName to signature)
                for (descMatch in descriptorClassRegex.findAll(signature)) {
                    foundClasses.add(descMatch.groupValues[1].replace('/', '.'))
                }
            }
        }

        assertFalse("Expected JNI FindClass references in native sources", foundClasses.isEmpty())
        assertFalse("Expected JNI Get*ID references in native sources", foundMembers.isEmpty())
        // Both 4-arg C ((*env)->Get*ID) and 3-arg C++ (env->Get*ID) lookups must be extracted dynamically.
        assertTrue(
            "Expected C++ 3-arg JNI lookup 'rasterizeGlyph' to be dynamically extracted",
            foundMembers.any { it.first == "rasterizeGlyph" },
        )
        assertTrue(
            "Expected C++ 3-arg JNI lookup 'createDatagram' to be dynamically extracted",
            foundMembers.any { it.first == "createDatagram" },
        )

        for (fqcn in foundClasses) {
            assertTrue(
                "JNI class '$fqcn' referenced in C/C++ is missing from app/proguard-rules.pro",
                activeRules.contains(fqcn),
            )
        }

        for ((memberName, signature) in foundMembers) {
            if (memberName == "<init>") {
                assertTrue(
                    "Constructor rule (<init>) for signature '$signature' must be present in app/proguard-rules.pro",
                    activeRules.contains("<init>"),
                )
            } else {
                assertTrue(
                    "JNI member '$memberName' (sig '$signature') referenced in C/C++ is missing from app/proguard-rules.pro",
                    activeRules.contains(memberName),
                )
            }
        }

        // Verify SAM callback interfaces looked up via GetObjectClass + GetMethodID are kept.
        val callbackClasses = listOf(
            "net.potafree.shinphony.native.ssh.NativeHostKeyCallback",
            "net.potafree.shinphony.native.ssh.HardwareSigner",
            "net.potafree.shinphony.native.terminalgl.GlyphRasterizer",
            "net.potafree.shinphony.native.screencodec.ScreenCodecNative",
            "net.potafree.shinphony.native.screencodec.ScreenUdpDatagram",
            "net.potafree.shinphony.native.markdown.NativeMarkdownBridge",
            "net.potafree.shinphony.native.markdown.NativeTextMeasurer",
        )
        for (cb in callbackClasses) {
            assertTrue(
                "JNI callback/holder class '$cb' must be kept in app/proguard-rules.pro",
                activeRules.contains(cb),
            )
        }
    }

    @Test
    fun androidEntryPointsAndCrashMappingAttributesAreKept() {
        val androidRoot = resolveAndroidRoot()
        val proguardRules = File(androidRoot, "app/proguard-rules.pro")
        assertTrue("Missing ${proguardRules.path}", proguardRules.isFile)
        val activeRules = proguardRules.readText()
            .lineSequence()
            .map { line ->
                val hash = line.indexOf('#')
                if (hash >= 0) line.substring(0, hash) else line
            }
            .joinToString("\n")

        val entryPoints = listOf(
            "net.potafree.shinphony.ShinphonyApplication",
            "net.potafree.shinphony.MainActivity",
            "net.potafree.shinphony.platform.network.UserInitiatedTransferJobService",
            "net.potafree.shinphony.platform.push.ShinphonyFirebaseMessagingService",
            "net.potafree.shinphony.platform.push.ShinphonyPulseWidgetProvider",
        )
        for (ep in entryPoints) {
            assertTrue(
                "Android entry point '$ep' must be explicitly kept in app/proguard-rules.pro",
                activeRules.contains(ep),
            )
        }
        assertTrue(
            "proguard-rules.pro must preserve SourceFile and LineNumberTable attributes",
            activeRules.contains("SourceFile") && activeRules.contains("LineNumberTable"),
        )
    }

    @Test
    fun baselineProfileAndFailClosedReleaseSigningContractsHold() {
        val androidRoot = resolveAndroidRoot()
        val generator = File(
            androidRoot,
            "baselineprofile/src/main/kotlin/net/potafree/shinphony/baselineprofile/BaselineProfileGenerator.kt",
        ).readText()
        assertTrue(
            "BaselineProfileGenerator must match MainActivity.EXTRA_START_SANDBOX (shinphony.start_sandbox)",
            generator.contains("\"${MainActivity.EXTRA_START_SANDBOX}\""),
        )
        assertTrue(
            "BaselineProfileGenerator must call killProcess() before launching sandbox activity",
            generator.contains("killProcess()"),
        )

        val baselineProf = File(androidRoot, "app/src/main/baseline-prof.txt").readText()
        assertFalse(
            "baseline-prof.txt must not reference non-existent MoshCryptoKt",
            baselineProf.contains("MoshCryptoKt"),
        )
        for (moshClass in listOf("Aes128", "OcbCipher", "OcbNonce", "MoshKey", "MoshPacketCodec")) {
            assertTrue(
                "baseline-prof.txt must include real hot Mosh class $moshClass",
                baselineProf.contains("Lnet/potafree/shinphony/core/mosh/$moshClass;"),
            )
        }

        val appBuild = File(androidRoot, "app/build.gradle.kts").readText()
        assertTrue(
            "app/build.gradle.kts must fail closed via GradleException on partial signing configuration",
            appBuild.contains("GradleException"),
        )
        assertFalse(
            "app/build.gradle.kts must not .trim() release keystore passwords",
            appBuild.contains("SHINPHONY_ANDROID_KEYSTORE_PASSWORD\")?.trim()") ||
                appBuild.contains("SHINPHONY_ANDROID_KEY_PASSWORD\")?.trim()"),
        )
    }
}
