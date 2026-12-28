import Foundation
import Observation

/// Tracks days of use and new gifts, and decides when the app asks for an App Store rating.
/// The decision rules live in `ReviewPromptPolicy`; this keeps the stored state, the session and the
/// request that is waiting to be shown.
@MainActor
@Observable
final class ReviewPromptUseCase {
    /// Set when a new gift makes this the moment to ask for an App Store rating;
    /// `AppComposition.presentPendingReviewRequest` asks once the gift sheet has closed.
    private(set) var isRequestPending = false
    private let preferences: PreferencesGateway
    private let policy: ReviewPromptPolicy
    private let version: String
    private let isEnabled: Bool
    private let now: () -> Date
    private let calendar: Calendar
    /// A failed save or a deletion this session: not a moment to ask.
    @ObservationIgnored private var hadSetbackThisSession = false
    @ObservationIgnored private var requestedThisSession = false

    init(
        preferences: PreferencesGateway,
        policy: ReviewPromptPolicy = ReviewPromptPolicy(),
        version: String = ReviewPromptUseCase.bundleVersion,
        isEnabled: Bool = true,
        now: @escaping () -> Date = { Date() },
        calendar: Calendar = .autoupdatingCurrent
    ) {
        self.preferences = preferences
        self.policy = policy
        self.version = version
        self.isEnabled = isEnabled
        self.now = now
        self.calendar = calendar
    }

    nonisolated static var bundleVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"
    }

    func appBecameActive() {
        update { policy.recordingActiveDay($0, now: now(), calendar: calendar) }
    }

    /// The app left the screen: a waiting request is dropped and the next foreground use is a new session.
    func appEnteredBackground() {
        hadSetbackThisSession = false
        requestedThisSession = false
        isRequestPending = false
    }

    /// A failed save or a deletion: no rating request this session, including one already waiting.
    func noteSetback() {
        hadSetbackThisSession = true
        isRequestPending = false
    }

    /// Counts a newly created gift and makes the request pending when this is the moment to ask.
    /// A request that is already waiting stays.
    func newGiftSaved(giftsCount: Int, peopleCount: Int) {
        // A session that runs past midnight is already on the next day of use.
        update { policy.recordingNewGift(policy.recordingActiveDay($0, now: now(), calendar: calendar)) }
        guard isEnabled, !hadSetbackThisSession, !requestedThisSession else { return }
        if policy.shouldRequest(
            preferences.reviewPromptState, now: now(), version: version,
            giftsCount: giftsCount, peopleCount: peopleCount)
        {
            isRequestPending = true
        }
    }

    /// The moment passed without a request, e.g. the user left Home; a later new gift can try again.
    func requestSkipped() {
        isRequestPending = false
    }

    /// Records the waiting request as handed to the system and returns its analytics event; nil when
    /// nothing was waiting.
    func requestPresented(giftsCount: Int, peopleCount: Int) -> AnalyticsEvent? {
        guard isRequestPending else { return nil }
        isRequestPending = false
        requestedThisSession = true
        let date = now()
        update { policy.recordingRequest($0, now: date, version: version) }
        let state = preferences.reviewPromptState
        return .reviewPromptRequested(
            activeDays: state.activeDays,
            daysSinceFirstLaunch: policy.daysSinceFirstActive(state, now: date, calendar: calendar),
            giftsCount: giftsCount,
            peopleCount: peopleCount,
            requestNumber: state.requestCount)
    }

    private func update(_ change: (ReviewPromptState) -> ReviewPromptState) {
        preferences.setReviewPromptState(change(preferences.reviewPromptState))
    }
}
