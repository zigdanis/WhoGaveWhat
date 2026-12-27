import SwiftUI

/// A person's gift history. Built as a native `List` so its rows open / swipe-to-
/// delete exactly like Home, reusing `GiftRow` + `GiftDetailView`. The header
/// (avatar, per-side stats, All/Received/Given filter) rides as a quiet section.
/// Like Home, it has the floating "Add a gift" button, which opens the sheet with this person in it.
struct PersonDetailView: View {
    @Environment(\.dismiss) private var dismiss
    let entityId: String
    let composition: AppComposition
    @State private var filter: PersonGiftFilter = .all
    /// Rename sheet state.
    @State private var renaming = false
    /// Set once this screen is on its way out, so it pops only once.
    @State private var isLeaving = false

    private var filterOptions: [Segmented.Option] {
        [
            .init(key: PersonGiftFilter.all.rawValue, label: "All"),
            .init(key: PersonGiftFilter.received.rawValue, label: "Received"),
            .init(key: PersonGiftFilter.given.rawValue, label: "Given")
        ]
    }

    var body: some View {
        let name = composition.data.entityName(entityId)
        let color = Color(personHex: composition.data.entityColorHex(entityId))
        let history = PersonGiftHistory(personID: entityId, gifts: composition.data.gifts)
        let isSelf = composition.data.isSelf(entityId)
        let list = history.gifts(for: filter)

        List {
            if composition.data.isLoadFailing {
                LoadFailedListSection { composition.reloadData() }
            }
            // Header + stats + filter — quiet rows, no separators.
            Section {
                AvatarView(initials: name.initials, color: color, size: .large, imageData: composition.data.entityImageData(entityId))
                    .frame(maxWidth: .infinity)
                    .padding(.top, 6)
                    .accessibilityElement(children: .ignore)
                    .accessibilityAddTraits(.isImage)
                    .accessibilityLabel(Text(verbatim: name))
                    .accessibilityIdentifier("person-detail.hero")

                Card {
                    Toggle("This is me", isOn: selfBinding(isSelf))
                        .font(Font.app(16, .regular)).foregroundColor(Color.textPrimary)
                        .tint(Color.brandFill)
                        .padding(.horizontal, 14).frame(minHeight: 50)
                        .accessibilityIdentifier("person-detail.is-me")
                }
                .padding(.top, 18)

                HStack(spacing: 10) {
                    statCard(.received, gifts: history.received)
                    statCard(.given, gifts: history.given)
                }
                // Both cards take the taller one's height, so a caption that wraps (several currencies)
                // keeps them aligned.
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 18)

                Segmented(options: filterOptions, selected: filter.rawValue) { key in
                    withAnimation(.easeOut(duration: 0.18)) { filter = PersonGiftFilter(rawValue: key) ?? .all }
                }
                .padding(.top, 18)
            }
            .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 8, trailing: 16))
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)

            if list.isEmpty {
                Section {
                    Text(LocalizedStringKey(emptyText))
                        .font(Font.app(14, .regular)).foregroundColor(Color.textTertiary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 30)
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                }
            } else {
                Section {
                    ForEach(list) { gift in
                        giftListRow(gift, composition: composition, deletionSource: .personDetail)
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .readableColumn()
        .scrollContentBackground(.hidden)
        .softBottomScrollEdge()
        .background(Color.appBackground)
        .navigationTitle(name)
        .navigationBarTitleDisplayMode(.inline)
        .addGiftAction(composition: composition, personID: entityId)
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
                    renaming = true
                } label: {
                    Label("Edit person", systemImage: "pencil")
                        .font(.system(size: 17, weight: .semibold))
                }
                .tint(Color.brand)
                .accessibilityIdentifier("person-detail.edit")
            }
        }
        // Rename the person (with a Delete person option at the bottom).
        .sheet(isPresented: $renaming) {
            renameSheet(name: name, count: history.all.count)
        }
    }

    private var isMissingFromCurrentSnapshot: Bool {
        let data = composition.data
        return data.hasLoadedSnapshot && !data.isLoadFailing && !data.people.contains { $0.id == entityId }
    }

    /// Exactly one person can be the viewpoint; switching this one on moves it from anyone else.
    private func selfBinding(_ isSelf: Bool) -> Binding<Bool> {
        Binding(
            get: { isSelf },
            set: { composition.markSelf($0, personID: entityId) })
    }

    // MARK: Rename + delete person

    private func renameSheet(name: String, count: Int) -> some View {
        PersonEditorSheet(
            title: "Edit person",
            initialName: name,
            initialImageData: composition.data.entityImageData(entityId),
            deleteConfirmationMessage: PersonDeletionText.message(name: name, giftsCount: count),
            onCancel: { renaming = false },
            onSave: { newName, imageData in
                try composition.updatePerson(id: entityId, name: newName, imageData: imageData)
                renaming = false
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

    private var emptyText: String {
        switch filter {
        case .given: "No gifts given yet."
        case .received: "No gifts received yet."
        case .all: "No gifts yet"
        }
    }

    private func statCard(_ direction: GiftDirection, gifts: [Gift]) -> some View {
        let appearance = direction.appearance
        return Card {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 6) {
                    Text(appearance.arrow).font(Font.app(15, .semibold))
                    if let label = appearance.label { Text(label).font(Font.app(13, .semibold)) }
                }
                .foregroundColor(appearance.main)
                Text("\(gifts.count)").font(Font.app(25, .bold, rounded: true)).tracking(-0.4).foregroundColor(Color.textPrimary).padding(.top, 9)
                // The count is shown above; the caption only needs the plural form of "gifts".
                // Several currencies are listed side by side, never added together.
                Text("person.stat-caption \(gifts.count) \(formattedAmounts(gifts.totals, preferred: composition.defaultCurrency))")
                    .font(Font.app(13, .regular)).foregroundColor(Color.textSecondary).padding(.top, 2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(15)
            .frame(maxHeight: .infinity, alignment: .top)
        }
    }
}
