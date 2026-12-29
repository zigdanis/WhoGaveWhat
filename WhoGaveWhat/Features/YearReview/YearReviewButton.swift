import SwiftUI

/// The only way into the year review: a small bright gift in Home's top corner, shown around New Year.
struct YearReviewButton: View {
    let review: YearReview
    let onOpen: () -> Void
    @Environment(\.haptics) private var haptics

    var body: some View {
        Button {
            haptics.play(.softImpact)
            onOpen()
        } label: {
            Image(systemName: "gift.fill")
                .foregroundStyle(Color.onFill)
        }
        .prominentGlassButtonStyle()
        .buttonBorderShape(.circle)
        .tint(Color.giftAccent)
        .accessibilityLabel("Your \(String(review.year)) in gifts")
        .accessibilityIdentifier("year-review.open")
    }
}
