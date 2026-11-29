import Foundation
import PostHog
import Testing

@testable import WhoGaveWhat

struct PostHogAnalyticsGatewayTests {
    /// Runs a throwaway SDK instance on the app's own configuration, so PostHog itself builds the
    /// event and passes it through the app's before-send chain. The recorder at the end of the chain
    /// drops every event and the network is stubbed, so nothing is queued or sent.
    @Test func everyEventCarriesTheEnvironment() {
        var seen: [String: [String: Any]] = [:]
        let config = PostHogAnalyticsGateway.configuration(
            apiKey: "phc_test_tagging", host: "https://posthog.invalid", environment: "testflight",
            then: [
                { event in
                    seen[event.event] = event.properties
                    return nil
                }
            ])
        // The test host is the app: nothing may hook its classes, react to its launch or reach the network.
        config.captureApplicationLifecycleEvents = false
        config.enableSwizzling = false
        config.urlSessionConfiguration = OfflineURLProtocol.sessionConfiguration
        let posthog = PostHogSDK.with(config)
        defer { posthog.close() }

        posthog.capture("Application Installed", properties: ["version": "1.0"])

        let installed = seen["Application Installed"]
        #expect(installed?["app_environment"] as? String == "testflight")
        #expect(installed?["version"] as? String == "1.0")
    }
}
