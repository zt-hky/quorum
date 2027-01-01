import Foundation

/// Meetings on disk, one folder each:
/// `meeting.json`, `mic.wav`, `system.wav`, `*.peaks`, `transcripts/<engine>.json`, `minutes/<provider>.json`.
public struct Library: Sendable {
    public let root: URL
    public var meetings: URL { root.appending(path: "meetings") }
    public var models: URL { root.appending(path: "models") }
    /// Documents waiting for a private hub, which collects them over SSH.
    public var outbox: URL { root.appending(path: "outbox") }

    public init(root: URL) throws {
        self.root = root
        for dir in [meetings, models] { try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true) }
    }

    /// For a reader that must not change anything on disk, not even create a folder.
    public init(reading root: URL) { self.root = root }

    public static var standardRoot: URL { URL.applicationSupportDirectory.appending(path: "Quorum") }

    public static func standard() throws -> Library { try Library(root: standardRoot) }

    public func folder(_ id: String) -> URL { meetings.appending(path: id) }
    public func audio(_ id: String, _ track: String) -> URL { folder(id).appending(path: "\(track).wav") }
    public func peaks(_ id: String, _ track: String) -> URL { folder(id).appending(path: "\(track).peaks") }

    private static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return e
    }()
    private static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    static func write(_ value: some Encodable, _ url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try encode(value).write(to: url, options: .atomic)
    }

    static func encode(_ value: some Encodable) throws -> Data { try encoder.encode(value) }

    static func decode<T: Decodable>(_ type: T.Type, _ data: Data) throws -> T { try decoder.decode(type, from: data) }

    static func read<T: Decodable>(_ type: T.Type, _ url: URL) throws -> T { try decode(type, Data(contentsOf: url)) }

    public func create(title: String, app: String?, at date: Date = .now) throws -> Meeting {
        let stamp = date.formatted(.verbatim("\(year: .defaultDigits)-\(month: .twoDigits)-\(day: .twoDigits)-\(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased))\(minute: .twoDigits)\(second: .twoDigits)",
                                             timeZone: .current, calendar: .init(identifier: .gregorian)))
        let meeting = Meeting(id: "\(stamp)-\(UUID().uuidString.prefix(4).lowercased())", title: title, startedAt: date, app: app)
        try save(meeting)
        return meeting
    }

    public func save(_ meeting: Meeting) throws { try Self.write(meeting, folder(meeting.id).appending(path: "meeting.json")) }

    /// Makes a recording usable that was cut off by a crash, or whose details are damaged: its sound is on disk. Reads all of that sound,
    /// so not on the main thread.
    public func recover(_ meeting: Meeting) throws -> Meeting {
        var m = meeting, frames = 0
        for track in ["mic", "system"] {
            let url = audio(m.id, track)
            guard let n = try? Wav.repair(url) else { continue }
            frames = max(frames, n)
            try? Wav.peaks(in: url).write(to: peaks(m.id, track))
        }
        m.duration = Double(frames) / Double(sampleRate)
        m.state = transcripts(m.id).isEmpty ? .recorded : .processed
        let details = folder(m.id).appending(path: "meeting.json")
        if (try? Self.read(Meeting.self, details)) != nil { m.gaps.append(Gap(.crash, at: m.duration)) } else if FileManager.default.fileExists(atPath: details.path) {
            // Kept for whoever can read it: a newer version, or a person.
            try? FileManager.default.moveItem(at: details, to: folder(m.id).appending(path: "meeting.unreadable.json"))
        }
        // Reading the sound takes a while, and the meeting may be deleted meanwhile.
        try write(m, details, in: m.id)
        return m
    }

    /// Newest first, as on disk. One in the state `recording` needs `recover`, unless it `isBeingRecorded`.
    public func stored() -> [Meeting] {
        let folders = (try? FileManager.default.contentsOfDirectory(at: meetings, includingPropertiesForKeys: nil)) ?? []
        return folders.compactMap { meeting($0.lastPathComponent) }.sorted { $0.startedAt > $1.startedAt }
    }

    /// Some copy of the app records this meeting now, perhaps not this one.
    public func isBeingRecorded(_ id: String) -> Bool { Wav.isBeingWritten(audio(id, "mic")) }

    public func meeting(_ id: String) -> Meeting? {
        // An ID comes from outside: it names a folder here, never a path.
        guard !id.contains("/"), id != "..", id != "." else { return nil }
        if var m = try? Self.read(Meeting.self, folder(id).appending(path: "meeting.json")) {
            // A folder copied by hand is a meeting of its own.
            m.id = id
            return m
        }
        // The details cannot be read, but there is sound: nobody should think that the recording is gone.
        let sound = ["mic", "system"].compactMap { try? audio(id, $0).resourceValues(forKeys: [.fileSizeKey, .creationDateKey]) }
        guard sound.contains(where: { $0.fileSize ?? 0 > Wav.headerSize }) else { return nil }
        let stamp = Date.ParseStrategy(format: "\(year: .defaultDigits)-\(month: .twoDigits)-\(day: .twoDigits)-\(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased))\(minute: .twoDigits)\(second: .twoDigits)",
                                       locale: Locale(identifier: "en_US_POSIX"), timeZone: .current, calendar: .init(identifier: .gregorian))
        let date = (try? Date(String(id.prefix(17)), strategy: stamp)) ?? sound.compactMap(\.creationDate).min() ?? .now
        var m = Meeting(id: id, title: tr("Recovered recording"), startedAt: date, app: nil)
        m.problems = [tr("The details of this meeting could not be read. The sound is here and can be processed again.")]
        return m
    }

    /// Into the trash, which an iPhone does not have.
    public static func discard(_ url: URL) throws {
        #if os(macOS)
            try FileManager.default.trashItem(at: url, resultingItemURL: nil)
        #else
            try FileManager.default.removeItem(at: url)
        #endif
    }

    /// Where the attachment of an email of this meeting is made.
    public static func mailFolder(_ id: String) -> URL { FileManager.default.temporaryDirectory.appending(path: "quorum-mail-\(id)") }

    public func delete(_ id: String, trash: (URL) throws -> Void = Library.discard) throws {
        try trash(folder(id))
        // Copies with the text of the meeting, made to be handed over.
        for copy in [outboxFile(id), Self.mailFolder(id)] { try? FileManager.default.removeItem(at: copy) }
    }

    func outboxFile(_ id: String) -> URL { outbox.appending(path: "\(id).json") }

    private func file(_ id: String, _ kind: String, _ name: String) -> URL {
        let safe = String(name.map { $0.isLetter || $0.isNumber || "-_.@".contains($0) ? $0 : "_" })
        return folder(id).appending(path: kind).appending(path: "\(safe).json")
    }

    private func all<T: Decodable>(_ type: T.Type, _ id: String, _ kind: String) -> [T] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder(id).appending(path: kind), includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "json" }.compactMap { try? Self.read(type, $0) }
    }

    public func transcripts(_ id: String) -> [Transcript] { all(Transcript.self, id, "transcripts").sorted { $0.createdAt < $1.createdAt } }
    public func minutes(_ id: String) -> [MinutesRun] { all(MinutesRun.self, id, "minutes").sorted { $0.createdAt < $1.createdAt } }
    /// What the user changed. A new result of an AI goes through `add`.
    public func save(_ t: Transcript, in id: String) throws {
        let url = file(id, "transcripts", t.id)
        try refuseOutdated(t.createdAt, url)
        try write(t, url, in: id)
    }
    public func save(_ m: MinutesRun, in id: String) throws {
        var m = m
        let url = file(id, "minutes", m.id)
        try refuseOutdated(m.createdAt, url)
        if let old = try? Self.read(MinutesRun.self, url), old.minutes != m.minutes { m.edited = true }
        try write(m, url, in: id)
    }

    /// A change by hand to a transcript, made to the file as it is on disk: what the screen showed may be older, as after a sync.
    @discardableResult
    public func edit(_ shown: Transcript, in id: String, _ change: (inout Transcript) throws -> Void) throws -> Transcript {
        let url = file(id, "transcripts", shown.id)
        try refuseOutdated(shown.createdAt, url)
        var now = try Self.read(Transcript.self, url)
        try change(&now)
        try write(now, url, in: id)
        return now
    }

    /// One turn corrected by hand.
    @discardableResult
    public func correct(_ turn: Turn, of shown: Transcript, to text: String, in id: String) throws -> Transcript {
        try edit(shown, in: id) {
            let i = try $0.place(of: turn)
            $0.turns[i].setText(text)
            $0.edited = true
        }
    }

    /// The minutes the screen showed, changed to `new`. Ticks go onto what is on disk now. Where something else was changed and the
    /// file changed too meanwhile, what is on disk stays beside as a version of its own.
    @discardableResult
    public func edit(_ shown: MinutesRun, to new: Minutes, in id: String) throws -> MinutesRun {
        let url = file(id, "minutes", shown.id)
        try refuseOutdated(shown.createdAt, url)
        var now = try Self.read(MinutesRun.self, url)
        if now.minutes == shown.minutes {
            now.minutes = new
        } else if new.body.unticked == shown.minutes.body.unticked {
            for (old, ticked) in zip(shown.minutes.body, new.body) where old.done != ticked.done {
                guard let i = now.minutes.body.firstIndex(where: { $0.kind == old.kind && $0.text == old.text && $0.done == old.done }) else { throw Self.outdated() }
                now.minutes.body[i].done = ticked.done
            }
        } else {
            let others = minutes(id).filter { $0.providerID == now.providerID }
            var kept = now
            kept.version = (others.compactMap(\.version).max() ?? 0) + 1
            try write(kept, file(id, "minutes", VersionID.make(kept.providerID, kept.version)), in: id)
            now.minutes = new
        }
        try save(now, in: id)
        return try Self.read(MinutesRun.self, url)
    }

    private static func outdated() -> ServiceError {
        ServiceError(tr("A newer result arrived while you were editing. It is shown now; make your change again."))
    }

    /// An edit of a result must not overwrite a newer result of the same AI, which arrived while the older one was on screen.
    private func refuseOutdated(_ createdAt: Date, _ url: URL) throws {
        struct Stamp: Decodable { var createdAt: Date }
        // Dates are kept in whole seconds.
        guard let onDisk = try? Self.read(Stamp.self, url), abs(onDisk.createdAt.timeIntervalSince(createdAt)) >= 1 else { return }
        throw Self.outdated()
    }

    /// A new result. When the user edited the one it replaces, that goes on as a version of its own, whose ID is returned.
    @discardableResult
    public func add(_ t: Transcript, in id: String) throws -> String? { try add(t, transcripts(id), "transcripts", id) }

    @discardableResult
    public func add(_ m: MinutesRun, in id: String) throws -> String? {
        let all = minutes(id)
        return try add(all.first { $0.id == m.id }.map(m.keepingTicks) ?? m, all, "minutes", id)
    }

    private func add<T: Versioned>(_ new: T, _ all: [T], _ kind: String, _ id: String) throws -> String? {
        var kept: String?
        if var old = all.first(where: { $0.maker == new.maker && $0.version == nil }), old.isEdited {
            let version = (all.filter { $0.maker == new.maker }.compactMap(\.version).max() ?? 0) + 1, name = VersionID.make(new.maker, version)
            old.version = version
            try write(old, file(id, kind, name), in: id)
            kept = name
        }
        try write(new, file(id, kind, new.maker), in: id)
        return kept
    }

    /// Into the folder of a meeting. A run that ends after the meeting was deleted must not bring the folder back.
    private func write(_ value: some Encodable, _ url: URL, in id: String) throws {
        guard FileManager.default.fileExists(atPath: folder(id).path) else { throw ServiceError(tr("This meeting was deleted.")) }
        try Self.write(value, url)
    }

    public func voices(_ id: String) -> VoiceLog? { try? Self.read(VoiceLog.self, folder(id).appending(path: "voices.json")) }
    public func save(_ v: VoiceLog, in id: String) throws { try write(v, folder(id).appending(path: "voices.json"), in: id) }

    /// How the voices of a meeting sound, by speaker.
    public func samples(_ id: String) -> [VoiceSample] { (try? Self.read([VoiceSample].self, folder(id).appending(path: "voiceprints.json"))) ?? [] }
    public func save(_ s: [VoiceSample], in id: String) throws { try write(s, folder(id).appending(path: "voiceprints.json"), in: id) }

    public func people() -> [Person] {
        let entries = readOrSetAside([Lossy<Person>].self, "people.json") ?? []
        let people = entries.compactMap(\.value)
        if people.count < entries.count { setAside("people.json", keepingIt: true) }
        return people
    }
    public func save(_ people: [Person]) throws { try Self.write(people, root.appending(path: "people.json")) }

    /// For the files the app writes anew at every change: one it cannot read is moved aside, or the next change would write over it.
    func readOrSetAside<T: Decodable>(_ type: T.Type, _ name: String) -> T? {
        guard let data = try? Data(contentsOf: root.appending(path: name)) else { return nil }
        do { return try Self.decoder.decode(type, from: data) } catch {
            setAside(name)
            return nil
        }
    }

    /// As `name.unreadable-<when it was written>.json`, for whoever can read it: a newer version, or a person.
    private func setAside(_ name: String, keepingIt: Bool = false) {
        let url = root.appending(path: name)
        let written = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .now
        let aside = url.deletingPathExtension().appendingPathExtension("unreadable-\(Int(written.timeIntervalSince1970)).json")
        if keepingIt { try? FileManager.default.copyItem(at: url, to: aside) } else { try? FileManager.default.moveItem(at: url, to: aside) }
    }

    /// The document a private hub stores: same shape as the chat sessions it already collects.
    struct HubDocument: Encodable {
        var source = "meeting"
        var machine: String
        var external_id: String
        var project = ""
        var title: String
        var content: String
        var started_at: Date
        var last_at: Date
    }

    public func queueForHub(_ meeting: Meeting, content: String, machine: String) throws {
        let doc = HubDocument(machine: machine, external_id: meeting.id, title: meeting.title, content: content,
                              started_at: meeting.startedAt, last_at: meeting.startedAt.addingTimeInterval(meeting.duration))
        try Self.write(doc, outboxFile(meeting.id))
    }
}
