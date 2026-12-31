#pragma once

#include <atomic>
#include <cstddef>
#include <cstdint>
#include <string>
#include <vector>

namespace shin::screencodec {

struct UdpRecvResult {
  enum class Status {
    kOk = 0,
    kTimeout = 1,
    kClosed = 2,
    kError = 3,
  };

  Status status = Status::kError;
  std::vector<uint8_t> payload;
  std::string peer_host;
  int32_t peer_port = 0;
};

/**
 * Thread-safe, non-blocking IPv4/IPv6 UDP media socket managed via a handle table
 * with atomic reference counting + wake_pipe[2].
 *
 * - recvFrom(timeout_ms = -1) blocks in poll([sock, wake_fd], 2, -1) with 0 idle wakeups/sec.
 * - close(handle) wakes any blocked poll() in 0 ms via wake_pipe[1], is idempotent, and
 *   defers fd close + object destruction until all in-flight operations release their ref.
 */
class ScreenUdpSocketManager {
 public:
  static int64_t open(int32_t bind_port, bool prefer_ipv6);
  static int32_t localPort(int64_t handle);
  static bool setPeer(int64_t handle, const char *host, int32_t port);
  static int32_t sendTo(
      int64_t handle,
      const char *host,
      int32_t port,
      const uint8_t *data,
      size_t length);
  static UdpRecvResult recvFrom(int64_t handle, int32_t max_bytes, int32_t timeout_ms);
  static void close(int64_t handle);
};

}  // namespace shin::screencodec
