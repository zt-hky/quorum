import Foundation
import Testing
@testable import QuorumCore

@Suite struct TypingTests {
    @Test func marksAroundWordsAreFoundWhenTheyClose() {
        func mark(_ words: String) -> (String, RichText.Style)? {
            Typing.mark(endingIn: words).map { (String(decoding: Array(words.utf16)[$0.inner], as: UTF16.self), $0.style) }
        }
        for (typed, inner, style) in [("a **đậm**", "đậm", RichText.Style.bold), ("*x y*", "x y", .italic), ("_x_", "x", .italic), ("~~x~~", "x", .strikethrough),
                                      ("`a*b`", "a*b", .code), ("==x==", "x", .highlight)] {
            #expect(mark(typed)?.0 == inner && mark(typed)?.1 == style, "\(typed)")
        }
        #expect(Typing.mark(endingIn: "xem [đây](example.com)")?.link == "https://example.com")
        // Still being typed, sums, file names, open code, comparisons.
        for plain in ["**x*", "2*3*", "file_name_", "`a **b**", "a == b ==", "** x**", "![a](b.png)"] {
            #expect(Typing.mark(endingIn: plain) == nil, "\(plain)")
        }
    }

    @Test func signsAtTheStartOfALineMakeBlocks() {
        let line = Minutes.Block(.paragraph, t: 5)
        for (typed, kind) in [("# ", Minutes.Block.Kind.title), ("## ", .heading), ("### ", .subheading), ("+ ", .bullet), ("1. ", .numbered), ("[] ", .task),
                              ("\" ", .quote), ("> ", .quote), ("---", .divider)] {
            #expect(Typing.block(for: typed, in: line)?.kind == kind && Typing.block(for: typed, in: line)?.t == 5, "\(typed)")
        }
        #expect(Typing.block(for: "# ", in: .init(.quote)) == nil && Typing.block(for: "[] ", in: .init(.bullet))?.kind == .task)
    }

    @Test func addressesBecomeLinks() {
        let text = RichText(runs: [.init("Xem (https://a.vn/x_(1)), www.b.vn. "), .init("http://c.vn", .code)]).linkingAddresses()
        #expect(text.runs.compactMap(\.link) == ["https://a.vn/x_(1)", "https://www.b.vn"])
        #expect(text.plain == "Xem (https://a.vn/x_(1)), www.b.vn. http://c.vn")
        #expect(Typing.addressEnding("ở https://a.vn.")?.link == "https://a.vn" && Typing.addressEnding("a.vn") == nil)
    }

    /// The new style is kept in files, read by older ones' text, and written by every export.
    @Test func inlineCodeSurvivesFilesAndExports() throws {
        let text = RichText(runs: [.init("gọi "), .init("a_b()", .code)])
        #expect(try JSONDecoder().decode(RichText.self, from: JSONEncoder().encode(text)) == text)
        let old = try JSONDecoder().decode(RichText.self, from: Data(#"[{"t":"b","s":1}]"#.utf8))
        #expect(old.runs == [.init("b", .bold)])
        let blocks = [Minutes.Block(.paragraph, text)]
        #expect(NotesHTML.fragment(blocks).contains(">a_b()</code>"))
        #expect(Markdown.body(blocks).joined().contains("gọi `a_b()`"))
        #expect(Markdown.body(blocks, flavor: .notion).joined().contains("`a_b()`"))
        #expect(Minutes.Block.markdown("gọi `a_b()`")?.first?.text == text)
        #expect(Minutes.Block.html("<p>gọi <code>a_b()</code></p>").first?.text == text)
    }
}
