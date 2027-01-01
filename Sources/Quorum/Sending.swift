import Foundation
import QuorumCore

/// What an app has to have to hand meetings to outputs. The Mac app and the iPhone app send with the same code.
@MainActor
protocol Sender: AnyObject, Sendable {
    var library: Library { get }
    var settings: AppSettings { get set }
    var deliveries: Deliveries { get set }
    /// What is on its way now.
    var sending: Set<String> { get set }
    var notionSessions: [String: OAuthSession] { get set }
    /// Sleeps until the next request is due.
    var retryTask: Task<Void, Never>? { get set }
    var alert: String? { get set }
    func meeting(_ id: String?) -> Meeting?
    func update(_ id: String, _ change: (inout Meeting) -> Void)
}

extension Sender {
    func record(_ change: (inout Deliveries) -> Void) {
        var new = deliveries
        change(&new)
        guard new != deliveries else { return }
        deliveries = new
        do { try library.save(new) } catch { alert = tr("The delivery log could not be saved: \(error.localizedDescription)") }
    }

    func isSending(_ id: String, to output: String) -> Bool { sending.contains("\(id) \(output)") }

    /// Tells the outputs that asked for it of a step before the minutes. Nothing waits for them; what fails is in their history.
    func announce(_ id: String, _ step: Output.Event) {
        guard let meeting = meeting(id) else { return }
        for output in settings.outputs where output.isDue(meeting, at: step) && !(settings.nothingLeaves && output.mayLeaveThisMac) {
            Task { try? await send(id, to: output.id, at: step) }
        }
    }

    /// Sends one meeting to one output; sending again updates what was made the last time. `step` is one before the minutes that
    /// the output is told of; without it everything goes that is there.
    func send(_ id: String, to outputID: String, at step: Output.Event? = nil, byItself retry: Bool = false) async throws {
        guard let meeting = meeting(id), let output = settings.outputs.first(where: { $0.id == outputID }) else { return }
        let work = step.map { "\(id) \(output.mark($0))" } ?? "\(id) \(outputID)"
        guard sending.insert(work).inserted else { return }
        defer {
            sending.remove(work)
            scheduleRetries()
        }
        do {
            let library = library
            var (transcript, minutes): (Transcript?, Minutes?) = step == .recorded ? (nil, nil)
                : try await offMain { (library.chosenTranscript(meeting), library.chosenMinutes(meeting)?.minutes) }
            if step == .transcribed { minutes = nil }
            let event: Output.Event = minutes != nil ? .written : transcript != nil ? .transcribed : .recorded
            guard event != .recorded || step == .recorded || step == nil && output.events.contains(.recorded) else {
                throw ServiceError(tr("This meeting has no transcript or minutes to send yet."))
            }
            // Asked by the user, a bare recording is that step too, and settles what still waits for it.
            let step = event == .recorded ? .recorded : step
            let (picked, chosen, words) = output.pick(meeting, minutes, transcript, at: step ?? .written)
            let isHere = output.kind == "command" || output.kind == "http" && !output.mayLeaveThisMac
            let handover = Handover(picked, chosen, words, event: event, audio: isHere ? audio(id) : nil)
            var sent = Meeting.Sent(destination: outputID, withoutMinutes: minutes == nil ? true : nil)
            let previous = meeting.sent.first { $0.destination == outputID }
            if output.kind == "http" {
                sent.link = try await deliver(handover, meeting: id, to: output, step: step, byItself: retry)
            } else {
                try await put(handover, into: output, previous: previous, sent: &sent)
            }
            update(id) {
                if let step { $0.told.insert(output.mark(step)) } else {
                    $0.sent.removeAll { $0.destination == outputID }
                    $0.sent.append(sent)
                }
            }
            record {
                $0.record(.init(output: outputID, meeting: id, step: step))
                $0.wait(nil, output: outputID, meeting: id, step: step)
            }
        } catch {
            record { $0.record(.init(output: outputID, meeting: id, error: error.localizedDescription, step: step)) }
            throw error
        }
    }

    /// Paths of the tracks that are still there.
    private func audio(_ id: String) -> [String: String] {
        Dictionary(uniqueKeysWithValues: ["mic", "system"].compactMap { track in library.sound(id, track).map { (track, $0.path) } })
    }

    private func put(_ handover: Handover, into output: Output, previous: Meeting.Sent?, sent: inout Meeting.Sent) async throws {
        let meeting = handover.meeting
        // Requests are checked and written down where they are made. This goes through other programs.
        if output.kind != "notion", output.mayLeaveThisMac {
            let bytes = output.kind == "command" ? try handover.payload().count : handover.markdown.utf8.count
            try Gate.shared.leave(for: output.name, handover.content, bytes: bytes, meeting: meeting.id)
        }
        switch output.kind {
        case "notion": try await putInNotion(handover, output, previous: previous, sent: &sent)
        #if os(macOS)
            case "notes":
                (sent.externalID, sent.revision) = try await AppleNotes.save(
                    NotesHTML.document(meeting, minutes: handover.minutes, transcript: handover.transcript),
                    folder: output.config["folder"].flatMap { $0.isEmpty ? nil : $0 } ?? "Quorum", note: previous?.externalID, revision: previous?.revision)
        #endif
        case "reminders":
            let owner = output.config["mine"] == "true" ? meeting.name(of: Speaker.me) : nil
            sent.items = try await AppleReminders.save(ReminderItem.from(meeting, handover.minutes, onlyFor: owner),
                                                       list: output.config["list"].flatMap { $0.isEmpty ? nil : $0 } ?? "Quorum",
                                                       previous: previous?.items ?? [])
        case "folder":
            #if os(macOS)
                let path = output.config["folder"] ?? ""
                guard !path.isEmpty else { throw ServiceError(tr("No folder chosen yet. Choose one in Settings → Share.")) }
                let folder = URL(filePath: path)
            #else
                let folder = try openFolder(output)
                defer { folder.stopAccessingSecurityScopedResource() }
            #endif
            let file = MarkdownFolder.file(for: meeting, in: folder, previous: previous)
            let front = output.config["frontMatter"] == "true" ? Markdown.frontMatter(meeting, transcript: handover.transcript) : ""
            let text = Data((front + handover.markdown).utf8)
            #if os(macOS)
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try text.write(to: file, options: .atomic)
            #else
                try await offMain { try writeForOthers(text, to: file) }
            #endif
            (sent.externalID, sent.link) = (file.path, file.absoluteString)
        #if os(macOS)
            case "command":
                let audio = handover.audio ?? [:]
                try await ShellCommand.run(output.config["command"] ?? "", json: handover.payload(), markdown: handover.markdown, title: meeting.title,
                                           more: ["QUORUM_EVENT": handover.event.rawValue, "QUORUM_MEETING": meeting.id,
                                                  "QUORUM_AUDIO_MIC": audio["mic"] ?? "", "QUORUM_AUDIO_SYSTEM": audio["system"] ?? ""])
            case "hub":
                try library.queueForHub(meeting, content: handover.markdown, machine: ProcessInfo.processInfo.hostName.components(separatedBy: ".")[0])
        #endif
        default:
            throw ServiceError(tr("This output needs a newer version of Quorum."))
        }
    }

    #if os(iOS)
        /// The folder picked in Files, opened for writing; the caller closes it.
        private func openFolder(_ output: Output) throws -> URL {
            guard let bookmark = output.config["bookmark"].flatMap({ Data(base64Encoded: $0) }) else {
                throw ServiceError(tr("No folder chosen yet. Choose one for this output."))
            }
            var isStale = false
            guard let folder = try? URL(resolvingBookmarkData: bookmark, bookmarkDataIsStale: &isStale), folder.startAccessingSecurityScopedResource() else {
                throw ServiceError(tr("The folder can no longer be opened. Choose it again."))
            }
            if isStale, let fresh = try? folder.bookmarkData(), let i = settings.outputs.firstIndex(where: { $0.id == output.id }) {
                settings.outputs[i].config["bookmark"] = fresh.base64EncodedString()
            }
            return folder
        }
    #endif

    // MARK: Notion

    func notionSession(_ output: Output) -> OAuthSession {
        if let session = notionSessions[output.id] { return session }
        let account = output.account("oauth")
        let session = OAuthSession {
            try? JSONDecoder().decode(OAuthGrant.self, from: Data(Keychain.get(account).utf8))
        } save: { grant in
            try Keychain.set(grant.map { String(decoding: try JSONEncoder().encode($0), as: UTF8.self) } ?? "", for: account)
        }
        notionSessions[output.id] = session
        return session
    }

    func notion(_ output: Output, meeting: String? = nil) -> NotionMCP {
        let session = notionSession(output)
        return NotionMCP(http: HTTP(meeting: meeting)) { try await session.token(rejected: $0) }
    }

    /// Signs in for this output; `open` shows the page of Notion. Returns the name of the workspace.
    func signInToNotion(_ output: Output, open: @escaping @Sendable (URL) -> Void) async throws -> String? {
        // One registration serves every Notion output of this install.
        let client = Keychain.get("notion.client")
        let grant = try await OAuth().signIn(to: NotionMCP.server, name: "Quorum", clientID: client.isEmpty ? nil : client, open: open)
        try Keychain.set(grant.clientID, for: "notion.client")
        try Keychain.set(String(decoding: JSONEncoder().encode(grant), as: UTF8.self), for: output.account("oauth"))
        return grant.workspace
    }

    private func putInNotion(_ handover: Handover, _ output: Output, previous: Meeting.Sent?, sent: inout Meeting.Sent) async throws {
        let meeting = handover.meeting
        func markdown(_ transcript: Transcript?) -> String { Markdown.document(meeting, minutes: handover.minutes, transcript: transcript, flavor: .notion) }
        if output.config["auth"] == "oauth" {
            #if os(macOS)
                let missing = tr("Choose a Notion page or database in Settings → Share.")
            #else
                let missing = tr("Choose a Notion page or database for this output.")
            #endif
            guard let place = output.config["place"], !place.isEmpty else { throw ServiceError(missing) }
            let transcript = handover.transcript.map { Markdown.notionTranscript(meeting, $0) }
            let page = try await notion(output, meeting: meeting.id).publish(
                title: meeting.title, full: markdown(handover.transcript), short: markdown(nil), transcript: transcript,
                into: NotionPlace(id: place, title: output.config["placeName"] ?? "", isDatabase: output.config["database"] == "true"),
                updating: previous?.externalID.map { ($0, previous?.items?.first) })
            (sent.externalID, sent.link, sent.items) = (page.id, page.link, page.transcriptPage.map { [$0] })
        } else {
            let token = Keychain.get(output.account("token"))
            #if os(macOS)
                let missing = tr("Sign in with Notion, or paste a token, in Settings → Share.")
            #else
                let missing = tr("Sign in with Notion, or paste a token, for this output.")
            #endif
            guard !token.isEmpty else { throw ServiceError(missing) }
            let client = NotionClient(http: HTTP(meeting: meeting.id)), (parent, _) = try await client.resolve(output.config["parent"] ?? "", token: token)
            let page = try await client.publish(title: meeting.title, markdown: markdown(handover.transcript), in: parent, updating: previous?.externalID, token: token,
                                                content: handover.content)
            (sent.externalID, sent.link) = (page.id, page.link)
        }
    }

    // MARK: Custom requests

    /// The secrets of a custom request, refused when they were saved for another host than the one they would now go to.
    func secrets(_ output: Output) throws -> [String: String] {
        guard let request = output.request else { return [:] }
        let names = request.secretNames
        if names.contains(where: { name in output.config["host.\(name)"].map { $0 != request.host } == true && Keychain.has(output.account(name)) }) {
            throw ServiceError(tr("The address now points to \(request.host). Enter the secrets of this output again."))
        }
        return Dictionary(names.map { ($0, Keychain.get(output.account($0))) }) { a, _ in a }
    }

    /// Sends the made-up meeting through a custom request, as it would go at `step`.
    func test(_ output: Output, as step: Output.Event) async throws -> HTTPDelivery.Result {
        let secrets = try secrets(output)
        return await HTTPDelivery().send(try output.samples(secrets: secrets, at: step), id: UUID().uuidString.lowercased(),
                                         signing: output.request?.sign == true ? secrets["signing"] ?? "" : nil, secrets: Array(secrets.values), content: .lookup)
    }

    /// Takes the output away, with what was kept for it.
    func remove(_ output: Output) {
        for name in (output.request?.secretNames ?? []) + (output.kind == "notion" ? ["token"] : []) { try? Keychain.set("", for: output.account(name)) }
        // Takes the access back at Notion too, and forgets it either way.
        if output.kind == "notion" {
            let session = notionSession(output)
            Task {
                do { try await session.disconnect() } catch { alert = error.localizedDescription }
            }
        }
        record { $0.queue.removeAll { $0.output == output.id } }
        settings.outputs.removeAll { $0.id == output.id }
    }

    /// Renders and sends; a request that did not get through is kept to be tried again.
    private func deliver(_ handover: Handover, meeting: String, to output: Output, step: Output.Event?, byItself: Bool) async throws -> String? {
        guard let request = output.request else { throw ServiceError(tr("This output needs a newer version of Quorum.")) }
        let secrets = try secrets(output)
        var requests = try request.requests(handover, config: output.config, secrets: secrets)
        let withAudio = handover.event == .recorded && request.attachesAudio
        if withAudio, !requests.isEmpty {
            let library = library
            requests[0].file = try await offMain { .init(name: "\(meeting).m4a", type: "audio/mp4", data: try Mixdown.m4a(["mic", "system"].compactMap { library.sound(meeting, $0) })) }
        }
        // What did not arrive last time goes on from there, under the same ID.
        var pending = deliveries.pending(output.id, meeting, step: step)
            ?? .init(id: UUID().uuidString.lowercased(), output: output.id, meeting: meeting, step: step)
        pending.attempts = byItself ? pending.attempts + 1 : 1
        pending.prepare(for: requests)
        let result = await HTTPDelivery(http: HTTP(meeting: meeting)).send(requests, from: pending.done < requests.count ? pending.done : 0, id: pending.id, signing: request.sign ? secrets["signing"] ?? "" : nil,
                                               secrets: Array(secrets.values), content: withAudio ? .audio : handover.content)
        guard let error = result.error else { return result.link }
        pending.done = result.done
        pending.due = result.retryable ? Deliveries.delay(afterAttempt: pending.attempts, retryAfter: result.retryAfter).map { .now.addingTimeInterval($0) } : nil
        record { $0.wait(pending, output: output.id, meeting: meeting, step: step) }
        throw ServiceError(error)
    }

    /// Sleeps until the next request is due.
    func scheduleRetries() {
        retryTask?.cancel()
        guard let due = deliveries.queue.compactMap(\.due).min() else { return }
        retryTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(due.timeIntervalSinceNow, 1)))
            if !Task.isCancelled { self?.retryDue() }
        }
    }

    private func retryDue() {
        for var pending in deliveries.queue where pending.due.map({ $0 <= .now }) == true {
            pending.due = nil
            let output = settings.outputs.first { $0.id == pending.output }
            record { $0.wait(output == nil ? nil : pending, output: pending.output, meeting: pending.meeting, step: pending.step) }
            // A task of its own: sending schedules anew and would cancel the one that sleeps.
            if output?.isOn == true { Task { try? await send(pending.meeting, to: pending.output, at: pending.step, byItself: true) } }
        }
        scheduleRetries()
    }
}

#if os(iOS)
    /// Into a folder of another app or of a cloud drive, which is told so that it neither reads half a file nor misses the new one.
    private func writeForOthers(_ data: Data, to file: URL) throws {
        var refused: NSError?, failed: Error?
        NSFileCoordinator().coordinate(writingItemAt: file, options: .forReplacing, error: &refused) { url in
            do { try data.write(to: url, options: .atomic) } catch { failed = error }
        }
        if let error = refused ?? failed { throw error }
    }
#endif
