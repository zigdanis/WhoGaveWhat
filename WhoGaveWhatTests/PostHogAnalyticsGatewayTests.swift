import Foundation
import PostHog
import Testing

@testable import WhoGaveWhat

struct PostHogAnalyticsGatewayTests {
    /// Runs a throwaway SDK instance so PostHog itself builds the event and passes it through the
    /// before-send chain; the recorder after the tagging block drops it, so nothing is queued or sent.
    @Test func taggingAddsTheEnvironmentToEveryEvent() {
        let config = PostHogConfig(projectToken: "phc_test_tagging", host: "http://127.0.0.1:9")
        config.captureApplicationLifecycleEvents = false
        // The test host is the app: nothing may hook its classes or capture on another thread.
        config.enableSwizzling = false
        config.preloadFeatureFlags = false
        var seen: [String: [String: Any]] = [:]
        config.setBeforeSend(
            PostHogAnalyticsGateway.tagging(environment: "testflight"),
            { event in
                seen[event.event] = event.properties
                return nil
            })
        let posthog = PostHogSDK.with(config)
        defer { posthog.close() }

        posthog.capture("Application Installed", properties: ["version": "1.0"])

        let installed = seen["Application Installed"]
        #expect(installed?["app_environment"] as? String == "testflight")
        #expect(installed?["version"] as? String == "1.0")
    }
}
