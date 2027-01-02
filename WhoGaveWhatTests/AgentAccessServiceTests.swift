import AuthenticationServices
import CryptoKit
import Foundation
import Testing
@testable import WhoGaveWhat

// MARK: - Fakes

/// Answers like the real server (`journal-worker/`), for one account.
@MainActor
private final class FakeJournalServer {
    struct Refusal {
        var status: Int
        var code: String
    }

    private struct SyncBody: Decodable {
        let cursor: Int
        let changes: [SealedChange]
        let selfPersonId: String?
    }

    struct Agent: Equatable {
        let id: String
        let name: String
        var usedAt: Int64?
    }

    static let token = "session-token"
    /// What the passkeys of these tests give, and what the phone makes from it.
    static let secret = SymmetricKey(data: Data(repeating: 1, count: 32))
    static let cipher = JournalCipher(passkeySecret: secret)

    private(set) var records: [String: (change: JournalChange, revision: Int)] = [:]
    private(set) var selfPersonID: String?
    private(set) var areAgentsEnabled = true
    /// Method and path of every request, in order.
    private(set) var requests: [String] = []
    /// The changes each sync brought.
    private(set) var syncedChanges: [[JournalChange]] = []
    private(set) var passkeyAnswer: [String: Any]?
    var agents: [Agent] = []
    /// Runs while the list of agents is on its way.
    var whileListing: (@MainActor () async -> Void)?
    /// Runs while the answer about a new agent is on its way.
    var whileAdding: (@MainActor () async -> Void)?
    /// Refuses requests to a path.
    var refusals: [String: Refusal] = [:]
    var isOffline = false
    /// Runs while a sync request is on its way.
    var whileSyncing: (@MainActor () async -> Void)?

    var syncCount: Int { syncedChanges.count }
    var liveRecords: [String: JournalRecord] { records.compactMapValues(\.change.record) }

    /// An agent's edit.
    func agentChanges(_ changes: JournalChange..., selfPersonID: String? = nil) {
        store(changes, cursor: .max)
        if let selfPersonID { self.selfPersonID = selfPersonID }
    }

    func handle(_ request: URLRequest) async throws -> (Data, URLResponse) {
        let url = try #require(request.url)
        let path = String(url.path().dropFirst())
        requests.append("\(request.httpMethod ?? "") \(path)")
        if isOffline { throw URLError(.notConnectedToInternet) }
        #expect(url.host() == "whogavewhat.zigdanis.workers.dev")
        var refusal = refusals[path]
        if path.hasPrefix("api/"), request.value(forHTTPHeaderField: "Authorization") != "Bearer \(Self.token)" {
            refusal = Refusal(status: 401, code: "unauthorized")
        }
        if let refusal { return answer(#"{"error":"\#(refusal.code)"}"#, status: refusal.status, url: url) }

        let body = request.httpBody ?? Data()
        switch path {
        case "auth/options":
            let isNew = String(decoding: body, as: UTF8.self).contains("register")
            return answer(#"{"challenge":"AQID"\#(isNew ? #","user":{"id":"BAUG","name":"Journal"}"# : "")}"#, url: url)
        case "auth/verify":
            passkeyAnswer = try JSONSerialization.jsonObject(with: body) as? [String: Any]
            return answer(#"{"token":"\#(Self.token)"}"#, url: url)
        case "api/agents":
            switch request.httpMethod {
            case "GET":
                let list = agents.map {
                    #"{"id":"\#($0.id)","name":"\#($0.name)","createdAt":1,"usedAt":\#($0.usedAt.map(String.init) ?? "null")}"#
                }
                await whileListing?()
                return answer("[\(list.joined(separator: ","))]", url: url)
            case "POST":
                let key = try #require(try JSONSerialization.jsonObject(with: body) as? [String: String])
                #expect(key["hash"]?.count == 64 && key["sealedKey"]?.count == 80)
                let agent = Agent(id: "agent-\(agents.count)", name: key["name"] ?? "")
                agents.append(agent)
                await whileAdding?()
                return answer(#"{"id":"\#(agent.id)"}"#, url: url)
            case "DELETE":
                agents.removeAll { url.query() == "id=\($0.id)" }
            default:
                areAgentsEnabled = String(decoding: body, as: UTF8.self).contains("true")
            }
            return answer("", status: 204, url: url)
        case "api/account":
            records = [:]
            return answer("", status: 204, url: url)
        case "api/sync":
            let sync = try JSONDecoder().decode(SyncBody.self, from: body)
            #expect(sync.changes.count <= JournalSync.maximumChanges)
            let changes = try sync.changes.map(Self.cipher.open)
            syncedChanges.append(changes)
            store(changes, cursor: sync.cursor)
            if String(decoding: body, as: UTF8.self).contains("selfPersonId") { selfPersonID = sync.selfPersonId }
            let response = try syncAnswer(after: sync.cursor)
            await whileSyncing?()
            return answer(response, url: url)
        default:
            return answer(#"{"error":"not_found"}"#, status: 404, url: url)
        }
    }

    private func store(_ changes: [JournalChange], cursor: Int) {
        let revision = (records.values.map(\.revision).max() ?? 0) + 1
        for change in changes {
            if let known = records[change.id], known.revision > cursor, change.modifiedAt <= known.change.modifiedAt { continue }
            records[change.id] = (change, revision)
        }
    }

    private func syncAnswer(after cursor: Int) throws -> String {
        let changes = try records.values.filter { $0.revision > cursor }.map { try Self.cipher.seal($0.change) }
        let latest = records.values.map(\.revision).max() ?? 0
        let json = String(decoding: try JSONEncoder().encode(changes), as: UTF8.self)
        return #"{"cursor":\#(latest),"changes":\#(json),"selfPersonId":\#(selfPersonID.map { "\"\($0)\"" } ?? "null")}"#
    }

    private func answer(_ body: String, status: Int = 200, url: URL) -> (Data, URLResponse) {
        (Data(body.utf8), HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!)
    }
}

/// A journal in memory that tells the service about its changes, as the app does.
@MainActor
private final class FakeJournal: SyncedJournal {
    var snapshot: JournalSnapshot? {
        didSet { service?.journalChanged() }
    }
    weak var service: AgentAccessService?
    var applyFailure: Error?
    var copyFailure: Error?
    /// Runs while the copy is written.
    var whileCopying: (() -> Void)?
    /// The journals that were set aside before deletions.
    private(set) var copies: [JournalSnapshot] = []

    init(_ snapshot: JournalSnapshot? = JournalSamples.journal) { self.snapshot = snapshot }

    func snapshotForSync() -> JournalSnapshot? { snapshot }

    func apply(_ edits: JournalEdits) throws {
        if let applyFailure { throw applyFailure }
        guard var changed = snapshot else { return }
        for change in edits.changes { changed.records[change.id] = change.record }
        if let selfPersonID = edits.selfPersonID { changed.selfPersonID = selfPersonID }
        snapshot = changed
    }

    func setAsideCopy() async throws {
        if let copyFailure { throw copyFailure }
        if let snapshot { copies.append(snapshot) }
        await Task.yield()
        whileCopying?()
    }
}

// MARK: - Service

@MainActor
struct AgentAccessServiceTests {
    private typealias Samples = JournalSamples

    /// The tests sync themselves, so a sync after a pause must not run beside them.
    private nonisolated static let neverFires = Duration.seconds(3_600)
    private static let passkey = PasskeyCredential(
        id: Data([0xFB, 0xFF]), response: ["clientDataJSON": Data([1, 2])], secret: FakeJournalServer.secret)

    private let server = FakeJournalServer()
    private let journal = FakeJournal()
    private let storage = MemoryAgentAccessStorage()
    private let analytics = RecordingAnalyticsGateway()
    private let clock = Clock()

    private final class Clock {
        var now = Date(milliseconds: 1_000)
        var deadPasskeys: [Data] = []
    }

    private func makeService(debounce: Duration = neverFires) -> AgentAccessService {
        let service = AgentAccessService(
            storage: storage, server: JournalServer(transport: server.handle), analytics: analytics, debounce: debounce,
            now: { [clock] in clock.now }, reportUnknownPasskey: { [clock] in clock.deadPasskeys.append($0) })
        journal.service = service
        service.start(journal: journal)
        return service
    }

    private func makeSignedInService(debounce: Duration = neverFires) async -> AgentAccessService {
        let service = makeService(debounce: debounce)
        await service.signIn(.register) { _ in Self.passkey }
        #expect(service.status == .on)
        return service
    }

    // MARK: - Turning on and off

    @Test func nothingIsSentBeforeTheFirstSignIn() async {
        let service = makeService(debounce: .zero)
        journal.snapshot?.records["tea"] = Samples.gift("Tea")
        await service.syncNow()
        service.flushPendingChanges()
        try? await Task.sleep(for: .milliseconds(50))
        #expect(server.requests.isEmpty)
        #expect(service.status == .signedOut)
    }

    @Test func aNewPasskeyTurnsAccessOnAndSendsTheJournal() async throws {
        let service = makeService()
        var options: PasskeyOptions?
        await service.signIn(.register) { asked in
            options = asked
            return Self.passkey
        }
        #expect(options == PasskeyOptions(challenge: "AQID", user: .init(id: "BAUG", name: "Journal")))
        #expect(server.requests == ["POST auth/options", "POST auth/verify", "POST api/sync"])
        #expect(server.liveRecords == Samples.journal.records)
        #expect(server.selfPersonID == "anna")
        #expect(service.status == .on && service.lastSyncedAt == clock.now && service.problem == nil)
        #expect(storage.status == .on)
        let key = FakeJournalServer.cipher.keyData
        #expect(storage.session == AgentSession(token: FakeJournalServer.token, passkeyID: Self.passkey.id, key: key))
        #expect(analytics.events == [.agentAccessToggled(isOn: true)])

        // The browser's JSON: base64url and both IDs.
        let answer = try #require(server.passkeyAnswer)
        #expect(answer["ceremony"] as? String == "register")
        #expect(answer["keyHash"] as? String == FakeJournalServer.cipher.keyHash)
        let credential = try #require(answer["response"] as? [String: Any])
        #expect(credential["id"] as? String == "-_8" && credential["rawId"] as? String == "-_8")
        #expect(credential["type"] as? String == "public-key")
        #expect(credential["clientExtensionResults"] as? [String: String] == [:])
        #expect(credential["response"] as? [String: String] == ["clientDataJSON": "AQI"])
    }

    @Test func anExistingPasskeyLetsAgentsInAgain() async {
        server.agentChanges(Samples.change("vera", Samples.person("Vera"), at: 5))
        let service = makeService()
        await service.signIn(.login) { _ in Self.passkey }
        #expect(server.requests == ["POST auth/options", "POST auth/verify", "PUT api/agents", "POST api/sync"])
        #expect(journal.snapshot?.records["vera"] == Samples.person("Vera"))
        #expect(server.liveRecords.count == 4)
        #expect(service.status == .on)
    }

    @Test func aPasskeyThatGivesItsSecretLateIsAskedOnceMore() async {
        let service = makeService()
        var asked: [Data?] = []
        await service.signIn(.register) { options in
            let isNew = options.user != nil
            asked.append(options.passkeyID)
            return PasskeyCredential(id: Self.passkey.id, response: [:], secret: isNew ? nil : FakeJournalServer.secret)
        }
        // An older passkey would open another account.
        #expect(asked == [nil, Self.passkey.id])
        #expect(service.status == .on && storage.session?.key == FakeJournalServer.cipher.keyData)
        #expect(server.liveRecords == Samples.journal.records)
    }

    /// The account is there, so another new passkey would only make a second one.
    @Test func stoppingBeforeTheSecretLeavesAnAccountToSignInTo() async {
        let service = makeService()
        await service.signIn(.register) { options in
            guard options.user != nil else { throw ASAuthorizationError(.canceled) }
            return PasskeyCredential(id: Self.passkey.id, response: [:], secret: nil)
        }
        #expect(service.status == .expired && storage.status == .expired && service.problem == nil)
        #expect(server.syncCount == 0)
        await service.signIn(.login) { _ in Self.passkey }
        #expect(service.status == .on && server.liveRecords == Samples.journal.records)
    }

    @Test func withoutAKeyNothingLeavesThePhone() async {
        let service = makeService()
        await service.signIn(.register) { _ in throw PasskeyWithoutSecret(newPasskeyID: Data([3])) }
        await service.signIn(.login) { _ in PasskeyCredential(id: Self.passkey.id, response: [:], secret: nil) }
        #expect(service.status == .signedOut && service.problem == .passkeyWithoutKey)
        #expect(server.requests == ["POST auth/options", "POST auth/options"])
        #expect(analytics.failures.isEmpty)

        server.refusals["auth/verify"] = .init(status: 403, code: "wrong_key")
        await service.signIn(.login) { _ in Self.passkey }
        #expect(service.problem == .passkeyWithoutKey && clock.deadPasskeys == [Data([3])])
    }

    @Test func closingTheSystemSheetIsNotAProblem() async {
        let service = makeService()
        await service.signIn(.register) { _ in throw ASAuthorizationError(.canceled) }
        #expect(service.status == .signedOut && service.problem == nil && !service.isBusy)
        #expect(analytics.failures.isEmpty && analytics.events.isEmpty)
        #expect(server.requests == ["POST auth/options"])
    }

    @Test func aPasskeyTheServerDoesNotKnowIsReportedToTheSystem() async {
        server.refusals["auth/verify"] = .init(status: 403, code: "unknown_passkey")
        let service = makeService()
        await service.signIn(.login) { _ in Self.passkey }
        #expect(service.status == .signedOut && service.problem == .unknownPasskey)
        #expect(clock.deadPasskeys == [Self.passkey.id])
        #expect(analytics.failures.isEmpty)
    }

    @Test func aFullServerSaysSoAndDropsTheNewPasskey() async {
        server.refusals["auth/verify"] = .init(status: 403, code: "accounts_full")
        let service = makeService()
        await service.signIn(.register) { _ in Self.passkey }
        #expect(service.status == .signedOut && service.problem == .noPlaces)
        #expect(clock.deadPasskeys == [Self.passkey.id])
        #expect(storage.session == nil)
    }

    @Test func offKeepsAgentsOutAndOnGoesOnFromThere() async {
        let service = await makeSignedInService()
        await service.setEnabled(false)
        #expect(!server.areAgentsEnabled)
        #expect(service.status == .off && storage.status == .off && storage.session != nil)

        clock.now = Date(milliseconds: 2_000)
        journal.snapshot?.records["tea"] = Samples.gift("Tea")
        await service.syncNow()
        #expect(server.syncCount == 1)

        clock.now = Date(milliseconds: 3_000)
        await service.setEnabled(true)
        #expect(server.areAgentsEnabled)
        // Only the change, with the time it was made.
        #expect(server.syncedChanges.last == [Samples.change("tea", Samples.gift("Tea"), at: 2_000)])
        #expect(analytics.events == [true, false, true].map { .agentAccessToggled(isOn: $0) })
    }

    @Test func aSwitchThatDoesNotReachTheServerGoesBack() async {
        let service = await makeSignedInService()
        server.isOffline = true
        await service.setEnabled(false)
        #expect(service.status == .on && storage.status == .on)
        #expect(server.areAgentsEnabled)
        #expect(analytics.events.count == 1)
        server.isOffline = false

        // The reason stays on the screen although syncing works.
        server.refusals["api/agents"] = .init(status: 500, code: "server_error")
        let count = server.syncCount
        await service.setEnabled(false)
        #expect(service.status == .on && service.problem == .tryLater && server.syncCount == count)
        #expect(!service.isSyncProblem)

        server.refusals = [:]
        await service.setEnabled(false)
        #expect(service.status == .off && service.problem == nil)
    }

    @Test func deletingTheServersCopySignsOutAndKeepsTheJournal() async {
        let service = await makeSignedInService()
        server.isOffline = true
        await service.deleteServerData()
        #expect(service.status == .on && service.problem == .offline && !server.records.isEmpty)

        server.isOffline = false
        await service.deleteServerData()
        #expect(server.records.isEmpty)
        #expect(journal.snapshot == Samples.journal)
        #expect(service.status == .signedOut && service.lastSyncedAt == nil)
        #expect(storage.status == .signedOut && storage.session == nil && storage.loadSync() == JournalSync())
        #expect(clock.deadPasskeys == [Self.passkey.id])
        #expect(analytics.events.last == .agentAccessToggled(isOn: false))

        // A new sign-in starts from the beginning.
        await service.signIn(.register) { _ in Self.passkey }
        #expect(server.liveRecords == Samples.journal.records)
    }

    @Test func anAccountThatIsAlreadyGoneCountsAsDeleted() async {
        let service = await makeSignedInService()
        server.refusals["api/account"] = .init(status: 401, code: "unauthorized")
        await service.deleteServerData()
        #expect(service.status == .signedOut)
    }

    // MARK: - Agents

    @Test func aKeyLetsAnAgentInUntilItIsDisconnected() async throws {
        let service = await makeSignedInService()
        #expect(service.agents == nil)
        let created = try #require(await service.createAgentKey(named: "T3 Code"))
        await service.loadAgents()
        #expect(created.key.text.wholeMatch(of: /whogavewhat_[A-Za-z0-9_-]{43}/) != nil)
        #expect(service.agents?.map(\.name) == ["T3 Code"] && service.agents?.first?.lastUsed == nil)
        #expect(await service.createAgentKey(named: "Claude")?.key != created.key)

        server.agents[0].usedAt = 5_000
        await service.loadAgents()
        let agent = try #require(service.agents?.first { $0.id == created.agentID })
        #expect(agent.lastUsed == Date(milliseconds: 5_000))
        await service.disconnect(agent)
        #expect(server.agents.map(\.name) == ["Claude"] && service.agents?.map(\.name) == ["Claude"])

        server.refusals["api/agents"] = .init(status: 403, code: "too_many_agents")
        #expect(await service.createAgentKey(named: "One more") == nil)
        #expect(service.problem == .tooManyAgents && analytics.failures.isEmpty)
    }

    @Test func anEndedSessionForgetsTheAgents() async {
        let service = await makeSignedInService()
        _ = await service.createAgentKey(named: "T3 Code")
        server.refusals["api/agents"] = .init(status: 401, code: "unauthorized")
        await service.loadAgents()
        #expect(service.status == .expired && service.agents == nil)
    }

    @Test func aKeyOfAnEndedSessionIsDropped() async {
        let service = await makeSignedInService()
        server.whileAdding = { [server] in
            server.refusals["api/agents"] = .init(status: 401, code: "unauthorized")
            await service.loadAgents()
        }
        #expect(await service.createAgentKey(named: "T3 Code") == nil)
        #expect(service.status == .expired && server.agents.count == 1)
    }

    @Test func anAgentsNameFitsTheServersLimit() {
        #expect(ConnectedAgent.name(typed: "  T3 Code\n") == "T3 Code")
        #expect(ConnectedAgent.name(typed: String(repeating: "a", count: 100)).count == 80)
        // 11 UTF-16 units each.
        #expect(ConnectedAgent.name(typed: String(repeating: "👨‍👩‍👧‍👦", count: 8)) == String(repeating: "👨‍👩‍👧‍👦", count: 7))
        #expect(!ConnectedAgent.name(typed: "  ").isEmpty)
    }

    @Test func aLateListIsNotTakenForTheLatest() async throws {
        let service = await makeSignedInService()
        _ = await service.createAgentKey(named: "T3 Code")
        await service.loadAgents()
        let agent = try #require(service.agents?.first)
        server.whileListing = { [server] in
            server.whileListing = nil
            await service.disconnect(agent)
        }
        await service.loadAgents()
        #expect(service.agents?.isEmpty == true)

        // Neither for a journal that is gone.
        server.whileListing = { await service.deleteServerData() }
        await service.loadAgents()
        #expect(service.status == .signedOut && service.agents == nil)
    }

    @Test func agentsAreShownWhileAccessIsOffAndWithoutAConnection() async throws {
        let service = await makeSignedInService()
        _ = await service.createAgentKey(named: "T3 Code")
        await service.setEnabled(false)
        await service.loadAgents()
        let agent = try #require(service.agents?.first)
        server.isOffline = true
        await service.loadAgents()
        #expect(service.agents == [agent] && service.problem == nil)
        server.isOffline = false
        await service.disconnect(agent)
        #expect(server.agents.isEmpty && service.status == .off)
    }

    @Test func accessTurnedOffOnAnotherDeviceIsOffHereToo() async {
        let service = await makeSignedInService()
        server.refusals["api/agents"] = .init(status: 403, code: "agents_off")
        #expect(await service.createAgentKey(named: "T3 Code") == nil)
        #expect(service.status == .off && storage.status == .off && analytics.failures.isEmpty)
    }

    // MARK: - The shown key

    @Test func aConfirmedKeyIsShownWithTheCleanedNameAndTheListIsLoaded() async throws {
        let service = await makeSignedInService()
        let shown = ShownAgentKey(access: service)
        // The owner confirms before the key reaches the server.
        await shown.create(typedName: "  T3 Code\n") { [server] in
            !server.requests.contains("POST api/agents")
        }
        let value = try #require(shown.value)
        #expect(value.agentName == "T3 Code" && value.key.text.hasPrefix("whogavewhat_"))
        #expect(service.agents?.map(\.name) == ["T3 Code"])
    }

    @Test func aRefusedConfirmationSendsNothingAndShowsNothing() async {
        let service = await makeSignedInService()
        let shown = ShownAgentKey(access: service)
        await shown.create(typedName: "T3 Code") { false }
        #expect(shown.value == nil && server.agents.isEmpty && service.agents == nil)
    }

    @Test func aFailedCreationShowsNothing() async {
        let service = await makeSignedInService()
        let shown = ShownAgentKey(access: service)
        server.refusals["api/agents"] = .init(status: 403, code: "too_many_agents")
        await shown.create(typedName: "T3 Code") { true }
        #expect(shown.value == nil && !server.requests.contains("GET api/agents"))
    }

    @Test func theKeyStaysUntilItsOwnAgentIsReallyDisconnected() async throws {
        let service = await makeSignedInService()
        let shown = ShownAgentKey(access: service)
        _ = await service.createAgentKey(named: "Claude")
        await shown.create(typedName: "T3 Code") { true }
        let agents = try #require(service.agents)
        await shown.disconnect(agents[0])
        #expect(shown.value != nil)

        server.isOffline = true
        await shown.disconnect(agents[1])
        #expect(service.problem == .offline && shown.value != nil)

        server.isOffline = false
        await shown.disconnect(agents[1])
        #expect(shown.value == nil && server.agents.isEmpty)
    }

    @Test func theKeyOutlivesTurningAccessOffButNotTheSession() async {
        let service = await makeSignedInService()
        let shown = ShownAgentKey(access: service)
        await shown.create(typedName: "T3 Code") { true }
        await service.setEnabled(false)
        shown.sessionChanged()
        #expect(shown.value != nil)

        server.refusals["api/agents"] = .init(status: 401, code: "unauthorized")
        await service.loadAgents()
        shown.sessionChanged()
        #expect(service.status == .expired && shown.value == nil)
    }

    // MARK: - Syncing

    @Test func aLargeJournalTakesSeveralRequests() async {
        var large = JournalSnapshot()
        for index in 0..<180 { large.records["person-\(index)"] = Samples.person("Person \(index)") }
        journal.snapshot = large
        let service = await makeSignedInService()
        #expect(server.syncedChanges.map(\.count) == [75, 75, 30])
        #expect(server.liveRecords == large.records)
        #expect(service.problem == nil)
    }

    @Test func aChangeIsSentAfterAPauseAndAgentsChangesAreNotSentBack() async throws {
        let service = await makeSignedInService(debounce: .milliseconds(10))
        server.agentChanges(Samples.change("vera", Samples.person("Vera"), at: 900))
        journal.snapshot?.records["tea"] = Samples.gift("Tea")
        for _ in 0..<200 where server.syncCount < 2 || service.isSyncing { try await Task.sleep(for: .milliseconds(10)) }
        #expect(server.liveRecords["tea"] == Samples.gift("Tea"))
        #expect(journal.snapshot?.records["vera"] == Samples.person("Vera"))
        try await Task.sleep(for: .milliseconds(100))
        #expect(server.syncCount == 2)
    }

    @Test func anEditMadeDuringARequestGoesInTheNextOne() async {
        let service = await makeSignedInService()
        server.agentChanges(Samples.change("book", Samples.gift("Agent's"), at: 1_500))
        clock.now = Date(milliseconds: 2_000)
        server.whileSyncing = { [server, journal] in
            server.whileSyncing = nil
            journal.snapshot?.records["book"] = Samples.gift("Typed just now")
        }
        await service.syncNow()
        #expect(journal.snapshot?.records["book"] == Samples.gift("Typed just now"))
        #expect(server.liveRecords["book"] == Samples.gift("Typed just now"))
        #expect(service.problem == nil)
    }

    @Test func anAnswerThatComesAfterAccessWasTurnedOffIsDropped() async {
        let service = await makeSignedInService()
        server.agentChanges(Samples.change("vera", Samples.person("Vera"), at: 900))
        server.whileSyncing = { await service.setEnabled(false) }
        await service.syncNow()
        #expect(journal.snapshot == Samples.journal)
        server.whileSyncing = nil
        await service.setEnabled(true)
        #expect(journal.snapshot?.records["vera"] != nil)
    }

    @Test func nothingIsSyncedWhileTheJournalHasNotLoaded() async {
        journal.snapshot = nil
        let service = await makeSignedInService()
        #expect(server.syncCount == 0)
        journal.snapshot = Samples.journal
        await service.syncNow()
        #expect(server.liveRecords == Samples.journal.records)
    }

    @Test func anEndedSessionAsksToSignInAgain() async {
        let service = await makeSignedInService()
        server.refusals["api/sync"] = .init(status: 401, code: "unauthorized")
        await service.syncNow()
        #expect(service.status == .expired && storage.status == .expired)
        #expect(storage.session == nil && journal.snapshot == Samples.journal)
        #expect(analytics.failures.isEmpty)
    }

    /// A new phone gets the journal and the sync state from the old one, but not its session.
    @Test func changesMadeUntilTheNextSignInAreKept() async {
        _ = await makeSignedInService()
        storage.save(nil)
        let service = makeService()
        await service.syncNow()
        #expect(service.status == .expired)

        clock.now = Date(milliseconds: 5_000)
        journal.snapshot?.records["anna"] = Samples.person("Anna Maria")
        journal.snapshot?.records["book"] = nil
        journal.snapshot?.records["boris"] = nil
        server.agentChanges(Samples.change("vera", Samples.person("Vera"), at: 4_000))
        clock.now = Date(milliseconds: 9_000)
        await service.signIn(.login) { _ in Self.passkey }
        #expect(journal.snapshot?.records == ["anna": Samples.person("Anna Maria"), "vera": Samples.person("Vera")])
        #expect(server.liveRecords == journal.snapshot?.records)
        #expect(server.records["anna"]?.change.modifiedAt == 5_000)

        // Another account has nothing to go on from.
        storage.save(nil)
        await service.syncNow()
        await service.signIn(.login) { _ in PasskeyCredential(id: Data([7]), response: [:], secret: FakeJournalServer.secret) }
        #expect(server.syncedChanges.last?.map(\.id) == ["anna", "vera"])
    }

    @Test func offlineIsShownButNotReportedAndTheNextSyncCatchesUp() async {
        let service = await makeSignedInService()
        server.isOffline = true
        clock.now = Date(milliseconds: 2_000)
        journal.snapshot?.records["tea"] = Samples.gift("Tea")
        await service.syncNow()
        #expect(service.problem == .offline && service.isSyncProblem)
        #expect(service.lastSyncedAt == Date(milliseconds: 1_000))
        #expect(analytics.failures.isEmpty)

        // The time of the edit survives a restart of the app.
        server.isOffline = false
        clock.now = Date(milliseconds: 9_000)
        let restarted = makeService()
        await restarted.syncNow()
        #expect(server.syncedChanges.last == [Samples.change("tea", Samples.gift("Tea"), at: 2_000)])
        #expect(restarted.problem == nil && restarted.lastSyncedAt == clock.now)
    }

    @Test func anUnexpectedRefusalIsReportedOnce() async {
        let service = await makeSignedInService()
        server.refusals["api/sync"] = .init(status: 500, code: "server_error")
        await service.syncNow()
        await service.syncNow()
        #expect(service.problem == .tryLater)
        #expect(analytics.failures.map(\.operation) == ["sync_agent_changes"])
        server.refusals["api/sync"] = .init(status: 413, code: "journal_full")
        await service.syncNow()
        #expect(service.problem == .journalFull)
    }

    @Test func changesThatCannotBeStoredComeAgain() async {
        let service = await makeSignedInService()
        server.agentChanges(Samples.change("vera", Samples.person("Vera"), at: 900))
        journal.applyFailure = TestWriteFailure()
        await service.syncNow()
        #expect(service.problem == .tryLater)
        #expect(journal.copies.isEmpty)
        journal.applyFailure = nil
        await service.syncNow()
        #expect(journal.snapshot?.records["vera"] == Samples.person("Vera"))
        #expect(service.problem == nil)
    }

    // MARK: - The copy before deletions

    @Test func theJournalIsSetAsideBeforeADeletion() async {
        let service = await makeSignedInService()
        server.agentChanges(Samples.deletion("book", .gift, at: 900))
        await service.syncNow()
        #expect(journal.copies == [Samples.journal])
        #expect(journal.snapshot?.records == ["anna": Samples.person("Anna"), "boris": Samples.person("Boris")])
        #expect(server.liveRecords == journal.snapshot?.records)
    }

    @Test func anEditMadeWhileTheCopyIsWrittenSurvivesTheDeletion() async {
        let service = await makeSignedInService()
        server.agentChanges(Samples.deletion("book", .gift, at: 900), Samples.deletion("boris", .person, at: 900))
        clock.now = Date(milliseconds: 2_000)
        journal.whileCopying = { [journal] in
            journal.whileCopying = nil
            journal.snapshot?.records["boris"] = Samples.person("Bob")
        }
        await service.syncNow()
        #expect(journal.snapshot?.records == ["anna": Samples.person("Anna"), "boris": Samples.person("Bob")])
        #expect(server.liveRecords == journal.snapshot?.records)
    }

    @Test func aGiftSavedWhileTheCopyIsWrittenIsInTheCopyToo() async {
        let service = await makeSignedInService()
        server.agentChanges(Samples.deletion("book", .gift, at: 900), Samples.deletion("boris", .person, at: 900))
        journal.whileCopying = { [journal] in
            journal.whileCopying = nil
            journal.snapshot?.records["tea"] = Samples.gift("Tea")
        }
        await service.syncNow()
        #expect(journal.copies.count == 2 && journal.copies.last?.records["tea"] == Samples.gift("Tea"))
    }

    @Test func withoutTheCopyNothingIsDeleted() async {
        let service = await makeSignedInService()
        server.agentChanges(Samples.deletion("book", .gift, at: 900))
        journal.copyFailure = TestWriteFailure()
        await service.syncNow()
        #expect(journal.snapshot == Samples.journal)
        #expect(service.problem == .copyFailed)
        #expect(analytics.failures.map(\.operation) == ["set_aside_backup"])

        journal.copyFailure = nil
        await service.syncNow()
        #expect(journal.snapshot?.records["book"] == nil)
        #expect(server.liveRecords["book"] == nil)
    }

    // MARK: - Where it is available and what it keeps

    @Test func onlyTestersHaveIt() {
        func isAvailable(debug: Bool = false, verification: Bool = false, testFlight: Bool = false) -> Bool {
            AgentAccessService.isAvailable(
                in: MonitoringConfiguration(
                    isDebugBuild: debug, isSimulator: false, isVerificationLaunch: verification, isTestFlight: testFlight))
        }
        #expect(!isAvailable())
        #expect(isAvailable(debug: true) && isAvailable(testFlight: true))
        #expect(!isAvailable(debug: true, verification: true))

        let analytics = NoopAnalyticsGateway()
        func make(_ environment: [String: String]) -> AgentAccessService? {
            AppComposition.makeAgentAccess(environment: environment, arguments: [], analytics: analytics)
        }
        #expect(make(["KS_SAMPLE_DATA": "1"]) == nil)
        #expect(make(["KS_SAMPLE_DATA": "1", "KS_AGENTS": "live"])?.status == .signedOut)
    }

    @Test func aDamagedStateFileStartsFromTheBeginning() throws {
        let folder = try makeTemporaryDirectory()
        let suite = "AgentAccessServiceTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer {
            try? FileManager.default.removeItem(at: folder)
            defaults.removePersistentDomain(forName: suite)
        }
        let file = folder.appending(path: "AgentAccess/sync.json")
        let storage = DeviceAgentAccessStorage(defaults: defaults, file: file)
        #expect(storage.status == .signedOut && storage.loadSync() == JournalSync())

        var sync = JournalSync()
        sync.note(Samples.journal, at: Date())
        try storage.save(sync)
        storage.status = .off
        storage.lastSyncedAt = Date(milliseconds: 5_000)
        let reopened = DeviceAgentAccessStorage(defaults: defaults, file: file)
        #expect(reopened.loadSync() == sync)
        #expect(reopened.status == .off && reopened.lastSyncedAt == Date(milliseconds: 5_000))

        try Data("{".utf8).write(to: file)
        #expect(reopened.loadSync() == JournalSync())
    }
}

// MARK: - In the app

@MainActor
struct AgentAccessCompositionTests {
    private typealias Samples = JournalSamples

    private let server = FakeJournalServer()
    private let analytics = RecordingAnalyticsGateway()
    private let intelligence = ScriptedIntelligenceGateway()

    private func makeSignedInApp(iCloudBackup: ICloudBackupService? = nil) async throws -> AppComposition {
        let access = AgentAccessService(
            storage: MemoryAgentAccessStorage(), server: JournalServer(transport: server.handle), analytics: analytics,
            debounce: .seconds(3_600), reportUnknownPasskey: { _ in })
        let preferences = TestPreferencesGateway()
        preferences.selfPersonID = SwiftDataStore.seedSelfPersonID
        let composition = AppComposition(
            store: try SwiftDataStore(inMemory: true, seed: true), preferences: preferences, intelligence: intelligence,
            launchEnvironment: [:], analytics: analytics, iCloudBackup: iCloudBackup, agentAccess: access)
        await access.signIn(.register) { _ in PasskeyCredential(id: Data([1]), response: [:], secret: FakeJournalServer.secret) }
        #expect(server.liveRecords.count == composition.data.people.count + composition.data.gifts.count)
        #expect(server.selfPersonID == SwiftDataStore.seedSelfPersonID)
        analytics.events = []
        return composition
    }

    @Test func agentsChangesReachTheScreensOnceAndAreCounted() async throws {
        let app = try await makeSignedInApp()
        let gift = try #require(app.data.gifts.first)
        let someone = try #require(app.data.people.first { $0.id != SwiftDataStore.seedSelfPersonID })
        try app.updatePerson(id: someone.id, PersonDraft(name: someone.name, imageData: Data([0xFF, 0xD8])))
        server.agentChanges(
            Samples.change(someone.id, Samples.person("Renamed"), at: .max / 2),
            Samples.change("vera", Samples.person("Vera", colorHex: nil), at: 1), Samples.deletion(gift.id, .gift, at: .max / 2),
            selfPersonID: "vera")
        analytics.events = []
        await app.agentAccess?.syncNow()

        let renamed = try #require(app.data.people.first { $0.id == someone.id })
        #expect(renamed.name == "Renamed" && renamed.imageData == Data([0xFF, 0xD8]))
        #expect(app.data.people.last?.name == "Vera")
        #expect(!app.data.gifts.contains { $0.id == gift.id })
        #expect(app.data.selfPersonID == "vera")
        #expect(analytics.events == [.agentChangesApplied(added: 1, changed: 1, deleted: 1)])
        // The color the app picked went back in the same sync.
        guard case .person(let vera) = server.liveRecords["vera"] else { return #expect(Bool(false)) }
        #expect(vera.colorHex != nil)

        let count = server.syncCount
        await app.agentAccess?.syncNow()
        #expect(server.syncCount == count + 1 && server.syncedChanges.last?.isEmpty == true)
    }

    @Test func aDeletedMeLeavesNobody() async throws {
        let app = try await makeSignedInApp()
        server.agentChanges(Samples.deletion(SwiftDataStore.seedSelfPersonID, .person, at: .max / 2))
        await app.agentAccess?.syncNow()
        #expect(app.data.selfPersonID == nil)
        #expect(!app.data.gifts.contains { [$0.giverID, $0.recipientID].contains(SwiftDataStore.seedSelfPersonID) })
    }

    @Test func aGiftWithoutAnIconGetsALateOneThatIsSentBack() async throws {
        let app = try await makeSignedInApp()
        intelligence.results["Kite"] = GiftIntelligenceResult(emoji: "🪁", value: nil, provider: .cloud)
        intelligence.holdsRequests = true
        let people = app.data.people
        server.agentChanges(
            Samples.change("kite", Samples.gift("Kite", from: people[0].id, to: people[1].id, emoji: nil), at: 1))
        await app.agentAccess?.syncNow()
        #expect(app.data.gifts.first { $0.id == "kite" }?.emoji == "🎁")
        let wait = try #require(app.pendingGiftIcons.task(for: "kite"))
        await intelligence.waitForRequests(1)
        intelligence.releaseRequests()
        await wait.value
        #expect(app.data.gifts.first { $0.id == "kite" }?.emoji == "🪁")

        await app.agentAccess?.syncNow()
        guard case .gift(let kite) = server.liveRecords["kite"] else { return #expect(Bool(false)) }
        #expect(kite.emoji == "🪁")

        // A deleted gift waits for nothing.
        server.agentChanges(
            Samples.change("yo-yo", Samples.gift("Yo-yo", from: people[0].id, to: people[1].id, emoji: nil), at: 1))
        await app.agentAccess?.syncNow()
        #expect(app.pendingGiftIcons.contains("yo-yo"))
        // One that moved to others before the person was deleted still waits.
        server.agentChanges(
            Samples.change("yo-yo", Samples.gift("Yo-yo", from: people[2].id, to: people[1].id, emoji: "🎁"), at: .max / 2),
            Samples.deletion(people[0].id, .person, at: .max / 2))
        await app.agentAccess?.syncNow()
        #expect(app.pendingGiftIcons.contains("yo-yo"))
        server.agentChanges(Samples.deletion(people[1].id, .person, at: .max / 2))
        await app.agentAccess?.syncNow()
        #expect(!app.pendingGiftIcons.contains("yo-yo"))
        intelligence.releaseRequests()
    }

    @Test func deletedPeopleAndGiftsCanBeRestoredFromTheCopy() async throws {
        let root = try makeTemporaryDirectory().appending(path: "Backups", directoryHint: .isDirectory)
        let suite = "AgentAccessCompositionTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer {
            try? FileManager.default.removeItem(at: root.deletingLastPathComponent())
            defaults.removePersistentDomain(forName: suite)
        }
        let backup = ICloudBackupService(
            settings: BackupSettings(defaults: defaults, prefix: "test."), analytics: analytics, debounce: .seconds(3_600),
            locateStore: { BackupFolderStore(root: root, usesFileCoordination: false) })
        let app = try await makeSignedInApp(iCloudBackup: backup)
        let (people, gifts) = (app.data.people, app.data.gifts)
        server.agentChanges(Samples.deletion(people[1].id, .person, at: .max / 2))
        await app.agentAccess?.syncNow()
        #expect(app.data.people.count == people.count - 1 && app.data.gifts.count < gifts.count)

        await backup.refreshCandidates()
        let copy = try #require(backup.candidates.first { $0.isBeforeAgentDeletions })
        app.restore(try await backup.loadBackup(copy), source: .iCloud)
        #expect(Set(app.data.people) == Set(people) && Set(app.data.gifts) == Set(gifts))
        // What came back is a change like any other, so it returns to the server too.
        await app.agentAccess?.syncNow()
        #expect(server.liveRecords[people[1].id] != nil)
        #expect(server.liveRecords.count == people.count + gifts.count)
    }

    @Test func aPersonDeletedByAnAgentLeavesTheOpenGiftSheet() async throws {
        let app = try await makeSignedInApp()
        let people = app.data.people
        let state = AddGiftState(route: .create, data: app.data, suggestGift: app.suggestGift)
        state.draft.fromID = people[0].id
        state.draft.toID = people[1].id
        server.agentChanges(Samples.deletion(people[1].id, .person, at: .max / 2))
        await app.agentAccess?.syncNow()
        state.keepPeople(in: app.data.people.map(\.id))
        #expect(state.draft.fromID == people[0].id && state.draft.toID == nil)
    }
}
