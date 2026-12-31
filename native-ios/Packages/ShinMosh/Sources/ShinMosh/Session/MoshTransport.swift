import Darwin
import Dispatch
import Foundation
import ShinKit

public enum TransportError: Error, Equatable, Sendable {
    case alreadyStarted
    case notStarted
    case cancelled
    case malformedDatagram
    case socketFailure(String)
}

public struct TransportDatagram: Equatable, Sendable {
    public let data: Data
    public let receivedAtMs: Int64

    public init(data: Data, receivedAtMs: Int64) {
        self.data = data
        self.receivedAtMs = receivedAtMs
    }
}

public struct UdpRemoteAddress: Equatable, Hashable, Sendable {
    public let host: String
    public let port: UInt16

    public init(host: String, port: UInt16) {
        self.host = host
        self.port = port
    }
}

public protocol DatagramEndpoint: Sendable {
    func start() async throws
    func stop() async
    func send(_ data: Data) async throws
    func receive() async throws -> TransportDatagram
}

private final class DatagramChannel: @unchecked Sendable {
    private struct Waiter {
        let id: UInt64
        let continuation: CheckedContinuation<TransportDatagram, any Error>
    }

    private let lock = NSLock()
    private var inbox: [TransportDatagram] = []
    private var waiters: [Waiter] = []
    private var nextWaiterId: UInt64 = 0
    private var cancelledBeforeRegister: Set<UInt64> = []

    func enqueue(_ datagram: TransportDatagram) {
        let waiter: Waiter? = lock.withLock {
            if !waiters.isEmpty {
                return waiters.removeFirst()
            }
            inbox.append(datagram)
            return nil
        }
        waiter?.continuation.resume(returning: datagram)
    }

    func receive() async throws -> TransportDatagram {
        let immediate: TransportDatagram? = lock.withLock {
            inbox.isEmpty ? nil : inbox.removeFirst()
        }
        if let immediate {
            return immediate
        }

        let id: UInt64 = lock.withLock {
            nextWaiterId &+= 1
            return nextWaiterId
        }

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let earlyResult: Result<TransportDatagram, any Error>? = lock.withLock {
                    if cancelledBeforeRegister.remove(id) != nil {
                        return .failure(TransportError.cancelled)
                    }
                    if !inbox.isEmpty {
                        return .success(inbox.removeFirst())
                    }
                    waiters.append(Waiter(id: id, continuation: continuation))
                    return nil
                }
                if let earlyResult {
                    continuation.resume(with: earlyResult)
                }
            }
        } onCancel: {
            let removed: Waiter? = lock.withLock {
                guard let idx = waiters.firstIndex(where: { $0.id == id }) else {
                    cancelledBeforeRegister.insert(id)
                    return nil
                }
                return waiters.remove(at: idx)
            }
            removed?.continuation.resume(throwing: TransportError.cancelled)
        }
    }

    func clearAndFailWaiters(with error: any Error) {
        let pending: [Waiter] = lock.withLock {
            inbox.removeAll()
            let current = waiters
            waiters.removeAll()
            return current
        }
        for waiter in pending {
            waiter.continuation.resume(throwing: error)
        }
    }

    func takeInbox() -> [TransportDatagram] {
        lock.withLock {
            let items = inbox
            inbox.removeAll()
            return items
        }
    }
}

private struct ResolvedSockAddr: Sendable {
    let storage: sockaddr_storage
    let length: socklen_t
    let family: Int32

    static func resolve(host: String, port: UInt16) throws -> ResolvedSockAddr {
        var addr4 = in_addr()
        if inet_pton(AF_INET, host, &addr4) == 1 {
            var sin = sockaddr_in()
            sin.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
            sin.sin_family = sa_family_t(AF_INET)
            sin.sin_port = port.bigEndian
            sin.sin_addr = addr4
            var storage = sockaddr_storage()
            withUnsafeBytes(of: sin) { src in
                withUnsafeMutableBytes(of: &storage) { dst in
                    dst.copyMemory(from: src)
                }
            }
            return ResolvedSockAddr(
                storage: storage,
                length: socklen_t(MemoryLayout<sockaddr_in>.size),
                family: AF_INET
            )
        }

        var addr6 = in6_addr()
        if inet_pton(AF_INET6, host, &addr6) == 1 {
            var sin6 = sockaddr_in6()
            sin6.sin6_len = UInt8(MemoryLayout<sockaddr_in6>.size)
            sin6.sin6_family = sa_family_t(AF_INET6)
            sin6.sin6_port = port.bigEndian
            sin6.sin6_addr = addr6
            var storage = sockaddr_storage()
            withUnsafeBytes(of: sin6) { src in
                withUnsafeMutableBytes(of: &storage) { dst in
                    dst.copyMemory(from: src)
                }
            }
            return ResolvedSockAddr(
                storage: storage,
                length: socklen_t(MemoryLayout<sockaddr_in6>.size),
                family: AF_INET6
            )
        }

        var hints = addrinfo()
        hints.ai_family = AF_UNSPEC
        hints.ai_socktype = SOCK_DGRAM
        hints.ai_protocol = IPPROTO_UDP

        var resultPtr: UnsafeMutablePointer<addrinfo>?
        let status = getaddrinfo(host, String(port), &hints, &resultPtr)
        guard status == 0, let first = resultPtr else {
            let reason = String(cString: gai_strerror(status))
            throw TransportError.socketFailure("resolve \(host): \(reason)")
        }
        defer { freeaddrinfo(first) }

        var chosen = first
        var cursor: UnsafeMutablePointer<addrinfo>? = first
        while let current = cursor {
            if current.pointee.ai_family == AF_INET {
                chosen = current
                break
            }
            cursor = current.pointee.ai_next
        }

        var storage = sockaddr_storage()
        let len = Int(chosen.pointee.ai_addrlen)
        guard let aiAddr = chosen.pointee.ai_addr,
              len <= MemoryLayout<sockaddr_storage>.size
        else {
            throw TransportError.socketFailure("invalid sockaddr for \(host)")
        }
        withUnsafeMutableBytes(of: &storage) { dst in
            dst.copyBytes(from: UnsafeRawBufferPointer(start: aiAddr, count: len))
        }
        return ResolvedSockAddr(
            storage: storage,
            length: socklen_t(len),
            family: chosen.pointee.ai_family
        )
    }
}

private final class UdpSocketHandle: @unchecked Sendable {
    let fd: Int32
    let family: Int32
    let localPort: UInt16
    private let queue: DispatchQueue
    private let readSource: DispatchSourceRead

    init(
        family: Int32,
        bindAddress: String?,
        bindPort: UInt16,
        channel: DatagramChannel,
        clock: any AppClock
    ) throws {
        let fd = Darwin.socket(family, SOCK_DGRAM, IPPROTO_UDP)
        guard fd >= 0 else {
            throw TransportError.socketFailure("socket failed: errno \(errno)")
        }

        var closedOnError = true
        defer {
            if closedOnError {
                Darwin.close(fd)
            }
        }

        let flags = fcntl(fd, F_GETFL, 0)
        guard flags >= 0, fcntl(fd, F_SETFL, flags | O_NONBLOCK) == 0 else {
            throw TransportError.socketFailure("fcntl O_NONBLOCK failed: errno \(errno)")
        }

        var one: Int32 = 1
        _ = setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))

        let bindAddr: ResolvedSockAddr
        if let bindAddress {
            bindAddr = try ResolvedSockAddr.resolve(host: bindAddress, port: bindPort)
        } else if family == AF_INET6 {
            bindAddr = try ResolvedSockAddr.resolve(host: "::", port: bindPort)
        } else {
            bindAddr = try ResolvedSockAddr.resolve(host: "0.0.0.0", port: bindPort)
        }

        var mutableBind = bindAddr.storage
        let bindResult = withUnsafePointer(to: &mutableBind) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { saPtr in
                Darwin.bind(fd, saPtr, bindAddr.length)
            }
        }
        guard bindResult == 0 else {
            throw TransportError.socketFailure("bind failed: errno \(errno)")
        }

        var boundStorage = sockaddr_storage()
        var boundLen = socklen_t(MemoryLayout<sockaddr_storage>.size)
        let nameResult = withUnsafeMutablePointer(to: &boundStorage) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { saPtr in
                getsockname(fd, saPtr, &boundLen)
            }
        }
        guard nameResult == 0 else {
            throw TransportError.socketFailure("getsockname failed: errno \(errno)")
        }

        let resolvedPort: UInt16
        if boundStorage.ss_family == sa_family_t(AF_INET6) {
            let sin6 = withUnsafePointer(to: &boundStorage) {
                $0.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) { $0.pointee }
            }
            resolvedPort = UInt16(bigEndian: sin6.sin6_port)
        } else {
            let sin = withUnsafePointer(to: &boundStorage) {
                $0.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee }
            }
            resolvedPort = UInt16(bigEndian: sin.sin_port)
        }

        self.fd = fd
        self.family = family
        self.localPort = resolvedPort
        let queue = DispatchQueue(label: "net.potafree.shinmosh.udp.\(fd)")
        self.queue = queue
        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        self.readSource = source

        let receiveBuffer = UdpReceiveBuffer()
        source.setEventHandler {
            while true {
                let count = Darwin.recvfrom(fd, receiveBuffer.base, receiveBuffer.capacity, 0, nil, nil)
                if count < 0 {
                    let err = errno
                    if err == EAGAIN || err == EWOULDBLOCK || err == EINTR {
                        break
                    }
                    channel.clearAndFailWaiters(
                        with: TransportError.socketFailure("recvfrom failed: errno \(err)")
                    )
                    break
                }
                let data = Data(bytes: receiveBuffer.base, count: Int(count))
                channel.enqueue(TransportDatagram(data: data, receivedAtMs: clock.nowMs))
            }
        }
        source.setCancelHandler {
            Darwin.close(fd)
        }
        closedOnError = false
        source.resume()
    }

    func send(_ data: Data, to target: ResolvedSockAddr) throws {
        var mutableTarget = target.storage
        let sent: ssize_t = data.withUnsafeBytes { rawBuffer in
            let emptyByte: UInt8 = 0
            return withUnsafeBytes(of: emptyByte) { fallbackBuffer in
                let payloadPtr = rawBuffer.baseAddress ?? fallbackBuffer.baseAddress
                return withUnsafePointer(to: &mutableTarget) { addrPtr in
                    addrPtr.withMemoryRebound(to: sockaddr.self, capacity: 1) { saPtr in
                        Darwin.sendto(fd, payloadPtr, rawBuffer.count, 0, saPtr, target.length)
                    }
                }
            }
        }
        if sent < 0 {
            throw TransportError.socketFailure("sendto failed: errno \(errno)")
        }
    }

    func close() {
        readSource.cancel()
    }
}

private final class UdpReceiveBuffer: @unchecked Sendable {
    let capacity = 65_536
    let base: UnsafeMutableRawPointer

    init() {
        base = UnsafeMutableRawPointer.allocate(byteCount: capacity, alignment: 16)
    }

    deinit {
        base.deallocate()
    }
}

public actor UdpDatagramEndpoint: DatagramEndpoint {
    public private(set) var remote: UdpRemoteAddress
    private let bindAddress: String?
    private let bindPort: UInt16
    private let clock: any AppClock
    private let channel = DatagramChannel()
    private var handle: UdpSocketHandle?
    private var resolvedRemote: ResolvedSockAddr?

    public var isStarted: Bool { handle != nil }
    public var localPort: UInt16? { handle?.localPort }

    public init(
        remote: UdpRemoteAddress,
        bindAddress: String? = nil,
        bindPort: UInt16 = 0,
        clock: any AppClock = MoshSystemClock()
    ) {
        self.remote = remote
        self.bindAddress = bindAddress
        self.bindPort = bindPort
        self.clock = clock
    }

    public func setRemote(_ remote: UdpRemoteAddress) async throws {
        self.remote = remote
        guard let currentHandle = handle else {
            resolvedRemote = nil
            return
        }
        let nextResolved = try ResolvedSockAddr.resolve(host: remote.host, port: remote.port)
        resolvedRemote = nextResolved
        if nextResolved.family != currentHandle.family {
            let replacement = try UdpSocketHandle(
                family: nextResolved.family,
                bindAddress: nil,
                bindPort: 0,
                channel: channel,
                clock: clock
            )
            handle = replacement
            currentHandle.close()
        }
    }

    public func rebind(bindAddress: String? = nil, bindPort: UInt16 = 0) async throws {
        guard let currentHandle = handle, let target = resolvedRemote else {
            throw TransportError.notStarted
        }
        let replacement = try UdpSocketHandle(
            family: target.family,
            bindAddress: bindAddress ?? self.bindAddress,
            bindPort: bindPort,
            channel: channel,
            clock: clock
        )
        handle = replacement
        currentHandle.close()
    }

    public func start() async throws {
        if handle != nil {
            throw TransportError.alreadyStarted
        }
        let target = try ResolvedSockAddr.resolve(host: remote.host, port: remote.port)
        let newHandle = try UdpSocketHandle(
            family: target.family,
            bindAddress: bindAddress,
            bindPort: bindPort,
            channel: channel,
            clock: clock
        )
        resolvedRemote = target
        handle = newHandle
    }

    public func stop() async {
        let oldHandle = handle
        handle = nil
        resolvedRemote = nil
        oldHandle?.close()
        channel.clearAndFailWaiters(with: TransportError.cancelled)
    }

    public func send(_ data: Data) async throws {
        guard let handle, let resolvedRemote else {
            throw TransportError.notStarted
        }
        try handle.send(data, to: resolvedRemote)
    }

    public func receive() async throws -> TransportDatagram {
        guard handle != nil else {
            throw TransportError.notStarted
        }
        return try await channel.receive()
    }
}

public actor InMemoryDatagramEndpoint: DatagramEndpoint {
    public private(set) var isStarted = false
    private weak var peer: InMemoryDatagramEndpoint?
    private let clock: any AppClock
    private let channel = DatagramChannel()

    public init(clock: any AppClock = MoshSystemClock()) {
        self.clock = clock
    }

    public func link(_ peer: InMemoryDatagramEndpoint) {
        self.peer = peer
    }

    public func start() async throws {
        if isStarted {
            throw TransportError.alreadyStarted
        }
        isStarted = true
    }

    public func stop() async {
        isStarted = false
        channel.clearAndFailWaiters(with: TransportError.cancelled)
    }

    public func send(_ data: Data) async throws {
        guard isStarted, let peer else {
            throw TransportError.notStarted
        }
        let datagram = TransportDatagram(data: Data(data), receivedAtMs: clock.nowMs)
        await peer.inject(datagram)
    }

    public func receive() async throws -> TransportDatagram {
        guard isStarted else {
            throw TransportError.notStarted
        }
        return try await channel.receive()
    }

    public func inject(_ datagram: TransportDatagram) {
        channel.enqueue(datagram)
    }

    public func takeInbox() -> [TransportDatagram] {
        channel.takeInbox()
    }
}

public enum InMemoryDatagramPair {
    public static func makeLinked(
        clock: any AppClock = MoshSystemClock()
    ) async -> (InMemoryDatagramEndpoint, InMemoryDatagramEndpoint) {
        let left = InMemoryDatagramEndpoint(clock: clock)
        let right = InMemoryDatagramEndpoint(clock: clock)
        await left.link(right)
        await right.link(left)
        return (left, right)
    }
}

public struct TransportRuntimeSnapshot: Equatable, Sendable {
    public var nextOutgoingSequence: UInt64
    public var expectedIncomingSequence: UInt64
    public var nextInstructionId: UInt64
    public var lastSentAtMs: Int64?
    public var lastReceivedAtMs: Int64?

    public init(
        nextOutgoingSequence: UInt64 = 0,
        expectedIncomingSequence: UInt64 = 0,
        nextInstructionId: UInt64 = 0,
        lastSentAtMs: Int64? = nil,
        lastReceivedAtMs: Int64? = nil
    ) {
        self.nextOutgoingSequence = nextOutgoingSequence
        self.expectedIncomingSequence = expectedIncomingSequence
        self.nextInstructionId = nextInstructionId
        self.lastSentAtMs = lastSentAtMs
        self.lastReceivedAtMs = lastReceivedAtMs
    }
}

public struct TransportReceivedPayload: Equatable, Sendable {
    public let sequence: UInt64
    public let direction: MoshDirection
    public let timestamp: UInt16
    public let timestampReply: UInt16
    public let payload: Data

    public init(
        sequence: UInt64,
        direction: MoshDirection,
        timestamp: UInt16,
        timestampReply: UInt16,
        payload: Data
    ) {
        self.sequence = sequence
        self.direction = direction
        self.timestamp = timestamp
        self.timestampReply = timestampReply
        self.payload = payload
    }
}

public actor TransportEngine {
    public let endpoint: any DatagramEndpoint
    public let outgoingDirection: MoshDirection
    public let mtu: Int
    public let cipher: MoshEncryptedDatagramCodec?
    private let clock: any AppClock
    private let fragmenter = MoshFragmenter()
    private var assembly = MoshFragmentAssembly()
    private var snapshot = TransportRuntimeSnapshot()

    public init(
        endpoint: any DatagramEndpoint,
        outgoingDirection: MoshDirection,
        mtu: Int = 1200,
        cipher: MoshEncryptedDatagramCodec? = nil,
        clock: any AppClock = MoshSystemClock()
    ) {
        self.endpoint = endpoint
        self.outgoingDirection = outgoingDirection
        self.mtu = mtu
        self.cipher = cipher
        self.clock = clock
    }

    public func start() async throws {
        try await endpoint.start()
    }

    public func stop() async {
        await endpoint.stop()
        assembly.reset()
    }

    public func reserveOutgoingSequence() -> UInt64 {
        let value = snapshot.nextOutgoingSequence
        snapshot.nextOutgoingSequence = value &+ 1
        return value
    }

    public func sendPayload(
        _ payload: Data,
        sequence: UInt64? = nil,
        timestampReply: UInt16 = 65535
    ) async throws {
        let messageId = snapshot.nextInstructionId
        snapshot.nextInstructionId = messageId &+ 1

        let fragments = try fragmenter.makeFragments(
            messageId: messageId,
            encodedInstruction: payload,
            mtu: mtu - MoshWire.packetHeaderBytes
        )

        var sequences: [UInt64] = []
        sequences.reserveCapacity(fragments.count)
        for index in 0..<fragments.count {
            if index == 0, let explicitSequence = sequence {
                sequences.append(explicitSequence)
            } else {
                let next = snapshot.nextOutgoingSequence
                snapshot.nextOutgoingSequence = next &+ 1
                sequences.append(next)
            }
        }

        let timestamp = MoshWire.timestamp16(clock.nowMs)
        for (index, fragment) in fragments.enumerated() {
            let packet = MoshPacket(
                sequence: sequences[index],
                direction: outgoingDirection,
                timestamp: timestamp,
                timestampReply: timestampReply,
                payload: fragment.encoded()
            )
            let clearBytes = MoshPacketCodec.encode(packet)
            let wireBytes: Data
            if let cipher {
                wireBytes = try cipher.encodeClearPacketBytes(clearBytes)
            } else {
                wireBytes = clearBytes
            }
            try await endpoint.send(wireBytes)
        }

        snapshot.lastSentAtMs = clock.nowMs
    }

    public func receivePayload() async throws -> TransportReceivedPayload {
        let expectedDirection: MoshDirection = outgoingDirection == .toServer ? .toClient : .toServer

        while true {
            let datagram = try await endpoint.receive()
            let packet: MoshPacket
            do {
                if let cipher {
                    packet = try cipher.decodePacket(datagram.data)
                } else {
                    packet = try MoshPacketCodec.decode(datagram.data)
                }
            } catch is MoshWireError {
                continue
            } catch let error as OCBCipherError {
                switch error {
                case .authenticationFailed, .invalidTagLength:
                    continue
                default:
                    throw error
                }
            }

            if packet.sequence < snapshot.expectedIncomingSequence {
                continue
            }
            if packet.direction != expectedDirection {
                continue
            }

            let fragment: MoshFragment
            do {
                fragment = try MoshFragment.decode(packet.payload)
            } catch is MoshWireError {
                continue
            }

            snapshot.lastReceivedAtMs = datagram.receivedAtMs
            guard assembly.add(fragment) else {
                continue
            }

            let payload = try assembly.assembled()
            snapshot.expectedIncomingSequence = packet.sequence &+ 1
            return TransportReceivedPayload(
                sequence: packet.sequence,
                direction: packet.direction,
                timestamp: packet.timestamp,
                timestampReply: packet.timestampReply,
                payload: payload
            )
        }
    }

    public func makeSnapshot() -> TransportRuntimeSnapshot {
        snapshot
    }

    public func restore(_ snapshot: TransportRuntimeSnapshot) {
        self.snapshot = snapshot
        assembly.reset()
    }
}
