import AppKit
import QuorumCore

/// Ollama on this Mac as the user meets it: which models it has, and downloading one. A Mac without Ollama gets its engine along with
/// the first model, so nobody has to install a second app.
@MainActor @Observable
final class LocalAI {
    enum Status: Equatable { case unknown, missing, ready, pulling(String, Double), failed(String) }

    private(set) var status = Status.unknown
    private(set) var models: [String] = []
    @ObservationIgnored private var check: Task<Void, Never>?
    @ObservationIgnored private var download: Task<Void, Never>?

    /// Starts the server for the moment it takes to ask.
    func refresh() {
        guard check == nil, download == nil else { return }
        guard OllamaServer.binary != nil else { return status = .missing }
        check = Task {
            do {
                models = try await list()
                if download == nil { status = .ready }
            } catch { if download == nil { status = .failed(error.localizedDescription) } }
            check = nil
        }
    }

    private func list() async throws -> [String] {
        let server = try await OllamaServer.start(for: .local)
        defer { withExtendedLifetime(server) {} }
        return try await LLMClient().models(.local, key: "")
    }

    /// Looks at the disk, so that no server has to run for the answer.
    func has(_ model: String) -> Bool {
        if models.contains(model) { return true }
        let parts = model.split(separator: ":")
        guard parts.count == 2, OllamaServer.binary != nil else { return false }
        // "qwen3.5:9b", "somebody/model:tag" or "hf.co/somebody/model:tag"
        let steps = parts[0].split(separator: "/").count, place = steps == 1 ? "registry.ollama.ai/library/" : steps == 2 ? "registry.ollama.ai/" : ""
        let folder = ProcessInfo.processInfo.environment["OLLAMA_MODELS"] ?? NSHomeDirectory() + "/.ollama/models"
        return FileManager.default.fileExists(atPath: "\(folder)/manifests/\(place)\(parts[0])/\(parts[1])")
    }

    /// What a download of `bytes` fetches in all.
    static func total(_ bytes: Int64) -> Int64 { bytes + (OllamaServer.binary == nil ? OllamaEngine.bytes : 0) }

    /// `bytes` is the size of the model where it is known; it weighs the engine against it in the progress.
    func pull(_ model: String, bytes: Int64 = 0, done: @escaping @MainActor () -> Void = {}) {
        guard download == nil else { return }
        status = .pulling(model, 0)
        download = Task {
            // The app asks again whenever it comes to the front, often with the very click that starts this.
            await check?.value
            do {
                let report: @Sendable (Double) -> Void = { [weak self] part in
                    Task { @MainActor in if case .pulling = self?.status { self?.status = .pulling(model, part) } }
                }
                var before = 0.0
                if OllamaServer.binary == nil {
                    let share = Double(OllamaEngine.bytes) / Double(OllamaEngine.bytes + max(bytes, OllamaEngine.bytes))
                    try await OllamaEngine.install { report($0 * share) }
                    before = share
                }
                let start = before
                let server = try await OllamaServer.start(for: .local)
                try await OllamaClient().pull(model, from: LLMProvider.local.baseURL) { report(start + $0 * (1 - start)) }
                models = try await LLMClient().models(.local, key: "")
                withExtendedLifetime(server) {}
                status = .ready
                done()
            } catch {
                status = Task.isCancelled ? (OllamaServer.binary == nil ? .missing : .ready) : .failed(error.localizedDescription)
            }
            download = nil
        }
    }

    func cancel() { download?.cancel() }
}

/// The command line part of Ollama from its own release, kept in Quorum's folder and used only when the Mac has no Ollama.
enum OllamaEngine {
    static let bytes: Int64 = 199_141_603
    private static let url = URL(string: "https://github.com/ollama/ollama/releases/download/v0.40.26/ollama-darwin.tgz")!
    private static let sha256 = "9398294c675959cbe0e01aa87682dc01efd36a38d307eaa7ce1ba4bae040ab3c"

    /// Set once at the start of the app.
    nonisolated(unsafe) static var folder: URL?
    static var binary: String { folder?.appending(path: "ollama").path ?? "" }

    @MainActor static func install(progress: @escaping @Sendable (Double) -> Void) async throws {
        guard let folder else { return }
        let file = folder.deletingLastPathComponent().appending(path: "ollama.tgz.part")
        try await Downloader().fetch(url, to: file, bytes: bytes, progress: progress)
        try await offMain {
            defer { try? FileManager.default.removeItem(at: file) }
            guard try ModelFiles.sha256(file) == sha256 else { throw ServiceError(tr("The download is damaged. Try again.")) }
            // Unpacked beside its place and moved there whole, so that half an engine is never taken for one.
            let fresh = folder.deletingLastPathComponent().appending(path: "ollama.new")
            try? FileManager.default.removeItem(at: fresh)
            try FileManager.default.createDirectory(at: fresh, withIntermediateDirectories: true)
            let tar = Process()
            tar.executableURL = URL(filePath: "/usr/bin/tar")
            tar.arguments = ["-xzf", file.path, "-C", fresh.path]
            try tar.run()
            tar.waitUntilExit()
            guard tar.terminationStatus == 0 else { throw ServiceError(tr("The download is damaged. Try again.")) }
            try? FileManager.default.removeItem(at: folder)
            try FileManager.default.moveItem(at: fresh, to: folder)
        }
    }
}
