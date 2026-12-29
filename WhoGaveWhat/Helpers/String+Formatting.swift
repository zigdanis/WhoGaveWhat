import Foundation

extension String {
    var initials: String {
        let letters = split(separator: " ").compactMap(\.first)
        return String(letters.prefix(2)).uppercased()
    }
}

enum LocalizedCount {
    static func gifts(_ count: Int) -> String { String(localized: "\(count) gifts") }
    static func people(_ count: Int) -> String { String(localized: "\(count) people") }
}
