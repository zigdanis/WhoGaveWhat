import Foundation

struct Person: Identifiable, Hashable {
    let id: String
    let name: String
    let colorHex: UInt
    let imageData: Data?
    let birthday: Birthday?

    init(id: String, name: String, colorHex: UInt, imageData: Data? = nil, birthday: Birthday? = nil) {
        self.id = id
        self.name = name
        self.colorHex = colorHex
        self.imageData = imageData
        self.birthday = birthday
    }
}

struct PeopleSnapshot: Equatable {
    let people: [Person]
}

/// What the person editor holds and saves.
struct PersonDraft: Equatable {
    var name = ""
    var imageData: Data?
    var birthday: Birthday?
    /// Whether this person is the viewpoint ("This is me").
    var isSelf = false
}
