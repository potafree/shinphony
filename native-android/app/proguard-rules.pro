# Shinphony Android R8 full-mode keep rules (AGP 8.11+).
# Audited against every FindClass / Get*MethodID / Get*FieldID / GetObjectClass call
# across native-android/native/{ghostty-vt,rex,ssh,terminal-gl,screen-codec,markdown}.

# ---------------------------------------------------------------------------
# 1. Crash stacktrace attributes (Play Console mapping upload ready)
# ---------------------------------------------------------------------------
-keepattributes SourceFile,LineNumberTable
-renamesourcefileattribute SourceFile

# ---------------------------------------------------------------------------
# 2. JNI native methods across all 6 native modules
# ---------------------------------------------------------------------------
-keepclasseswithmembernames,includedescriptorclasses class * {
    native <methods>;
}

# Preserve exact JVM class names for all JNI native method holders.
-keep class net.potafree.shinphony.native.ghostty.GhosttyVtNative {
    native <methods>;
}
-keep class net.potafree.shinphony.native.ghostty.GhosttyTerminalSession {
    native <methods>;
}
-keep class net.potafree.shinphony.native.rex.RexSnapshotNative {
    native <methods>;
}
-keep class net.potafree.shinphony.native.ssh.ShinSshNative {
    native <methods>;
    public static java.lang.String decodeUtf8Lossy(byte[]);
}
-keep class net.potafree.shinphony.native.terminalgl.TerminalGlNative {
    native <methods>;
}
-keep class net.potafree.shinphony.native.screencodec.ScreenCodecNative {
    native <methods>;
    public static net.potafree.shinphony.native.screencodec.ScreenUdpDatagram createDatagram(byte[], byte[], int);
}

-keep class net.potafree.shinphony.native.markdown.NativeMarkdownBridge {
    native <methods>;
}
-keep class net.potafree.shinphony.native.markdown.NativeTextMeasurer {
    public float[] measure(byte[], float, float);
}

# ---------------------------------------------------------------------------
# 3. Classes, constructors, and callbacks looked up from C/C++ via JNI
# ---------------------------------------------------------------------------
# :native:ssh (ssh_jni.c)
-keep class net.potafree.shinphony.native.ssh.ShinSshNativeException {
    public <init>(int, java.lang.String);
}
-keep class net.potafree.shinphony.core.connect.SshExecResult {
    public <init>(int, byte[], byte[]);
}
-keep class net.potafree.shinphony.core.connect.SshSftpEntry {
    public <init>(java.lang.String, long, boolean, int, long);
}
-keep interface net.potafree.shinphony.native.ssh.NativeHostKeyCallback {
    public boolean verify(java.lang.String, java.lang.String, byte[]);
}
-keep class * implements net.potafree.shinphony.native.ssh.NativeHostKeyCallback {
    public boolean verify(java.lang.String, java.lang.String, byte[]);
}
-keep interface net.potafree.shinphony.native.ssh.HardwareSigner {
    public byte[] sign(byte[]);
}
-keep class * implements net.potafree.shinphony.native.ssh.HardwareSigner {
    public byte[] sign(byte[]);
}

# :native:markdown (markdown_jni.c)
# The platform exception is looked up by name when native allocation fails.
-keep class java.lang.OutOfMemoryError {
    public <init>(java.lang.String);
}

# :native:terminal-gl (terminal_gl_jni.cpp / gl_renderer.cpp)
-keep class net.potafree.shinphony.native.terminalgl.GlyphRasterizer {
    public android.graphics.Bitmap rasterizeGlyph(byte[], boolean, boolean, int, int[]);
}

# :native:screen-codec (screen_codec_jni.cpp)
-keep class net.potafree.shinphony.native.screencodec.ScreenUdpDatagram {
    public <init>(byte[], java.lang.String, int);
}

# ---------------------------------------------------------------------------
# 4. Android manifest entry points
# ---------------------------------------------------------------------------
-keep class net.potafree.shinphony.ShinphonyApplication
-keep class net.potafree.shinphony.MainActivity
-keep class net.potafree.shinphony.platform.network.UserInitiatedTransferJobService
-keep class net.potafree.shinphony.platform.push.ShinphonyFirebaseMessagingService
-keep class net.potafree.shinphony.platform.push.ShinphonyPulseWidgetProvider

# ---------------------------------------------------------------------------
# 5. Third-party & Jetpack library guards for R8 full mode
# ---------------------------------------------------------------------------
# Google Tink & shaded protobuf keysets
-keep class * extends com.google.crypto.tink.shaded.protobuf.GeneratedMessageLite {
    *;
}
-keep class com.google.crypto.tink.proto.** { *; }

# Jetpack DataStore Preferences protobuf
-keep class * extends androidx.datastore.preferences.protobuf.GeneratedMessageLite {
    *;
}

# Jetpack WindowManager (foldable hinge posture / sidecar / extensions)
-keep class androidx.window.layout.** { *; }
-keep class androidx.window.extensions.** { *; }

# AndroidX BiometricPrompt
-keep class androidx.biometric.** { *; }

# CameraX & Camera2 provider lookup
-keep class * implements androidx.camera.core.CameraXConfig$Provider {
    public <init>();
    public androidx.camera.core.CameraXConfig getCameraXConfig();
}

# ZXing QR scanner enums
-keepclassmembers enum com.google.zxing.** {
    public static **[] values();
    public static ** valueOf(java.lang.String);
}

# Firebase Cloud Messaging service & callbacks
-keep class * extends com.google.firebase.messaging.FirebaseMessagingService {
    public <init>();
}

# Kotlin Coroutines ServiceLoader dispatchers & exception handlers
-keepnames class kotlinx.coroutines.internal.MainDispatcherFactory {}
-keepnames class kotlinx.coroutines.CoroutineExceptionHandler {}
-keepclassmembers class kotlinx.coroutines.android.AndroidDispatcherFactory {
    public <init>();
}
