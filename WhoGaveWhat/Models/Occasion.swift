import Foundation

struct Occasion: Identifiable, Hashable {
    let name: String
    var id: String { name }
}

/// The occasions a gift can be picked for: the built-in list, then the custom ones saved gifts use,
/// plus any the user added since the last load. Occasions live only on gifts, so an added occasion
/// that no saved gift uses is gone after the next load.
struct OccasionCatalog: Equatable {
    /// The occasion of a gift saved without one, and of a new gift's draft.
    static let fallback = "Just because"

    static let builtIn = [
        Occasion(name: "Birthday"),
        Occasion(name: "New Year"),
        Occasion(name: "Wedding"),
        Occasion(name: "Anniversary"),
        Occasion(name: "Graduation"),
        Occasion(name: "Housewarming"),
        Occasion(name: fallback)
    ]

    private(set) var occasions: [Occasion]

    init() {
        occasions = Self.builtIn
    }

    /// The built-in occasions, followed once by each other non-empty occasion of `gifts`, in gift order.
    init(gifts: [Gift]) {
        let savedOccasions = gifts.map(\.occasion).filter { !$0.isEmpty }
        occasions = savedOccasions.reduce(into: Self.builtIn) { result, name in
            if !result.contains(where: { $0.name == name }) { result.append(Occasion(name: name)) }
        }
    }

    /// Puts the trimmed name first, unless it is blank or the list already has it in any letter case.
    /// Returns the name as listed, so "birthday" selects the existing "Birthday"; nil for a blank name.
    mutating func add(_ name: String) -> String? {
        let name = name.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return nil }
        if let listed = occasions.first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) {
            return listed.name
        }
        occasions.insert(Occasion(name: name), at: 0)
        return name
    }

    /// Built-in occasions keep their English key in snake_case; anything else is `custom`, so analytics
    /// never sees text the user typed.
    static func analyticsLabel(for occasion: String) -> String {
        guard builtIn.contains(where: { $0.name == occasion }) else { return "custom" }
        return occasion.lowercased().replacingOccurrences(of: " ", with: "_")
    }
}
