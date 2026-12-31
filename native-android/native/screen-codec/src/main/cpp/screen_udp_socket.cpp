#include "screen_udp_socket.hpp"

#include <arpa/inet.h>
#include <errno.h>
#include <fcntl.h>
#include <netdb.h>
#include <netinet/in.h>
#include <poll.h>
#include <sys/socket.h>
#include <sys/types.h>
#include <time.h>
#include <unistd.h>

#include <algorithm>
#include <climits>
#include <cstdio>
#include <cstring>
#include <mutex>
#include <unordered_map>

namespace shin::screencodec {
namespace {

constexpr int32_t kMaxDatagramAllocBytes = 65536;
constexpr int kSocketBufBytes = 512 * 1024;

int64_t monotonicMs() {
  struct timespec ts{};
  if (clock_gettime(CLOCK_MONOTONIC, &ts) != 0) {
    return 0;
  }
  return static_cast<int64_t>(ts.tv_sec) * 1000LL + static_cast<int64_t>(ts.tv_nsec) / 1000000LL;
}

bool setNonblockCloexec(int fd) {
  const int flags = fcntl(fd, F_GETFL, 0);
  if (flags < 0 || fcntl(fd, F_SETFL, flags | O_NONBLOCK) < 0) {
    return false;
  }
  const int fdflags = fcntl(fd, F_GETFD, 0);
  if (fdflags >= 0) {
    (void)fcntl(fd, F_SETFD, fdflags | FD_CLOEXEC);
  }
  return true;
}

bool createWakePipe(int fds[2]) {
  fds[0] = -1;
  fds[1] = -1;
  if (pipe2(fds, O_NONBLOCK | O_CLOEXEC) == 0) {
    return true;
  }
  if (pipe(fds) != 0) {
    return false;
  }
  if (!setNonblockCloexec(fds[0]) || !setNonblockCloexec(fds[1])) {
    ::close(fds[0]);
    ::close(fds[1]);
    fds[0] = -1;
    fds[1] = -1;
    return false;
  }
  return true;
}

void signalWakePipe(int write_fd) {
  if (write_fd < 0) {
    return;
  }
  const uint8_t byte = 1;
  const ssize_t ignored = ::write(write_fd, &byte, 1);
  (void)ignored;
}

struct ScreenUdpSocket {
  std::atomic<int> refcount{1};
  std::atomic<bool> closing{false};
  int sock_fd = -1;
  int wake_pipe[2] = {-1, -1};
  int address_family = AF_INET;
  bool dual_stack = false;
  uint16_t bound_port = 0;

  std::mutex peer_mutex;
  bool has_cached_peer = false;
  std::string cached_peer_host;
  int32_t cached_peer_port = 0;
  struct sockaddr_storage cached_peer_addr{};
  socklen_t cached_peer_len = 0;

  ~ScreenUdpSocket() {
    if (sock_fd >= 0) {
      ::close(sock_fd);
      sock_fd = -1;
    }
    if (wake_pipe[0] >= 0) {
      ::close(wake_pipe[0]);
      wake_pipe[0] = -1;
    }
    if (wake_pipe[1] >= 0) {
      ::close(wake_pipe[1]);
      wake_pipe[1] = -1;
    }
  }

  void retain() { refcount.fetch_add(1, std::memory_order_relaxed); }

  void release() {
    if (refcount.fetch_sub(1, std::memory_order_acq_rel) == 1) {
      delete this;
    }
  }
};

struct SocketTable {
  std::mutex mutex;
  int64_t next_id = 1;
  std::unordered_map<int64_t, ScreenUdpSocket *> map;
};

SocketTable &socketTable() {
  static SocketTable *table = new SocketTable();
  return *table;
}

ScreenUdpSocket *retainSocket(int64_t handle) {
  if (handle <= 0) {
    return nullptr;
  }
  auto &table = socketTable();
  std::lock_guard<std::mutex> lock(table.mutex);
  const auto it = table.map.find(handle);
  if (it == table.map.end() || it->second == nullptr) {
    return nullptr;
  }
  it->second->retain();
  return it->second;
}

std::string stripIpv6Brackets(const char *host) {
  if (host == nullptr) {
    return {};
  }
  const size_t len = std::strlen(host);
  if (len >= 2 && host[0] == '[' && host[len - 1] == ']') {
    return std::string(host + 1, len - 2);
  }
  return std::string(host, len);
}

bool resolveTargetAddr(
    const ScreenUdpSocket &sock,
    const char *raw_host,
    int32_t port,
    struct sockaddr_storage &out_addr,
    socklen_t &out_len) {
  if (raw_host == nullptr || raw_host[0] == '\0' || port <= 0 || port > 65535) {
    return false;
  }
  const std::string normalized = stripIpv6Brackets(raw_host);
  if (normalized.empty()) {
    return false;
  }
  const char *host = normalized.c_str();
  std::memset(&out_addr, 0, sizeof(out_addr));

  // Fast path 1: IPv4 numeric literal.
  struct in_addr v4{};
  if (inet_pton(AF_INET, host, &v4) == 1) {
    if (sock.address_family == AF_INET) {
      auto *sin = reinterpret_cast<struct sockaddr_in *>(&out_addr);
      sin->sin_family = AF_INET;
      sin->sin_port = htons(static_cast<uint16_t>(port));
      sin->sin_addr = v4;
      out_len = static_cast<socklen_t>(sizeof(*sin));
      return true;
    }
    if (sock.address_family == AF_INET6 && sock.dual_stack) {
      auto *sin6 = reinterpret_cast<struct sockaddr_in6 *>(&out_addr);
      sin6->sin6_family = AF_INET6;
      sin6->sin6_port = htons(static_cast<uint16_t>(port));
      sin6->sin6_addr.s6_addr[10] = 0xFF;
      sin6->sin6_addr.s6_addr[11] = 0xFF;
      std::memcpy(&sin6->sin6_addr.s6_addr[12], &v4, 4);
      out_len = static_cast<socklen_t>(sizeof(*sin6));
      return true;
    }
    return false;
  }

  // Fast path 2: IPv6 numeric literal.
  struct in6_addr v6{};
  if (inet_pton(AF_INET6, host, &v6) == 1) {
    if (sock.address_family != AF_INET6) {
      return false;
    }
    auto *sin6 = reinterpret_cast<struct sockaddr_in6 *>(&out_addr);
    sin6->sin6_family = AF_INET6;
    sin6->sin6_port = htons(static_cast<uint16_t>(port));
    sin6->sin6_addr = v6;
    out_len = static_cast<socklen_t>(sizeof(*sin6));
    return true;
  }

  // Hostname resolution fallback.
  char port_str[16];
  std::snprintf(port_str, sizeof(port_str), "%d", port);

  struct addrinfo hints{};
  hints.ai_socktype = SOCK_DGRAM;
  hints.ai_family = (sock.address_family == AF_INET) ? AF_INET : AF_UNSPEC;

  struct addrinfo *res = nullptr;
  if (getaddrinfo(host, port_str, &hints, &res) != 0 || res == nullptr) {
    return false;
  }

  bool found = false;
  for (struct addrinfo *rp = res; rp != nullptr; rp = rp->ai_next) {
    if (rp->ai_family == sock.address_family && rp->ai_addrlen <= sizeof(out_addr)) {
      std::memcpy(&out_addr, rp->ai_addr, rp->ai_addrlen);
      out_len = static_cast<socklen_t>(rp->ai_addrlen);
      found = true;
      break;
    }
    if (sock.address_family == AF_INET6 && sock.dual_stack && rp->ai_family == AF_INET &&
        rp->ai_addrlen >= sizeof(struct sockaddr_in)) {
      const auto *sin = reinterpret_cast<const struct sockaddr_in *>(rp->ai_addr);
      auto *sin6 = reinterpret_cast<struct sockaddr_in6 *>(&out_addr);
      sin6->sin6_family = AF_INET6;
      sin6->sin6_port = sin->sin_port;
      sin6->sin6_addr.s6_addr[10] = 0xFF;
      sin6->sin6_addr.s6_addr[11] = 0xFF;
      std::memcpy(&sin6->sin6_addr.s6_addr[12], &sin->sin_addr, 4);
      out_len = static_cast<socklen_t>(sizeof(*sin6));
      found = true;
      break;
    }
  }
  freeaddrinfo(res);
  return found;
}

void formatPeerAddress(
    const struct sockaddr_storage &addr, std::string &out_host, int32_t &out_port) {
  char buf[INET6_ADDRSTRLEN] = {0};
  if (addr.ss_family == AF_INET) {
    const auto *sin = reinterpret_cast<const struct sockaddr_in *>(&addr);
    if (inet_ntop(AF_INET, &sin->sin_addr, buf, sizeof(buf)) != nullptr) {
      out_host.assign(buf);
    }
    out_port = static_cast<int32_t>(ntohs(sin->sin_port));
  } else if (addr.ss_family == AF_INET6) {
    const auto *sin6 = reinterpret_cast<const struct sockaddr_in6 *>(&addr);
    if (IN6_IS_ADDR_V4MAPPED(&sin6->sin6_addr)) {
      struct in_addr v4{};
      std::memcpy(&v4, &sin6->sin6_addr.s6_addr[12], 4);
      if (inet_ntop(AF_INET, &v4, buf, sizeof(buf)) != nullptr) {
        out_host.assign(buf);
      }
    } else if (inet_ntop(AF_INET6, &sin6->sin6_addr, buf, sizeof(buf)) != nullptr) {
      out_host.assign(buf);
    }
    out_port = static_cast<int32_t>(ntohs(sin6->sin6_port));
  } else {
    out_host.clear();
    out_port = 0;
  }
}

int createAndBindUdpSocket(
    int32_t bind_port, bool prefer_ipv6, int &out_family, bool &out_dual_stack, uint16_t &out_port) {
  if (bind_port < 0 || bind_port > 65535) {
    return -1;
  }

  if (prefer_ipv6) {
    int fd = ::socket(AF_INET6, SOCK_DGRAM | SOCK_NONBLOCK | SOCK_CLOEXEC, 0);
    if (fd >= 0) {
      int zero = 0;
      const bool dual =
          (::setsockopt(fd, IPPROTO_IPV6, IPV6_V6ONLY, &zero, static_cast<socklen_t>(sizeof(zero))) ==
           0);
      struct sockaddr_in6 sin6{};
      sin6.sin6_family = AF_INET6;
      sin6.sin6_addr = in6addr_any;
      sin6.sin6_port = htons(static_cast<uint16_t>(bind_port));
      if (::bind(fd, reinterpret_cast<struct sockaddr *>(&sin6), sizeof(sin6)) == 0) {
        struct sockaddr_in6 bound{};
        socklen_t len = sizeof(bound);
        if (::getsockname(fd, reinterpret_cast<struct sockaddr *>(&bound), &len) == 0) {
          out_family = AF_INET6;
          out_dual_stack = dual;
          out_port = ntohs(bound.sin6_port);
          return fd;
        }
      }
      ::close(fd);
    }
  }

  int fd = ::socket(AF_INET, SOCK_DGRAM | SOCK_NONBLOCK | SOCK_CLOEXEC, 0);
  if (fd < 0) {
    return -1;
  }
  struct sockaddr_in sin{};
  sin.sin_family = AF_INET;
  sin.sin_addr.s_addr = htonl(INADDR_ANY);
  sin.sin_port = htons(static_cast<uint16_t>(bind_port));
  if (::bind(fd, reinterpret_cast<struct sockaddr *>(&sin), sizeof(sin)) != 0) {
    ::close(fd);
    return -1;
  }
  struct sockaddr_in bound{};
  socklen_t len = sizeof(bound);
  if (::getsockname(fd, reinterpret_cast<struct sockaddr *>(&bound), &len) != 0) {
    ::close(fd);
    return -1;
  }
  out_family = AF_INET;
  out_dual_stack = false;
  out_port = ntohs(bound.sin_port);
  return fd;
}

}  // namespace

int64_t ScreenUdpSocketManager::open(int32_t bind_port, bool prefer_ipv6) {
  auto *sock = new ScreenUdpSocket();
  if (!createWakePipe(sock->wake_pipe)) {
    sock->release();
    return 0;
  }

  int family = AF_INET;
  bool dual_stack = false;
  uint16_t bound_port = 0;
  const int fd = createAndBindUdpSocket(bind_port, prefer_ipv6, family, dual_stack, bound_port);
  if (fd < 0) {
    sock->release();
    return 0;
  }

  (void)::setsockopt(
      fd, SOL_SOCKET, SO_RCVBUF, &kSocketBufBytes, static_cast<socklen_t>(sizeof(kSocketBufBytes)));
  (void)::setsockopt(
      fd, SOL_SOCKET, SO_SNDBUF, &kSocketBufBytes, static_cast<socklen_t>(sizeof(kSocketBufBytes)));

  sock->sock_fd = fd;
  sock->address_family = family;
  sock->dual_stack = dual_stack;
  sock->bound_port = bound_port;

  auto &table = socketTable();
  std::lock_guard<std::mutex> lock(table.mutex);
  const int64_t id = table.next_id++;
  table.map.emplace(id, sock);
  return id;
}

int32_t ScreenUdpSocketManager::localPort(int64_t handle) {
  ScreenUdpSocket *sock = retainSocket(handle);
  if (sock == nullptr) {
    return 0;
  }
  const int32_t port = sock->closing.load(std::memory_order_acquire)
                           ? 0
                           : static_cast<int32_t>(sock->bound_port);
  sock->release();
  return port;
}

bool ScreenUdpSocketManager::setPeer(int64_t handle, const char *host, int32_t port) {
  ScreenUdpSocket *sock = retainSocket(handle);
  if (sock == nullptr) {
    return false;
  }
  if (sock->closing.load(std::memory_order_acquire) || sock->sock_fd < 0) {
    sock->release();
    return false;
  }
  const std::string normalized = stripIpv6Brackets(host);
  struct sockaddr_storage target{};
  socklen_t target_len = 0;
  if (!resolveTargetAddr(*sock, normalized.c_str(), port, target, target_len)) {
    sock->release();
    return false;
  }
  {
    std::lock_guard<std::mutex> lock(sock->peer_mutex);
    sock->has_cached_peer = true;
    sock->cached_peer_host = normalized;
    sock->cached_peer_port = port;
    sock->cached_peer_addr = target;
    sock->cached_peer_len = target_len;
  }
  sock->release();
  return true;
}

int32_t ScreenUdpSocketManager::sendTo(
    int64_t handle, const char *host, int32_t port, const uint8_t *data, size_t length) {
  ScreenUdpSocket *sock = retainSocket(handle);
  if (sock == nullptr) {
    return -1;
  }
  if (sock->closing.load(std::memory_order_acquire) || sock->sock_fd < 0) {
    sock->release();
    return -1;
  }

  const std::string normalized = stripIpv6Brackets(host);
  struct sockaddr_storage target{};
  socklen_t target_len = 0;
  bool cache_hit = false;
  {
    std::lock_guard<std::mutex> lock(sock->peer_mutex);
    if (sock->has_cached_peer &&
        sock->cached_peer_port == port &&
        sock->cached_peer_host == normalized) {
      target = sock->cached_peer_addr;
      target_len = sock->cached_peer_len;
      cache_hit = true;
    }
  }
  if (!cache_hit) {
    if (!resolveTargetAddr(*sock, normalized.c_str(), port, target, target_len)) {
      sock->release();
      return -1;
    }
    std::lock_guard<std::mutex> lock(sock->peer_mutex);
    sock->has_cached_peer = true;
    sock->cached_peer_host = normalized;
    sock->cached_peer_port = port;
    sock->cached_peer_addr = target;
    sock->cached_peer_len = target_len;
  }

  static constexpr uint8_t kEmpty = 0;
  const void *buf = (length > 0 && data != nullptr) ? static_cast<const void *>(data)
                                                    : static_cast<const void *>(&kEmpty);
  ssize_t sent = -1;
  do {
    sent = ::sendto(
        sock->sock_fd,
        buf,
        length,
        MSG_NOSIGNAL,
        reinterpret_cast<const struct sockaddr *>(&target),
        target_len);
  } while (sent < 0 && errno == EINTR && !sock->closing.load(std::memory_order_acquire));

  sock->release();
  return sent >= 0 ? static_cast<int32_t>(sent) : -1;
}

UdpRecvResult ScreenUdpSocketManager::recvFrom(
    int64_t handle, int32_t max_bytes, int32_t timeout_ms) {
  UdpRecvResult result;
  if (max_bytes <= 0) {
    result.status = UdpRecvResult::Status::kError;
    return result;
  }
  ScreenUdpSocket *sock = retainSocket(handle);
  if (sock == nullptr) {
    result.status = UdpRecvResult::Status::kClosed;
    return result;
  }

  const size_t cap = static_cast<size_t>(std::min(max_bytes, kMaxDatagramAllocBytes));
  std::vector<uint8_t> buf(cap);
  const bool indefinite = timeout_ms < 0;
  const int64_t deadline_ms = (!indefinite && timeout_ms > 0) ? (monotonicMs() + timeout_ms) : 0;

  for (;;) {
    if (sock->closing.load(std::memory_order_acquire) || sock->sock_fd < 0) {
      result.status = UdpRecvResult::Status::kClosed;
      break;
    }

    struct sockaddr_storage peer{};
    socklen_t peer_len = sizeof(peer);
    const ssize_t n = ::recvfrom(
        sock->sock_fd,
        buf.data(),
        buf.size(),
        0,
        reinterpret_cast<struct sockaddr *>(&peer),
        &peer_len);
    if (n >= 0) {
      buf.resize(static_cast<size_t>(n));
      result.payload = std::move(buf);
      formatPeerAddress(peer, result.peer_host, result.peer_port);
      result.status = UdpRecvResult::Status::kOk;
      break;
    }

    const int err = errno;
    if (err == EINTR) {
      continue;
    }
    if (err != EAGAIN && err != EWOULDBLOCK) {
      result.status = UdpRecvResult::Status::kError;
      break;
    }

    if (timeout_ms == 0) {
      result.status = UdpRecvResult::Status::kTimeout;
      break;
    }

    int poll_timeout = -1;
    if (!indefinite) {
      const int64_t remaining = deadline_ms - monotonicMs();
      if (remaining <= 0) {
        result.status = UdpRecvResult::Status::kTimeout;
        break;
      }
      poll_timeout = remaining > static_cast<int64_t>(INT_MAX) ? INT_MAX : static_cast<int>(remaining);
    }

    struct pollfd pfds[2];
    pfds[0].fd = sock->sock_fd;
    pfds[0].events = POLLIN;
    pfds[0].revents = 0;
    pfds[1].fd = sock->wake_pipe[0];
    pfds[1].events = POLLIN;
    pfds[1].revents = 0;

    const int prc = ::poll(pfds, 2, poll_timeout);
    if (sock->closing.load(std::memory_order_acquire)) {
      result.status = UdpRecvResult::Status::kClosed;
      break;
    }
    if (prc == 0) {
      result.status = UdpRecvResult::Status::kTimeout;
      break;
    }
    if (prc < 0) {
      if (errno == EINTR) {
        continue;
      }
      result.status = UdpRecvResult::Status::kError;
      break;
    }
    if (pfds[1].revents & (POLLIN | POLLHUP | POLLERR | POLLNVAL)) {
      result.status = UdpRecvResult::Status::kClosed;
      break;
    }
    if (pfds[0].revents & POLLNVAL) {
      result.status = UdpRecvResult::Status::kClosed;
      break;
    }
    // Loop back to recvfrom() (handles POLLIN or transient POLLERR/ICMP error cleanly).
  }

  sock->release();
  return result;
}

void ScreenUdpSocketManager::close(int64_t handle) {
  if (handle <= 0) {
    return;
  }
  ScreenUdpSocket *sock = nullptr;
  {
    auto &table = socketTable();
    std::lock_guard<std::mutex> lock(table.mutex);
    const auto it = table.map.find(handle);
    if (it != table.map.end()) {
      sock = it->second;
      table.map.erase(it);
    }
  }
  if (sock == nullptr) {
    return;
  }
  sock->closing.store(true, std::memory_order_release);
  signalWakePipe(sock->wake_pipe[1]);
  sock->release();
}

}  // namespace shin::screencodec
