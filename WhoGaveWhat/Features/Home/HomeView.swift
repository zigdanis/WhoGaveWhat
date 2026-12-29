import SwiftUI

/// Home timeline as a native `List` — so swipe-to-delete and tap-to-open are the
/// system's own gestures (smooth, reliable) rather than a hand-rolled drag. Before the
/// first gift it shows `HomeWelcome` instead, and `LoadFailedCard` when the gifts could not be loaded.
/// An empty journal with a backup in iCloud also offers to restore it (`RestoreOfferCard`).
/// Shows the full timeline across all years, grouped by month; past years carry
/// their year in month headers and dates. The year summary lives in Insights; around New Year a card
/// (`YearReviewCard`) also offers to look back at the year.
struct HomeView: View {
    let composition: AppComposition
    @State private var restoreNotice: String?

    var body: some View {
        List {
            ScreenHeadingSection(title: "Who gave what")
            if composition.data.isLoadFailing {
                LoadFailedListSection { composition.reloadData() }
            }
            if composition.data.isJournalEmpty, let backup = composition.iCloudBackup,
                let offer = backup.restoreOffer
            {
                RestoreOfferCard(
                    composition: composition, backup: backup, offer: offer,
                    onPartialRestore: { restoreNotice = $0 }
                )
                .welcomeListSection(bottomPadding: 0)
            }
            if let yearReview {
                YearReviewCard(
                    review: yearReview,
                    onOpen: { composition.openYearReview(yearReview, from: .home) },
                    onDismiss: { withAnimation { composition.dismissHomeYearReview(year: yearReview.year) } })
            }
            if composition.data.showsGiftsWelcome {
                HomeWelcome(router: composition.router)
                    .welcomeListSection(bottomPadding: 24)
            } else {
                ForEach(timeline) { group in
                    Section {
                        ForEach(group.gifts) { gift in
                            giftListRow(gift, composition: composition, deletionSource: .home)
                        }
                    } header: {
                        monthHeader(group)
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .readableColumn()
        .scrollContentBackground(.hidden)
        .softBottomScrollEdge()
        .background(Color.appBackground)
        // The welcome card carries the only "Add a gift" action until the first gift.
        .addGiftAction(composition: composition, isVisible: !composition.data.gifts.isEmpty)
        // The first saved gift and the last deleted one swap the welcome, timeline and button smoothly.
        .animation(.default, value: composition.data.gifts.isEmpty)
        .animation(.default, value: composition.data.isLoadFailing)
        .animation(.default, value: yearReview?.year)
        .animation(.default, value: composition.iCloudBackup?.restoreOffer?.id)
        .alert(
            "Backup restored",
            isPresented: $restoreNotice.isPresent(),
            presenting: restoreNotice
        ) { _ in
            Button("OK", role: .cancel) {}
        } message: { notice in
            Text(verbatim: notice)
        }
    }

    /// Month name with that month's total, one amount per currency.
    private func monthHeader(_ group: GiftTimelineSection) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(group.label)
                .font(Font.app(13, .regular)).foregroundColor(Color.textSecondary)
            Spacer(minLength: 8)
            AmountsText(amounts: group.total, preferred: composition.defaultCurrency, layout: .inline)
                .font(Font.app(13, .semibold, rounded: true)).foregroundColor(Color.textSecondary)
        }
        .textCase(nil)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    private var yearReview: YearReview? { composition.homeYearReview() }

    private var timeline: [GiftTimelineSection] {
        composition.buildTimeline.execute(gifts: composition.data.gifts)
    }
}
