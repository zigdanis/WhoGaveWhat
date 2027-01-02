import SwiftUI

/// A green card for everyone whose birthday is at most ten days away, with the last gift each way as a hint for
/// the next one.
struct BirthdayCards: View {
    private static let daysAhead = 10

    let composition: AppComposition

    var body: some View {
        let data = composition.data
        let upcoming = data.people
            .upcomingBirthdays(from: composition.today, excluding: data.selfPersonID)
            .filter { $0.daysLeft <= Self.daysAhead }
        ForEach(upcoming, id: \.person.id) { person, birthday, _ in
            let gifts = lastGifts(with: person)
            PushButton(value: person.id) {
                header(person, birthday)
                    .background(Color.receivedTint, in: CardFragment(roundsTop: true, roundsBottom: gifts.isEmpty))
                    .padding(.bottom, gifts.isEmpty ? 12 : 0)
            }
            .accessibilityIdentifier("home.birthday.\(person.id)")
            .plainListRow()
            ForEach(gifts, id: \.gift.id) { title, gift in
                let isFirst = gift.id == gifts.first?.gift.id
                let isLast = gift.id == gifts.last?.gift.id
                PushButton(value: gift) {
                    VStack(spacing: 0) {
                        lastGift(title, gift)
                        if !isLast { RowDivider().padding(.leading, 62) }
                    }
                    .background(Color.surface, in: CardFragment(roundsTop: isFirst, roundsBottom: isLast))
                    .padding(.horizontal, 12)
                    .padding(.bottom, isLast ? 12 : 0)
                    .background(Color.receivedTint, in: CardFragment(roundsTop: false, roundsBottom: isLast))
                    .padding(.bottom, isLast ? 12 : 0)
                }
                .plainListRow()
            }
        }
    }

    private func lastGifts(with person: Person) -> [(title: LocalizedStringKey, gift: Gift)] {
        guard let selfID = composition.data.selfPerson?.id else { return [] }
        let gifts = composition.data.gifts.sorted(by: Gift.newestFirst)
        let given = gifts.first { $0.giverID == selfID && $0.recipientID == person.id }
        let received = gifts.first { $0.giverID == person.id && $0.recipientID == selfID }
        return [given.map { ("You gave", $0) }, received.map { ("You got", $0) }].compactMap { $0 }
    }

    private func header(_ person: Person, _ birthday: Birthday) -> some View {
        HStack(spacing: 12) {
            AvatarView(person: person, size: .regular)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    name(person).fixedSize()
                    Spacer(minLength: 0)
                    date(birthday, alignment: .trailing).fixedSize()
                }
                VStack(alignment: .leading, spacing: 4) {
                    name(person)
                    date(birthday, alignment: .leading)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(14)
        .contentShape(Rectangle())
    }

    private func name(_ person: Person) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Birthday soon")
                .font(Font.app(13, .semibold)).foregroundStyle(Color.brand)
            Text(person.name)
                .font(Font.app(18, .bold)).foregroundStyle(Color.textPrimary)
        }
    }

    private func date(_ birthday: Birthday, alignment: HorizontalAlignment) -> some View {
        VStack(alignment: alignment, spacing: 2) {
            Text(birthday.label())
                .font(Font.app(15, .semibold)).foregroundStyle(Color.textPrimary)
            Text(birthday.countdown(from: composition.today))
                .font(Font.app(13, .semibold)).foregroundStyle(Color.brand)
        }
    }

    private func lastGift(_ title: LocalizedStringKey, _ gift: Gift) -> some View {
        HStack(spacing: 10) {
            GiftSquare(emoji: gift.emoji, tint: Color.fillTrack, size: 38, fontSize: 20)
            VStack(alignment: .leading, spacing: 2) {
                Text("\(Text(title)) · \(gift.date.giftShortLabel())")
                    .font(Font.app(13, .regular)).foregroundStyle(Color.textSecondary)
                Text(gift.name)
                    .font(Font.app(16, .semibold)).foregroundStyle(Color.textPrimary)
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(formattedCurrency(gift.value, code: gift.currency.code))
                .font(Font.app(16, .semibold, rounded: true)).foregroundStyle(Color.textPrimary)
                .fixedSize()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .contentShape(Rectangle())
    }
}
