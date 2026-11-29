import Foundation
import PostHog

/// Product analytics through PostHog. Events carry only the categories and counts in
/// `AnalyticsEvent`; the SDK adds its anonymous ID, device model and OS version, and its own
/// "Application Opened / Backgrounded / Installed / Updated" lifecycle events.
@MainActor
final class PostHogAnalyticsGateway: AnalyticsGateway {
    init(apiKey: String, host: String, environment: String) {
        PostHogSDK.shared.setup(Self.configuration(apiKey: apiKey, host: host, environment: environment))
        // The SDK keeps an opt-out from the Settings switch of earlier versions; that switch is gone.
        if PostHogSDK.shared.isOptOut() { PostHogSDK.shared.optIn() }
    }

    /// The SDK configuration the app runs with. `then` runs after the app's own before-send blocks;
    /// tests use it to see the events the real configuration produces.
    nonisolated static func configuration(
        apiKey: String, host: String, environment: String, then later: [BeforeSendBlock] = []
    ) -> PostHogConfig {
        let config = PostHogConfig(projectToken: apiKey, host: host)
        config.captureApplicationLifecycleEvents = true
        // SwiftUI screens are reported as explicit events instead of view-controller names.
        config.captureScreenViews = false
        config.captureElementInteractions = false
        config.sessionReplay = false
        // Feature flags are not used, so the app never calls the flags endpoint.
        config.preloadFeatureFlags = false
        config.sendFeatureFlagEvent = false
        // Every event names the build it came from, the lifecycle events setup itself captures included.
        config.setBeforeSend([tagging(environment: environment)] + later)
        return config
    }

    /// Adds `app_environment` to an event; PostHog calls it before an event is stored or sent.
    nonisolated static func tagging(environment: String) -> BeforeSendBlock {
        { event in
            event.properties["app_environment"] = environment
            return event
        }
    }

    func track(_ event: AnalyticsEvent) {
        PostHogSDK.shared.capture(event.name, properties: event.properties.anyValues)
    }

    /// Failures go to the crash reporter; PostHog keeps the product picture only.
    func report(_ failure: AnalyticsFailure) {}

    func update(_ context: AnalyticsContext) {
        PostHogSDK.shared.register(context.properties.anyValues)
    }
}
