#include "screen_gl_renderer.hpp"
#include "screen_udp_socket.hpp"

#include <android/native_window_jni.h>
#include <jni.h>

#include <cstdint>
#include <vector>

namespace {

shin::screencodec::ScreenGlRenderer *fromGlHandle(jlong handle) {
  if (handle == 0) {
    return nullptr;
  }
  return reinterpret_cast<shin::screencodec::ScreenGlRenderer *>(static_cast<intptr_t>(handle));
}

jbyteArray makeJByteArray(JNIEnv *env, const uint8_t *data, size_t len) {
  if (env == nullptr || env->ExceptionCheck()) {
    return nullptr;
  }
  const jsize jlen = static_cast<jsize>(len);
  jbyteArray arr = env->NewByteArray(jlen);
  if (arr == nullptr || env->ExceptionCheck()) {
    if (arr != nullptr) env->DeleteLocalRef(arr);
    return nullptr;
  }
  if (jlen > 0 && data != nullptr) {
    env->SetByteArrayRegion(arr, 0, jlen, reinterpret_cast<const jbyte *>(data));
    if (env->ExceptionCheck()) {
      env->DeleteLocalRef(arr);
      return nullptr;
    }
  }
  return arr;
}

}  // namespace

extern "C" {

JNIEXPORT jint JNICALL JNI_OnLoad(JavaVM * /*vm*/, void * /*reserved*/) {
  return JNI_VERSION_1_6;
}

JNIEXPORT void JNICALL JNI_OnUnload(JavaVM * /*vm*/, void * /*reserved*/) {}

JNIEXPORT jlong JNICALL
Java_net_potafree_shinphony_native_screencodec_ScreenCodecNative_nativeGlCreate(
    JNIEnv * /*env*/, jclass /*clazz*/) {
  auto *renderer = new shin::screencodec::ScreenGlRenderer();
  return static_cast<jlong>(reinterpret_cast<intptr_t>(renderer));
}

JNIEXPORT void JNICALL
Java_net_potafree_shinphony_native_screencodec_ScreenCodecNative_nativeGlDestroy(
    JNIEnv * /*env*/, jclass /*clazz*/, jlong handle) {
  auto *renderer = fromGlHandle(handle);
  if (renderer == nullptr) {
    return;
  }
  renderer->destroyAll();
  delete renderer;
}

JNIEXPORT jint JNICALL
Java_net_potafree_shinphony_native_screencodec_ScreenCodecNative_nativeGlSurfaceCreated(
    JNIEnv *env, jclass /*clazz*/, jlong handle, jobject surface, jint width, jint height) {
  auto *renderer = fromGlHandle(handle);
  if (renderer == nullptr || surface == nullptr || env->ExceptionCheck()) {
    return 0;
  }
  ANativeWindow *window = ANativeWindow_fromSurface(env, surface);
  if (window == nullptr || env->ExceptionCheck()) {
    if (window != nullptr) ANativeWindow_release(window);
    return 0;
  }
  const uint32_t oes_tex = renderer->attachWindow(window, width, height);
  ANativeWindow_release(window);
  return static_cast<jint>(oes_tex);
}

JNIEXPORT void JNICALL
Java_net_potafree_shinphony_native_screencodec_ScreenCodecNative_nativeGlSurfaceChanged(
    JNIEnv * /*env*/, jclass /*clazz*/, jlong handle, jint width, jint height) {
  auto *renderer = fromGlHandle(handle);
  if (renderer != nullptr) {
    renderer->resizeSurface(width, height);
  }
}

JNIEXPORT void JNICALL
Java_net_potafree_shinphony_native_screencodec_ScreenCodecNative_nativeGlSurfaceDestroyed(
    JNIEnv * /*env*/, jclass /*clazz*/, jlong handle) {
  auto *renderer = fromGlHandle(handle);
  if (renderer != nullptr) {
    renderer->detachWindow();
  }
}

JNIEXPORT jboolean JNICALL
Java_net_potafree_shinphony_native_screencodec_ScreenCodecNative_nativeGlUpdateCursorTexture(
    JNIEnv *env,
    jclass /*clazz*/,
    jlong handle,
    jbyteArray rgba_bytes,
    jint width,
    jint height) {
  auto *renderer = fromGlHandle(handle);
  if (renderer == nullptr || env->ExceptionCheck()) {
    return JNI_FALSE;
  }
  if (rgba_bytes == nullptr || width <= 0 || height <= 0) {
    return renderer->updateCursorTexture(nullptr, 0, 0) ? JNI_TRUE : JNI_FALSE;
  }
  const jsize arr_len = env->GetArrayLength(rgba_bytes);
  if (env->ExceptionCheck()) {
    return JNI_FALSE;
  }
  const int64_t expected_bytes = static_cast<int64_t>(width) * static_cast<int64_t>(height) * 4LL;
  if (expected_bytes <= 0 || static_cast<int64_t>(arr_len) < expected_bytes) {
    return JNI_FALSE;
  }
  std::vector<uint8_t> pixels(static_cast<size_t>(expected_bytes));
  env->GetByteArrayRegion(
      rgba_bytes,
      0,
      static_cast<jsize>(expected_bytes),
      reinterpret_cast<jbyte *>(pixels.data()));
  if (env->ExceptionCheck()) {
    return JNI_FALSE;
  }
  return renderer->updateCursorTexture(pixels.data(), width, height) ? JNI_TRUE : JNI_FALSE;
}

JNIEXPORT jboolean JNICALL
Java_net_potafree_shinphony_native_screencodec_ScreenCodecNative_nativeGlRenderFrame(
    JNIEnv *env,
    jclass /*clazz*/,
    jlong handle,
    jfloatArray tex_matrix,
    jboolean has_video_frame,
    jfloat frame_x,
    jfloat frame_y,
    jfloat frame_w,
    jfloat frame_h,
    jboolean cursor_visible,
    jfloat cursor_x,
    jfloat cursor_y,
    jfloat cursor_w,
    jfloat cursor_h) {
  auto *renderer = fromGlHandle(handle);
  if (renderer == nullptr || env->ExceptionCheck()) {
    return JNI_FALSE;
  }
  float matrix[16] = {
      1.0f, 0.0f, 0.0f, 0.0f,
      0.0f, 1.0f, 0.0f, 0.0f,
      0.0f, 0.0f, 1.0f, 0.0f,
      0.0f, 0.0f, 0.0f, 1.0f,
  };
  if (tex_matrix != nullptr) {
    const jsize len = env->GetArrayLength(tex_matrix);
    if (env->ExceptionCheck()) {
      return JNI_FALSE;
    }
    if (len >= 16) {
      env->GetFloatArrayRegion(tex_matrix, 0, 16, matrix);
      if (env->ExceptionCheck()) {
        return JNI_FALSE;
      }
    }
  }
  const shin::screencodec::RectNorm frame_rect{frame_x, frame_y, frame_w, frame_h};
  const shin::screencodec::RectNorm cursor_rect{cursor_x, cursor_y, cursor_w, cursor_h};
  const bool ok = renderer->renderFrame(
      matrix,
      has_video_frame == JNI_TRUE,
      frame_rect,
      cursor_visible == JNI_TRUE,
      cursor_rect);
  return ok ? JNI_TRUE : JNI_FALSE;
}

JNIEXPORT jlongArray JNICALL
Java_net_potafree_shinphony_native_screencodec_ScreenCodecNative_nativeGlReadStats(
    JNIEnv *env, jclass /*clazz*/, jlong handle) {
  if (env->ExceptionCheck()) {
    return nullptr;
  }
  auto *renderer = fromGlHandle(handle);
  jlong vals[2] = {0, 0};
  if (renderer != nullptr) {
    vals[0] = static_cast<jlong>(renderer->framesRendered());
    vals[1] = static_cast<jlong>(renderer->glErrorCount());
  }
  jlongArray out = env->NewLongArray(2);
  if (out == nullptr || env->ExceptionCheck()) {
    if (out != nullptr) env->DeleteLocalRef(out);
    return nullptr;
  }
  env->SetLongArrayRegion(out, 0, 2, vals);
  if (env->ExceptionCheck()) {
    env->DeleteLocalRef(out);
    return nullptr;
  }
  return out;
}

JNIEXPORT jlong JNICALL
Java_net_potafree_shinphony_native_screencodec_ScreenCodecNative_nativeUdpOpen(
    JNIEnv * /*env*/, jclass /*clazz*/, jint bind_port, jboolean prefer_ipv6) {
  return static_cast<jlong>(
      shin::screencodec::ScreenUdpSocketManager::open(bind_port, prefer_ipv6 == JNI_TRUE));
}

JNIEXPORT jint JNICALL
Java_net_potafree_shinphony_native_screencodec_ScreenCodecNative_nativeUdpLocalPort(
    JNIEnv * /*env*/, jclass /*clazz*/, jlong handle) {
  return static_cast<jint>(shin::screencodec::ScreenUdpSocketManager::localPort(handle));
}

JNIEXPORT jboolean JNICALL
Java_net_potafree_shinphony_native_screencodec_ScreenCodecNative_nativeUdpSetPeer(
    JNIEnv *env,
    jclass /*clazz*/,
    jlong handle,
    jstring jhost,
    jint port) {
  if (env->ExceptionCheck() || jhost == nullptr) {
    return JNI_FALSE;
  }
  const char *host = env->GetStringUTFChars(jhost, nullptr);
  if (host == nullptr || env->ExceptionCheck()) {
    if (host != nullptr) env->ReleaseStringUTFChars(jhost, host);
    return JNI_FALSE;
  }
  const bool ok = shin::screencodec::ScreenUdpSocketManager::setPeer(handle, host, port);
  env->ReleaseStringUTFChars(jhost, host);
  return ok ? JNI_TRUE : JNI_FALSE;
}

JNIEXPORT jint JNICALL
Java_net_potafree_shinphony_native_screencodec_ScreenCodecNative_nativeUdpSendTo(
    JNIEnv *env,
    jclass /*clazz*/,
    jlong handle,
    jstring jhost,
    jint port,
    jbyteArray jdata,
    jint offset,
    jint length) {
  if (env->ExceptionCheck() || jhost == nullptr || jdata == nullptr || offset < 0 || length < 0) {
    return -1;
  }
  const jsize arr_len = env->GetArrayLength(jdata);
  if (env->ExceptionCheck() || offset > arr_len || length > arr_len - offset) {
    return -1;
  }
  const char *host = env->GetStringUTFChars(jhost, nullptr);
  if (host == nullptr || env->ExceptionCheck()) {
    if (host != nullptr) env->ReleaseStringUTFChars(jhost, host);
    return -1;
  }

  std::vector<uint8_t> copy(static_cast<size_t>(length));
  if (length > 0) {
    env->GetByteArrayRegion(jdata, offset, length, reinterpret_cast<jbyte *>(copy.data()));
    if (env->ExceptionCheck()) {
      env->ReleaseStringUTFChars(jhost, host);
      return -1;
    }
  }

  const int32_t sent = shin::screencodec::ScreenUdpSocketManager::sendTo(
      handle, host, port, copy.data(), copy.size());
  env->ReleaseStringUTFChars(jhost, host);
  return static_cast<jint>(sent);
}

JNIEXPORT jobject JNICALL
Java_net_potafree_shinphony_native_screencodec_ScreenCodecNative_nativeUdpRecvFrom(
    JNIEnv *env, jclass clazz, jlong handle, jint max_bytes, jint timeout_ms) {
  if (env->ExceptionCheck() || max_bytes <= 0) {
    return nullptr;
  }
  const shin::screencodec::UdpRecvResult res =
      shin::screencodec::ScreenUdpSocketManager::recvFrom(handle, max_bytes, timeout_ms);
  if (res.status != shin::screencodec::UdpRecvResult::Status::kOk) {
    return nullptr;
  }

  jbyteArray jpayload = makeJByteArray(env, res.payload.data(), res.payload.size());
  if (jpayload == nullptr) {
    return nullptr;
  }
  jbyteArray jhost_ascii = makeJByteArray(
      env, reinterpret_cast<const uint8_t *>(res.peer_host.data()), res.peer_host.size());
  if (jhost_ascii == nullptr) {
    env->DeleteLocalRef(jpayload);
    return nullptr;
  }

  jmethodID factory = env->GetStaticMethodID(
      clazz,
      "createDatagram",
      "([B[BI)Lnet/potafree/shinphony/native/screencodec/ScreenUdpDatagram;");
  if (factory == nullptr || env->ExceptionCheck()) {
    env->DeleteLocalRef(jpayload);
    env->DeleteLocalRef(jhost_ascii);
    return nullptr;
  }

  jobject datagram = env->CallStaticObjectMethod(
      clazz, factory, jpayload, jhost_ascii, static_cast<jint>(res.peer_port));
  env->DeleteLocalRef(jpayload);
  env->DeleteLocalRef(jhost_ascii);
  if (env->ExceptionCheck()) {
    if (datagram != nullptr) env->DeleteLocalRef(datagram);
    return nullptr;
  }
  return datagram;
}

JNIEXPORT void JNICALL
Java_net_potafree_shinphony_native_screencodec_ScreenCodecNative_nativeUdpClose(
    JNIEnv * /*env*/, jclass /*clazz*/, jlong handle) {
  shin::screencodec::ScreenUdpSocketManager::close(handle);
}

}  // extern "C"
