import Foundation
import os

/// Audio files a service still holds, until it confirms that they are deleted. Kept on disk, so that quitting the app in the
/// middle of a run forgets none.
public final class Uploads: Sendable {
    public struct File: Codable, Hashable, Sendable {
        var id = UUID()
        /// Whose key opens it.
        public var engine: String
        var baseURL: String
        var name: String
        var at = Date.now
    }

    private let url: URL
    private let list: OSAllocatedUnfairLock<[File]>

    public init(library: Library) {
        url = library.root.appending(path: "uploads.json")
        // The service itself deletes what is older than two days.
        list = OSAllocatedUnfairLock(initialState: ((try? Library.read([File].self, url)) ?? []).filter { $0.at > .now.addingTimeInterval(-48 * 3600) })
    }

    public var files: [File] { list.withLock { $0 } }

    func add(_ file: File) { change { $0.append(file) } }
    func remove(_ file: File) { change { $0.removeAll { $0.id == file.id } } }

    private func change(_ work: @Sendable (inout [File]) -> Void) {
        list.withLock {
            work(&$0)
            try? Library.write($0, url)
        }
    }
}
