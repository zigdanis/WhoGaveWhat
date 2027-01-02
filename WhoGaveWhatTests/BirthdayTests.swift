import Foundation
import Testing
@testable import WhoGaveWhat

struct BirthdayTests {
    private func day(_ year: Int, _ month: Int, _ day: Int) -> Date {
        Calendar(identifier: .gregorian).date(from: DateComponents(year: year, month: month, day: day, hour: 15))!
    }

    @Test func acceptsOnlyRealDays() {
        #expect(Birthday(month: 2, day: 29) != nil)
        #expect(Birthday(month: 2, day: 30) == nil)
        #expect(Birthday(month: 4, day: 31) == nil)
        #expect(Birthday(month: 13, day: 1) == nil)
        #expect(Birthday(month: 1, day: 0) == nil)
    }

    @Test func codeRoundTripsAndRefusesDamage() {
        #expect(Birthday(month: 5, day: 12)?.code == "05-12")
        #expect(Birthday(code: "05-12") == Birthday(month: 5, day: 12))
        for damaged in ["", "05", "05-40", "may-12", "2020-05-12"] {
            #expect(Birthday(code: damaged) == nil)
        }
    }

    @Test func daysLeftCountsToTheNextBirthday() throws {
        let birthday = try #require(Birthday(month: 1, day: 3))
        #expect(birthday.daysLeft(from: day(2026, 1, 3)) == 0)
        #expect(birthday.daysLeft(from: day(2026, 1, 2)) == 1)
        #expect(birthday.daysLeft(from: day(2026, 12, 31)) == 3)
        #expect(birthday.daysLeft(from: day(2026, 1, 4)) == 364)
    }

    @Test func leapDayFallsOnMarchFirstInACommonYear() throws {
        let birthday = try #require(Birthday(month: 2, day: 29))
        #expect(birthday.daysLeft(from: day(2027, 2, 28)) == 1)
        #expect(birthday.daysLeft(from: day(2027, 3, 1)) == 0)
        #expect(birthday.daysLeft(from: day(2028, 2, 28)) == 1)
        #expect(birthday.daysLeft(from: day(2028, 2, 29)) == 0)
    }

    @Test func textFollowsTheLanguage() throws {
        let birthday = try #require(Birthday(month: 5, day: 12))
        let russian = Locale(identifier: "ru_RU")
        #expect(birthday.label(locale: russian) == "12 мая")
        #expect(birthday.label(locale: Locale(identifier: "en_US@calendar=islamic")) == "May 12")
        #expect(Birthday.monthNames(locale: Locale(identifier: "en_US@calendar=hebrew")).first == "January")
        #expect(birthday.countdown(from: day(2026, 5, 12), locale: russian) == "сегодня")
        #expect(birthday.countdown(from: day(2026, 5, 11), locale: russian) == "завтра")
        #expect(birthday.countdown(from: day(2026, 5, 8), locale: russian) == "через 4 дня")
    }

    @Test func upcomingListsTheNearestFirstWithoutYou() {
        func person(_ id: String, _ birthday: Birthday?) -> Person {
            Person(id: id, name: id, colorHex: 0, birthday: birthday)
        }
        let people = [
            person("me", Birthday(month: 6, day: 1)), person("late", Birthday(month: 5, day: 30)),
            person("none", nil), person("soon", Birthday(month: 6, day: 2))
        ]
        let upcoming = people.upcomingBirthdays(from: day(2026, 6, 1), excluding: "me")
        #expect(upcoming.map(\.person.id) == ["soon", "late"])
        #expect(upcoming.map(\.daysLeft) == [1, 363])
    }
}

struct GiftDayTests {
    @Test func giftsGroupByDayAndOccasion() {
        func gift(_ id: String, _ occasion: String, daysAgo: Int) -> Gift {
            let date = Calendar.current.date(byAdding: .day, value: -daysAgo, to: AppDate.today)!
            return Gift(
                id: id, emoji: "🎁", name: id, giverID: "a", recipientID: "b", paidByYou: false, occasion: occasion,
                date: date, value: 1, currency: .usd, createdAt: date)
        }
        let days = GiftDay.days(of: [
            gift("1", "Birthday", daysAgo: 0), gift("2", "", daysAgo: 0), gift("3", "Birthday", daysAgo: 0),
            gift("4", "Birthday", daysAgo: 1)
        ])
        #expect(days.map { $0.gifts.map(\.id) } == [["1", "3"], ["2"], ["4"]])
        #expect(days.map(\.startsDate) == [true, false, true])
        #expect(Set(days.map(\.id)).count == 3)
    }
}
