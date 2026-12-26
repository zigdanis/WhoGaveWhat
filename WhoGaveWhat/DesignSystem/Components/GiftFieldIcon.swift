import SwiftUI

enum GiftFieldIcon {
    case system(String)
    case asset(String)
}

/// The tinted icon tile that leads a gift field's row, on the gift's screen and in the gift sheet.
struct GiftFieldIconView: View {
    let icon: GiftFieldIcon
    let accent: Color
    let tint: Color

    var body: some View {
        iconImage
            .foregroundColor(accent)
            .frame(width: 34, height: 34)
            .background(RoundedRectangle(cornerRadius: DesignMetrics.radiusSmall, style: .continuous).fill(tint))
            .accessibilityHidden(true)
    }

    @ViewBuilder
    private var iconImage: some View {
        switch icon {
        case .system(let name):
            Image(systemName: name)
                .font(.system(size: 15, weight: .semibold))
        case .asset(let name):
            Image(name)
                .resizable()
                .scaledToFit()
                .frame(width: 18, height: 18)
        }
    }
}
