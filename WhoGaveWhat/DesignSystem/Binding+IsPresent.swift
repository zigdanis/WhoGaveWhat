import SwiftUI

extension Binding {
    /// Whether the optional holds a value, for presenting an alert with it; setting false clears it.
    @MainActor
    func isPresent<Wrapped>() -> Binding<Bool> where Value == Wrapped? {
        Binding<Bool>(get: { wrappedValue != nil }, set: { if !$0 { wrappedValue = nil } })
    }
}
