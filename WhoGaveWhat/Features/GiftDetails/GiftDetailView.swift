import SwiftUI

/// View / edit / delete a single saved gift. Reached by tapping a gift on Home.
/// The gift is re-resolved from app data by id, so edits made in the Add sheet
/// show immediately; the screen pops itself once the gift is deleted, and stays with an error when it is not.
struct GiftDetailView: View {
    @Environment(\.dismiss) private var dismiss
    let giftId: String
    let composition: AppComposition
    @State private var confirmingDelete = false
    @State private var deletion = DeletionAlertState()

    var body: some View {
        Group {
            if let gift = composition.data.gifts.first(where: { $0.id == giftId }) {
                content(gift)
            } else {
                // Gift was deleted — nothing left to show, so pop back.
                Color.clear.onAppear { dismiss() }
            }
        }
        .background(Color.appBackground)
        .navigationTitle("Gift")
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder
    private func content(_ gift: Gift) -> some View {
        let fm = GiftDirectionAppearance.appearance(
            for: gift.direction(relativeTo: composition.data.selfPersonID))
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if composition.data.isLoadFailing {
                    LoadFailedCard { composition.reloadData() }
                        .padding(.top, 8)
                        .padding(.bottom, 18)
                }
                hero(gift, fm)
                detailsCard(gift, fm).padding(.top, 22)

                deleteButton.padding(.top, 20)
            }
            .padding(.horizontal, 16).padding(.top, 6).padding(.bottom, 40)
        }
        .readableColumn()
        .scrollIndicators(.hidden)
        .onAppear { composition.analytics.track(.giftDetailViewed) }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    composition.router.presentEditGift(id: gift.id)
                } label: {
                    Label("Edit", systemImage: "pencil")
                        .font(.system(size: 17, weight: .semibold))
                }
                .tint(Color.brand)
            }
        }
    }

    // MARK: Hero

    private func hero(_ gift: Gift, _ fm: GiftDirectionAppearance) -> some View {
        VStack(spacing: 6) {
            GiftIconText(icon: gift.emoji, size: 46)
                .frame(width: 88, height: 88)
                .background(Color.surface, in: RoundedRectangle(cornerRadius: DesignMetrics.radiusXLarge, style: .continuous))
                .padding(.bottom, 8)
            Text(gift.name)
                .font(Font.app(22, .bold)).foregroundStyle(Color.textPrimary)
                .accessibilityAddTraits(.isHeader)
            Text(formattedCurrency(gift.value, code: gift.currency.code))
                .font(Font.app(33, .bold, rounded: true)).foregroundStyle(fm.main)
            if let label = fm.label {
                HStack(spacing: 5) {
                    Text(fm.arrow).accessibilityHidden(true)
                    Text(label)
                }
                .font(Font.app(14, .semibold)).foregroundStyle(fm.main)
                .padding(.horizontal, 12).padding(.vertical, 5)
                .background(Capsule().fill(fm.tint))
            }
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity)
    }

    // MARK: Details

    private func detailsCard(_ gift: Gift, _ fm: GiftDirectionAppearance) -> some View {
        Card {
            VStack(spacing: 0) {
                personRow(fm, icon: .asset("ArrowRightFromLine"), label: "From", id: gift.giverID)
                RowDivider().padding(.leading, 58)
                personRow(fm, icon: .asset("ArrowRightToLine"), label: "To", id: gift.recipientID)
                RowDivider().padding(.leading, 58)
                detailRow(
                    fm, icon: .system("party.popper.fill"), label: "Occasion",
                    value: composition.data.localizedOccasion(gift.occasion))
                RowDivider().padding(.leading, 58)
                detailRow(
                    fm, icon: .system("calendar"), label: "Date",
                    value: gift.date.formatted(.dateTime.day().month(.wide).year()))
            }
        }
    }

    private func personRow(
        _ fm: GiftDirectionAppearance, icon: GiftFieldIcon, label: LocalizedStringKey, id: String
    ) -> some View {
        NavigationLink(value: id) {
            HStack(spacing: 8) {
                detailRow(fm, icon: icon, label: label, value: composition.data.entityName(id), personID: id)
                    .padding(.trailing, -14)
                Chevron().padding(.trailing, 14)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func detailRow(
        _ fm: GiftDirectionAppearance, icon: GiftFieldIcon, label: LocalizedStringKey, value: String,
        personID: String? = nil
    ) -> some View {
        HStack(spacing: 12) {
            GiftFieldIconView(icon: icon, accent: fm.main, tint: fm.tint)
            Text(label).font(Font.app(16, .regular)).foregroundStyle(Color.textPrimary)
                .fixedSize(horizontal: true, vertical: false)
            HStack(spacing: 7) {
                if let person = composition.data.people.first(where: { $0.id == personID }) {
                    AvatarView(person: person, size: .small)
                }
                Text(value).font(Font.app(16, .semibold)).foregroundStyle(Color.textPrimary)
                    .multilineTextAlignment(.trailing)
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .accessibilityElement(children: .combine)
    }

    // MARK: Delete

    private var deleteButton: some View {
        Button(role: .destructive) {
            confirmingDelete = true
        } label: {
            Text("Delete gift")
                .font(Font.app(16, .semibold))
                .foregroundStyle(Color.destructive)
                .frame(maxWidth: .infinity, minHeight: 52)
                .background(Color.surface, in: RoundedRectangle(cornerRadius: DesignMetrics.radiusLarge, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .confirmationDialog(
            "Delete this gift?",
            isPresented: $confirmingDelete,
            titleVisibility: .visible
        ) {
            Button("Delete", role: .destructive) {
                if deletion.confirm({ composition.deleteGift(id: giftId, source: .giftDetail) }) {
                    dismiss()
                }
            }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Could not delete the gift", isPresented: $deletion.isShowingError) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Nothing was deleted. Try again.")
        }
    }
}
