#include <RexSnapshot.h>
#include <jni.h>
#include <limits.h>
#include <stdint.h>
#include <stddef.h>

JNIEXPORT jbyteArray JNICALL
Java_net_potafree_shinphony_native_rex_RexSnapshotNative_nativeDecodeSnapshot(
    JNIEnv *env, jclass clazz, jbyteArray input, jlongArray outConsumed, jintArray outCode) {
  (void)clazz;
  if (outConsumed == NULL || outCode == NULL ||
      (*env)->GetArrayLength(env, outConsumed) < 1 ||
      (*env)->GetArrayLength(env, outCode) < 1) {
    return NULL;
  }

  uint8_t *out_bytes = NULL;
  size_t out_len = 0;
  size_t consumed = 0;
  int rc = -1;

  if (input == NULL) {
    rc = sp_rex_snapshot_vt(NULL, 0, &out_bytes, &out_len, &consumed);
  } else {
    jsize input_len = (*env)->GetArrayLength(env, input);
    if (input_len <= 0) {
      static const uint8_t empty_sentinel = 0;
      rc = sp_rex_snapshot_vt(&empty_sentinel, 0, &out_bytes, &out_len, &consumed);
    } else {
      jbyte *bytes = (*env)->GetByteArrayElements(env, input, NULL);
      if (bytes == NULL) {
        return NULL;
      }
      rc = sp_rex_snapshot_vt(
          (const uint8_t *)bytes, (size_t)input_len, &out_bytes, &out_len, &consumed);
      (*env)->ReleaseByteArrayElements(env, input, bytes, JNI_ABORT);
    }
  }

  jlong consumed_j = (jlong)consumed;
  jint rc_j = (jint)rc;
  (*env)->SetLongArrayRegion(env, outConsumed, 0, 1, &consumed_j);
  (*env)->SetIntArrayRegion(env, outCode, 0, 1, &rc_j);

  jbyteArray result = NULL;
  if (rc == 0 && out_len <= (size_t)INT32_MAX) {
    result = (*env)->NewByteArray(env, (jsize)out_len);
    if (result != NULL && out_len > 0 && out_bytes != NULL) {
      (*env)->SetByteArrayRegion(env, result, 0, (jsize)out_len, (const jbyte *)out_bytes);
    }
  }

  if (out_bytes != NULL) {
    sp_rex_free(out_bytes);
  }
  return result;
}
