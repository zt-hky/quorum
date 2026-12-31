import Foundation
import os

/// Fetches large files and goes on where it stopped: after a lost connection by itself, after "Cancel" or a restart when asked
/// again. Only files that anybody can have come this way; nothing of the user's goes along, so it works while nothing may leave.
public struct Downloader: Sendable {
    let configuration: @Sendable () -> URLSessionConfiguration
    let pause: @Sendable (Int) async throws -> Void

    public init(configuration: @escaping @Sendable () -> URLSessionConfiguration = { .ephemeral },
                pause: @escaping @Sendable (Int) async throws -> Void = { try await Task.sleep(for: .seconds(1 << $0)) }) {
        self.configuration = configuration
        self.pause = pause
    }

    /// Fills `part` up to `bytes`. Whoever calls checks the content.
    public func fetch(_ url: URL, to part: URL, bytes: Int64, progress: @escaping @Sendable (Double) -> Void) async throws {
        var failures = 0
        while true {
            let before = Self.size(part)
            if before == bytes { return }
            if before > bytes { try FileManager.default.removeItem(at: part) }
            do { try await fetchRest(url, part, before > bytes ? 0 : before, bytes, progress) } catch let error as URLError where error.code != .cancelled {
                // A connection that brought something is a good one; five that did not are not worth more waiting.
                failures = Self.size(part) > before ? 1 : failures + 1
                guard failures <= 5 else { throw error }
                try await pause(failures)
                continue
            }
            guard Self.size(part) == bytes else { throw ServiceError(tr("The download stopped. Try again.")) }
        }
    }

    static func size(_ file: URL) -> Int64 { (try? FileManager.default.attributesOfItem(atPath: file.path)[.size]) as? Int64 ?? 0 }

    private func fetchRest(_ url: URL, _ part: URL, _ from: Int64, _ bytes: Int64, _ progress: @escaping @Sendable (Double) -> Void) async throws {
        var request = URLRequest(url: url)
        if from > 0 { request.setValue("bytes=\(from)-", forHTTPHeaderField: "Range") }
        let receiver = Receiver(part: part, from: from, bytes: bytes, progress: progress)
        let session = URLSession(configuration: configuration(), delegate: receiver, delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let task = session.dataTask(with: request)
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { done in
                receiver.start(done)
                task.resume()
            }
        } onCancel: { task.cancel() }
    }

    /// Writes to disk what arrives. The session calls it from one queue at a time.
    private final class Receiver: NSObject, URLSessionDataDelegate, @unchecked Sendable {
        private let part: URL, from: Int64, bytes: Int64, progress: @Sendable (Double) -> Void
        private let done = OSAllocatedUnfairLock<CheckedContinuation<Void, any Error>?>(initialState: nil)
        private var file: FileHandle?
        private var received: Int64 = 0, reported = 0.0
        private var problem: (any Error)?

        init(part: URL, from: Int64, bytes: Int64, progress: @escaping @Sendable (Double) -> Void) {
            (self.part, self.from, self.bytes, self.progress) = (part, from, bytes, progress)
        }

        func start(_ continuation: CheckedContinuation<Void, any Error>) { done.withLock { $0 = continuation } }

        func urlSession(_: URLSession, dataTask _: URLSessionDataTask, didReceive response: URLResponse,
                        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
            completionHandler(open(response))
        }

        private func open(_ response: URLResponse) -> URLSession.ResponseDisposition {
            let response = response as? HTTPURLResponse, status = response?.statusCode ?? 0
            let goesOn = status == 206 && response?.value(forHTTPHeaderField: "Content-Range")?.hasPrefix("bytes \(from)-") == true
            guard goesOn || status == 200 else {
                problem = ServiceError(tr("\(response?.url?.host() ?? "") did not return the file (\(status))."))
                return .cancel
            }
            do {
                if !FileManager.default.fileExists(atPath: part.path) { FileManager.default.createFile(atPath: part.path, contents: nil) }
                let file = try FileHandle(forWritingTo: part)
                // A server that starts over sends everything again.
                if goesOn { received = Int64(try file.seekToEnd()) } else { try file.truncate(atOffset: 0) }
                self.file = file
                return .allow
            } catch {
                problem = error
                return .cancel
            }
        }

        func urlSession(_: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
            do { try file?.write(contentsOf: data) } catch {
                // The disk is full, most likely.
                problem = error
                return dataTask.cancel()
            }
            received += Int64(data.count)
            let part = Double(received) / Double(max(bytes, 1))
            if part - reported >= 0.005 {
                reported = part
                progress(min(part, 1))
            }
        }

        func urlSession(_: URLSession, task _: URLSessionTask, didCompleteWithError error: (any Error)?) {
            try? file?.close()
            let result: Result<Void, any Error> = (problem ?? error).map { .failure($0) } ?? .success(())
            done.withLock { done in
                done?.resume(with: result)
                done = nil
            }
        }
    }
}
