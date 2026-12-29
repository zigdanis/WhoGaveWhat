import SwiftUI

/// Home's seasonal invitation to look back at the year, above the timeline. Not now hides it for that year;
/// opening keeps it, so the review can be reopened until the season ends.
struct YearReviewCard: View {
    let review: YearReview
    let onOpen: () -> Void
    let onDismiss: () -> Void
    @Environment(\.haptics) private var haptics

    var body: some View {
        Section {
            VStack(spacing: 16) {
                YearReviewIcons(icons: Array(review.icons.prefix(5)), size: 26, tint: Color.receivedTint)
                VStack(spacing: 6) {
                    Text("Your \(String(review.year)) in gifts")
                        .font(Font.app(20, .bold, rounded: true))
                        .accessibilityAddTraits(.isHeader)
                    Text("Look back at the people and occasions behind your gifts.")
                        .font(Font.app(14, .regular))
                        .foregroundStyle(Color.textSecondary)
                }
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                VStack(spacing: 4) {
                    Button {
                        haptics.play(.softImpact)
                        onOpen()
                    } label: {
                        Text("Open")
                            .font(Font.app(17, .semibold))
                            .foregroundStyle(Color.onFill)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 2)
                    }
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    .prominentCapsuleButton()
                    .accessibilityIdentifier("year-review.card.open")
                    Button {
                        haptics.play(.softImpact)
                        onDismiss()
                    } label: {
                        Text("Not now")
                            .font(Font.app(14, .regular))
                            .foregroundStyle(Color.brand)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("year-review.card.dismiss")
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 20)
            .padding(.top, 20)
            .padding(.bottom, 6)
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color.surface)
        }
    }
}

/// The way into a year's review on Insights, under that year's summary.
struct YearReviewRow: View {
    let review: YearReview
    let onOpen: () -> Void

    var body: some View {
        Button(action: onOpen) {
            Card {
                HStack(spacing: 12) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(Color.brand)
                        .frame(width: 36, height: 36)
                        .background(Color.receivedTint, in: Circle())
                        .accessibilityHidden(true)
                    Text("Your \(String(review.year)) in gifts")
                        .font(Font.app(16, .semibold))
                        .foregroundStyle(Color.textPrimary)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Chevron()
                        .accessibilityHidden(true)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .contentShape(Rectangle())
            }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("year-review.row")
    }
}

/// The year's gift icons in tiles on a centred line. Decorative, so VoiceOver skips it.
struct YearReviewIcons: View {
    let icons: [String]
    let size: CGFloat
    let tint: Color

    var body: some View {
        HStack(spacing: size * 0.35) {
            ForEach(icons, id: \.self) { icon in
                GiftSquare(emoji: icon, tint: tint, size: size * 1.8, fontSize: size)
            }
        }
        .accessibilityHidden(true)
    }
}
