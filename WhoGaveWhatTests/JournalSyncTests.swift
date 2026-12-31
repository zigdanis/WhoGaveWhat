import Foundation
import Testing

@testable import WhoGaveWhat

/// Short records for the sync tests.
enum JournalSamples {
    static func person(_ name: String, colorHex: Int? = 0x12805C) -> JournalRecord {
        .person(JournalRecord.Person(name: name, colorHex: colorHex))
    }

    static func gift(
        _ name: String = "Book", from giver: String = "anna", to recipient: String = "boris", emoji: String? = "📚",
        value: Double = 20
    ) -> JournalRecord {
        .gift(
            JournalRecord.Gift(
                name: name, emoji: emoji, emojiPickedByUser: false, giverId: giver, recipientId: recipient, paidByYou: false,
                occasion: "Birthday", date: "2026-05-04", value: value, currency: .usd, createdAt: 1_780_000_000_000,
                lastSavedAt: nil))
    }

    /// What the server or the phone changed; no record means that it was deleted.
    static func change(_ id: String, _ record: JournalRecord, at time: Int64 = 0) -> JournalChange {
        JournalChange(id: id, kind: record.kind, record: record, modifiedAt: time)
    }

    static func deletion(_ id: String, _ kind: JournalRecord.Kind, at time: Int64 = 0) -> JournalChange {
        JournalChange(id: id, kind: kind, record: nil, modifiedAt: time)
    }

    static let journal = JournalSnapshot(
        records: ["anna": person("Anna"), "boris": person("Boris"), "book": gift()], selfPersonID: "anna")
}

struct JournalSyncTests {
    private typealias Samples = JournalSamples

    private func date(_ milliseconds: Int64) -> Date { Date(milliseconds: milliseconds) }

    /// A state whose server has exactly `journal`.
    private func synced(_ journal: JournalSnapshot = JournalSamples.journal, cursor: Int = 5) -> JournalSync {
        var sync = JournalSync()
        sync.note(journal, at: date(1))
        answer(&sync, JournalSyncResponse(cursor: cursor, changes: [], selfPersonID: journal.selfPersonID), in: journal, echoes: true)
        sync.note(journal, at: date(2))
        return sync
    }

    /// Makes a request from `journal` and merges the answer to it. With `echoes` the server also returns everything it
    /// took, as the real one does.
    @discardableResult
    private func answer(
        _ sync: inout JournalSync, _ response: JournalSyncResponse, in journal: JournalSnapshot, now: JournalSnapshot? = nil,
        echoes: Bool = false
    ) -> JournalEdits {
        let request = sync.request(for: journal)
        var response = response
        if echoes { response.changes = request.changes + response.changes }
        return sync.merge(response, to: request, before: journal, now: now ?? journal)
    }

    // MARK: - What is sent

    @Test func aFirstSignInSendsEverythingWithTheTimeItIsKnownFrom() {
        var sync = JournalSync()
        sync.note(Samples.journal, at: date(9_000))
        let request = sync.request(for: Samples.journal)
        #expect(request.cursor == 0)
        #expect(request.changes.map(\.id) == ["anna", "boris", "book"])
        // A person has no time of their own; a gift was at least as it is when it was made or last saved.
        #expect(request.changes.map(\.modifiedAt) == [0, 0, 1_780_000_000_000])
        #expect(request.selfPersonID == .some("anna"))

        guard case .gift(var edited) = Samples.gift() else { return }
        edited.lastSavedAt = 1_780_000_005_000
        let journal = JournalSnapshot(records: ["book": .gift(edited)])
        sync.note(journal, at: date(9_000))
        #expect(sync.request(for: journal).changes.map(\.modifiedAt) == [1_780_000_005_000])
    }

    // MARK: - Trips to another time zone

    private static let moscow = TimeZone(identifier: "Europe/Moscow")!
    private static let berlin = TimeZone(identifier: "Europe/Berlin")!

    private func journal(_ book: Gift, in zone: TimeZone) -> JournalSnapshot {
        JournalSnapshot(
            people: [Person(id: "anna", name: "Anna", colorHex: 1), Person(id: "boris", name: "Boris", colorHex: 2)],
            gifts: [book], selfPersonID: nil, timeZone: zone)
    }

    /// Midnight in Moscow, which is still the day before in Berlin.
    private func bookFromMoscow(_ day: String = "2026-12-20") throws -> Gift {
        Gift(
            id: "book", emoji: "📚", name: "Book", giverID: "anna", recipientID: "boris", paidByYou: false, occasion: "",
            date: try #require(JournalDay.date(from: day, in: Self.moscow)), value: 20, currency: .usd, createdAt: date(5))
    }

    private func day(_ id: String, in journal: JournalSnapshot) -> String? {
        guard case .gift(let gift) = journal.records[id] else { return nil }
        return gift.date
    }

    @Test func daysFirstSeenOnATripAreCorrectedAtHome() throws {
        let book = try bookFromMoscow()
        var sync = synced(journal(book, in: Self.berlin))
        #expect(day("book", in: JournalSnapshot(records: sync.synced)) == "2026-12-19")
        #expect(day("book", in: sync.note(journal(book, in: Self.moscow), at: date(3_000))) == "2026-12-20")
        #expect(sync.pending["book"]?.modifiedAt == 3_000)
    }

    @Test func anAgentsDayStaysWhenThePhoneAlreadyShowsItOnATrip() throws {
        var book = try bookFromMoscow()
        var sync = synced(journal(book, in: Self.moscow))
        let abroad = journal(book, in: Self.berlin)
        let noted = sync.note(abroad, at: date(3_000))
        guard case .gift(var agents) = noted.records["book"] else { return }
        agents.date = "2026-12-19"
        answer(
            &sync, JournalSyncResponse(cursor: 6, changes: [Samples.change("book", .gift(agents), at: 4_000)]), in: noted,
            now: abroad)
        book = try #require(agents.gift(id: "book", emoji: "📚", replacing: book, timeZone: Self.berlin))
        let kept = sync.note(journal(book, in: Self.berlin), at: date(5_000))
        #expect(!sync.hasChanges(in: kept))
    }

    @Test func aRefusedChangeKeepsTheDayOnATrip() throws {
        var book = try bookFromMoscow()
        func journal(in zone: TimeZone, prefix: String = "Person") -> JournalSnapshot {
            var journal = self.journal(book, in: zone)
            for index in 0..<JournalSync.maximumChanges { journal.records["a-\(index)"] = Samples.person("\(prefix) \(index)") }
            return journal
        }
        var sync = JournalSync()
        for cursor in 1...2 {
            let noted = sync.note(journal(in: Self.moscow), at: date(1))
            answer(&sync, JournalSyncResponse(cursor: cursor, changes: []), in: noted, echoes: true)
        }
        let agreed = sync.note(journal(in: Self.moscow), at: date(1))
        #expect(!sync.hasChanges(in: agreed))

        // The renamed people fill the request, so the later price waits when the agent's older one comes.
        guard case .gift(var agents) = sync.synced["book"] else { return #expect(Bool(false)) }
        agents.value = 5
        book.value = 35
        let abroad = journal(in: Self.berlin, prefix: "Renamed")
        let noted = sync.note(abroad, at: date(9_000))
        let edits = answer(
            &sync, JournalSyncResponse(cursor: 3, changes: [Samples.change("book", .gift(agents), at: 4_000)]), in: noted,
            now: abroad, echoes: true)
        #expect(edits.isEmpty)
        #expect(day("book", in: sync.note(abroad, at: date(9_500))) == "2026-12-20")
    }

    @Test func aTripIsNoEdit() throws {
        let berlin = Self.berlin
        var book = try bookFromMoscow()
        var sync = synced(journal(book, in: Self.moscow))
        let abroad = journal(book, in: berlin)
        #expect(day("book", in: abroad) == "2026-12-19")
        let noted = sync.note(abroad, at: date(3_000))
        #expect(day("book", in: noted) == "2026-12-20")
        #expect(!sync.hasChanges(in: noted))

        // An agent's edit keeps the day, and a new day picked there is an edit.
        guard case .gift(var agents) = noted.records["book"] else { return }
        agents.value = 35
        let edits = answer(
            &sync, JournalSyncResponse(cursor: 6, changes: [Samples.change("book", .gift(agents), at: 4_000)]), in: noted,
            now: abroad)
        #expect(edits.changes.map(\.record) == [.gift(agents)])
        book = try #require(agents.gift(id: "book", emoji: "📚", replacing: book, timeZone: berlin))
        let kept = sync.note(journal(book, in: berlin), at: date(5_000))
        #expect(!sync.hasChanges(in: kept))
        book.date = try #require(JournalDay.date(from: "2026-12-24", in: berlin))
        #expect(day("book", in: sync.note(journal(book, in: berlin), at: date(6_000))) == "2026-12-24")
        #expect(sync.pending["book"]?.modifiedAt == 6_000)
    }

    @Test func anUnchangedJournalSendsNothing() {
        var sync = synced()
        sync.note(Samples.journal, at: date(9_000))
        #expect(!sync.hasChanges(in: Samples.journal))
        #expect(sync.request(for: Samples.journal) == JournalSyncRequest(cursor: 5, changes: [], selfPersonID: nil))
    }

    @Test func aChangeKeepsTheTimeItWasFirstNoticed() {
        var sync = synced()
        var journal = Samples.journal
        journal.records["book"] = Samples.gift("Atlas")
        sync.note(journal, at: date(1_000))
        journal.records["boris"] = nil
        journal.records["book"] = Samples.gift("Atlas")
        sync.note(journal, at: date(2_000))
        #expect(
            sync.request(for: journal).changes == [
                Samples.change("book", Samples.gift("Atlas"), at: 1_000), Samples.deletion("boris", .person, at: 2_000)
            ])

        journal.records["book"] = Samples.gift("Globe")
        sync.note(journal, at: date(3_000))
        #expect(sync.request(for: journal).changes.first == Samples.change("book", Samples.gift("Globe"), at: 3_000))

        // Undone before it was sent.
        sync.note(Samples.journal, at: date(4_000))
        #expect(!sync.hasChanges(in: Samples.journal))
    }

    @Test func aLargeJournalGoesInPartsWithPeopleFirst() {
        var journal = JournalSnapshot()
        for index in 0..<50 { journal.records["person-\(index)"] = Samples.person("Person \(index)") }
        for index in 0..<75 { journal.records["a-gift-\(index)"] = Samples.gift(from: "person-0", to: "person-1") }
        var sync = JournalSync()
        sync.note(journal, at: date(1))

        let first = sync.request(for: journal)
        #expect(first.changes.count == JournalSync.maximumChanges)
        #expect(first.changes.prefix(50).allSatisfy { $0.kind == .person })
        #expect(first.changes.dropFirst(50).allSatisfy { $0.kind == .gift })
        #expect(
            sync.merge(
                JournalSyncResponse(cursor: 1, changes: first.changes), to: first, before: journal, now: journal
            ).isEmpty)
        sync.note(journal, at: date(2))

        let second = sync.request(for: journal)
        #expect(second.cursor == 1)
        #expect(second.changes.count == 50)
        // They were noticed before the server had anything, and keep the time they got then.
        #expect(second.changes.allSatisfy { $0.modifiedAt == 1_780_000_000_000 })
        #expect(Set(first.changes.map(\.id)).isDisjoint(with: second.changes.map(\.id)))
    }

    @Test func meIsSentOnceThePersonIsOnTheServer() {
        var journal = JournalSnapshot(selfPersonID: "z-me")
        for index in 0..<JournalSync.maximumChanges { journal.records["person-\(index)"] = Samples.person("Person \(index)") }
        journal.records["z-me"] = Samples.person("Me")
        var sync = JournalSync()
        sync.note(journal, at: date(1))
        let first = sync.request(for: journal)
        #expect(first.selfPersonID == nil)
        // The server has no "me" yet, which must not take it from the phone.
        #expect(
            sync.merge(JournalSyncResponse(cursor: 1, changes: first.changes), to: first, before: journal, now: journal).isEmpty)
        sync.note(journal, at: date(2))
        #expect(sync.request(for: journal).selfPersonID == .some("z-me"))
    }

    @Test func nobodyIsMeIsSentToo() throws {
        let sync = synced()
        var journal = Samples.journal
        journal.selfPersonID = nil
        let request = sync.request(for: journal)
        #expect(sync.hasChanges(in: journal))
        #expect(request.selfPersonID == .some(nil))
        #expect(String(decoding: try JSONEncoder().encode(request), as: UTF8.self).contains("\"selfPersonId\":null"))
        #expect(!String(decoding: try JSONEncoder().encode(sync.request(for: Samples.journal)), as: UTF8.self).contains("self"))
    }

    // MARK: - What is taken

    @Test func agentsChangesBecomeEdits() {
        var sync = synced()
        let changes = [
            Samples.change("vera", Samples.person("Vera")), Samples.change("book", Samples.gift("Atlas", to: "vera")),
            Samples.deletion("boris", .person)
        ]
        let edits = answer(&sync, JournalSyncResponse(cursor: 9, changes: changes, selfPersonID: "vera"), in: Samples.journal)
        #expect(Set(edits.changes.map(\.id)) == ["vera", "book", "boris"])
        #expect(edits.selfPersonID == .some("vera"))
        #expect(edits.deletesRecords)
        #expect(sync.cursor == 9)

        let after = JournalSnapshot(
            records: ["anna": Samples.person("Anna"), "vera": Samples.person("Vera"), "book": Samples.gift("Atlas", to: "vera")],
            selfPersonID: "vera")
        sync.note(after, at: date(10))
        #expect(!sync.hasChanges(in: after))
    }

    @Test func whatThePhoneAlreadyHasIsNoEdit() {
        var sync = synced()
        var journal = Samples.journal
        journal.records["book"] = nil
        let edits = answer(
            &sync,
            JournalSyncResponse(
                cursor: 6, changes: [Samples.change("anna", Samples.person("Anna")), Samples.deletion("book", .gift)],
                selfPersonID: "anna"),
            in: journal)
        #expect(edits.isEmpty)
    }

    @Test func onAFreshSignInTheServersRecordWinsAndItsDeletionsStay() {
        var sync = JournalSync()
        sync.note(Samples.journal, at: date(9_000))
        let request = sync.request(for: Samples.journal)
        let edits = sync.merge(
            JournalSyncResponse(
                cursor: 7,
                changes: [
                    Samples.change("anna", Samples.person("Anna Maria"), at: 50),
                    Samples.deletion("book", .gift, at: 1_790_000_000_000), Samples.change("boris", Samples.person("Boris"))
                ], selfPersonID: "anna"),
            to: request, before: Samples.journal, now: Samples.journal)
        #expect(
            edits.changes == [
                Samples.change("anna", Samples.person("Anna Maria"), at: 50),
                Samples.deletion("book", .gift, at: 1_790_000_000_000)
            ])
    }

    @Test func anEditMadeWhileTheRequestWasOnItsWayStays() {
        var sync = synced()
        var now = Samples.journal
        now.records["book"] = Samples.gift("Typed just now")
        now.selfPersonID = "boris"
        let edits = answer(
            &sync,
            JournalSyncResponse(
                cursor: 6,
                changes: [Samples.change("book", Samples.gift("Agent's")), Samples.change("boris", Samples.person("Bob"))],
                selfPersonID: nil),
            in: Samples.journal, now: now)
        #expect(edits.changes.map(\.id) == ["boris"])
        #expect(edits.selfPersonID == nil)
        sync.note(now, at: date(70))
        let next = sync.request(for: now)
        #expect(next.changes.contains(Samples.change("book", Samples.gift("Typed just now"), at: 70)))
        #expect(next.selfPersonID == .some("boris"))
    }

    @Test(arguments: [(serverTime: Int64(500), phoneWins: true), (serverTime: 5_000, phoneWins: false)])
    func aChangeThatDidNotFitIsComparedByTime(serverTime: Int64, phoneWins: Bool) {
        var journal = JournalSnapshot()
        for index in 0..<JournalSync.maximumChanges { journal.records["person-\(index)"] = Samples.person("Person \(index)") }
        journal.records["z-gift"] = Samples.gift(from: "person-0", to: "person-1")
        var sync = JournalSync()
        sync.note(journal, at: date(1))
        answer(&sync, JournalSyncResponse(cursor: 1, changes: []), in: journal, echoes: true)
        sync.note(journal, at: date(1))
        answer(&sync, JournalSyncResponse(cursor: 2, changes: []), in: journal, echoes: true)

        // The people go first, so the gift waits for the second request.
        for index in 0..<JournalSync.maximumChanges { journal.records["person-\(index)"] = Samples.person("Renamed \(index)") }
        journal.records["z-gift"] = Samples.gift("Phone's", from: "person-0", to: "person-1")
        sync.note(journal, at: date(1_000))
        let agents = Samples.gift("Agent's", from: "person-0", to: "person-1")
        let edits = answer(
            &sync, JournalSyncResponse(cursor: 3, changes: [Samples.change("z-gift", agents, at: serverTime)]), in: journal,
            echoes: true)
        #expect(edits.changes.map(\.id) == (phoneWins ? [] : ["z-gift"]))
        if !phoneWins { journal.records["z-gift"] = agents }
        sync.note(journal, at: date(6_000))
        #expect(
            sync.request(for: journal).changes
                == (phoneWins
                    ? [Samples.change("z-gift", Samples.gift("Phone's", from: "person-0", to: "person-1"), at: 1_000)] : []))
    }

    // MARK: - The same name

    @Test func anAgentsDuplicateOfAPersonIsThatPerson() {
        var sync = synced()
        let edits = answer(
            &sync,
            JournalSyncResponse(
                cursor: 6,
                changes: [
                    Samples.change("anna-2", Samples.person(" ANNA ")), Samples.change("tea", Samples.gift("Tea", from: "anna-2"))
                ], selfPersonID: "anna-2"),
            in: Samples.journal)
        #expect(edits.changes == [Samples.change("tea", Samples.gift("Tea", from: "anna"))])
        #expect(edits.selfPersonID == nil)

        var after = Samples.journal
        after.records["tea"] = Samples.gift("Tea", from: "anna")
        sync.note(after, at: date(80))
        let next = sync.request(for: after)
        #expect(
            next.changes == [
                Samples.change("tea", Samples.gift("Tea", from: "anna"), at: 80), Samples.deletion("anna-2", .person, at: 80)
            ])
        #expect(next.selfPersonID == .some("anna"))
    }

    @Test func aGiftBetweenAPersonAndTheirDuplicateIsNotStored() {
        var sync = synced()
        let edits = answer(
            &sync,
            JournalSyncResponse(
                cursor: 6,
                changes: [
                    Samples.change("anna-2", Samples.person("anna")),
                    Samples.change("self-gift", Samples.gift(from: "anna", to: "anna-2")),
                    Samples.change("stray", Samples.gift(from: "anna", to: "nobody"))
                ], selfPersonID: "anna"),
            in: Samples.journal)
        #expect(edits.isEmpty)
        sync.note(Samples.journal, at: date(80))
        #expect(sync.request(for: Samples.journal).changes.map(\.id) == ["self-gift", "stray", "anna-2"])
    }

    @Test func aPersonRenamedToATakenNameKeepsTheOldName() {
        var sync = synced()
        let edits = answer(
            &sync,
            JournalSyncResponse(
                cursor: 6,
                changes: [
                    Samples.change("boris", Samples.person("anna")),
                    Samples.change("tea", Samples.gift("Tea", from: "boris", to: "anna"))
                ], selfPersonID: "anna"),
            in: Samples.journal)
        #expect(edits.changes.map(\.id) == ["tea"])
        var after = Samples.journal
        after.records["tea"] = Samples.gift("Tea", from: "boris", to: "anna")
        sync.note(after, at: date(80))
        #expect(sync.request(for: after).changes == [Samples.change("boris", Samples.person("Boris"), at: 80)])
    }

    @Test(arguments: [false, true])
    func aNameKeptAfterARefusedRenameStaysTaken(reversed: Bool) {
        let journal = JournalSnapshot(records: [
            "anna": Samples.person("Anna"), "boris": Samples.person("Boris"), "vera": Samples.person("Vera")
        ])
        var sync = synced(journal)
        // Boris can't become a second Anna, so Vera can't become Boris, and the new Vera is the one here.
        var changes = [
            Samples.change("boris", Samples.person("Anna")), Samples.change("vera", Samples.person("Boris")),
            Samples.change("vera-2", Samples.person("Vera"))
        ]
        if reversed { changes.reverse() }
        #expect(answer(&sync, JournalSyncResponse(cursor: 6, changes: changes), in: journal).isEmpty)
    }

    @Test func twoPeopleCanSwapNames() {
        var sync = synced()
        let edits = answer(
            &sync,
            JournalSyncResponse(
                cursor: 6,
                changes: [Samples.change("anna", Samples.person("Boris")), Samples.change("boris", Samples.person("Anna"))],
                selfPersonID: "anna"),
            in: Samples.journal)
        #expect(edits.changes.count == 2)
    }

    // MARK: - Storage

    @Test func theStateSurvivesBeingStored() throws {
        var sync = synced()
        var journal = Samples.journal
        journal.records["book"] = nil
        journal.records["boris"] = Samples.person("Bob", colorHex: nil)
        sync.note(journal, at: date(77))
        let restored = try JSONDecoder().decode(JournalSync.self, from: JSONEncoder().encode(sync))
        #expect(restored == sync)
        #expect(restored.request(for: journal) == sync.request(for: journal))
    }
}

struct JournalRecordTests {
    private static let zones = [
        TimeZone(identifier: "Pacific/Kiritimati")!, TimeZone(identifier: "Pacific/Pago_Pago")!, TimeZone(identifier: "Africa/Cairo")!
    ]

    private func gift(date: Date, name: String = "Book") -> Gift {
        Gift(
            id: "book", emoji: "📚", name: name, giverID: "anna", recipientID: "boris", paidByYou: true, occasion: "Birthday",
            date: date, value: 20, currency: .rub, createdAt: Date(timeIntervalSince1970: 1_780_000_000.123_4),
            emojiPickedByUser: true, lastSavedAt: Date(timeIntervalSince1970: 1_780_000_001.5))
    }

    private func calendar(_ zone: TimeZone) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        return calendar
    }

    @Test(arguments: zones) func aDateIsTheLocalDayAndComesBackAsItsStart(zone: TimeZone) throws {
        let noon = try #require(calendar(zone).date(from: DateComponents(year: 2026, month: 4, day: 24, hour: 12)))
        let record = JournalRecord.Gift(gift(date: noon), timeZone: zone)
        #expect(record.date == "2026-04-24")
        let restored = try #require(record.gift(id: "book", emoji: "📚", replacing: nil, timeZone: zone))
        #expect(restored.date == calendar(zone).startOfDay(for: noon))
        #expect(JournalRecord.Gift(restored, timeZone: zone) == record)
    }

    @Test func theLongestRecordsFitInOneRequest() throws {
        let changes = (0..<JournalSync.maximumChanges).map { index in
            var record = JournalRecord.Gift(gift(date: Date(timeIntervalSince1970: 1_780_000_000)))
            record.name = String(repeating: "漢", count: JournalText.maximumLength)
            record.occasion = record.name
            return JournalSamples.change("\(UUID().uuidString)-\(index)", .gift(record), at: 1_780_000_000_000)
        }
        #expect(try JSONEncoder().encode(JournalSyncRequest(cursor: 1, changes: changes)).count < 1_000_000)
    }

    @Test func theWireFormatIsTheServers() throws {
        let zone = Self.zones[2]
        let day = try #require(calendar(zone).date(from: DateComponents(year: 2026, month: 1, day: 5)))
        let change = JournalChange(
            id: "book", kind: .gift, record: .gift(JournalRecord.Gift(gift(date: day), timeZone: zone)), modifiedAt: 7)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        #expect(
            String(decoding: try encoder.encode(change), as: UTF8.self) == """
                {"data":{"createdAt":1780000000123,"currency":"RUB","date":"2026-01-05","emoji":"📚","emojiPickedByUser":true,\
                "giverId":"anna","lastSavedAt":1780000001500,"name":"Book","occasion":"Birthday","paidByYou":true,\
                "recipientId":"boris","value":20},"id":"book","modifiedAt":7,"type":"gift"}
                """)
        #expect(try JSONDecoder().decode(JournalChange.self, from: encoder.encode(change)) == change)

        let answer = #"{"cursor":3,"changes":[{"id":"p","type":"person","data":null,"modifiedAt":9}],"selfPersonId":null}"#
        #expect(
            try JSONDecoder().decode(JournalSyncResponse.self, from: Data(answer.utf8))
                == JournalSyncResponse(cursor: 3, changes: [JournalSamples.deletion("p", .person, at: 9)]))
    }

    @Test func aLongNameIsCutOnlyOnTheWire() throws {
        let long = String(repeating: "👨‍👩‍👧", count: 300)
        let old = gift(date: Date(timeIntervalSince1970: 1_780_000_000), name: long)
        var record = JournalRecord.Gift(old)
        #expect(record.name.utf16.count <= 2_000)
        #expect(long.hasPrefix(record.name) && record.name.count == 250)

        // An agent changed only the price: everything the record holds less exactly stays as it was.
        record.value = 35
        let changed = try #require(record.gift(id: "book", emoji: "📚", replacing: old))
        var expected = old
        expected.value = 35
        #expect(changed == expected)
        record.name = "Atlas"
        #expect(record.gift(id: "book", emoji: "📚", replacing: old)?.name == "Atlas")
    }
}
