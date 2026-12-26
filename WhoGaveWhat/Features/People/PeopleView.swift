import SwiftUI

/// Everyone you track as one flat alphabetical list, as a native `List` so a person can be swiped away.
/// Deleting a person is irreversible and also wipes every gift they gave or
/// received, so it's gated behind a big, hard-to-miss warning.
struct PeopleView: View {
    let composition: AppComposition
    @State private var addMode: PersonAddMode?
    @Environment(\.adaptiveLayout) private var layout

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
                ForEach(composition.buildInsights.alphabetical(composition.data.people)) { person in
                    personRow(person)
                }
            }
        }
        .listStyle(.insetGrouped)
        .readableColumn()
        .scrollContentBackground(.hidden)
        .softBottomScrollEdge()
        .background(Color.appBackground)
        .safeAreaInset(edge: .bottom) {
            // The welcome card carries the only add actions until the first person.
            if !layout.placesAddActionInToolbar, !isEmpty {
                FloatingActionButton(title: "Add person") { addMode = .person }
                    .accessibilityIdentifier("people.add-person")
            }
        }
        .toolbar {
            if layout.placesAddActionInToolbar, !isEmpty {
                ToolbarItem(placement: .primaryAction) {
                    ToolbarAddButton(title: "Add person") { addMode = .person }
                        .accessibilityIdentifier("people.add-person")
                }
            }
        }
        .sheet(item: $addMode) { mode in
            PersonEditorSheet(
                title: mode == .yourself ? "Add yourself" : "Add person",
                initialName: "",
                showsPhoto: false,
                onCancel: { addMode = nil },
                onSave: { name, _ in
                    try composition.addPerson(name: name, source: mode.source, asSelf: mode == .yourself)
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

    private func personRow(_ person: Person) -> some View {
        let history = PersonGiftHistory(personID: person.id, gifts: composition.data.gifts)
        let count = history.all.count
        return NavigationLink(value: person.id) {
            PersonRow(
                person: person,
                isSelf: composition.data.isSelf(person.id),
                history: history,
                preferredCurrency: composition.defaultCurrency)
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
    /// From the floating or toolbar button.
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

struct PersonRow: View {
    let person: Person
    let isSelf: Bool
    let history: PersonGiftHistory
    /// Listed first when the person's gifts are in several currencies.
    let preferredCurrency: SupportedCurrency

    var body: some View {
        HStack(spacing: 12) {
            AvatarView(person: person, size: .regular)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(person.name).font(Font.app(16, .semibold)).foregroundColor(Color.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                    if isSelf {
                        YouBadge()
                            .accessibilityIdentifier("people.you-badge")
                    }
                }
                Text("\(history.received.count) received · \(history.given.count) given")
                    .font(Font.app(13, .regular)).foregroundColor(Color.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            AmountsText(amounts: history.all.totals, preferred: preferredCurrency, alignment: .trailing)
                .font(Font.app(15, .semibold, rounded: true)).foregroundColor(Color.textPrimary)
                .lineLimit(1)
                .layoutPriority(1)
        }
        .padding(.vertical, 13)
        .contentShape(Rectangle())
    }
}
