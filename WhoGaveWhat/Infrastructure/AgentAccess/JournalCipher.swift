import CryptoKit
import Foundation

/// Encrypts records for the server, which keeps them without being able to read them: AES-256-GCM with a key that only
/// the person's passkey gives. The server does the same while an agent works with the journal
/// (`journal-worker/src/cipher.ts`). None of it can change without losing what is stored there.
struct JournalCipher: Equatable {
    /// What the passkey's secret is asked for with.
    static let passkeyInput = Data("whogavewhat".utf8)
    /// Records are padded to a multiple of this, or their size would tell how long a name is.
    private static let block = 128

    let keyData: Data

    init(keyData: Data) {
        self.keyData = keyData
    }

    init(passkeySecret: SymmetricKey) {
        let key = HKDF<SHA256>.deriveKey(
            inputKeyMaterial: passkeySecret, info: Data("whogavewhat journal".utf8), outputByteCount: 32)
        keyData = key.withUnsafeBytes { Data($0) }
    }

    /// Tells the server whether two sign-ins gave the same key. The key cannot be found from it.
    var keyHash: String { SHA256.hash(data: keyData).hex }

    func seal(_ change: JournalChange) throws -> SealedChange {
        var json: Data?
        switch change.record {
        case .person(let person): json = try JSONEncoder().encode(person)
        case .gift(let gift): json = try JSONEncoder().encode(gift)
        case nil: break
        }
        if let count = json?.count {
            json?.append(Data(repeating: UInt8(ascii: " "), count: (Self.block - count % Self.block) % Self.block))
        }
        return SealedChange(
            id: change.id, type: change.kind, data: try json.map { try encrypt($0, label: label(change.kind, change.id)) },
            modifiedAt: change.modifiedAt)
    }

    /// Fails when the record was encrypted with another key or tampered with.
    func open(_ sealed: SealedChange) throws -> JournalChange {
        let record = try sealed.data.map { data in
            let json = try AES.GCM.open(
                AES.GCM.SealedBox(combined: data), using: SymmetricKey(data: keyData),
                authenticating: label(sealed.type, sealed.id))
            return switch sealed.type {
            case .person: JournalRecord.person(try JSONDecoder().decode(JournalRecord.Person.self, from: json))
            case .gift: JournalRecord.gift(try JSONDecoder().decode(JournalRecord.Gift.self, from: json))
            }
        }
        return JournalChange(id: sealed.id, kind: sealed.type, record: record, modifiedAt: sealed.modifiedAt)
    }

    /// The label is authenticated, so one encrypted value cannot stand in for another.
    func encrypt(_ plain: Data, label: Data) throws -> Data {
        let sealed = try AES.GCM.seal(plain, using: SymmetricKey(data: keyData), authenticating: label)
        guard let combined = sealed.combined else { throw CryptoKitError.incorrectParameterSize }
        return combined
    }

    private func label(_ kind: JournalRecord.Kind, _ id: String) -> Data {
        Data("\(kind.rawValue):\(id)".utf8)
    }
}

/// A change as the server sees it.
struct SealedChange: Codable, Equatable {
    let id: String
    let type: JournalRecord.Kind
    /// Nil when the record was deleted.
    let data: Data?
    let modifiedAt: Int64
}

/// Lets an agent in without a sign-in page. Only the person ever has it: the server gets its hash and, encrypted with
/// it, the key to the records, so it can open them only while an agent that has the key is asking.
struct AgentKey: Equatable {
    let text: String

    init() {
        text = "whogavewhat_" + SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }.base64URL
    }

    init(text: String) {
        self.text = text
    }

    /// What the server remembers about the key.
    struct Registration: Encodable {
        let name: String
        let hash: String
        let sealedKey: Data
    }

    func registration(named name: String, opening cipher: JournalCipher) throws -> Registration {
        let wrapping = HKDF<SHA256>.deriveKey(
            inputKeyMaterial: SymmetricKey(data: Data(text.utf8)), info: Data("whogavewhat agent".utf8), outputByteCount: 32)
        let wrappingCipher = JournalCipher(keyData: wrapping.withUnsafeBytes { Data($0) })
        return Registration(
            name: name, hash: SHA256.hash(data: Data(text.utf8)).hex,
            sealedKey: try wrappingCipher.encrypt(cipher.keyData, label: Data("key".utf8)))
    }
}

extension SHA256.Digest {
    fileprivate var hex: String { map { String(format: "%02x", $0) }.joined() }
}
