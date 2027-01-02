import SwiftUI

/// A person: their birthday, what they received and gave in all, what you already gave them, and every gift or
/// everyone they exchanged gifts with.
struct PersonDetailView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let entityId: String
    let composition: AppComposition
    @State private var section = Section.gifts
    @State private var isEditing = false
    /// Set once this screen is on its way out, so it pops only once.
    @State private var isLeaving = false

    private enum Section: String {
        case gifts, people
    }

    var body: some View {
        let data = composition.data
        let person = data.people.first { $0.id == entityId }
        let history = PersonGiftHistory(personID: entityId, gifts: data.gifts)
        let isSelf = data.isSelf(entityId)

        List {
            if data.isLoadFailing {
                LoadFailedListSection { composition.reloadData() }
            }
            if let person {
                hero(person)
                    .padding(.bottom, 20)
                    .plainListRow()
                if history.all.isEmpty {
                    Text("No gifts yet")
                        .font(Font.app(15, .regular)).foregroundStyle(Color.textSecondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 30)
                        .plainListRow()
                } else {
                    totals(history)
                        .padding(.bottom, 20)
                        .plainListRow()
                    alreadyGiven(history)
                    Segmented(
                        options: [
                            .init(key: Section.gifts.rawValue, label: "Gifts"),
                            .init(key: Section.people.rawValue, label: "People")
                        ], selected: section.rawValue
                    ) { key in
                        withAnimation(.easeOut(duration: 0.18)) { section = Section(rawValue: key) ?? .gifts }
                    }
                    .padding(.bottom, 10)
                    .plainListRow()
                    switch section {
                    case .gifts: gifts(history)
                    case .people: people
                    }
                }
            }
        }
        .plainCardList()
        .navigationTitle(person?.name ?? "")
        .navigationBarTitleDisplayMode(.inline)
        // The avatar and name below say it; the title still names the back button's menu.
        .toolbar(removing: .title)
        .addGiftToolbarAction(router: composition.router)
        .onAppear { composition.router.visiblePersonID = entityId }
        .onDisappear {
            if composition.router.visiblePersonID == entityId { composition.router.visiblePersonID = nil }
        }
        .onAppear { composition.analytics.track(.personDetailViewed(isSelf: isSelf, giftsCount: history.all.count)) }
        // The person was deleted elsewhere, for example from People while this screen sat in Home's stack.
        // Only a current snapshot can say so; after a failed load the screen stays with its retry card.
        .onChange(of: isMissingFromCurrentSnapshot, initial: true) { _, isMissing in
            guard isMissing, !isLeaving else { return }
            isLeaving = true
            dismiss()
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    isEditing = true
                } label: {
                    Label("Edit person", systemImage: "pencil")
                        .font(.system(size: 17, weight: .semibold))
                }
                .tint(Color.brand)
                .accessibilityIdentifier("person-detail.edit")
            }
        }
        .sheet(isPresented: $isEditing) {
            if let person { editor(person, giftsCount: history.all.count) }
        }
    }

    private var isMissingFromCurrentSnapshot: Bool {
        let data = composition.data
        return data.hasLoadedSnapshot && !data.isLoadFailing && !data.people.contains { $0.id == entityId }
    }

    // MARK: Header

    private func hero(_ person: Person) -> some View {
        VStack(spacing: 4) {
            AvatarView(person: person, size: .large)
                .padding(.bottom, 6)
                .accessibilityHidden(true)
            HStack(spacing: 8) {
                Text(person.name)
                    .font(Font.app(26, .bold)).foregroundStyle(Color.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("person-detail.name")
                if composition.data.isSelf(person.id) { YouBadge() }
            }
            if let birthday = person.birthday {
                let countdown = Text(birthday.countdown(from: composition.today))
                    .fontWeight(.semibold).foregroundStyle(Color.brand)
                Text("Birthday \(birthday.label()) · \(countdown)")
                    .font(Font.app(14, .regular)).foregroundStyle(Color.textSecondary)
            }
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity)
    }

    private func totals(_ history: PersonGiftHistory) -> some View {
        let received = history.received.totals
        let given = history.given.totals
        let layout =
            dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
            : AnyLayout(HStackLayout(alignment: .top, spacing: 12))
        return Card {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline) {
                    Text("All gifts")
                        .font(Font.app(16, .semibold)).foregroundStyle(Color.textPrimary)
                    Spacer(minLength: 8)
                    Text("all time")
                        .font(Font.app(14, .regular)).foregroundStyle(Color.textSecondary)
                }
                layout {
                    total(.received, amounts: received, count: history.received.count)
                    total(.given, amounts: given, count: history.given.count)
                }
                if let values = CurrencyAmounts.comparable(received, given) {
                    PairBar(
                        first: values.0, second: values.1, firstColor: Color.received, secondColor: Color.given,
                        height: 8)
                    verdict(received - given)
                        .font(Font.app(15, .semibold)).foregroundStyle(Color.textPrimary)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func total(_ direction: GiftDirection, amounts: CurrencyAmounts, count: Int) -> some View {
        let appearance = direction.appearance
        return VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 5) {
                Text(appearance.arrow).accessibilityHidden(true)
                if let label = appearance.label { Text(label) }
            }
            .font(Font.app(14, .semibold))
            AmountsText(amounts: amounts, preferred: composition.defaultCurrency)
                .font(Font.app(22, .bold, rounded: true))
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Text(verbatim: LocalizedCount.gifts(count))
                .font(Font.app(13, .regular)).foregroundStyle(Color.textSecondary)
        }
        .foregroundStyle(appearance.main)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func verdict(_ net: CurrencyAmounts) -> Text {
        guard let currency = net.nonZeroCurrencies.first else { return Text("Received and given equally") }
        let amount = formattedCurrency(abs(net[currency]), code: currency.code)
        return net[currency] > 0 ? Text("Received \(amount) more") : Text("Given \(amount) more")
    }

    /// What you gave this person, so the next gift is not the same one.
    @ViewBuilder
    private func alreadyGiven(_ history: PersonGiftHistory) -> some View {
        let gifts = history.received.filter { composition.data.isSelf($0.giverID) }
        if !gifts.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("You already gave")
                    .font(Font.app(14, .semibold)).foregroundStyle(Color.textSecondary)
                    .padding(.horizontal, 20)
                    .accessibilityAddTraits(.isHeader)
                ScrollView(.horizontal) {
                    HStack(spacing: 8) {
                        ForEach(gifts) { gift in
                            PushButton(value: gift) { chip(gift) }
                        }
                    }
                    .padding(.horizontal, 16)
                }
                .scrollIndicators(.hidden)
            }
            .padding(.bottom, 16)
            .listRowInsets(EdgeInsets())
            .plainListRow()
        }
    }

    private func chip(_ gift: Gift) -> some View {
        HStack(spacing: 7) {
            GiftIconText(icon: gift.emoji, size: 17)
            Text(gift.name)
                .font(Font.app(15, .semibold)).foregroundStyle(Color.textPrimary)
            Text(gift.date, format: .dateTime.year())
                .font(Font.app(14, .regular)).foregroundStyle(Color.textSecondary)
        }
        .lineLimit(1)
        .padding(.horizontal, 12)
        .frame(minHeight: 44)
        .background(Capsule().fill(Color.surface))
        .contentShape(Capsule())
    }

    // MARK: Gifts and people

    private func gifts(_ history: PersonGiftHistory) -> some View {
        ForEach(composition.buildInsights.availableYears(gifts: history.all), id: \.self) { year in
            let gifts = composition.buildInsights.gifts(history.all, in: year)
            GiftGroupHeader(title: String(year)) {
                Text(verbatim: LocalizedCount.gifts(gifts.count))
            }
            ForEach(GiftDay.days(of: gifts)) { day in
                GiftDayRows(day: day, caption: .month, viewpointID: entityId, deletionSource: .personDetail, composition: composition)
            }
        }
    }

    private var people: some View {
        let all = composition.buildInsights.balances(
            gifts: composition.data.gifts, people: composition.data.people, relativeTo: entityId, year: nil
        )
        let balances = all.filter { composition.data.isSelf($0.id) } + all.filter { !composition.data.isSelf($0.id) }
        return ForEach(balances) { balance in
            let isFirst = balance.id == balances.first?.id
            let isLast = balance.id == balances.last?.id
            PushButton(value: balance.id) {
                VStack(spacing: 0) {
                    ExchangeRow(
                        person: balance.person, isSelf: composition.data.isSelf(balance.id),
                        received: balance.receivedValue, given: balance.givenValue,
                        preferredCurrency: composition.defaultCurrency
                    )
                    .padding(.horizontal, 14)
                    if !isLast { RowDivider().padding(.leading, 70) }
                }
                .background(Color.surface, in: CardFragment(roundsTop: isFirst, roundsBottom: isLast))
                .padding(.bottom, isLast ? 16 : 0)
            }
            .plainListRow()
        }
    }

    // MARK: Editor

    private func editor(_ person: Person, giftsCount: Int) -> some View {
        PersonEditorSheet(
            title: "Edit person",
            initialDraft: PersonDraft(
                name: person.name, imageData: person.imageData, birthday: person.birthday,
                isSelf: composition.data.isSelf(person.id)),
            deleteConfirmationMessage: PersonDeletionText.message(name: person.name, giftsCount: giftsCount),
            onCancel: { isEditing = false },
            onSave: { draft in
                try composition.updatePerson(id: entityId, draft)
                isEditing = false
            },
            onDelete: {
                // A failed deletion keeps this screen and the editor, which shows the error.
                let result = composition.deletePerson(id: entityId, source: .personEditor)
                if result == .deleted, !isLeaving {
                    isLeaving = true
                    dismiss()
                }
                return result
            }
        )
    }
}
