#include "shin_ghostty_session.h"

#include <ghostty/vt.h>
#include <jni.h>
#include <limits.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static ShinGhosttySession *session_from_handle(jlong handle) {
  if (handle == 0) {
    return NULL;
  }
  ShinGhosttySession *s = (ShinGhosttySession *)(intptr_t)handle;
  return shin_ghostty_session_is_valid(s) ? s : NULL;
}

static GhosttyColorRgb argb_to_ghostty_rgb(uint32_t argb) {
  GhosttyColorRgb rgb;
  rgb.r = (uint8_t)((argb >> 16) & 0xFFu);
  rgb.g = (uint8_t)((argb >> 8) & 0xFFu);
  rgb.b = (uint8_t)(argb & 0xFFu);
  return rgb;
}

/*
 * Invoked synchronously INSIDE ghostty_terminal_vt_write() while `s->mutex`
 * is ALREADY held by `nativeWrite`.
 *
 * INVARIANT: Never lock `s->mutex` here — `pthread_mutex_t` is non-recursive
 * and double-locking would deadlock immediately.
 */
static void shin_on_write_pty(
    GhosttyTerminal terminal,
    void *userdata,
    const uint8_t *data,
    size_t len) {
  (void)terminal;
  ShinGhosttySession *s = (ShinGhosttySession *)userdata;
  if (!shin_ghostty_session_is_valid(s) ||
      __atomic_load_n(&s->closed, __ATOMIC_ACQUIRE) != 0 ||
      data == NULL ||
      len == 0u) {
    return;
  }
  if (s->pty_out_len >= SHIN_GHOSTTY_PTY_OUT_MAX_BYTES) {
    return;
  }
  size_t avail = SHIN_GHOSTTY_PTY_OUT_MAX_BYTES - s->pty_out_len;
  /* Drop overflow cleanly without emitting a truncated escape sequence or unbounded heap growth. */
  if (len > avail) {
    return;
  }
  size_t needed = s->pty_out_len + len;
  if (needed > s->pty_out_cap) {
    size_t new_cap = (s->pty_out_cap == 0u) ? 256u : s->pty_out_cap;
    while (new_cap < needed && new_cap < SHIN_GHOSTTY_PTY_OUT_MAX_BYTES) {
      if (new_cap > SHIN_GHOSTTY_PTY_OUT_MAX_BYTES / 2u) {
        new_cap = SHIN_GHOSTTY_PTY_OUT_MAX_BYTES;
      } else {
        new_cap *= 2u;
      }
    }
    if (new_cap < needed) {
      new_cap = SHIN_GHOSTTY_PTY_OUT_MAX_BYTES;
    }
    uint8_t *grown = (uint8_t *)realloc(s->pty_out, new_cap);
    if (grown == NULL) {
      return;
    }
    s->pty_out = grown;
    s->pty_out_cap = new_cap;
  }
  memcpy(s->pty_out + s->pty_out_len, data, len);
  s->pty_out_len += len;
}

/*
 * Invoked synchronously INSIDE ghostty_terminal_vt_write() while `s->mutex`
 * is ALREADY held. Never re-acquire `s->mutex` here.
 */
static bool shin_on_size(
    GhosttyTerminal terminal,
    void *userdata,
    GhosttySizeReportSize *out_size) {
  (void)terminal;
  const ShinGhosttySession *s = (const ShinGhosttySession *)userdata;
  if (!shin_ghostty_session_is_valid(s) ||
      __atomic_load_n(&s->closed, __ATOMIC_ACQUIRE) != 0 ||
      out_size == NULL) {
    return false;
  }
  out_size->rows = s->rows;
  out_size->columns = s->cols;
  out_size->cell_width = s->cell_width;
  out_size->cell_height = s->cell_height;
  return true;
}

/*
 * Invoked synchronously INSIDE ghostty_terminal_vt_write() while `s->mutex`
 * is ALREADY held. Never re-acquire `s->mutex` here.
 *
 * Reports VT220 with ANSI color (DA1: CSI ? 62 ; 22 c, DA2: CSI > 1 ; 0 ; 0 c),
 * matching iOS Terminal.swift and libghostty defaults.
 */
static bool shin_on_device_attributes(
    GhosttyTerminal terminal,
    void *userdata,
    GhosttyDeviceAttributes *out_attrs) {
  (void)terminal;
  const ShinGhosttySession *s = (const ShinGhosttySession *)userdata;
  if (!shin_ghostty_session_is_valid(s) ||
      __atomic_load_n(&s->closed, __ATOMIC_ACQUIRE) != 0 ||
      out_attrs == NULL) {
    return false;
  }
  out_attrs->primary.conformance_level = GHOSTTY_DA_CONFORMANCE_VT220;
  out_attrs->primary.features[0] = GHOSTTY_DA_FEATURE_ANSI_COLOR;
  out_attrs->primary.num_features = 1u;
  out_attrs->secondary.device_type = GHOSTTY_DA_DEVICE_TYPE_VT220;
  out_attrs->secondary.firmware_version = 0u;
  out_attrs->secondary.rom_cartridge = 0u;
  out_attrs->tertiary.unit_id = 0u;
  return true;
}

static bool query_terminal_mode(GhosttyTerminal terminal, GhosttyMode mode) {
  GhosttyTerminalModeConfig cfg;
  cfg.mode = mode;
  cfg.value = false;
  if (ghostty_terminal_get(terminal, GHOSTTY_TERMINAL_DATA_MODE, &cfg) != GHOSTTY_SUCCESS) {
    return false;
  }
  return cfg.value;
}

static jbyteArray bytes_to_jbytearray(JNIEnv *env, const uint8_t *data, size_t len) {
  if (len > (size_t)INT32_MAX) {
    return NULL;
  }
  jbyteArray out = (*env)->NewByteArray(env, (jsize)len);
  if (out == NULL || (*env)->ExceptionCheck(env)) {
    return NULL;
  }
  if (len > 0 && data != NULL) {
    (*env)->SetByteArrayRegion(env, out, 0, (jsize)len, (const jbyte *)data);
    if ((*env)->ExceptionCheck(env)) {
      return NULL;
    }
  }
  return out;
}

static jbyteArray format_viewport_range(
    JNIEnv *env,
    ShinGhosttySession *s,
    int32_t start_row,
    int32_t start_col,
    int32_t end_row,
    int32_t end_col,
    bool unwrap) {
  uint8_t *formatted = NULL;
  size_t formatted_len = 0;

  pthread_mutex_lock(&s->mutex);

  uint16_t cols = 0;
  uint16_t rows = 0;
  if (ghostty_terminal_get(s->terminal, GHOSTTY_TERMINAL_DATA_COLS, &cols) == GHOSTTY_SUCCESS &&
      ghostty_terminal_get(s->terminal, GHOSTTY_TERMINAL_DATA_ROWS, &rows) == GHOSTTY_SUCCESS &&
      cols > 0 && rows > 0) {
    if (start_row < 0) start_row = 0;
    if (end_row < 0) end_row = 0;
    if (start_col < 0) start_col = 0;
    if (end_col < 0) end_col = 0;
    if (start_row >= (int32_t)rows) start_row = (int32_t)rows - 1;
    if (end_row >= (int32_t)rows) end_row = (int32_t)rows - 1;
    if (start_col >= (int32_t)cols) start_col = (int32_t)cols - 1;
    if (end_col >= (int32_t)cols) end_col = (int32_t)cols - 1;

    GhosttyPoint p_start;
    memset(&p_start, 0, sizeof(p_start));
    p_start.tag = GHOSTTY_POINT_TAG_VIEWPORT;
    p_start.value.coordinate.x = (uint16_t)start_col;
    p_start.value.coordinate.y = (uint32_t)start_row;

    GhosttyPoint p_end;
    memset(&p_end, 0, sizeof(p_end));
    p_end.tag = GHOSTTY_POINT_TAG_VIEWPORT;
    p_end.value.coordinate.x = (uint16_t)end_col;
    p_end.value.coordinate.y = (uint32_t)end_row;

    GhosttySelection sel;
    memset(&sel, 0, sizeof(sel));
    sel.rectangle = false;

    if (ghostty_terminal_grid_ref(s->terminal, p_start, &sel.start) == GHOSTTY_SUCCESS &&
        ghostty_terminal_grid_ref(s->terminal, p_end, &sel.end) == GHOSTTY_SUCCESS) {
      GhosttyFormatter fmt = NULL;
      if (ghostty_formatter_terminal_new(NULL, &fmt, s->terminal) == GHOSTTY_SUCCESS) {
        bool trim = true;
        GhosttyFormatterFormat emit = GHOSTTY_FORMATTER_FORMAT_PLAIN;
        ghostty_formatter_set(fmt, GHOSTTY_FORMATTER_OPT_EMIT, &emit);
        ghostty_formatter_set(fmt, GHOSTTY_FORMATTER_OPT_UNWRAP, &unwrap);
        ghostty_formatter_set(fmt, GHOSTTY_FORMATTER_OPT_TRIM, &trim);
        ghostty_formatter_set(fmt, GHOSTTY_FORMATTER_OPT_SELECTION, &sel);
        if (ghostty_formatter_format_alloc(fmt, NULL, &formatted, &formatted_len) != GHOSTTY_SUCCESS) {
          formatted = NULL;
          formatted_len = 0;
        }
        ghostty_formatter_free(fmt);
      }
    }
  }

  pthread_mutex_unlock(&s->mutex);

  jbyteArray result = bytes_to_jbytearray(env, formatted, formatted_len);
  if (formatted != NULL) {
    ghostty_free(NULL, formatted, formatted_len);
  }
  return result;
}

JNIEXPORT jbyteArray JNICALL
Java_net_potafree_shinphony_native_ghostty_GhosttyVtNative_nativeSmokeFeed(
    JNIEnv *env, jclass clazz, jbyteArray input, jint cols, jint rows) {
  (void)clazz;
  if (cols <= 0 || rows <= 0 || cols > UINT16_MAX || rows > UINT16_MAX) {
    return NULL;
  }

  GhosttyTerminal terminal = NULL;
  GhosttyFormatter formatter = NULL;
  uint8_t *formatted = NULL;
  size_t formatted_len = 0;
  jbyteArray result = NULL;

  if (ghostty_terminal_new(NULL, &terminal, (uint16_t)cols, (uint16_t)rows) != GHOSTTY_SUCCESS) {
    goto cleanup;
  }
  {
    GhosttyTerminalModeConfig grapheme_cfg = {
        .mode = GHOSTTY_MODE_GRAPHEME_CLUSTER,
        .value = true,
    };
    (void)ghostty_terminal_set(terminal, GHOSTTY_TERMINAL_OPT_MODE_DEFAULT, &grapheme_cfg);
  }

  if (input != NULL) {
    jsize input_len = (*env)->GetArrayLength(env, input);
    if (input_len > 0) {
      jbyte *bytes = (*env)->GetByteArrayElements(env, input, NULL);
      if (bytes == NULL) {
        goto cleanup;
      }
      ghostty_terminal_vt_write(terminal, (const uint8_t *)bytes, (size_t)input_len);
      (*env)->ReleaseByteArrayElements(env, input, bytes, JNI_ABORT);
    }
  }

  uint16_t out_cols = 0;
  uint16_t out_rows = 0;
  uint16_t cursor_x = 0;
  uint16_t cursor_y = 0;
  if (ghostty_terminal_get(terminal, GHOSTTY_TERMINAL_DATA_COLS, &out_cols) != GHOSTTY_SUCCESS ||
      ghostty_terminal_get(terminal, GHOSTTY_TERMINAL_DATA_ROWS, &out_rows) != GHOSTTY_SUCCESS ||
      ghostty_terminal_get(terminal, GHOSTTY_TERMINAL_DATA_CURSOR_X, &cursor_x) != GHOSTTY_SUCCESS ||
      ghostty_terminal_get(terminal, GHOSTTY_TERMINAL_DATA_CURSOR_Y, &cursor_y) != GHOSTTY_SUCCESS) {
    goto cleanup;
  }

  if (ghostty_formatter_terminal_new(NULL, &formatter, terminal) != GHOSTTY_SUCCESS) {
    goto cleanup;
  }
  if (ghostty_formatter_format_alloc(formatter, NULL, &formatted, &formatted_len) != GHOSTTY_SUCCESS) {
    goto cleanup;
  }

  char header[64];
  int header_len = snprintf(
      header,
      sizeof(header),
      "%u:%u:%u:%u\n",
      (unsigned)out_cols,
      (unsigned)out_rows,
      (unsigned)cursor_x,
      (unsigned)cursor_y);
  if (header_len <= 0 || (size_t)header_len >= sizeof(header)) {
    goto cleanup;
  }
  if (formatted_len > (size_t)INT32_MAX - (size_t)header_len) {
    goto cleanup;
  }

  jsize total_len = (jsize)((size_t)header_len + formatted_len);
  result = (*env)->NewByteArray(env, total_len);
  if (result != NULL && !(*env)->ExceptionCheck(env)) {
    (*env)->SetByteArrayRegion(env, result, 0, (jsize)header_len, (const jbyte *)header);
    if (!(*env)->ExceptionCheck(env) && formatted_len > 0 && formatted != NULL) {
      (*env)->SetByteArrayRegion(
          env, result, (jsize)header_len, (jsize)formatted_len, (const jbyte *)formatted);
    }
  }

cleanup:
  if (formatted != NULL) {
    ghostty_free(NULL, formatted, formatted_len);
  }
  if (formatter != NULL) {
    ghostty_formatter_free(formatter);
  }
  if (terminal != NULL) {
    ghostty_terminal_free(terminal);
  }
  return result;
}

JNIEXPORT jlong JNICALL
Java_net_potafree_shinphony_native_ghostty_GhosttyTerminalSession_nativeCreate(
    JNIEnv *env, jclass clazz, jint cols, jint rows, jint max_scrollback) {
  (void)env;
  (void)clazz;
  if (cols < 1 || cols > 1000 || rows < 1 || rows > 1000 || max_scrollback < 0) {
    return 0;
  }

  ShinGhosttySession *s = (ShinGhosttySession *)calloc(1, sizeof(ShinGhosttySession));
  if (s == NULL) {
    return 0;
  }

  if (pthread_mutex_init(&s->mutex, NULL) != 0) {
    free(s);
    return 0;
  }
  if (pthread_mutex_init(&s->render_mutex, NULL) != 0) {
    pthread_mutex_destroy(&s->mutex);
    free(s);
    return 0;
  }
  if (pthread_mutex_init(&s->listener_mutex, NULL) != 0) {
    pthread_mutex_destroy(&s->render_mutex);
    pthread_mutex_destroy(&s->mutex);
    free(s);
    return 0;
  }

  if (ghostty_terminal_new(NULL, &s->terminal, (uint16_t)cols, (uint16_t)rows) != GHOSTTY_SUCCESS) {
    goto fail;
  }

  s->cols = (uint16_t)cols;
  s->rows = (uint16_t)rows;
  s->cell_width = 8u;
  s->cell_height = 16u;
  (void)ghostty_terminal_resize(s->terminal, s->cols, s->rows, s->cell_width, s->cell_height);

  {
    GhosttyTerminalModeConfig grapheme_cfg = {
        .mode = GHOSTTY_MODE_GRAPHEME_CLUSTER,
        .value = true,
    };
    (void)ghostty_terminal_set(s->terminal, GHOSTTY_TERMINAL_OPT_MODE_DEFAULT, &grapheme_cfg);
  }

  size_t line_limit = (size_t)max_scrollback;
  size_t byte_limit = (max_scrollback > 0) ? (16u * 1024u * 1024u) : 0u;
  (void)ghostty_terminal_set(s->terminal, GHOSTTY_TERMINAL_OPT_SCROLLBACK_MAX_LINES, &line_limit);
  (void)ghostty_terminal_set(s->terminal, GHOSTTY_TERMINAL_OPT_SCROLLBACK_MAX_BYTES, &byte_limit);

  if (ghostty_render_state_new(NULL, &s->render_state) != GHOSTTY_SUCCESS) {
    goto fail;
  }

  s->magic = SHIN_GHOSTTY_SESSION_MAGIC;
  s->ref_count = 1;
  s->closed = 0;
  s->dirty_seq = 1;

  /* Register VT query callbacks (DSR, DA1/DA2, XTWINOPS size, DECRQM, OSC 10/11). */
  (void)ghostty_terminal_set(s->terminal, GHOSTTY_TERMINAL_OPT_USERDATA, s);
  (void)ghostty_terminal_set(
      s->terminal, GHOSTTY_TERMINAL_OPT_WRITE_PTY, (const void *)(uintptr_t)&shin_on_write_pty);
  (void)ghostty_terminal_set(
      s->terminal, GHOSTTY_TERMINAL_OPT_SIZE, (const void *)(uintptr_t)&shin_on_size);
  (void)ghostty_terminal_set(
      s->terminal,
      GHOSTTY_TERMINAL_OPT_DEVICE_ATTRIBUTES,
      (const void *)(uintptr_t)&shin_on_device_attributes);

  /* Seed default dark palette colors matching TerminalGlPalette.defaultDark() so OSC 10/11/12
     queries answer immediately even before the first UI palette push. */
  {
    GhosttyColorRgb default_fg = argb_to_ghostty_rgb(0xFFE6E8ECu);
    GhosttyColorRgb default_bg = argb_to_ghostty_rgb(0xFF1A1B1Eu);
    GhosttyColorRgb default_cursor = argb_to_ghostty_rgb(0xFFE6E8ECu);
    (void)ghostty_terminal_set(s->terminal, GHOSTTY_TERMINAL_OPT_COLOR_FOREGROUND, &default_fg);
    (void)ghostty_terminal_set(s->terminal, GHOSTTY_TERMINAL_OPT_COLOR_BACKGROUND, &default_bg);
    (void)ghostty_terminal_set(s->terminal, GHOSTTY_TERMINAL_OPT_COLOR_CURSOR, &default_cursor);
  }
  return (jlong)(intptr_t)s;

fail:
  s->magic = 0;
  if (s->render_state != NULL) {
    ghostty_render_state_free(s->render_state);
  }
  if (s->terminal != NULL) {
    ghostty_terminal_free(s->terminal);
  }
  if (s->pty_out != NULL) {
    free(s->pty_out);
  }
  pthread_mutex_destroy(&s->listener_mutex);
  pthread_mutex_destroy(&s->render_mutex);
  pthread_mutex_destroy(&s->mutex);
  free(s);
  return 0;
}

JNIEXPORT void JNICALL
Java_net_potafree_shinphony_native_ghostty_GhosttyTerminalSession_nativeClose(
    JNIEnv *env, jclass clazz, jlong handle) {
  (void)env;
  (void)clazz;
  ShinGhosttySession *s = session_from_handle(handle);
  if (s == NULL) {
    return;
  }
  __atomic_store_n(&s->closed, 1, __ATOMIC_RELEASE);
  shin_ghostty_session_set_dirty_listener(s, NULL, NULL);
  shin_ghostty_session_release(s);
}

JNIEXPORT void JNICALL
Java_net_potafree_shinphony_native_ghostty_GhosttyTerminalSession_nativeRetain(
    JNIEnv *env, jclass clazz, jlong handle) {
  (void)env;
  (void)clazz;
  ShinGhosttySession *s = session_from_handle(handle);
  if (s == NULL) {
    return;
  }
  shin_ghostty_session_retain(s);
}

JNIEXPORT void JNICALL
Java_net_potafree_shinphony_native_ghostty_GhosttyTerminalSession_nativeRelease(
    JNIEnv *env, jclass clazz, jlong handle) {
  (void)env;
  (void)clazz;
  ShinGhosttySession *s = session_from_handle(handle);
  if (s == NULL) {
    return;
  }
  shin_ghostty_session_release(s);
}

JNIEXPORT void JNICALL
Java_net_potafree_shinphony_native_ghostty_GhosttyTerminalSession_nativeWrite(
    JNIEnv *env, jclass clazz, jlong handle, jbyteArray bytes, jint offset, jint length) {
  (void)clazz;
  ShinGhosttySession *s = session_from_handle(handle);
  if (s == NULL || bytes == NULL || offset < 0 || length <= 0) {
    return;
  }
  jsize array_len = (*env)->GetArrayLength(env, bytes);
  if (offset > array_len || length > array_len - offset) {
    return;
  }
  jbyte *raw = (*env)->GetByteArrayElements(env, bytes, NULL);
  if (raw == NULL || (*env)->ExceptionCheck(env)) {
    return;
  }

  pthread_mutex_lock(&s->mutex);
  ghostty_terminal_vt_write(s->terminal, (const uint8_t *)(raw + offset), (size_t)length);
  pthread_mutex_unlock(&s->mutex);

  (*env)->ReleaseByteArrayElements(env, bytes, raw, JNI_ABORT);
  shin_ghostty_session_mark_dirty(s);
}

JNIEXPORT jboolean JNICALL
Java_net_potafree_shinphony_native_ghostty_GhosttyTerminalSession_nativeResize(
    JNIEnv *env, jclass clazz, jlong handle, jint cols, jint rows, jint cell_w, jint cell_h) {
  (void)env;
  (void)clazz;
  ShinGhosttySession *s = session_from_handle(handle);
  if (s == NULL || cols < 1 || cols > 1000 || rows < 1 || rows > 1000) {
    return JNI_FALSE;
  }
  pthread_mutex_lock(&s->mutex);
  uint32_t effective_cw = cell_w > 0 ? (uint32_t)cell_w : s->cell_width;
  uint32_t effective_ch = cell_h > 0 ? (uint32_t)cell_h : s->cell_height;
  GhosttyResult res =
      ghostty_terminal_resize(s->terminal, (uint16_t)cols, (uint16_t)rows, effective_cw, effective_ch);
  if (res == GHOSTTY_SUCCESS) {
    s->cols = (uint16_t)cols;
    s->rows = (uint16_t)rows;
    s->cell_width = effective_cw;
    s->cell_height = effective_ch;
  }
  pthread_mutex_unlock(&s->mutex);

  if (res == GHOSTTY_SUCCESS) {
    shin_ghostty_session_mark_dirty(s);
    return JNI_TRUE;
  }
  return JNI_FALSE;
}

JNIEXPORT void JNICALL
Java_net_potafree_shinphony_native_ghostty_GhosttyTerminalSession_nativeScrollViewport(
    JNIEnv *env, jclass clazz, jlong handle, jint mode, jint delta) {
  (void)env;
  (void)clazz;
  ShinGhosttySession *s = session_from_handle(handle);
  if (s == NULL) {
    return;
  }

  GhosttyTerminalScrollViewport behavior;
  memset(&behavior, 0, sizeof(behavior));
  if (mode == 0) {
    behavior.tag = GHOSTTY_TERMINAL_SCROLL_VIEWPORT_TOP;
  } else if (mode == 1) {
    behavior.tag = GHOSTTY_TERMINAL_SCROLL_VIEWPORT_BOTTOM;
  } else {
    behavior.tag = GHOSTTY_TERMINAL_SCROLL_VIEWPORT_DELTA;
    behavior.value.delta = (intptr_t)delta;
  }

  pthread_mutex_lock(&s->mutex);
  (void)ghostty_terminal_scroll_viewport(s->terminal, behavior);
  pthread_mutex_unlock(&s->mutex);

  shin_ghostty_session_mark_dirty(s);
}

JNIEXPORT jintArray JNICALL
Java_net_potafree_shinphony_native_ghostty_GhosttyTerminalSession_nativeViewportState(
    JNIEnv *env, jclass clazz, jlong handle) {
  (void)clazz;
  ShinGhosttySession *s = session_from_handle(handle);
  if (s == NULL) {
    return NULL;
  }

  GhosttyTerminalScrollbar sb;
  memset(&sb, 0, sizeof(sb));
  uint16_t cols = 0;
  uint16_t rows = 0;
  bool is_bottom = true;

  pthread_mutex_lock(&s->mutex);
  (void)ghostty_terminal_get(s->terminal, GHOSTTY_TERMINAL_DATA_SCROLLBAR, &sb);
  (void)ghostty_terminal_get(s->terminal, GHOSTTY_TERMINAL_DATA_COLS, &cols);
  (void)ghostty_terminal_get(s->terminal, GHOSTTY_TERMINAL_DATA_ROWS, &rows);
  (void)ghostty_terminal_get(s->terminal, GHOSTTY_TERMINAL_DATA_VIEWPORT_ACTIVE, &is_bottom);
  pthread_mutex_unlock(&s->mutex);

  jint values[5];
  values[0] = (sb.total > (uint64_t)INT32_MAX) ? INT32_MAX : (jint)sb.total;
  values[1] = (sb.offset > (uint64_t)INT32_MAX) ? INT32_MAX : (jint)sb.offset;
  values[2] = (jint)rows;
  values[3] = (jint)cols;
  values[4] = is_bottom ? 1 : 0;

  jintArray out = (*env)->NewIntArray(env, 5);
  if (out == NULL || (*env)->ExceptionCheck(env)) {
    return NULL;
  }
  (*env)->SetIntArrayRegion(env, out, 0, 5, values);
  if ((*env)->ExceptionCheck(env)) {
    return NULL;
  }
  return out;
}

JNIEXPORT jintArray JNICALL
Java_net_potafree_shinphony_native_ghostty_GhosttyTerminalSession_nativeModeFlags(
    JNIEnv *env, jclass clazz, jlong handle) {
  (void)clazz;
  ShinGhosttySession *s = session_from_handle(handle);
  if (s == NULL) {
    return NULL;
  }

  GhosttyTerminalScreen screen = GHOSTTY_TERMINAL_SCREEN_PRIMARY;
  bool bracketed_paste = false;
  bool app_cursor_keys = false;
  int mouse_mode = 0;
  bool mouse_sgr = false;
  bool focus_events = false;
  bool cursor_visible = true;
  bool alt_scroll = true;

  pthread_mutex_lock(&s->mutex);
  (void)ghostty_terminal_get(s->terminal, GHOSTTY_TERMINAL_DATA_ACTIVE_SCREEN, &screen);
  bracketed_paste = query_terminal_mode(s->terminal, GHOSTTY_MODE_BRACKETED_PASTE);
  app_cursor_keys = query_terminal_mode(s->terminal, GHOSTTY_MODE_CURSOR_KEYS);
  if (query_terminal_mode(s->terminal, GHOSTTY_MODE_MOUSE_EVENT_ANY)) {
    mouse_mode = 1003;
  } else if (query_terminal_mode(s->terminal, GHOSTTY_MODE_MOUSE_EVENT_BUTTON)) {
    mouse_mode = 1002;
  } else if (query_terminal_mode(s->terminal, GHOSTTY_MODE_MOUSE_EVENT_NORMAL)) {
    mouse_mode = 1000;
  } else if (query_terminal_mode(s->terminal, GHOSTTY_MODE_MOUSE_EVENT_X10)) {
    mouse_mode = 9;
  }
  mouse_sgr = query_terminal_mode(s->terminal, GHOSTTY_MODE_MOUSE_FORMAT_SGR);
  focus_events = query_terminal_mode(s->terminal, GHOSTTY_MODE_FOCUS_EVENT);
  alt_scroll = query_terminal_mode(s->terminal, GHOSTTY_MODE_MOUSE_ALTERNATE_SCROLL);
  (void)ghostty_terminal_get(s->terminal, GHOSTTY_TERMINAL_DATA_CURSOR_VISIBLE, &cursor_visible);
  pthread_mutex_unlock(&s->mutex);

  jint values[8] = {
      screen == GHOSTTY_TERMINAL_SCREEN_ALTERNATE ? 1 : 0,
      bracketed_paste ? 1 : 0,
      app_cursor_keys ? 1 : 0,
      (jint)mouse_mode,
      mouse_sgr ? 1 : 0,
      focus_events ? 1 : 0,
      cursor_visible ? 1 : 0,
      alt_scroll ? 1 : 0,
  };

  jintArray out = (*env)->NewIntArray(env, 8);
  if (out == NULL || (*env)->ExceptionCheck(env)) {
    return NULL;
  }
  (*env)->SetIntArrayRegion(env, out, 0, 8, values);
  if ((*env)->ExceptionCheck(env)) {
    return NULL;
  }
  return out;
}

JNIEXPORT jintArray JNICALL
Java_net_potafree_shinphony_native_ghostty_GhosttyTerminalSession_nativeCursorState(
    JNIEnv *env, jclass clazz, jlong handle) {
  (void)clazz;
  ShinGhosttySession *s = session_from_handle(handle);
  if (s == NULL) {
    return NULL;
  }

  uint16_t col = 0;
  uint16_t row = 0;
  bool visible = true;
  GhosttyCursorStyle style = GHOSTTY_CURSOR_STYLE_BLOCK;

  pthread_mutex_lock(&s->render_mutex);
  pthread_mutex_lock(&s->mutex);
  (void)ghostty_terminal_get(s->terminal, GHOSTTY_TERMINAL_DATA_CURSOR_X, &col);
  (void)ghostty_terminal_get(s->terminal, GHOSTTY_TERMINAL_DATA_CURSOR_Y, &row);
  (void)ghostty_terminal_get(s->terminal, GHOSTTY_TERMINAL_DATA_CURSOR_VISIBLE, &visible);
  GhosttyResult begin_res = ghostty_render_state_begin_update(s->render_state, s->terminal);
  pthread_mutex_unlock(&s->mutex);

  if (begin_res == GHOSTTY_SUCCESS) {
    (void)ghostty_render_state_end_update(s->render_state);
    (void)ghostty_render_state_get(
        s->render_state, GHOSTTY_RENDER_STATE_DATA_CURSOR_VISUAL_STYLE, &style);
  }
  pthread_mutex_unlock(&s->render_mutex);

  jint values[4] = {(jint)col, (jint)row, visible ? 1 : 0, (jint)style};
  jintArray out = (*env)->NewIntArray(env, 4);
  if (out == NULL || (*env)->ExceptionCheck(env)) {
    return NULL;
  }
  (*env)->SetIntArrayRegion(env, out, 0, 4, values);
  if ((*env)->ExceptionCheck(env)) {
    return NULL;
  }
  return out;
}

JNIEXPORT jbyteArray JNICALL
Java_net_potafree_shinphony_native_ghostty_GhosttyTerminalSession_nativeExtractText(
    JNIEnv *env,
    jclass clazz,
    jlong handle,
    jint start_row,
    jint start_col,
    jint end_row,
    jint end_col) {
  (void)clazz;
  ShinGhosttySession *s = session_from_handle(handle);
  if (s == NULL) {
    return NULL;
  }
  return format_viewport_range(env, s, start_row, start_col, end_row, end_col, true);
}

JNIEXPORT jbyteArray JNICALL
Java_net_potafree_shinphony_native_ghostty_GhosttyTerminalSession_nativeFormatViewportText(
    JNIEnv *env, jclass clazz, jlong handle) {
  (void)clazz;
  ShinGhosttySession *s = session_from_handle(handle);
  if (s == NULL) {
    return NULL;
  }
  return format_viewport_range(env, s, 0, 0, INT32_MAX, INT32_MAX, false);
}

JNIEXPORT jbyteArray JNICALL
Java_net_potafree_shinphony_native_ghostty_GhosttyTerminalSession_nativeDrainPtyResponses(
    JNIEnv *env, jclass clazz, jlong handle) {
  (void)clazz;
  ShinGhosttySession *s = session_from_handle(handle);
  if (s == NULL) {
    return NULL;
  }

  uint8_t stack_buf[512];
  uint8_t *heap_buf = NULL;
  const uint8_t *src = NULL;
  size_t len = 0u;

  pthread_mutex_lock(&s->mutex);
  len = s->pty_out_len;
  if (len > 0u && s->pty_out != NULL) {
    if (len <= sizeof(stack_buf)) {
      memcpy(stack_buf, s->pty_out, len);
      src = stack_buf;
    } else {
      heap_buf = (uint8_t *)malloc(len);
      if (heap_buf != NULL) {
        memcpy(heap_buf, s->pty_out, len);
        src = heap_buf;
      }
    }
    s->pty_out_len = 0u;
  }
  pthread_mutex_unlock(&s->mutex);

  if (len == 0u || src == NULL) {
    /* Zero heap/JNI allocation fast path on normal output bytes. */
    return NULL;
  }

  jbyteArray out = bytes_to_jbytearray(env, src, len);
  if (heap_buf != NULL) {
    free(heap_buf);
  }
  return out;
}

JNIEXPORT void JNICALL
Java_net_potafree_shinphony_native_ghostty_GhosttyTerminalSession_nativeSetDefaultColors(
    JNIEnv *env, jclass clazz, jlong handle, jint fg_argb, jint bg_argb, jint cursor_argb) {
  (void)env;
  (void)clazz;
  ShinGhosttySession *s = session_from_handle(handle);
  if (s == NULL) {
    return;
  }

  GhosttyColorRgb fg = argb_to_ghostty_rgb((uint32_t)fg_argb);
  GhosttyColorRgb bg = argb_to_ghostty_rgb((uint32_t)bg_argb);
  GhosttyColorRgb cursor = argb_to_ghostty_rgb((uint32_t)cursor_argb);

  pthread_mutex_lock(&s->mutex);
  (void)ghostty_terminal_set(s->terminal, GHOSTTY_TERMINAL_OPT_COLOR_FOREGROUND, &fg);
  (void)ghostty_terminal_set(s->terminal, GHOSTTY_TERMINAL_OPT_COLOR_BACKGROUND, &bg);
  (void)ghostty_terminal_set(s->terminal, GHOSTTY_TERMINAL_OPT_COLOR_CURSOR, &cursor);
  pthread_mutex_unlock(&s->mutex);
}
