import SwiftUI

/// Save, pinned to the bottom of a sheet and above the keyboard.
struct SheetSaveButton: View {
    let isEnabled: Bool
    let identifier: String
    let action: () -> Void
    @Environment(\.compactVerticalSpace) private var isCompact

    var body: some View {
        Button(action: action) {
            Text("Save")
                .font(Font.app(17, .semibold))
                .foregroundStyle(isEnabled ? Color.onFill : Color.textSecondary)
                .frame(maxWidth: .infinity).padding(.vertical, isCompact ? 2 : 8)
        }
        .prominentCapsuleButton()
        .disabled(!isEnabled)
        .accessibilityIdentifier(identifier)
        .padding(.horizontal, 16)
        .padding(.vertical, isCompact ? 6 : 10)
        .background(Color.appBackground)
    }
}
