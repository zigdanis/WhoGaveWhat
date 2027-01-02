import Foundation

/// A day and month without a year.
struct Birthday: Hashable, Sendable {
    let month: Int
    let day: Int

    private static let calendar = Calendar(identifier: .gregorian)

    init?(month: Int, day: Int) {
        guard (1...12).contains(month), (1...Self.days(inMonth: month)).contains(day) else { return nil }
        self.month = month
        self.day = day
    }

    /// Reads `code`.
    init?(code: String) {
        let parts = code.split(separator: "-").map { Int($0) }
        guard parts.count == 2, let month = parts[0], let day = parts[1] else { return nil }
        self.init(month: month, day: day)
    }

    static func on(_ date: Date) -> Birthday? {
        let parts = calendar.dateComponents([.month, .day], from: date)
        return parts.month.flatMap { month in parts.day.flatMap { Birthday(month: month, day: $0) } }
    }

    /// "05-12" for May 12, as the store and the backup keep it.
    var code: String { String(format: "%02d-%02d", month, day) }

    /// February has 29 days.
    static func days(inMonth month: Int) -> Int {
        switch month {
        case 2: 29
        case 4, 6, 9, 11: 30
        default: 31
        }
    }

    /// Whole days until the next birthday, 0 on the day itself. February 29 falls on March 1 in a common year.
    func daysLeft(from today: Date) -> Int {
        let calendar = Self.calendar
        let today = calendar.startOfDay(for: today)
        let year = calendar.component(.year, from: today)
        return [year, year + 1].lazy
            .compactMap { calendar.date(from: DateComponents(year: $0, month: month, day: day)) }
            .compactMap { calendar.dateComponents([.day], from: today, to: $0).day }
            .first { $0 >= 0 } ?? 0
    }

    /// "May 12".
    func label(locale: Locale = .current) -> String {
        let date = Self.calendar.date(from: DateComponents(year: 2000, month: month, day: day, hour: 12)) ?? Date()
        return date.formatted(.dateTime.day().month(.wide).locale(locale))
    }

    /// "in 25 days", "tomorrow", "today".
    func countdown(from today: Date, locale: Locale = .current) -> String {
        let formatter = RelativeDateTimeFormatter()
        formatter.dateTimeStyle = .named
        formatter.locale = locale
        return formatter.localizedString(from: DateComponents(day: daysLeft(from: today)))
    }
}

extension Collection where Element == Person {
    /// The people with a birthday other than `selfID`, the nearest birthday first.
    func upcomingBirthdays(from today: Date, excluding selfID: String?) -> [(person: Person, birthday: Birthday, daysLeft: Int)] {
        compactMap { person in
            guard person.id != selfID, let birthday = person.birthday else { return nil }
            return (person, birthday, birthday.daysLeft(from: today))
        }
        .sorted { ($0.daysLeft, $0.person.name) < ($1.daysLeft, $1.person.name) }
    }
}
