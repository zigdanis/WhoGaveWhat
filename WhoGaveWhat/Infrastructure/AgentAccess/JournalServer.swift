import Foundation

/// The server's refusal, with the code it gives for it. The app has the texts.
struct JournalServerError: Error, Equatable {
    let status: Int
    let code: String

    /// The session is gone: the person has to sign in again.
    var isSignedOut: Bool { code == "unauthorized" }
}

/// An agent the person let in.
struct ConnectedAgent: Decodable, Equatable, Identifiable {
    let id: String
    let name: String
    /// Milliseconds since 1970; nil before the agent's first request.
    let usedAt: Int64?

    var lastUsed: Date? { usedAt.map(Date.init(milliseconds:)) }

    /// What the person typed, cut to what the server takes: 80 UTF-16 units.
    static func name(typed: String) -> String {
        var name = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        while name.utf16.count > 80 { name.removeLast() }
        return name.isEmpty ? String(localized: "Agent") : name
    }
}

/// The server that keeps an encrypted copy of the journal for the person's agents (`journal-worker/README.md`).
@MainActor
struct JournalServer {
    /// The person's passkey belongs to this host, so it can never change.
    nonisolated static let origin = URL(string: "https://whogavewhat.zigdanis.workers.dev")!
    /// What the person gives to their agent.
    nonisolated static let agentAddress = origin.appending(path: "mcp").absoluteString

    typealias Transport = @MainActor (URLRequest) async throws -> (Data, URLResponse)

    private let transport: Transport

    init(transport: Transport? = nil) {
        if let transport {
            self.transport = transport
        } else {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.timeoutIntervalForRequest = 30
            let session = URLSession(configuration: configuration)
            self.transport = { request in try await session.data(for: request) }
        }
    }

    func passkeyOptions(for ceremony: PasskeyCeremony) async throws -> PasskeyOptions {
        try await decode(send("POST", "auth/options", body: ["ceremony": ceremony]))
    }

    /// Returns the token of the new session. `keyHash` is left out when a new passkey has not given its secret yet.
    func signIn(
        _ ceremony: PasskeyCeremony, with credential: PasskeyCredential, keyHash: String?
    ) async throws -> String {
        struct Answer: Encodable {
            let ceremony: PasskeyCeremony
            let response: PasskeyCredential
            let keyHash: String?
        }
        struct Session: Decodable { let token: String }
        let session: Session = try await decode(
            send("POST", "auth/verify", body: Answer(ceremony: ceremony, response: credential, keyHash: keyHash)))
        return session.token
    }

    /// The records are encrypted on their way out and decrypted on their way in.
    func sync(_ request: JournalSyncRequest, session: AgentSession) async throws -> JournalSyncResponse {
        let cipher = session.cipher
        let body = SealedSyncRequest(
            cursor: request.cursor, changes: try request.changes.map(cipher.seal), selfPersonID: request.selfPersonID)
        let answer: SealedSyncResponse = try await decode(send("POST", "api/sync", body: body, token: session.token))
        return JournalSyncResponse(
            cursor: answer.cursor, changes: try answer.changes.map(cipher.open), selfPersonID: answer.selfPersonId)
    }

    func agents(token: String) async throws -> [ConnectedAgent] {
        try await decode(send("GET", "api/agents", body: String?.none, token: token))
    }

    /// Returns the ID of the agent that has the key.
    func add(_ key: AgentKey.Registration, token: String) async throws -> String {
        struct Answer: Decodable { let id: String }
        let answer: Answer = try await decode(send("POST", "api/agents", body: key, token: token))
        return answer.id
    }

    func disconnectAgent(_ id: String, token: String) async throws {
        _ = try await send("DELETE", "api/agents", query: [URLQueryItem(name: "id", value: id)], body: String?.none, token: token)
    }

    func setAgentsEnabled(_ enabled: Bool, token: String) async throws {
        _ = try await send("PUT", "api/agents", body: ["enabled": enabled], token: token)
    }

    func deleteAccount(token: String) async throws {
        _ = try await send("DELETE", "api/account", body: String?.none, token: token)
    }

    private func send(
        _ method: String, _ path: String, query: [URLQueryItem] = [], body: (some Encodable)?, token: String? = nil
    ) async throws -> Data {
        var request = URLRequest(url: Self.origin.appending(path: path).appending(queryItems: query))
        request.httpMethod = method
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONEncoder().encode(body)
        }
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        let (data, response) = try await transport(request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            let code = (try? JSONDecoder().decode([String: String].self, from: data))?["error"]
            throw JournalServerError(status: status, code: code ?? "")
        }
        return data
    }

    private func decode<Answer: Decodable>(_ data: Data) throws -> Answer {
        try JSONDecoder().decode(Answer.self, from: data)
    }
}

struct SealedSyncRequest: Encodable {
    let cursor: Int
    let changes: [SealedChange]
    let selfPersonID: String??

    private enum CodingKeys: String, CodingKey {
        case cursor, changes
        case selfPersonID = "selfPersonId"
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(cursor, forKey: .cursor)
        try container.encode(changes, forKey: .changes)
        // An outer nil leaves the field out, and an inner one is sent as null.
        if let selfPersonID { try container.encode(selfPersonID, forKey: .selfPersonID) }
    }
}

private struct SealedSyncResponse: Decodable {
    let cursor: Int
    let changes: [SealedChange]
    let selfPersonId: String?
}
