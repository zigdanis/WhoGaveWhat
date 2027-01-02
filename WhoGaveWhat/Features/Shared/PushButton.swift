import SwiftUI

struct PushAction {
    private let append: (any Hashable) -> Void

    init(_ append: @escaping (any Hashable) -> Void) {
        self.append = append
    }

    func callAsFunction(_ value: any Hashable) { append(value) }
}

extension EnvironmentValues {
    @Entry var push = PushAction { _ in }
}

/// Opens the screen for `value`, like `NavigationLink`, for rows that draw their own card: a link would add the
/// list's chevron on iOS 18, and several links in one row would all open at once.
struct PushButton<Label: View>: View {
    let value: any Hashable
    @ViewBuilder var label: Label
    @Environment(\.push) private var push

    var body: some View {
        Button {
            push(value)
        } label: {
            label
        }
        .buttonStyle(.plain)
    }
}
