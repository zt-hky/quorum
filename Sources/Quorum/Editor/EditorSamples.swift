#if DEBUG
    import AppKit
    import QuorumCore

    /// A made-up meeting whose minutes use every kind of block, for the pictures of the editor.
    enum EditorSamples {
        static func meeting() -> Meeting {
            let vi = L10n.language == "vi"
            var meeting = Meeting(id: "snap-blocks", title: vi ? "Chốt kế hoạch ra mắt bản di động" : "Mobile launch planning", startedAt: .now.addingTimeInterval(-90_000), app: "Google Meet")
            meeting.duration = 2520
            meeting.state = .processed
            meeting.speakerNames = ["me": "Kỳ", "s1": "Lan", "s2": "Minh"]
            return meeting
        }

        static func run() -> MinutesRun {
            let vi = L10n.language == "vi"
            func say(_ en: String, _ viText: String) -> RichText { RichText(vi ? viText : en) }
            func heading(_ part: Output.Part, _ en: String, _ viText: String) -> Minutes.Block { .init(.heading, say(en, viText), part: part) }
            let styled = RichText(runs: vi ? [.init("Ghi nhớ: ", .bold), .init("chỉ mở cho "), .init("10% người dùng", .highlight), .init(" trong tuần đầu, theo "),
                                               .init("hướng dẫn phát hành", link: "https://example.com/release"), .init(".")]
                                           : [.init("Remember: ", .bold), .init("open to "), .init("10% of users", .highlight), .init(" in the first week, as the "),
                                              .init("release guide", link: "https://example.com/release"), .init(" says.")])
            let body: [Minutes.Block] = [
                heading(.summary, "Summary", "Tóm tắt"),
                .init(.paragraph, say("The team agreed to launch the mobile app on 14 January. Offline mode moves to the next release, and support gets a week to prepare.",
                                      "Cả nhóm chốt ra mắt ứng dụng di động ngày 14/1. Chế độ ngoại tuyến lùi sang bản sau, bộ phận hỗ trợ có một tuần để chuẩn bị.")),
                heading(.decisions, "Decisions", "Quyết định"),
                .init(.bullet, say("Launch on 14 January, without offline mode", "Ra mắt ngày 14/1, chưa có chế độ ngoại tuyến"), t: 312),
                .init(.bullet, say("Freeze the code a week before", "Đóng băng mã nguồn trước một tuần"), t: 540),
                .init(.bullet, say("Hotfixes need a second reviewer", "Bản vá gấp phải có người thứ hai duyệt"), indent: 1),
                heading(.actions, "To do", "Việc cần làm"),
                .init(.task, say("Send the store listing for review", "Gửi trang trên cửa hàng ứng dụng để duyệt"), t: 610, done: true, owner: "Lan", due: vi ? "Th 2, 4 thg 1" : "Mon 4 Jan", dueDate: "2027-01-04"),
                .init(.task, say("Write the release note", "Viết ghi chú phát hành"), t: 755, owner: "Minh", due: vi ? "Th 6, 8 thg 1" : "Fri 8 Jan", dueDate: "2027-01-08"),
                .init(.task, say("Load test the sign-in service", "Kiểm thử tải dịch vụ đăng nhập"), t: 820, owner: "Kỳ", due: vi ? "Th 3, 29 thg 12" : "Tue 29 Dec", dueDate: "2026-12-29"),
                .init(.task, say("Book the support rota", "Xếp lịch trực hỗ trợ")),
                heading(.topics, "Topics", "Chủ đề"),
                .init(.subheading, say("Ways to roll out", "Các cách phát hành")),
                .table([[say("", ""), say("All at once", "Cùng lúc"), say("In stages", "Theo đợt")],
                        [say("Risk", "Rủi ro"), say("High", "Cao"), say("Low", "Thấp")],
                        [say("Time to everybody", "Đến mọi người sau"), say("1 day", "1 ngày"), say("2 weeks", "2 tuần")],
                        [say("Way back", "Quay lại"), say("A new build", "Phải có bản mới"), say("Stop the stage", "Dừng đợt")]]),
                .init(.paragraph, styled),
                .init(.subheading, say("Order of work", "Thứ tự công việc")),
                .init(.numbered, say("Freeze and test", "Đóng băng và kiểm thử")),
                .init(.numbered, say("Submit to the stores", "Nộp lên các cửa hàng")),
                .init(.numbered, say("Android first", "Android trước"), indent: 1),
                .init(.numbered, say("Open the first stage", "Mở đợt đầu")),
                .init(.quote, say("If sign-in is slow on the day, we stop the rollout. No debate.", "Hôm đó mà đăng nhập chậm thì dừng phát hành. Không bàn cãi.")),
                .init(.divider),
                heading(.questions, "Open questions", "Câu hỏi còn bỏ ngỏ"),
                .init(.bullet, say("Who answers the store reviews?", "Ai trả lời đánh giá trên cửa hàng?"), t: 1630),
            ]
            var minutes = Minutes(title: "", summary: "", kind: .general)
            minutes.body = body
            var run = MinutesRun(providerID: "ollama", name: "Qwen3.5 9B", transcriptID: "cohere-2", seconds: 31, inputTokens: nil, outputTokens: nil, minutes: minutes)
            run.edited = false
            return run
        }

        /// In the library of the debug run, and in the list.
        @MainActor
        static func add(to model: AppModel) -> Meeting {
            let meeting = meeting()
            if model.meeting(meeting.id) == nil { model.add(meeting) }
            try? model.library.save(meeting)
            try? FileManager.default.removeItem(at: model.library.folder(meeting.id).appending(path: "minutes"))
            _ = try? model.library.add(run(), in: meeting.id)
            var stored = meeting
            stored.minutesID = "ollama"
            return stored
        }
    }
#endif
