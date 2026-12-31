import Foundation

/// Fetches one release file. The caller has already checked the URL is the release origin.
public protocol HookReleaseFetcher: Sendable {
    /// The decoded body, at most `limit` bytes. HTTP failures and timeouts throw `.transport`; a body over the limit or
    /// a content encoding that does not decode throws `.invalid`.
    func fetch(_ url: URL, limit: Int) async throws -> Data
}

/// `URLSession` without redirects or caches. HTTP `Content-Encoding` (gzip, M38) is decoded once by the session;
/// the limit is enforced on the decoded stream, and on `Content-Length` only when the body is not encoded. The
/// artifact's own format (a gzip file stays gzip) is untouched.
///
/// M122: the session's delegate is a separate `Handler`, never `self`, and the session is made in `init`. The session
/// retains its delegate until it is invalidated, so `self` as delegate is a cycle (a fetcher that fetched never
/// deallocates), and a lazy session first touched in `deinit` gets a dying `self` as delegate (use-after-free in
/// `didBecomeInvalidWithError`). `deinit` invalidates the session it owns; the handler outlives it safely.
public final class URLSessionHookReleaseFetcher: HookReleaseFetcher, @unchecked Sendable {
    private let route: @Sendable (URL) -> URL
    private let connectTimeout: TimeInterval
    private let totalTimeout: Duration
    private let handler: Handler
    private let session: URLSession

    /// `route` maps the checked production URL to the one dialled; only tests point it at loopback.
    public init(connectTimeout: TimeInterval = 15, totalTimeout: Duration = .seconds(180),
                route: @escaping @Sendable (URL) -> URL = { $0 }) {
        self.route = route
        self.connectTimeout = connectTimeout
        self.totalTimeout = totalTimeout
        let configuration = URLSessionConfiguration.ephemeral
        configuration.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.timeoutIntervalForRequest = connectTimeout
        let handler = Handler()
        self.handler = handler
        session = URLSession(configuration: configuration, delegate: handler, delegateQueue: nil)
    }

    deinit {
        session.invalidateAndCancel()
    }

    public func fetch(_ url: URL, limit: Int) async throws -> Data {
        var request = URLRequest(url: route(url))
        request.timeoutInterval = connectTimeout
        let task = session.dataTask(with: request)
        let download = Handler.Download(limit: limit)
        let timeout = totalTimeout
        let handler = handler
        let timer = Task {
            try? await Task.sleep(for: timeout)
            if !Task.isCancelled { handler.fail(task, .transport("release_timeout")) }
        }
        defer { timer.cancel() }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                download.continuation = continuation
                handler.track(task, download)
                task.resume()
            }
        } onCancel: {
            task.cancel()
        }
    }

    /// The session delegate: per-task downloads only, no reference back to the fetcher.
    final class Handler: NSObject, URLSessionDataDelegate, @unchecked Sendable {
        final class Download {
            let limit: Int
            var data = Data()
            var failure: HookReleaseError?
            var continuation: CheckedContinuation<Data, any Error>?
            init(limit: Int) { self.limit = limit }
        }

        private let lock = NSLock()
        private var states: [Int: Download] = [:]

        func track(_ task: URLSessionTask, _ download: Download) {
            lock.withLock { states[task.taskIdentifier] = download }
        }

        func fail(_ task: URLSessionTask, _ error: HookReleaseError) {
            lock.withLock {
                if let state = states[task.taskIdentifier], state.failure == nil { state.failure = error }
            }
            task.cancel()
        }

        public func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                               newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }

        public func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                               completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                fail(dataTask, .transport("release_download_failed"))
                return completionHandler(.cancel)
            }
            let encoding = (http.value(forHTTPHeaderField: "Content-Encoding") ?? "identity").lowercased()
            let limit = lock.withLock { states[dataTask.taskIdentifier]?.limit ?? 0 }
            if encoding == "identity", let length = http.value(forHTTPHeaderField: "Content-Length").flatMap(Int.init), length > limit {
                fail(dataTask, .transport("release_download_failed"))
                return completionHandler(.cancel)
            }
            completionHandler(.allow)
        }

        public func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
            let over = lock.withLock { () -> Bool in
                guard let state = states[dataTask.taskIdentifier], state.failure == nil else { return false }
                if state.data.count + data.count > state.limit { return true }
                state.data.append(data)
                return false
            }
            if over { fail(dataTask, .invalid("release_too_large")) }
        }

        public func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
            let state = lock.withLock { states.removeValue(forKey: task.taskIdentifier) }
            guard let state, let continuation = state.continuation else { return }
            if let failure = state.failure { return continuation.resume(throwing: failure) }
            if let error {
                let code = (error as NSError).code
                if code == NSURLErrorCannotDecodeContentData || code == NSURLErrorCannotDecodeRawData {
                    return continuation.resume(throwing: HookReleaseError.invalid("release_content_decoding"))
                }
                if code == NSURLErrorCancelled {
                    return continuation.resume(throwing: CancellationError())
                }
                return continuation.resume(throwing: HookReleaseError.transport(code == NSURLErrorTimedOut ? "release_timeout" : "release_network"))
            }
            continuation.resume(returning: state.data)
        }
    }
}
