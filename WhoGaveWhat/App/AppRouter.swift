import Foundation
import Observation

enum AppTab: String, Equatable {
    case home
    case people
    case insights
    /// The round button beside the tabs. It opens the gift sheet and is never the selected tab.
    case addGift
}

enum GiftSheetRoute: Identifiable, Equatable {
    case create
    /// A new gift from a person's screen: the sheet starts with that person already in it.
    case createWithPerson(personID: String)
    case edit(giftID: String)

    var id: String {
        switch self {
        case .create: "create"
        case .createWithPerson(let personID): "create-with-\(personID)"
        case .edit(let giftID): "edit-\(giftID)"
        }
    }

    /// The person a new gift starts with, if it was opened from their screen.
    var prefilledPersonID: String? {
        if case .createWithPerson(let personID) = self { return personID }
        return nil
    }

    var editingGiftID: String? {
        if case .edit(let giftID) = self { return giftID }
        return nil
    }

    var mode: GiftSheetMode {
        editingGiftID == nil ? .create : .edit
    }
}

@MainActor
@Observable
final class AppRouter {
    var tab: AppTab = .home
    var giftSheet: GiftSheetRoute?
    /// The person whose screen is in front, so a gift added from there starts with them.
    var visiblePersonID: String?
    /// The year review story on screen, built from the journal as it was when it opened.
    private(set) var yearReview: YearReview?
    private let analytics: AnalyticsGateway

    init(
        launchEnvironment: [String: String] = ProcessInfo.processInfo.environment,
        analytics: AnalyticsGateway = NoopAnalyticsGateway()
    ) {
        self.analytics = analytics
        if let rawTab = launchEnvironment["KS_TAB"], let tab = AppTab(rawValue: rawTab) {
            self.tab = tab
        }
        if launchEnvironment["KS_SHEET"] != nil {
            giftSheet = .create
        }
    }

    /// A tap on the tab bar. Programmatic switches set `tab` directly so they are not counted.
    func selectTab(_ tab: AppTab) {
        guard self.tab != tab else { return }
        self.tab = tab
        analytics.track(.tabSelected(tab: tab.rawValue))
    }

    /// Settings is a screen of the Home tab; it keeps the event it had as a tab of its own.
    func noteSettingsOpened() {
        analytics.track(.tabSelected(tab: "settings"))
    }

    /// Opens a new gift; from a person's screen it starts with that person and reports that screen as its source.
    func presentNewGift(from source: GiftSheetSource) {
        giftSheet = visiblePersonID.map { .createWithPerson(personID: $0) } ?? .create
        analytics.track(.giftSheetOpened(mode: .create, source: visiblePersonID == nil ? source : .personDetail))
    }

    func presentEditGift(id: String) {
        giftSheet = .edit(giftID: id)
        analytics.track(.giftSheetOpened(mode: .edit, source: .giftDetail))
    }

    func presentYearReview(_ review: YearReview, isCurrentYear: Bool) {
        guard yearReview == nil else { return }
        yearReview = review
        analytics.track(.yearReviewOpened(isCurrentYear: isCurrentYear, giftsCount: review.giftCount))
    }

    func dismissYearReview() {
        yearReview = nil
    }

    /// Closes the gift sheet; a swipe-down or Cancel counts as `cancelled`.
    func dismissGiftSheet(outcome: GiftSheetOutcome = .cancelled) {
        guard let route = giftSheet else { return }
        giftSheet = nil
        analytics.track(.giftSheetClosed(mode: route.mode, outcome: outcome))
    }
}
