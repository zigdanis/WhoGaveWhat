import SwiftUI

/// The nearest birthdays and everyone you track: you first, then alphabetically, each with what the two of you
/// exchanged. Deleting a person is irreversible and also wipes every gift they gave or received, so it is gated
/// behind a big, hard-to-miss warning.
struct PeopleView: View {
    let composition: AppComposition
    @State private var addMode: PersonAddMode?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        List {
            ScreenHeadingSection(title: "People")
            if composition.data.isLoadFailing {
                LoadFailedListSection { composition.reloadData() }
            }
            if composition.data.showsPeopleWelcome {
                PeopleWelcome(
                    onAddYourself: { addMode = .yourself },
                    onAddSomeoneElse: { addMode = .welcomePerson }
                )
                .welcomeListSection(bottomPadding: 24)
            } else {
                birthdays
                Section {
                    let balances = balancesByPersonID
                    ForEach(sortedPeople) { person in
                        personRow(person, balance: balances[person.id])
                    }
                } header: {
                    if !isEmpty { listHeader("Everyone") }
                }
            }
        }
        .listStyle(.insetGrouped)
        .readableColumn()
        .scrollContentBackground(.hidden)
        .softBottomScrollEdge()
        .background(Color.appBackground)
        .toolbar {
            // The welcome card carries the only add actions until the first person.
            if !isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        composition.haptics.play(.softImpact)
                        addMode = .person
                    } label: {
                        Label("Add person", systemImage: "person.badge.plus")
                    }
                    .tint(Color.brand)
                    .accessibilityIdentifier("people.add-person")
                }
            }
        }
        .sheet(item: $addMode) { mode in
            PersonEditorSheet(
                title: mode == .yourself ? "Add yourself" : "Add person",
                initialDraft: PersonDraft(isSelf: mode == .yourself),
                onCancel: { addMode = nil },
                onSave: { draft in
                    try composition.addPerson(draft, source: mode.source)
                    addMode = nil
                }
            )
        }
        // The first saved person and the last deleted one swap the welcome, list and button smoothly.
        .animation(.default, value: isEmpty)
        .animation(.default, value: composition.data.isLoadFailing)
    }

    private var isEmpty: Bool {
        composition.data.people.isEmpty
    }

    private var selfID: String? { composition.data.selfPerson?.id }

    private var sortedPeople: [Person] {
        let people = composition.buildInsights.alphabetical(composition.data.people)
        return people.filter { $0.id == selfID } + people.filter { $0.id != selfID }
    }

    private var balancesByPersonID: [String: PersonBalance] {
        guard let selfID else { return [:] }
        let balances = composition.buildInsights.balances(
            gifts: composition.data.gifts, people: composition.data.people, relativeTo: selfID, year: nil)
        return Dictionary(uniqueKeysWithValues: balances.map { ($0.id, $0) })
    }

    private func listHeader(_ title: LocalizedStringKey) -> some View {
        Text(title)
            .font(Font.app(14, .semibold)).foregroundStyle(Color.textSecondary)
            .textCase(nil)
    }

    // MARK: Birthdays

    @ViewBuilder
    private var birthdays: some View {
        let upcoming = composition.data.people.upcomingBirthdays(from: composition.today, excluding: selfID).prefix(3)
        if !upcoming.isEmpty {
            Section {
                let layout =
                    dynamicTypeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(spacing: 16)) : AnyLayout(HStackLayout(alignment: .top, spacing: 8))
                layout {
                    ForEach(upcoming, id: \.person.id) { person, birthday, _ in
                        PushButton(value: person.id) {
                            birthdayLabel(person, birthday)
                        }
                        .accessibilityIdentifier("people.birthday.\(person.id)")
                    }
                }
                .padding(.vertical, 8)
                .listRowInsets(EdgeInsets(top: 6, leading: 8, bottom: 6, trailing: 8))
            } header: {
                listHeader("Birthday soon")
            }
        }
    }

    private func birthdayLabel(_ person: Person, _ birthday: Birthday) -> some View {
        VStack(spacing: 2) {
            AvatarView(person: person, size: .medium)
                .padding(.bottom, 4)
            Text(person.name)
                .font(Font.app(15, .semibold)).foregroundStyle(Color.textPrimary)
            Text(birthday.label())
                .font(Font.app(13, .regular)).foregroundStyle(Color.textSecondary)
            Text(birthday.countdown(from: composition.today))
                .font(Font.app(13, .semibold)).foregroundStyle(Color.brand)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    // MARK: People

    private func personRow(_ person: Person, balance: PersonBalance?) -> some View {
        let history = PersonGiftHistory(personID: person.id, gifts: composition.data.gifts)
        let count = history.all.count
        return NavigationLink(value: person.id) {
            if let balance {
                ExchangeRow(
                    person: person, received: balance.receivedValue, given: balance.givenValue, isWithYou: true,
                    preferredCurrency: composition.defaultCurrency)
            } else if selfID == nil || person.id == selfID {
                ExchangeRow(
                    person: person, isSelf: person.id == selfID, received: history.received.totals,
                    given: history.given.totals, isEmpty: count == 0, preferredCurrency: composition.defaultCurrency)
            } else {
                ExchangeRow(
                    person: person, isWithYou: true, isEmpty: true, preferredCurrency: composition.defaultCurrency)
            }
        }
        .listRowInsets(EdgeInsets(top: 0, leading: 14, bottom: 0, trailing: 12))
        .swipeToDelete(
            title: Text(verbatim: String(format: NSLocalizedString("Delete %@?", comment: ""), person.name)),
            confirmLabel: Text(verbatim: PersonDeletionText.actionLabel(giftsCount: count)),
            message: Text(verbatim: PersonDeletionText.message(name: person.name, giftsCount: count)),
            allowsFullSwipe: false,
            failureTitle: Text("Could not delete this person")
        ) {
            composition.deletePerson(id: person.id, source: .peopleList)
        }
    }
}

/// What the Add person sheet was opened for.
private enum PersonAddMode: String, Identifiable {
    /// From the toolbar button.
    case person
    /// From the welcome card's "Add someone else".
    case welcomePerson
    /// From the welcome card's "Add yourself": the new person becomes the viewpoint.
    case yourself

    var id: String { rawValue }

    var source: PersonCreationSource {
        self == .person ? .peopleTab : .peopleWelcome
    }
}

/// A person with the value of the gifts each way and the bar between them.
struct ExchangeRow: View {
    let person: Person
    var isSelf = false
    var received = CurrencyAmounts()
    var given = CurrencyAmounts()
    /// Whether the amounts are between the person and you, rather than everything they received and gave.
    var isWithYou = false
    var isEmpty = false
    let preferredCurrency: SupportedCurrency

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            AvatarView(person: person, size: .regular)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(person.name).font(Font.app(16, .semibold)).foregroundStyle(Color.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                    if isSelf {
                        YouBadge()
                            .accessibilityIdentifier("people.you-badge")
                    }
                }
                caption
                    .font(Font.app(13, .regular)).foregroundStyle(Color.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                if !isEmpty, let values = CurrencyAmounts.comparable(received, given) {
                    PairBar(
                        first: values.0, second: values.1, firstColor: Color.received, secondColor: Color.given,
                        height: 5
                    )
                    .padding(.top, 5)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 12)
        .contentShape(Rectangle())
    }

    private var caption: Text {
        if isEmpty {
            return isWithYou ? Text("No gifts between you yet") : Text("No gifts yet")
        }
        let received = amount(received).foregroundStyle(Color.received)
        let given = amount(given).foregroundStyle(Color.given)
        return isWithYou ? Text("To you \(received) · from you \(given)") : Text("Received \(received) · given \(given)")
    }

    private func amount(_ amounts: CurrencyAmounts) -> Text {
        Text(verbatim: formattedAmounts(amounts, preferred: preferredCurrency)).fontWeight(.semibold)
    }
}
