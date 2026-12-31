import Foundation

/// The server's refusal, with the code it gives for it. The app has the texts.
struct JournalServerError: Error, Equatable {
    let status: Int
    let code: String

    /// The session is gone: the person has to sign in again.
    var isSignedOut: Bool { code == "unauthorized" }
}

/// The server that keeps a copy of the journal for the person's agents (`journal-worker/README.md`).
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

    /// Returns the token of the new session.
    func signIn(_ ceremony: PasskeyCeremony, with credential: PasskeyCredential) async throws -> String {
        struct Answer: Encodable {
            let ceremony: PasskeyCeremony
            let response: PasskeyCredential
        }
        struct Session: Decodable { let token: String }
        let session: Session = try await decode(
            send("POST", "auth/verify", body: Answer(ceremony: ceremony, response: credential)))
        return session.token
    }

    func sync(_ request: JournalSyncRequest, token: String) async throws -> JournalSyncResponse {
        try await decode(send("POST", "api/sync", body: request, token: token))
    }

    func setAgentsEnabled(_ enabled: Bool, token: String) async throws {
        _ = try await send("PUT", "api/agents", body: ["enabled": enabled], token: token)
    }

    func deleteAccount(token: String) async throws {
        _ = try await send("DELETE", "api/account", body: String?.none, token: token)
    }

    private func send(_ method: String, _ path: String, body: (some Encodable)?, token: String? = nil) async throws -> Data {
        var request = URLRequest(url: Self.origin.appending(path: path))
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
