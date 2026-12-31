import CryptoKit
import Foundation
import os
import Testing
@testable import QuorumCore

/// Counts, from any thread.
private final class Tally: Sendable {
    private let value = OSAllocatedUnfairLock(initialState: 0)
    var count: Int { value.withLock { $0 } }
    @discardableResult func add() -> Int { value.withLock { $0 += 1; return $0 } }
}

private func until(isolation: isolated (any Actor)? = #isolation, _ done: () -> Bool) async throws {
    let end = ContinuousClock.now + .seconds(60)
    while !done() {
        try #require(ContinuousClock.now < end)
        try await Task.sleep(for: .milliseconds(5))
    }
}

@Suite struct WorkTests {
    /// Blocks like a model does, and looks for "stop" between two phrases.
    private static func phrases(_ count: Int) throws {
        for _ in 0..<count {
            try Task.checkCancellation()
            Thread.sleep(forTimeInterval: 0.01)
        }
    }

    /// A7
    @Test func aCallInterruptsTheModelAndTheWorkIsDoneAfterwards() async throws {
        let queue = ModelQueue(), begun = Tally(), waited = Tally()
        let work = Task {
            try await queue.run(waiting: { if $0 { waited.add() } }) {
                // Without the interruption the first try takes a minute.
                try await offMain { try Self.phrases(begun.add() == 1 ? 6000 : 1) }
                return "done"
            }
        }
        try await until { begun.count == 1 }
        await queue.pause(true)
        try await until { waited.count == 1 }
        #expect(begun.count == 1)
        await queue.pause(false)
        #expect(try await work.value == "done" && begun.count == 2)
    }

    /// A7
    @Test func stopWorksWhileWaitingForACallToEnd() async throws {
        let queue = ModelQueue(), waited = Tally()
        await queue.pause(true)
        let work = Task { try await queue.run(waiting: { if $0 { waited.add() } }) { Issue.record("ran beside a call") } }
        try await until { waited.count == 1 }
        work.cancel()
        await #expect(throws: CancellationError.self) { try await work.value }
        // The queue is free for the next one.
        await queue.pause(false)
        #expect(try await queue.run { 7 } == 7)
    }

    /// The app ends in the middle of the work: the model is let go first, and nothing takes its place.
    @Test func closingLetsGoOfTheModelAndBeginsNothing() async throws {
        let queue = ModelQueue(), begun = Tally(), ended = Tally()
        for _ in 0..<2 {
            Task {
                try await queue.run {
                    begun.add()
                    defer { ended.add() }
                    try await offMain { try Self.phrases(6000) }
                }
            }
        }
        try await until { begun.count == 1 }
        await queue.close()
        #expect(ended.count == 1)
        // The call that held the models back ends at this very moment.
        await queue.pause(false)
        try await Task.sleep(for: .milliseconds(50))
        #expect(begun.count == 1)
    }

    /// E4
    @Test func modelsWorkOneAtATime() async throws {
        let queue = ModelQueue(), running = Tally(), done = Tally(), most = OSAllocatedUnfairLock(initialState: 0)
        try await withThrowingTaskGroup(of: Void.self) { group in
            for _ in 0..<5 {
                group.addTask {
                    try await queue.run {
                        let now = running.add() - done.count
                        most.withLock { $0 = max($0, now) }
                        try await Task.sleep(for: .milliseconds(5))
                        done.add()
                    }
                }
            }
            try await group.waitForAll()
        }
        #expect(most.withLock { $0 } == 1 && done.count == 5)
    }

    /// E4: more blocked jobs than the Mac has cores, and async code still runs.
    @Test func blockingWorkDoesNotStarveAsyncCode() async throws {
        let count = ProcessInfo.processInfo.activeProcessorCount * 2, begun = Tally(), open = Tally()
        let blocked = (0..<count).map { _ in
            Task {
                try await offMain {
                    begun.add()
                    while open.count == 0 { try Self.phrases(1) }
                }
            }
        }
        // On the shared threads no more than one per core would ever begin.
        try await until { begun.count == count }
        open.add()
        for task in blocked { try await task.value }
    }

    @Test func offMainIsCancelledWithItsCaller() async throws {
        let begun = Tally()
        let work = Task { try await offMain { begun.add(); try Self.phrases(6000) } }
        try await until { begun.count == 1 }
        work.cancel()
        await #expect(throws: CancellationError.self) { try await work.value }
    }

    /// E4
    @Test func aCommandGetsTheMinutesAndEndsWithItsCaller() async throws {
        let file = try temporaryLibrary().root.appending(path: "out").path
        try await ShellCommand.run("cat - \"$QUORUM_MARKDOWN\" > '\(file)'; echo \"$QUORUM_TITLE\" >> '\(file)'", json: Data("{}".utf8), markdown: "# M", title: "Họp")
        #expect(try String(contentsOfFile: file, encoding: .utf8) == "{}# MHọp\n")
        let error = await #expect(throws: ServiceError.self) { try await ShellCommand.run("echo no >&2; exit 3", json: Data(), markdown: "", title: "") }
        #expect(error?.message == "The command ended with code 3. no")
        await #expect(throws: ServiceError.self) { try await ShellCommand.run("sleep 30", json: Data(), markdown: "", title: "", limit: .milliseconds(100)) }
        let start = ContinuousClock.now
        let work = Task { try await ShellCommand.run("sleep 30", json: Data(), markdown: "", title: "") }
        try await Task.sleep(for: .milliseconds(100))
        work.cancel()
        await #expect(throws: CancellationError.self) { try await work.value }
        #expect(ContinuousClock.now - start < .seconds(15))
    }

    /// E3
    @MainActor @Test func typingWritesOnceAndClosingWritesAtOnce() async throws {
        let save = LateSave(delay: .milliseconds(80))
        var written: [String] = []
        for text in ["a", "ab", "abc"] { save.later("notes") { written.append(text) } }
        #expect(written.isEmpty)
        try await until { !written.isEmpty }
        #expect(written == ["abc"])
        save.later("notes") { written.append("last") }
        save.later("gone") { written.append("gone") }
        save.drop("gone")
        save.flush()
        #expect(written == ["abc", "last"])
        try await Task.sleep(for: .milliseconds(150))
        #expect(written == ["abc", "last"])
    }

    /// E1
    @Test func theLanguageMayChangeWhileTextsAreRead() async {
        await withTaskGroup(of: Void.self) { group in
            group.addTask { for _ in 0..<300 { L10n.use("") } }
            for _ in 0..<4 { group.addTask { for i in 0..<300 { _ = tr("Sent \(i)") + L10n.language } } }
        }
        #expect(tr("Stop") == "Stop")
    }
}

@Suite struct LedgerTests {
    @Test func requestsOfOneRunAreOneLineAndTheLast500Stay() throws {
        var ledger = Ledger()
        let start = Date(timeIntervalSince1970: 0)
        _ = ledger.add(.audio, bytes: 10, to: "a", meeting: "m", at: start)
        _ = ledger.add(.lookup, bytes: 1, to: "a", meeting: "m", at: start)
        _ = ledger.add(.audio, bytes: 5, to: "a", meeting: "m", at: start.addingTimeInterval(60))
        #expect(ledger.entries.map(\.bytes) == [15, 1])
        _ = ledger.add(.audio, bytes: 5, to: "a", meeting: "other", at: start.addingTimeInterval(60))
        _ = ledger.add(.audio, bytes: 5, to: "a", meeting: "m", at: start.addingTimeInterval(900))
        #expect(ledger.entries.count == 4)
        for i in 0..<600 { _ = ledger.add(.minutes, bytes: 1, to: "\(i)", meeting: nil) }
        #expect(ledger.entries.count == Ledger.limit && ledger.entries.last?.place == "599")
        let library = try temporaryLibrary()
        try library.save(ledger)
        #expect(library.ledger().entries.map(\.id) == ledger.entries.map(\.id))
    }

    @Test func whatFoundNoConnectionDidNotLeave() async throws {
        let gate = Gate(), counted = OSAllocatedUnfairLock(initialState: 0)
        gate.keep(Ledger()) { ledger in counted.withLock { $0 = max($0, ledger.entries.count) } }
        let nobody = LLMProvider(name: "x", kind: .openAI, baseURL: "https://quorum.invalid", model: "m")
        await #expect(throws: ServiceError.self) { try await LLMClient(http: HTTP(gate: gate)).ask(nobody, key: "", system: "", user: "") }
        // Written down first, in case the app ends on the way.
        #expect(gate.ledger.entries.isEmpty && counted.withLock { $0 } == 1)
        // Cleared by the user: what is on its way then does not bring an old line back.
        let exit = try gate.leave(for: "a", .minutes, bytes: 9, meeting: "m")
        gate.clearLedger()
        gate.undo(exit)
        #expect(gate.ledger.entries.isEmpty)
        try gate.leave(for: "b", .minutes, bytes: 1, meeting: "m")
        #expect(gate.ledger.entries.map(\.place) == ["b"])
    }

    @Test func anEntryFromANewerVersionCostsOnlyItself() throws {
        let library = try temporaryLibrary()
        try Data(#"{"entries":[{"content":"hologram"},{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","at":"2026-12-31T00:00:00Z","content":"audio","bytes":3,"place":"a"}]}"#.utf8)
            .write(to: library.root.appending(path: "ledger.json"))
        #expect(library.ledger().entries.map(\.bytes) == [3])
    }

    @Test func aiAppsReadNothingWhileNothingMayLeave() throws {
        let library = try temporaryLibrary()
        _ = try library.create(title: "Bí mật", app: nil)
        let call = Data(#"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"list_meetings"}}"#.utf8)
        func answer(_ closed: Bool) -> String { String(decoding: MCPServer(library: library, version: "1") { closed }.reply(to: call)!, as: UTF8.self) }
        #expect(answer(false).contains("Bí mật") && !answer(true).contains("Bí mật") && answer(true).contains(#""isError":true"#))
    }
}

private struct Ending: @unchecked Sendable { let run: () -> Void }

/// Sends half of what was asked for, then loses the connection as often as told.
private final class Dropping: URLProtocol {
    static let content = Data((0..<100_000).map { UInt8(truncatingIfNeeded: $0 &* 31) })
    nonisolated(unsafe) static var drops = 0
    nonisolated(unsafe) static var asked: [String?] = []
    nonisolated(unsafe) static var honoursRange = true

    override class func canInit(with _: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        let range = request.value(forHTTPHeaderField: "Range")
        Self.asked.append(range)
        let from = Self.honoursRange ? range.flatMap { Int($0.dropFirst(6).dropLast()) } ?? 0 : 0
        let headers = from > 0 ? ["Content-Range": "bytes \(from)-99999/100000"] : [:]
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: from > 0 ? 206 : 200, httpVersion: nil, headerFields: headers)!,
                            cacheStoragePolicy: .notAllowed)
        let rest = Self.content[from...]
        if Self.drops > 0 {
            Self.drops -= 1
            client?.urlProtocol(self, didLoad: Data(rest.prefix(rest.count / 2)))
            // A moment later, as on a real line: what arrived is handed out first.
            let lost = Ending { [self] in client?.urlProtocol(self, didFailWithError: URLError(.networkConnectionLost)) }
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.05) { lost.run() }
        } else {
            client?.urlProtocol(self, didLoad: Data(rest))
            client?.urlProtocolDidFinishLoading(self)
        }
    }
}

/// E6
@Suite(.serialized) struct DownloadTests {
    private let downloader = Downloader(configuration: {
        let c = URLSessionConfiguration.ephemeral
        c.protocolClasses = [Dropping.self]
        return c
    }, pause: { _ in })
    private let url = URL(string: "https://models.test/big.gguf")!
    private let hash = SHA256.hash(data: Dropping.content).map { String(format: "%02x", $0) }.joined()

    private func start(drops: Int, honoursRange: Bool = true) throws -> URL {
        (Dropping.drops, Dropping.asked, Dropping.honoursRange) = (drops, [], honoursRange)
        return try temporaryLibrary().models.appending(path: "big.gguf.part")
    }

    @Test func goesOnAfterALostConnection() async throws {
        let part = try start(drops: 2)
        try await downloader.fetch(url, to: part, bytes: 100_000) { _ in }
        #expect(try Data(contentsOf: part) == Dropping.content)
        #expect(Dropping.asked.count == 3 && Dropping.asked[0] == nil && Dropping.asked[1] != nil && Dropping.asked[2] != nil)
    }

    @Test func goesOnWithWhatAnEarlierRunLeft() async throws {
        let part = try start(drops: 0)
        try Dropping.content.prefix(40_000).write(to: part)
        try await downloader.fetch(url, to: part, bytes: 100_000) { _ in }
        #expect(Dropping.asked == ["bytes=40000-"])
        #expect(try Data(contentsOf: part) == Dropping.content)
        // Complete already: nothing is asked for.
        try await downloader.fetch(url, to: part, bytes: 100_000) { _ in }
        #expect(Dropping.asked.count == 1)
    }

    @Test func aServerThatStartsOverDoesNotDamageTheFile() async throws {
        let part = try start(drops: 1, honoursRange: false)
        try await downloader.fetch(url, to: part, bytes: 100_000) { _ in }
        #expect(try Data(contentsOf: part) == Dropping.content)
    }

    @Test func aModelOfSeveralFilesIsThereWhenAllOfThemAreRight() async throws {
        let folder = try start(drops: 1).deletingLastPathComponent().appending(path: "neural"), right = ModelFiles.File("a.bin", 100_000, hash)
        var model = ModelFiles(source: URL(string: "https://models.test/repo/resolve/1234")!, files: [right, .init("net.mlmodelc/weights/w.bin", 100_000, hash)])
        let done = OSAllocatedUnfairLock<[Double]>(initialState: [])
        try await model.fetch(into: folder, with: downloader) { share in done.withLock { $0.append(share) } }
        #expect(model.isComplete(in: folder) && Dropping.asked.count == 3)
        #expect(try Data(contentsOf: folder.appending(path: "net.mlmodelc/weights/w.bin")) == Dropping.content)
        #expect(done.withLock { $0 == $0.sorted() && $0.last == 1 && $0.contains(0.5) })

        // One file is lost: only that one is fetched again, and what an earlier try left of it is used.
        try FileManager.default.removeItem(at: folder.appending(path: "a.bin"))
        try Dropping.content.prefix(30_000).write(to: folder.appending(path: "a.bin.part"))
        #expect(!model.isComplete(in: folder))
        Dropping.asked = []
        try await model.fetch(into: folder, with: downloader) { _ in }
        #expect(Dropping.asked == ["bytes=30000-"] && model.isComplete(in: folder))

        // Not what was published: refused, and nothing of it stays.
        model.files.append(.init("bad.bin", 100_000, String(repeating: "0", count: 64)))
        await #expect(throws: ServiceError.self) { try await model.fetch(into: folder, with: downloader) { _ in } }
        #expect(!model.isComplete(in: folder) && Downloader.size(folder.appending(path: "bad.bin.part")) == 0)
    }

    @Test func givesUpWhenNothingComesAndKeepsWhatIsThere() async throws {
        let part = try start(drops: 1000)
        await #expect(throws: URLError.self) { try await downloader.fetch(url, to: part, bytes: 100_000) { _ in } }
        #expect(Downloader.size(part) > 90_000)
    }
}

/// D5
@Suite struct SocketTests {
    @Test func messagesArriveWholeThroughAFileOnlyTheUserCanOpen() async throws {
        let path = "/tmp/quorum-\(UUID().uuidString.prefix(8)).sock", got = OSAllocatedUnfairLock<[Data]>(initialState: [])
        let server = try LocalSocket(path: path, accepts: { $0 == getpid() }) { message in got.withLock { $0.append(message) } }
        let mode = try FileManager.default.attributesOfItem(atPath: path)[.posixPermissions] as? Int
        #expect(mode == 0o600)
        let client = LocalSocket.Client(path: path), long = Data(repeating: 7, count: 300_000)
        for message in [Data("một".utf8), long, Data()] { #expect(client.send(message) == .sent) }
        try await until { got.withLock { $0.count } == 3 }
        #expect(got.withLock { $0 } == [Data("một".utf8), long, Data()])

        // The app is started again: the same client finds the new one.
        server.stop()
        #expect(client.send(Data("lost".utf8)) != .refused)
        let again = try LocalSocket(path: path, accepts: { _ in true }) { message in got.withLock { $0.append(message) } }
        defer { again.stop() }
        while client.send(Data("hai".utf8)) != .sent { try await Task.sleep(for: .milliseconds(5)) }
        try await until { got.withLock { $0.last } == Data("hai".utf8) }
    }

    @Test func aStrangerIsTurnedAwayUnread() async throws {
        let path = "/tmp/quorum-\(UUID().uuidString.prefix(8)).sock"
        let server = try LocalSocket(path: path, accepts: { _ in false }) { _ in Issue.record("read a stranger") }
        defer { server.stop() }
        #expect(LocalSocket.Client(path: path).send(Data("fake".utf8)) == .refused)
        #expect(LocalSocket.program(getpid())?.hasPrefix("/") == true)
    }
}
