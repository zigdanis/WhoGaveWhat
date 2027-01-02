import Foundation

/// Writes to the people list. A name, trimmed of spaces and compared without case, identifies a person:
/// creating a name that is already taken returns that person, and renaming someone to another person's
/// name throws `PersonUpdateError.duplicateName`. A blank name writes nothing.
@MainActor
struct PersonRoster {
    let gateway: PeopleGateway

    static let palette: [UInt] = [0x7A5CCB, 0x0E7C8C, 0x2F6FAE, 0xC26B2D, 0x12805C, 0x5B6573]

    /// A color for a person who has none yet.
    static func randomColorHex() -> UInt { palette.randomElement() ?? 0x5B6573 }

    /// What two names have in common when they mean the same person.
    nonisolated static func nameKey(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespaces).folding(options: [.caseInsensitive], locale: nil)
    }

    /// Adds a person and returns their id, or the id of the person who already has the name;
    /// nil for a blank name.
    func create(name: String, imageData: Data? = nil, birthday: Birthday? = nil, current: PeopleSnapshot) throws -> String? {
        let trimmedName = name.trimmingCharacters(in: .whitespaces)
        guard !trimmedName.isEmpty else { return nil }
        if let existingID = existingID(named: trimmedName, in: current) {
            return existingID
        }

        let id = "p" + String(Int(Date().timeIntervalSince1970 * 1_000))
        try gateway.createPerson(
            id: id,
            name: trimmedName,
            colorHex: Self.randomColorHex(),
            sortIndex: current.people.count + 100,
            imageData: imageData,
            birthday: birthday
        )
        return id
    }

    /// Saves the person's name, photo and birthday; throws `PersonUpdateError.duplicateName` when someone else has the name.
    func update(id: String, name: String, imageData: Data?, birthday: Birthday?, current: PeopleSnapshot) throws {
        let trimmedName = name.trimmingCharacters(in: .whitespaces)
        guard !trimmedName.isEmpty else { return }
        if let existingID = existingID(named: trimmedName, in: current), existingID != id {
            throw PersonUpdateError.duplicateName
        }
        try gateway.updatePerson(id: id, name: trimmedName, imageData: imageData, birthday: birthday)
    }

    /// Deletes the person together with their gifts.
    func delete(id: String) throws {
        try gateway.deletePerson(id: id)
    }

    private func existingID(named name: String, in current: PeopleSnapshot) -> String? {
        let key = Self.nameKey(name)
        return current.people.first { Self.nameKey($0.name) == key }?.id
    }
}
