import Foundation
import Testing
@testable import QuorumCore

private func transcript(_ turns: [String], engine: String = "e") -> Transcript {
    Transcript(engineID: engine, engineName: engine, seconds: 1, turns: turns.enumerated().map { i, text in
        var turn = Turn(speaker: i % 2 == 0 ? "s1" : "me", words: Turns.words(of: text, t0: Double(i) * 10, t1: Double(i) * 10 + 8))
        turn.id = i
        return turn
    })
}

@MainActor @Suite struct TermTests {
    private func core(_ text: String, misheard: Bool = false, name: Bool = false, _ languages: [String] = ["vi", "en"]) -> String? {
        Terms.core(text, wasMisheard: misheard, isName: name, languages)
    }

    @Test func syllablesFollowTheRules() {
        for word in ["nghiêng", "Khoa", "được", "người", "chuyển", "quý", "giờ", "tuyết", "khuya", "hoà", "ở", "Nguyễn"] { #expect(Terms.isSyllable(word), "\(word)") }
        for word in ["cutover", "dbt", "Jira", "sprint", "deploy", "Zalo", "data", "KPI", "team", "Kafka", "blog", "file"] { #expect(!Terms.isSyllable(word), "\(word)") }
    }

    @Test func everydayWordsAreNoTerms() {
        for word in ["meeting", "deadline", "Deadline", "doanh thu", "báo cáo", "Tuesday", "January", "Vietnam", "CEO", "OK", "API", "khách hàng", "customers", "Hà Nội", "Tài chính", "2027", "10%", "marketing budget", "PowerPoint", "iPhone", "VAT"] {
            #expect(core(word) == nil, "\(word)")
        }
    }

    @Test func namesProductsAndAcronymsAre() {
        for word in ["dbt", "BigQuery", "Kafka", "Jira", "Metabase", "KPI", "OKR", "ETL", "VNPay", "Zalo", "Kubernetes", "PagerDuty", "K8s", "Nguyễn Minh Khoa", "Trần Thu Hà"] {
            #expect(core(word) == word, "\(word)")
        }
        // A product that borrows an everyday word shows in its capital, or in how badly it was heard.
        #expect(core("Airflow") == nil && core("Airflow", name: true) == "Airflow" && core("cutover", misheard: true) == "cutover" && core("cutover") == nil)
        #expect(core("dbt model") == "dbt" && core("bảng BigQuery") == "BigQuery" && core("Google Cloud Storage", name: true) == "Google Cloud Storage")
        // German words are known where German is spoken.
        #expect(core("Besprechung", ["de", "en"]) == nil && core("会議の議事録") == nil)
    }

    @Test func aMishearingSoundsLikeTheWord() {
        for (heard, term) in [("sờ nâu phờ lếch", "Snowflake"), ("kháp ca", "Kafka"), ("cu to ve", "cutover"), ("e flow", "Airflow"), ("dê bê tê", "dbt"), ("ku bơ nét", "Kubernetes"), ("gia ra", "Jira"),
                              ("big cu ri", "BigQuery"), ("mê ta bây", "Metabase"), ("lympho bao", "lympho bào")] { #expect(Terms.sounds(heard, like: term), "\(heard)") }
        for (heard, term) in [("doanh thu", "revenue"), ("báo cáo", "report"), ("khách hàng", "customer"), ("ngân sách", "budget"), ("họp", "meeting"), ("bảng lương", "payroll"), ("hợp đồng", "contract"), ("kho", "warehouse")] {
            #expect(!Terms.sounds(heard, like: term), "\(heard)")
        }
    }

    @Test func onlyWhatWasSaidCounts() {
        let t = transcript(["Tuần sau cu to ve, rồi chạy big query nhé.", "Doanh thu trên Airflow thì ổn."])
        let found = Terms.check([("cutover", "cu to ve"), ("BigQuery", "BigQuery"), ("revenue", "doanh thu"), ("Terraform", "Terraform"), ("Airflow", nil), ("Kafka", "kháp ca")], in: t)
        #expect(found.map(\.text) == ["cutover", "BigQuery", "Airflow"] && found.map(\.heard) == [["cu to ve"], [], []])
        #expect(Terms.places(of: "tuần", in: t).map(\.isInside) == [false] && Terms.places(of: "airflow", in: t).map(\.text) == ["Airflow"])
    }

    @Test func participantsAreCleanedUp() {
        #expect(["Kỳ Nguyễn (Guest)", "Lan", "Ludwig van Beethoven", "田中", "Lan | Finance"].map(Terms.person) == ["Kỳ Nguyễn", "Lan", "Ludwig van Beethoven", "田中", "Lan"])
        #expect(["iPhone của Lan", "Room 3", "lan@acme.vn", "Phòng họp Sapa", "", "+84 90"].allSatisfy { Terms.person($0) == nil })
    }

    @Test func termsAreReadFromTheAnswer() {
        let reply = #"<think>{"terms":[]}</think>{"title":"T","summary":"S","terms":[{"term":"dbt","heard":"DBT"},{"heard":"x"},{"term":"Jira"}]}"#
        #expect(MinutesWriter.terms(reply).map(\.term) == ["dbt", "Jira"] && MinutesWriter.terms("no").isEmpty)
        var brief = MinutesWriter.Brief()
        #expect(MinutesWriter.system(brief).contains("\"terms\"") && MinutesWriter.schema(brief).contains("\"heard\""))
        brief.asksTerms = false
        #expect(!MinutesWriter.mergeSystem(brief).contains("\"terms\"") && !MinutesWriter.schema(brief).contains("\"heard\""))
    }
}

@MainActor @Suite struct SuggestionTests {
    private let spoken = ["vi", "en"]

    @Test func aWordNeedsTwoMeetingsUnlessTheUserKnowsIt() {
        var s = Suggestions()
        let t = transcript(["Chạy dbt trên Snowflake nhé."])
        s.read([Keyword("dbt")], in: t, of: "a", languages: spoken)
        s.read([Keyword("dbt")], in: t, of: "a", languages: spoken)
        #expect(s.ready(besides: []).isEmpty)
        s.read([Keyword("DBT", heard: ["dê bê tê"])], in: t, of: "b", languages: spoken)
        #expect(s.ready(besides: []).map(\.keyword.text) == ["dbt"] && s.ready(besides: [])[0].keyword.heard == ["dê bê tê"])
        #expect(s.ready(besides: [], in: "c").isEmpty && s.ready(besides: [], in: "a").count == 1)
        s.correct([Keyword("cutover", heard: ["cu to ve"])], in: "c", languages: spoken)
        #expect(s.ready(besides: []).map(\.keyword.text) == ["cutover", "dbt"])
        #expect(s.ready(besides: [Keyword("DBT")]).map(\.keyword.text) == ["cutover"])
    }

    @Test func correctionsOfEverydayWordsAreNoSuggestions() {
        var s = Suggestions()
        s.correct([Keyword("nghiên cứu", heard: ["nghiêng cứu"]), Keyword("their", heard: ["there"]), Keyword("báo cáo", heard: ["bao cao"])], in: "a", languages: spoken)
        #expect(s.ready(besides: []).isEmpty)
    }

    @Test func peopleOfASmallCallAreSuggestedAtOnceAndAnAudienceIsNot() {
        var s = Suggestions()
        s.meet(["Lan Trần", "Minh", "iPhone"], in: "a")
        #expect(Set(s.ready(besides: []).map(\.keyword.text)) == ["Lan Trần", "Minh"])
        let audience = (0..<40).map { i in "Guest" + "ABCDEFGH".prefix(i / 5 + 1).suffix(1) + "abcde".prefix(i % 5 + 1).suffix(1) }
        s.meet(audience, spoke: [audience[3]], in: "b")
        #expect(s.ready(besides: [], in: "b").map(\.keyword.text) == [audience[3]])
    }

    @Test func whatIsDismissedStaysAway() throws {
        var s = Suggestions()
        s.meet(["Lan"], in: "a")
        s.drop("lan", forEver: true)
        s.meet(["Lan"], in: "b")
        s = try JSONDecoder().decode(Suggestions.self, from: JSONEncoder().encode(s))
        s.correct([Keyword("Lan", heard: ["Lăng"])], in: "c", languages: spoken)
        s.meet(["Lan"], in: "d")
        #expect(s.ready(besides: []).isEmpty)
        s.want("Lan")
        s.meet(["Lan"], in: "e")
        #expect(s.ready(besides: []).count == 1)
    }

    @Test func aFormHeardInTwoMeetingsIsKept() {
        var s = Suggestions()
        let form = KeywordFixer.Sounded("kêu lex", as: "Culex")
        #expect(s.hear([form, form], in: "a").isEmpty && s.hear([form], in: "a").isEmpty)
        #expect(s.hear([form], in: "b") == [form])
    }

    @Test func aWordPutBackIsNeverReplacedAgain() throws {
        var s = Suggestions(), keywords = [Keyword("Culex", heard: ["kêu lex"])]
        _ = s.hear([.init("kêu lex", as: "Culex")], in: "a")
        let back = KeywordFixer.learn(from: "muỗi Culex đốt", to: "muỗi kêu lex đốt")
        #expect(back.map(\.text) == ["kêu lex"] && s.takesBack(back[0]))
        s.correct(back, in: "a", languages: spoken)
        s = try JSONDecoder().decode(Suggestions.self, from: JSONEncoder().encode(s))
        keywords.forget(s.refusals)
        #expect(keywords[0].heard.isEmpty && s.ready(besides: []).isEmpty)
        #expect(s.hear([.init("kêu lex", as: "Culex")], in: "b").isEmpty)
        // Changing their mind again takes the refusal back.
        s.correct(KeywordFixer.learn(from: "muỗi kêu lex đốt", to: "muỗi Culex đốt"), in: "c", languages: spoken)
        keywords = [Keyword("Culex", heard: ["kêu lex"])]
        keywords.forget(s.refusals)
        #expect(keywords[0].heard == ["kêu lex"])
    }

    /// "Lyme" is four letters, and putting back what stood there must still be noticed.
    @Test func aShortNamePutBackIsNoticed() {
        #expect(KeywordFixer.learn(from: "bệnh Lyme này", to: "bệnh lai này").map(\.heard) == [["Lyme"]])
    }

    @Test func keywordsAreCountedByMeeting() {
        var s = Suggestions()
        s.said(["go-live"], in: "a")
        s.said(["go-live"], in: "a")
        s.said(["Go-Live"], in: "b")
        #expect(s.meetings(saying: "go-live") == 2)
        s.forget("a")
        s.forget("b")
        #expect(s == Suggestions())
    }

    @Test func wordsSavedBeforeStillLoad() throws {
        let old = try JSONDecoder().decode(Suggestions.self, from: Data(#"{"words":[],"dismissed":["lan"]}"#.utf8))
        #expect(old.isDismissed("Lan") && old.refusals.isEmpty && old.meetings(saying: "x") == 0)
    }

    @Test func newUsersLearnByThemselvesAndOldOnesKeepTheirChoice() throws {
        #expect(AppSettings.load(nil).addsWords)
        #expect(!AppSettings.load(Data(#"{"welcomed":true}"#.utf8)).addsWords)
        var chosen = AppSettings()
        chosen.addsWords = false
        #expect(!AppSettings.load(try JSONEncoder().encode(chosen)).addsWords)
    }

    @Test func aDeletedMeetingLeavesNothing() {
        var s = Suggestions()
        s.meet(["Lan"], in: "a")
        s.forget("a")
        #expect(s == Suggestions())
    }

    @Test func choosingATranscriptTellsWhichWordsWereRight() {
        let right = transcript(["tuần sau mình chạy dbt trên Snowflake rồi báo cáo", "vâng em xem Kafka"])
        let wrong = transcript(["tuần sau mình chạy đê bê tê trên sờ nâu phờ lếch rồi báo cáo", "vâng em xem kháp ca"], engine: "f")
        var s = Suggestions()
        for id in ["a", "b"] { s.read(Suggestions.differences(right, from: [wrong]), in: right, of: id, languages: spoken) }
        #expect(Set(s.ready(besides: []).map(\.keyword.text)) == ["dbt", "Snowflake", "Kafka"])
        #expect(s.ready(besides: []).first { $0.keyword.text == "Snowflake" }?.keyword.heard == ["sờ nâu phờ lếch"])
    }
}

/// Thirty made-up meetings of a data team in one month, the same for every run. The writer behaves as qwen3.5:9b did on the meetings in
/// `Tests/Writers`: it finds most terms, and adds everyday words, translations and words nobody said.
@MainActor @Suite struct MonthTests {
    /// What this team would want to have as keywords, with what a speech model makes of it.
    static let terms: [(right: String, heard: String?)] = [
        ("dbt", "đê bê tê"), ("Snowflake", "sờ nâu phờ lếch"), ("Kafka", "kháp ca"), ("Airflow", "e flow"), ("BigQuery", "bích cu ri"), ("Metabase", "mê ta bây"), ("cutover", "cu to ve"),
        ("backfill", "bách phiu"), ("Jira", "gia ra"), ("VNPay", "vi en pay"), ("MoMo", nil), ("Kubernetes", "ku bơ nét"), ("SLO", nil), ("OKR", nil), ("PagerDuty", "pây giờ đu ti"),
        ("Terraform", "te ra phom"), ("UAT", nil), ("GMV", nil), ("Looker", "lúc cơ"), ("idempotency", "ai đem pô ten xi"),
    ]
    static let junk: [(term: String, heard: String)] = [
        ("deadline", "deadline"), ("doanh thu", "doanh thu"), ("revenue", "doanh thu"), ("customer", "khách hàng"), ("Tuesday", "thứ ba"), ("API", "API"), ("báo cáo", "báo cáo"), ("Prometheus", "Prometheus"),
        ("Hà Nội", "Hà Nội"), ("budget", "ngân sách"), ("staging", "staging"), ("page table", "page table"), ("Họp", "Họp"), ("dashboard", "dashboard"), ("incremental model", "incremental model"), ("Data team", "Data team"),
        // These get through: macOS does not know them any better than the team's own words.
        ("HR", "HR"), ("GPS", "GPS"), ("PowerPoint", "PowerPoint"), ("VAT", "VAT"),
    ]
    static let team = ["Trần Thu Hà", "Khoa Lê", "Minh", "Linh Phạm", "Tuấn", "Sarah Miller", "Vy"]

    @Test func aMonthOfThirtyMeetings() {
        var seed: UInt64 = 42
        func roll(_ n: Int) -> Int { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Int(seed >> 33) % n }
        func some<T>(_ list: [T], _ n: Int) -> [T] { var rest = list; return (0..<n).map { _ in rest.remove(at: roll(rest.count)) } }
        // Half the terms come up all the time, the others now and then.
        func ofToday() -> [(right: String, heard: String?)] { some(Array(Self.terms.prefix(10)), 4) + some(Array(Self.terms.suffix(10)), 1) }

        var s = Suggestions(), keywords: [Keyword] = [], perMeeting: [Int] = [], said: [String: Int] = [:], shown: Set<String> = []
        for n in 0..<30 {
            let id = "m\(n)", today = ofToday(), noise = some(Self.junk, 5)
            var lines: [String] = [], claims: [(term: String, heard: String?)] = []
            for (right, heard) in today {
                said[right, default: 0] += 1
                let form = heard != nil && roll(10) < 4 ? heard! : right
                lines.append("Hôm nay mình xem lại phần \(form) rồi báo cáo doanh thu cho khách hàng.")
                if roll(10) < 7 { claims.append((right, form)) }
            }
            // One of the claimed words was never said.
            lines += noise.filter { $0.term != "Prometheus" }.map { "\($0.heard) thì để thứ ba bàn tiếp, còn \($0.heard) của tuần trước xong rồi." }
            claims += noise.map { ($0.term, $0.heard) }
            // And what the speech model made up, another word every time, taken for a term.
            let nonsense = "Zen" + ["tri", "lo", "ka", "mo", "ru"][n % 5] + ["x", "vex", "dor", "bim", "quil", "tam"][n / 5]
            lines.append("Phần \(nonsense) thì chưa rõ.")
            claims.append((nonsense, nonsense))
            let t = transcript(lines)
            // A call of the team, every tenth one with a hall full of guests.
            let guests = n % 10 == 9 ? (0..<60).map { i in "Khách " + "ABCDEFGHIJKLMNOPQRSTUVWXYZ".dropFirst(i % 26).prefix(1) + "abcdefgh".dropFirst(i / 26 + n / 10).prefix(1) + "o" } : []
            s.meet(some(Self.team, 4) + guests + ["Phòng họp 3", "iPad"], in: id)
            s.read(Terms.check(claims, in: t), in: t, of: id, languages: ["vi", "en"])
            // Now and then the user puts something right: a term, a typing mistake.
            if n % 8 == 3, let (right, heard) = today.first(where: { $0.heard != nil }) { s.correct(KeywordFixer.learn(from: "phần \(heard!) nhé", to: "phần \(right) nhé"), in: id, languages: ["vi", "en"]) }
            if n % 8 == 5 { s.correct(KeywordFixer.learn(from: "chúng tôi nghiêng cứu thêm", to: "chúng tôi nghiên cứu thêm"), in: id, languages: ["vi", "en"]) }
            // They look at the end of every meeting and take everything.
            let new = s.ready(besides: keywords)
            perMeeting.append(new.count)
            shown.formUnion(new.map(\.keyword.text))
            new.forEach { keywords.remember($0.keyword) }
        }

        let wanted = Set(Self.terms.map(\.right) + Self.team), often = Self.terms.filter { said[$0.right, default: 0] >= 4 }.map(\.right)
        let useless = shown.subtracting(wanted).sorted(), missed = often.filter { !shown.contains($0) }
        print("month: \(shown.count) suggestions, \(useless.count) useless \(useless); per meeting \(perMeeting), \(shown.intersection(Self.terms.map(\.right)).count) of \(said.count) terms said, missed of \(often.count) frequent: \(missed)")
        #expect(shown.isSuperset(of: Self.team) && missed.count <= 1)
        #expect(useless.count * 10 <= shown.count && perMeeting.max()! <= 6)
        // What was misheard comes along, and nothing everyday is ever written over.
        let fixer = KeywordFixer(keywords)
        #expect(fixer.fix(Turns.words(of: "chạy sờ nâu phờ lếch", t0: 0, t1: 1)).map(\.text) == ["chạy", "Snowflake"])
        let everyday = "hôm nay mình báo cáo doanh thu cho khách hàng ở Hà Nội rồi xem ngân sách và deadline của staging"
        #expect(fixer.fix(Turns.words(of: everyday, t0: 0, t1: 1)).map(\.text).joined(separator: " ") == everyday)
    }
}
