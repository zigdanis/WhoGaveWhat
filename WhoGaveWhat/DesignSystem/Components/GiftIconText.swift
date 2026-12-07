import SwiftUI

/// A gift's icon at `size`: one emoji as is, or a composite of two or three laid out on a diagonal inside the same
/// square, so every tile keeps its size. The last part is the gift itself and is drawn largest, in front.
struct GiftIconText: View {
    let icon: String
    var size: CGFloat

    var body: some View {
        let parts = GiftEmoji.parts(of: icon)
        let layout = Self.layout(for: parts.count)
        ZStack {
            ForEach(Array(zip(parts.indices, parts)), id: \.0) { index, part in
                let slot = layout[min(index, layout.count - 1)]
                Text(part)
                    .font(.system(size: size * slot.scale))
                    .offset(x: size * slot.x, y: size * slot.y)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(icon)
    }

    /// Where each part goes, in multiples of `size` from the centre; the last slot is the gift.
    struct Slot: Equatable {
        let x: CGFloat
        let y: CGFloat
        let scale: CGFloat
    }

    static func layout(for count: Int) -> [Slot] {
        switch count {
        case 2:
            [Slot(x: -0.22, y: -0.2, scale: 0.6), Slot(x: 0.2, y: 0.2, scale: 0.68)]
        case 3...:
            [
                Slot(x: -0.26, y: -0.24, scale: 0.5), Slot(x: 0.26, y: -0.24, scale: 0.5),
                Slot(x: 0, y: 0.22, scale: 0.58)
            ]
        default:
            [Slot(x: 0, y: 0, scale: 1)]
        }
    }
}
