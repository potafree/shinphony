#include "render_thread.hpp"
#include "shin_ghostty_session.h"

#include <android/native_window_jni.h>
#include <jni.h>

#include <cstdint>

namespace {

JavaVM *g_jvm = nullptr;

shin::terminalgl::RenderThread *fromHandle(jlong handle) {
  if (handle == 0) {
    return nullptr;
  }
  return reinterpret_cast<shin::terminalgl::RenderThread *>(static_cast<intptr_t>(handle));
}

}  // namespace

extern "C" {

JNIEXPORT jint JNICALL JNI_OnLoad(JavaVM *vm, void * /*reserved*/) {
  g_jvm = vm;
  return JNI_VERSION_1_6;
}

JNIEXPORT void JNICALL JNI_OnUnload(JavaVM * /*vm*/, void * /*reserved*/) { g_jvm = nullptr; }

JNIEXPORT jlong JNICALL
Java_net_potafree_shinphony_native_terminalgl_TerminalGlNative_nativeCreate(
    JNIEnv *env, jclass /*clazz*/, jobject rasterizer) {
  if (g_jvm == nullptr || rasterizer == nullptr) {
    return 0;
  }
  jclass rasterizer_cls = env->GetObjectClass(rasterizer);
  if (rasterizer_cls == nullptr || env->ExceptionCheck()) {
    return 0;
  }
  jmethodID mid = env->GetMethodID(
      rasterizer_cls, "rasterizeGlyph", "([BZZI[I)Landroid/graphics/Bitmap;");
  env->DeleteLocalRef(rasterizer_cls);
  if (mid == nullptr || env->ExceptionCheck()) {
    return 0;
  }

  jobject global_ref = env->NewGlobalRef(rasterizer);
  if (global_ref == nullptr || env->ExceptionCheck()) {
    return 0;
  }

  auto *rt = new shin::terminalgl::RenderThread(g_jvm, global_ref, mid);
  rt->start();
  return static_cast<jlong>(reinterpret_cast<intptr_t>(rt));
}

JNIEXPORT void JNICALL
Java_net_potafree_shinphony_native_terminalgl_TerminalGlNative_nativeDestroy(
    JNIEnv * /*env*/, jclass /*clazz*/, jlong handle) {
  auto *rt = fromHandle(handle);
  if (rt == nullptr) {
    return;
  }
  rt->stopAndJoin();
  delete rt;
}

JNIEXPORT void JNICALL
Java_net_potafree_shinphony_native_terminalgl_TerminalGlNative_nativeSurfaceCreated(
    JNIEnv *env, jclass /*clazz*/, jlong handle, jobject surface, jint width, jint height) {
  auto *rt = fromHandle(handle);
  if (rt == nullptr || surface == nullptr) {
    return;
  }
  ANativeWindow *window = ANativeWindow_fromSurface(env, surface);
  if (window == nullptr) {
    return;
  }
  rt->setSurface(window, width, height);
  ANativeWindow_release(window);
}

JNIEXPORT void JNICALL
Java_net_potafree_shinphony_native_terminalgl_TerminalGlNative_nativeSurfaceChanged(
    JNIEnv * /*env*/, jclass /*clazz*/, jlong handle, jint width, jint height) {
  auto *rt = fromHandle(handle);
  if (rt != nullptr) {
    rt->resizeSurface(width, height);
  }
}

JNIEXPORT void JNICALL
Java_net_potafree_shinphony_native_terminalgl_TerminalGlNative_nativeSurfaceDestroyed(
    JNIEnv * /*env*/, jclass /*clazz*/, jlong handle) {
  auto *rt = fromHandle(handle);
  if (rt != nullptr) {
    rt->destroySurface();
  }
}

JNIEXPORT void JNICALL
Java_net_potafree_shinphony_native_terminalgl_TerminalGlNative_nativeAttachSession(
    JNIEnv * /*env*/, jclass /*clazz*/, jlong handle, jlong retained_session_ptr) {
  auto *rt = fromHandle(handle);
  auto *session =
      reinterpret_cast<ShinGhosttySession *>(static_cast<intptr_t>(retained_session_ptr));
  if (rt == nullptr) {
    if (session != nullptr) {
      shin_ghostty_session_release(session);
    }
    return;
  }
  rt->attachSession(session);
}

JNIEXPORT void JNICALL
Java_net_potafree_shinphony_native_terminalgl_TerminalGlNative_nativeSetPalette(
    JNIEnv *env,
    jclass /*clazz*/,
    jlong handle,
    jint fg_argb,
    jint bg_argb,
    jint cursor_argb,
    jint selection_argb,
    jintArray ansi16,
    jint cursor_style,
    jboolean cursor_blink_enabled,
    jboolean power_save_mode,
    jint cell_width_px,
    jint cell_height_px,
    jint baseline_offset_px,
    jboolean invalidate_atlas) {
  auto *rt = fromHandle(handle);
  if (rt == nullptr || ansi16 == nullptr) {
    return;
  }
  if (env->GetArrayLength(ansi16) < 16) {
    return;
  }
  jint colors[16];
  env->GetIntArrayRegion(ansi16, 0, 16, colors);
  if (env->ExceptionCheck()) {
    return;
  }

  shin::terminalgl::TerminalPaletteNative pal{};
  pal.fg_argb = static_cast<uint32_t>(fg_argb);
  pal.bg_argb = static_cast<uint32_t>(bg_argb);
  pal.cursor_argb = static_cast<uint32_t>(cursor_argb);
  pal.selection_argb = static_cast<uint32_t>(selection_argb);
  for (int i = 0; i < 16; ++i) {
    pal.ansi16_argb[static_cast<size_t>(i)] = static_cast<uint32_t>(colors[i]);
  }
  pal.cursor_style = cursor_style;
  pal.cursor_blink_enabled = cursor_blink_enabled == JNI_TRUE;
  pal.power_save_mode = power_save_mode == JNI_TRUE;
  pal.cell_width_px = cell_width_px;
  pal.cell_height_px = cell_height_px;
  pal.baseline_offset_px = baseline_offset_px;

  rt->setPalette(pal, invalidate_atlas == JNI_TRUE);
}

JNIEXPORT void JNICALL
Java_net_potafree_shinphony_native_terminalgl_TerminalGlNative_nativeSetSelection(
    JNIEnv * /*env*/,
    jclass /*clazz*/,
    jlong handle,
    jboolean active,
    jint start_row,
    jint start_col,
    jint end_row,
    jint end_col,
    jboolean rectangular) {
  auto *rt = fromHandle(handle);
  if (rt == nullptr) {
    return;
  }
  shin::terminalgl::TerminalSelectionNative sel{};
  sel.active = active == JNI_TRUE;
  sel.start_row = start_row;
  sel.start_col = start_col;
  sel.end_row = end_row;
  sel.end_col = end_col;
  sel.rectangular = rectangular == JNI_TRUE;
  rt->setSelection(sel);
}

JNIEXPORT void JNICALL
Java_net_potafree_shinphony_native_terminalgl_TerminalGlNative_nativeSetComposingRange(
    JNIEnv * /*env*/, jclass /*clazz*/, jlong handle, jint row, jint start_col, jint length) {
  auto *rt = fromHandle(handle);
  if (rt == nullptr) {
    return;
  }
  rt->setComposingRange({row, start_col, length});
}

JNIEXPORT void JNICALL
Java_net_potafree_shinphony_native_terminalgl_TerminalGlNative_nativeSetBlinkSettleMs(
    JNIEnv * /*env*/, jclass /*clazz*/, jlong handle, jlong settle_ms) {
  auto *rt = fromHandle(handle);
  if (rt != nullptr) {
    rt->setBlinkSettleMs(static_cast<int64_t>(settle_ms));
  }
}

JNIEXPORT void JNICALL
Java_net_potafree_shinphony_native_terminalgl_TerminalGlNative_nativeSetMinFrameIntervalNs(
    JNIEnv * /*env*/, jclass /*clazz*/, jlong handle, jlong min_frame_interval_ns) {
  auto *rt = fromHandle(handle);
  if (rt != nullptr) {
    rt->setMinFrameIntervalNs(static_cast<int64_t>(min_frame_interval_ns));
  }
}

JNIEXPORT void JNICALL
Java_net_potafree_shinphony_native_terminalgl_TerminalGlNative_nativeSetPaused(
    JNIEnv * /*env*/, jclass /*clazz*/, jlong handle, jboolean paused) {
  auto *rt = fromHandle(handle);
  if (rt != nullptr) {
    rt->setPaused(paused == JNI_TRUE);
  }
}

JNIEXPORT jlongArray JNICALL
Java_net_potafree_shinphony_native_terminalgl_TerminalGlNative_nativeReadStats(
    JNIEnv *env, jclass /*clazz*/, jlong handle) {
  auto *rt = fromHandle(handle);
  int64_t raw[5] = {0, 0, 0, 0, 0};
  if (rt != nullptr) {
    rt->readStats(raw);
  }
  jlong vals[5] = {raw[0], raw[1], raw[2], raw[3], raw[4]};
  jlongArray out = env->NewLongArray(5);
  if (out == nullptr || env->ExceptionCheck()) {
    return nullptr;
  }
  env->SetLongArrayRegion(out, 0, 5, vals);
  if (env->ExceptionCheck()) {
    return nullptr;
  }
  return out;
}

}  // extern "C"
