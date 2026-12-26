import SwiftUI

/// Grouped surface used for lists of rows and summary blocks.
struct Card<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        content
            .background(
                Color.surface,
                in: RoundedRectangle(cornerRadius: DesignMetrics.radiusLarge, style: .continuous)
            )
            .clipShape(RoundedRectangle(cornerRadius: DesignMetrics.radiusLarge, style: .continuous))
    }
}
