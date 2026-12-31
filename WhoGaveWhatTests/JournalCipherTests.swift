import CryptoKit
import Foundation
import Testing

@testable import WhoGaveWhat

/// `journal-worker/test/cipher.test.ts` has the same key and values, so the phone and the server cannot drift apart.
struct JournalCipherTests {
    private typealias Samples = JournalSamples

    private let cipher = JournalCipher(passkeySecret: SymmetricKey(data: Data(repeating: 1, count: 32)))

    @Test func theKeyComesFromThePasskeyAlone() {
        #expect(cipher.keyData.base64EncodedString() == "ZynczyfCPXTkLy03+gBl1aJ9G+4i4lxThrZ8wL+K8u0=")
        #expect(cipher.keyHash == SHA256.hash(data: cipher.keyData).map { String(format: "%02x", $0) }.joined())
    }

    @Test func aRecordTheServerEncryptedOpens() throws {
        let data = """
            nKecFPeqqDubREUWqzERtqHehxMY5ldxtK9MhNzH8PDHmDIN4Tgs3+mqh9J0Mjm6FEFD3egcJRMMNls16QrtcsOjJYKVjXluGiqhlL0rTZ0busLu\
            aFqh5XMDYztenp6pSNYLbs2HG43nKh/rNZmJI8tp+NDkYDuqBsRXO6hIFVOrFuTAWkRog0/ayM5CNsj8l6XbraySMK2Cmfw6JEtbHCY7Fyc7KxW1\
            38JrykLOVYEjDupO7Dwc45S0AyUf3M/WMaS6969E0bvy4D1svDtSqaEzkGDghKxXbgIa+teKpPOC7SAzZvAtjHgfh++IZQzGAFvyIy2f4rR1Fmmm\
            7+u+Y8+Y8UrPppftO8PPvGHe+wtnn7v5tCIghyPteeM=
            """
        let sealed = SealedChange(id: "book", type: .gift, data: Data(base64Encoded: data), modifiedAt: 7)
        let gift = JournalRecord.Gift(
            name: "Книга", emoji: nil, emojiPickedByUser: false, giverId: "anna", recipientId: "boris", paidByYou: true,
            occasion: "Birthday", date: "2026-01-05", value: 20.5, currency: .rub, createdAt: 1_780_000_000_123,
            lastSavedAt: nil)
        #expect(try cipher.open(sealed) == Samples.change("book", .gift(gift), at: 7))
    }

    @Test func aRecordOpensOnlyWithItsOwnKeyTypeAndID() throws {
        let anna = Samples.change("anna", Samples.person("Anna"), at: 7)
        let sealed = try cipher.seal(anna)
        #expect(try cipher.open(sealed) == anna)
        #expect(sealed.id == "anna" && sealed.type == .person && sealed.modifiedAt == 7)
        #expect(throws: (any Error).self) { try JournalCipher(keyData: Data(count: 32)).open(sealed) }
        for (id, type) in [("boris", JournalRecord.Kind.person), ("anna", .gift)] {
            #expect(throws: (any Error).self) {
                try cipher.open(SealedChange(id: id, type: type, data: sealed.data, modifiedAt: 7))
            }
        }

        let deletion = Samples.deletion("anna", .person, at: 9)
        #expect(try cipher.seal(deletion).data == nil)
        #expect(try cipher.open(cipher.seal(deletion)) == deletion)
    }

    @Test func theSizeDoesNotShowHowLongTheNameIs() throws {
        func sealed(_ name: String) throws -> Data {
            try #require(try cipher.seal(Samples.change("anna", Samples.person(name), at: 1)).data)
        }
        #expect(try sealed("Al").count == sealed("Alexandra Smith").count)
        let (first, second) = (try sealed("Al"), try sealed("Al"))
        #expect(first != second)
        #expect(try sealed(String(repeating: "A", count: 200)).count > sealed("Al").count)
    }

    @Test func theServerGetsAnAgentKeyItCannotUse() throws {
        let key = AgentKey(text: "whogavewhat_test")
        let registration = try key.registration(named: "T3 Code", opening: cipher)
        #expect(registration.name == "T3 Code")
        #expect(registration.hash == "fb779d22f2185a6fc8f9b8c988202fb13837ed06f3e4c596bbe28c633c427069")
        #expect(registration.sealedKey.count == 60)
        #expect(registration.sealedKey.range(of: cipher.keyData) == nil)
    }

    @Test func theWireFormatIsTheServers() throws {
        let sealed = SealedChange(id: "anna", type: .person, data: Data([1, 2, 3]), modifiedAt: 7)
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        func json(_ selfPersonID: String??) throws -> String {
            let request = SealedSyncRequest(cursor: 1, changes: [sealed], selfPersonID: selfPersonID)
            return String(decoding: try encoder.encode(request), as: UTF8.self)
        }
        let changes = #""changes":[{"data":"AQID","id":"anna","modifiedAt":7,"type":"person"}],"cursor":1"#
        #expect(try json(nil) == "{\(changes)}")
        #expect(try json(.some(nil)) == "{\(changes),\"selfPersonId\":null}")
        #expect(try json("anna") == "{\(changes),\"selfPersonId\":\"anna\"}")
        let deleted = #"{"id":"p","type":"person","data":null,"modifiedAt":9}"#
        #expect(
            try JSONDecoder().decode(SealedChange.self, from: Data(deleted.utf8))
                == SealedChange(id: "p", type: .person, data: nil, modifiedAt: 9))
    }

    /// The limits are in `journal-worker/src/index.ts` and `journal.ts`.
    @Test func theLongestRecordsFitInOneRequest() throws {
        let changes = try (0..<JournalSync.maximumChanges).map { index in
            guard case .gift(var gift) = Samples.gift("Book") else { throw CocoaError(.coderInvalidValue) }
            gift.name = String(repeating: "漢", count: JournalText.maximumLength)
            gift.occasion = gift.name
            return try cipher.seal(Samples.change("\(UUID().uuidString)-\(index)", .gift(gift), at: 1_780_000_000_000))
        }
        #expect(changes.allSatisfy { ($0.data?.base64EncodedString().count ?? 0) < 40_000 })
        let request = SealedSyncRequest(cursor: 1, changes: changes, selfPersonID: nil)
        #expect(try JSONEncoder().encode(request).count < 1_500_000)
    }
}
