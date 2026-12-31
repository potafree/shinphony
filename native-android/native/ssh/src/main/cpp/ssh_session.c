#define _GNU_SOURCE

#include "ssh_session.h"

#include <arpa/inet.h>
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <netdb.h>
#include <netinet/in.h>
#include <netinet/tcp.h>
#include <poll.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/types.h>
#include <time.h>
#include <unistd.h>

/* Declared directly because native/ssh_android ships libcrypto.a without OpenSSL headers. */
extern const char *OpenSSL_version(int type);
extern unsigned char *SHA256(const unsigned char *d, size_t n, unsigned char *md);
extern void OPENSSL_cleanse(void *ptr, size_t len);
#define SHIN_OPENSSL_VERSION 0

#define SHIN_MAX_EXEC_BUF_BYTES (16U * 1024U * 1024U)
#define SHIN_MAX_SFTP_FILE_BYTES (64U * 1024U * 1024U)
#define SHIN_DEFAULT_OP_TIMEOUT_MS 15000LL

typedef struct {
  ShinSshSession *jump_session;
  LIBSSH2_CHANNEL *fwd_channel;
  int bridge_fd;
  int wake_pipe[2];
  pthread_t thread;
  int started;
  atomic_int stop;
} ShinSshJumpPump;

struct ShinSshSession {
  pthread_mutex_t mutex;
  atomic_int refcount;
  atomic_int closing;
  int wake_pipe[2];
  LIBSSH2_SESSION *session;
  int sock;
  int closed;
  ShinSshJumpPump *jump_pump;
};

struct ShinSshChannel {
  ShinSshSession *owner;
  LIBSSH2_CHANNEL *channel;
  atomic_int closing;
  int wake_pipe[2];
  int closed;
};

struct ShinSshSftp {
  ShinSshSession *owner;
  LIBSSH2_SFTP *sftp;
  atomic_int refcount;
  atomic_int closing;
  int wake_pipe[2];
  int closed;
};

struct ShinSshSftpFile {
  ShinSshSession *owner;
  ShinSshSftp *sftp_owner;
  LIBSSH2_SFTP_HANDLE *handle;
  atomic_int closing;
  int wake_pipe[2];
  int closed;
};

static pthread_once_t g_libssh2_once = PTHREAD_ONCE_INIT;
static int g_libssh2_init_rc = -1;

static void shin_init_libssh2_once(void) {
  g_libssh2_init_rc = libssh2_init(0);
}

int shin_ssh_global_init(void) {
  pthread_once(&g_libssh2_once, shin_init_libssh2_once);
  return g_libssh2_init_rc;
}

const char *shin_ssh_libssh2_version(void) {
  if (shin_ssh_global_init() != 0) {
    return "";
  }
  const char *v = libssh2_version(0);
  return v != NULL ? v : "";
}

const char *shin_ssh_openssl_version(void) {
  const char *v = OpenSSL_version(SHIN_OPENSSL_VERSION);
  return v != NULL ? v : "";
}

static void shin_ssh_session_retain(ShinSshSession *sess) {
  if (sess == NULL) return;
  atomic_fetch_add_explicit(&sess->refcount, 1, memory_order_relaxed);
}

static void shin_ssh_session_release(ShinSshSession *sess) {
  if (sess == NULL) return;
  if (atomic_fetch_sub_explicit(&sess->refcount, 1, memory_order_acq_rel) == 1) {
    if (sess->wake_pipe[0] >= 0) {
      close(sess->wake_pipe[0]);
      sess->wake_pipe[0] = -1;
    }
    if (sess->wake_pipe[1] >= 0) {
      close(sess->wake_pipe[1]);
      sess->wake_pipe[1] = -1;
    }
    pthread_mutex_destroy(&sess->mutex);
    free(sess);
  }
}

static void shin_signal_pipe(int write_fd) {
  if (write_fd < 0) return;
  char byte = 1;
  ssize_t ignored = write(write_fd, &byte, 1);
  (void)ignored;
}

static int64_t shin_now_ms(void) {
  struct timespec ts;
  if (clock_gettime(CLOCK_MONOTONIC, &ts) != 0) {
    return 0;
  }
  return (int64_t)ts.tv_sec * 1000LL + (int64_t)(ts.tv_nsec / 1000000LL);
}

static int64_t shin_deadline_from_timeout(int64_t timeout_ms) {
  int64_t clamped = timeout_ms > 0 ? timeout_ms : SHIN_DEFAULT_OP_TIMEOUT_MS;
  return shin_now_ms() + clamped;
}

static void shin_set_err(ShinSshError *err, int code, const char *msg) {
  if (err == NULL) return;
  err->code = code;
  if (msg != NULL) {
    snprintf(err->message, sizeof(err->message), "%s", msg);
  } else {
    err->message[0] = '\0';
  }
}

static int shin_map_libssh2_error(int rc) {
  switch (rc) {
    case LIBSSH2_ERROR_TIMEOUT:
    case LIBSSH2_ERROR_SOCKET_TIMEOUT:
      return SHIN_SSH_ERR_TIMEOUT;
    case LIBSSH2_ERROR_AUTHENTICATION_FAILED:
    case LIBSSH2_ERROR_PUBLICKEY_UNVERIFIED:
    case LIBSSH2_ERROR_KEYFILE_AUTH_FAILED:
    case LIBSSH2_ERROR_PUBLICKEY_PROTOCOL:
    case LIBSSH2_ERROR_PASSWORD_EXPIRED:
      return SHIN_SSH_ERR_AUTH_FAILED;
    case LIBSSH2_ERROR_CHANNEL_OUTOFORDER:
    case LIBSSH2_ERROR_CHANNEL_FAILURE:
    case LIBSSH2_ERROR_CHANNEL_REQUEST_DENIED:
    case LIBSSH2_ERROR_CHANNEL_UNKNOWN:
    case LIBSSH2_ERROR_CHANNEL_WINDOW_EXCEEDED:
    case LIBSSH2_ERROR_CHANNEL_PACKET_EXCEEDED:
    case LIBSSH2_ERROR_CHANNEL_CLOSED:
    case LIBSSH2_ERROR_CHANNEL_EOF_SENT:
    case LIBSSH2_ERROR_REQUEST_DENIED:
    case LIBSSH2_ERROR_SFTP_PROTOCOL:
      return SHIN_SSH_ERR_CHANNEL_FAILED;
    default:
      return SHIN_SSH_ERR_IO;
  }
}

static void shin_set_libssh2_err(ShinSshError *err, LIBSSH2_SESSION *session, int fallback_rc, const char *prefix) {
  char *errmsg = NULL;
  int errmsg_len = 0;
  int last_code = fallback_rc;
  if (session != NULL) {
    int reported = libssh2_session_last_error(session, &errmsg, &errmsg_len, 0);
    if (reported != 0) {
      last_code = reported;
    }
  }
  int mapped = shin_map_libssh2_error(last_code);
  if (err == NULL) return;
  err->code = mapped;
  if (errmsg != NULL && errmsg_len > 0) {
    snprintf(err->message, sizeof(err->message), "%s: %.*s (rc=%d)", prefix, errmsg_len, errmsg, last_code);
  } else {
    snprintf(err->message, sizeof(err->message), "%s (rc=%d)", prefix, last_code);
  }
}

int shin_ssh_sha256_fingerprint(
    const unsigned char *data,
    size_t len,
    char *out_buf,
    size_t out_buf_size) {
  static const char b64[] = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
  if (out_buf == NULL || out_buf_size < 51) {
    return SHIN_SSH_ERR_INVALID_ARG;
  }
  unsigned char digest[32];
  static const unsigned char empty_byte = 0;
  if (SHA256(data != NULL ? data : &empty_byte, len, digest) == NULL) {
    return SHIN_SSH_ERR_IO;
  }

  memcpy(out_buf, "SHA256:", 7);
  char *p = out_buf + 7;
  size_t i = 0;
  for (; i + 3 <= 32; i += 3) {
    uint32_t v = ((uint32_t)digest[i] << 16) |
                 ((uint32_t)digest[i + 1] << 8) |
                 (uint32_t)digest[i + 2];
    *p++ = b64[(v >> 18) & 0x3F];
    *p++ = b64[(v >> 12) & 0x3F];
    *p++ = b64[(v >> 6) & 0x3F];
    *p++ = b64[v & 0x3F];
  }
  uint32_t rem = ((uint32_t)digest[30] << 8) | (uint32_t)digest[31];
  *p++ = b64[(rem >> 10) & 0x3F];
  *p++ = b64[(rem >> 4) & 0x3F];
  *p++ = b64[(rem << 2) & 0x3F];
  *p = '\0';
  return SHIN_SSH_OK;
}

void shin_bytebuf_free(ShinByteBuf *buf) {
  if (buf == NULL) return;
  free(buf->data);
  buf->data = NULL;
  buf->len = 0;
  buf->cap = 0;
}

static int shin_bytebuf_append(ShinByteBuf *buf, const unsigned char *src, size_t n, size_t max_bytes) {
  if (n == 0) return SHIN_SSH_OK;
  if (buf->len > max_bytes || n > max_bytes - buf->len) {
    return SHIN_SSH_ERR_IO;
  }
  size_t needed = buf->len + n;
  if (needed > buf->cap) {
    size_t new_cap = buf->cap == 0 ? 4096 : buf->cap;
    while (new_cap < needed) {
      if (new_cap > max_bytes / 2) {
        new_cap = max_bytes;
        break;
      }
      new_cap *= 2;
    }
    if (new_cap < needed) new_cap = needed;
    unsigned char *grown = (unsigned char *)realloc(buf->data, new_cap);
    if (grown == NULL) {
      return SHIN_SSH_ERR_IO;
    }
    buf->data = grown;
    buf->cap = new_cap;
  }
  memcpy(buf->data + buf->len, src, n);
  buf->len += n;
  return SHIN_SSH_OK;
}

void shin_sftp_list_free(ShinSftpEntryListC *list) {
  if (list == NULL) return;
  for (size_t i = 0; i < list->count; ++i) {
    free(list->items[i].name);
  }
  free(list->items);
  list->items = NULL;
  list->count = 0;
  list->cap = 0;
}

static int shin_sftp_list_push(ShinSftpEntryListC *list, const ShinSftpEntryC *entry) {
  if (list->count == list->cap) {
    size_t next_cap = list->cap == 0 ? 32 : list->cap * 2;
    ShinSftpEntryC *grown = (ShinSftpEntryC *)realloc(list->items, next_cap * sizeof(ShinSftpEntryC));
    if (grown == NULL) return SHIN_SSH_ERR_IO;
    list->items = grown;
    list->cap = next_cap;
  }
  list->items[list->count++] = *entry;
  return SHIN_SSH_OK;
}

static int shin_set_nonblock_cloexec(int fd) {
  int flags = fcntl(fd, F_GETFL, 0);
  if (flags < 0 || fcntl(fd, F_SETFL, flags | O_NONBLOCK) < 0) {
    return -1;
  }
  int fdflags = fcntl(fd, F_GETFD, 0);
  if (fdflags >= 0) {
    (void)fcntl(fd, F_SETFD, fdflags | FD_CLOEXEC);
  }
  return 0;
}

static int shin_create_wake_pipe(int fds[2]) {
  fds[0] = -1;
  fds[1] = -1;
  if (pipe(fds) != 0) {
    return -1;
  }
  if (shin_set_nonblock_cloexec(fds[0]) != 0 || shin_set_nonblock_cloexec(fds[1]) != 0) {
    close(fds[0]);
    close(fds[1]);
    fds[0] = -1;
    fds[1] = -1;
    return -1;
  }
  return 0;
}

static void shin_configure_socket_opts(int fd, int is_tcp) {
  int one = 1;
  if (is_tcp) {
    (void)setsockopt(fd, IPPROTO_TCP, TCP_NODELAY, &one, (socklen_t)sizeof(one));
  }
#ifdef SO_NOSIGPIPE
  (void)setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, (socklen_t)sizeof(one));
#endif
}

/* Used only before ShinSshSession wrapper is constructed (during initial handshake). */
static int shin_wait_raw_socket(LIBSSH2_SESSION *session, int sock, int64_t deadline_ms) {
  if (sock < 0) return SHIN_SSH_ERR_IO;
  for (;;) {
    int64_t remaining = deadline_ms - shin_now_ms();
    if (remaining <= 0) {
      return SHIN_SSH_ERR_TIMEOUT;
    }
    int poll_ms = remaining > (int64_t)INT_MAX ? INT_MAX : (int)remaining;
    int dir = libssh2_session_block_directions(session);
    struct pollfd pfd;
    pfd.fd = sock;
    pfd.events = 0;
    pfd.revents = 0;
    if (dir & LIBSSH2_SESSION_BLOCK_INBOUND) pfd.events |= POLLIN;
    if (dir & LIBSSH2_SESSION_BLOCK_OUTBOUND) pfd.events |= POLLOUT;
    if (pfd.events == 0) pfd.events = POLLIN;

    int rc = poll(&pfd, 1, poll_ms);
    if (rc > 0) {
      if (pfd.revents & POLLNVAL) return SHIN_SSH_ERR_IO;
      return SHIN_SSH_OK;
    }
    if (rc == 0) return SHIN_SSH_ERR_TIMEOUT;
    if (errno == EINTR) continue;
    return SHIN_SSH_ERR_IO;
  }
}

/*
 * Called WITH sess->mutex held (and caller holding a session refcount).
 * Unlocks sess->mutex across poll() so concurrent close() wakes in 0ms and
 * concurrent writes/resizes are never blocked by a blocking channel_read(-1).
 * Re-locks sess->mutex before returning.
 */
static int shin_wait_socket_with_wake_locked(
    ShinSshSession *sess,
    int extra_wake_fd,
    atomic_int *extra_closing,
    int extra_wake_fd2,
    atomic_int *extra_closing2,
    int64_t deadline_ms,
    int indefinite) {
  for (;;) {
    if (atomic_load_explicit(&sess->closing, memory_order_acquire) ||
        sess->closed ||
        sess->session == NULL ||
        sess->sock < 0) {
      return SHIN_SSH_ERR_IO;
    }
    if (extra_closing != NULL &&
        atomic_load_explicit(extra_closing, memory_order_acquire)) {
      return SHIN_SSH_ERR_CHANNEL_FAILED;
    }
    if (extra_closing2 != NULL &&
        atomic_load_explicit(extra_closing2, memory_order_acquire)) {
      return SHIN_SSH_ERR_CHANNEL_FAILED;
    }

    int poll_ms = -1;
    if (!indefinite) {
      int64_t remaining = deadline_ms - shin_now_ms();
      if (remaining <= 0) {
        return SHIN_SSH_ERR_TIMEOUT;
      }
      poll_ms = remaining > (int64_t)INT_MAX ? INT_MAX : (int)remaining;
    }

    int sock = sess->sock;
    int sess_wake = sess->wake_pipe[0];
    int dir = libssh2_session_block_directions(sess->session);

    struct pollfd pfds[4];
    nfds_t nfds = 0;

    pfds[nfds].fd = sock;
    pfds[nfds].events = 0;
    pfds[nfds].revents = 0;
    if (dir & LIBSSH2_SESSION_BLOCK_INBOUND) pfds[nfds].events |= POLLIN;
    if (dir & LIBSSH2_SESSION_BLOCK_OUTBOUND) pfds[nfds].events |= POLLOUT;
    if (pfds[nfds].events == 0) pfds[nfds].events = POLLIN;
    nfds++;

    int sess_wake_idx = -1;
    if (sess_wake >= 0) {
      sess_wake_idx = (int)nfds;
      pfds[nfds].fd = sess_wake;
      pfds[nfds].events = POLLIN;
      pfds[nfds].revents = 0;
      nfds++;
    }

    int extra_wake_idx = -1;
    if (extra_wake_fd >= 0) {
      extra_wake_idx = (int)nfds;
      pfds[nfds].fd = extra_wake_fd;
      pfds[nfds].events = POLLIN;
      pfds[nfds].revents = 0;
      nfds++;
    }

    int extra_wake_idx2 = -1;
    if (extra_wake_fd2 >= 0) {
      extra_wake_idx2 = (int)nfds;
      pfds[nfds].fd = extra_wake_fd2;
      pfds[nfds].events = POLLIN;
      pfds[nfds].revents = 0;
      nfds++;
    }

    pthread_mutex_unlock(&sess->mutex);
    int rc = poll(pfds, nfds, poll_ms);
    int saved_errno = errno;
    pthread_mutex_lock(&sess->mutex);

    if (atomic_load_explicit(&sess->closing, memory_order_acquire) ||
        sess->closed ||
        sess->session == NULL ||
        sess->sock < 0) {
      return SHIN_SSH_ERR_IO;
    }
    if (extra_closing != NULL &&
        atomic_load_explicit(extra_closing, memory_order_acquire)) {
      return SHIN_SSH_ERR_CHANNEL_FAILED;
    }
    if (extra_closing2 != NULL &&
        atomic_load_explicit(extra_closing2, memory_order_acquire)) {
      return SHIN_SSH_ERR_CHANNEL_FAILED;
    }

    if (rc > 0) {
      if (sess_wake_idx >= 0 && (pfds[sess_wake_idx].revents & (POLLIN | POLLHUP | POLLERR | POLLNVAL))) {
        return SHIN_SSH_ERR_IO;
      }
      if (extra_wake_idx >= 0 && (pfds[extra_wake_idx].revents & (POLLIN | POLLHUP | POLLERR | POLLNVAL))) {
        return SHIN_SSH_ERR_CHANNEL_FAILED;
      }
      if (extra_wake_idx2 >= 0 && (pfds[extra_wake_idx2].revents & (POLLIN | POLLHUP | POLLERR | POLLNVAL))) {
        return SHIN_SSH_ERR_CHANNEL_FAILED;
      }
      if (pfds[0].revents & POLLNVAL) {
        return SHIN_SSH_ERR_IO;
      }
      return SHIN_SSH_OK;
    }
    if (rc == 0) {
      return SHIN_SSH_ERR_TIMEOUT;
    }
    if (saved_errno == EINTR) {
      continue;
    }
    return SHIN_SSH_ERR_IO;
  }
}

static int shin_wait_socket_locked(
    ShinSshSession *sess,
    ShinSshChannel *ch_opt,
    int64_t deadline_ms,
    int indefinite) {
  if (ch_opt != NULL && (ch_opt->closed || ch_opt->channel == NULL)) {
    return SHIN_SSH_ERR_CHANNEL_FAILED;
  }
  int rc = shin_wait_socket_with_wake_locked(
      sess,
      ch_opt != NULL ? ch_opt->wake_pipe[0] : -1,
      ch_opt != NULL ? &ch_opt->closing : NULL,
      -1,
      NULL,
      deadline_ms,
      indefinite);
  if (rc == SHIN_SSH_OK && ch_opt != NULL && (ch_opt->closed || ch_opt->channel == NULL)) {
    return SHIN_SSH_ERR_CHANNEL_FAILED;
  }
  return rc;
}

static int shin_wait_sftp_file_locked(
    ShinSshSession *sess,
    ShinSshSftpFile *fh,
    int64_t deadline_ms) {
  if (fh == NULL ||
      fh->closed ||
      fh->handle == NULL ||
      fh->sftp_owner == NULL ||
      atomic_load_explicit(&fh->sftp_owner->closing, memory_order_acquire) ||
      fh->sftp_owner->closed ||
      fh->sftp_owner->sftp == NULL) {
    return SHIN_SSH_ERR_CHANNEL_FAILED;
  }
  int rc = shin_wait_socket_with_wake_locked(
      sess,
      fh->wake_pipe[0],
      &fh->closing,
      fh->sftp_owner->wake_pipe[0],
      &fh->sftp_owner->closing,
      deadline_ms,
      0);
  if (rc == SHIN_SSH_OK &&
      (fh->closed ||
       fh->handle == NULL ||
       fh->sftp_owner == NULL ||
       atomic_load_explicit(&fh->sftp_owner->closing, memory_order_acquire) ||
       fh->sftp_owner->closed ||
       fh->sftp_owner->sftp == NULL)) {
    return SHIN_SSH_ERR_CHANNEL_FAILED;
  }
  return rc;
}

static int shin_tcp_connect(const char *host, int port, int64_t deadline_ms, ShinSshError *err) {
  if (host == NULL || host[0] == '\0' || port <= 0 || port > 65535) {
    shin_set_err(err, SHIN_SSH_ERR_INVALID_ARG, "Invalid host or port");
    return -1;
  }

  char port_str[16];
  snprintf(port_str, sizeof(port_str), "%d", port);

  struct addrinfo hints;
  memset(&hints, 0, sizeof(hints));
  hints.ai_family = AF_UNSPEC;
  hints.ai_socktype = SOCK_STREAM;

  struct addrinfo *res = NULL;
  int gai_rc = getaddrinfo(host, port_str, &hints, &res);
  if (gai_rc != 0 || res == NULL) {
    char msg[256];
    snprintf(msg, sizeof(msg), "DNS resolution failed for %s:%d (%s)", host, port, gai_strerror(gai_rc));
    shin_set_err(err, SHIN_SSH_ERR_UNREACHABLE, msg);
    return -1;
  }

  int connected_fd = -1;
  int last_errno = 0;
  int timed_out = 0;

  for (struct addrinfo *rp = res; rp != NULL; rp = rp->ai_next) {
    int64_t rem_before = deadline_ms - shin_now_ms();
    if (rem_before <= 0) {
      timed_out = 1;
      break;
    }

    int fd = socket(rp->ai_family, rp->ai_socktype, rp->ai_protocol);
    if (fd < 0) {
      last_errno = errno;
      continue;
    }
    if (shin_set_nonblock_cloexec(fd) != 0) {
      last_errno = errno;
      close(fd);
      continue;
    }
    shin_configure_socket_opts(fd, 1);

    int rc = connect(fd, rp->ai_addr, rp->ai_addrlen);
    if (rc == 0) {
      connected_fd = fd;
      break;
    }
    if (errno != EINPROGRESS) {
      last_errno = errno;
      close(fd);
      continue;
    }

    int attempt_ok = 0;
    for (;;) {
      int64_t remaining = deadline_ms - shin_now_ms();
      if (remaining <= 0) {
        timed_out = 1;
        break;
      }
      int poll_ms = remaining > (int64_t)INT_MAX ? INT_MAX : (int)remaining;
      struct pollfd pfd;
      pfd.fd = fd;
      pfd.events = POLLOUT;
      pfd.revents = 0;
      int prc = poll(&pfd, 1, poll_ms);
      if (prc < 0) {
        if (errno == EINTR) continue;
        last_errno = errno;
        break;
      }
      if (prc == 0) {
        timed_out = 1;
        break;
      }
      int so_err = 0;
      socklen_t so_len = (socklen_t)sizeof(so_err);
      if (getsockopt(fd, SOL_SOCKET, SO_ERROR, &so_err, &so_len) != 0) {
        last_errno = errno;
        break;
      }
      if (so_err == 0) {
        attempt_ok = 1;
        break;
      }
      last_errno = so_err;
      break;
    }

    if (attempt_ok) {
      connected_fd = fd;
      break;
    }
    close(fd);
  }

  freeaddrinfo(res);

  if (connected_fd >= 0) {
    return connected_fd;
  }

  if (timed_out && last_errno == 0) {
    char msg[256];
    snprintf(msg, sizeof(msg), "TCP connect timed out to %s:%d", host, port);
    shin_set_err(err, SHIN_SSH_ERR_TIMEOUT, msg);
  } else if (last_errno == ETIMEDOUT) {
    char msg[256];
    snprintf(msg, sizeof(msg), "TCP connect timed out to %s:%d", host, port);
    shin_set_err(err, SHIN_SSH_ERR_TIMEOUT, msg);
  } else {
    char msg[256];
    snprintf(msg, sizeof(msg), "TCP connect failed to %s:%d (%s)", host, port,
             last_errno != 0 ? strerror(last_errno) : "unreachable");
    shin_set_err(err, SHIN_SSH_ERR_UNREACHABLE, msg);
  }
  return -1;
}

static void *shin_jump_pump_main(void *arg) {
  ShinSshJumpPump *pump = (ShinSshJumpPump *)arg;
  char to_remote[16384];
  size_t to_remote_len = 0;
  size_t to_remote_off = 0;

  char to_local[16384];
  size_t to_local_len = 0;
  size_t to_local_off = 0;

  int local_eof = 0;
  int sent_remote_eof = 0;
  int remote_eof = 0;

  while (!atomic_load_explicit(&pump->stop, memory_order_acquire)) {
    int made_progress = 0;

    if (!local_eof && to_remote_len == 0) {
      ssize_t n = recv(pump->bridge_fd, to_remote, sizeof(to_remote), 0);
      if (n > 0) {
        to_remote_len = (size_t)n;
        to_remote_off = 0;
        made_progress = 1;
      } else if (n == 0) {
        local_eof = 1;
      } else if (errno != EAGAIN && errno != EWOULDBLOCK && errno != EINTR) {
        break;
      }
    }

    int jump_sock = -1;
    int jump_dir = 0;
    int jump_broken = 0;

    pthread_mutex_lock(&pump->jump_session->mutex);
    if (atomic_load_explicit(&pump->jump_session->closing, memory_order_acquire) ||
        pump->jump_session->closed ||
        pump->jump_session->session == NULL) {
      jump_broken = 1;
    } else {
      jump_sock = pump->jump_session->sock;
      if (to_remote_len > to_remote_off) {
        ssize_t wn = libssh2_channel_write(
            pump->fwd_channel,
            to_remote + to_remote_off,
            to_remote_len - to_remote_off);
        if (wn > 0) {
          to_remote_off += (size_t)wn;
          if (to_remote_off == to_remote_len) {
            to_remote_off = 0;
            to_remote_len = 0;
          }
          made_progress = 1;
        } else if (wn < 0 && wn != LIBSSH2_ERROR_EAGAIN) {
          jump_broken = 1;
        }
      } else if (local_eof && !sent_remote_eof) {
        int eof_rc = libssh2_channel_send_eof(pump->fwd_channel);
        if (eof_rc == 0) {
          sent_remote_eof = 1;
          made_progress = 1;
        } else if (eof_rc < 0 && eof_rc != LIBSSH2_ERROR_EAGAIN) {
          jump_broken = 1;
        }
      }

      if (!jump_broken && !remote_eof && to_local_len == 0) {
        ssize_t rn = libssh2_channel_read(pump->fwd_channel, to_local, sizeof(to_local));
        if (rn > 0) {
          to_local_len = (size_t)rn;
          to_local_off = 0;
          made_progress = 1;
        } else if (rn == 0) {
          int eof_rc = libssh2_channel_eof(pump->fwd_channel);
          if (eof_rc > 0) {
            remote_eof = 1;
          } else if (eof_rc < 0 && eof_rc != LIBSSH2_ERROR_EAGAIN) {
            jump_broken = 1;
          }
        } else if (rn != LIBSSH2_ERROR_EAGAIN) {
          jump_broken = 1;
        }
      }

      jump_dir = libssh2_session_block_directions(pump->jump_session->session);
    }
    pthread_mutex_unlock(&pump->jump_session->mutex);

    if (jump_broken) {
      break;
    }

    if (to_local_len > to_local_off) {
      ssize_t sn = send(
          pump->bridge_fd,
          to_local + to_local_off,
          to_local_len - to_local_off,
          MSG_NOSIGNAL);
      if (sn > 0) {
        to_local_off += (size_t)sn;
        if (to_local_off == to_local_len) {
          to_local_off = 0;
          to_local_len = 0;
        }
        made_progress = 1;
      } else if (errno != EAGAIN && errno != EWOULDBLOCK && errno != EINTR) {
        break;
      }
    }

    if (remote_eof && to_local_len == 0) {
      (void)shutdown(pump->bridge_fd, SHUT_WR);
      break;
    }

    if (made_progress) {
      continue;
    }

    struct pollfd pfds[4];
    nfds_t nfds = 0;

    pfds[nfds].fd = pump->wake_pipe[0];
    pfds[nfds].events = POLLIN;
    pfds[nfds].revents = 0;
    int pump_wake_idx = (int)nfds++;

    pfds[nfds].fd = pump->bridge_fd;
    pfds[nfds].events = 0;
    pfds[nfds].revents = 0;
    if (!local_eof && to_remote_len == 0) {
      pfds[nfds].events |= POLLIN;
    }
    if (to_local_len > to_local_off) {
      pfds[nfds].events |= POLLOUT;
    }
    int bridge_idx = (int)nfds++;

    /* Only watch jump_sock when we can actually consume inbound or send outbound data (prevents POLLHUP/POLLIN spin when to_local is full). */
    int need_jump_in = (!remote_eof && to_local_len == 0);
    int need_jump_out = (to_remote_len > to_remote_off) || (local_eof && !sent_remote_eof) || ((jump_dir & LIBSSH2_SESSION_BLOCK_OUTBOUND) != 0);
    int jump_idx = -1;
    if (jump_sock >= 0 && (need_jump_in || need_jump_out)) {
      pfds[nfds].fd = jump_sock;
      pfds[nfds].events = 0;
      pfds[nfds].revents = 0;
      if (need_jump_in || (jump_dir & LIBSSH2_SESSION_BLOCK_INBOUND)) {
        pfds[nfds].events |= POLLIN;
      }
      if (need_jump_out) {
        pfds[nfds].events |= POLLOUT;
      }
      jump_idx = (int)nfds++;
    }

    int jump_wake_idx = -1;
    if (pump->jump_session->wake_pipe[0] >= 0) {
      pfds[nfds].fd = pump->jump_session->wake_pipe[0];
      pfds[nfds].events = POLLIN;
      pfds[nfds].revents = 0;
      jump_wake_idx = (int)nfds++;
    }

    int prc = poll(pfds, nfds, -1);
    if (prc < 0) {
      if (errno == EINTR) continue;
      break;
    }
    if (pfds[pump_wake_idx].revents & (POLLIN | POLLHUP | POLLERR | POLLNVAL)) {
      char drain[16];
      (void)read(pump->wake_pipe[0], drain, sizeof(drain));
      break;
    }
    if (jump_wake_idx >= 0 && (pfds[jump_wake_idx].revents & (POLLIN | POLLHUP | POLLERR | POLLNVAL))) {
      break;
    }
    if (pfds[bridge_idx].revents & (POLLERR | POLLNVAL)) {
      break;
    }
    if ((pfds[bridge_idx].revents & POLLHUP) && !(pfds[bridge_idx].revents & POLLIN) && to_local_len == 0) {
      local_eof = 1;
    }
    if (jump_idx >= 0) {
      if (pfds[jump_idx].revents & (POLLERR | POLLNVAL)) {
        break;
      }
      if ((pfds[jump_idx].revents & POLLHUP) && !(pfds[jump_idx].revents & POLLIN)) {
        break;
      }
    }
  }

  return NULL;
}

static void shin_jump_pump_destroy(ShinSshJumpPump *pump) {
  if (pump == NULL) return;
  atomic_store_explicit(&pump->stop, 1, memory_order_release);
  shin_signal_pipe(pump->wake_pipe[1]);
  if (pump->started) {
    (void)pthread_join(pump->thread, NULL);
    pump->started = 0;
  }
  if (pump->bridge_fd >= 0) {
    close(pump->bridge_fd);
    pump->bridge_fd = -1;
  }
  if (pump->wake_pipe[0] >= 0) {
    close(pump->wake_pipe[0]);
    pump->wake_pipe[0] = -1;
  }
  if (pump->wake_pipe[1] >= 0) {
    close(pump->wake_pipe[1]);
    pump->wake_pipe[1] = -1;
  }
  if (pump->fwd_channel != NULL && pump->jump_session != NULL) {
    pthread_mutex_lock(&pump->jump_session->mutex);
    if (!pump->jump_session->closed && pump->jump_session->session != NULL) {
      (void)libssh2_channel_close(pump->fwd_channel);
      (void)libssh2_channel_free(pump->fwd_channel);
    }
    pthread_mutex_unlock(&pump->jump_session->mutex);
    pump->fwd_channel = NULL;
  }
  if (pump->jump_session != NULL) {
    shin_ssh_session_release(pump->jump_session);
    pump->jump_session = NULL;
  }
  free(pump);
}

static int shin_open_jump_socket(
    ShinSshSession *jump,
    const char *target_host,
    int target_port,
    int64_t deadline_ms,
    ShinSshJumpPump **out_pump,
    ShinSshError *err) {
  *out_pump = NULL;
  if (jump == NULL || target_host == NULL || target_port <= 0 || target_port > 65535) {
    shin_set_err(err, SHIN_SSH_ERR_INVALID_ARG, "Invalid ProxyJump arguments");
    return -1;
  }

  shin_ssh_session_retain(jump);
  LIBSSH2_CHANNEL *fwd = NULL;
  pthread_mutex_lock(&jump->mutex);
  if (atomic_load_explicit(&jump->closing, memory_order_acquire) || jump->closed || jump->session == NULL) {
    pthread_mutex_unlock(&jump->mutex);
    shin_ssh_session_release(jump);
    shin_set_err(err, SHIN_SSH_ERR_IO, "Jump host session is closed");
    return -1;
  }

  for (;;) {
    fwd = libssh2_channel_direct_tcpip_ex(jump->session, target_host, target_port, "127.0.0.1", 0);
    if (fwd != NULL) {
      break;
    }
    int last_err = libssh2_session_last_errno(jump->session);
    if (last_err == LIBSSH2_ERROR_EAGAIN) {
      int wrc = shin_wait_socket_locked(jump, NULL, deadline_ms, 0);
      if (wrc != SHIN_SSH_OK) {
        pthread_mutex_unlock(&jump->mutex);
        shin_ssh_session_release(jump);
        shin_set_err(err, wrc, "Timed out opening ProxyJump direct-tcpip channel");
        return -1;
      }
      continue;
    }
    shin_set_libssh2_err(err, jump->session, last_err, "ProxyJump direct-tcpip failed");
    pthread_mutex_unlock(&jump->mutex);
    shin_ssh_session_release(jump);
    return -1;
  }
  pthread_mutex_unlock(&jump->mutex);

  int sv[2] = {-1, -1};
  if (socketpair(AF_UNIX, SOCK_STREAM, 0, sv) != 0) {
    shin_set_err(err, SHIN_SSH_ERR_IO, "socketpair failed for ProxyJump");
    pthread_mutex_lock(&jump->mutex);
    if (!jump->closed && jump->session != NULL) {
      (void)libssh2_channel_close(fwd);
      (void)libssh2_channel_free(fwd);
    }
    pthread_mutex_unlock(&jump->mutex);
    shin_ssh_session_release(jump);
    return -1;
  }
  if (shin_set_nonblock_cloexec(sv[0]) != 0 || shin_set_nonblock_cloexec(sv[1]) != 0) {
    close(sv[0]);
    close(sv[1]);
    shin_set_err(err, SHIN_SSH_ERR_IO, "fcntl failed on ProxyJump socketpair");
    pthread_mutex_lock(&jump->mutex);
    if (!jump->closed && jump->session != NULL) {
      (void)libssh2_channel_close(fwd);
      (void)libssh2_channel_free(fwd);
    }
    pthread_mutex_unlock(&jump->mutex);
    shin_ssh_session_release(jump);
    return -1;
  }
  shin_configure_socket_opts(sv[0], 0);
  shin_configure_socket_opts(sv[1], 0);

  ShinSshJumpPump *pump = (ShinSshJumpPump *)calloc(1, sizeof(ShinSshJumpPump));
  if (pump == NULL) {
    close(sv[0]);
    close(sv[1]);
    shin_set_err(err, SHIN_SSH_ERR_IO, "Out of memory allocating ProxyJump pump");
    pthread_mutex_lock(&jump->mutex);
    if (!jump->closed && jump->session != NULL) {
      (void)libssh2_channel_close(fwd);
      (void)libssh2_channel_free(fwd);
    }
    pthread_mutex_unlock(&jump->mutex);
    shin_ssh_session_release(jump);
    return -1;
  }

  /* Ownership of retained jump ref transfers to pump (released in shin_jump_pump_destroy). */
  pump->jump_session = jump;
  pump->fwd_channel = fwd;
  pump->bridge_fd = sv[1];
  pump->wake_pipe[0] = -1;
  pump->wake_pipe[1] = -1;
  atomic_init(&pump->stop, 0);

  if (shin_create_wake_pipe(pump->wake_pipe) != 0) {
    close(sv[0]);
    shin_jump_pump_destroy(pump);
    shin_set_err(err, SHIN_SSH_ERR_IO, "Failed to create ProxyJump wake pipe");
    return -1;
  }

  if (pthread_create(&pump->thread, NULL, shin_jump_pump_main, pump) != 0) {
    close(sv[0]);
    shin_jump_pump_destroy(pump);
    shin_set_err(err, SHIN_SSH_ERR_IO, "Failed to start ProxyJump pump thread");
    return -1;
  }
  pump->started = 1;
  *out_pump = pump;
  return sv[0];
}

static const char *shin_hostkey_type_name(int key_type, const unsigned char *raw_key, size_t raw_len, char *fallback_buf, size_t fallback_size) {
  switch (key_type) {
    case LIBSSH2_HOSTKEY_TYPE_ED25519:
      return "ssh-ed25519";
    case LIBSSH2_HOSTKEY_TYPE_ECDSA_256:
      return "ecdsa-sha2-nistp256";
    case LIBSSH2_HOSTKEY_TYPE_ECDSA_384:
      return "ecdsa-sha2-nistp384";
    case LIBSSH2_HOSTKEY_TYPE_ECDSA_521:
      return "ecdsa-sha2-nistp521";
    case LIBSSH2_HOSTKEY_TYPE_RSA:
      return "ssh-rsa";
    default:
      break;
  }
  if (raw_key != NULL && raw_len >= 4) {
    uint32_t alg_len = ((uint32_t)raw_key[0] << 24) |
                       ((uint32_t)raw_key[1] << 16) |
                       ((uint32_t)raw_key[2] << 8) |
                       (uint32_t)raw_key[3];
    if (alg_len > 0 && alg_len < fallback_size && (size_t)alg_len + 4 <= raw_len) {
      memcpy(fallback_buf, raw_key + 4, alg_len);
      fallback_buf[alg_len] = '\0';
      return fallback_buf;
    }
  }
  return "unknown";
}

ShinSshSession *shin_ssh_connect_and_handshake(
    const char *host,
    int port,
    int64_t timeout_ms,
    ShinSshSession *jump_session,
    ShinHostKeyVerifyFn hostkey_cb,
    void *hostkey_ctx,
    ShinSshError *err) {
  if (shin_ssh_global_init() != 0) {
    shin_set_err(err, SHIN_SSH_ERR_IO, "libssh2_init failed");
    return NULL;
  }
  if (host == NULL || host[0] == '\0' || port <= 0 || port > 65535 || hostkey_cb == NULL) {
    shin_set_err(err, SHIN_SSH_ERR_INVALID_ARG, "Invalid connect arguments");
    return NULL;
  }

  int64_t deadline_ms = shin_deadline_from_timeout(timeout_ms);
  ShinSshJumpPump *jump_pump = NULL;
  int sock = -1;

  if (jump_session != NULL) {
    sock = shin_open_jump_socket(jump_session, host, port, deadline_ms, &jump_pump, err);
  } else {
    sock = shin_tcp_connect(host, port, deadline_ms, err);
  }
  if (sock < 0) {
    return NULL;
  }

  LIBSSH2_SESSION *session = libssh2_session_init();
  if (session == NULL) {
    close(sock);
    shin_jump_pump_destroy(jump_pump);
    shin_set_err(err, SHIN_SSH_ERR_IO, "libssh2_session_init failed");
    return NULL;
  }

  libssh2_session_set_blocking(session, 0);
  (void)libssh2_session_flag(session, LIBSSH2_FLAG_SIGPIPE, 0);

  int rc = 0;
  for (;;) {
    rc = libssh2_session_handshake(session, sock);
    if (rc == 0) {
      break;
    }
    if (rc == LIBSSH2_ERROR_EAGAIN) {
      int wrc = shin_wait_raw_socket(session, sock, deadline_ms);
      if (wrc != SHIN_SSH_OK) {
        shin_set_err(err, wrc, "SSH handshake timed out");
        libssh2_session_free(session);
        close(sock);
        shin_jump_pump_destroy(jump_pump);
        return NULL;
      }
      continue;
    }
    shin_set_libssh2_err(err, session, rc, "SSH handshake failed");
    libssh2_session_free(session);
    close(sock);
    shin_jump_pump_destroy(jump_pump);
    return NULL;
  }

  size_t raw_key_len = 0;
  int key_type = LIBSSH2_HOSTKEY_TYPE_UNKNOWN;
  const char *raw_key = libssh2_session_hostkey(session, &raw_key_len, &key_type);
  if (raw_key == NULL || raw_key_len == 0) {
    shin_set_err(err, SHIN_SSH_ERR_IO, "Server did not present a host key");
    (void)libssh2_session_disconnect(session, "Missing host key");
    libssh2_session_free(session);
    close(sock);
    shin_jump_pump_destroy(jump_pump);
    return NULL;
  }

  char fingerprint[64];
  if (shin_ssh_sha256_fingerprint((const unsigned char *)raw_key, raw_key_len, fingerprint, sizeof(fingerprint)) != SHIN_SSH_OK) {
    shin_set_err(err, SHIN_SSH_ERR_IO, "Failed to hash server host key");
    (void)libssh2_session_disconnect(session, "Host key hash failure");
    libssh2_session_free(session);
    close(sock);
    shin_jump_pump_destroy(jump_pump);
    return NULL;
  }

  char fallback_alg[64];
  const char *alg_name = shin_hostkey_type_name(
      key_type, (const unsigned char *)raw_key, raw_key_len, fallback_alg, sizeof(fallback_alg));

  int accepted = hostkey_cb(alg_name, fingerprint, (const unsigned char *)raw_key, raw_key_len, hostkey_ctx);
  if (accepted != 1) {
    if (accepted == 0) {
      shin_set_err(err, SHIN_SSH_ERR_HOSTKEY_REJECTED, "Host key rejected by verifier");
    } else {
      shin_set_err(err, SHIN_SSH_ERR_HOSTKEY_REJECTED, "Host key verification aborted");
    }
    (void)libssh2_session_disconnect(session, "Host key not trusted");
    libssh2_session_free(session);
    close(sock);
    shin_jump_pump_destroy(jump_pump);
    return NULL;
  }

  ShinSshSession *wrapper = (ShinSshSession *)calloc(1, sizeof(ShinSshSession));
  if (wrapper == NULL) {
    (void)libssh2_session_disconnect(session, "Out of memory");
    libssh2_session_free(session);
    close(sock);
    shin_jump_pump_destroy(jump_pump);
    shin_set_err(err, SHIN_SSH_ERR_IO, "Out of memory allocating session");
    return NULL;
  }
  if (shin_create_wake_pipe(wrapper->wake_pipe) != 0) {
    free(wrapper);
    (void)libssh2_session_disconnect(session, "Wake pipe init failure");
    libssh2_session_free(session);
    close(sock);
    shin_jump_pump_destroy(jump_pump);
    shin_set_err(err, SHIN_SSH_ERR_IO, "Failed creating session wake pipe");
    return NULL;
  }
  pthread_mutex_init(&wrapper->mutex, NULL);
  atomic_init(&wrapper->refcount, 1);
  atomic_init(&wrapper->closing, 0);
  wrapper->session = session;
  wrapper->sock = sock;
  wrapper->closed = 0;
  wrapper->jump_pump = jump_pump;
  return wrapper;
}

int shin_ssh_auth_password(
    ShinSshSession *sess,
    const char *username,
    const unsigned char *password,
    size_t password_len,
    int64_t timeout_ms,
    ShinSshError *err) {
  if (sess == NULL || username == NULL || password == NULL) {
    shin_set_err(err, SHIN_SSH_ERR_INVALID_ARG, "Invalid password auth arguments");
    return SHIN_SSH_ERR_INVALID_ARG;
  }
  int64_t deadline_ms = shin_deadline_from_timeout(timeout_ms);
  shin_ssh_session_retain(sess);
  pthread_mutex_lock(&sess->mutex);
  if (atomic_load_explicit(&sess->closing, memory_order_acquire) || sess->closed || sess->session == NULL) {
    pthread_mutex_unlock(&sess->mutex);
    shin_ssh_session_release(sess);
    shin_set_err(err, SHIN_SSH_ERR_IO, "Session is closed");
    return SHIN_SSH_ERR_IO;
  }

  int rc = 0;
  for (;;) {
    rc = libssh2_userauth_password_ex(
        sess->session,
        username,
        (unsigned int)strlen(username),
        (const char *)password,
        (unsigned int)password_len,
        NULL);
    if (rc == 0) {
      pthread_mutex_unlock(&sess->mutex);
      shin_ssh_session_release(sess);
      return SHIN_SSH_OK;
    }
    if (rc == LIBSSH2_ERROR_EAGAIN) {
      int wrc = shin_wait_socket_locked(sess, NULL, deadline_ms, 0);
      if (wrc != SHIN_SSH_OK) {
        pthread_mutex_unlock(&sess->mutex);
        shin_ssh_session_release(sess);
        shin_set_err(err, wrc, "Password authentication timed out");
        return wrc;
      }
      continue;
    }
    shin_set_libssh2_err(err, sess->session, rc, "Password authentication failed");
    int mapped = err != NULL ? err->code : shin_map_libssh2_error(rc);
    pthread_mutex_unlock(&sess->mutex);
    shin_ssh_session_release(sess);
    return mapped;
  }
}

int shin_ssh_auth_private_key_pem(
    ShinSshSession *sess,
    const char *username,
    const unsigned char *pem,
    size_t pem_len,
    const unsigned char *passphrase,
    size_t passphrase_len,
    int64_t timeout_ms,
    ShinSshError *err) {
  if (sess == NULL || username == NULL || pem == NULL || pem_len == 0) {
    shin_set_err(err, SHIN_SSH_ERR_INVALID_ARG, "Invalid private key auth arguments");
    return SHIN_SSH_ERR_INVALID_ARG;
  }

  char *pass_cstr = NULL;
  if (passphrase != NULL && passphrase_len > 0) {
    pass_cstr = (char *)malloc(passphrase_len + 1);
    if (pass_cstr == NULL) {
      shin_set_err(err, SHIN_SSH_ERR_IO, "Out of memory copying passphrase");
      return SHIN_SSH_ERR_IO;
    }
    memcpy(pass_cstr, passphrase, passphrase_len);
    pass_cstr[passphrase_len] = '\0';
  }

  int64_t deadline_ms = shin_deadline_from_timeout(timeout_ms);
  shin_ssh_session_retain(sess);
  pthread_mutex_lock(&sess->mutex);
  if (atomic_load_explicit(&sess->closing, memory_order_acquire) || sess->closed || sess->session == NULL) {
    pthread_mutex_unlock(&sess->mutex);
    shin_ssh_session_release(sess);
    if (pass_cstr != NULL) {
      OPENSSL_cleanse(pass_cstr, passphrase_len + 1);
      free(pass_cstr);
    }
    shin_set_err(err, SHIN_SSH_ERR_IO, "Session is closed");
    return SHIN_SSH_ERR_IO;
  }

  int result = SHIN_SSH_OK;
  for (;;) {
    int rc = libssh2_userauth_publickey_frommemory(
        sess->session,
        username,
        strlen(username),
        NULL,
        0,
        (const char *)pem,
        pem_len,
        pass_cstr);
    if (rc == 0) {
      result = SHIN_SSH_OK;
      break;
    }
    if (rc == LIBSSH2_ERROR_EAGAIN) {
      int wrc = shin_wait_socket_locked(sess, NULL, deadline_ms, 0);
      if (wrc != SHIN_SSH_OK) {
        shin_set_err(err, wrc, "Private key authentication timed out");
        result = wrc;
        break;
      }
      continue;
    }
    shin_set_libssh2_err(err, sess->session, rc, "Private key authentication failed");
    result = err != NULL ? err->code : shin_map_libssh2_error(rc);
    break;
  }

  pthread_mutex_unlock(&sess->mutex);
  shin_ssh_session_release(sess);
  if (pass_cstr != NULL) {
    OPENSSL_cleanse(pass_cstr, passphrase_len + 1);
    free(pass_cstr);
  }
  return result;
}

typedef struct {
  ShinHardwareSignFn sign_cb;
  void *sign_ctx;
  int callback_failed;
} ShinHardwareSignAdapter;

static LIBSSH2_USERAUTH_PUBLICKEY_SIGN_FUNC(shin_libssh2_sign_trampoline) {
  (void)session;
  if (abstract == NULL || *abstract == NULL || sig == NULL || sig_len == NULL || data == NULL) {
    return -1;
  }
  ShinHardwareSignAdapter *adapter = (ShinHardwareSignAdapter *)(*abstract);
  unsigned char *allocated = NULL;
  size_t allocated_len = 0;
  int rc = adapter->sign_cb(data, data_len, &allocated, &allocated_len, adapter->sign_ctx);
  if (rc != 0 || allocated == NULL || allocated_len == 0) {
    free(allocated);
    adapter->callback_failed = 1;
    return -1;
  }
  *sig = allocated;
  *sig_len = allocated_len;
  return 0;
}

int shin_ssh_auth_hardware_key(
    ShinSshSession *sess,
    const char *username,
    const unsigned char *pubkey_blob,
    size_t pubkey_len,
    int64_t timeout_ms,
    ShinHardwareSignFn sign_cb,
    void *sign_ctx,
    ShinSshError *err) {
  if (sess == NULL || username == NULL || pubkey_blob == NULL || pubkey_len == 0 || sign_cb == NULL) {
    shin_set_err(err, SHIN_SSH_ERR_INVALID_ARG, "Invalid hardware key auth arguments");
    return SHIN_SSH_ERR_INVALID_ARG;
  }
  int64_t deadline_ms = shin_deadline_from_timeout(timeout_ms);
  shin_ssh_session_retain(sess);
  pthread_mutex_lock(&sess->mutex);
  if (atomic_load_explicit(&sess->closing, memory_order_acquire) || sess->closed || sess->session == NULL) {
    pthread_mutex_unlock(&sess->mutex);
    shin_ssh_session_release(sess);
    shin_set_err(err, SHIN_SSH_ERR_IO, "Session is closed");
    return SHIN_SSH_ERR_IO;
  }

  ShinHardwareSignAdapter adapter;
  adapter.sign_cb = sign_cb;
  adapter.sign_ctx = sign_ctx;
  adapter.callback_failed = 0;
  void *abstract_ptr = &adapter;

  int rc = 0;
  for (;;) {
    rc = libssh2_userauth_publickey(
        sess->session,
        username,
        pubkey_blob,
        pubkey_len,
        shin_libssh2_sign_trampoline,
        &abstract_ptr);
    if (rc == 0) {
      pthread_mutex_unlock(&sess->mutex);
      shin_ssh_session_release(sess);
      return SHIN_SSH_OK;
    }
    if (rc == LIBSSH2_ERROR_EAGAIN) {
      int wrc = shin_wait_socket_locked(sess, NULL, deadline_ms, 0);
      if (wrc != SHIN_SSH_OK) {
        pthread_mutex_unlock(&sess->mutex);
        shin_ssh_session_release(sess);
        shin_set_err(err, wrc, "Hardware key authentication timed out");
        return wrc;
      }
      continue;
    }
    if (adapter.callback_failed) {
      shin_set_err(err, SHIN_SSH_ERR_AUTH_FAILED, "Hardware signer callback failed");
      pthread_mutex_unlock(&sess->mutex);
      shin_ssh_session_release(sess);
      return SHIN_SSH_ERR_AUTH_FAILED;
    }
    shin_set_libssh2_err(err, sess->session, rc, "Hardware key authentication failed");
    int mapped = err != NULL ? err->code : shin_map_libssh2_error(rc);
    pthread_mutex_unlock(&sess->mutex);
    shin_ssh_session_release(sess);
    return mapped;
  }
}

int shin_ssh_session_is_alive(ShinSshSession *sess) {
  if (sess == NULL) return 0;
  if (atomic_load_explicit(&sess->closing, memory_order_acquire)) return 0;
  shin_ssh_session_retain(sess);
  pthread_mutex_lock(&sess->mutex);
  int alive = (!sess->closed && sess->session != NULL && sess->sock >= 0);
  if (alive) {
    struct pollfd pfd;
    pfd.fd = sess->sock;
    pfd.events = POLLIN;
    pfd.revents = 0;
    int prc = poll(&pfd, 1, 0);
    if (prc > 0 && (pfd.revents & (POLLERR | POLLHUP | POLLNVAL))) {
      alive = 0;
    }
  }
  pthread_mutex_unlock(&sess->mutex);
  shin_ssh_session_release(sess);
  return alive;
}

void shin_ssh_session_signal_close(ShinSshSession *sess) {
  if (sess == NULL) return;
  atomic_store_explicit(&sess->closing, 1, memory_order_release);
  shin_signal_pipe(sess->wake_pipe[1]);
}

void shin_ssh_session_close(ShinSshSession *sess) {
  if (sess == NULL) return;
  /* Signal wake pipe BEFORE acquiring mutex so any blocked poll() wakes in 0ms. */
  shin_ssh_session_signal_close(sess);

  pthread_mutex_lock(&sess->mutex);
  int was_closed = sess->closed;
  sess->closed = 1;
  LIBSSH2_SESSION *s = sess->session;
  sess->session = NULL;
  int fd = sess->sock;
  sess->sock = -1;
  ShinSshJumpPump *pump = sess->jump_pump;
  sess->jump_pump = NULL;

  if (s != NULL) {
    (void)libssh2_session_disconnect(s, "Client closing session");
    (void)libssh2_session_free(s);
  }
  if (fd >= 0) {
    close(fd);
  }
  pthread_mutex_unlock(&sess->mutex);

  shin_jump_pump_destroy(pump);
  if (!was_closed) {
    shin_ssh_session_release(sess);
  }
}

static LIBSSH2_CHANNEL *shin_open_session_channel_locked(ShinSshSession *sess, int64_t deadline_ms, ShinSshError *err) {
  for (;;) {
    LIBSSH2_CHANNEL *ch = libssh2_channel_open_session(sess->session);
    if (ch != NULL) {
      return ch;
    }
    int last_err = libssh2_session_last_errno(sess->session);
    if (last_err == LIBSSH2_ERROR_EAGAIN) {
      int wrc = shin_wait_socket_locked(sess, NULL, deadline_ms, 0);
      if (wrc != SHIN_SSH_OK) {
        shin_set_err(err, wrc, "Timed out opening SSH session channel");
        return NULL;
      }
      continue;
    }
    shin_set_libssh2_err(err, sess->session, last_err, "Failed to open SSH session channel");
    return NULL;
  }
}

int shin_ssh_exec(
    ShinSshSession *sess,
    const char *command,
    const unsigned char *stdin_data,
    size_t stdin_len,
    int64_t timeout_ms,
    int *out_exit_code,
    ShinByteBuf *out_stdout,
    ShinByteBuf *out_stderr,
    ShinSshError *err) {
  if (sess == NULL || command == NULL || out_exit_code == NULL || out_stdout == NULL || out_stderr == NULL) {
    shin_set_err(err, SHIN_SSH_ERR_INVALID_ARG, "Invalid exec arguments");
    return SHIN_SSH_ERR_INVALID_ARG;
  }
  memset(out_stdout, 0, sizeof(*out_stdout));
  memset(out_stderr, 0, sizeof(*out_stderr));
  *out_exit_code = -1;

  int64_t deadline_ms = shin_deadline_from_timeout(timeout_ms);
  shin_ssh_session_retain(sess);
  pthread_mutex_lock(&sess->mutex);
  if (atomic_load_explicit(&sess->closing, memory_order_acquire) || sess->closed || sess->session == NULL) {
    pthread_mutex_unlock(&sess->mutex);
    shin_ssh_session_release(sess);
    shin_set_err(err, SHIN_SSH_ERR_IO, "Session is closed");
    return SHIN_SSH_ERR_IO;
  }

  LIBSSH2_CHANNEL *ch = shin_open_session_channel_locked(sess, deadline_ms, err);
  if (ch == NULL) {
    pthread_mutex_unlock(&sess->mutex);
    shin_ssh_session_release(sess);
    return err != NULL ? err->code : SHIN_SSH_ERR_CHANNEL_FAILED;
  }

  int rc = 0;
  for (;;) {
    rc = libssh2_channel_exec(ch, command);
    if (rc == 0) break;
    if (rc == LIBSSH2_ERROR_EAGAIN) {
      int wrc = shin_wait_socket_locked(sess, NULL, deadline_ms, 0);
      if (wrc != SHIN_SSH_OK) {
        shin_set_err(err, wrc, "Timed out starting exec command");
        goto fail_channel;
      }
      continue;
    }
    shin_set_libssh2_err(err, sess->session, rc, "libssh2_channel_exec failed");
    goto fail_channel;
  }

  if (stdin_data != NULL && stdin_len > 0) {
    size_t off = 0;
    while (off < stdin_len) {
      ssize_t wn = libssh2_channel_write(ch, (const char *)(stdin_data + off), stdin_len - off);
      if (wn > 0) {
        off += (size_t)wn;
        continue;
      }
      if (wn == LIBSSH2_ERROR_EAGAIN) {
        int wrc = shin_wait_socket_locked(sess, NULL, deadline_ms, 0);
        if (wrc != SHIN_SSH_OK) {
          shin_set_err(err, wrc, "Timed out writing exec stdin");
          goto fail_channel;
        }
        continue;
      }
      shin_set_libssh2_err(err, sess->session, (int)wn, "Failed writing exec stdin");
      goto fail_channel;
    }
    for (;;) {
      int eof_rc = libssh2_channel_send_eof(ch);
      if (eof_rc == 0) break;
      if (eof_rc == LIBSSH2_ERROR_EAGAIN) {
        int wrc = shin_wait_socket_locked(sess, NULL, deadline_ms, 0);
        if (wrc != SHIN_SSH_OK) {
          shin_set_err(err, wrc, "Timed out sending exec EOF");
          goto fail_channel;
        }
        continue;
      }
      break;
    }
  }

  unsigned char chunk[8192];
  for (;;) {
    int read_any = 0;

    for (;;) {
      ssize_t n = libssh2_channel_read(ch, (char *)chunk, sizeof(chunk));
      if (n > 0) {
        if (shin_bytebuf_append(out_stdout, chunk, (size_t)n, SHIN_MAX_EXEC_BUF_BYTES) != SHIN_SSH_OK) {
          shin_set_err(err, SHIN_SSH_ERR_IO, "exec stdout exceeded buffer limit");
          goto fail_channel;
        }
        read_any = 1;
        continue;
      }
      if (n == LIBSSH2_ERROR_EAGAIN || n == 0) {
        break;
      }
      shin_set_libssh2_err(err, sess->session, (int)n, "Failed reading exec stdout");
      goto fail_channel;
    }

    for (;;) {
      ssize_t n = libssh2_channel_read_stderr(ch, (char *)chunk, sizeof(chunk));
      if (n > 0) {
        if (shin_bytebuf_append(out_stderr, chunk, (size_t)n, SHIN_MAX_EXEC_BUF_BYTES) != SHIN_SSH_OK) {
          shin_set_err(err, SHIN_SSH_ERR_IO, "exec stderr exceeded buffer limit");
          goto fail_channel;
        }
        read_any = 1;
        continue;
      }
      if (n == LIBSSH2_ERROR_EAGAIN || n == 0) {
        break;
      }
      shin_set_libssh2_err(err, sess->session, (int)n, "Failed reading exec stderr");
      goto fail_channel;
    }

    if (libssh2_channel_eof(ch)) {
      break;
    }
    if (!read_any) {
      int wrc = shin_wait_socket_locked(sess, NULL, deadline_ms, 0);
      if (wrc != SHIN_SSH_OK) {
        shin_set_err(err, wrc, "Timed out waiting for exec output");
        goto fail_channel;
      }
    }
  }

  for (;;) {
    rc = libssh2_channel_close(ch);
    if (rc == 0) break;
    if (rc == LIBSSH2_ERROR_EAGAIN) {
      if (shin_wait_socket_locked(sess, NULL, deadline_ms, 0) != SHIN_SSH_OK) break;
      continue;
    }
    break;
  }
  for (;;) {
    rc = libssh2_channel_wait_closed(ch);
    if (rc == 0) break;
    if (rc == LIBSSH2_ERROR_EAGAIN) {
      if (shin_wait_socket_locked(sess, NULL, deadline_ms, 0) != SHIN_SSH_OK) break;
      continue;
    }
    break;
  }

  *out_exit_code = libssh2_channel_get_exit_status(ch);
  (void)libssh2_channel_free(ch);
  pthread_mutex_unlock(&sess->mutex);
  shin_ssh_session_release(sess);
  return SHIN_SSH_OK;

fail_channel:
  if (!sess->closed && sess->session != NULL) {
    (void)libssh2_channel_close(ch);
    (void)libssh2_channel_free(ch);
  }
  pthread_mutex_unlock(&sess->mutex);
  shin_ssh_session_release(sess);
  shin_bytebuf_free(out_stdout);
  shin_bytebuf_free(out_stderr);
  return err != NULL ? err->code : SHIN_SSH_ERR_CHANNEL_FAILED;
}

static ShinSshChannel *shin_wrap_channel_locked(ShinSshSession *sess, LIBSSH2_CHANNEL *ch, ShinSshError *err) {
  ShinSshChannel *wrapper = (ShinSshChannel *)calloc(1, sizeof(ShinSshChannel));
  if (wrapper == NULL) {
    shin_set_err(err, SHIN_SSH_ERR_IO, "Out of memory allocating channel");
    return NULL;
  }
  if (shin_create_wake_pipe(wrapper->wake_pipe) != 0) {
    free(wrapper);
    shin_set_err(err, SHIN_SSH_ERR_IO, "Failed creating channel wake pipe");
    return NULL;
  }
  shin_ssh_session_retain(sess);
  wrapper->owner = sess;
  wrapper->channel = ch;
  atomic_init(&wrapper->closing, 0);
  wrapper->closed = 0;
  return wrapper;
}

ShinSshChannel *shin_ssh_open_shell(
    ShinSshSession *sess,
    int cols,
    int rows,
    const char *term,
    int64_t timeout_ms,
    ShinSshError *err) {
  if (sess == NULL || cols <= 0 || rows <= 0) {
    shin_set_err(err, SHIN_SSH_ERR_INVALID_ARG, "Invalid shell arguments");
    return NULL;
  }
  const char *term_name = (term != NULL && term[0] != '\0') ? term : "xterm-256color";
  int64_t deadline_ms = shin_deadline_from_timeout(timeout_ms);

  shin_ssh_session_retain(sess);
  pthread_mutex_lock(&sess->mutex);
  if (atomic_load_explicit(&sess->closing, memory_order_acquire) || sess->closed || sess->session == NULL) {
    pthread_mutex_unlock(&sess->mutex);
    shin_ssh_session_release(sess);
    shin_set_err(err, SHIN_SSH_ERR_IO, "Session is closed");
    return NULL;
  }

  LIBSSH2_CHANNEL *ch = shin_open_session_channel_locked(sess, deadline_ms, err);
  if (ch == NULL) {
    pthread_mutex_unlock(&sess->mutex);
    shin_ssh_session_release(sess);
    return NULL;
  }

  int rc = 0;
  for (;;) {
    rc = libssh2_channel_request_pty_ex(
        ch,
        term_name,
        (unsigned int)strlen(term_name),
        NULL,
        0,
        cols,
        rows,
        0,
        0);
    if (rc == 0) break;
    if (rc == LIBSSH2_ERROR_EAGAIN) {
      int wrc = shin_wait_socket_locked(sess, NULL, deadline_ms, 0);
      if (wrc != SHIN_SSH_OK) {
        shin_set_err(err, wrc, "Timed out requesting PTY");
        goto fail;
      }
      continue;
    }
    shin_set_libssh2_err(err, sess->session, rc, "PTY request failed");
    goto fail;
  }

  for (;;) {
    rc = libssh2_channel_shell(ch);
    if (rc == 0) break;
    if (rc == LIBSSH2_ERROR_EAGAIN) {
      int wrc = shin_wait_socket_locked(sess, NULL, deadline_ms, 0);
      if (wrc != SHIN_SSH_OK) {
        shin_set_err(err, wrc, "Timed out starting interactive shell");
        goto fail;
      }
      continue;
    }
    shin_set_libssh2_err(err, sess->session, rc, "Interactive shell startup failed");
    goto fail;
  }

  ShinSshChannel *wrapper = shin_wrap_channel_locked(sess, ch, err);
  if (wrapper == NULL) {
    goto fail;
  }
  pthread_mutex_unlock(&sess->mutex);
  shin_ssh_session_release(sess);
  return wrapper;

fail:
  if (!sess->closed && sess->session != NULL) {
    (void)libssh2_channel_close(ch);
    (void)libssh2_channel_free(ch);
  }
  pthread_mutex_unlock(&sess->mutex);
  shin_ssh_session_release(sess);
  return NULL;
}

ShinSshChannel *shin_ssh_open_direct_tcpip(
    ShinSshSession *sess,
    const char *host,
    int port,
    int64_t timeout_ms,
    ShinSshError *err) {
  if (sess == NULL || host == NULL || host[0] == '\0' || port <= 0 || port > 65535) {
    shin_set_err(err, SHIN_SSH_ERR_INVALID_ARG, "Invalid direct-tcpip arguments");
    return NULL;
  }
  int64_t deadline_ms = shin_deadline_from_timeout(timeout_ms);

  shin_ssh_session_retain(sess);
  pthread_mutex_lock(&sess->mutex);
  if (atomic_load_explicit(&sess->closing, memory_order_acquire) || sess->closed || sess->session == NULL) {
    pthread_mutex_unlock(&sess->mutex);
    shin_ssh_session_release(sess);
    shin_set_err(err, SHIN_SSH_ERR_IO, "Session is closed");
    return NULL;
  }

  LIBSSH2_CHANNEL *ch = NULL;
  for (;;) {
    ch = libssh2_channel_direct_tcpip_ex(sess->session, host, port, "127.0.0.1", 0);
    if (ch != NULL) break;
    int last_err = libssh2_session_last_errno(sess->session);
    if (last_err == LIBSSH2_ERROR_EAGAIN) {
      int wrc = shin_wait_socket_locked(sess, NULL, deadline_ms, 0);
      if (wrc != SHIN_SSH_OK) {
        shin_set_err(err, wrc, "Timed out opening direct-tcpip channel");
        pthread_mutex_unlock(&sess->mutex);
        shin_ssh_session_release(sess);
        return NULL;
      }
      continue;
    }
    shin_set_libssh2_err(err, sess->session, last_err, "direct-tcpip channel failed");
    pthread_mutex_unlock(&sess->mutex);
    shin_ssh_session_release(sess);
    return NULL;
  }

  ShinSshChannel *wrapper = shin_wrap_channel_locked(sess, ch, err);
  if (wrapper == NULL) {
    if (!sess->closed && sess->session != NULL) {
      (void)libssh2_channel_close(ch);
      (void)libssh2_channel_free(ch);
    }
    pthread_mutex_unlock(&sess->mutex);
    shin_ssh_session_release(sess);
    return NULL;
  }
  pthread_mutex_unlock(&sess->mutex);
  shin_ssh_session_release(sess);
  return wrapper;
}

int shin_ssh_channel_read(
    ShinSshChannel *ch,
    unsigned char *out_buf,
    size_t max_bytes,
    int64_t timeout_ms,
    size_t *out_read,
    ShinSshError *err) {
  if (ch == NULL || ch->owner == NULL || out_buf == NULL || max_bytes == 0 || out_read == NULL) {
    shin_set_err(err, SHIN_SSH_ERR_INVALID_ARG, "Invalid channel read arguments");
    return SHIN_SSH_ERR_INVALID_ARG;
  }
  *out_read = 0;
  int indefinite = (timeout_ms < 0) ? 1 : 0;
  int64_t deadline_ms = timeout_ms > 0 ? (shin_now_ms() + timeout_ms) : shin_now_ms();
  ShinSshSession *sess = ch->owner;

  pthread_mutex_lock(&sess->mutex);
  if (atomic_load_explicit(&ch->closing, memory_order_acquire) ||
      ch->closed ||
      ch->channel == NULL ||
      atomic_load_explicit(&sess->closing, memory_order_acquire) ||
      sess->closed ||
      sess->session == NULL) {
    pthread_mutex_unlock(&sess->mutex);
    shin_set_err(err, SHIN_SSH_ERR_CHANNEL_FAILED, "Channel or session is closed");
    return SHIN_SSH_ERR_CHANNEL_FAILED;
  }

  for (;;) {
    ssize_t n = libssh2_channel_read(ch->channel, (char *)out_buf, max_bytes);
    if (n > 0) {
      *out_read = (size_t)n;
      pthread_mutex_unlock(&sess->mutex);
      return SHIN_SSH_OK;
    }
    if (n == 0) {
      *out_read = 0;
      pthread_mutex_unlock(&sess->mutex);
      return SHIN_SSH_OK;
    }
    if (n == LIBSSH2_ERROR_EAGAIN) {
      if (!indefinite && (timeout_ms == 0 || shin_now_ms() >= deadline_ms)) {
        *out_read = 0;
        pthread_mutex_unlock(&sess->mutex);
        return SHIN_SSH_OK;
      }
      int wrc = shin_wait_socket_locked(sess, ch, deadline_ms, indefinite);
      if (wrc == SHIN_SSH_ERR_TIMEOUT) {
        *out_read = 0;
        pthread_mutex_unlock(&sess->mutex);
        return SHIN_SSH_OK;
      }
      if (wrc != SHIN_SSH_OK) {
        pthread_mutex_unlock(&sess->mutex);
        shin_set_err(err, wrc, "Channel read poll closed");
        return wrc;
      }
      continue;
    }
    shin_set_libssh2_err(err, sess->session, (int)n, "Channel read failed");
    int mapped = err != NULL ? err->code : shin_map_libssh2_error((int)n);
    pthread_mutex_unlock(&sess->mutex);
    return mapped;
  }
}

int shin_ssh_channel_write(
    ShinSshChannel *ch,
    const unsigned char *data,
    size_t data_len,
    int64_t timeout_ms,
    size_t *out_written,
    ShinSshError *err) {
  if (ch == NULL || ch->owner == NULL || out_written == NULL) {
    shin_set_err(err, SHIN_SSH_ERR_INVALID_ARG, "Invalid channel write arguments");
    return SHIN_SSH_ERR_INVALID_ARG;
  }
  *out_written = 0;
  if (data == NULL || data_len == 0) {
    return SHIN_SSH_OK;
  }
  int64_t deadline_ms = shin_deadline_from_timeout(timeout_ms);
  ShinSshSession *sess = ch->owner;

  pthread_mutex_lock(&sess->mutex);
  if (atomic_load_explicit(&ch->closing, memory_order_acquire) ||
      ch->closed ||
      ch->channel == NULL ||
      atomic_load_explicit(&sess->closing, memory_order_acquire) ||
      sess->closed ||
      sess->session == NULL) {
    pthread_mutex_unlock(&sess->mutex);
    shin_set_err(err, SHIN_SSH_ERR_CHANNEL_FAILED, "Channel or session is closed");
    return SHIN_SSH_ERR_CHANNEL_FAILED;
  }

  size_t off = 0;
  while (off < data_len) {
    ssize_t wn = libssh2_channel_write(ch->channel, (const char *)(data + off), data_len - off);
    if (wn > 0) {
      off += (size_t)wn;
      continue;
    }
    if (wn == LIBSSH2_ERROR_EAGAIN) {
      int wrc = shin_wait_socket_locked(sess, ch, deadline_ms, 0);
      if (wrc != SHIN_SSH_OK) {
        *out_written = off;
        pthread_mutex_unlock(&sess->mutex);
        shin_set_err(err, wrc, "Channel write timed out");
        return wrc;
      }
      continue;
    }
    *out_written = off;
    shin_set_libssh2_err(err, sess->session, (int)wn, "Channel write failed");
    int mapped = err != NULL ? err->code : shin_map_libssh2_error((int)wn);
    pthread_mutex_unlock(&sess->mutex);
    return mapped;
  }

  *out_written = off;
  pthread_mutex_unlock(&sess->mutex);
  return SHIN_SSH_OK;
}

int shin_ssh_channel_resize(
    ShinSshChannel *ch,
    int cols,
    int rows,
    int64_t timeout_ms,
    ShinSshError *err) {
  if (ch == NULL || ch->owner == NULL || cols <= 0 || rows <= 0) {
    shin_set_err(err, SHIN_SSH_ERR_INVALID_ARG, "Invalid resize arguments");
    return SHIN_SSH_ERR_INVALID_ARG;
  }
  int64_t deadline_ms = shin_deadline_from_timeout(timeout_ms);
  ShinSshSession *sess = ch->owner;

  pthread_mutex_lock(&sess->mutex);
  if (atomic_load_explicit(&ch->closing, memory_order_acquire) ||
      ch->closed ||
      ch->channel == NULL ||
      atomic_load_explicit(&sess->closing, memory_order_acquire) ||
      sess->closed ||
      sess->session == NULL) {
    pthread_mutex_unlock(&sess->mutex);
    shin_set_err(err, SHIN_SSH_ERR_CHANNEL_FAILED, "Channel or session is closed");
    return SHIN_SSH_ERR_CHANNEL_FAILED;
  }

  for (;;) {
    int rc = libssh2_channel_request_pty_size_ex(ch->channel, cols, rows, 0, 0);
    if (rc == 0) {
      pthread_mutex_unlock(&sess->mutex);
      return SHIN_SSH_OK;
    }
    if (rc == LIBSSH2_ERROR_EAGAIN) {
      int wrc = shin_wait_socket_locked(sess, ch, deadline_ms, 0);
      if (wrc != SHIN_SSH_OK) {
        pthread_mutex_unlock(&sess->mutex);
        shin_set_err(err, wrc, "PTY resize timed out");
        return wrc;
      }
      continue;
    }
    shin_set_libssh2_err(err, sess->session, rc, "PTY resize failed");
    int mapped = err != NULL ? err->code : shin_map_libssh2_error(rc);
    pthread_mutex_unlock(&sess->mutex);
    return mapped;
  }
}

int shin_ssh_channel_send_eof(ShinSshChannel *ch, int64_t timeout_ms, ShinSshError *err) {
  if (ch == NULL || ch->owner == NULL) {
    shin_set_err(err, SHIN_SSH_ERR_INVALID_ARG, "Invalid channel handle");
    return SHIN_SSH_ERR_INVALID_ARG;
  }
  int64_t deadline_ms = shin_deadline_from_timeout(timeout_ms);
  ShinSshSession *sess = ch->owner;

  pthread_mutex_lock(&sess->mutex);
  if (ch->closed || ch->channel == NULL || sess->closed || sess->session == NULL) {
    pthread_mutex_unlock(&sess->mutex);
    return SHIN_SSH_OK;
  }

  for (;;) {
    int rc = libssh2_channel_send_eof(ch->channel);
    if (rc == 0) {
      pthread_mutex_unlock(&sess->mutex);
      return SHIN_SSH_OK;
    }
    if (rc == LIBSSH2_ERROR_EAGAIN) {
      int wrc = shin_wait_socket_locked(sess, ch, deadline_ms, 0);
      if (wrc != SHIN_SSH_OK) {
        pthread_mutex_unlock(&sess->mutex);
        shin_set_err(err, wrc, "send_eof timed out");
        return wrc;
      }
      continue;
    }
    shin_set_libssh2_err(err, sess->session, rc, "send_eof failed");
    int mapped = err != NULL ? err->code : shin_map_libssh2_error(rc);
    pthread_mutex_unlock(&sess->mutex);
    return mapped;
  }
}

int shin_ssh_channel_is_eof(ShinSshChannel *ch) {
  if (ch == NULL || ch->owner == NULL) return 1;
  if (atomic_load_explicit(&ch->closing, memory_order_acquire)) return 1;
  ShinSshSession *sess = ch->owner;
  if (atomic_load_explicit(&sess->closing, memory_order_acquire)) return 1;
  pthread_mutex_lock(&sess->mutex);
  int eof = 1;
  if (!ch->closed && ch->channel != NULL && !sess->closed && sess->session != NULL) {
    eof = libssh2_channel_eof(ch->channel) != 0 ? 1 : 0;
  }
  pthread_mutex_unlock(&sess->mutex);
  return eof;
}

void shin_ssh_channel_signal_close(ShinSshChannel *ch) {
  if (ch == NULL) return;
  atomic_store_explicit(&ch->closing, 1, memory_order_release);
  shin_signal_pipe(ch->wake_pipe[1]);
}

void shin_ssh_channel_close(ShinSshChannel *ch) {
  if (ch == NULL) return;
  shin_ssh_channel_signal_close(ch);
  ShinSshSession *sess = ch->owner;
  if (sess != NULL) {
    pthread_mutex_lock(&sess->mutex);
    if (!ch->closed && ch->channel != NULL && !sess->closed && sess->session != NULL) {
      (void)libssh2_channel_close(ch->channel);
      (void)libssh2_channel_free(ch->channel);
    }
    ch->channel = NULL;
    ch->closed = 1;
    pthread_mutex_unlock(&sess->mutex);
    shin_ssh_session_release(sess);
  }
  if (ch->wake_pipe[0] >= 0) close(ch->wake_pipe[0]);
  if (ch->wake_pipe[1] >= 0) close(ch->wake_pipe[1]);
  free(ch);
}

ShinSshSftp *shin_ssh_sftp_open(ShinSshSession *sess, int64_t timeout_ms, ShinSshError *err) {
  if (sess == NULL) {
    shin_set_err(err, SHIN_SSH_ERR_INVALID_ARG, "Invalid session");
    return NULL;
  }
  int64_t deadline_ms = shin_deadline_from_timeout(timeout_ms);
  shin_ssh_session_retain(sess);
  pthread_mutex_lock(&sess->mutex);
  if (atomic_load_explicit(&sess->closing, memory_order_acquire) || sess->closed || sess->session == NULL) {
    pthread_mutex_unlock(&sess->mutex);
    shin_ssh_session_release(sess);
    shin_set_err(err, SHIN_SSH_ERR_IO, "Session is closed");
    return NULL;
  }

  LIBSSH2_SFTP *sftp = NULL;
  for (;;) {
    sftp = libssh2_sftp_init(sess->session);
    if (sftp != NULL) break;
    int last_err = libssh2_session_last_errno(sess->session);
    if (last_err == LIBSSH2_ERROR_EAGAIN) {
      int wrc = shin_wait_socket_locked(sess, NULL, deadline_ms, 0);
      if (wrc != SHIN_SSH_OK) {
        pthread_mutex_unlock(&sess->mutex);
        shin_ssh_session_release(sess);
        shin_set_err(err, wrc, "Timed out initializing SFTP subsystem");
        return NULL;
      }
      continue;
    }
    shin_set_libssh2_err(err, sess->session, last_err, "libssh2_sftp_init failed");
    pthread_mutex_unlock(&sess->mutex);
    shin_ssh_session_release(sess);
    return NULL;
  }

  ShinSshSftp *wrapper = (ShinSshSftp *)calloc(1, sizeof(ShinSshSftp));
  if (wrapper == NULL) {
    (void)libssh2_sftp_shutdown(sftp);
    pthread_mutex_unlock(&sess->mutex);
    shin_ssh_session_release(sess);
    shin_set_err(err, SHIN_SSH_ERR_IO, "Out of memory allocating SFTP handle");
    return NULL;
  }
  wrapper->wake_pipe[0] = -1;
  wrapper->wake_pipe[1] = -1;
  if (shin_create_wake_pipe(wrapper->wake_pipe) != 0) {
    free(wrapper);
    (void)libssh2_sftp_shutdown(sftp);
    pthread_mutex_unlock(&sess->mutex);
    shin_ssh_session_release(sess);
    shin_set_err(err, SHIN_SSH_ERR_IO, "Failed creating SFTP wake pipe");
    return NULL;
  }
  /* Transfer retained session refcount to wrapper->owner (released in shin_ssh_sftp_release). */
  wrapper->owner = sess;
  wrapper->sftp = sftp;
  atomic_init(&wrapper->refcount, 1);
  atomic_init(&wrapper->closing, 0);
  wrapper->closed = 0;
  pthread_mutex_unlock(&sess->mutex);
  return wrapper;
}

static void shin_ssh_sftp_retain(ShinSshSftp *sftp) {
  if (sftp == NULL) return;
  atomic_fetch_add_explicit(&sftp->refcount, 1, memory_order_relaxed);
}

static void shin_ssh_sftp_release(ShinSshSftp *sftp) {
  if (sftp == NULL) return;
  if (atomic_fetch_sub_explicit(&sftp->refcount, 1, memory_order_acq_rel) == 1) {
    ShinSshSession *sess = sftp->owner;
    if (sess != NULL) {
      pthread_mutex_lock(&sess->mutex);
      if (!sftp->closed && sftp->sftp != NULL && !sess->closed && sess->session != NULL) {
        int64_t deadline_ms = shin_deadline_from_timeout(2000LL);
        for (;;) {
          int rc = libssh2_sftp_shutdown(sftp->sftp);
          if (rc != LIBSSH2_ERROR_EAGAIN) break;
          if (shin_wait_socket_locked(sess, NULL, deadline_ms, 0) != SHIN_SSH_OK) break;
        }
      }
      sftp->sftp = NULL;
      sftp->closed = 1;
      pthread_mutex_unlock(&sess->mutex);
      shin_ssh_session_release(sess);
    }
    if (sftp->wake_pipe[0] >= 0) close(sftp->wake_pipe[0]);
    if (sftp->wake_pipe[1] >= 0) close(sftp->wake_pipe[1]);
    free(sftp);
  }
}

void shin_ssh_sftp_close(ShinSshSftp *sftp) {
  if (sftp == NULL) return;
  atomic_store_explicit(&sftp->closing, 1, memory_order_release);
  shin_signal_pipe(sftp->wake_pipe[1]);
  shin_ssh_sftp_release(sftp);
}

static void shin_fill_sftp_entry(ShinSftpEntryC *entry, const char *name, const LIBSSH2_SFTP_ATTRIBUTES *attrs) {
  entry->name = strdup(name != NULL ? name : "");
  entry->size = (attrs->flags & LIBSSH2_SFTP_ATTR_SIZE) ? (uint64_t)attrs->filesize : 0ULL;
  entry->permissions = (attrs->flags & LIBSSH2_SFTP_ATTR_PERMISSIONS) ? (uint32_t)attrs->permissions : 0U;
  entry->is_directory = (attrs->flags & LIBSSH2_SFTP_ATTR_PERMISSIONS) && LIBSSH2_SFTP_S_ISDIR(attrs->permissions) ? 1 : 0;
  entry->modified_epoch_seconds = (attrs->flags & LIBSSH2_SFTP_ATTR_ACMODTIME) ? (int64_t)attrs->mtime : 0LL;
}

static const char *shin_basename(const char *path) {
  const char *slash = strrchr(path, '/');
  if (slash == NULL) return path;
  if (slash[1] == '\0') return path;
  return slash + 1;
}

int shin_ssh_sftp_stat(
    ShinSshSftp *sftp,
    const char *path,
    int64_t timeout_ms,
    ShinSftpEntryC *out_entry,
    ShinSshError *err) {
  if (sftp == NULL || sftp->owner == NULL || path == NULL || out_entry == NULL) {
    shin_set_err(err, SHIN_SSH_ERR_INVALID_ARG, "Invalid sftp stat arguments");
    return SHIN_SSH_ERR_INVALID_ARG;
  }
  memset(out_entry, 0, sizeof(*out_entry));
  int64_t deadline_ms = shin_deadline_from_timeout(timeout_ms);
  ShinSshSession *sess = sftp->owner;

  pthread_mutex_lock(&sess->mutex);
  if (atomic_load_explicit(&sftp->closing, memory_order_acquire) || sftp->closed || sftp->sftp == NULL || sess->closed || sess->session == NULL) {
    pthread_mutex_unlock(&sess->mutex);
    shin_set_err(err, SHIN_SSH_ERR_CHANNEL_FAILED, "SFTP session is closed");
    return SHIN_SSH_ERR_CHANNEL_FAILED;
  }

  LIBSSH2_SFTP_ATTRIBUTES attrs;
  memset(&attrs, 0, sizeof(attrs));
  for (;;) {
    int rc = libssh2_sftp_stat_ex(sftp->sftp, path, (unsigned int)strlen(path), LIBSSH2_SFTP_STAT, &attrs);
    if (rc == 0) {
      shin_fill_sftp_entry(out_entry, shin_basename(path), &attrs);
      pthread_mutex_unlock(&sess->mutex);
      return out_entry->name != NULL ? SHIN_SSH_OK : SHIN_SSH_ERR_IO;
    }
    if (rc == LIBSSH2_ERROR_EAGAIN) {
      int wrc = shin_wait_socket_locked(sess, NULL, deadline_ms, 0);
      if (wrc != SHIN_SSH_OK) {
        pthread_mutex_unlock(&sess->mutex);
        shin_set_err(err, wrc, "SFTP stat timed out");
        return wrc;
      }
      continue;
    }
    shin_set_libssh2_err(err, sess->session, rc, "SFTP stat failed");
    int mapped = err != NULL ? err->code : shin_map_libssh2_error(rc);
    pthread_mutex_unlock(&sess->mutex);
    return mapped;
  }
}

int shin_ssh_sftp_list_dir(
    ShinSshSftp *sftp,
    const char *path,
    int64_t timeout_ms,
    ShinSftpEntryListC *out_list,
    ShinSshError *err) {
  if (sftp == NULL || sftp->owner == NULL || path == NULL || out_list == NULL) {
    shin_set_err(err, SHIN_SSH_ERR_INVALID_ARG, "Invalid sftp listDir arguments");
    return SHIN_SSH_ERR_INVALID_ARG;
  }
  memset(out_list, 0, sizeof(*out_list));
  int64_t deadline_ms = shin_deadline_from_timeout(timeout_ms);
  ShinSshSession *sess = sftp->owner;

  pthread_mutex_lock(&sess->mutex);
  if (atomic_load_explicit(&sftp->closing, memory_order_acquire) || sftp->closed || sftp->sftp == NULL || sess->closed || sess->session == NULL) {
    pthread_mutex_unlock(&sess->mutex);
    shin_set_err(err, SHIN_SSH_ERR_CHANNEL_FAILED, "SFTP session is closed");
    return SHIN_SSH_ERR_CHANNEL_FAILED;
  }

  LIBSSH2_SFTP_HANDLE *dir = NULL;
  for (;;) {
    dir = libssh2_sftp_opendir(sftp->sftp, path);
    if (dir != NULL) break;
    int last_err = libssh2_session_last_errno(sess->session);
    if (last_err == LIBSSH2_ERROR_EAGAIN) {
      int wrc = shin_wait_socket_locked(sess, NULL, deadline_ms, 0);
      if (wrc != SHIN_SSH_OK) {
        pthread_mutex_unlock(&sess->mutex);
        shin_set_err(err, wrc, "SFTP opendir timed out");
        return wrc;
      }
      continue;
    }
    shin_set_libssh2_err(err, sess->session, last_err, "SFTP opendir failed");
    int mapped = err != NULL ? err->code : shin_map_libssh2_error(last_err);
    pthread_mutex_unlock(&sess->mutex);
    return mapped;
  }

  char name_buf[1024];
  for (;;) {
    LIBSSH2_SFTP_ATTRIBUTES attrs;
    memset(&attrs, 0, sizeof(attrs));
    int rc = libssh2_sftp_readdir_ex(dir, name_buf, sizeof(name_buf) - 1, NULL, 0, &attrs);
    if (rc > 0) {
      name_buf[rc] = '\0';
      if (strcmp(name_buf, ".") == 0 || strcmp(name_buf, "..") == 0) {
        continue;
      }
      ShinSftpEntryC entry;
      shin_fill_sftp_entry(&entry, name_buf, &attrs);
      if (entry.name == NULL || shin_sftp_list_push(out_list, &entry) != SHIN_SSH_OK) {
        free(entry.name);
        if (!sess->closed && sess->session != NULL) (void)libssh2_sftp_closedir(dir);
        pthread_mutex_unlock(&sess->mutex);
        shin_sftp_list_free(out_list);
        shin_set_err(err, SHIN_SSH_ERR_IO, "Out of memory reading directory");
        return SHIN_SSH_ERR_IO;
      }
      continue;
    }
    if (rc == 0) {
      break;
    }
    if (rc == LIBSSH2_ERROR_EAGAIN) {
      int wrc = shin_wait_socket_locked(sess, NULL, deadline_ms, 0);
      if (wrc != SHIN_SSH_OK) {
        if (!sess->closed && sess->session != NULL) (void)libssh2_sftp_closedir(dir);
        pthread_mutex_unlock(&sess->mutex);
        shin_sftp_list_free(out_list);
        shin_set_err(err, wrc, "SFTP readdir timed out");
        return wrc;
      }
      continue;
    }
    shin_set_libssh2_err(err, sess->session, rc, "SFTP readdir failed");
    int mapped = err != NULL ? err->code : shin_map_libssh2_error(rc);
    if (!sess->closed && sess->session != NULL) (void)libssh2_sftp_closedir(dir);
    pthread_mutex_unlock(&sess->mutex);
    shin_sftp_list_free(out_list);
    return mapped;
  }

  for (;;) {
    int crc = libssh2_sftp_closedir(dir);
    if (crc != LIBSSH2_ERROR_EAGAIN) break;
    if (shin_wait_socket_locked(sess, NULL, deadline_ms, 0) != SHIN_SSH_OK) break;
  }
  pthread_mutex_unlock(&sess->mutex);
  return SHIN_SSH_OK;
}

int shin_ssh_sftp_read_file(
    ShinSshSftp *sftp,
    const char *path,
    int64_t timeout_ms,
    ShinByteBuf *out_data,
    ShinSshError *err) {
  if (sftp == NULL || sftp->owner == NULL || path == NULL || out_data == NULL) {
    shin_set_err(err, SHIN_SSH_ERR_INVALID_ARG, "Invalid sftp readFile arguments");
    return SHIN_SSH_ERR_INVALID_ARG;
  }
  memset(out_data, 0, sizeof(*out_data));
  int64_t deadline_ms = shin_deadline_from_timeout(timeout_ms);
  ShinSshSession *sess = sftp->owner;

  pthread_mutex_lock(&sess->mutex);
  if (atomic_load_explicit(&sftp->closing, memory_order_acquire) || sftp->closed || sftp->sftp == NULL || sess->closed || sess->session == NULL) {
    pthread_mutex_unlock(&sess->mutex);
    shin_set_err(err, SHIN_SSH_ERR_CHANNEL_FAILED, "SFTP session is closed");
    return SHIN_SSH_ERR_CHANNEL_FAILED;
  }

  LIBSSH2_SFTP_HANDLE *fh = NULL;
  for (;;) {
    fh = libssh2_sftp_open(sftp->sftp, path, LIBSSH2_FXF_READ, 0);
    if (fh != NULL) break;
    int last_err = libssh2_session_last_errno(sess->session);
    if (last_err == LIBSSH2_ERROR_EAGAIN) {
      int wrc = shin_wait_socket_locked(sess, NULL, deadline_ms, 0);
      if (wrc != SHIN_SSH_OK) {
        pthread_mutex_unlock(&sess->mutex);
        shin_set_err(err, wrc, "SFTP open for read timed out");
        return wrc;
      }
      continue;
    }
    shin_set_libssh2_err(err, sess->session, last_err, "SFTP open for read failed");
    int mapped = err != NULL ? err->code : shin_map_libssh2_error(last_err);
    pthread_mutex_unlock(&sess->mutex);
    return mapped;
  }

  unsigned char chunk[16384];
  for (;;) {
    ssize_t n = libssh2_sftp_read(fh, (char *)chunk, sizeof(chunk));
    if (n > 0) {
      if (shin_bytebuf_append(out_data, chunk, (size_t)n, SHIN_MAX_SFTP_FILE_BYTES) != SHIN_SSH_OK) {
        if (!sess->closed && sess->session != NULL) (void)libssh2_sftp_close(fh);
        pthread_mutex_unlock(&sess->mutex);
        shin_bytebuf_free(out_data);
        shin_set_err(err, SHIN_SSH_ERR_IO, "SFTP file exceeded size limit");
        return SHIN_SSH_ERR_IO;
      }
      continue;
    }
    if (n == 0) {
      break;
    }
    if (n == LIBSSH2_ERROR_EAGAIN) {
      int wrc = shin_wait_socket_locked(sess, NULL, deadline_ms, 0);
      if (wrc != SHIN_SSH_OK) {
        if (!sess->closed && sess->session != NULL) (void)libssh2_sftp_close(fh);
        pthread_mutex_unlock(&sess->mutex);
        shin_bytebuf_free(out_data);
        shin_set_err(err, wrc, "SFTP read timed out");
        return wrc;
      }
      continue;
    }
    shin_set_libssh2_err(err, sess->session, (int)n, "SFTP read failed");
    int mapped = err != NULL ? err->code : shin_map_libssh2_error((int)n);
    if (!sess->closed && sess->session != NULL) (void)libssh2_sftp_close(fh);
    pthread_mutex_unlock(&sess->mutex);
    shin_bytebuf_free(out_data);
    return mapped;
  }

  for (;;) {
    int crc = libssh2_sftp_close(fh);
    if (crc != LIBSSH2_ERROR_EAGAIN) break;
    if (shin_wait_socket_locked(sess, NULL, deadline_ms, 0) != SHIN_SSH_OK) break;
  }
  pthread_mutex_unlock(&sess->mutex);
  return SHIN_SSH_OK;
}

int shin_ssh_sftp_write_file(
    ShinSshSftp *sftp,
    const char *path,
    const unsigned char *data,
    size_t data_len,
    int mode,
    int64_t timeout_ms,
    ShinSshError *err) {
  if (sftp == NULL || sftp->owner == NULL || path == NULL) {
    shin_set_err(err, SHIN_SSH_ERR_INVALID_ARG, "Invalid sftp writeFile arguments");
    return SHIN_SSH_ERR_INVALID_ARG;
  }
  int64_t deadline_ms = shin_deadline_from_timeout(timeout_ms);
  ShinSshSession *sess = sftp->owner;

  pthread_mutex_lock(&sess->mutex);
  if (atomic_load_explicit(&sftp->closing, memory_order_acquire) || sftp->closed || sftp->sftp == NULL || sess->closed || sess->session == NULL) {
    pthread_mutex_unlock(&sess->mutex);
    shin_set_err(err, SHIN_SSH_ERR_CHANNEL_FAILED, "SFTP session is closed");
    return SHIN_SSH_ERR_CHANNEL_FAILED;
  }

  LIBSSH2_SFTP_HANDLE *fh = NULL;
  unsigned long open_flags = LIBSSH2_FXF_WRITE | LIBSSH2_FXF_CREAT | LIBSSH2_FXF_TRUNC;
  for (;;) {
    fh = libssh2_sftp_open(sftp->sftp, path, open_flags, (long)mode);
    if (fh != NULL) break;
    int last_err = libssh2_session_last_errno(sess->session);
    if (last_err == LIBSSH2_ERROR_EAGAIN) {
      int wrc = shin_wait_socket_locked(sess, NULL, deadline_ms, 0);
      if (wrc != SHIN_SSH_OK) {
        pthread_mutex_unlock(&sess->mutex);
        shin_set_err(err, wrc, "SFTP open for write timed out");
        return wrc;
      }
      continue;
    }
    shin_set_libssh2_err(err, sess->session, last_err, "SFTP open for write failed");
    int mapped = err != NULL ? err->code : shin_map_libssh2_error(last_err);
    pthread_mutex_unlock(&sess->mutex);
    return mapped;
  }

  size_t off = 0;
  while (data != NULL && off < data_len) {
    ssize_t wn = libssh2_sftp_write(fh, (const char *)(data + off), data_len - off);
    if (wn > 0) {
      off += (size_t)wn;
      continue;
    }
    if (wn == LIBSSH2_ERROR_EAGAIN) {
      int wrc = shin_wait_socket_locked(sess, NULL, deadline_ms, 0);
      if (wrc != SHIN_SSH_OK) {
        if (!sess->closed && sess->session != NULL) (void)libssh2_sftp_close(fh);
        pthread_mutex_unlock(&sess->mutex);
        shin_set_err(err, wrc, "SFTP write timed out");
        return wrc;
      }
      continue;
    }
    shin_set_libssh2_err(err, sess->session, (int)wn, "SFTP write failed");
    int mapped = err != NULL ? err->code : shin_map_libssh2_error((int)wn);
    if (!sess->closed && sess->session != NULL) (void)libssh2_sftp_close(fh);
    pthread_mutex_unlock(&sess->mutex);
    return mapped;
  }

  for (;;) {
    int crc = libssh2_sftp_close(fh);
    if (crc != LIBSSH2_ERROR_EAGAIN) break;
    if (shin_wait_socket_locked(sess, NULL, deadline_ms, 0) != SHIN_SSH_OK) break;
  }
  pthread_mutex_unlock(&sess->mutex);
  return SHIN_SSH_OK;
}

int shin_ssh_sftp_mkdir(
    ShinSshSftp *sftp,
    const char *path,
    int mode,
    int64_t timeout_ms,
    ShinSshError *err) {
  if (sftp == NULL || sftp->owner == NULL || path == NULL) {
    shin_set_err(err, SHIN_SSH_ERR_INVALID_ARG, "Invalid sftp mkdir arguments");
    return SHIN_SSH_ERR_INVALID_ARG;
  }
  int64_t deadline_ms = shin_deadline_from_timeout(timeout_ms);
  ShinSshSession *sess = sftp->owner;

  pthread_mutex_lock(&sess->mutex);
  if (atomic_load_explicit(&sftp->closing, memory_order_acquire) || sftp->closed || sftp->sftp == NULL || sess->closed || sess->session == NULL) {
    pthread_mutex_unlock(&sess->mutex);
    shin_set_err(err, SHIN_SSH_ERR_CHANNEL_FAILED, "SFTP session is closed");
    return SHIN_SSH_ERR_CHANNEL_FAILED;
  }

  for (;;) {
    int rc = libssh2_sftp_mkdir_ex(sftp->sftp, path, (unsigned int)strlen(path), (long)mode);
    if (rc == 0) {
      pthread_mutex_unlock(&sess->mutex);
      return SHIN_SSH_OK;
    }
    if (rc == LIBSSH2_ERROR_EAGAIN) {
      int wrc = shin_wait_socket_locked(sess, NULL, deadline_ms, 0);
      if (wrc != SHIN_SSH_OK) {
        pthread_mutex_unlock(&sess->mutex);
        shin_set_err(err, wrc, "SFTP mkdir timed out");
        return wrc;
      }
      continue;
    }
    shin_set_libssh2_err(err, sess->session, rc, "SFTP mkdir failed");
    int mapped = err != NULL ? err->code : shin_map_libssh2_error(rc);
    pthread_mutex_unlock(&sess->mutex);
    return mapped;
  }
}

int shin_ssh_sftp_remove(
    ShinSshSftp *sftp,
    const char *path,
    int64_t timeout_ms,
    ShinSshError *err) {
  if (sftp == NULL || sftp->owner == NULL || path == NULL) {
    shin_set_err(err, SHIN_SSH_ERR_INVALID_ARG, "Invalid sftp remove arguments");
    return SHIN_SSH_ERR_INVALID_ARG;
  }
  int64_t deadline_ms = shin_deadline_from_timeout(timeout_ms);
  ShinSshSession *sess = sftp->owner;

  pthread_mutex_lock(&sess->mutex);
  if (atomic_load_explicit(&sftp->closing, memory_order_acquire) || sftp->closed || sftp->sftp == NULL || sess->closed || sess->session == NULL) {
    pthread_mutex_unlock(&sess->mutex);
    shin_set_err(err, SHIN_SSH_ERR_CHANNEL_FAILED, "SFTP session is closed");
    return SHIN_SSH_ERR_CHANNEL_FAILED;
  }

  int unlink_rc = 0;
  for (;;) {
    unlink_rc = libssh2_sftp_unlink_ex(sftp->sftp, path, (unsigned int)strlen(path));
    if (unlink_rc == 0) {
      pthread_mutex_unlock(&sess->mutex);
      return SHIN_SSH_OK;
    }
    if (unlink_rc == LIBSSH2_ERROR_EAGAIN) {
      int wrc = shin_wait_socket_locked(sess, NULL, deadline_ms, 0);
      if (wrc != SHIN_SSH_OK) {
        pthread_mutex_unlock(&sess->mutex);
        shin_set_err(err, wrc, "SFTP unlink timed out");
        return wrc;
      }
      continue;
    }
    break;
  }

  for (;;) {
    int rmdir_rc = libssh2_sftp_rmdir_ex(sftp->sftp, path, (unsigned int)strlen(path));
    if (rmdir_rc == 0) {
      pthread_mutex_unlock(&sess->mutex);
      return SHIN_SSH_OK;
    }
    if (rmdir_rc == LIBSSH2_ERROR_EAGAIN) {
      int wrc = shin_wait_socket_locked(sess, NULL, deadline_ms, 0);
      if (wrc != SHIN_SSH_OK) {
        pthread_mutex_unlock(&sess->mutex);
        shin_set_err(err, wrc, "SFTP rmdir timed out");
        return wrc;
      }
      continue;
    }
    shin_set_libssh2_err(err, sess->session, unlink_rc, "SFTP remove failed");
    int mapped = err != NULL ? err->code : shin_map_libssh2_error(unlink_rc);
    pthread_mutex_unlock(&sess->mutex);
    return mapped;
  }
}

int shin_ssh_sftp_rename(
    ShinSshSftp *sftp,
    const char *old_path,
    const char *new_path,
    int64_t timeout_ms,
    ShinSshError *err) {
  if (sftp == NULL || sftp->owner == NULL || old_path == NULL || new_path == NULL) {
    shin_set_err(err, SHIN_SSH_ERR_INVALID_ARG, "Invalid sftp rename arguments");
    return SHIN_SSH_ERR_INVALID_ARG;
  }
  int64_t deadline_ms = shin_deadline_from_timeout(timeout_ms);
  ShinSshSession *sess = sftp->owner;

  pthread_mutex_lock(&sess->mutex);
  if (atomic_load_explicit(&sftp->closing, memory_order_acquire) ||
      sftp->closed ||
      sftp->sftp == NULL ||
      sess->closed ||
      sess->session == NULL) {
    pthread_mutex_unlock(&sess->mutex);
    shin_set_err(err, SHIN_SSH_ERR_CHANNEL_FAILED, "SFTP session is closed");
    return SHIN_SSH_ERR_CHANNEL_FAILED;
  }

  size_t old_len = strlen(old_path);
  size_t new_len = strlen(new_path);

  /* Prefer OpenSSH POSIX rename extension for true atomic overwrite on SFTPv3. */
  int fallback_to_v3_rename = 0;
  for (;;) {
    int rc = libssh2_sftp_posix_rename_ex(sftp->sftp, old_path, old_len, new_path, new_len);
    if (rc == 0) {
      pthread_mutex_unlock(&sess->mutex);
      return SHIN_SSH_OK;
    }
    if (rc == LIBSSH2_ERROR_EAGAIN) {
      int wrc = shin_wait_socket_locked(sess, NULL, deadline_ms, 0);
      if (wrc != SHIN_SSH_OK) {
        pthread_mutex_unlock(&sess->mutex);
        shin_set_err(err, wrc, "SFTP posix-rename timed out");
        return wrc;
      }
      continue;
    }
    /* libssh2 1.11.1 quirk: returns positive LIBSSH2_FX_OP_UNSUPPORTED (8) directly when the
     * server did not advertise the OpenSSH POSIX rename extension, or LIBSSH2_ERROR_SFTP_PROTOCOL
     * with libssh2_sftp_last_error == LIBSSH2_FX_OP_UNSUPPORTED. Fall back ONLY on OP_UNSUPPORTED. */
    if (rc == (int)LIBSSH2_FX_OP_UNSUPPORTED ||
        (rc == LIBSSH2_ERROR_SFTP_PROTOCOL &&
         libssh2_sftp_last_error(sftp->sftp) == LIBSSH2_FX_OP_UNSUPPORTED)) {
      fallback_to_v3_rename = 1;
      break;
    }
    if (rc > 0) {
      if (err != NULL) {
        err->code = SHIN_SSH_ERR_CHANNEL_FAILED;
        snprintf(err->message, sizeof(err->message), "SFTP posix-rename failed (fx=%d)", rc);
      }
      pthread_mutex_unlock(&sess->mutex);
      return SHIN_SSH_ERR_CHANNEL_FAILED;
    }
    shin_set_libssh2_err(err, sess->session, rc, "SFTP posix-rename failed");
    int mapped = err != NULL ? err->code : shin_map_libssh2_error(rc);
    pthread_mutex_unlock(&sess->mutex);
    return mapped;
  }

  if (fallback_to_v3_rename) {
    long flags = LIBSSH2_SFTP_RENAME_OVERWRITE | LIBSSH2_SFTP_RENAME_ATOMIC | LIBSSH2_SFTP_RENAME_NATIVE;
    for (;;) {
      int rc = libssh2_sftp_rename_ex(
          sftp->sftp,
          old_path,
          (unsigned int)old_len,
          new_path,
          (unsigned int)new_len,
          flags);
      if (rc == 0) {
        pthread_mutex_unlock(&sess->mutex);
        return SHIN_SSH_OK;
      }
      if (rc == LIBSSH2_ERROR_EAGAIN) {
        int wrc = shin_wait_socket_locked(sess, NULL, deadline_ms, 0);
        if (wrc != SHIN_SSH_OK) {
          pthread_mutex_unlock(&sess->mutex);
          shin_set_err(err, wrc, "SFTP rename timed out");
          return wrc;
        }
        continue;
      }
      if (rc > 0) {
        if (err != NULL) {
          err->code = SHIN_SSH_ERR_CHANNEL_FAILED;
          snprintf(err->message, sizeof(err->message), "SFTP rename failed (fx=%d)", rc);
        }
        pthread_mutex_unlock(&sess->mutex);
        return SHIN_SSH_ERR_CHANNEL_FAILED;
      }
      shin_set_libssh2_err(err, sess->session, rc, "SFTP rename failed");
      int mapped = err != NULL ? err->code : shin_map_libssh2_error(rc);
      pthread_mutex_unlock(&sess->mutex);
      return mapped;
    }
  }

  pthread_mutex_unlock(&sess->mutex);
  shin_set_err(err, SHIN_SSH_ERR_CHANNEL_FAILED, "SFTP rename failed");
  return SHIN_SSH_ERR_CHANNEL_FAILED;
}

ShinSshSftpFile *shin_ssh_sftp_open_file(
    ShinSshSftp *sftp,
    const char *path,
    int open_mode,
    int permissions,
    int64_t timeout_ms,
    ShinSshError *err) {
  if (sftp == NULL || sftp->owner == NULL || path == NULL) {
    shin_set_err(err, SHIN_SSH_ERR_INVALID_ARG, "Invalid sftp openFile arguments");
    return NULL;
  }
  unsigned long open_flags = 0;
  long file_mode = 0;
  if (open_mode == SHIN_SFTP_OPEN_READ) {
    open_flags = LIBSSH2_FXF_READ;
    file_mode = 0;
  } else if (open_mode == SHIN_SFTP_OPEN_WRITE_TRUNCATE) {
    open_flags = LIBSSH2_FXF_WRITE | LIBSSH2_FXF_CREAT | LIBSSH2_FXF_TRUNC;
    file_mode = (long)permissions;
  } else {
    shin_set_err(err, SHIN_SSH_ERR_INVALID_ARG, "Unsupported sftp open mode");
    return NULL;
  }

  int64_t deadline_ms = shin_deadline_from_timeout(timeout_ms);
  ShinSshSession *sess = sftp->owner;

  pthread_mutex_lock(&sess->mutex);
  if (atomic_load_explicit(&sftp->closing, memory_order_acquire) ||
      sftp->closed ||
      sftp->sftp == NULL ||
      sess->closed ||
      sess->session == NULL) {
    pthread_mutex_unlock(&sess->mutex);
    shin_set_err(err, SHIN_SSH_ERR_CHANNEL_FAILED, "SFTP session is closed");
    return NULL;
  }

  LIBSSH2_SFTP_HANDLE *fh = NULL;
  for (;;) {
    fh = libssh2_sftp_open(sftp->sftp, path, open_flags, file_mode);
    if (fh != NULL) break;
    int last_err = libssh2_session_last_errno(sess->session);
    if (last_err == LIBSSH2_ERROR_EAGAIN) {
      int wrc = shin_wait_socket_locked(sess, NULL, deadline_ms, 0);
      if (wrc != SHIN_SSH_OK) {
        pthread_mutex_unlock(&sess->mutex);
        shin_set_err(err, wrc, "SFTP openFile timed out");
        return NULL;
      }
      if (atomic_load_explicit(&sftp->closing, memory_order_acquire) || sftp->closed || sftp->sftp == NULL) {
        pthread_mutex_unlock(&sess->mutex);
        shin_set_err(err, SHIN_SSH_ERR_CHANNEL_FAILED, "SFTP session is closed");
        return NULL;
      }
      continue;
    }
    shin_set_libssh2_err(err, sess->session, last_err, "SFTP openFile failed");
    pthread_mutex_unlock(&sess->mutex);
    return NULL;
  }

  ShinSshSftpFile *wrapper = (ShinSshSftpFile *)calloc(1, sizeof(ShinSshSftpFile));
  if (wrapper == NULL) {
    if (!sess->closed && sess->session != NULL) (void)libssh2_sftp_close(fh);
    pthread_mutex_unlock(&sess->mutex);
    shin_set_err(err, SHIN_SSH_ERR_IO, "Out of memory allocating SFTP file handle");
    return NULL;
  }
  if (shin_create_wake_pipe(wrapper->wake_pipe) != 0) {
    free(wrapper);
    if (!sess->closed && sess->session != NULL) (void)libssh2_sftp_close(fh);
    pthread_mutex_unlock(&sess->mutex);
    shin_set_err(err, SHIN_SSH_ERR_IO, "Failed creating SFTP file wake pipe");
    return NULL;
  }
  shin_ssh_session_retain(sess);
  shin_ssh_sftp_retain(sftp);
  wrapper->owner = sess;
  wrapper->sftp_owner = sftp;
  wrapper->handle = fh;
  atomic_init(&wrapper->closing, 0);
  wrapper->closed = 0;
  pthread_mutex_unlock(&sess->mutex);
  return wrapper;
}

int shin_ssh_sftp_file_read_chunk(
    ShinSshSftpFile *fh,
    unsigned char *out_buf,
    size_t max_bytes,
    int64_t timeout_ms,
    size_t *out_read,
    ShinSshError *err) {
  if (fh == NULL || fh->owner == NULL || out_buf == NULL || max_bytes == 0 || out_read == NULL) {
    shin_set_err(err, SHIN_SSH_ERR_INVALID_ARG, "Invalid sftp readChunk arguments");
    return SHIN_SSH_ERR_INVALID_ARG;
  }
  *out_read = 0;
  int64_t deadline_ms = shin_deadline_from_timeout(timeout_ms);
  ShinSshSession *sess = fh->owner;

  pthread_mutex_lock(&sess->mutex);
  if (atomic_load_explicit(&fh->closing, memory_order_acquire) ||
      fh->closed ||
      fh->handle == NULL ||
      fh->sftp_owner == NULL ||
      atomic_load_explicit(&fh->sftp_owner->closing, memory_order_acquire) ||
      fh->sftp_owner->closed ||
      fh->sftp_owner->sftp == NULL ||
      sess->closed ||
      sess->session == NULL) {
    pthread_mutex_unlock(&sess->mutex);
    shin_set_err(err, SHIN_SSH_ERR_CHANNEL_FAILED, "SFTP file handle is closed");
    return SHIN_SSH_ERR_CHANNEL_FAILED;
  }

  for (;;) {
    ssize_t n = libssh2_sftp_read(fh->handle, (char *)out_buf, max_bytes);
    if (n > 0) {
      *out_read = (size_t)n;
      pthread_mutex_unlock(&sess->mutex);
      return SHIN_SSH_OK;
    }
    if (n == 0) {
      *out_read = 0;
      pthread_mutex_unlock(&sess->mutex);
      return SHIN_SSH_OK;
    }
    if (n == LIBSSH2_ERROR_EAGAIN) {
      int wrc = shin_wait_sftp_file_locked(sess, fh, deadline_ms);
      if (wrc != SHIN_SSH_OK) {
        pthread_mutex_unlock(&sess->mutex);
        shin_set_err(err, wrc, "SFTP readChunk timed out or cancelled");
        return wrc;
      }
      continue;
    }
    shin_set_libssh2_err(err, sess->session, (int)n, "SFTP readChunk failed");
    int mapped = err != NULL ? err->code : shin_map_libssh2_error((int)n);
    pthread_mutex_unlock(&sess->mutex);
    return mapped;
  }
}

int shin_ssh_sftp_file_write_chunk(
    ShinSshSftpFile *fh,
    const unsigned char *data,
    size_t data_len,
    int64_t timeout_ms,
    ShinSshError *err) {
  if (fh == NULL || fh->owner == NULL || (data == NULL && data_len > 0)) {
    shin_set_err(err, SHIN_SSH_ERR_INVALID_ARG, "Invalid sftp writeChunk arguments");
    return SHIN_SSH_ERR_INVALID_ARG;
  }
  if (data_len == 0) return SHIN_SSH_OK;
  int64_t deadline_ms = shin_deadline_from_timeout(timeout_ms);
  ShinSshSession *sess = fh->owner;

  pthread_mutex_lock(&sess->mutex);
  if (atomic_load_explicit(&fh->closing, memory_order_acquire) ||
      fh->closed ||
      fh->handle == NULL ||
      fh->sftp_owner == NULL ||
      atomic_load_explicit(&fh->sftp_owner->closing, memory_order_acquire) ||
      fh->sftp_owner->closed ||
      fh->sftp_owner->sftp == NULL ||
      sess->closed ||
      sess->session == NULL) {
    pthread_mutex_unlock(&sess->mutex);
    shin_set_err(err, SHIN_SSH_ERR_CHANNEL_FAILED, "SFTP file handle is closed");
    return SHIN_SSH_ERR_CHANNEL_FAILED;
  }

  size_t off = 0;
  while (off < data_len) {
    ssize_t wn = libssh2_sftp_write(fh->handle, (const char *)(data + off), data_len - off);
    if (wn > 0) {
      off += (size_t)wn;
      continue;
    }
    if (wn == LIBSSH2_ERROR_EAGAIN) {
      int wrc = shin_wait_sftp_file_locked(sess, fh, deadline_ms);
      if (wrc != SHIN_SSH_OK) {
        pthread_mutex_unlock(&sess->mutex);
        shin_set_err(err, wrc, "SFTP writeChunk timed out or cancelled");
        return wrc;
      }
      continue;
    }
    shin_set_libssh2_err(err, sess->session, (int)wn, "SFTP writeChunk failed");
    int mapped = err != NULL ? err->code : shin_map_libssh2_error((int)wn);
    pthread_mutex_unlock(&sess->mutex);
    return mapped;
  }
  pthread_mutex_unlock(&sess->mutex);
  return SHIN_SSH_OK;
}

void shin_ssh_sftp_file_signal_close(ShinSshSftpFile *fh) {
  if (fh == NULL) return;
  atomic_store_explicit(&fh->closing, 1, memory_order_release);
  shin_signal_pipe(fh->wake_pipe[1]);
}

void shin_ssh_sftp_file_close(ShinSshSftpFile *fh) {
  if (fh == NULL) return;
  shin_ssh_sftp_file_signal_close(fh);
  ShinSshSession *sess = fh->owner;
  ShinSshSftp *sftp_owner = fh->sftp_owner;
  if (sess != NULL) {
    pthread_mutex_lock(&sess->mutex);
    /* Close LIBSSH2_SFTP_HANDLE while sftp_owner->sftp is still alive (even if sftp_owner->closing == 1). */
    if (!fh->closed &&
        fh->handle != NULL &&
        sftp_owner != NULL &&
        !sftp_owner->closed &&
        sftp_owner->sftp != NULL &&
        !sess->closed &&
        sess->session != NULL) {
      int64_t deadline_ms = shin_deadline_from_timeout(2000LL);
      for (;;) {
        int crc = libssh2_sftp_close(fh->handle);
        if (crc != LIBSSH2_ERROR_EAGAIN) break;
        if (shin_wait_socket_locked(sess, NULL, deadline_ms, 0) != SHIN_SSH_OK) break;
      }
    }
    fh->handle = NULL;
    fh->closed = 1;
    fh->sftp_owner = NULL;
    pthread_mutex_unlock(&sess->mutex);
    shin_ssh_sftp_release(sftp_owner);
    shin_ssh_session_release(sess);
  } else if (sftp_owner != NULL) {
    fh->sftp_owner = NULL;
    shin_ssh_sftp_release(sftp_owner);
  }
  if (fh->wake_pipe[0] >= 0) close(fh->wake_pipe[0]);
  if (fh->wake_pipe[1] >= 0) close(fh->wake_pipe[1]);
  free(fh);
}
