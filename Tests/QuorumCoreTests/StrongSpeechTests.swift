import Testing
@testable import QuorumCore

/// Which model hears the next phrase on an iPhone, through every way the app can leave the front.
@Suite struct PhraseTurnsTests {
    /// An app that hears phrases: `front` changes as the test says, and `during` happens while the strong model is at work.
    private final class Phone {
        var front = PhraseTurns.Front(allows: true, departures: 0)
        var turns = PhraseTurns()

        func leave() { (front.allows, front.departures) = (false, front.departures + 1) }

        func hear(cutOff: Bool = false, during: () -> Void = {}) -> PhraseTurns.Ear {
            turns.hear({ front }, strong: {
                during()
                return cutOff ? nil : .strong
            }, small: { .small })
        }
    }

    @Test func theStrongModelHearsWhileTheAppIsInFrontAndTheSmallOneWhileItIsNot() {
        let phone = Phone()
        #expect(phone.hear() == .strong)
        phone.leave()
        var isAsked = false
        let away = phone.hear { isAsked = true }
        #expect(away == .small && !isAsked)
        phone.front.allows = true
        #expect(phone.hear() == .strong)
    }

    @Test func aPhraseCutOffByLeavingIsHeardAgainAndTheStrongModelReturns() {
        let phone = Phone()
        #expect(phone.hear(cutOff: true) { phone.leave() } == .small)
        phone.front.allows = true
        #expect(phone.hear() == .strong)
    }

    @Test func leavingAndReturningWithinOnePhraseCountsAsLeaving() {
        let phone = Phone()
        let heard = phone.hear(cutOff: true) {
            phone.leave()
            phone.front.allows = true
        }
        #expect(heard == .small)
        #expect(phone.hear() == .strong)
    }

    @Test func aPhraseThatCameThroughCountsThoughTheAppLeft() {
        let phone = Phone()
        let heard = phone.hear { phone.leave() }
        #expect(heard == .strong)
    }

    @Test func aFailureWithTheAppInFrontIsNotTriedAgain() {
        let phone = Phone()
        #expect(phone.hear(cutOff: true) == .small)
        var isAsked = false
        let after = phone.hear { isAsked = true }
        #expect(after == .small && !isAsked)
    }

    @Test func theNameSaysWhoHeard() {
        let phone = Phone()
        _ = phone.hear()
        #expect(phone.turns.name(strong: "Big", small: "Little") == "Big")
        phone.leave()
        _ = phone.hear()
        #expect(phone.turns.name(strong: "Big", small: "Little") == "Big + Little")

        let away = Phone()
        away.leave()
        _ = away.hear()
        #expect(away.turns.name(strong: "Big", small: "Little") == "Little")
    }

    @Test func onlyPhonesWithEightGigabytesCarryTheStrongModel() {
        #expect(StrongSpeech.fits("cohere-2-compact", 7_900_000_000))
        #expect(!StrongSpeech.fits("cohere-2-compact", 6 << 30))
        #expect(!StrongSpeech.fits("cohere-2-nano-ane", 16 << 30))
    }
}
