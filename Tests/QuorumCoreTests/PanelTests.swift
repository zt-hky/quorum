import Foundation
import Testing
@testable import QuorumCore

struct PanelStateTests {
    private let meet = Call(bundleID: "com.google.Chrome", service: "Google Meet", title: "Weekly sync")
    private let zoom = Call(bundleID: "us.zoom.", service: "Zoom")

    /// Runs the clock like the app does and returns the first thing it asks for.
    private func run(_ s: inout PanelState, _ from: Double, _ to: Double) -> PanelState.Action? {
        for i in Int(from * 5)...Int(to * 5) { if let action = s.handle(.tick, at: Double(i) / 5) { return action } }
        return nil
    }

    private func offered(_ call: Call) -> PanelState {
        var s = PanelState()
        _ = s.handle(.call(call, nil), at: 0)
        return s
    }

    private func recording(_ call: Call?, form: PanelState.Form = .small) -> PanelState {
        var s = PanelState(form: form)
        if let call { _ = s.handle(.call(call, nil), at: 0) }
        _ = s.handle(.started, at: 0)
        return s
    }

    /// The microphone says "Google Chrome" first; which service it is comes a moment later, from the tab or the extension.
    @Test func aServiceLearnedLaterIsStillRecordedByItself() {
        var s = offered(Call(bundleID: "com.google.Chrome", service: "Google Chrome"))
        _ = s.handle(.call(meet, .always), at: 2)
        #expect(s.face == .starting(meet))
        #expect(run(&s, 2, 8) == .record)
    }

    @Test func leavingAndRejoiningCountsDownAgain() {
        var s = PanelState()
        _ = s.handle(.call(meet, .always), at: 0)
        _ = s.handle(.cancel, at: 1)
        _ = s.handle(.call(nil, nil), at: 2)
        _ = s.handle(.call(meet, .always), at: 3)
        #expect(s.face == .starting(meet))
    }

    @Test func aRecordedCallIsNotStartedTwice() {
        var s = recording(meet)
        _ = s.handle(.call(meet, .always), at: 5)
        #expect(s.face == .recording && run(&s, 5, 12) == nil)
    }

    // MARK: Offer

    @Test func offerLeavesIntoTheMenuBar() {
        var s = offered(meet)
        #expect(run(&s, 0, 11.8) == nil)
        #expect(s.face == .offer(meet))
        #expect(run(&s, 11.8, 12.2) == nil)
        #expect(s.face == nil)
        #expect(s.callToRecord == meet)
        _ = s.handle(.call(nil, nil), at: 20)
        #expect(s.callToRecord == nil)
    }

    @Test func pointerHoldsTheOffer() {
        var s = offered(meet)
        _ = s.handle(.attention(true), at: 11)
        #expect(run(&s, 11, 60) == nil)
        #expect(s.face == .offer(meet))
        _ = s.handle(.attention(false), at: 60)
        // One second was left; nothing vanishes right behind the pointer.
        _ = run(&s, 60, 62.8)
        #expect(s.face == .offer(meet))
        _ = run(&s, 62.8, 63.2)
        #expect(s.face == nil)
    }

    @Test func aCallIsOfferedOnce() {
        var s = offered(Call(bundleID: meet.bundleID, service: "Google Chrome"))
        _ = s.handle(.call(meet, nil), at: 3)
        #expect(s.face == .offer(meet))
        #expect(s.countdown?.left(at: 3) == 9)
        _ = s.handle(.cancel, at: 4)
        #expect(s.face == nil)
        var named = meet
        named.title = "Review"
        _ = s.handle(.call(named, nil), at: 5)
        #expect(s.face == nil)
        #expect(s.callToRecord == named)
        _ = s.handle(.call(zoom, nil), at: 6)
        #expect(s.face == .offer(zoom))
        _ = s.handle(.call(nil, nil), at: 7)
        _ = s.handle(.call(meet, nil), at: 8)
        #expect(s.face == .offer(meet))
    }

    @Test func neverForAnApp() {
        var s = offered(meet)
        _ = s.handle(.never, at: 1)
        #expect(s.face == nil && s.callToRecord == nil)
        _ = s.handle(.call(nil, nil), at: 2)
        _ = s.handle(.call(meet, .never), at: 3)
        #expect(s.face == nil && s.callToRecord == nil)
        // The browser turns out to show a service that is never recorded.
        var late = offered(Call(bundleID: meet.bundleID, service: "Google Chrome"))
        _ = late.handle(.call(meet, .never), at: 1)
        #expect(late.face == nil)
    }

    @Test func alwaysIsExplainedFirst() {
        var s = offered(meet)
        #expect(s.handle(.askAlways, at: 1) == nil)
        #expect(s.face == .explain(meet))
        _ = s.handle(.cancel, at: 2)
        #expect(s.face == .offer(meet))
        _ = s.handle(.askAlways, at: 3)
        #expect(s.handle(.always, at: 4) == .record)
    }

    @Test func alwaysCountsDownAndCanBeCancelled() {
        var s = PanelState()
        _ = s.handle(.call(meet, .always), at: 0)
        #expect(s.face == .starting(meet))
        // A pointer that lies there does not lose the start of the meeting.
        _ = s.handle(.attention(true), at: 1)
        #expect(run(&s, 1, 4.8) == nil)
        #expect(run(&s, 4.8, 5.2) == .record)
        #expect(run(&s, 5.2, 30) == nil)

        var cancelled = PanelState()
        _ = cancelled.handle(.call(meet, .always), at: 0)
        _ = cancelled.handle(.hide(.tab), at: 1)
        #expect(cancelled.face == .starting(meet))
        _ = cancelled.handle(.cancel, at: 2)
        #expect(run(&cancelled, 2, 30) == nil)
        _ = cancelled.handle(.call(meet, .always), at: 31)
        #expect(cancelled.face == nil)
        #expect(cancelled.callToRecord == meet)
    }

    @Test func voiceOverGetsMoreTime() {
        var s = PanelState()
        s.patience = 4
        _ = s.handle(.call(meet, nil), at: 0)
        _ = run(&s, 0, 40)
        #expect(s.face == .offer(meet))
    }

    // MARK: Recording

    @Test func hidingAndShowing() {
        var s = recording(meet, form: .open)
        _ = s.handle(.hide(.tab), at: 1)
        #expect(s.form == .tab && s.isVisible)
        _ = s.handle(.hide(.menuBar), at: 2)
        #expect(!s.isVisible)
        _ = s.handle(.show, at: 3)
        #expect(s.form == .open && s.isVisible)
        _ = s.handle(.shrink, at: 4)
        _ = s.handle(.hide(.menuBar), at: 5)
        _ = s.handle(.stopped("a"), at: 6)
        #expect(s.isVisible)
        _ = s.handle(.started, at: 7)
        #expect(!s.isVisible)
        _ = s.handle(.show, at: 8)
        #expect(s.form == .small)
    }

    @Test func stopTakesTwoClicksThatAreNotADoubleClick() {
        var s = recording(nil)
        _ = s.handle(.askStop, at: 10)
        #expect(s.isConfirming)
        #expect(s.handle(.stop, at: 10.2) == nil)
        #expect(s.isConfirming)
        #expect(s.handle(.stop, at: 11) == .stop)

        var forgotten = recording(nil)
        _ = forgotten.handle(.askStop, at: 10)
        #expect(run(&forgotten, 10, 15.2) == nil)
        #expect(!forgotten.isConfirming && forgotten.face == .recording)
        _ = forgotten.handle(.askStop, at: 20)
        _ = forgotten.handle(.cancel, at: 21)
        #expect(!forgotten.isConfirming && forgotten.face == .recording)
    }

    @Test func aFailureStaysUntilItIsDismissed() {
        var s = recording(meet, form: .menuBar)
        _ = s.handle(.failed("Disk full"), at: 1)
        #expect(s.face == .failed("Disk full") && s.isVisible && !s.isRecording)
        _ = s.handle(.call(nil, nil), at: 2)
        _ = s.handle(.call(zoom, nil), at: 3)
        #expect(run(&s, 3, 600) == nil)
        #expect(s.face == .failed("Disk full"))
        #expect(s.handle(.record, at: 600) == .record)
        _ = s.handle(.cancel, at: 601)
        #expect(s.face == nil)
    }

    @Test func askingToStopShowsAHiddenPanelAndForgetsInFiveSeconds() {
        var s = recording(nil, form: .menuBar)
        _ = s.handle(.askStop, at: 10)
        #expect(s.isVisible && s.isConfirming)
        // A link that asks again is not the second answer.
        #expect(s.handle(.askStop, at: 12) == nil && s.isConfirming)
        #expect(s.handle(.stop, at: 13) == .stop)

        // A pointer that rests on the card must not keep the question, and with it the end of the call, open for ever.
        var rested = recording(meet)
        _ = rested.handle(.askStop, at: 0)
        _ = rested.handle(.attention(true), at: 1)
        _ = run(&rested, 1, 6)
        #expect(!rested.isConfirming && rested.face == .recording)
    }

    @Test func aLinkIsAskedBeforeItRecords() {
        var s = PanelState()
        #expect(s.handle(.askRecord, at: 0) == nil && s.face == .requested)
        #expect(run(&s, 0, 13) == nil && s.face == nil)
        _ = s.handle(.askRecord, at: 20)
        #expect(s.handle(.record, at: 21) == .record)
        var busy = recording(nil)
        _ = busy.handle(.askRecord, at: 1)
        #expect(busy.face == .recording)
    }

    // MARK: End

    @Test func silenceAfterTheCallStopsTheRecording() {
        var s = recording(meet, form: .menuBar)
        _ = s.handle(.call(nil, nil), at: 100)
        #expect(run(&s, 100, 107.8) == nil)
        #expect(s.face == .recording)
        #expect(run(&s, 107.8, 108.2) == nil)
        #expect(s.face == .ended && s.isVisible)
        _ = s.handle(.hide(.menuBar), at: 109)
        #expect(s.face == .ended)
        #expect(run(&s, 109, 127.8) == nil)
        #expect(run(&s, 127.8, 128.4) == .stop)
        _ = s.handle(.stopped("a"), at: 129)
        #expect(s.face == .saved("a"))
        #expect(run(&s, 129, 137.4) == nil)
        #expect(s.face == nil)
    }

    @Test func speechHoldsTheStop() {
        var s = recording(meet)
        _ = s.handle(.call(nil, nil), at: 0)
        _ = run(&s, 0, 20)
        #expect(s.face == .ended && s.countdown != nil)
        _ = s.handle(.speech, at: 20)
        #expect(s.face == .ended && s.countdown == nil)
        #expect(run(&s, 20, 27.8) == nil)
        #expect(s.countdown == nil)
        #expect(run(&s, 27.8, 47.8) == nil)
        #expect(run(&s, 47.8, 48.6) == .stop)
    }

    @Test func peopleWhoTalkOnAreAskedWithoutACountdown() {
        var s = recording(meet)
        _ = s.handle(.call(nil, nil), at: 0)
        for i in 1...59 {
            _ = s.handle(.speech, at: Double(i))
            _ = s.handle(.tick, at: Double(i))
        }
        #expect(s.face == .recording)
        _ = s.handle(.speech, at: 60)
        _ = s.handle(.tick, at: 60)
        #expect(s.face == .ended && s.countdown == nil)
    }

    @Test func keepRecordingIsAskedOncePerCall() {
        var s = recording(meet)
        _ = s.handle(.call(nil, nil), at: 0)
        _ = run(&s, 0, 10)
        _ = s.handle(.cancel, at: 10)
        #expect(run(&s, 10, 600) == nil)
        #expect(s.face == .recording)
        _ = s.handle(.call(zoom, nil), at: 600)
        _ = s.handle(.call(nil, nil), at: 700)
        _ = run(&s, 700, 709)
        #expect(s.face == .ended)
        // Back in the call: nothing to ask.
        _ = s.handle(.call(zoom, nil), at: 710)
        #expect(s.face == .recording)
        #expect(run(&s, 710, 900) == nil)
    }

    @Test func aRecordingWithoutACallNeverStopsByItself() {
        var s = recording(nil)
        _ = s.handle(.call(nil, nil), at: 5)
        #expect(run(&s, 5, 4000) == nil)
        #expect(s.face == .recording)
    }

    @Test func stoppingDuringTheCallDoesNotOfferItAgain() {
        var s = recording(meet)
        _ = s.handle(.stopped("a"), at: 10)
        var named = meet
        named.title = "Review"
        _ = s.handle(.call(named, nil), at: 11)
        #expect(s.face == .saved("a"))
        #expect(s.callToRecord == named)
    }
}

struct SoundWatchTests {
    @Test func typingIsNotSpeech() {
        var typing = SoundWatch(), talking = SoundWatch()
        for i in 0..<100 {
            typing.update(mic: i % 4 == 0 ? 0.2 : 0.002, system: 0, at: Double(i) / 10)
            #expect(!typing.isSpeech)
            // Buffers and ticks do not line up, so some ticks have no sound.
            talking.update(mic: i % 5 == 0 ? 0 : 0.1, system: 0, at: Double(i) / 10)
        }
        #expect(talking.isSpeech)
    }

    @Test func aMutedMicrophoneIsNoticed() {
        var watch = SoundWatch()
        for i in 0..<149 { watch.update(mic: 0, system: 0.3, at: Double(i) / 10) }
        #expect(!watch.micIsDead)
        for i in 149..<200 { watch.update(mic: 0, system: 0.3, at: Double(i) / 10) }
        #expect(watch.micIsDead)
        watch.update(mic: 0.002, system: 0, at: 20)
        #expect(!watch.micIsDead)
    }
}

struct PanelSpotTests {
    private let area = CGRect(x: 0, y: 40, width: 1440, height: 820)
    private let pill = CGSize(width: 240, height: 44), card = CGSize(width: 340, height: 420)

    @Test func snapsToEdgesAndCorners() {
        let spot = PanelSpot(CGRect(x: 1170, y: 790, width: 240, height: 44), in: area)
        #expect(spot.right && !spot.bottom && spot.dx == 0 && spot.dy == 0)
        #expect(spot.frame(pill, in: area) == CGRect(x: 1188, y: 804, width: 240, height: 44))
        let left = PanelSpot(CGRect(x: -20, y: 300, width: 240, height: 44), in: area)
        #expect(!left.right && left.bottom && left.dx == 0 && left.dy == 248)
        let free = PanelSpot(CGRect(x: 500, y: 600, width: 240, height: 44), in: area)
        #expect(free.frame(pill, in: area).origin == CGPoint(x: 500, y: 600))
    }

    @Test func growsFromItsCornerAndStaysInside() {
        let spot = PanelSpot()
        #expect(spot.frame(pill, in: area).maxX == spot.frame(card, in: area).maxX)
        #expect(spot.frame(pill, in: area).maxY == spot.frame(card, in: area).maxY)
        var low = PanelSpot()
        low.dy = 700
        let small = CGRect(x: 100, y: 0, width: 800, height: 500)
        for size in [pill, card] {
            #expect(area.contains(low.frame(size, in: area)))
            #expect(small.contains(low.frame(size, in: small)))
        }
        // Too tall for the screen: the row with the stop button stays in sight.
        let tall = low.frame(CGSize(width: 340, height: 600), in: small)
        #expect(tall.maxY == small.maxY - CGFloat(PanelSpot.margin))
    }

    @Test func tabIsFlushWithTheEdge() {
        var spot = PanelSpot()
        #expect(spot.tab(CGSize(width: 26, height: 88), in: area).maxX == area.maxX)
        spot.right = false
        #expect(spot.tab(CGSize(width: 26, height: 88), in: area).minX == area.minX)
    }

    @Test func tucksOnlyIntoOuterEdges() {
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900), next = CGRect(x: 1440, y: 0, width: 1920, height: 1080)
        let out = CGRect(x: 1300, y: 500, width: 240, height: 44), pointer = CGPoint(x: 1435, y: 520)
        #expect(PanelSpot.tuck(out, pointer: pointer, on: screen, others: []) == .right)
        #expect(PanelSpot.tuck(out, pointer: pointer, on: screen, others: [next]) == nil)
        #expect(PanelSpot.tuck(CGRect(x: -100, y: 500, width: 240, height: 44), pointer: CGPoint(x: 60, y: 520), on: screen, others: [next]) == .left)
        // Moved along the edge where it already sits.
        #expect(PanelSpot.tuck(CGRect(x: 1188, y: 400, width: 240, height: 44), pointer: CGPoint(x: 1410, y: 420), on: screen, others: []) == nil)
    }

    @Test func settingsOfBeforeKeepWorking() {
        let old = AppSettings.load(Data(#"{"detectCalls":false,"welcomed":true}"#.utf8))
        #expect(!old.detectCalls && old.callRules.isEmpty && old.hidesToTab && old.hidePanelFromSharing)
        var new = AppSettings()
        new.callRules = ["Google Meet": .always, "Zoom": .never]
        #expect(AppSettings.load(try? JSONEncoder().encode(new)).callRules == new.callRules)
    }
}
