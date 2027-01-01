import AVFoundation
import CryptoKit
import Foundation
import os

// Meetings of two devices kept the same through a folder both can see, which is meant to be in iCloud Drive:
//
//     quorum.json                  the format of the folder
//     meetings/<id>/               meeting.json, transcripts, minutes, voices.json, peaks, the sound as AAC and sound.json
//     deleted/<id>.json            a meeting the user deleted by hand
//
// Each device remembers in `sync/<folder>/<id>.json` what every file was when both sides last agreed, which tells a change here from a
// change there. A file that is only missing is never taken for a deletion.

public actor Syncer {
    public struct Report: Equatable, Sendable {
        public var added: [String] = []
        public var changed: [String] = []
        public var removed: [String] = []
        /// Meetings whose sound files were replaced here.
        public var resounded: [String] = []
        /// Meetings whose files iCloud has not brought yet.
        public var waiting = 0
        /// Meetings left alone because something is at work on them.
        public var held = 0
        /// What went wrong with single meetings; the others went through.
        public var problem: String?
        public init() {}
    }

    /// What reaches beyond the library and the folder, so that a test can stand in for iCloud and the Trash.
    public struct Outside: Sendable {
        public var trash: @Sendable (URL) throws -> Void = { try Library.discard($0) }
        /// The copies iCloud made of a file that both devices wrote at once.
        public var conflicts: @Sendable (URL) throws -> [Data] = { url in
            guard try url.resourceValues(forKeys: [.ubiquitousItemHasUnresolvedConflictsKey]).ubiquitousItemHasUnresolvedConflicts == true else { return [] }
            return try (NSFileVersion.unresolvedConflictVersionsOfItem(at: url) ?? []).map { try Data(contentsOf: $0.url) }
        }
        public var resolve: @Sendable (URL) throws -> Void = { url in
            for version in NSFileVersion.unresolvedConflictVersionsOfItem(at: url) ?? [] { version.isResolved = true }
            try NSFileVersion.removeOtherVersionsOfItem(at: url)
        }
        /// Told of each file of the folder before it is read.
        public var reading: @Sendable (URL) -> Void = { _ in }
        public init() {}
    }

    /// Something is at work on the meeting, or it changed since it was read: it is left for the next run.
    public struct Held: Error { public init() {} }

    /// Does `work`, which writes into a meeting, where nothing else can write to it meanwhile, and takes over what it wrote.
    public typealias Commit = @Sendable (String, @Sendable () throws -> Void) async throws -> Void

    private static let format = 1
    /// The tour's made-up meeting stays with its device, and may be deleted and made again.
    private static let sample = "sample"
    /// How many agreed states of the details are kept, among which a conflict copy finds the one both sides started from.
    private static let history = 16
    /// AAC loses or adds up to this many samples at the ends; more missing is a file that is not whole.
    private static let slack = 4096

    private let library: Library
    private let picked: URL
    private let keepsM4A: Bool
    private let outside: Outside
    private let place: String
    /// What was agreed with this folder; another folder has its own.
    private let memory: URL
    /// The folder the meetings are in: the picked one or its `Quorum`.
    private var root: URL
    /// Encoding and coordinated access block for long, which must not happen on the threads all async work shares.
    private let queue = DispatchSerialQueue(label: "vn.io.kyng.quorum.sync")
    private let coordination = OSAllocatedUnfairLock(uncheckedState: (current: NSFileCoordinator?.none, isStopped: false))

    public nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }

    /// `keepsM4A`: sound that arrives stays small, as on a phone. Without it the two tracks of a recording are made again.
    public init(library: Library, folder: URL, keepsM4A: Bool, outside: Outside = Outside()) {
        self.library = library
        picked = folder
        root = folder
        self.keepsM4A = keepsM4A
        self.outside = outside
        place = Self.place(of: folder)
        let key = SHA256.hash(data: Data(folder.standardizedFileURL.path.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
        memory = library.root.appending(path: "sync/\(key)")
    }

    /// The folder as the user knows it.
    public static func place(of folder: URL) -> String {
        let parts = folder.standardizedFileURL.pathComponents
        guard let cloud = parts.lastIndex(of: "com~apple~CloudDocs") else { return folder.lastPathComponent }
        return (["iCloud Drive"] + parts[(cloud + 1)...]).joined(separator: " › ")
    }

    /// The user deleted this meeting by hand, or it became part of `joinedInto`. Noted on disk, so that it also works while a run is on,
    /// and kept until the other side was told.
    public static func forget(_ id: String, in library: Library, joinedInto: String? = nil) {
        guard id != sample else { return }
        let folder = library.root.appending(path: "sync-deleted")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? Data((joinedInto ?? "").utf8).write(to: folder.appending(path: id))
    }

    /// Ends the syncer: a coordinated access it waits for is given up.
    public nonisolated func stop() {
        coordination.withLockUnchecked { state in
            state.isStopped = true
            state.current?.cancel()
        }
    }

    /// Brings both sides together. `busy` says of a meeting that nothing may touch it now. Every write into a meeting goes through
    /// `commit`; `landed` is told of each meeting that changed on this device.
    public func run(busy: @escaping @Sendable (String) async -> Bool, commit: @escaping Commit = { _, work in try work() },
                    landed: @Sendable (Report) async -> Void = { _ in }) async throws -> Report {
        do { return try await pass(busy, commit, landed) } catch {
            if coordination.withLockUnchecked({ $0.isStopped }) { throw CancellationError() }
            throw Self.fatal(error) ?? error
        }
    }

    // MARK: The run

    private func pass(_ busy: @escaping @Sendable (String) async -> Bool, _ commit: @escaping Commit,
                      _ landed: @Sendable (Report) async -> Void) async throws -> Report {
        try checkFolder()
        root = try resolve()
        var report = Report()
        let header = root.appending(path: "quorum.json")
        if let item = try Self.list(root)["quorum.json"] {
            guard item.state == .current else {
                Self.download(item)
                report.waiting = 1
                return report
            }
            struct Header: Decodable { var format: Int }
            let data = try read(item)
            guard let found = try? JSONDecoder().decode(Header.self, from: data), found.format <= Self.format else {
                throw ServiceError(tr("The sync folder was written by a newer version of Quorum. Update Quorum on this device."))
            }
        } else {
            try send(Data(#"{"format":\#(Self.format)}"#.utf8), to: header, .details, meeting: nil)
        }

        let scratch = library.root.appending(path: "sync-tmp")
        try? FileManager.default.removeItem(at: scratch)
        defer { try? FileManager.default.removeItem(at: scratch) }
        try FileManager.default.createDirectory(at: memory, withIntermediateDirectories: true)

        let deleted = try Self.list(root.appending(path: "deleted"))
        let marks = (try? FileManager.default.contentsOfDirectory(atPath: library.root.appending(path: "sync-deleted").path)) ?? []
        var ids = Set(try FileManager.default.contentsOfDirectory(atPath: library.meetings.path))
        ids.formUnion(try Self.list(root.appending(path: "meetings")).keys)
        ids.formUnion(deleted.keys.map { ($0 as NSString).deletingPathExtension })
        ids.formUnion(marks)
        ids.formUnion(try FileManager.default.contentsOfDirectory(atPath: memory.path).map { ($0 as NSString).deletingPathExtension })
        // The parts of a join go after the meeting they became, which has to be over there first.
        let parts = Set(marks.filter { !mark($0).isEmpty })

        for id in ids.sorted(by: { (parts.contains($0) ? 1 : 0, $0) < (parts.contains($1) ? 1 : 0, $1) }) where !id.hasPrefix(".") && id != Self.sample {
            try Task.checkCancellation()
            let before = known(id)
            let one = One(id: id, busy: busy, commit: commit, known: before, scratch: scratch.appending(path: UUID().uuidString))
            var result = Report(), failure: Error?
            do {
                try await sync(one, tombstone: deleted["\(id).json"], into: &result)
            } catch is Held {
                result.held += 1
            } catch is NotYet {
                one.remote.values.filter { $0.state != .current }.forEach(Self.download)
                result.waiting += 1
            } catch let error as CancellationError {
                failure = error
            } catch {
                if let fatal = Self.fatal(error) { failure = fatal } else {
                    do { try checkFolder() } catch { failure = error }
                    let title = library.meeting(id)?.title ?? id
                    report.problem = report.problem ?? tr("“\(title)” could not be synced: \(error.localizedDescription)")
                }
            }
            // What was agreed is noted whatever happened: the app may be killed before the run ends.
            if one.isGone { try? FileManager.default.removeItem(at: stateFile(id)) } else if one.known != before {
                try JSONEncoder().encode(one.known).write(to: stateFile(id), options: .atomic)
            }
            if one.changed { result.changed.append(id) }
            report.waiting += result.waiting
            report.held += result.held
            report.added += result.added
            report.changed += result.changed
            report.removed += result.removed
            report.resounded += result.resounded
            if !result.added.isEmpty || !result.changed.isEmpty || !result.removed.isEmpty { await landed(result) }
            if let failure { throw failure }
        }
        return report
    }

    private func checkFolder() throws {
        var isFolder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: picked.path, isDirectory: &isFolder), isFolder.boolValue else {
            throw ServiceError(tr("The sync folder is not there. Choose it again."))
        }
    }

    /// Picking the top of iCloud Drive on both devices is enough.
    private func resolve() throws -> URL {
        if picked.lastPathComponent == "Quorum" { return picked }
        if try Self.list(picked)["quorum.json"] != nil { return picked }
        let folder = picked.appending(path: "Quorum")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    // MARK: One meeting

    private func sync(_ one: One, tombstone: Item?, into report: inout Report) async throws {
        let id = one.id, remote = root.appending(path: "meetings").appending(path: id)
        let exists = FileManager.default.fileExists(atPath: library.folder(id).path)
        let markFile = library.root.appending(path: "sync-deleted").appending(path: id)
        if FileManager.default.fileExists(atPath: markFile.path) {
            if !exists, try await bury(one, tombstone, markFile, into: &report) { return }
            // Back again, out of the Trash perhaps, or changed elsewhere in a way the user had not seen when deleting it.
            try? FileManager.default.removeItem(at: markFile)
        }
        if let tombstone {
            guard exists else {
                one.isGone = true
                return
            }
            guard try await isMine(one) else { return }
            let stone = try JSONDecoder().decode(Tombstone.self, from: read(tombstone))
            let documents = stone.documents, library = library
            if !one.known.hashes.isEmpty, Self.isCovered(id, by: documents, in: library) {
                // A part of a join waits until the joined recording is here too.
                if let into = stone.into, let frames = stone.frames,
                   FileManager.default.fileExists(atPath: library.folder(into).path) || FileManager.default.fileExists(atPath: root.appending(path: "meetings/\(into)").path),
                   localSound(into).length < frames {
                    report.waiting += 1
                    return
                }
                let trash = outside.trash
                try await one.commit(id) {
                    guard Self.isCovered(id, by: documents, in: library) else { throw Held() }
                    try library.delete(id, trash: trash)
                }
                one.isGone = true
                report.removed.append(id)
                return
            }
            // It holds what the one who deleted it never saw, so it stays.
            try remove(tombstone.url)
        }

        one.remote = try listing(remote)
        if !exists {
            guard !one.remote.isEmpty else {
                one.isGone = true
                return
            }
            // Nothing is here, so nothing was agreed on.
            one.known = Known()
            try await pull(one)
            report.added.append(id)
            return
        }
        guard try await isMine(one) else { return }
        if let item = one.remote["retired.json"] { one.retired = try JSONDecoder().decode([String: [String]].self, from: read(item)) }
        for name in one.remote.keys.filter(Self.isDocument).sorted() { try await settle(name, one) }
        if try await sound(one) {
            report.resounded.append(id)
        }
        let names = Set(localDocuments(id).keys).union(one.remote.keys.filter(Self.isDocument)).union(one.known.hashes.keys)
        // The details go last: they name the rest.
        for name in names.sorted(by: { ($0 == "meeting.json" ? 1 : 0, $0) < ($1 == "meeting.json" ? 1 : 0, $1) }) {
            try await document(name, one)
        }
    }

    /// A meeting that may be read and written now. A recording stays with its device until it ends.
    private func isMine(_ one: One) async throws -> Bool {
        guard let data = try? Data(contentsOf: library.folder(one.id).appending(path: "meeting.json")),
              let details = try? Self.canonical(data).object, details["state"] as? String != Meeting.State.recording.rawValue,
              !library.isBeingRecorded(one.id) else { return false }
        try await free(one)
        return true
    }

    private func free(_ one: One) async throws {
        let mark = library.root.appending(path: "sync-deleted").appending(path: one.id)
        if await one.busy(one.id) || library.isBeingRecorded(one.id) || FileManager.default.fileExists(atPath: mark.path) { throw Held() }
    }

    /// A meeting of the other side, made beside the meetings and moved into place whole.
    private func pull(_ one: One) async throws {
        guard one.remote["meeting.json"] != nil, let info = try remoteSound(one) else { throw NotYet() }
        if let item = one.remote["retired.json"] { one.retired = try JSONDecoder().decode([String: [String]].self, from: read(item)) }
        defer { try? FileManager.default.removeItem(at: one.scratch) }
        let staging = Library(reading: one.scratch), folder = staging.folder(one.id)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for (name, item) in one.remote where Self.isDocument(name) {
            var data = try read(item)
            if name == "meeting.json" { data = try Self.canonical(data).data } else if one.retired[name]?.contains(Self.digest(data)) == true { continue }
            let url = folder.appending(path: name)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url)
            agree(name, data, one)
        }
        _ = try fetchSound(one, info, into: folder)
        if keepsM4A { try JSONEncoder().encode(info).write(to: folder.appending(path: "sound.json")) }
        // What the details name must be here, or the meeting is still on its way.
        guard let meeting = staging.meeting(one.id),
              meeting.transcriptID.map({ id in staging.transcripts(one.id).contains { $0.id == id } }) ?? true,
              meeting.minutesID.map({ id in staging.minutes(one.id).contains { $0.id == id } }) ?? true else { throw NotYet() }
        try await free(one)
        let destination = library.folder(one.id)
        try await one.commit(one.id) {
            guard !FileManager.default.fileExists(atPath: destination.path) else { throw Held() }
            try FileManager.default.moveItem(at: folder, to: destination)
        }
    }

    // MARK: Deletion

    /// Says that a meeting was deleted, with what its documents were then: a device that has more keeps it.
    private struct Tombstone: Codable {
        var at: String
        var documents: [String: String]
        /// The meeting this one was joined into, and how long that is.
        var into: String?
        var frames: Int?
    }

    private func mark(_ id: String) -> String {
        (try? String(contentsOf: library.root.appending(path: "sync-deleted").appending(path: id), encoding: .utf8)) ?? ""
    }

    /// Tells the other side of a deletion. False when the folder holds something of the meeting that was never seen here, which
    /// brings the meeting back.
    private func bury(_ one: One, _ tombstone: Item?, _ markFile: URL, into report: inout Report) async throws -> Bool {
        let id = one.id, remote = root.appending(path: "meetings/\(id)"), into = mark(id)
        var frames: Int?
        if !into.isEmpty, FileManager.default.fileExists(atPath: library.folder(into).path) {
            // The sound of the parts is safe elsewhere only once the joined recording is in the folder.
            guard let length = try shared(into) else {
                report.held += 1
                return true
            }
            frames = length
        }
        one.remote = try listing(remote)
        var isUnseen = false
        for (name, item) in one.remote where Self.isDocument(name) {
            if try remoteHash(item, name, one) != one.known.hashes[name] { isUnseen = true }
        }
        // A meeting without its sound.json is what is left of a push of this device that was cut off.
        if isUnseen, !one.known.hashes.isEmpty || one.remote["sound.json"] != nil { return false }
        if tombstone == nil {
            let stone = Tombstone(at: Date.now.formatted(.iso8601), documents: one.known.hashes, into: into.isEmpty ? nil : into, frames: frames)
            try send(JSONEncoder().encode(stone), to: root.appending(path: "deleted/\(id).json"), .details, meeting: id)
        }
        try remove(remote)
        try FileManager.default.removeItem(at: markFile)
        one.isGone = true
        return true
    }

    /// The length of a recording that is in the folder with all of its sound, and its details as they are here.
    private func shared(_ id: String) throws -> Int? {
        let folder = root.appending(path: "meetings/\(id)"), files = try Self.list(folder)
        guard let item = files["sound.json"], let info = try? JSONDecoder().decode(Sound.self, from: read(item)),
              info.length >= localSound(id).length, info.files.keys.allSatisfy({ files[$0] != nil }),
              known(id).hashes["meeting.json"] != nil else { return nil }
        return info.length
    }

    private static func isCovered(_ id: String, by documents: [String: String], in library: Library) -> Bool {
        localDocuments(id, in: library).allSatisfy { name, url in
            guard let data = try? Data(contentsOf: url), let hash = try? fingerprint(name, data) else { return false }
            return documents[name] == hash
        }
    }

    // MARK: Documents

    private static func isDocument(_ name: String) -> Bool {
        name == "meeting.json" || name == "voices.json" || (name.hasPrefix("transcripts/") || name.hasPrefix("minutes/")) && name.hasSuffix(".json")
    }

    private static func localDocuments(_ id: String, in library: Library) -> [String: URL] {
        let folder = library.folder(id)
        var out: [String: URL] = [:]
        for name in ["meeting.json", "voices.json"] {
            let url = folder.appending(path: name)
            if FileManager.default.fileExists(atPath: url.path) { out[name] = url }
        }
        for kind in ["transcripts", "minutes"] {
            for file in (try? FileManager.default.contentsOfDirectory(atPath: folder.appending(path: kind).path)) ?? []
            where file.hasSuffix(".json") && !file.hasPrefix(".") { out["\(kind)/\(file)"] = folder.appending(path: "\(kind)/\(file)") }
        }
        return out
    }

    private func localDocuments(_ id: String) -> [String: URL] { Self.localDocuments(id, in: library) }

    private func document(_ name: String, _ one: One) async throws {
        let url = library.folder(one.id).appending(path: name), item = one.remote[name]
        let mine = try hash(url, name, &one.known.local), theirs = try item.map { try remoteHash($0, name, one) }
        let base = one.known.hashes[name]
        switch (mine, theirs) {
        case (nil, nil): one.known.hashes[name] = nil
        case let (mine?, nil):
            // Removed on purpose on the other side, and not changed here.
            if one.retired[name]?.contains(mine) == true { try await drop(name, mine, one) } else { try push(name, one) }
        case let (nil, theirs?):
            if one.retired[name]?.contains(theirs) == true {
                try remove(item!.url)
                one.known.hashes[name] = nil
            } else if name != "meeting.json", theirs == base, try !Self.isEdited(name, read(item!)) {
                // Removed here, as by a join: nothing else takes a single result away.
                try retire(name, theirs, item!, one)
            } else {
                try await take(name, item!, expecting: nil, one)
            }
        case let (mine?, theirs?):
            if mine == theirs {
                if base != mine { agree(name, try Self.compared(name, Data(contentsOf: url)), one) }
            } else if theirs == base {
                try push(name, one)
            } else if mine == base {
                try await take(name, item!, expecting: mine, one)
            } else if name == "meeting.json" {
                try await mergeDetails(item!, expecting: mine, one)
            } else if name.hasPrefix("transcripts/") {
                try await choose(Transcript.self, name, item!, expecting: mine, one)
            } else if name.hasPrefix("minutes/") {
                try await choose(MinutesRun.self, name, item!, expecting: mine, one)
            } else {
                try push(name, one)
            }
        }
    }

    /// What both sides have now.
    private func agree(_ name: String, _ data: Data, _ one: One) {
        one.known.hashes[name] = Self.digest(data)
        if name == "meeting.json", one.known.details.last != data { one.known.details = (one.known.details + [data]).suffix(Self.history) }
    }

    private func push(_ name: String, _ one: One) throws {
        let data = try Self.compared(name, Data(contentsOf: library.folder(one.id).appending(path: name)))
        try send(data, name, one)
        agree(name, data, one)
    }

    /// The file of the other side in place of this one, which must still be the one that was compared.
    private func take(_ name: String, _ item: Item, expecting: String?, _ one: One) async throws {
        let was = try local(name, expecting: expecting, one)
        var data = try read(item)
        if name == "meeting.json" {
            let theirs = try Self.canonical(data)
            try await land(Self.keepingOwn(theirs.object, was), name, was: was, one)
            data = theirs.data
        } else {
            try await land(data, name, was: was, one)
        }
        agree(name, data, one)
    }

    /// The file here as it is now, unless it is no longer what was compared.
    private func local(_ name: String, expecting: String?, _ one: One) throws -> Data? {
        let data = try? Data(contentsOf: library.folder(one.id).appending(path: name))
        guard try data.map({ try Self.fingerprint(name, $0) }) == expecting else { throw Held() }
        return data
    }

    /// Into the library, unless the file changed since it was read.
    private func land(_ data: Data, _ name: String, was: Data?, _ one: One) async throws {
        let folder = library.folder(one.id), url = folder.appending(path: name)
        try await free(one)
        try await one.commit(one.id) {
            guard FileManager.default.fileExists(atPath: folder.path), (try? Data(contentsOf: url)) == was else { throw Held() }
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
        }
        one.changed = true
    }

    private func drop(_ name: String, _ hash: String, _ one: One) async throws {
        let url = library.folder(one.id).appending(path: name), was = try local(name, expecting: hash, one)
        try await free(one)
        try await one.commit(one.id) {
            guard (try? Data(contentsOf: url)) == was else { throw Held() }
            try FileManager.default.removeItem(at: url)
        }
        one.known.hashes[name] = nil
        one.changed = true
    }

    /// Takes a document out of the folder and says so, or the other side would bring it back.
    private func retire(_ name: String, _ hash: String, _ item: Item, _ one: One) throws {
        one.retired[name, default: []].append(hash)
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        try send(encoder.encode(one.retired), "retired.json", one)
        try remove(item.url)
        one.known.hashes[name] = nil
    }

    // MARK: Both sides changed

    /// What stays with its device: where this one sent the meeting and what happened to its work here.
    private static let own = ["sent", "told", "problems", "stopped", "continues"]
    /// Sets, which are written in any order.
    private static let sets = ["recognised", "refused", "merged", "onMic"]

    /// The details as both sides compare them, and the same as a file.
    private static func canonical(_ data: Data) throws -> (object: [String: Any], data: Data) {
        guard var object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw CocoaError(.fileReadCorruptFile) }
        for key in own { object[key] = nil }
        for key in sets { if let list = object[key] as? [String] { object[key] = list.sorted() } }
        return (object, try serialized(object))
    }

    private static func serialized(_ object: [String: Any]) throws -> Data {
        try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])
    }

    /// A document in the form both sides compare.
    private static func compared(_ name: String, _ data: Data) throws -> Data { name == "meeting.json" ? try canonical(data).data : data }

    private static func fingerprint(_ name: String, _ data: Data) throws -> String { try digest(compared(name, data)) }

    /// Details from the other side, with what is this device's own.
    private static func keepingOwn(_ object: [String: Any], _ local: Data?) throws -> Data {
        var object = object
        if let local, let mine = try JSONSerialization.jsonObject(with: local) as? [String: Any] {
            for key in own { object[key] = mine[key] }
        }
        return try serialized(object)
    }

    private static func isSame(_ a: Any?, _ b: Any?) -> Bool {
        guard let a, let b else { return a == nil && b == nil }
        return (a as! NSObject).isEqual(b)
    }

    /// Field by field against what both had: a side that did not touch a field yields, and of two edits the one of this device stays.
    /// Of notes both are kept. Without a common state this device cannot tell that it changed anything, and the other side is taken.
    private static func merge(_ mine: [String: Any], _ theirs: [String: Any], base: [String: Any]?) -> [String: Any] {
        var out: [String: Any] = [:]
        for key in Set(mine.keys).union(theirs.keys) {
            let m = mine[key], t = theirs[key], b = base?[key]
            if base != nil, isSame(m, b) {
                out[key] = t
            } else if base != nil, isSame(t, b) {
                out[key] = m
            } else if isSame(m, t) {
                out[key] = m
            } else if key == "notes", let m = m as? String, let t = t as? String {
                out[key] = Meeting.merged(notes: m, t, base: b as? String)
            // A prompt is one thing: the name of one and the text of another would be neither.
            } else if key != "prompt", let m = m as? [String: Any], let t = t as? [String: Any] {
                out[key] = merge(m, t, base: base.map { _ in b as? [String: Any] ?? [:] })
            } else if sets.contains(key), let m = m as? [String], let t = t as? [String] {
                let b = Set(b as? [String] ?? []), m = Set(m), t = Set(t)
                out[key] = m.intersection(t).union(m.subtracting(b)).union(t.subtracting(b)).sorted()
            } else {
                out[key] = base == nil ? t ?? m : m
            }
        }
        return out
    }

    private static func mergeMeeting(_ mine: [String: Any], _ theirs: [String: Any], base: [String: Any]?) -> [String: Any] {
        var out = merge(mine, theirs, base: base)
        // A title the user typed is worth more than one the app or the minutes gave.
        let typed = (mine["titleEdited"] as? Bool == true, theirs["titleEdited"] as? Bool == true)
        if typed.0 != typed.1 {
            out["title"] = (typed.0 ? mine : theirs)["title"]
            out["titleEdited"] = true
        }
        return out
    }

    private static func distance(_ a: [String: Any], _ b: [String: Any]) -> Int {
        Set(a.keys).union(b.keys).reduce(0) { count, key in
            if isSame(a[key], b[key]) { return count }
            if let x = a[key] as? [String: Any], let y = b[key] as? [String: Any] { return count + distance(x, y) }
            return count + 1
        }
    }

    /// The agreed state two versions come from: the one closest to both, and of equals the older.
    private static func ancestor(_ a: [String: Any], _ b: [String: Any], among history: [Data]) throws -> [String: Any]? {
        var best: (object: [String: Any], distance: Int)?
        for data in history {
            let object = try canonical(data).object, d = distance(object, a) + distance(object, b)
            if d < best?.distance ?? .max { best = (object, d) }
        }
        return best?.object
    }

    private func mergeDetails(_ item: Item, expecting: String, _ one: One) async throws {
        let was = try local("meeting.json", expecting: expecting, one)!
        let mine = try Self.canonical(was), theirs = try Self.canonical(read(item))
        let base = try one.known.details.last.map { try Self.canonical($0).object }
        let merged = Self.mergeMeeting(mine.object, theirs.object, base: base)
        let data = try Self.serialized(merged)
        if data != mine.data { try await land(Self.keepingOwn(merged, was), "meeting.json", was: was, one) }
        if data != theirs.data { try send(data, "meeting.json", one) }
        agree("meeting.json", data, one)
    }

    private struct Head: Decodable {
        var createdAt: Date
        var edited: Bool?
    }

    private static func isEdited(_ name: String, _ data: Data) throws -> Bool {
        if name.hasPrefix("transcripts/") { return try Library.decode(Transcript.self, data).isEdited }
        if name.hasPrefix("minutes/") { return try Library.decode(MinutesRun.self, data).isEdited }
        return false
    }

    /// Whether the second of two results of one name is to keep it: the newer run does. Of one run, and with nothing agreed that
    /// would tell which side changed it, the edited one does.
    private func takesName<T: Versioned>(_ type: T.Type, _ other: Data, over current: Data, agreed: Bool) throws -> Bool {
        // Dates are kept in whole seconds.
        let later = try Library.decode(Head.self, other).createdAt.timeIntervalSince(Library.decode(Head.self, current).createdAt)
        if abs(later) >= 1 { return later > 0 }
        return try !agreed && Library.decode(type, other).isEdited && !Library.decode(type, current).isEdited
    }

    /// Two results of one name: one keeps it, and what the user wrote in the other goes on as a version of its own.
    private func choose<T: Versioned & Equatable>(_ type: T.Type, _ name: String, _ item: Item, expecting: String, _ one: One) async throws {
        let was = try local(name, expecting: expecting, one)!, theirs = try read(item)
        let isTheirs = try takesName(type, theirs, over: was, agreed: one.known.hashes[name] != nil)
        try await keep(type, isTheirs ? was : theirs, beside: name, one)
        if isTheirs {
            try await land(theirs, name, was: was, one)
            agree(name, theirs, one)
        } else {
            try push(name, one)
        }
    }

    /// As "cohere-2@1", on both sides, when it holds work of the user that no file has yet.
    private func keep<T: Versioned & Equatable>(_ type: T.Type, _ data: Data, beside name: String, _ one: One) async throws {
        var new = try Library.decode(type, data)
        guard new.isEdited else { return }
        let kind = (name as NSString).deletingLastPathComponent
        let stem = ((name as NSString).lastPathComponent as NSString).deletingPathExtension, maker = VersionID.maker(of: stem)
        var last = 0
        let local = localDocuments(one.id)
        for other in Set(local.keys).union(one.remote.keys).union(one.known.hashes.keys) where other.hasPrefix("\(kind)/") {
            let stem = ((other as NSString).lastPathComponent as NSString).deletingPathExtension
            guard VersionID.maker(of: stem) == maker else { continue }
            if stem != maker { last = max(last, Int(stem.dropFirst(maker.count + 1)) ?? 0) }
            if other == name { continue }
            guard let content = local[other].flatMap({ try? Data(contentsOf: $0) }), var old = try? Library.decode(type, content) else { continue }
            old.version = new.version
            if old == new { return }
        }
        new.version = last + 1
        let version = "\(kind)/\(VersionID.make(maker, new.version)).json", encoded = try Library.encode(new)
        try await land(encoded, version, was: nil, one)
        try send(encoded, version, one)
        agree(version, encoded, one)
    }

    /// Copies iCloud made because both devices wrote at once: what only they have is taken into the current file.
    private func settle(_ name: String, _ one: One) async throws {
        // Of a file that is not here yet nothing is known.
        guard let item = one.remote[name], item.state == .current else { return }
        let copies = try outside.conflicts(item.url)
        guard !copies.isEmpty else { return }
        for copy in copies {
            let current = try read(item)
            if name == "meeting.json" {
                let mine = try Self.canonical(current), lost = try Self.canonical(copy)
                let base = try Self.ancestor(mine.object, lost.object, among: one.known.details)
                let merged = try Self.serialized(Self.mergeMeeting(mine.object, lost.object, base: base))
                if merged != mine.data { try send(merged, name, one) }
            } else if name.hasPrefix("transcripts/") {
                try await settle(Transcript.self, name, current, copy, one)
            } else if name.hasPrefix("minutes/") {
                try await settle(MinutesRun.self, name, current, copy, one)
            }
        }
        try outside.resolve(item.url)
    }

    private func settle<T: Versioned & Equatable>(_ type: T.Type, _ name: String, _ current: Data, _ copy: Data, _ one: One) async throws {
        if try takesName(type, copy, over: current, agreed: true) {
            try await keep(type, current, beside: name, one)
            try send(copy, name, one)
        } else {
            try await keep(type, copy, beside: name, one)
        }
    }

    // MARK: Sound

    struct Sound: Codable, Equatable {
        struct File: Codable, Equatable {
            var size: Int
            var hash: String
        }

        var frames: [String: Int] = [:]
        /// Tracks of digital silence, which are not sent.
        var silent: [String] = []
        /// The files that go with it: one that is older or not whole yet is told from the right one.
        var files: [String: File] = [:]

        var length: Int { frames.values.max() ?? 0 }
    }

    /// The sound of a meeting on this device: recordings, or the copies another device sent, whose exact length is in `sound.json`.
    private struct Local: Equatable {
        var frames: [String: Int] = [:]
        var isOriginal = false
        var silent: [String] = []
        var length: Int { frames.values.max() ?? 0 }
    }

    private func localSound(_ id: String) -> Local {
        var wavs: [String: Int] = [:]
        for track in soundTracks {
            if let stamp = Self.stamp(library.audio(id, track)) { wavs[track] = max(0, (stamp.size - Wav.headerSize) / 2) }
        }
        if !wavs.isEmpty { return Local(frames: wavs, isOriginal: true) }
        guard let data = try? Data(contentsOf: library.folder(id).appending(path: "sound.json")),
              let info = try? JSONDecoder().decode(Sound.self, from: data) else { return Local() }
        return Local(frames: info.frames, silent: info.silent)
    }

    private func remoteSound(_ one: One) throws -> Sound? {
        try one.remote["sound.json"].map { try JSONDecoder().decode(Sound.self, from: read($0)) }
    }

    /// A recording gives way only to one that is more than a second longer; a copy to any longer one. Whether files were replaced here.
    private func sound(_ one: One) async throws -> Bool {
        let mine = localSound(one.id)
        guard let info = try remoteSound(one) else {
            try pushSound(one, mine)
            return false
        }
        let margin = mine.isOriginal ? sampleRate : 0
        let isLonger = info.frames.contains { track, frames in mine.frames[track].map { frames > $0 + margin } ?? false }
        let isMissing = !mine.isOriginal && info.length >= mine.length && info.frames.keys.contains {
            !info.silent.contains($0) && library.sound(one.id, $0) == nil
        }
        if mine.frames.isEmpty ? info.length > 0 : isLonger || isMissing {
            try await pullSound(one, info, mine)
            return true
        }
        // The other side has less, or lost a file.
        if mine.length > info.length || mine.length == info.length && info.files.keys.contains(where: { one.remote[$0] == nil }) {
            try pushSound(one, mine)
        }
        return false
    }

    private func pushSound(_ one: One, _ mine: Local) throws {
        defer { try? FileManager.default.removeItem(at: one.scratch) }
        try FileManager.default.createDirectory(at: one.scratch, withIntermediateDirectories: true)
        var info = Sound()
        func put(_ data: Data, _ name: String) throws {
            try send(data, name, one)
            info.files[name] = .init(size: data.count, hash: Self.digest(data))
        }
        for track in soundTracks {
            guard let frames = mine.frames[track] else { continue }
            info.frames[track] = frames
            if mine.isOriginal {
                try Task.checkCancellation()
                let made = one.scratch.appending(path: "\(track).m4a")
                if try Mixdown.write([library.audio(one.id, track)], to: made) {
                    guard try AVAudioFile(forReading: made).length >= frames - Self.slack else { throw CocoaError(.fileWriteUnknown) }
                    try put(Data(contentsOf: made, options: .alwaysMapped), "\(track).m4a")
                } else {
                    info.silent.append(track)
                }
            } else if mine.silent.contains(track) {
                info.silent.append(track)
            } else {
                try put(Data(contentsOf: library.folder(one.id).appending(path: "\(track).m4a"), options: .alwaysMapped), "\(track).m4a")
            }
            if let peaks = try? Data(contentsOf: library.peaks(one.id, track)) { try put(peaks, "\(track).peaks") }
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        try send(encoder.encode(info), "sound.json", one)
    }

    /// Fetched and checked beside the meeting first. The new files go in before an old one goes away, and a replaced recording goes to
    /// the Trash.
    private func pullSound(_ one: One, _ info: Sound, _ mine: Local) async throws {
        defer { try? FileManager.default.removeItem(at: one.scratch) }
        try FileManager.default.createDirectory(at: one.scratch, withIntermediateDirectories: true)
        var files = try fetchSound(one, info, into: one.scratch)
        if keepsM4A {
            try JSONEncoder().encode(info).write(to: one.scratch.appending(path: "sound.json"))
            files.append("sound.json")
        }
        try await free(one)
        let folder = library.folder(one.id), scratch = one.scratch, installed = files, trash = outside.trash
        guard localSound(one.id) == mine else { throw Held() }
        try await one.commit(one.id) {
            let manager = FileManager.default
            for name in installed {
                let new = scratch.appending(path: name), old = folder.appending(path: name)
                // A second name keeps the old recording while the new one takes its place in one step.
                let aside = folder.appending(path: "\((name as NSString).deletingPathExtension) (before sync).wav")
                let replaces = name.hasSuffix(".wav") && manager.fileExists(atPath: old.path)
                if replaces {
                    if manager.fileExists(atPath: aside.path) { try trash(aside) }
                    try manager.linkItem(at: old, to: aside)
                }
                guard rename(new.path, old.path) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
                if replaces { try trash(aside) }
            }
            for track in soundTracks {
                for name in ["\(track).wav", "\(track).m4a"] where !installed.contains(name) {
                    let old = folder.appending(path: name)
                    guard manager.fileExists(atPath: old.path) else { continue }
                    if name.hasSuffix(".wav") { try trash(old) } else { try manager.removeItem(at: old) }
                }
            }
        }
        one.changed = true
    }

    /// The tracks and their peaks, as this device keeps them. Returns the names of the files.
    private func fetchSound(_ one: One, _ info: Sound, into folder: URL) throws -> [String] {
        var files: [String] = []
        func fetch(_ name: String) throws -> Data {
            guard let file = info.files[name], let item = one.remote[name] else { throw NotYet() }
            let data = try read(item)
            guard data.count == file.size, Self.digest(data) == file.hash else { throw NotYet() }
            return data
        }
        func write(_ data: Data, _ name: String) throws {
            try data.write(to: folder.appending(path: name))
            files.append(name)
        }
        guard info.length > 0 else { return [] }
        for track in soundTracks {
            let frames = info.frames[track] ?? info.length
            var peaks: Data?
            if info.frames[track] != nil, !info.silent.contains(track) {
                let data = try fetch("\(track).m4a")
                if keepsM4A {
                    try write(data, "\(track).m4a")
                } else {
                    let small = folder.appending(path: "\(track).arrived.m4a")
                    try data.write(to: small)
                    defer { try? FileManager.default.removeItem(at: small) }
                    peaks = try Mixdown.wav(small, frames: frames, slack: Self.slack, to: folder.appending(path: "\(track).wav"))
                    files.append("\(track).wav")
                }
            } else if !keepsM4A {
                // The Mac works with both tracks, as after an import.
                try Wav.writeSilence(frames: frames, to: folder.appending(path: "\(track).wav"))
                files.append("\(track).wav")
                peaks = Data(count: (frames + sampleRate / peakRate - 1) / (sampleRate / peakRate))
            }
            if info.files["\(track).peaks"] != nil { peaks = try fetch("\(track).peaks") }
            if let peaks { try write(peaks, "\(track).peaks") }
        }
        return files
    }

    // MARK: State

    private struct Stamp: Codable, Equatable {
        var size: Int
        var changed: Date
        var hash = ""
    }

    private struct Known: Codable, Equatable {
        /// What each document was when both sides last agreed.
        var hashes: [String: String] = [:]
        /// The details as they were agreed, newest last.
        var details: [Data] = []
        /// So that a file that did not change is not read again.
        var local: [String: Stamp] = [:]
        var remote: [String: Stamp] = [:]
    }

    private func stateFile(_ id: String) -> URL { memory.appending(path: "\(id).json") }

    private func known(_ id: String) -> Known {
        (try? Data(contentsOf: stateFile(id))).flatMap { try? JSONDecoder().decode(Known.self, from: $0) } ?? Known()
    }

    // MARK: Files

    private struct NotYet: Error {}

    /// A meeting while it is synced.
    private final class One {
        let id: String
        let busy: @Sendable (String) async -> Bool
        let commit: Commit
        var known: Known
        /// Its files in the shared folder, by path within the meeting.
        var remote: [String: Item] = [:]
        /// Documents that were removed on purpose, by name, as they were.
        var retired: [String: [String]] = [:]
        let scratch: URL
        /// Something of it changed on this device.
        var changed = false
        /// There is nothing to remember of it any more.
        var isGone = false

        init(id: String, busy: @escaping @Sendable (String) async -> Bool, commit: @escaping Commit, known: Known, scratch: URL) {
            (self.id, self.busy, self.commit, self.known, self.scratch) = (id, busy, commit, known, scratch)
        }
    }

    /// A file of the shared folder, which may still be on its way.
    private struct Item {
        /// `evicted`: not on this device, as iCloud saves room. `outdated`: here, but a newer one is known to exist.
        enum State { case current, evicted, outdated }
        var url: URL
        var state: State
    }

    /// By name; iCloud shows a file it has not brought as `.name.icloud`. Empty only when the folder is not there.
    private static func list(_ folder: URL) throws -> [String: Item] {
        let keys: Set<URLResourceKey> = [.ubiquitousItemDownloadingStatusKey]
        let files: [URL]
        do { files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys)) } catch CocoaError.fileReadNoSuchFile {
            return [:]
        }
        var out: [String: Item] = [:]
        for file in files {
            let name = file.lastPathComponent
            if name.hasPrefix(".") {
                guard name.hasSuffix(".icloud") else { continue }
                let real = String(name.dropFirst().dropLast(7))
                if out[real] == nil { out[real] = Item(url: folder.appending(path: real), state: .evicted) }
            } else {
                let status = (try? file.resourceValues(forKeys: keys))?.ubiquitousItemDownloadingStatus
                out[name] = Item(url: file, state: status == .notDownloaded ? .evicted : status == .downloaded ? .outdated : .current)
            }
        }
        return out
    }

    private func listing(_ folder: URL) throws -> [String: Item] {
        var out = try Self.list(folder)
        for kind in ["transcripts", "minutes"] where out.removeValue(forKey: kind) != nil {
            for (name, item) in try Self.list(folder.appending(path: kind)) { out["\(kind)/\(name)"] = item }
        }
        return out
    }

    private static func download(_ item: Item) { try? FileManager.default.startDownloadingUbiquitousItem(at: item.url) }

    private static func stamp(_ url: URL) -> Stamp? {
        guard let a = try? FileManager.default.attributesOfItem(atPath: url.path) else { return nil }
        return Stamp(size: a[.size] as? Int ?? 0, changed: a[.modificationDate] as? Date ?? .distantPast)
    }

    private static func digest(_ data: Data) -> String { Data(SHA256.hash(data: data)).base64EncodedString() }

    /// What a document is compared by; nil when there is no file.
    private func hash(_ url: URL, _ name: String, _ cache: inout [String: Stamp]) throws -> String? {
        guard var stamp = Self.stamp(url) else {
            cache[name] = nil
            return nil
        }
        if let old = cache[name], old.size == stamp.size, old.changed == stamp.changed { return old.hash }
        stamp.hash = try Self.fingerprint(name, Data(contentsOf: url))
        cache[name] = stamp
        return stamp.hash
    }

    private func remoteHash(_ item: Item, _ name: String, _ one: One) throws -> String {
        // An outdated file is not what is in the folder. One that iCloud only took back to save room is the one seen before.
        if item.state != .outdated, let stamp = Self.stamp(item.url), let old = one.known.remote[name], old.size == stamp.size, old.changed == stamp.changed {
            return old.hash
        }
        let data = try read(item)
        var stamp = Self.stamp(item.url) ?? Stamp(size: data.count, changed: .distantPast)
        stamp.hash = try Self.fingerprint(name, data)
        one.known.remote[name] = stamp
        return stamp.hash
    }

    /// Never waits for a download: that would hold up everything else.
    private func read(_ item: Item) throws -> Data {
        guard item.state == .current else { throw NotYet() }
        outside.reading(item.url)
        return try coordinated { $0.coordinate(readingItemAt: item.url, options: [], error: $1, byAccessor: $2) } _: { try Data(contentsOf: $0) }
    }

    private func remove(_ url: URL) throws {
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        try coordinated { $0.coordinate(writingItemAt: url, options: .forDeleting, error: $1, byAccessor: $2) } _: { try FileManager.default.removeItem(at: $0) }
    }

    private func coordinated<T>(_ coordinate: (NSFileCoordinator, NSErrorPointer, (URL) -> Void) -> Void,
                                _ work: @escaping (URL) throws -> T) throws -> T {
        let coordinator = NSFileCoordinator()
        try coordination.withLockUnchecked { state in
            guard !state.isStopped else { throw CancellationError() }
            state.current = coordinator
        }
        defer { coordination.withLockUnchecked { $0.current = nil } }
        var failure: NSError?, result: Result<T, Error>?
        coordinate(coordinator, &failure) { url in result = Result { try work(url) } }
        if let failure { throw failure }
        return try result!.get()
    }

    /// A file of a meeting to the shared folder.
    private func send(_ data: Data, _ name: String, _ one: One) throws {
        let url = root.appending(path: "meetings/\(one.id)/\(name)")
        let content: Ledger.Content = name.hasPrefix("transcripts/") ? .transcript : name.hasPrefix("minutes/") ? .minutes
            : name.hasSuffix(".json") && name != "sound.json" ? .details : .audio
        try send(data, to: url, content, meeting: one.id)
        one.known.remote[name] = nil
    }

    private func send(_ data: Data, to url: URL, _ content: Ledger.Content, meeting: String?) throws {
        try Gate.shared.leave(for: place, content, bytes: data.count, meeting: meeting)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try coordinated { $0.coordinate(writingItemAt: url, options: .forReplacing, error: $1, byAccessor: $2) } _: { try data.write(to: $0, options: .atomic) }
    }

    /// What stops the whole run, said plainly.
    private static func fatal(_ error: Error) -> ServiceError? {
        let error = error as NSError
        let posix = error.domain == NSPOSIXErrorDomain ? error : error.userInfo[NSUnderlyingErrorKey] as? NSError
        let code = posix?.domain == NSPOSIXErrorDomain ? posix?.code : nil
        let cocoa = error.domain == NSCocoaErrorDomain ? error.code : nil
        if cocoa == NSFileWriteOutOfSpaceError || code == Int(ENOSPC) { return ServiceError(tr("The disk is full, so the sync stopped.")) }
        if cocoa == NSFileReadNoPermissionError || cocoa == NSFileWriteNoPermissionError || code == Int(EPERM) || code == Int(EACCES) {
            return ServiceError(tr("Quorum may not open the sync folder any more. Choose it again."))
        }
        return nil
    }
}
