import Foundation
import Testing
@testable import QuorumCore

@Suite struct RecordingSafetyTests {
    @Test func aChangedDeviceIsOpenedAgainOnce() {
        var watch = SourceWatch(now: 0)
        _ = watch.heard(10)
        // Several messages about one change.
        watch.changed(10.1)
        watch.changed(10.3)
        #expect(!watch.isDue(10.5, expected: true) && watch.isDue(10.8, expected: true))
        watch.restarted(10.8)
        #expect(!watch.isDue(11, expected: true))
        // Half a second without sound is not worth a word.
        #expect(watch.heard(10.9) == nil && watch.downSince == nil)
    }

    @Test func aMicrophoneThatStaysAwayIsTriedUntilItReturns() {
        var watch = SourceWatch(now: 0), t = 5.0, tries = 0
        _ = watch.heard(5)
        while t < 65 {
            t += 0.5
            guard watch.isDue(t, expected: true) else { continue }
            tries += 1
            watch.restarted(t)
            watch.failed(t)
        }
        #expect((10...16).contains(tries) && watch.isLost(t))
        watch.restarted(66)
        #expect(watch.heard(66.2) == 5..<66.2 && !watch.isLost(66.3))
    }

    @Test func aSideThatStartsLateIsNoted() {
        // The microphone hangs while opening: missing from the start, and its first sound says for how long.
        var mic = SourceWatch(now: 0, alwaysSends: true)
        #expect(!mic.isLost(2) && mic.lostSince(20) == 0)
        #expect(mic.opened(20) == nil && !mic.isDue(21, expected: true))
        #expect(mic.heard(20.1) == 0..<20.1 && !mic.isLost(30))
        // The call side may stay quiet, so opening it is what counts.
        var call = SourceWatch(now: 0)
        #expect(call.opened(12) == 0..<12 && !call.isLost(100))
        var quick = SourceWatch(now: 0)
        #expect(quick.opened(0.2) == nil && quick.heard(50) == nil)
    }

    @Test func hoursOfSilenceCostNoDisk() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "quorum-\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: url) }
        let writer = try TrackWriter(url: url, start: 0)
        try writer.append([Int16](repeating: 1000, count: 800), at: 0)
        try writer.append([Int16](repeating: 1000, count: 1600), at: 3600)
        writer.finish(frames: 3 * 3600 * 16_000 + 5)
        #expect(writer.frames == 3 * 3600 * 16_000 + 5 && writer.peaks.count == 3 * 3600 * 10 + 1)
        // The first sound and the silence behind it share a peak; the second sound has one of its own an hour later.
        #expect(writer.peaks[0] > 0 && writer.peaks[1] == 0 && writer.peaks[36_000] > 0 && writer.peaks[36_001] == 0)
        let values = try url.resourceValues(forKeys: [.fileSizeKey, .totalFileAllocatedSizeKey])
        #expect(values.fileSize == 44 + writer.frames * 2)
        #expect(try #require(values.totalFileAllocatedSize) < 10_000_000)
    }

    @Test func recoveringKeepsTheNoteOfTheCrash() {
        var shown = Meeting(id: "m", title: "Mine", startedAt: .now, app: nil), whole = shown
        (whole.title, whole.duration, whole.state, whole.gaps) = ("Old", 60, .recorded, [Gap(.crash, at: 60)])
        shown.take(recovered: whole)
        #expect(shown.gaps == whole.gaps && shown.duration == 60 && shown.state == .recorded && shown.title == "Mine")
    }

    @Test func theModeFollowsTheCall() throws {
        var m = Meeting(id: "m", title: "", startedAt: Date(timeIntervalSince1970: 0), app: nil)
        for noted in [nil, false, true] {
            m.hadCall = noted
            // A silent call track is a room, whatever was noted.
            #expect(m.listening(callTrackIsSilent: true) == .room)
            #expect(m.listening(callTrackIsSilent: false) == (noted == true ? .call : .both))
        }
        m.onMic = ["s3", "s4"]
        m.merge("s4", into: "s1")
        let library = try temporaryLibrary()
        try library.save(m)
        #expect(library.meeting("m")?.hadCall == true && library.meeting("m")?.onMic == ["s3"])
    }

    @Test func peopleAtTheMicrophoneAreCountedWhereTheMacIsQuiet() {
        func span(_ speaker: Int, _ t0: Double, _ t1: Double) -> SpeakerSpan { SpeakerSpan(speaker: speaker, t0: t0, t1: t1) }
        let mac = [span(0, 10, 30)], others = [span(1, 10, 20), span(2, 20, 30)]
        // An undetected call without headphones: the second voice at the microphone is only heard while the Mac plays.
        #expect(Voices.atMicrophone([span(0, 0, 8), span(1, 11, 29)], besides: mac, after: others).isEmpty)
        // Two people in a room with a video: numbered after the Mac's speakers, the echo of the video left out.
        let room = Voices.atMicrophone([span(0, 0, 5), span(1, 5, 10), span(2, 12, 29), span(0, 31, 33)], besides: mac, after: others)
        #expect(room == [span(3, 0, 5), span(4, 5, 10), span(3, 31, 33)])
        // Speaker 1 stands for the Mac's track also when nobody was told apart there.
        #expect(Voices.atMicrophone([span(0, 0, 5), span(1, 5, 10)], besides: mac, after: []).map(\.speaker) == [2, 3])
    }

    @Test func anUnreadableListIsNotWrittenOver() throws {
        let library = try temporaryLibrary()
        func aside() throws -> [String] {
            try FileManager.default.contentsOfDirectory(atPath: library.root.path).filter { $0.contains(".unreadable-") }.sorted()
        }
        try Data(#"[{"name":"Lan"},{"id":"a","name":"Hoa","samples":[]}]"#.utf8).write(to: library.root.appending(path: "people.json"))
        #expect(library.people().map(\.name) == ["Hoa"])
        #expect(try aside().count == 1)
        for name in ["words.json", "deliveries.json"] { try Data("{".utf8).write(to: library.root.appending(path: name)) }
        _ = (library.suggestions(), library.deliveries())
        #expect(try aside().count == 3)
        #expect(!FileManager.default.fileExists(atPath: library.root.appending(path: "words.json").path))
    }

    @Test func anEditDoesNotReplaceANewerResult() throws {
        let library = try temporaryLibrary(), id = try library.create(title: "Họp", app: nil).id
        func transcript(_ at: Double) -> Transcript { Transcript(engineID: "e", engineName: "e", createdAt: Date(timeIntervalSince1970: at), seconds: 1, turns: []) }
        try library.add(transcript(100), in: id)
        var shown = try #require(library.transcripts(id).first)
        shown.edited = true
        try library.save(shown, in: id)
        try library.add(transcript(200), in: id)
        #expect(throws: ServiceError.self) { try library.save(shown, in: id) }
    }

    @Test func aSplitMessageGoesOnOnlyWhileItIsTheSame() {
        func parts(_ texts: String...) -> [Outgoing] { texts.map { Outgoing(method: "POST", url: "https://h.test", headers: [], body: $0) } }
        var pending = Deliveries.Pending(id: "a", output: "o", meeting: "m")
        pending.prepare(for: parts("one", "two"))
        pending.done = 1
        pending.prepare(for: parts("one", "two"))
        #expect(pending.id == "a" && pending.done == 1)
        pending.prepare(for: parts("one and", "a half"))
        #expect(pending.id != "a" && pending.done == 0)
    }

    @Test func silenceIsAFaultOnlyWhenSoundIsExpected() {
        var watch = SourceWatch(now: 0)
        _ = watch.heard(1)
        #expect(!watch.isDue(100, expected: false) && watch.isDue(100, expected: true))
        // An opened device gets its three seconds before it is opened again.
        watch.restarted(100)
        #expect(!watch.isDue(102, expected: true) && watch.isDue(103.5, expected: true))
    }

    @Test func theDiskIsWatched() {
        #expect(DiskRoom(free: 50_000_000_000) == .fine && DiskRoom(free: 100_000_000) == .full)
        #expect(DiskRoom(free: 200_000_000 + 3_840_000 * 20) == .low(minutes: 20))
    }

    /// A disk image of a few megabytes stands for the full disk of the user.
    @Test func aFullDiskKeepsWhatWasWritten() throws {
        let image = FileManager.default.temporaryDirectory.appending(path: "quorum-\(UUID().uuidString)")
        func run(_ tool: String, _ args: String...) throws -> Int32 {
            let p = Process()
            p.executableURL = URL(filePath: tool)
            p.arguments = args
            p.standardOutput = FileHandle.nullDevice
            p.standardError = FileHandle.nullDevice
            try p.run()
            p.waitUntilExit()
            return p.terminationStatus
        }
        let mount = image.appendingPathExtension("mount"), file = image.appendingPathExtension("dmg")
        try #require(try run("/usr/bin/hdiutil", "create", "-size", "4m", "-fs", "HFS+", "-volname", "quorum-test", file.path) == 0)
        try #require(try run("/usr/bin/hdiutil", "attach", "-nobrowse", "-mountpoint", mount.path, file.path) == 0)
        defer {
            _ = try? run("/usr/bin/hdiutil", "detach", "-force", mount.path)
            try? FileManager.default.removeItem(at: file)
        }
        let url = mount.appending(path: "mic.wav"), writer = try TrackWriter(url: url, start: 0)
        var error: Error?, second = 0
        while error == nil, second < 600 {
            do { try writer.append((0..<16_001).map { Int16($0 % 1000 + 1) }, at: Double(second)) } catch let e { error = e }
            second += 1
        }
        #expect(error != nil)
        writer.finish(frames: 16_000 * 600)
        let samples = try Wav.read(url)
        #expect(samples.count == writer.frames && writer.frames > 16_000 * 20)
        // Whole samples in their order up to the end, and a header that says so.
        #expect(samples.enumerated().allSatisfy { Int($1) == $0 % 16_001 % 1000 + 1 })
        #expect(try Data(contentsOf: url)[40..<44].withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) } == UInt32(samples.count * 2))
    }

    @Test func meetingsOfOlderVersionsHaveNoGaps() throws {
        let old = #"{"id":"a","title":"Họp","startedAt":0,"state":"recorded"}"#
        #expect(try JSONDecoder().decode(Meeting.self, from: Data(old.utf8)).gaps.isEmpty)
    }
}
