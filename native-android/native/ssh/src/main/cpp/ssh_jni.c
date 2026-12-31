#include "ssh_session.h"

#include <jni.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

extern void OPENSSL_cleanse(void *ptr, size_t len);

static jbyteArray shin_bytes_to_jbytearray(JNIEnv *env, const unsigned char *data, size_t len) {
  if ((*env)->ExceptionCheck(env)) return NULL;
  jsize jlen = (jsize)len;
  jbyteArray arr = (*env)->NewByteArray(env, jlen);
  if (arr == NULL || (*env)->ExceptionCheck(env)) {
    if (arr != NULL) (*env)->DeleteLocalRef(env, arr);
    return NULL;
  }
  if (jlen > 0 && data != NULL) {
    (*env)->SetByteArrayRegion(env, arr, 0, jlen, (const jbyte *)data);
    if ((*env)->ExceptionCheck(env)) {
      (*env)->DeleteLocalRef(env, arr);
      return NULL;
    }
  }
  return arr;
}

/*
 * Safe UTF-8 marshaling for untrusted remote strings (SFTP filenames, server error messages,
 * host-key algorithm names): passes raw bytes to ShinSshNative.decodeUtf8Lossy(byte[]) so
 * ART CheckJNI NEVER aborts on 4-byte emoji UTF-8 (0xF0..0xF4) or invalid POSIX byte sequences.
 */
static jstring shin_cstr_to_safe_jstring(JNIEnv *env, const char *str) {
  if ((*env)->ExceptionCheck(env)) return NULL;
  const char *effective = str != NULL ? str : "";
  size_t len = strlen(effective);
  jbyteArray jbytes = shin_bytes_to_jbytearray(env, (const unsigned char *)effective, len);
  if (jbytes == NULL) return NULL;

  jclass native_cls = (*env)->FindClass(env, "net/potafree/shinphony/native/ssh/ShinSshNative");
  if (native_cls == NULL || (*env)->ExceptionCheck(env)) {
    (*env)->DeleteLocalRef(env, jbytes);
    if (native_cls != NULL) (*env)->DeleteLocalRef(env, native_cls);
    return NULL;
  }
  jmethodID decode_mid = (*env)->GetStaticMethodID(env, native_cls, "decodeUtf8Lossy", "([B)Ljava/lang/String;");
  if (decode_mid == NULL || (*env)->ExceptionCheck(env)) {
    (*env)->DeleteLocalRef(env, jbytes);
    (*env)->DeleteLocalRef(env, native_cls);
    return NULL;
  }
  jstring result = (jstring)(*env)->CallStaticObjectMethod(env, native_cls, decode_mid, jbytes);
  (*env)->DeleteLocalRef(env, jbytes);
  (*env)->DeleteLocalRef(env, native_cls);
  if ((*env)->ExceptionCheck(env)) {
    if (result != NULL) (*env)->DeleteLocalRef(env, result);
    return NULL;
  }
  return result;
}

static unsigned char *shin_copy_jbytearray_secret(JNIEnv *env, jbyteArray arr, size_t *out_len) {
  *out_len = 0;
  if (arr == NULL || (*env)->ExceptionCheck(env)) return NULL;
  jsize len = (*env)->GetArrayLength(env, arr);
  if ((*env)->ExceptionCheck(env) || len < 0) return NULL;
  size_t alloc_size = len > 0 ? (size_t)len : 1U;
  unsigned char *buf = (unsigned char *)malloc(alloc_size);
  if (buf == NULL) return NULL;
  if (len > 0) {
    (*env)->GetByteArrayRegion(env, arr, 0, len, (jbyte *)buf);
    if ((*env)->ExceptionCheck(env)) {
      OPENSSL_cleanse(buf, alloc_size);
      free(buf);
      return NULL;
    }
  } else {
    buf[0] = 0;
  }
  *out_len = (size_t)len;
  return buf;
}

static void shin_throw_native_exception(JNIEnv *env, int code, const char *message) {
  if ((*env)->ExceptionCheck(env)) {
    return;
  }
  jclass ex_cls = (*env)->FindClass(env, "net/potafree/shinphony/native/ssh/ShinSshNativeException");
  if (ex_cls == NULL || (*env)->ExceptionCheck(env)) {
    if (ex_cls != NULL) (*env)->DeleteLocalRef(env, ex_cls);
    return;
  }
  jmethodID ctor = (*env)->GetMethodID(env, ex_cls, "<init>", "(ILjava/lang/String;)V");
  if (ctor == NULL || (*env)->ExceptionCheck(env)) {
    (*env)->DeleteLocalRef(env, ex_cls);
    return;
  }
  jstring jmsg = shin_cstr_to_safe_jstring(env, message != NULL ? message : "SSH native error");
  if (jmsg == NULL || (*env)->ExceptionCheck(env)) {
    if (jmsg != NULL) (*env)->DeleteLocalRef(env, jmsg);
    (*env)->DeleteLocalRef(env, ex_cls);
    return;
  }
  jobject ex = (*env)->NewObject(env, ex_cls, ctor, (jint)code, jmsg);
  (*env)->DeleteLocalRef(env, jmsg);
  (*env)->DeleteLocalRef(env, ex_cls);
  if (ex != NULL && !(*env)->ExceptionCheck(env)) {
    (*env)->Throw(env, (jthrowable)ex);
    (*env)->DeleteLocalRef(env, ex);
  } else if (ex != NULL) {
    (*env)->DeleteLocalRef(env, ex);
  }
}

static jobject shin_sftp_entry_to_java(JNIEnv *env, const ShinSftpEntryC *entry) {
  if ((*env)->ExceptionCheck(env)) return NULL;
  jclass cls = (*env)->FindClass(env, "net/potafree/shinphony/core/connect/SshSftpEntry");
  if (cls == NULL || (*env)->ExceptionCheck(env)) {
    if (cls != NULL) (*env)->DeleteLocalRef(env, cls);
    return NULL;
  }
  jmethodID ctor = (*env)->GetMethodID(env, cls, "<init>", "(Ljava/lang/String;JZIJ)V");
  if (ctor == NULL || (*env)->ExceptionCheck(env)) {
    (*env)->DeleteLocalRef(env, cls);
    return NULL;
  }
  jstring jname = shin_cstr_to_safe_jstring(env, entry->name != NULL ? entry->name : "");
  if (jname == NULL || (*env)->ExceptionCheck(env)) {
    if (jname != NULL) (*env)->DeleteLocalRef(env, jname);
    (*env)->DeleteLocalRef(env, cls);
    return NULL;
  }
  jobject obj = (*env)->NewObject(
      env,
      cls,
      ctor,
      jname,
      (jlong)entry->size,
      entry->is_directory ? JNI_TRUE : JNI_FALSE,
      (jint)entry->permissions,
      (jlong)entry->modified_epoch_seconds);
  (*env)->DeleteLocalRef(env, jname);
  (*env)->DeleteLocalRef(env, cls);
  if ((*env)->ExceptionCheck(env)) {
    if (obj != NULL) (*env)->DeleteLocalRef(env, obj);
    return NULL;
  }
  return obj;
}

typedef struct {
  JNIEnv *env;
  jobject callback_obj;
} ShinJniHostKeyCtx;

static int shin_jni_hostkey_verify(
    const char *key_type,
    const char *fingerprint_sha256,
    const unsigned char *raw_key,
    size_t raw_key_len,
    void *ctx_ptr) {
  ShinJniHostKeyCtx *ctx = (ShinJniHostKeyCtx *)ctx_ptr;
  JNIEnv *env = ctx->env;
  if (ctx->callback_obj == NULL || (*env)->ExceptionCheck(env)) return -1;

  jclass cb_cls = (*env)->GetObjectClass(env, ctx->callback_obj);
  if (cb_cls == NULL || (*env)->ExceptionCheck(env)) {
    if (cb_cls != NULL) (*env)->DeleteLocalRef(env, cb_cls);
    return -1;
  }
  jmethodID mid = (*env)->GetMethodID(env, cb_cls, "verify", "(Ljava/lang/String;Ljava/lang/String;[B)Z");
  (*env)->DeleteLocalRef(env, cb_cls);
  if (mid == NULL || (*env)->ExceptionCheck(env)) return -1;

  jstring jtype = shin_cstr_to_safe_jstring(env, key_type != NULL ? key_type : "unknown");
  if (jtype == NULL) return -1;
  jstring jfp = shin_cstr_to_safe_jstring(env, fingerprint_sha256 != NULL ? fingerprint_sha256 : "");
  if (jfp == NULL) {
    (*env)->DeleteLocalRef(env, jtype);
    return -1;
  }
  jbyteArray jraw = shin_bytes_to_jbytearray(env, raw_key, raw_key_len);
  if (jraw == NULL) {
    (*env)->DeleteLocalRef(env, jtype);
    (*env)->DeleteLocalRef(env, jfp);
    return -1;
  }

  jboolean accepted = (*env)->CallBooleanMethod(env, ctx->callback_obj, mid, jtype, jfp, jraw);
  (*env)->DeleteLocalRef(env, jtype);
  (*env)->DeleteLocalRef(env, jfp);
  (*env)->DeleteLocalRef(env, jraw);

  if ((*env)->ExceptionCheck(env)) {
    return -1;
  }
  return accepted == JNI_TRUE ? 1 : 0;
}

typedef struct {
  JNIEnv *env;
  jobject signer_obj;
} ShinJniHardwareSignCtx;

static int shin_jni_hardware_sign(
    const unsigned char *data,
    size_t data_len,
    unsigned char **out_sig,
    size_t *out_sig_len,
    void *ctx_ptr) {
  ShinJniHardwareSignCtx *ctx = (ShinJniHardwareSignCtx *)ctx_ptr;
  JNIEnv *env = ctx->env;
  if (ctx->signer_obj == NULL || (*env)->ExceptionCheck(env)) return -1;

  jclass cls = (*env)->GetObjectClass(env, ctx->signer_obj);
  if (cls == NULL || (*env)->ExceptionCheck(env)) {
    if (cls != NULL) (*env)->DeleteLocalRef(env, cls);
    return -1;
  }
  jmethodID mid = (*env)->GetMethodID(env, cls, "sign", "([B)[B");
  (*env)->DeleteLocalRef(env, cls);
  if (mid == NULL || (*env)->ExceptionCheck(env)) return -1;

  jbyteArray jdata = shin_bytes_to_jbytearray(env, data, data_len);
  if (jdata == NULL) return -1;

  jbyteArray jsig = (jbyteArray)(*env)->CallObjectMethod(env, ctx->signer_obj, mid, jdata);
  (*env)->DeleteLocalRef(env, jdata);

  if ((*env)->ExceptionCheck(env) || jsig == NULL) {
    if (jsig != NULL) (*env)->DeleteLocalRef(env, jsig);
    return -1;
  }

  jsize sig_len = (*env)->GetArrayLength(env, jsig);
  if ((*env)->ExceptionCheck(env) || sig_len <= 0) {
    (*env)->DeleteLocalRef(env, jsig);
    return -1;
  }

  unsigned char *buf = (unsigned char *)malloc((size_t)sig_len);
  if (buf == NULL) {
    (*env)->DeleteLocalRef(env, jsig);
    return -1;
  }
  (*env)->GetByteArrayRegion(env, jsig, 0, sig_len, (jbyte *)buf);
  (*env)->DeleteLocalRef(env, jsig);
  if ((*env)->ExceptionCheck(env)) {
    free(buf);
    return -1;
  }

  *out_sig = buf;
  *out_sig_len = (size_t)sig_len;
  return 0;
}

JNIEXPORT jint JNICALL JNI_OnLoad(JavaVM *vm, void *reserved) {
  (void)vm;
  (void)reserved;
  (void)shin_ssh_global_init();
  return JNI_VERSION_1_6;
}

JNIEXPORT void JNICALL JNI_OnUnload(JavaVM *vm, void *reserved) {
  (void)vm;
  (void)reserved;
}

JNIEXPORT jstring JNICALL
Java_net_potafree_shinphony_native_ssh_ShinSshNative_nativeLibssh2Version(
    JNIEnv *env, jclass clazz) {
  (void)clazz;
  return shin_cstr_to_safe_jstring(env, shin_ssh_libssh2_version());
}

JNIEXPORT jstring JNICALL
Java_net_potafree_shinphony_native_ssh_ShinSshNative_nativeOpenSslVersion(
    JNIEnv *env, jclass clazz) {
  (void)clazz;
  return shin_cstr_to_safe_jstring(env, shin_ssh_openssl_version());
}

JNIEXPORT jstring JNICALL
Java_net_potafree_shinphony_native_ssh_ShinSshNative_nativeSha256Fingerprint(
    JNIEnv *env, jclass clazz, jbyteArray key_bytes) {
  (void)clazz;
  if (key_bytes == NULL) {
    shin_throw_native_exception(env, SHIN_SSH_ERR_INVALID_ARG, "keyBytes must not be null");
    return NULL;
  }
  jsize len = (*env)->GetArrayLength(env, key_bytes);
  if ((*env)->ExceptionCheck(env)) return NULL;
  jbyte *raw = len > 0 ? (*env)->GetByteArrayElements(env, key_bytes, NULL) : NULL;
  if (len > 0 && (raw == NULL || (*env)->ExceptionCheck(env))) {
    if (raw != NULL) (*env)->ReleaseByteArrayElements(env, key_bytes, raw, JNI_ABORT);
    return NULL;
  }
  char fp[64];
  int rc = shin_ssh_sha256_fingerprint((const unsigned char *)raw, (size_t)len, fp, sizeof(fp));
  if (raw != NULL) {
    (*env)->ReleaseByteArrayElements(env, key_bytes, raw, JNI_ABORT);
  }
  if (rc != SHIN_SSH_OK) {
    shin_throw_native_exception(env, rc, "SHA-256 fingerprint computation failed");
    return NULL;
  }
  return shin_cstr_to_safe_jstring(env, fp);
}

JNIEXPORT jlong JNICALL
Java_net_potafree_shinphony_native_ssh_ShinSshNative_nativeConnectAndHandshake(
    JNIEnv *env,
    jclass clazz,
    jstring jhost,
    jint port,
    jlong timeout_ms,
    jlong jump_session_ptr,
    jobject hostkey_callback) {
  (void)clazz;
  if (jhost == NULL || hostkey_callback == NULL) {
    shin_throw_native_exception(env, SHIN_SSH_ERR_INVALID_ARG, "host and hostKeyCallback are required");
    return 0;
  }
  const char *host = (*env)->GetStringUTFChars(env, jhost, NULL);
  if (host == NULL || (*env)->ExceptionCheck(env)) {
    if (host != NULL) (*env)->ReleaseStringUTFChars(env, jhost, host);
    return 0;
  }

  ShinJniHostKeyCtx hk_ctx;
  hk_ctx.env = env;
  hk_ctx.callback_obj = hostkey_callback;

  ShinSshError err;
  memset(&err, 0, sizeof(err));
  ShinSshSession *jump = (ShinSshSession *)(uintptr_t)jump_session_ptr;
  ShinSshSession *sess = shin_ssh_connect_and_handshake(
      host,
      (int)port,
      (int64_t)timeout_ms,
      jump,
      shin_jni_hostkey_verify,
      &hk_ctx,
      &err);

  (*env)->ReleaseStringUTFChars(env, jhost, host);

  if (sess == NULL) {
    if (!(*env)->ExceptionCheck(env)) {
      shin_throw_native_exception(env, err.code != 0 ? err.code : SHIN_SSH_ERR_IO, err.message);
    }
    return 0;
  }
  return (jlong)(uintptr_t)sess;
}

JNIEXPORT void JNICALL
Java_net_potafree_shinphony_native_ssh_ShinSshNative_nativeAuthPassword(
    JNIEnv *env,
    jclass clazz,
    jlong session_ptr,
    jstring jusername,
    jbyteArray jpassword_bytes,
    jlong timeout_ms) {
  (void)clazz;
  ShinSshSession *sess = (ShinSshSession *)(uintptr_t)session_ptr;
  if (sess == NULL || jusername == NULL || jpassword_bytes == NULL) {
    shin_throw_native_exception(env, SHIN_SSH_ERR_INVALID_ARG, "Invalid password auth parameters");
    return;
  }
  const char *username = (*env)->GetStringUTFChars(env, jusername, NULL);
  if (username == NULL || (*env)->ExceptionCheck(env)) {
    if (username != NULL) (*env)->ReleaseStringUTFChars(env, jusername, username);
    return;
  }
  size_t pw_len = 0;
  unsigned char *pw_buf = shin_copy_jbytearray_secret(env, jpassword_bytes, &pw_len);
  if (pw_buf == NULL) {
    (*env)->ReleaseStringUTFChars(env, jusername, username);
    if (!(*env)->ExceptionCheck(env)) {
      shin_throw_native_exception(env, SHIN_SSH_ERR_IO, "Failed copying password bytes");
    }
    return;
  }

  ShinSshError err;
  memset(&err, 0, sizeof(err));
  int rc = shin_ssh_auth_password(sess, username, pw_buf, pw_len, (int64_t)timeout_ms, &err);
  OPENSSL_cleanse(pw_buf, pw_len > 0 ? pw_len : 1U);
  free(pw_buf);
  (*env)->ReleaseStringUTFChars(env, jusername, username);

  if (rc != SHIN_SSH_OK && !(*env)->ExceptionCheck(env)) {
    shin_throw_native_exception(env, err.code != 0 ? err.code : rc, err.message);
  }
}

JNIEXPORT void JNICALL
Java_net_potafree_shinphony_native_ssh_ShinSshNative_nativeAuthPrivateKeyPem(
    JNIEnv *env,
    jclass clazz,
    jlong session_ptr,
    jstring jusername,
    jbyteArray jpem_bytes,
    jbyteArray jpassphrase_bytes,
    jlong timeout_ms) {
  (void)clazz;
  ShinSshSession *sess = (ShinSshSession *)(uintptr_t)session_ptr;
  if (sess == NULL || jusername == NULL || jpem_bytes == NULL) {
    shin_throw_native_exception(env, SHIN_SSH_ERR_INVALID_ARG, "Invalid private key auth parameters");
    return;
  }
  const char *username = (*env)->GetStringUTFChars(env, jusername, NULL);
  if (username == NULL || (*env)->ExceptionCheck(env)) {
    if (username != NULL) (*env)->ReleaseStringUTFChars(env, jusername, username);
    return;
  }
  size_t pem_len = 0;
  unsigned char *pem_buf = shin_copy_jbytearray_secret(env, jpem_bytes, &pem_len);
  if (pem_buf == NULL) {
    (*env)->ReleaseStringUTFChars(env, jusername, username);
    if (!(*env)->ExceptionCheck(env)) {
      shin_throw_native_exception(env, SHIN_SSH_ERR_IO, "Failed copying private key bytes");
    }
    return;
  }

  size_t pass_len = 0;
  unsigned char *pass_buf = NULL;
  if (jpassphrase_bytes != NULL) {
    pass_buf = shin_copy_jbytearray_secret(env, jpassphrase_bytes, &pass_len);
    if (pass_buf == NULL) {
      OPENSSL_cleanse(pem_buf, pem_len > 0 ? pem_len : 1U);
      free(pem_buf);
      (*env)->ReleaseStringUTFChars(env, jusername, username);
      if (!(*env)->ExceptionCheck(env)) {
        shin_throw_native_exception(env, SHIN_SSH_ERR_IO, "Failed copying passphrase bytes");
      }
      return;
    }
  }

  ShinSshError err;
  memset(&err, 0, sizeof(err));
  int rc = shin_ssh_auth_private_key_pem(
      sess,
      username,
      pem_buf,
      pem_len,
      pass_buf,
      pass_len,
      (int64_t)timeout_ms,
      &err);

  OPENSSL_cleanse(pem_buf, pem_len > 0 ? pem_len : 1U);
  free(pem_buf);
  if (pass_buf != NULL) {
    OPENSSL_cleanse(pass_buf, pass_len > 0 ? pass_len : 1U);
    free(pass_buf);
  }
  (*env)->ReleaseStringUTFChars(env, jusername, username);

  if (rc != SHIN_SSH_OK && !(*env)->ExceptionCheck(env)) {
    shin_throw_native_exception(env, err.code != 0 ? err.code : rc, err.message);
  }
}

JNIEXPORT void JNICALL
Java_net_potafree_shinphony_native_ssh_ShinSshNative_nativeAuthHardwareKey(
    JNIEnv *env,
    jclass clazz,
    jlong session_ptr,
    jstring jusername,
    jbyteArray jpubkey_blob,
    jlong timeout_ms,
    jobject signer_obj) {
  (void)clazz;
  ShinSshSession *sess = (ShinSshSession *)(uintptr_t)session_ptr;
  if (sess == NULL || jusername == NULL || jpubkey_blob == NULL || signer_obj == NULL) {
    shin_throw_native_exception(env, SHIN_SSH_ERR_INVALID_ARG, "Invalid hardware key auth parameters");
    return;
  }
  const char *username = (*env)->GetStringUTFChars(env, jusername, NULL);
  if (username == NULL || (*env)->ExceptionCheck(env)) {
    if (username != NULL) (*env)->ReleaseStringUTFChars(env, jusername, username);
    return;
  }
  jsize blob_len = (*env)->GetArrayLength(env, jpubkey_blob);
  if ((*env)->ExceptionCheck(env) || blob_len <= 0) {
    (*env)->ReleaseStringUTFChars(env, jusername, username);
    if (!(*env)->ExceptionCheck(env)) {
      shin_throw_native_exception(env, SHIN_SSH_ERR_INVALID_ARG, "Empty public key blob");
    }
    return;
  }
  jbyte *blob = (*env)->GetByteArrayElements(env, jpubkey_blob, NULL);
  if (blob == NULL || (*env)->ExceptionCheck(env)) {
    if (blob != NULL) (*env)->ReleaseByteArrayElements(env, jpubkey_blob, blob, JNI_ABORT);
    (*env)->ReleaseStringUTFChars(env, jusername, username);
    return;
  }

  ShinJniHardwareSignCtx sign_ctx;
  sign_ctx.env = env;
  sign_ctx.signer_obj = signer_obj;

  ShinSshError err;
  memset(&err, 0, sizeof(err));
  int rc = shin_ssh_auth_hardware_key(
      sess,
      username,
      (const unsigned char *)blob,
      (size_t)blob_len,
      (int64_t)timeout_ms,
      shin_jni_hardware_sign,
      &sign_ctx,
      &err);

  (*env)->ReleaseByteArrayElements(env, jpubkey_blob, blob, JNI_ABORT);
  (*env)->ReleaseStringUTFChars(env, jusername, username);

  if (rc != SHIN_SSH_OK && !(*env)->ExceptionCheck(env)) {
    shin_throw_native_exception(env, err.code != 0 ? err.code : rc, err.message);
  }
}

JNIEXPORT jboolean JNICALL
Java_net_potafree_shinphony_native_ssh_ShinSshNative_nativeSessionIsAlive(
    JNIEnv *env, jclass clazz, jlong session_ptr) {
  (void)env;
  (void)clazz;
  ShinSshSession *sess = (ShinSshSession *)(uintptr_t)session_ptr;
  return shin_ssh_session_is_alive(sess) ? JNI_TRUE : JNI_FALSE;
}

JNIEXPORT void JNICALL
Java_net_potafree_shinphony_native_ssh_ShinSshNative_nativeSessionSignalClose(
    JNIEnv *env, jclass clazz, jlong session_ptr) {
  (void)env;
  (void)clazz;
  ShinSshSession *sess = (ShinSshSession *)(uintptr_t)session_ptr;
  shin_ssh_session_signal_close(sess);
}

JNIEXPORT void JNICALL
Java_net_potafree_shinphony_native_ssh_ShinSshNative_nativeSessionClose(
    JNIEnv *env, jclass clazz, jlong session_ptr) {
  (void)env;
  (void)clazz;
  ShinSshSession *sess = (ShinSshSession *)(uintptr_t)session_ptr;
  shin_ssh_session_close(sess);
}

JNIEXPORT jobject JNICALL
Java_net_potafree_shinphony_native_ssh_ShinSshNative_nativeExec(
    JNIEnv *env,
    jclass clazz,
    jlong session_ptr,
    jstring jcommand,
    jbyteArray jstdin,
    jlong timeout_ms) {
  (void)clazz;
  ShinSshSession *sess = (ShinSshSession *)(uintptr_t)session_ptr;
  if (sess == NULL || jcommand == NULL) {
    shin_throw_native_exception(env, SHIN_SSH_ERR_INVALID_ARG, "Invalid exec parameters");
    return NULL;
  }
  const char *command = (*env)->GetStringUTFChars(env, jcommand, NULL);
  if (command == NULL || (*env)->ExceptionCheck(env)) {
    if (command != NULL) (*env)->ReleaseStringUTFChars(env, jcommand, command);
    return NULL;
  }
  jsize stdin_len = jstdin != NULL ? (*env)->GetArrayLength(env, jstdin) : 0;
  if ((*env)->ExceptionCheck(env)) {
    (*env)->ReleaseStringUTFChars(env, jcommand, command);
    return NULL;
  }
  jbyte *stdin_ptr = (jstdin != NULL && stdin_len > 0) ? (*env)->GetByteArrayElements(env, jstdin, NULL) : NULL;
  if (jstdin != NULL && stdin_len > 0 && (stdin_ptr == NULL || (*env)->ExceptionCheck(env))) {
    if (stdin_ptr != NULL) (*env)->ReleaseByteArrayElements(env, jstdin, stdin_ptr, JNI_ABORT);
    (*env)->ReleaseStringUTFChars(env, jcommand, command);
    return NULL;
  }

  int exit_code = -1;
  ShinByteBuf out_buf = {0};
  ShinByteBuf err_buf = {0};
  ShinSshError err;
  memset(&err, 0, sizeof(err));

  int rc = shin_ssh_exec(
      sess,
      command,
      (const unsigned char *)stdin_ptr,
      (size_t)stdin_len,
      (int64_t)timeout_ms,
      &exit_code,
      &out_buf,
      &err_buf,
      &err);

  if (stdin_ptr != NULL) (*env)->ReleaseByteArrayElements(env, jstdin, stdin_ptr, JNI_ABORT);
  (*env)->ReleaseStringUTFChars(env, jcommand, command);

  if (rc != SHIN_SSH_OK) {
    shin_bytebuf_free(&out_buf);
    shin_bytebuf_free(&err_buf);
    shin_throw_native_exception(env, err.code != 0 ? err.code : rc, err.message);
    return NULL;
  }

  jclass res_cls = (*env)->FindClass(env, "net/potafree/shinphony/core/connect/SshExecResult");
  if (res_cls == NULL || (*env)->ExceptionCheck(env)) {
    if (res_cls != NULL) (*env)->DeleteLocalRef(env, res_cls);
    shin_bytebuf_free(&out_buf);
    shin_bytebuf_free(&err_buf);
    return NULL;
  }
  jmethodID ctor = (*env)->GetMethodID(env, res_cls, "<init>", "(I[B[B)V");
  if (ctor == NULL || (*env)->ExceptionCheck(env)) {
    (*env)->DeleteLocalRef(env, res_cls);
    shin_bytebuf_free(&out_buf);
    shin_bytebuf_free(&err_buf);
    return NULL;
  }
  jbyteArray jout = shin_bytes_to_jbytearray(env, out_buf.data, out_buf.len);
  jbyteArray jerr = jout != NULL ? shin_bytes_to_jbytearray(env, err_buf.data, err_buf.len) : NULL;
  shin_bytebuf_free(&out_buf);
  shin_bytebuf_free(&err_buf);

  jobject result = NULL;
  if (jout != NULL && jerr != NULL && !(*env)->ExceptionCheck(env)) {
    result = (*env)->NewObject(env, res_cls, ctor, (jint)exit_code, jout, jerr);
  }
  if (jout != NULL) (*env)->DeleteLocalRef(env, jout);
  if (jerr != NULL) (*env)->DeleteLocalRef(env, jerr);
  (*env)->DeleteLocalRef(env, res_cls);
  return result;
}

JNIEXPORT jlong JNICALL
Java_net_potafree_shinphony_native_ssh_ShinSshNative_nativeOpenShell(
    JNIEnv *env,
    jclass clazz,
    jlong session_ptr,
    jint cols,
    jint rows,
    jstring jterm,
    jlong timeout_ms) {
  (void)clazz;
  ShinSshSession *sess = (ShinSshSession *)(uintptr_t)session_ptr;
  const char *term = NULL;
  if (jterm != NULL) {
    term = (*env)->GetStringUTFChars(env, jterm, NULL);
    if (term == NULL || (*env)->ExceptionCheck(env)) {
      if (term != NULL) (*env)->ReleaseStringUTFChars(env, jterm, term);
      return 0;
    }
  }
  ShinSshError err;
  memset(&err, 0, sizeof(err));
  ShinSshChannel *ch = shin_ssh_open_shell(sess, (int)cols, (int)rows, term, (int64_t)timeout_ms, &err);
  if (term != NULL) (*env)->ReleaseStringUTFChars(env, jterm, term);
  if (ch == NULL) {
    shin_throw_native_exception(env, err.code != 0 ? err.code : SHIN_SSH_ERR_CHANNEL_FAILED, err.message);
    return 0;
  }
  return (jlong)(uintptr_t)ch;
}

JNIEXPORT jlong JNICALL
Java_net_potafree_shinphony_native_ssh_ShinSshNative_nativeOpenDirectTcpIp(
    JNIEnv *env,
    jclass clazz,
    jlong session_ptr,
    jstring jhost,
    jint port,
    jlong timeout_ms) {
  (void)clazz;
  ShinSshSession *sess = (ShinSshSession *)(uintptr_t)session_ptr;
  if (jhost == NULL) {
    shin_throw_native_exception(env, SHIN_SSH_ERR_INVALID_ARG, "host must not be null");
    return 0;
  }
  const char *host = (*env)->GetStringUTFChars(env, jhost, NULL);
  if (host == NULL || (*env)->ExceptionCheck(env)) {
    if (host != NULL) (*env)->ReleaseStringUTFChars(env, jhost, host);
    return 0;
  }
  ShinSshError err;
  memset(&err, 0, sizeof(err));
  ShinSshChannel *ch = shin_ssh_open_direct_tcpip(sess, host, (int)port, (int64_t)timeout_ms, &err);
  (*env)->ReleaseStringUTFChars(env, jhost, host);
  if (ch == NULL) {
    shin_throw_native_exception(env, err.code != 0 ? err.code : SHIN_SSH_ERR_CHANNEL_FAILED, err.message);
    return 0;
  }
  return (jlong)(uintptr_t)ch;
}

JNIEXPORT jbyteArray JNICALL
Java_net_potafree_shinphony_native_ssh_ShinSshNative_nativeChannelRead(
    JNIEnv *env,
    jclass clazz,
    jlong channel_ptr,
    jint max_bytes,
    jlong timeout_ms) {
  (void)clazz;
  ShinSshChannel *ch = (ShinSshChannel *)(uintptr_t)channel_ptr;
  if (ch == NULL || max_bytes <= 0) {
    shin_throw_native_exception(env, SHIN_SSH_ERR_INVALID_ARG, "Invalid channel read arguments");
    return NULL;
  }
  size_t cap = (size_t)max_bytes;
  if (cap > 1024U * 1024U) cap = 1024U * 1024U;
  unsigned char *buf = (unsigned char *)malloc(cap);
  if (buf == NULL) {
    shin_throw_native_exception(env, SHIN_SSH_ERR_IO, "Out of memory allocating channel read buffer");
    return NULL;
  }
  size_t bytes_read = 0;
  ShinSshError err;
  memset(&err, 0, sizeof(err));
  int rc = shin_ssh_channel_read(ch, buf, cap, (int64_t)timeout_ms, &bytes_read, &err);
  if (rc != SHIN_SSH_OK) {
    free(buf);
    shin_throw_native_exception(env, err.code != 0 ? err.code : rc, err.message);
    return NULL;
  }
  jbyteArray arr = shin_bytes_to_jbytearray(env, buf, bytes_read);
  free(buf);
  return arr;
}

JNIEXPORT jint JNICALL
Java_net_potafree_shinphony_native_ssh_ShinSshNative_nativeChannelWrite(
    JNIEnv *env,
    jclass clazz,
    jlong channel_ptr,
    jbyteArray jdata,
    jlong timeout_ms) {
  (void)clazz;
  ShinSshChannel *ch = (ShinSshChannel *)(uintptr_t)channel_ptr;
  if (ch == NULL || jdata == NULL) {
    shin_throw_native_exception(env, SHIN_SSH_ERR_INVALID_ARG, "Invalid channel write arguments");
    return 0;
  }
  jsize len = (*env)->GetArrayLength(env, jdata);
  if ((*env)->ExceptionCheck(env) || len == 0) return 0;
  jbyte *ptr = (*env)->GetByteArrayElements(env, jdata, NULL);
  if (ptr == NULL || (*env)->ExceptionCheck(env)) {
    if (ptr != NULL) (*env)->ReleaseByteArrayElements(env, jdata, ptr, JNI_ABORT);
    return 0;
  }
  size_t written = 0;
  ShinSshError err;
  memset(&err, 0, sizeof(err));
  int rc = shin_ssh_channel_write(ch, (const unsigned char *)ptr, (size_t)len, (int64_t)timeout_ms, &written, &err);
  (*env)->ReleaseByteArrayElements(env, jdata, ptr, JNI_ABORT);
  if (rc != SHIN_SSH_OK) {
    shin_throw_native_exception(env, err.code != 0 ? err.code : rc, err.message);
    return 0;
  }
  return (jint)written;
}

JNIEXPORT void JNICALL
Java_net_potafree_shinphony_native_ssh_ShinSshNative_nativeChannelResize(
    JNIEnv *env,
    jclass clazz,
    jlong channel_ptr,
    jint cols,
    jint rows,
    jlong timeout_ms) {
  (void)clazz;
  ShinSshChannel *ch = (ShinSshChannel *)(uintptr_t)channel_ptr;
  ShinSshError err;
  memset(&err, 0, sizeof(err));
  int rc = shin_ssh_channel_resize(ch, (int)cols, (int)rows, (int64_t)timeout_ms, &err);
  if (rc != SHIN_SSH_OK) {
    shin_throw_native_exception(env, err.code != 0 ? err.code : rc, err.message);
  }
}

JNIEXPORT void JNICALL
Java_net_potafree_shinphony_native_ssh_ShinSshNative_nativeChannelSendEof(
    JNIEnv *env, jclass clazz, jlong channel_ptr, jlong timeout_ms) {
  (void)clazz;
  ShinSshChannel *ch = (ShinSshChannel *)(uintptr_t)channel_ptr;
  ShinSshError err;
  memset(&err, 0, sizeof(err));
  int rc = shin_ssh_channel_send_eof(ch, (int64_t)timeout_ms, &err);
  if (rc != SHIN_SSH_OK) {
    shin_throw_native_exception(env, err.code != 0 ? err.code : rc, err.message);
  }
}

JNIEXPORT jboolean JNICALL
Java_net_potafree_shinphony_native_ssh_ShinSshNative_nativeChannelIsEof(
    JNIEnv *env, jclass clazz, jlong channel_ptr) {
  (void)env;
  (void)clazz;
  ShinSshChannel *ch = (ShinSshChannel *)(uintptr_t)channel_ptr;
  return shin_ssh_channel_is_eof(ch) ? JNI_TRUE : JNI_FALSE;
}

JNIEXPORT void JNICALL
Java_net_potafree_shinphony_native_ssh_ShinSshNative_nativeChannelSignalClose(
    JNIEnv *env, jclass clazz, jlong channel_ptr) {
  (void)env;
  (void)clazz;
  ShinSshChannel *ch = (ShinSshChannel *)(uintptr_t)channel_ptr;
  shin_ssh_channel_signal_close(ch);
}

JNIEXPORT void JNICALL
Java_net_potafree_shinphony_native_ssh_ShinSshNative_nativeChannelClose(
    JNIEnv *env, jclass clazz, jlong channel_ptr) {
  (void)env;
  (void)clazz;
  ShinSshChannel *ch = (ShinSshChannel *)(uintptr_t)channel_ptr;
  shin_ssh_channel_close(ch);
}

JNIEXPORT jlong JNICALL
Java_net_potafree_shinphony_native_ssh_ShinSshNative_nativeSftpOpen(
    JNIEnv *env, jclass clazz, jlong session_ptr, jlong timeout_ms) {
  (void)clazz;
  ShinSshSession *sess = (ShinSshSession *)(uintptr_t)session_ptr;
  ShinSshError err;
  memset(&err, 0, sizeof(err));
  ShinSshSftp *sftp = shin_ssh_sftp_open(sess, (int64_t)timeout_ms, &err);
  if (sftp == NULL) {
    shin_throw_native_exception(env, err.code != 0 ? err.code : SHIN_SSH_ERR_CHANNEL_FAILED, err.message);
    return 0;
  }
  return (jlong)(uintptr_t)sftp;
}

JNIEXPORT void JNICALL
Java_net_potafree_shinphony_native_ssh_ShinSshNative_nativeSftpClose(
    JNIEnv *env, jclass clazz, jlong sftp_ptr) {
  (void)env;
  (void)clazz;
  ShinSshSftp *sftp = (ShinSshSftp *)(uintptr_t)sftp_ptr;
  shin_ssh_sftp_close(sftp);
}

JNIEXPORT jobject JNICALL
Java_net_potafree_shinphony_native_ssh_ShinSshNative_nativeSftpStat(
    JNIEnv *env, jclass clazz, jlong sftp_ptr, jstring jpath, jlong timeout_ms) {
  (void)clazz;
  ShinSshSftp *sftp = (ShinSshSftp *)(uintptr_t)sftp_ptr;
  if (sftp == NULL || jpath == NULL) {
    shin_throw_native_exception(env, SHIN_SSH_ERR_INVALID_ARG, "Invalid sftp stat arguments");
    return NULL;
  }
  const char *path = (*env)->GetStringUTFChars(env, jpath, NULL);
  if (path == NULL || (*env)->ExceptionCheck(env)) {
    if (path != NULL) (*env)->ReleaseStringUTFChars(env, jpath, path);
    return NULL;
  }
  ShinSftpEntryC entry;
  ShinSshError err;
  memset(&err, 0, sizeof(err));
  int rc = shin_ssh_sftp_stat(sftp, path, (int64_t)timeout_ms, &entry, &err);
  (*env)->ReleaseStringUTFChars(env, jpath, path);
  if (rc != SHIN_SSH_OK) {
    free(entry.name);
    shin_throw_native_exception(env, err.code != 0 ? err.code : rc, err.message);
    return NULL;
  }
  jobject obj = shin_sftp_entry_to_java(env, &entry);
  free(entry.name);
  return obj;
}

JNIEXPORT jobjectArray JNICALL
Java_net_potafree_shinphony_native_ssh_ShinSshNative_nativeSftpListDir(
    JNIEnv *env, jclass clazz, jlong sftp_ptr, jstring jpath, jlong timeout_ms) {
  (void)clazz;
  ShinSshSftp *sftp = (ShinSshSftp *)(uintptr_t)sftp_ptr;
  if (sftp == NULL || jpath == NULL) {
    shin_throw_native_exception(env, SHIN_SSH_ERR_INVALID_ARG, "Invalid sftp listDir arguments");
    return NULL;
  }
  const char *path = (*env)->GetStringUTFChars(env, jpath, NULL);
  if (path == NULL || (*env)->ExceptionCheck(env)) {
    if (path != NULL) (*env)->ReleaseStringUTFChars(env, jpath, path);
    return NULL;
  }
  ShinSftpEntryListC list;
  ShinSshError err;
  memset(&err, 0, sizeof(err));
  int rc = shin_ssh_sftp_list_dir(sftp, path, (int64_t)timeout_ms, &list, &err);
  (*env)->ReleaseStringUTFChars(env, jpath, path);
  if (rc != SHIN_SSH_OK) {
    shin_sftp_list_free(&list);
    shin_throw_native_exception(env, err.code != 0 ? err.code : rc, err.message);
    return NULL;
  }

  jclass entry_cls = (*env)->FindClass(env, "net/potafree/shinphony/core/connect/SshSftpEntry");
  if (entry_cls == NULL || (*env)->ExceptionCheck(env)) {
    if (entry_cls != NULL) (*env)->DeleteLocalRef(env, entry_cls);
    shin_sftp_list_free(&list);
    return NULL;
  }
  jobjectArray arr = (*env)->NewObjectArray(env, (jsize)list.count, entry_cls, NULL);
  if (arr != NULL && !(*env)->ExceptionCheck(env)) {
    for (size_t i = 0; i < list.count; ++i) {
      jobject elem = shin_sftp_entry_to_java(env, &list.items[i]);
      if (elem == NULL || (*env)->ExceptionCheck(env)) {
        if (elem != NULL) (*env)->DeleteLocalRef(env, elem);
        (*env)->DeleteLocalRef(env, arr);
        arr = NULL;
        break;
      }
      (*env)->SetObjectArrayElement(env, arr, (jsize)i, elem);
      (*env)->DeleteLocalRef(env, elem);
      if ((*env)->ExceptionCheck(env)) {
        (*env)->DeleteLocalRef(env, arr);
        arr = NULL;
        break;
      }
    }
  } else if (arr != NULL) {
    (*env)->DeleteLocalRef(env, arr);
    arr = NULL;
  }
  (*env)->DeleteLocalRef(env, entry_cls);
  shin_sftp_list_free(&list);
  return arr;
}

JNIEXPORT jbyteArray JNICALL
Java_net_potafree_shinphony_native_ssh_ShinSshNative_nativeSftpReadFile(
    JNIEnv *env, jclass clazz, jlong sftp_ptr, jstring jpath, jlong timeout_ms) {
  (void)clazz;
  ShinSshSftp *sftp = (ShinSshSftp *)(uintptr_t)sftp_ptr;
  if (sftp == NULL || jpath == NULL) {
    shin_throw_native_exception(env, SHIN_SSH_ERR_INVALID_ARG, "Invalid sftp readFile arguments");
    return NULL;
  }
  const char *path = (*env)->GetStringUTFChars(env, jpath, NULL);
  if (path == NULL || (*env)->ExceptionCheck(env)) {
    if (path != NULL) (*env)->ReleaseStringUTFChars(env, jpath, path);
    return NULL;
  }
  ShinByteBuf data = {0};
  ShinSshError err;
  memset(&err, 0, sizeof(err));
  int rc = shin_ssh_sftp_read_file(sftp, path, (int64_t)timeout_ms, &data, &err);
  (*env)->ReleaseStringUTFChars(env, jpath, path);
  if (rc != SHIN_SSH_OK) {
    shin_bytebuf_free(&data);
    shin_throw_native_exception(env, err.code != 0 ? err.code : rc, err.message);
    return NULL;
  }
  jbyteArray arr = shin_bytes_to_jbytearray(env, data.data, data.len);
  shin_bytebuf_free(&data);
  return arr;
}

JNIEXPORT void JNICALL
Java_net_potafree_shinphony_native_ssh_ShinSshNative_nativeSftpWriteFile(
    JNIEnv *env,
    jclass clazz,
    jlong sftp_ptr,
    jstring jpath,
    jbyteArray jdata,
    jint mode,
    jlong timeout_ms) {
  (void)clazz;
  ShinSshSftp *sftp = (ShinSshSftp *)(uintptr_t)sftp_ptr;
  if (sftp == NULL || jpath == NULL || jdata == NULL) {
    shin_throw_native_exception(env, SHIN_SSH_ERR_INVALID_ARG, "Invalid sftp writeFile arguments");
    return;
  }
  const char *path = (*env)->GetStringUTFChars(env, jpath, NULL);
  if (path == NULL || (*env)->ExceptionCheck(env)) {
    if (path != NULL) (*env)->ReleaseStringUTFChars(env, jpath, path);
    return;
  }
  jsize len = (*env)->GetArrayLength(env, jdata);
  if ((*env)->ExceptionCheck(env)) {
    (*env)->ReleaseStringUTFChars(env, jpath, path);
    return;
  }
  jbyte *ptr = len > 0 ? (*env)->GetByteArrayElements(env, jdata, NULL) : NULL;
  if (len > 0 && (ptr == NULL || (*env)->ExceptionCheck(env))) {
    if (ptr != NULL) (*env)->ReleaseByteArrayElements(env, jdata, ptr, JNI_ABORT);
    (*env)->ReleaseStringUTFChars(env, jpath, path);
    return;
  }
  ShinSshError err;
  memset(&err, 0, sizeof(err));
  int rc = shin_ssh_sftp_write_file(sftp, path, (const unsigned char *)ptr, (size_t)len, (int)mode, (int64_t)timeout_ms, &err);
  if (ptr != NULL) (*env)->ReleaseByteArrayElements(env, jdata, ptr, JNI_ABORT);
  (*env)->ReleaseStringUTFChars(env, jpath, path);
  if (rc != SHIN_SSH_OK) {
    shin_throw_native_exception(env, err.code != 0 ? err.code : rc, err.message);
  }
}

JNIEXPORT void JNICALL
Java_net_potafree_shinphony_native_ssh_ShinSshNative_nativeSftpMkdir(
    JNIEnv *env, jclass clazz, jlong sftp_ptr, jstring jpath, jint mode, jlong timeout_ms) {
  (void)clazz;
  ShinSshSftp *sftp = (ShinSshSftp *)(uintptr_t)sftp_ptr;
  if (sftp == NULL || jpath == NULL) {
    shin_throw_native_exception(env, SHIN_SSH_ERR_INVALID_ARG, "Invalid sftp mkdir arguments");
    return;
  }
  const char *path = (*env)->GetStringUTFChars(env, jpath, NULL);
  if (path == NULL || (*env)->ExceptionCheck(env)) {
    if (path != NULL) (*env)->ReleaseStringUTFChars(env, jpath, path);
    return;
  }
  ShinSshError err;
  memset(&err, 0, sizeof(err));
  int rc = shin_ssh_sftp_mkdir(sftp, path, (int)mode, (int64_t)timeout_ms, &err);
  (*env)->ReleaseStringUTFChars(env, jpath, path);
  if (rc != SHIN_SSH_OK) {
    shin_throw_native_exception(env, err.code != 0 ? err.code : rc, err.message);
  }
}

JNIEXPORT void JNICALL
Java_net_potafree_shinphony_native_ssh_ShinSshNative_nativeSftpRemove(
    JNIEnv *env, jclass clazz, jlong sftp_ptr, jstring jpath, jlong timeout_ms) {
  (void)clazz;
  ShinSshSftp *sftp = (ShinSshSftp *)(uintptr_t)sftp_ptr;
  if (sftp == NULL || jpath == NULL) {
    shin_throw_native_exception(env, SHIN_SSH_ERR_INVALID_ARG, "Invalid sftp remove arguments");
    return;
  }
  const char *path = (*env)->GetStringUTFChars(env, jpath, NULL);
  if (path == NULL || (*env)->ExceptionCheck(env)) {
    if (path != NULL) (*env)->ReleaseStringUTFChars(env, jpath, path);
    return;
  }
  ShinSshError err;
  memset(&err, 0, sizeof(err));
  int rc = shin_ssh_sftp_remove(sftp, path, (int64_t)timeout_ms, &err);
  (*env)->ReleaseStringUTFChars(env, jpath, path);
  if (rc != SHIN_SSH_OK) {
    shin_throw_native_exception(env, err.code != 0 ? err.code : rc, err.message);
  }
}

JNIEXPORT void JNICALL
Java_net_potafree_shinphony_native_ssh_ShinSshNative_nativeSftpRename(
    JNIEnv *env,
    jclass clazz,
    jlong sftp_ptr,
    jstring jold_path,
    jstring jnew_path,
    jlong timeout_ms) {
  (void)clazz;
  ShinSshSftp *sftp = (ShinSshSftp *)(uintptr_t)sftp_ptr;
  if (sftp == NULL || jold_path == NULL || jnew_path == NULL) {
    shin_throw_native_exception(env, SHIN_SSH_ERR_INVALID_ARG, "Invalid sftp rename arguments");
    return;
  }
  const char *old_path = (*env)->GetStringUTFChars(env, jold_path, NULL);
  if (old_path == NULL || (*env)->ExceptionCheck(env)) {
    if (old_path != NULL) (*env)->ReleaseStringUTFChars(env, jold_path, old_path);
    return;
  }
  const char *new_path = (*env)->GetStringUTFChars(env, jnew_path, NULL);
  if (new_path == NULL || (*env)->ExceptionCheck(env)) {
    (*env)->ReleaseStringUTFChars(env, jold_path, old_path);
    if (new_path != NULL) (*env)->ReleaseStringUTFChars(env, jnew_path, new_path);
    return;
  }
  ShinSshError err;
  memset(&err, 0, sizeof(err));
  int rc = shin_ssh_sftp_rename(sftp, old_path, new_path, (int64_t)timeout_ms, &err);
  (*env)->ReleaseStringUTFChars(env, jnew_path, new_path);
  (*env)->ReleaseStringUTFChars(env, jold_path, old_path);
  if (rc != SHIN_SSH_OK) {
    shin_throw_native_exception(env, err.code != 0 ? err.code : rc, err.message);
  }
}

JNIEXPORT jlong JNICALL
Java_net_potafree_shinphony_native_ssh_ShinSshNative_nativeSftpFileOpen(
    JNIEnv *env,
    jclass clazz,
    jlong sftp_ptr,
    jstring jpath,
    jint open_mode,
    jint permissions,
    jlong timeout_ms) {
  (void)clazz;
  ShinSshSftp *sftp = (ShinSshSftp *)(uintptr_t)sftp_ptr;
  if (sftp == NULL || jpath == NULL) {
    shin_throw_native_exception(env, SHIN_SSH_ERR_INVALID_ARG, "Invalid sftpFileOpen arguments");
    return 0;
  }
  const char *path = (*env)->GetStringUTFChars(env, jpath, NULL);
  if (path == NULL || (*env)->ExceptionCheck(env)) {
    if (path != NULL) (*env)->ReleaseStringUTFChars(env, jpath, path);
    return 0;
  }
  ShinSshError err;
  memset(&err, 0, sizeof(err));
  ShinSshSftpFile *fh = shin_ssh_sftp_open_file(
      sftp, path, (int)open_mode, (int)permissions, (int64_t)timeout_ms, &err);
  (*env)->ReleaseStringUTFChars(env, jpath, path);
  if (fh == NULL) {
    shin_throw_native_exception(env, err.code != 0 ? err.code : SHIN_SSH_ERR_CHANNEL_FAILED, err.message);
    return 0;
  }
  return (jlong)(uintptr_t)fh;
}

JNIEXPORT jbyteArray JNICALL
Java_net_potafree_shinphony_native_ssh_ShinSshNative_nativeSftpFileReadChunk(
    JNIEnv *env,
    jclass clazz,
    jlong file_ptr,
    jint max_bytes,
    jlong timeout_ms) {
  (void)clazz;
  ShinSshSftpFile *fh = (ShinSshSftpFile *)(uintptr_t)file_ptr;
  if (fh == NULL || max_bytes <= 0) {
    shin_throw_native_exception(env, SHIN_SSH_ERR_INVALID_ARG, "Invalid sftpFileReadChunk arguments");
    return NULL;
  }
  size_t cap = (size_t)max_bytes;
  if (cap > 256U * 1024U) cap = 256U * 1024U;
  unsigned char *buf = (unsigned char *)malloc(cap);
  if (buf == NULL) {
    shin_throw_native_exception(env, SHIN_SSH_ERR_IO, "Out of memory allocating SFTP chunk buffer");
    return NULL;
  }
  size_t bytes_read = 0;
  ShinSshError err;
  memset(&err, 0, sizeof(err));
  int rc = shin_ssh_sftp_file_read_chunk(fh, buf, cap, (int64_t)timeout_ms, &bytes_read, &err);
  if (rc != SHIN_SSH_OK) {
    free(buf);
    shin_throw_native_exception(env, err.code != 0 ? err.code : rc, err.message);
    return NULL;
  }
  jbyteArray arr = shin_bytes_to_jbytearray(env, buf, bytes_read);
  free(buf);
  return arr;
}

JNIEXPORT void JNICALL
Java_net_potafree_shinphony_native_ssh_ShinSshNative_nativeSftpFileWriteChunk(
    JNIEnv *env,
    jclass clazz,
    jlong file_ptr,
    jbyteArray jdata,
    jint offset,
    jint length,
    jlong timeout_ms) {
  (void)clazz;
  ShinSshSftpFile *fh = (ShinSshSftpFile *)(uintptr_t)file_ptr;
  if (fh == NULL || jdata == NULL || offset < 0 || length < 0) {
    shin_throw_native_exception(env, SHIN_SSH_ERR_INVALID_ARG, "Invalid sftpFileWriteChunk arguments");
    return;
  }
  if (length == 0) return;
  jsize arr_len = (*env)->GetArrayLength(env, jdata);
  if ((*env)->ExceptionCheck(env)) return;
  if (offset > arr_len || length > arr_len - offset) {
    shin_throw_native_exception(env, SHIN_SSH_ERR_INVALID_ARG, "sftpFileWriteChunk slice out of bounds");
    return;
  }
  unsigned char *buf = (unsigned char *)malloc((size_t)length);
  if (buf == NULL) {
    shin_throw_native_exception(env, SHIN_SSH_ERR_IO, "Out of memory copying SFTP write chunk");
    return;
  }
  (*env)->GetByteArrayRegion(env, jdata, offset, length, (jbyte *)buf);
  if ((*env)->ExceptionCheck(env)) {
    free(buf);
    return;
  }
  ShinSshError err;
  memset(&err, 0, sizeof(err));
  int rc = shin_ssh_sftp_file_write_chunk(fh, buf, (size_t)length, (int64_t)timeout_ms, &err);
  free(buf);
  if (rc != SHIN_SSH_OK) {
    shin_throw_native_exception(env, err.code != 0 ? err.code : rc, err.message);
  }
}

JNIEXPORT void JNICALL
Java_net_potafree_shinphony_native_ssh_ShinSshNative_nativeSftpFileSignalClose(
    JNIEnv *env, jclass clazz, jlong file_ptr) {
  (void)env;
  (void)clazz;
  ShinSshSftpFile *fh = (ShinSshSftpFile *)(uintptr_t)file_ptr;
  shin_ssh_sftp_file_signal_close(fh);
}

JNIEXPORT void JNICALL
Java_net_potafree_shinphony_native_ssh_ShinSshNative_nativeSftpFileClose(
    JNIEnv *env, jclass clazz, jlong file_ptr) {
  (void)env;
  (void)clazz;
  ShinSshSftpFile *fh = (ShinSshSftpFile *)(uintptr_t)file_ptr;
  shin_ssh_sftp_file_close(fh);
}
