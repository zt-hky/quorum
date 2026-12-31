import CryptoKit
import Foundation

/// The files of one model as they were published: all of them, unchanged, or it is not there.
public struct ModelFiles: Hashable, Sendable {
    public struct File: Hashable, Sendable {
        /// Below `source`, and below the folder of the model.
        public var path: String
        public var bytes: Int64
        public var sha256: String

        public init(_ path: String, _ bytes: Int64, _ sha256: String) {
            self.path = path
            self.bytes = bytes
            self.sha256 = sha256
        }
    }

    public var source: URL
    public var files: [File]

    public init(source: URL, files: [File]) {
        self.source = source
        self.files = files
    }

    public var bytes: Int64 { files.reduce(0) { $0 + $1.bytes } }

    /// By size alone: `fetch` puts a file in its place only after it checked the content.
    public func isComplete(in folder: URL) -> Bool { files.allSatisfy { Downloader.size(folder.appending(path: $0.path)) == $0.bytes } }

    /// Brings what is missing. What was fetched stays after a lost connection, "Cancel" or a restart, and the next try goes on from there.
    public func fetch(into folder: URL, with downloader: Downloader, progress: @escaping @Sendable (Double) -> Void) async throws {
        let total = Double(max(bytes, 1))
        var before: Int64 = 0
        for file in files {
            let target = folder.appending(path: file.path)
            if Downloader.size(target) != file.bytes {
                let part = target.appendingPathExtension("part"), done = before
                try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                try await downloader.fetch(source.appending(path: file.path), to: part, bytes: file.bytes) { share in
                    progress((Double(done) + share * Double(file.bytes)) / total)
                }
                guard try await offMain({ try Self.sha256(part) }) == file.sha256 else {
                    try FileManager.default.removeItem(at: part)
                    throw ServiceError(tr("The download is damaged. Try again."))
                }
                try? FileManager.default.removeItem(at: target)
                try FileManager.default.moveItem(at: part, to: target)
            }
            before += file.bytes
            progress(Double(before) / total)
        }
    }

    public static func sha256(_ file: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var hash = SHA256()
        while let chunk = try autoreleasepool(invoking: { try handle.read(upToCount: 8 << 20) }), !chunk.isEmpty { hash.update(data: chunk) }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
