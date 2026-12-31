#ifndef SHIN_SSH_SESSION_H
#define SHIN_SSH_SESSION_H

#include <libssh2.h>
#include <libssh2_sftp.h>
#include <stddef.h>
#include <stdint.h>

#define SHIN_SSH_OK 0
#define SHIN_SSH_ERR_TIMEOUT -1
#define SHIN_SSH_ERR_UNREACHABLE -2
#define SHIN_SSH_ERR_HOSTKEY_REJECTED -3
#define SHIN_SSH_ERR_AUTH_FAILED -4
#define SHIN_SSH_ERR_CHANNEL_FAILED -5
#define SHIN_SSH_ERR_IO -6
#define SHIN_SSH_ERR_INVALID_ARG -7

typedef struct ShinSshSession ShinSshSession;
typedef struct ShinSshChannel ShinSshChannel;
typedef struct ShinSshSftp ShinSshSftp;
typedef struct ShinSshSftpFile ShinSshSftpFile;

#define SHIN_SFTP_OPEN_READ 0
#define SHIN_SFTP_OPEN_WRITE_TRUNCATE 1

typedef struct {
  int code;
  char message[256];
} ShinSshError;

typedef struct {
  unsigned char *data;
  size_t len;
  size_t cap;
} ShinByteBuf;

typedef struct {
  char *name;
  uint64_t size;
  int is_directory;
  uint32_t permissions;
  int64_t modified_epoch_seconds;
} ShinSftpEntryC;

typedef struct {
  ShinSftpEntryC *items;
  size_t count;
  size_t cap;
} ShinSftpEntryListC;

/* Return 1 to accept host key, 0 to reject, -1 if callback threw an exception. */
typedef int (*ShinHostKeyVerifyFn)(
    const char *key_type,
    const char *fingerprint_sha256,
    const unsigned char *raw_key,
    size_t raw_key_len,
    void *ctx);

/* Return 0 on success (malloc'd *out_sig), non-zero on failure. */
typedef int (*ShinHardwareSignFn)(
    const unsigned char *data,
    size_t data_len,
    unsigned char **out_sig,
    size_t *out_sig_len,
    void *ctx);

int shin_ssh_global_init(void);
const char *shin_ssh_libssh2_version(void);
const char *shin_ssh_openssl_version(void);

/* Formats "SHA256:<43-char-unpadded-base64>" into out_buf (size >= 64). */
int shin_ssh_sha256_fingerprint(
    const unsigned char *data,
    size_t len,
    char *out_buf,
    size_t out_buf_size);

void shin_bytebuf_free(ShinByteBuf *buf);
void shin_sftp_list_free(ShinSftpEntryListC *list);

ShinSshSession *shin_ssh_connect_and_handshake(
    const char *host,
    int port,
    int64_t timeout_ms,
    ShinSshSession *jump_session,
    ShinHostKeyVerifyFn hostkey_cb,
    void *hostkey_ctx,
    ShinSshError *err);

int shin_ssh_auth_password(
    ShinSshSession *sess,
    const char *username,
    const unsigned char *password,
    size_t password_len,
    int64_t timeout_ms,
    ShinSshError *err);

int shin_ssh_auth_private_key_pem(
    ShinSshSession *sess,
    const char *username,
    const unsigned char *pem,
    size_t pem_len,
    const unsigned char *passphrase,
    size_t passphrase_len,
    int64_t timeout_ms,
    ShinSshError *err);

int shin_ssh_auth_hardware_key(
    ShinSshSession *sess,
    const char *username,
    const unsigned char *pubkey_blob,
    size_t pubkey_len,
    int64_t timeout_ms,
    ShinHardwareSignFn sign_cb,
    void *sign_ctx,
    ShinSshError *err);

int shin_ssh_session_is_alive(ShinSshSession *sess);
void shin_ssh_session_signal_close(ShinSshSession *sess);
void shin_ssh_session_close(ShinSshSession *sess);

int shin_ssh_exec(
    ShinSshSession *sess,
    const char *command,
    const unsigned char *stdin_data,
    size_t stdin_len,
    int64_t timeout_ms,
    int *out_exit_code,
    ShinByteBuf *out_stdout,
    ShinByteBuf *out_stderr,
    ShinSshError *err);

ShinSshChannel *shin_ssh_open_shell(
    ShinSshSession *sess,
    int cols,
    int rows,
    const char *term,
    int64_t timeout_ms,
    ShinSshError *err);

ShinSshChannel *shin_ssh_open_direct_tcpip(
    ShinSshSession *sess,
    const char *host,
    int port,
    int64_t timeout_ms,
    ShinSshError *err);

int shin_ssh_channel_read(
    ShinSshChannel *ch,
    unsigned char *out_buf,
    size_t max_bytes,
    int64_t timeout_ms,
    size_t *out_read,
    ShinSshError *err);

int shin_ssh_channel_write(
    ShinSshChannel *ch,
    const unsigned char *data,
    size_t data_len,
    int64_t timeout_ms,
    size_t *out_written,
    ShinSshError *err);

int shin_ssh_channel_resize(
    ShinSshChannel *ch,
    int cols,
    int rows,
    int64_t timeout_ms,
    ShinSshError *err);

int shin_ssh_channel_send_eof(
    ShinSshChannel *ch,
    int64_t timeout_ms,
    ShinSshError *err);

int shin_ssh_channel_is_eof(ShinSshChannel *ch);
void shin_ssh_channel_signal_close(ShinSshChannel *ch);
void shin_ssh_channel_close(ShinSshChannel *ch);

ShinSshSftp *shin_ssh_sftp_open(
    ShinSshSession *sess,
    int64_t timeout_ms,
    ShinSshError *err);

void shin_ssh_sftp_close(ShinSshSftp *sftp);

int shin_ssh_sftp_stat(
    ShinSshSftp *sftp,
    const char *path,
    int64_t timeout_ms,
    ShinSftpEntryC *out_entry,
    ShinSshError *err);

int shin_ssh_sftp_list_dir(
    ShinSshSftp *sftp,
    const char *path,
    int64_t timeout_ms,
    ShinSftpEntryListC *out_list,
    ShinSshError *err);

int shin_ssh_sftp_read_file(
    ShinSshSftp *sftp,
    const char *path,
    int64_t timeout_ms,
    ShinByteBuf *out_data,
    ShinSshError *err);

int shin_ssh_sftp_write_file(
    ShinSshSftp *sftp,
    const char *path,
    const unsigned char *data,
    size_t data_len,
    int mode,
    int64_t timeout_ms,
    ShinSshError *err);

int shin_ssh_sftp_mkdir(
    ShinSshSftp *sftp,
    const char *path,
    int mode,
    int64_t timeout_ms,
    ShinSshError *err);

int shin_ssh_sftp_remove(
    ShinSshSftp *sftp,
    const char *path,
    int64_t timeout_ms,
    ShinSshError *err);

int shin_ssh_sftp_rename(
    ShinSshSftp *sftp,
    const char *old_path,
    const char *new_path,
    int64_t timeout_ms,
    ShinSshError *err);

ShinSshSftpFile *shin_ssh_sftp_open_file(
    ShinSshSftp *sftp,
    const char *path,
    int open_mode,
    int permissions,
    int64_t timeout_ms,
    ShinSshError *err);

int shin_ssh_sftp_file_read_chunk(
    ShinSshSftpFile *fh,
    unsigned char *out_buf,
    size_t max_bytes,
    int64_t timeout_ms,
    size_t *out_read,
    ShinSshError *err);

int shin_ssh_sftp_file_write_chunk(
    ShinSshSftpFile *fh,
    const unsigned char *data,
    size_t data_len,
    int64_t timeout_ms,
    ShinSshError *err);

void shin_ssh_sftp_file_signal_close(ShinSshSftpFile *fh);
void shin_ssh_sftp_file_close(ShinSshSftpFile *fh);

#endif /* SHIN_SSH_SESSION_H */
