#ifndef SHIN_GHOSTTY_SESSION_H
#define SHIN_GHOSTTY_SESSION_H

#include <ghostty/vt.h>
#include <pthread.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdlib.h>

#ifdef __cplusplus
extern "C" {
#endif

#define SHIN_GHOSTTY_SESSION_MAGIC 0x53484753u
#define SHIN_GHOSTTY_PTY_OUT_MAX_BYTES 65536u

typedef void (*ShinGhosttyDirtyCallback)(void *userdata);

typedef struct ShinGhosttySession {
  uint32_t magic;
  int32_t ref_count;
  int32_t closed;
  uint64_t dirty_seq;
  pthread_mutex_t mutex;
  pthread_mutex_t render_mutex;
  pthread_mutex_t listener_mutex;
  GhosttyTerminal terminal;
  GhosttyRenderState render_state;
  ShinGhosttyDirtyCallback on_dirty;
  void *on_dirty_userdata;
  /* Current grid geometry and cell pixel size, protected by `mutex`. */
  uint16_t cols;
  uint16_t rows;
  uint32_t cell_width;
  uint32_t cell_height;
  /* Bounded PTY query-response buffer, protected by `mutex`.
     INVARIANT: Written synchronously from `shin_on_write_pty` inside
     `ghostty_terminal_vt_write()` while `mutex` is already held by `nativeWrite`;
     drained and reset under `mutex` by `nativeDrainPtyResponses()`. */
  uint8_t *pty_out;
  size_t pty_out_len;
  size_t pty_out_cap;
} ShinGhosttySession;

static inline bool shin_ghostty_session_is_valid(const ShinGhosttySession *s) {
  return s != NULL && s->magic == SHIN_GHOSTTY_SESSION_MAGIC;
}

static inline void shin_ghostty_session_retain(ShinGhosttySession *s) {
  if (!shin_ghostty_session_is_valid(s)) {
    return;
  }
  __atomic_add_fetch(&s->ref_count, 1, __ATOMIC_RELAXED);
}

static inline void shin_ghostty_session_release(ShinGhosttySession *s) {
  if (!shin_ghostty_session_is_valid(s)) {
    return;
  }
  if (__atomic_sub_fetch(&s->ref_count, 1, __ATOMIC_ACQ_REL) == 0) {
    s->magic = 0;
    if (s->render_state != NULL) {
      ghostty_render_state_free(s->render_state);
      s->render_state = NULL;
    }
    if (s->terminal != NULL) {
      ghostty_terminal_free(s->terminal);
      s->terminal = NULL;
    }
    if (s->pty_out != NULL) {
      free(s->pty_out);
      s->pty_out = NULL;
      s->pty_out_len = 0;
      s->pty_out_cap = 0;
    }
    pthread_mutex_destroy(&s->listener_mutex);
    pthread_mutex_destroy(&s->render_mutex);
    pthread_mutex_destroy(&s->mutex);
    free(s);
  }
}

static inline uint64_t shin_ghostty_session_dirty_seq(const ShinGhosttySession *s) {
  if (!shin_ghostty_session_is_valid(s)) {
    return 0;
  }
  return __atomic_load_n(&s->dirty_seq, __ATOMIC_ACQUIRE);
}

static inline void shin_ghostty_session_mark_dirty(ShinGhosttySession *s) {
  if (!shin_ghostty_session_is_valid(s)) {
    return;
  }
  __atomic_add_fetch(&s->dirty_seq, 1, __ATOMIC_RELEASE);
  pthread_mutex_lock(&s->listener_mutex);
  if (s->on_dirty != NULL) {
    s->on_dirty(s->on_dirty_userdata);
  }
  pthread_mutex_unlock(&s->listener_mutex);
}

static inline void shin_ghostty_session_set_dirty_listener(
    ShinGhosttySession *s,
    ShinGhosttyDirtyCallback callback,
    void *userdata) {
  if (!shin_ghostty_session_is_valid(s)) {
    return;
  }
  pthread_mutex_lock(&s->listener_mutex);
  s->on_dirty = callback;
  s->on_dirty_userdata = userdata;
  pthread_mutex_unlock(&s->listener_mutex);
}

#ifdef __cplusplus
}
#endif

#endif /* SHIN_GHOSTTY_SESSION_H */
