import SwiftUI

/// Selectable person row shared by the Add gift and Insights pickers.
struct PersonPickerRow: View {
    let person: Person
    let isSelected: Bool

    var body: some View {
        HStack(spacing: 12) {
            AvatarView(person: person, size: .compact)
            Text(person.name)
                .font(Font.app(16, .semibold))
                .foregroundColor(Color.textPrimary)
            Spacer(minLength: 8)
            if isSelected {
                Image(systemName: "checkmark")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(Color.brand)
                    .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .contentShape(Rectangle())
    }
}
