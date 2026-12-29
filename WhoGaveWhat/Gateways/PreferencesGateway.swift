@MainActor
protocol PreferencesGateway: AnyObject {
    var currencyCode: String { get }
    /// The currency for gifts saved before each gift had its own (1.2.0 and earlier): the currency
    /// preference the first time this is read, kept from then on so a later change cannot relabel them.
    var legacyGiftCurrency: SupportedCurrency { get }
    var selfPersonID: String? { get }
    var installID: String { get }
    func setCurrencyCode(_ currencyCode: String)
    func setSelfPersonID(_ id: String?)
    /// Person IDs recently picked in an Insights picker, newest first.
    func recentInsightsPicks(for slot: InsightsPickerSlot) -> [String]
    func setRecentInsightsPicks(_ ids: [String], for slot: InsightsPickerSlot)
    /// Days of use, new gifts and past requests that time the App Store rating request.
    var reviewPromptState: ReviewPromptState { get }
    func setReviewPromptState(_ state: ReviewPromptState)
    /// Years whose review the user hid from Home.
    var dismissedYearReviews: Set<Int> { get }
    func setDismissedYearReviews(_ years: Set<Int>)
}

extension PreferencesGateway {
    /// The currency new gifts start in. It never changes gifts that are already saved.
    var defaultCurrency: SupportedCurrency {
        SupportedCurrency(rawValue: currencyCode) ?? .usd
    }
}
