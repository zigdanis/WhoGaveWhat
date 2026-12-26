import SwiftUI

/// A gift in a `List` on Home or a person's screen: a tap opens it, a trailing swipe deletes it after a
/// confirmation. Its date omits the year only for the current calendar year.
@MainActor
func giftListRow(_ gift: Gift, composition: AppComposition, deletionSource: GiftDeletionSource) -> some View {
    NavigationLink(value: gift) {
        GiftRow(
            gift: gift,
            subtitle: composition.data.giftSubtitle(gift),
            dateLabel: gift.date.giftShortLabel(),
            isInferringIcon: composition.pendingGiftIcons.contains(gift.id))
    }
    .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 12))
    .swipeToDelete(
        title: Text("Delete this gift?"), allowsFullSwipe: true,
        failureTitle: Text("Could not delete the gift")
    ) {
        composition.deleteGift(id: gift.id, source: deletionSource)
    }
}
