import Foundation

/// The people, the gifts and "me" at one moment, in the form they are compared and sent in.
struct JournalSnapshot: Equatable, Sendable {
    /// People and gifts by ID; the two never share one.
    var records: [String: JournalRecord]
    var selfPersonID: String?
    /// The moments behind the gifts' days.
    var giftDates: [String: Date]
    /// Gifts whose moment is midnight in the phone's time zone, as the date picker stores it. Their day is certain.
    var giftsDatedHere: Set<String> = []

    init(records: [String: JournalRecord] = [:], selfPersonID: String? = nil, giftDates: [String: Date] = [:]) {
        self.records = records
        self.selfPersonID = selfPersonID
        self.giftDates = giftDates
    }

    init(people: [Person], gifts: [Gift], selfPersonID: String?, timeZone: TimeZone = .current) {
        records = Dictionary(
            people.map { ($0.id, .person(JournalRecord.Person($0))) }
                + gifts.map { ($0.id, .gift(JournalRecord.Gift($0, timeZone: timeZone))) },
            uniquingKeysWith: { first, _ in first })
        self.selfPersonID = selfPersonID
        giftDates = Dictionary(gifts.map { ($0.id, $0.date) }, uniquingKeysWith: { first, _ in first })
        giftsDatedHere = Set(gifts.filter { JournalDay.isStart($0.date, in: timeZone) }.map(\.id))
    }
}

struct JournalSyncRequest: Equatable, Encodable {
    var cursor: Int
    var changes: [JournalChange]
    /// Who "me" is now; `.some(nil)` means nobody and nil leaves it out, because it has not changed.
    var selfPersonID: String??

    private enum CodingKeys: String, CodingKey {
        case cursor, changes
        case selfPersonID = "selfPersonId"
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(cursor, forKey: .cursor)
        try container.encode(changes, forKey: .changes)
        if let selfPersonID { try container.encode(selfPersonID, forKey: .selfPersonID) }
    }
}

struct JournalSyncResponse: Equatable, Decodable {
    var cursor: Int
    var changes: [JournalChange]
    var selfPersonID: String?

    private enum CodingKeys: String, CodingKey {
        case cursor, changes
        case selfPersonID = "selfPersonId"
    }
}

/// What a response changes in the journal.
struct JournalEdits: Equatable {
    /// In the server's order. Gifts name people by the IDs they have on the phone.
    var changes: [JournalChange] = []
    /// The new "me"; `.some(nil)` means nobody and nil leaves it alone.
    var selfPersonID: String??

    var isEmpty: Bool { changes.isEmpty && selfPersonID == nil }
    var deletesRecords: Bool { changes.contains { $0.record == nil } }
}

/// Decides what a sync sends and what its answer changes. It remembers the last state the phone and the server agreed
/// on; whatever differs from it in the journal is a pending change, so nothing else in the app has to report its writes.
/// It does no I/O: `AgentAccessService` stores it, sends its requests and applies its edits.
struct JournalSync: Codable, Equatable {
    /// So many of the longest records still fit in the largest request the server takes.
    static let maximumChanges = 75

    private struct GiftDay: Codable, Equatable {
        let date: Date
        let day: String
    }

    /// The passkey of the account this state belongs to; every account has exactly one.
    private(set) var passkeyID: Data?
    /// The server's last revision the phone has; 0 right after the first sign-in.
    private(set) var cursor = 0
    /// The records as the server had them at `cursor`, without the deleted ones.
    private(set) var synced: [String: JournalRecord] = [:]
    private(set) var syncedSelfPersonID: String?
    /// The phone's changes the server does not have yet, with the time each was first noticed.
    private(set) var pending: [String: JournalChange] = [:]
    /// The day each gift had when its date was first seen.
    private var giftDays: [String: GiftDay] = [:]

    init(passkeyID: Data? = nil) {
        self.passkeyID = passkeyID
    }

    /// Compares the journal with the synced records, and returns it the way it was compared. A change noticed before
    /// keeps its time, so an edit made offline is sent with the time it was made. Right after the first sign-in there is
    /// nothing to compare with: a gift then counts from when it was last saved and a person from the earliest time, so
    /// what the server has or deleted since wins.
    @discardableResult
    mutating func note(_ journal: JournalSnapshot, at now: Date) -> JournalSnapshot {
        let journal = keepingDays(in: journal)
        var changes: [String: JournalChange] = [:]
        func add(_ id: String, _ kind: JournalRecord.Kind, _ record: JournalRecord?) {
            if let known = pending[id], known.record == record {
                changes[id] = known
            } else {
                let modifiedAt = cursor == 0 ? record?.lastSavedAt ?? 0 : now.milliseconds
                changes[id] = JournalChange(id: id, kind: kind, record: record, modifiedAt: modifiedAt)
            }
        }
        for (id, record) in journal.records where synced[id] != record { add(id, record.kind, record) }
        for (id, record) in synced where journal.records[id] == nil { add(id, record.kind, nil) }
        pending = changes
        return journal
    }

    /// The journal with every gift on the day it had when its date was first seen. The app keeps a moment, and its day
    /// may move when the person travels to another time zone. That is no edit, and must not be sent as one. Back where
    /// the date was picked the day is read again, in case it was first seen on a trip.
    private mutating func keepingDays(in journal: JournalSnapshot) -> JournalSnapshot {
        var journal = journal
        var days: [String: GiftDay] = [:]
        for (id, date) in journal.giftDates {
            guard case .gift(var gift) = journal.records[id] else { continue }
            if let known = giftDays[id], known.date == date, !journal.giftsDatedHere.contains(id) { gift.date = known.day }
            days[id] = GiftDay(date: date, day: gift.date)
            journal.records[id] = .gift(gift)
        }
        giftDays = days
        return journal
    }

    /// Whether the server lacks anything in `journal`, as of the last `note`.
    func hasChanges(in journal: JournalSnapshot) -> Bool {
        !pending.isEmpty || journal.selfPersonID != syncedSelfPersonID
    }

    /// The next part of the pending changes. A gift needs its people on the server, so new and changed people go first.
    /// Deleted people go last, because the server deletes the gifts they still have, and some may have moved to others.
    func request(for journal: JournalSnapshot) -> JournalSyncRequest {
        func order(_ change: JournalChange) -> Int {
            change.kind == .gift ? 1 : change.record == nil ? 2 : 0
        }
        let changes = pending.values.sorted { (order($0), $0.id) < (order($1), $1.id) }.prefix(Self.maximumChanges)
        var request = JournalSyncRequest(cursor: cursor, changes: Array(changes))
        let selfID = journal.selfPersonID
        if selfID != syncedSelfPersonID {
            // The server keeps "me" only for a person it has.
            let isKnown = selfID.map { id in synced[id] != nil || changes.contains { $0.id == id } } ?? true
            if isKnown { request.selfPersonID = .some(selfID) }
        }
        return request
    }

    /// Takes the server's answer to `request` and returns what it changes in the journal. `before` is the journal the
    /// request was made from, as `note` returned it, and `now` the journal the edits will be applied to.
    ///
    /// A record that changed on the phone in between keeps its local version, and so does one whose pending change did
    /// not fit in the request and is later than the server's. Both stay pending for the next request.
    mutating func merge(
        _ response: JournalSyncResponse, to request: JournalSyncRequest, before: JournalSnapshot, now: JournalSnapshot
    ) -> JournalEdits {
        let now = keepingDays(in: now)
        let agreedSelfID = request.selfPersonID ?? syncedSelfPersonID
        cursor = response.cursor
        syncedSelfPersonID = response.selfPersonID

        let sentIDs = Set(request.changes.map(\.id))
        var arrived: [JournalChange] = []
        for change in response.changes {
            synced[change.id] = change.record
            let local = now.records[change.id]
            guard local != change.record, local == before.records[change.id] else { continue }
            if !sentIDs.contains(change.id), let waiting = pending[change.id], waiting.modifiedAt > change.modifiedAt { continue }
            // The day may be the one an agent has just changed, while the moment stays.
            giftDays[change.id] = nil
            arrived.append(change)
        }

        let people = PeopleByName(now, with: arrived)
        var edits = JournalEdits()
        edits.changes = arrived.filter { $0.kind == .person && ($0.record == nil || people.accepted.contains($0.id)) }
        for change in arrived where change.kind == .gift {
            guard case .gift(var gift) = change.record else {
                edits.changes.append(change)
                continue
            }
            // A gift without two different people cannot be stored. The next difference then takes it off the server.
            guard let giver = people.localID(gift.giverId, synced: synced),
                let recipient = people.localID(gift.recipientId, synced: synced), giver != recipient
            else { continue }
            gift.giverId = giver
            gift.recipientId = recipient
            guard now.records[change.id] != .gift(gift) else { continue }
            edits.changes.append(
                JournalChange(id: change.id, kind: .gift, record: .gift(gift), modifiedAt: change.modifiedAt))
        }
        if now.selfPersonID == agreedSelfID {
            let selfID = response.selfPersonID.flatMap { people.localID($0, synced: synced) }
            if selfID != now.selfPersonID { edits.selfPersonID = .some(selfID) }
        }
        return edits
    }
}

/// The people on the phone while a response is merged. Two people with the same name are one person, so the server's
/// duplicate of someone here stands for them.
private struct PeopleByName {
    /// The arrived people whose names are free. Of the others, a new one is the person who has the name here, and a
    /// known one keeps the old name.
    private(set) var accepted: Set<String> = []
    private var ids: Set<String> = []
    private var idByName: [String: String] = [:]

    /// Starts with the people the arrived changes leave alone, so that two people can swap names in one response.
    /// Someone who keeps the old name may be in the way of others, so each of them starts it over.
    init(_ journal: JournalSnapshot, with arrived: [JournalChange]) {
        var changing = Set(arrived.map(\.id))
        var isSettled = false
        while !isSettled {
            isSettled = true
            (accepted, ids, idByName) = ([], [], [:])
            for (id, record) in journal.records where record.kind == .person && !changing.contains(id) {
                _ = add(id, record)
                ids.insert(id)
            }
            for change in arrived where changing.contains(change.id) {
                guard let record = change.record, record.kind == .person else { continue }
                if add(change.id, record) {
                    accepted.insert(change.id)
                } else if journal.records[change.id] != nil {
                    changing.remove(change.id)
                    isSettled = false
                }
            }
        }
    }

    /// Says whether the name was free.
    private mutating func add(_ id: String, _ record: JournalRecord) -> Bool {
        guard case .person(let person) = record else { return false }
        let key = PersonRoster.nameKey(person.name)
        guard idByName[key] == nil else { return false }
        idByName[key] = id
        ids.insert(id)
        return true
    }

    /// The ID on the phone of the person the server calls `id`, or nil when they are not here.
    func localID(_ id: String, synced: [String: JournalRecord]) -> String? {
        if ids.contains(id) { return id }
        guard case .person(let person) = synced[id] else { return nil }
        return idByName[PersonRoster.nameKey(person.name)]
    }
}
