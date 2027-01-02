import SwiftUI

/// Every gift by month and day, newest first, under the birthdays of the next days. Before the first gift it shows
/// `HomeWelcome` instead, and `LoadFailedCard` when the gifts could not be loaded.
/// An empty journal with a backup in iCloud also offers to restore it (`RestoreOfferCard`).
/// Around New Year a small gift in the top corner (`YearReviewButton`) opens a look back at the year.
struct HomeView: View {
    let composition: AppComposition
    @State private var restoreNotice: String?
    @State private var showsSettings = false

    var body: some View {
        List {
            ScreenHeading(title: "Who gave what").plainListRow()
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
            if composition.data.showsGiftsWelcome {
                HomeWelcome(router: composition.router)
                    .welcomeListSection(bottomPadding: 24)
            } else {
                BirthdayCards(composition: composition)
                ForEach(composition.buildTimeline.execute(gifts: composition.data.gifts)) { month in
                    GiftGroupHeader(title: month.label) {
                        AmountsText(amounts: month.total, preferred: composition.defaultCurrency, layout: .inline)
                    }
                    ForEach(GiftDay.days(of: month.gifts)) { day in
                        GiftDayRows(
                            day: day, caption: .weekday, viewpointID: composition.data.selfPersonID, deletionSource: .home,
                            composition: composition)
                    }
                }
            }
        }
        .plainCardList()
        .toolbar {
            if let review = composition.seasonalYearReview() {
                ToolbarItem(placement: .topBarTrailing) {
                    YearReviewButton(review: review) { composition.openYearReview(review) }
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    composition.router.noteSettingsOpened()
                    showsSettings = true
                } label: {
                    Label("Settings", systemImage: "gearshape.fill")
                }
                .tint(Color.textPrimary)
                .accessibilityIdentifier("home.settings")
            }
        }
        .navigationDestination(isPresented: $showsSettings) {
            SettingsView(composition: composition)
        }
        // The welcome card carries the only "Add a gift" action until the first gift.
        .addGiftToolbarAction(router: composition.router, isVisible: !composition.data.gifts.isEmpty)
        // The first saved gift and the last deleted one swap the welcome, timeline and button smoothly.
        .animation(.default, value: composition.data.gifts.isEmpty)
        .animation(.default, value: composition.data.isLoadFailing)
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
}
