import Foundation

struct AddGiftDraft: Equatable {
    var name = ""
    var icon = GiftIcon()
    /// A new gift starts in the default currency (`AddGiftStart.blank`).
    var price = GiftPrice(currency: .usd)
    var fromID: String?
    var toID: String?
    var paidByYou = false
    var occasion: String? = OccasionCatalog.fallback
    var date = AppDate.today
    var createdAt: Date?
}
