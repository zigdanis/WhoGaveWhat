import Foundation

/// A person or a gift as the phone and the server exchange it (`journal-worker/README.md` has the contract):
/// without the photo, the birthday and the place in the People list, the date as a calendar day, times in whole
/// milliseconds.
/// Two records that are equal here need no sync, whatever finer detail the phone keeps.
enum JournalRecord: Codable, Equatable, Sendable {
    case person(Person)
    case gift(Gift)

    enum Kind: String, Codable, Sendable {
        case person
        case gift
    }

    struct Person: Codable, Equatable, Sendable {
        var name: String
        /// Nil for a person an agent added, until the app picks a color.
        var colorHex: Int?
    }

    struct Gift: Codable, Equatable, Sendable {
        var name: String
        /// Nil while the app has not picked an icon for the name.
        var emoji: String?
        var emojiPickedByUser: Bool
        var giverId: String
        var recipientId: String
        var paidByYou: Bool
        var occasion: String
        /// `YYYY-MM-DD`.
        var date: String
        var value: Double
        var currency: SupportedCurrency
        var createdAt: Int64
        var lastSavedAt: Int64?
    }

    var kind: Kind {
        switch self {
        case .person: .person
        case .gift: .gift
        }
    }

    /// When the person last saved this gift, in milliseconds; nil for people, who have no such time.
    var lastSavedAt: Int64? {
        guard case .gift(let gift) = self else { return nil }
        return gift.lastSavedAt ?? gift.createdAt
    }
}

/// One record that changed, as a sync sends and receives it.
struct JournalChange: Equatable, Sendable {
    let id: String
    let kind: JournalRecord.Kind
    /// Nil when the record was deleted.
    let record: JournalRecord?
    /// Milliseconds since 1970.
    let modifiedAt: Int64
}

extension JournalChange: Codable {
    private enum CodingKeys: String, CodingKey {
        case id, type, data, modifiedAt
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        kind = try container.decode(JournalRecord.Kind.self, forKey: .type)
        record =
            switch kind {
            case .person: try container.decodeIfPresent(JournalRecord.Person.self, forKey: .data).map(JournalRecord.person)
            case .gift: try container.decodeIfPresent(JournalRecord.Gift.self, forKey: .data).map(JournalRecord.gift)
            }
        modifiedAt = try container.decode(Int64.self, forKey: .modifiedAt)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(kind, forKey: .type)
        switch record {
        case .person(let person): try container.encode(person, forKey: .data)
        case .gift(let gift): try container.encode(gift, forKey: .data)
        case nil: break
        }
        try container.encode(modifiedAt, forKey: .modifiedAt)
    }
}

// MARK: - From and to the journal

extension JournalRecord.Person {
    init(_ person: Person) {
        name = JournalText.fitted(person.name)
        colorHex = Int(bitPattern: person.colorHex)
    }
}

extension JournalRecord.Gift {
    init(_ gift: Gift, timeZone: TimeZone = .current) {
        name = JournalText.fitted(gift.name)
        emoji = gift.emoji
        emojiPickedByUser = gift.emojiPickedByUser
        giverId = gift.giverID
        recipientId = gift.recipientID
        paidByYou = gift.paidByYou
        occasion = JournalText.fitted(gift.occasion)
        date = JournalDay.text(for: gift.date, in: timeZone)
        value = gift.value
        currency = gift.currency
        createdAt = gift.createdAt.milliseconds
        lastSavedAt = gift.lastSavedAt?.milliseconds
    }

    /// The gift to store for this record instead of `old`, or nil when its date is not a day. Where the record says the
    /// same as the old gift, the old value stays: it may be longer or more exact than a record can hold.
    func gift(id: String, emoji: String, replacing old: Gift?, timeZone: TimeZone = .current) -> Gift? {
        guard let day = JournalDay.date(from: date, in: timeZone) else { return nil }
        let known = old.map { JournalRecord.Gift($0, timeZone: timeZone) }
        func stored<Value>(_ field: KeyPath<Gift, Value>, if isSame: Bool, else new: Value) -> Value {
            isSame ? old?[keyPath: field] ?? new : new
        }
        return Gift(
            id: id,
            emoji: emoji,
            name: stored(\.name, if: known?.name == name, else: name),
            giverID: giverId,
            recipientID: recipientId,
            paidByYou: paidByYou,
            occasion: stored(\.occasion, if: known?.occasion == occasion, else: occasion),
            date: stored(\.date, if: known?.date == date, else: day),
            value: value,
            currency: currency,
            createdAt: stored(\.createdAt, if: known?.createdAt == createdAt, else: Date(milliseconds: createdAt)),
            emojiPickedByUser: emojiPickedByUser,
            lastSavedAt: stored(
                \.lastSavedAt, if: known?.lastSavedAt == lastSavedAt, else: lastSavedAt.map(Date.init(milliseconds:))))
    }
}

/// The longest name or occasion the server takes.
enum JournalText {
    static let maximumLength = 2_000

    /// The beginning of `text` that fits, without splitting a character.
    static func fitted(_ text: String) -> String {
        guard text.utf16.count > maximumLength else { return text }
        var length = 0
        return String(
            text.prefix { character in
                length += character.utf16.count
                return length <= maximumLength
            })
    }
}

/// A gift's calendar day as `YYYY-MM-DD`, in the Gregorian calendar whatever calendar the phone uses.
enum JournalDay {
    static func text(for date: Date, in timeZone: TimeZone) -> String {
        let day = calendar(in: timeZone).dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", day.year ?? 0, day.month ?? 0, day.day ?? 0)
    }

    /// The start of that day.
    static func date(from text: String, in timeZone: TimeZone) -> Date? {
        let parts = text.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        let calendar = calendar(in: timeZone)
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
            .map(calendar.startOfDay)
    }

    static func isStart(_ date: Date, in timeZone: TimeZone) -> Bool {
        calendar(in: timeZone).startOfDay(for: date) == date
    }

    private static func calendar(in timeZone: TimeZone) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar
    }
}

extension Date {
    var milliseconds: Int64 { Int64((timeIntervalSince1970 * 1_000).rounded()) }

    init(milliseconds: Int64) {
        self.init(timeIntervalSince1970: Double(milliseconds) / 1_000)
    }
}
