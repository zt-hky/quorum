import AVFoundation
import Foundation
import PDFKit
import Testing
@testable import QuorumCore

private func temporary() -> URL {
    let url = FileManager.default.temporaryDirectory.appending(path: "quorum-\(UUID().uuidString)")
    try! FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

private func said(_ speaker: String, _ text: String, _ t0: Double, _ t1: Double) -> Turn {
    Turn(speaker: speaker, words: Turns.words(of: text, t0: t0, t1: t1))
}

private func sample() -> (Meeting, Minutes, Transcript) {
    var meeting = Meeting(id: "m1", title: "Họp tuần <dữ liệu>", startedAt: Date(timeIntervalSince1970: 1_790_000_000), app: "Zoom")
    meeting.duration = 3700
    meeting.speakerNames = ["s1": "Lan"]
    meeting.notes = "Nhớ hỏi ngân sách"
    let minutes = Minutes(title: "", summary: "Chốt lịch chuyển đổi.", decisions: [.init("Dời sang thứ năm", t: 65)],
                          actions: [.init(task: "Gửi biên bản", owner: "Đức", due: "thứ sáu"), .init(task: "Đặt phòng", owner: "Lan")])
    let transcript = Transcript(engineID: "e", engineName: "e", seconds: 1, turns: [
        said("s1", "Chào mọi người, hôm nay mình bàn về đường ống dữ liệu.", 3, 9),
        said("me", "Vâng.", 3661.5, 3662),
    ])
    return (meeting, minutes, transcript)
}

@Suite struct SubtitleTests {
    @Test func cuesCarryNamesAndTimes() {
        let (meeting, _, transcript) = sample()
        let srt = Subtitles.srt(transcript, meeting)
        #expect(srt.hasPrefix("1\n00:00:03,000 --> "))
        #expect(srt.contains("Lan: Chào mọi người,"))
        #expect(srt.contains("01:01:01,500 --> 01:01:02,000\n"))
    }

    @Test func longTurnsAreSplitWithoutLosingWords() {
        let text = (1...120).map { "từ\($0)" }.joined(separator: " ")
        let cues = Subtitles.cues(Transcript(engineID: "e", engineName: "e", seconds: 1, turns: [said("s1", text, 0, 60)]), sample().0)
        #expect(cues.map(\.text).joined(separator: " ") == text)
        #expect(cues.allSatisfy { $0.text.count <= 80 && $0.t1 > $0.t0 && $0.t1 - $0.t0 <= 8 })
        #expect(zip(cues, cues.dropFirst()).allSatisfy { $0.t1 <= $1.t0 + 0.001 })
    }
}

@Suite struct ExportTests {
    @Test func textAndHTMLHoldTheSameMeeting() {
        let (meeting, minutes, transcript) = sample()
        let document = MeetingDocument(meeting, minutes: minutes, transcript: transcript, notes: true)
        #expect(document.text.contains("☐ Gửi biên bản — Đức, due thứ sáu"))
        #expect(document.text.contains("• Dời sang thứ năm (01:05)"))
        #expect(document.text.contains("[1:01:01] Me: Vâng."))
        #expect(document.text.contains("Nhớ hỏi ngân sách"))
        #expect(document.html.contains("<h1 style=\"font-size:18pt\">Họp tuần &lt;dữ liệu&gt;</h1>"))
        #expect(document.html.contains(">Đức</td>"))
        let only = MeetingDocument(meeting, minutes: nil, transcript: transcript, notes: false).text
        #expect(!only.contains("Nhớ hỏi") && !only.contains("Gửi biên bản") && only.contains("Vâng."))
    }

    @Test func pdfKeepsVietnameseAndBreaksPages() throws {
        var (meeting, minutes, transcript) = sample()
        minutes.actions = (1...60).map { .init(task: "Việc số \($0): kiểm tra đường ống dữ liệu", owner: "Đức") }
        transcript.turns = (0..<80).map { said("s1", "Đoạn \($0) " + String(repeating: "mình kiểm thử dữ liệu nhé ", count: 8), Double($0), Double($0) + 1) }
        let pdf = try #require(PDFDocument(data: ExportFormat.pdf.data(meeting, minutes: minutes, transcript: transcript, notes: true, paper: .a4)))
        #expect(pdf.pageCount > 3)
        let text = (0..<pdf.pageCount).compactMap { pdf.page(at: $0)?.string }.joined(separator: "\n").precomposedStringWithCanonicalMapping
        for wanted in ["Họp tuần <dữ liệu>", "Việc số 1:", "Việc số 60:", "Đoạn 0 ", "Đoạn 79 "] { #expect(text.contains(wanted), "\(wanted)") }
    }

    @Test func aTaskTallerThanAPageIsWhole() throws {
        var (meeting, minutes, _) = sample()
        minutes.actions = [.init(task: String(repeating: "kiểm tra đường ống dữ liệu ", count: 300) + "HẾT", owner: "Đức")]
        let pdf = try #require(PDFDocument(data: ExportFormat.pdf.data(meeting, minutes: minutes, transcript: nil, notes: false, paper: .a4)))
        let text = (0..<pdf.pageCount).compactMap { pdf.page(at: $0)?.string }.joined(separator: "\n").precomposedStringWithCanonicalMapping
        #expect(pdf.pageCount > 1 && text.contains("HẾT"))
    }

    @Test func docxIsAZipThatReadersOpen() throws {
        let (meeting, minutes, transcript) = sample()
        let file = temporary().appending(path: "a.docx")
        try ExportFormat.docx.data(meeting, minutes: minutes, transcript: transcript, notes: true).write(to: file)
        // macOS's own unzip checks the sizes and checksums.
        let unzip = Process(), pipe = Pipe()
        unzip.executableURL = URL(filePath: "/usr/bin/unzip")
        unzip.arguments = ["-p", file.path, "word/document.xml"]
        unzip.standardOutput = pipe
        try unzip.run()
        let xml = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        unzip.waitUntilExit()
        #expect(unzip.terminationStatus == 0)
        #expect(XMLParser(data: Data(xml.utf8)).parse())
        #expect(xml.contains("Họp tuần &lt;dữ liệu&gt;") && xml.contains("Heading1") && xml.contains("<w:tbl>") && xml.contains("pageBreakBefore"))
    }

    @Test func fileNamesCannotLeaveTheFolder() {
        var meeting = sample().0
        meeting.title = "a/b: c\nd"
        #expect(ExportFormat.fileName(meeting).hasSuffix(" a-b- c-d"))
        #expect(ExportFormat.fileName(meeting).hasPrefix("2026-09-2"))
    }
}

@Suite struct QueryTests {
    @Test func wordsWithoutToneMarksFindMarkedOnes() {
        let text = "Mình chốt biên bản và đường ống dữ liệu."
        #expect(Query("bien ban").matches(text))
        #expect(Query("DUONG ong du lieu").matches(text))
        #expect(Query("biên bản").matches(text))
        #expect(Query("chot bien").matches(text))
        #expect(!Query("biển").matches(text))
        #expect(!Query("bien ngân").matches(text))
        #expect(Query("").matches(text))
    }
}

@Suite struct MCPTests {
    private func server() throws -> (MCPServer, Library, Meeting) {
        let root = temporary()
        let library = try Library(root: root)
        var (meeting, minutes, transcript) = sample()
        meeting.state = .processed
        try library.save(meeting)
        try library.save(transcript, in: meeting.id)
        try library.save(MinutesRun(providerID: "p", name: "p", transcriptID: "e", seconds: 1, inputTokens: nil, outputTokens: nil, minutes: minutes),
                         in: meeting.id)
        return (MCPServer(library: Library(reading: root), version: "1"), library, meeting)
    }

    private func send(_ server: MCPServer, _ json: String) throws -> [String: Any] {
        let reply = try #require(server.reply(to: Data(json.utf8)))
        #expect(!reply.contains(UInt8(ascii: "\n")))
        return try #require(try JSONSerialization.jsonObject(with: reply) as? [String: Any])
    }

    private func call(_ server: MCPServer, _ tool: String, _ arguments: String) throws -> (text: String, failed: Bool) {
        let reply = try send(server, #"{"jsonrpc":"2.0","id":7,"method":"tools/call","params":{"name":"\#(tool)","arguments":\#(arguments)}}"#)
        let result = try #require(reply["result"] as? [String: Any])
        let content = try #require(result["content"] as? [[String: String]])
        return (content[0]["text"]!, result["isError"] as! Bool)
    }

    @Test func oldClientsShakeHandsFirst() throws {
        let server = try server().0
        let reply = try send(server, #"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{}}}"#)
        let result = try #require(reply["result"] as? [String: Any])
        #expect(result["protocolVersion"] as? String == "2025-06-18")
        #expect((result["capabilities"] as? [String: Any])?["tools"] != nil)
        #expect(server.reply(to: Data(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#.utf8)) == nil)
    }

    @Test func newClientsSendTheVersionWithEveryRequest() throws {
        let server = try server().0
        let meta = #""_meta":{"io.modelcontextprotocol/protocolVersion":"2026-07-28","io.modelcontextprotocol/clientCapabilities":{}}"#
        let found = try send(server, #"{"jsonrpc":"2.0","id":"a","method":"server/discover","params":{\#(meta)}}"#)
        #expect(found["id"] as? String == "a")
        #expect(((found["result"] as? [String: Any])?["supportedVersions"] as? [String])?.first == "2026-07-28")
        let list = try #require(try send(server, #"{"jsonrpc":"2.0","id":2,"method":"tools/list","params":{\#(meta)}}"#)["result"] as? [String: Any])
        #expect(list["resultType"] as? String == "complete" && list["ttlMs"] != nil && list["cacheScope"] != nil)
        #expect((list["tools"] as? [[String: Any]])?.compactMap { $0["name"] as? String }
            == ["list_meetings", "search_transcripts", "get_minutes", "get_transcript", "list_action_items"])
        let old = try send(server, #"{"jsonrpc":"2.0","id":3,"method":"tools/list","params":{"_meta":{"io.modelcontextprotocol/protocolVersion":"1900-01-01"}}}"#)
        #expect((old["error"] as? [String: Any])?["code"] as? Int == -32022)
    }

    @Test func brokenAndUnknownMessagesGetErrors() throws {
        let server = try server().0
        func code(_ json: String) throws -> Int? { (try send(server, json)["error"] as? [String: Any])?["code"] as? Int }
        #expect(try code("{") == -32700)
        #expect(try code(#"{"jsonrpc":"2.0","id":1,"method":"resources/list"}"#) == -32601)
        #expect(try code(#"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"delete_meeting"}}"#) == -32602)
    }

    @Test func toolsReadMeetings() throws {
        let (server, _, meeting) = try server()
        let list = try call(server, "list_meetings", #"{"query":"hop tuan"}"#).text
        #expect(list.contains(meeting.id) && list.contains(#""has_minutes":true"#))
        #expect(try call(server, "list_meetings", #"{"to":"2000-01-01"}"#).text == #"{"meetings":[]}"#)
        let found = try call(server, "search_transcripts", #"{"query":"duong ong du lieu"}"#).text
        #expect(found.contains(#""time":"00:03""#) && found.contains(#""speaker":"Lan""#))
        #expect(try call(server, "get_minutes", #"{"id":"m1"}"#).text.contains("Gửi biên bản"))
        let late = try call(server, "get_transcript", #"{"id":"m1","from":"1:00:00"}"#).text
        #expect(late.contains("[1:01:01] Me: Vâng.") && !late.contains("Chào mọi người"))
        let tasks = try call(server, "list_action_items", #"{"owner":"duc","open_only":true}"#).text
        #expect(tasks.contains("Gửi biên bản") && !tasks.contains("Đặt phòng"))
        #expect(try call(server, "get_minutes", #"{"id":"../m1"}"#).failed)
    }

    @Test func longTranscriptsComeInPartsThatJoin() throws {
        let (server, library, meeting) = try server()
        let turns = (0..<900).map { said("s1", "Đoạn số \($0) " + String(repeating: "dữ liệu ", count: 14), Double($0 * 2), Double($0 * 2 + 1)) }
        try library.add(Transcript(engineID: "e", engineName: "e", seconds: 1, turns: turns), in: meeting.id)
        var all = "", from: Substring? = "00:00", parts = 0
        while let start = from, parts < 10 {
            let part = try call(server, "get_transcript", #"{"id":"m1","from":"\#(start)"}"#).text
            #expect(part.count < MCPServer.pageSize + 200)
            all += part
            parts += 1
            from = part.firstMatch(of: #/from=([0-9:]+)/#)?.1
        }
        #expect(parts > 1)
        #expect(all.matches(of: #/Đoạn số (\d+)/#).map { Int($0.1)! } == Array(0..<900))
    }

    @Test func readingNeverWritesToTheLibrary() throws {
        let root = temporary().appending(path: "none")
        let server = MCPServer(library: Library(reading: root), version: "1")
        #expect(try call(server, "list_meetings", "{}").text == #"{"meetings":[]}"#)
        #expect(!FileManager.default.fileExists(atPath: root.path))
        // A recording in progress looks like a crashed one to the app; a reader must leave it alone.
        let (other, library, _) = try self.server()
        let running = try library.create(title: "Đang ghi", app: nil)
        _ = try call(other, "list_meetings", "{}")
        #expect(library.meeting(running.id)?.state == .recording)
    }
}

@Suite struct ImportTests {
    /// Three seconds of a tone, stereo at 44.1 kHz, in the format the extension stands for.
    private func tone(_ url: URL) throws {
        let format = url.pathExtension == "wav" ? kAudioFormatLinearPCM : kAudioFormatMPEG4AAC
        let file = try AVAudioFile(forWriting: url, settings: [AVFormatIDKey: format, AVSampleRateKey: 44_100, AVNumberOfChannelsKey: 2])
        let frames = AVAudioFrameCount(3 * 44_100)
        let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: frames)!
        buffer.frameLength = frames
        for channel in 0..<2 {
            for i in 0..<Int(frames) { buffer.floatChannelData![channel][i] = 0.5 * sin(Float(i) * 440 * 2 * .pi / 44_100) }
        }
        try file.write(from: buffer)
    }

    @Test(arguments: ["m4a", "wav"]) func aFileBecomesARoomRecording(_ type: String) async throws {
        let folder = temporary(), url = folder.appending(path: "Phỏng vấn khách hàng.\(type)"), start = Date.now
        try tone(url)
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        try FileManager.default.setAttributes([.creationDate: date, .modificationDate: date], ofItemAtPath: url.path)
        let library = try Library(root: folder.appending(path: "library"))
        let meeting = try await library.importRecording(url)
        #expect(meeting.title.precomposedStringWithCanonicalMapping == "Phỏng vấn khách hàng" && meeting.titleEdited)
        // An M4A says inside when it was made, which counts more than the file's own date; a WAV has only the latter.
        if type == "wav" { #expect(meeting.startedAt == date) } else { #expect((start.addingTimeInterval(-2)...Date.now).contains(meeting.startedAt)) }
        #expect(meeting.state == .recorded && abs(meeting.duration - 3) < 0.1)
        let mic = try Wav.read(library.audio(meeting.id, "mic")), system = try Wav.read(library.audio(meeting.id, "system"))
        #expect(mic.count == Int((meeting.duration * 16_000).rounded()) && system.count == mic.count)
        #expect(mic.contains { $0 > 10_000 } && system.allSatisfy { $0 == 0 })
        #expect(try Data(contentsOf: library.peaks(meeting.id, "mic")) == Wav.peaks(of: mic))
        #expect(library.stored().map(\.id) == [meeting.id])
    }

    @Test func aBrokenFileLeavesNothingBehind() async throws {
        let folder = temporary(), url = folder.appending(path: "broken.wav")
        try Data("not audio".utf8).write(to: url)
        let library = try Library(root: folder.appending(path: "library"))
        await #expect(throws: (any Error).self) { try await library.importRecording(url) }
        #expect(try FileManager.default.contentsOfDirectory(atPath: library.meetings.path).isEmpty)
    }
}
