import Foundation
import ShinModels
import ShinShared
import XCTest
@testable import ShinVoice

final class CapturingTransport: VoiceHTTPTransport, @unchecked Sendable {
    private let lock = NSLock()
    private(set) var requests: [URLRequest] = []
    var status = 200
    var delay: Duration = .zero
    var handler: ((URLRequest) -> Data)?

    private func record(_ request: URLRequest) { lock.lock(); requests.append(request); lock.unlock() }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        record(request)
        if delay != .zero { try await Task.sleep(for: delay) }
        let body: Data
        if let handler {
            body = handler(request)
        } else if request.url?.path.hasSuffix("/audio/transcriptions") == true {
            body = Data(#"{"text":" 列出当前目录 "}"#.utf8)
        } else if status != 200 {
            body = Data(#"{"error":{"message":"invalid key"}}"#.utf8)
        } else {
            let payload = request.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]
            let messages = payload?["messages"] as? [[String: Any]]
            let user = messages?.last?["content"] as? String
            let reply = user != nil ? "POLISHED: \(user!)" : "识别结果"
            body = try! JSONSerialization.data(withJSONObject: ["choices": [["message": ["content": reply]]]])
        }
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
        return (body, response)
    }

    var requestCount: Int { lock.lock(); defer { lock.unlock() }; return requests.count }
}

func silenceWav(_ samples: Int) -> Data {
    VoiceAudio.wav(Data(repeating: 0, count: samples * 2))
}

final class FakeSonioxSocket: SonioxSocket, @unchecked Sendable {
    private let lock = NSLock()
    private var _sentTexts: [String] = []
    private var _sentDataCount = 0
    private var _messages: [String] = []

    var sentTexts: [String] {
        lock.lock(); defer { lock.unlock() }
        return _sentTexts
    }
    var sentDataCount: Int {
        lock.lock(); defer { lock.unlock() }
        return _sentDataCount
    }
    var messages: [String] {
        get { lock.lock(); defer { lock.unlock() }; return _messages }
        set { lock.lock(); _messages = newValue; lock.unlock() }
    }

    private func recordText(_ text: String) { lock.lock(); _sentTexts.append(text); lock.unlock() }
    private func recordData() { lock.lock(); _sentDataCount += 1; lock.unlock() }
    private func popMessage() -> String? {
        lock.lock(); defer { lock.unlock() }
        return _messages.isEmpty ? nil : _messages.removeFirst()
    }

    func sendText(_ text: String) async throws { recordText(text) }
    func sendData(_ data: Data) async throws { recordData() }
    func receive() async throws -> String? { popMessage() }
    func close() {}
}

final class LockedBox<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Value
    init(_ value: Value) { self.value = value }
    func get() -> Value { lock.lock(); defer { lock.unlock() }; return value }
    func set(_ newValue: Value) { lock.lock(); value = newValue; lock.unlock() }
}

final class HeldContinuation<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<T, Error>?
    private var storedSignal: CheckedContinuation<Void, Never>?
    private var hasStored = false

    func store(_ cont: CheckedContinuation<T, Error>) {
        lock.lock()
        continuation = cont
        hasStored = true
        let signal = storedSignal
        storedSignal = nil
        lock.unlock()
        signal?.resume()
    }

    func waitUntilStored() async {
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            lock.lock()
            if hasStored {
                lock.unlock()
                cont.resume()
                return
            }
            storedSignal = cont
            lock.unlock()
        }
    }

    func releaseIfHeld() {
        lock.lock()
        let cont = continuation
        continuation = nil
        let signal = storedSignal
        storedSignal = nil
        lock.unlock()
        cont?.resume(throwing: CancellationError())
        signal?.resume()
    }
}

final class ReceiveFirstSonioxSocket: SonioxSocket, @unchecked Sendable {
    private let lock = NSLock()
    private var messages: [String]
    private var drained = false
    private var drainWaiter: CheckedContinuation<Void, Never>?

    init(messages: [String]) { self.messages = messages }

    func sendText(_ text: String) async throws {
        if text.isEmpty {
            await waitUntilDrained()
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    func sendData(_ data: Data) async throws {}

    func receive() async throws -> String? {
        nextMessage()
    }

    private func nextMessage() -> String? {
        lock.lock()
        if !messages.isEmpty {
            let next = messages.removeFirst()
            lock.unlock()
            return next
        }
        drained = true
        let waiter = drainWaiter
        drainWaiter = nil
        lock.unlock()
        waiter?.resume()
        return nil
    }

    func close() {
        lock.lock()
        drained = true
        let waiter = drainWaiter
        drainWaiter = nil
        lock.unlock()
        waiter?.resume()
    }

    private func waitUntilDrained() async {
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            lock.lock()
            if drained {
                lock.unlock()
                cont.resume()
                return
            }
            drainWaiter = cont
            lock.unlock()
        }
    }
}

final class StalledSonioxSocket: SonioxSocket, @unchecked Sendable {
    private let lock = NSLock()
    private var initialMessages: [String]
    private let held = HeldContinuation<String?>()

    init(initialMessages: [String] = []) {
        self.initialMessages = initialMessages
    }

    private func popInitial() -> String? {
        lock.lock(); defer { lock.unlock() }
        return initialMessages.isEmpty ? nil : initialMessages.removeFirst()
    }

    func sendText(_ text: String) async throws {}
    func sendData(_ data: Data) async throws {}
    func receive() async throws -> String? {
        if let message = popInitial() { return message }
        return try await withCheckedThrowingContinuation { cont in
            held.store(cont)
        }
    }
    func close() {}
    func releaseForTeardown() { held.releaseIfHeld() }
}

final class VoiceCloudClientTests: ShinVoiceTestCase {
    func testOpenAICompatibleTranscriptionSendsMultipartWAVWithKey() async throws {
        let transport = CapturingTransport()
        let client = VoiceCloudClient(transport: transport)
        let s = VoiceSettings(engine: .openAiCompatible, language: "zh-CN", openAiBaseUrl: "http://127.0.0.1:9/v1/", openAiModel: "whisper-1", openAiKey: "test-key")
        let text = try await client.transcribe(s, wav: silenceWav(1600))
        XCTAssertEqual(text, "列出当前目录")
        let r = transport.requests[0]
        XCTAssertEqual(r.url?.path, "/v1/audio/transcriptions")
        XCTAssertEqual(r.value(forHTTPHeaderField: "Authorization"), "Bearer test-key")
        XCTAssertTrue(r.value(forHTTPHeaderField: "Content-Type")?.hasPrefix("multipart/form-data") == true)
        let body = String(data: r.httpBody!, encoding: .isoLatin1)!
        XCTAssertTrue(body.contains("name=\"model\"\r\n\r\nwhisper-1"))
        XCTAssertTrue(body.contains("name=\"language\"\r\n\r\nzh"))
        XCTAssertTrue(body.contains("filename=\"speech.wav\""))
        XCTAssertTrue(body.contains("RIFF"))
        XCTAssertEqual(r.value(forHTTPHeaderField: "Content-Length"), "\(r.httpBody!.count)")
    }

    func testBailianQwenASRSendsInputAudioAsDataURL() async throws {
        let transport = CapturingTransport()
        let client = VoiceCloudClient(transport: transport)
        let s = VoiceSettings(engine: .bailian, bailianBaseUrl: "http://127.0.0.1:9/v1", bailianKey: "k")
        _ = try await client.transcribe(s, wav: silenceWav(1600))
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: transport.requests[0].httpBody!) as? [String: Any])
        let messages = body["messages"] as! [[String: Any]]
        let content = messages[0]["content"] as! [[String: Any]]
        XCTAssertEqual(content[0]["type"] as? String, "input_audio")
        XCTAssertTrue(((content[0]["input_audio"] as! [String: Any])["data"] as? String)?.hasPrefix("data:audio/wav;base64,") == true)
    }

    func testPostProcessingAppliesStylePromptOriginalIsLocal() async throws {
        let transport = CapturingTransport()
        let client = VoiceCloudClient(transport: transport)
        let s = VoiceSettings(postEnabled: true, postBaseUrl: "http://127.0.0.1:9/v1", postModel: "m", postKey: "k")
        let raw = try await client.postProcess(s, style: VoiceSettings.builtInStyles[0], transcript: "abc")
        XCTAssertEqual(raw.text, "abc")
        XCTAssertEqual(transport.requestCount, 0)
        let polished = try await client.postProcess(s, style: VoiceSettings.builtInStyles[1], transcript: "abc")
        XCTAssertEqual(polished.text, "POLISHED: abc")
        let sent = try XCTUnwrap(JSONSerialization.jsonObject(with: transport.requests[0].httpBody!) as? [String: Any])
        let system = ((sent["messages"] as! [[String: Any]])[0]["content"] as? String) ?? ""
        XCTAssertTrue(system.contains("Return only the final text"))
    }

    func testPostProcessingTimeoutFallsBackToTranscript() async throws {
        let transport = CapturingTransport()
        transport.delay = .seconds(10)
        let client = VoiceCloudClient(transport: transport, postTimeout: .milliseconds(50))
        let s = VoiceSettings(postEnabled: true, postBaseUrl: "http://127.0.0.1:9/v1", postModel: "m", postKey: "k")
        let r = try await client.postProcess(s, style: VoiceSettings.builtInStyles[1], transcript: "abc")
        XCTAssertTrue(r.timedOut)
        XCTAssertEqual(r.text, "abc")
    }

    func testRejectedKeyAndPlainHTTPReportedClearly() async throws {
        let transport = CapturingTransport()
        transport.status = 401
        let client = VoiceCloudClient(transport: transport)
        let s = VoiceSettings(engine: .openAiCompatible, openAiBaseUrl: "http://127.0.0.1:9/v1", openAiKey: "bad")
        do {
            _ = try await client.transcribe(s, wav: silenceWav(10))
            XCTFail("expected throw")
        } catch let e as VoiceServiceError {
            XCTAssertTrue(e.message.contains("rejected the API key"), e.message)
        }
        let insecure = s.copyWith(openAiBaseUrl: "http://example.com/v1")
        do {
            _ = try await client.transcribe(insecure, wav: silenceWav(10))
            XCTFail("expected throw")
        } catch let e as VoiceServiceError {
            XCTAssertTrue(e.message.contains("https://"), e.message)
        }
    }

    func testMissingKeyReportedBeforeAnyRequest() async throws {
        let transport = CapturingTransport()
        let client = VoiceCloudClient(transport: transport)
        do {
            _ = try await client.transcribe(VoiceSettings(engine: .openAiCompatible), wav: silenceWav(10))
            XCTFail("expected throw")
        } catch is VoiceServiceError {
            XCTAssertEqual(transport.requestCount, 0)
        }
    }

    func testEveryCloudRequestHasExplicitContentLength() async throws {
        let transport = CapturingTransport()
        let client = VoiceCloudClient(transport: transport)
        _ = try await client.transcribe(VoiceSettings(engine: .openAiCompatible, openAiBaseUrl: "http://127.0.0.1:9/v1", openAiModel: "whisper-1", openAiKey: "k"), wav: silenceWav(1600))
        _ = try await client.transcribe(VoiceSettings(engine: .bailian, bailianBaseUrl: "http://127.0.0.1:9/v1", bailianKey: "k"), wav: silenceWav(1600))
        _ = try await client.postProcess(VoiceSettings(postEnabled: true, postBaseUrl: "http://127.0.0.1:9/v1", postModel: "m", postKey: "k"), style: VoiceSettings.builtInStyles[1], transcript: "abc")
        XCTAssertEqual(transport.requestCount, 3)
        for r in transport.requests {
            XCTAssertEqual(r.value(forHTTPHeaderField: "Content-Length"), "\(r.httpBody!.count)", "R06: \(r.url?.path ?? "?")")
        }
    }

    func testSonioxSocketAccumulatesFinalTokens() async throws {
        let socket = FakeSonioxSocket()
        socket.messages = [
            #"{"tokens":[{"text":"see ","is_final":true},{"text":"the","is_final":false}]}"#,
            #"{"tokens":[{"text":"directory<fin>","is_final":true}],"finished":true}"#
        ]
        let client = VoiceCloudClient(transport: CapturingTransport(), sonioxSocketFactory: { _ in socket }, chunkDelay: .zero)
        let text = try await client.transcribe(VoiceSettings(engine: .soniox, sonioxKey: "k"), wav: silenceWav(1600))
        XCTAssertEqual(text, "see directory")
        XCTAssertTrue(socket.sentTexts.first?.contains("\"api_key\":\"k\"") == true)
        XCTAssertTrue(socket.sentDataCount > 0)
    }

    func testWithVoiceTimeoutReturnsWithin2sWhenOperationNeverResumes() {
        let held = HeldContinuation<Int>()
        defer { held.releaseIfHeld() }
        let completed = expectation(description: "withVoiceTimeout returned")
        let timedOut = LockedBox(false)
        let task = Task {
            do {
                let _: Int = try await withVoiceTimeout(.milliseconds(50)) {
                    try await withCheckedThrowingContinuation { cont in
                        held.store(cont)
                    }
                }
            } catch is VoiceTimeoutError {
                timedOut.set(true)
            } catch {}
            completed.fulfill()
        }
        wait(for: [completed], timeout: 2.0)
        task.cancel()
        XCTAssertTrue(timedOut.get())
    }

    func testWithVoiceTimeoutReturnsWithin2sWhenCancelledDuringHungOperation() {
        let held = HeldContinuation<Int>()
        defer { held.releaseIfHeld() }
        let completed = expectation(description: "cancelled withVoiceTimeout returned")
        let cancelled = LockedBox(false)
        let task = Task {
            do {
                let _: Int = try await withVoiceTimeout(.seconds(60)) {
                    try await withCheckedThrowingContinuation { cont in
                        held.store(cont)
                    }
                }
            } catch is CancellationError {
                cancelled.set(true)
            } catch {}
            completed.fulfill()
        }
        Task {
            await held.waitUntilStored()
            task.cancel()
        }
        wait(for: [completed], timeout: 2.0)
        XCTAssertTrue(cancelled.get())
    }

    func testSonioxAccumulatorCompleteBeforeValueReturnsImmediately() {
        let acc = SonioxAccumulator()
        acc.complete(with: .success("already ready"))
        let completed = expectation(description: "accumulator.value returned")
        let value = LockedBox<String?>(nil)
        let task = Task {
            if let result = try? await acc.value() {
                value.set(result)
            }
            completed.fulfill()
        }
        wait(for: [completed], timeout: 2.0)
        task.cancel()
        XCTAssertEqual(value.get(), "already ready")
    }

    func testSonioxAccumulatorValueRespondsToCancellation() {
        let acc = SonioxAccumulator()
        let completed = expectation(description: "cancelled accumulator.value returned")
        let cancelled = LockedBox(false)
        let task = Task {
            do {
                _ = try await acc.value()
            } catch is CancellationError {
                cancelled.set(true)
            } catch {}
            completed.fulfill()
        }
        Task {
            try? await Task.sleep(for: .milliseconds(20))
            task.cancel()
        }
        wait(for: [completed], timeout: 2.0)
        XCTAssertTrue(cancelled.get())
        acc.complete(with: .success("late result"))
    }

    func testSonioxTranscribeDoesNotHangWhenReceiveFinishesBeforeValueWait() {
        let socket = ReceiveFirstSonioxSocket(messages: [
            #"{"tokens":[{"text":"see ","is_final":true},{"text":"directory<fin>","is_final":true}]}"#
        ])
        let client = VoiceCloudClient(
            transport: CapturingTransport(),
            sonioxSocketFactory: { _ in socket },
            chunkDelay: .zero,
            transcribeTimeout: .milliseconds(200)
        )
        let completed = expectation(description: "soniox transcribe returned")
        let transcript = LockedBox<String?>(nil)
        let task = Task {
            if let text = try? await client.transcribe(VoiceSettings(engine: .soniox, sonioxKey: "k"), wav: silenceWav(1600)) {
                transcript.set(text)
            }
            completed.fulfill()
        }
        wait(for: [completed], timeout: 2.0)
        task.cancel()
        XCTAssertEqual(transcript.get(), "see directory")
    }

    func testSonioxTranscribeTimesOutWithin2sWhenSocketNeverFinishes() {
        let socket = StalledSonioxSocket()
        defer { socket.releaseForTeardown() }
        let client = VoiceCloudClient(
            transport: CapturingTransport(),
            sonioxSocketFactory: { _ in socket },
            chunkDelay: .zero,
            transcribeTimeout: .milliseconds(50)
        )
        let completed = expectation(description: "stalled soniox timed out")
        let errorMessage = LockedBox<String?>(nil)
        let task = Task {
            do {
                _ = try await client.transcribe(VoiceSettings(engine: .soniox, sonioxKey: "k"), wav: silenceWav(1600))
            } catch let error as VoiceServiceError {
                errorMessage.set(error.message)
            } catch {}
            completed.fulfill()
        }
        wait(for: [completed], timeout: 2.0)
        task.cancel()
        XCTAssertEqual(errorMessage.get(), "Soniox did not answer in time.")
    }

    func testSonioxTranscribeReturnsPartialTextWhenSocketStallsBeforeFinish() {
        let socket = StalledSonioxSocket(initialMessages: [
            #"{"tokens":[{"text":"partial words","is_final":true}]}"#
        ])
        defer { socket.releaseForTeardown() }
        let client = VoiceCloudClient(
            transport: CapturingTransport(),
            sonioxSocketFactory: { _ in socket },
            chunkDelay: .zero,
            transcribeTimeout: .milliseconds(80)
        )
        let completed = expectation(description: "stalled soniox returned partial")
        let transcript = LockedBox<String?>(nil)
        let task = Task {
            if let text = try? await client.transcribe(VoiceSettings(engine: .soniox, sonioxKey: "k"), wav: silenceWav(1600)) {
                transcript.set(text)
            }
            completed.fulfill()
        }
        wait(for: [completed], timeout: 2.0)
        task.cancel()
        XCTAssertEqual(transcript.get(), "partial words")
    }

    func testWithVoiceTimeoutSuccessErrorAndRaceStability() async throws {
        let value = try await withVoiceTimeout(.seconds(2)) { 42 }
        XCTAssertEqual(value, 42)
        do {
            let _: Int = try await withVoiceTimeout(.seconds(2)) {
                throw VoiceServiceError("boom")
            }
            XCTFail("expected throw")
        } catch let error as VoiceServiceError {
            XCTAssertEqual(error.message, "boom")
        }
        for i in 0..<50 {
            do {
                let result: Int = try await withVoiceTimeout(.milliseconds(2)) {
                    try await Task.sleep(for: .milliseconds(i % 4))
                    return i
                }
                XCTAssertEqual(result, i)
            } catch is VoiceTimeoutError {
                continue
            }
        }
    }
}

final class VoiceCloudPerfBudgetTests: ShinVoiceTestCase {
    func testBuildingMultipartRequestForThreeMinutesWithin10ms() async throws {
        let env = ProcessInfo.processInfo.environment
        try XCTSkipUnless(env["SHINPHONY_PERF_BUDGET"] == "1" && dlsym(UnsafeMutableRawPointer(bitPattern: -2), "__tsan_init") == nil, "wall-clock budget: set SHINPHONY_PERF_BUDGET=1 (M114)")
        let transport = CapturingTransport()
        let client = VoiceCloudClient(transport: transport)
        let s = VoiceSettings(engine: .openAiCompatible, openAiBaseUrl: "http://127.0.0.1:9/v1", openAiModel: "whisper-1", openAiKey: "k")
        let wav = silenceWav(16000 * 180)
        var best = Duration.seconds(60)
        for _ in 0..<3 {
            let start = ContinuousClock.now
            _ = try await client.transcribe(s, wav: wav)
            best = min(best, ContinuousClock.now - start)
        }
        print("PERF_BUDGET multipart180sMs=\(Double(best.components.seconds) * 1000 + Double(best.components.attoseconds) / 1e15)")
        XCTAssertLessThanOrEqual(best, .milliseconds(10))
    }
}
