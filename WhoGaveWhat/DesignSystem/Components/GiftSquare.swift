import SwiftUI

/// Rounded-square tile for a gift's emoji. Gifts are squircles; people are circles.
struct GiftSquare: View {
    let emoji: String
    let tint: Color
    var size: CGFloat = 44
    var fontSize: CGFloat = 23

    var body: some View {
        GiftIconText(icon: emoji, size: fontSize)
            .frame(width: size, height: size)
            .background(RoundedRectangle(cornerRadius: DesignMetrics.radiusSmall, style: .continuous).fill(tint))
    }
}
