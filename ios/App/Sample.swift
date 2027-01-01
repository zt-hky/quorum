import Foundation
import QuorumCore

/// A made-up meeting to look around with before the first real one. An ordinary meeting otherwise, which the user deletes like any other.
/// It has no sound: the only clip in the app says other words than these.
enum Sample {
    static let id = "sample"

    private static var isVietnamese: Bool { L10n.language == "vi" }

    /// Who speaks in it, and in the drawings of the tour.
    static var names: [String] { isVietnamese ? ["Lan", "Minh", "Hà"] : ["Anna", "Ben", "Chloe"] }

    private struct Script {
        /// The speaker, from 0, and what they say.
        let said: [(Int, String)]
        /// With the turn each comes from.
        let summary: String, decisions: [(String, Int)], tasks: [(String, Int, String, Int)], question: (String, Int), note: (String, Int)
    }

    /// In place of the one made before.
    @discardableResult
    static func make(in library: Library) throws -> Meeting {
        if FileManager.default.fileExists(atPath: library.folder(id).path) { try library.delete(id) }
        let script = isVietnamese ? vietnamese : english, names = names

        var end = 0.0
        let turns = script.said.enumerated().map { i, one in
            let start = end == 0 ? 0 : end + 0.6
            // About the pace of talk.
            end = start + Double(one.1.split(separator: " ").count) * (isVietnamese ? 0.28 : 0.4)
            var turn = Turn(speaker: Speaker.remote(one.0 + 1), words: Turns.words(of: one.1, t0: start, t1: end))
            turn.id = i
            return turn
        }
        func t(_ turn: Int) -> Double { turns[turn].t0 }

        var meeting = Meeting(id: id, title: tr("Sample meeting"), startedAt: .now.addingTimeInterval(-end), app: nil)
        (meeting.titleEdited, meeting.duration, meeting.state) = (true, end, .processed)
        meeting.speakerNames = Dictionary(uniqueKeysWithValues: names.enumerated().map { (Speaker.remote($0.offset + 1), $0.element) })
        (meeting.transcriptID, meeting.minutesID) = (id, id)
        meeting.notes = Moments.line(at: t(script.note.1), script.note.0)
        try library.save(meeting)

        try library.add(Transcript(engineID: id, engineName: "Quorum", seconds: 0, turns: turns), in: id)
        let minutes = Minutes(
            title: "", summary: script.summary,
            decisions: script.decisions.map { Minutes.Point($0.0, t: t($0.1)) },
            actions: script.tasks.map { Minutes.Action(task: $0.0, owner: names[$0.1], due: $0.2, t: t($0.3)) },
            questions: [Minutes.Point(script.question.0, t: t(script.question.1))])
        try library.add(MinutesRun(providerID: id, name: "Quorum", transcriptID: id, seconds: 0, inputTokens: nil, outputTokens: nil, minutes: minutes), in: id)

        // The face of the meeting in the list, loud where somebody speaks.
        let peaks = (0..<Int(end * Double(peakRate))).map { i -> UInt8 in
            let time = Double(i) / Double(peakRate)
            guard turns.contains(where: { $0.t0 <= time && time < $0.t1 }) else { return 4 }
            return UInt8(70 + 150 * abs(sin(Double(i) * 0.37) * sin(Double(i) * 0.031)))
        }
        try Data(peaks).write(to: library.peaks(id, "mic"))
        return meeting
    }

    private static var english: Script {
        Script(
            said: [
                (0, "Let us settle the opening of the new shop. Are we still aiming for Saturday the twelfth?"),
                (1, "The shelves arrive on Monday, so the twelfth works if the painting is done this week."),
                (2, "The painter finishes on Thursday. I am more worried about the sign, it is not ordered yet."),
                (0, "Then we open on the twelfth. Chloe, can you order the sign today?"),
                (2, "I will. A lit sign takes ten days, a printed one only three."),
                (1, "Take the printed one for the opening. We can add the lit sign later."),
                (0, "Agreed. And for the first weekend, ten percent off everything?"),
                (1, "Ten percent is fine. I will set it up in the till before Friday."),
                (2, "Who writes to the neighbours? A flyer in every mailbox on our street would help."),
                (0, "I will write the flyer and print it by Wednesday."),
                (1, "One open point: do we need a second person at the counter on Saturday?"),
                (0, "Let us decide that next week, when we know how many people said they will come."),
            ],
            summary: "The team fixed the opening of the new shop for Saturday the twelfth. A printed sign is used at first, and everything is ten percent off during the first weekend.",
            decisions: [("The shop opens on Saturday the twelfth.", 3), ("A printed sign for the opening, the lit one later.", 5)],
            tasks: [("Order the printed sign", 2, "Today", 4), ("Set up the ten percent discount in the till", 1, "Friday", 7), ("Write and print the flyer", 0, "Wednesday", 9)],
            question: ("Is a second person needed at the counter on Saturday?", 10),
            note: ("Opening date agreed", 3))
    }

    private static var vietnamese: Script {
        Script(
            said: [
                (0, "Mình chốt chuyện khai trương cửa hàng mới nhé. Vẫn nhắm thứ Bảy ngày mười hai chứ?"),
                (1, "Thứ Hai kệ về, nên ngày mười hai kịp nếu sơn xong trong tuần này."),
                (2, "Thợ sơn xong hôm thứ Năm. Em lo cái bảng hiệu hơn, vẫn chưa đặt."),
                (0, "Vậy mình khai trương ngày mười hai. Hà đặt bảng hiệu trong hôm nay được không?"),
                (2, "Được ạ. Bảng đèn mất mười ngày, bảng in chỉ ba ngày."),
                (1, "Khai trương thì dùng bảng in trước, bảng đèn lắp sau cũng được."),
                (0, "Đồng ý. Còn cuối tuần đầu, mình giảm mười phần trăm tất cả nhé?"),
                (1, "Mười phần trăm được. Em sẽ cài vào máy tính tiền trước thứ Sáu."),
                (2, "Ai báo cho hàng xóm ạ? Bỏ tờ rơi vào từng hộp thư trên phố mình thì tốt."),
                (0, "Để mình viết tờ rơi và in xong trước thứ Tư."),
                (1, "Còn một chỗ chưa rõ: thứ Bảy có cần thêm một người đứng quầy không?"),
                (0, "Tuần sau mình quyết, lúc đó biết có bao nhiêu người hẹn tới."),
            ],
            summary: "Cả nhóm chốt khai trương cửa hàng mới vào thứ Bảy ngày mười hai. Trước mắt dùng bảng hiệu in, và giảm mười phần trăm tất cả trong cuối tuần đầu.",
            decisions: [("Khai trương vào thứ Bảy ngày mười hai.", 3), ("Khai trương dùng bảng hiệu in, bảng đèn lắp sau.", 5)],
            tasks: [("Đặt bảng hiệu in", 2, "Hôm nay", 4), ("Cài giảm giá mười phần trăm vào máy tính tiền", 1, "Thứ Sáu", 7), ("Viết và in tờ rơi", 0, "Thứ Tư", 9)],
            question: ("Thứ Bảy có cần thêm người đứng quầy không?", 10),
            note: ("Chốt ngày khai trương", 3))
    }
}
