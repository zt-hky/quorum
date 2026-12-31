import Foundation
import Testing
@testable import QuorumCore

/// Stands for the Keychain.
private final class Box: @unchecked Sendable {
    private let lock = NSLock()
    private var value: OAuthGrant?
    var grant: OAuthGrant? {
        get { lock.withLock { value } }
        set { lock.withLock { value = newValue } }
    }
}

@Suite struct NotionSignInTests {
    /// The browser: it opens the address and follows Notion back to the app.
    private let browser: @Sendable (URL) -> Void = { url in Task { _ = try? await URLSession(configuration: .ephemeral).data(from: url) } }

    private func signedIn() async throws -> (NotionStandIn, Box, OAuthSession) {
        let notion = try await NotionStandIn.start(), box = Box()
        box.grant = try await OAuth().signIn(to: notion.resource, name: "Quorum", clientID: nil, ports: [0], timeout: .seconds(10), open: browser)
        return (notion, box, OAuthSession { box.grant } save: { box.grant = $0 })
    }

    @Test func signsInRegistersOnceAndKeepsTheTokens() async throws {
        let (notion, box, session) = try await signedIn()
        defer { notion.stop() }
        #expect(box.grant?.workspace == "Acme" && box.grant?.access == "access-1" && box.grant?.clientID == "client-1")
        #expect(try await session.token() == "access-1")
        // A second sign-in uses the client registered before.
        _ = try await OAuth().signIn(to: notion.resource, name: "Quorum", clientID: "client-1", ports: [0], timeout: .seconds(10), open: browser)
        #expect(notion.registrations == 1)
    }

    @Test func refreshesOnceAndSavesTheRotatedToken() async throws {
        let (notion, box, session) = try await signedIn()
        defer { notion.stop() }
        box.grant?.expiry = .now
        async let a = session.token(), b = session.token()
        #expect(try await [a, b] == ["access-2", "access-2"])
        #expect(notion.refreshes == 1 && box.grant?.refresh == "refresh-2")
        try await session.disconnect()
        #expect(box.grant == nil && notion.revoked == ["refresh-2"])
    }

    @Test func disconnectingWithoutNotionForgetsAndSaysSo() async throws {
        let (notion, box, session) = try await signedIn()
        notion.stop()
        await #expect(throws: ServiceError.self) { try await session.disconnect() }
        #expect(box.grant == nil)
    }

    @Test func aDeadGrantAsksToSignInAgain() async throws {
        let (notion, box, session) = try await signedIn()
        defer { notion.stop() }
        box.grant?.refresh = "used-before"
        box.grant?.expiry = .now
        await #expect(throws: ServiceError.self) { try await session.token() }
        #expect(box.grant == nil)
    }

    @Test func aReplyWithAnotherStateIsIgnored() async throws {
        let notion = try await NotionStandIn.start()
        defer { notion.stop() }
        await #expect(throws: ServiceError.self) {
            _ = try await OAuth().signIn(to: notion.resource, name: "Quorum", clientID: "client-1", ports: [0], timeout: .seconds(1)) { url in
                let redirect = URLComponents(url: url, resolvingAgainstBaseURL: false)!.queryItems!.first { $0.name == "redirect_uri" }!.value!
                Task { _ = try? await URLSession.shared.data(from: URL(string: redirect + "?code=code-1&state=forged")!) }
            }
        }
    }

    @Test func createsUpdatesAndMakesAgainWhatWasDeleted() async throws {
        let (notion, _, session) = try await signedIn()
        defer { notion.stop() }
        let client = NotionMCP(endpoint: notion.resource) { try await session.token(rejected: $0) }
        let places = try await client.search("bi")
        #expect(places.map(\.title) == ["Biên bản", "Meetings"] && places.map(\.isDatabase) == [false, true])

        // The token ended early: the call is made again with a new one.
        notion.expire()
        let page = try await client.publish(title: "Họp", full: "full", short: "short", transcript: "talk", into: places[1], updating: nil)
        #expect(notion.refreshes == 1 && page.transcriptPage == nil && page.link == "https://notion.test/page-1")
        #expect(notion.pages["page-1"]?.parent == ["data_source_id": "0123456789abcdef0123456789abcdef"] && notion.pages["page-1"]?.title == "Tên=Họp")

        let again = try await client.publish(title: "Họp mới", full: "full 2", short: "short", transcript: "talk", into: places[1], updating: (page.id, nil))
        #expect(again.id == page.id && notion.pages.count == 1 && notion.pages["page-1"]?.content == "full 2" && notion.pages["page-1"]?.title == "Tên=Họp mới")

        let other = try await client.publish(title: "Họp", full: "full", short: "short", transcript: nil, into: places[0], updating: ("deleted", nil))
        #expect(other.id == "page-2" && notion.pages["page-2"]?.parent == ["page_id": "p1"] && notion.pages["page-2"]?.title == "title=Họp")
    }

    @Test func aTranscriptTooLargeForOnePageGetsItsOwn() async throws {
        let (notion, _, session) = try await signedIn()
        defer { notion.stop() }
        notion.limit = 10
        let client = NotionMCP(endpoint: notion.resource) { try await session.token(rejected: $0) }
        let place = NotionPlace(id: "p1", title: "p", isDatabase: false)
        let page = try await client.publish(title: "Họp", full: String(repeating: "x", count: 20), short: "short", transcript: "talk", into: place, updating: nil)
        #expect(page.transcriptPage == "page-2" && notion.pages["page-1"]?.content == "short" && notion.pages["page-2"]?.parent == ["page_id": "page-1"])
        notion.limit = 1000
        _ = try await client.publish(title: "Họp", full: "full", short: "new", transcript: "talk 2", into: place, updating: (page.id, page.transcriptPage))
        // The child is named again, so that replacing the content does not delete it.
        #expect(notion.pages["page-1"]?.content.hasPrefix("new\n<page url=\"https://www.notion.so/page2\">") == true && notion.pages["page-2"]?.content == "talk 2")
        #expect(notion.pages.count == 2)
    }
}
