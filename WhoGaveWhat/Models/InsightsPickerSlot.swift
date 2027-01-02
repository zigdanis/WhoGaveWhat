/// A person picker on the Insights screen; each one remembers its own recent picks.
enum InsightsPickerSlot: String, Identifiable, Sendable {
    case compareA
    case compareB

    var id: Self { self }
}
