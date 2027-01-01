import Foundation
import Security

enum AgentAccessStatus: String {
    case signedOut
    /// The session has ended, or stayed on the old phone, so the person has to sign in again.
    case expired
    /// Signed in, but agents are kept out and nothing is synced.
    case off
    case on

    /// Signed in as far as the status says, whether agents are let in or not. The session itself may still be unreadable.
    var isSignedIn: Bool { self == .on || self == .off }
}

struct AgentSession: Codable, Equatable {
    let token: String
    /// The passkey this session was opened with.
    let passkeyID: Data
    /// Opens the records on the server, `JournalCipher.keyData`. A session from before the encryption has none and
    /// cannot be read, so the person signs in again.
    let key: Data

    var cipher: JournalCipher { JournalCipher(keyData: key) }
}

/// What agent access keeps on this device.
@MainActor
protocol AgentAccessStorage: AnyObject {
    var status: AgentAccessStatus { get set }
    var lastSyncedAt: Date? { get set }
    var session: AgentSession? { get }
    /// Nil removes the session.
    func save(_ session: AgentSession?) throws
    /// A fresh state when nothing was saved or it cannot be read; the next sync then starts from the beginning.
    func loadSync() -> JournalSync
    func save(_ sync: JournalSync) throws
}

/// The status in UserDefaults, the session in the Keychain and the sync state in a file. A Keychain item outlives a
/// deleted app and the status does not, so after a reinstall an old session is ignored.
@MainActor
final class DeviceAgentAccessStorage: AgentAccessStorage {
    private let defaults: UserDefaults
    private let file: URL
    private let keychainItem: [CFString: Any] = [
        kSecClass: kSecClassGenericPassword,
        kSecAttrService: "agent-access",
        kSecAttrAccount: "session"
    ]

    init(
        defaults: UserDefaults = .standard,
        // The server emptied the copy that `sync.json` knew about, so a state from before the encryption is not read.
        file: URL = .applicationSupportDirectory.appending(path: "AgentAccess/encrypted-sync.json")
    ) {
        self.defaults = defaults
        self.file = file
    }

    var status: AgentAccessStatus {
        get { defaults.string(forKey: "agentAccess.status").flatMap(AgentAccessStatus.init(rawValue:)) ?? .signedOut }
        set { defaults.set(newValue.rawValue, forKey: "agentAccess.status") }
    }

    var lastSyncedAt: Date? {
        get { defaults.object(forKey: "agentAccess.lastSyncedAt") as? Date }
        set { defaults.set(newValue, forKey: "agentAccess.lastSyncedAt") }
    }

    var session: AgentSession? {
        var result: CFTypeRef?
        let query = keychainItem.merging([kSecReturnData: true]) { $1 }
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else {
            return nil
        }
        return try? JSONDecoder().decode(AgentSession.self, from: data)
    }

    func save(_ session: AgentSession?) throws {
        let removed = SecItemDelete(keychainItem as CFDictionary)
        guard removed == errSecSuccess || removed == errSecItemNotFound else { throw KeychainError(status: removed) }
        guard let session else { return }
        let item = keychainItem.merging([
            kSecValueData: try JSONEncoder().encode(session),
            kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]) { $1 }
        let added = SecItemAdd(item as CFDictionary, nil)
        guard added == errSecSuccess else { throw KeychainError(status: added) }
    }

    func loadSync() -> JournalSync {
        (try? JSONDecoder().decode(JournalSync.self, from: Data(contentsOf: file))) ?? JournalSync()
    }

    func save(_ sync: JournalSync) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(sync).write(to: file, options: .atomic)
    }
}

struct KeychainError: Error {
    let status: OSStatus
}

#if DEBUG
    /// Keeps everything in memory, for verification launches and tests.
    @MainActor
    final class MemoryAgentAccessStorage: AgentAccessStorage {
        var status = AgentAccessStatus.signedOut
        var lastSyncedAt: Date?
        private(set) var session: AgentSession?
        private var sync = JournalSync()

        func save(_ session: AgentSession?) { self.session = session }
        func loadSync() -> JournalSync { sync }
        func save(_ sync: JournalSync) { self.sync = sync }
    }
#endif
