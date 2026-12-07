import Foundation

/// Best-effort icon and price inference. The request body is the gift name and the currency. A successful answer
/// is never nil, even with no icon, price or candidates: the name was answered. Nil means the request failed
/// (offline, rate limited, a server error, an unreadable body), and a failure is never cached, so it is asked again.
@MainActor
final class CloudGiftIconGateway: GiftIntelligenceGateway {
    nonisolated static let endpoint = URL(string: "https://whogavewhat-icons.zigdanis.workers.dev")!
    typealias Transport = @MainActor (URLRequest) async throws -> (Data, URLResponse)

    private struct IconResponse: Decodable {
        let emoji: String?
        let price: Double?
        let alternatives: [String]
        /// Two or three emoji in one icon, the shown `emoji` last; absent for a single icon and from older servers.
        let composite: String?

        enum CodingKeys: String, CodingKey { case emoji, price, alternatives, composite }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            emoji = try container.decodeIfPresent(String.self, forKey: .emoji)
            // A malformed price or list must not discard a good icon. Older servers send no list.
            price = try? container.decodeIfPresent(Double.self, forKey: .price)
            alternatives = (try? container.decodeIfPresent([String].self, forKey: .alternatives)) ?? []
            composite = try? container.decodeIfPresent(String.self, forKey: .composite)
        }
    }

    /// The largest amount the app accepts as an estimate; the server never returns more.
    private static let maximumPrice = 10_000_000.0

    private let preferences: PreferencesGateway
    private let baseURL: URL
    private let transport: Transport
    private let now: @MainActor () -> Date
    private let analytics: AnalyticsGateway
    private var backoffUntil = Date.distantPast
    private var cache: [String: GiftIntelligenceResult] = [:]
    private var cacheOrder: [String] = []

    init(
        preferences: PreferencesGateway,
        endpoint: URL = CloudGiftIconGateway.endpoint,
        now: @escaping @MainActor () -> Date = { Date() },
        transport: Transport? = nil,
        analytics: AnalyticsGateway = NoopAnalyticsGateway()
    ) {
        self.preferences = preferences
        baseURL = endpoint
        self.now = now
        self.analytics = analytics
        if let transport {
            self.transport = transport
        } else {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.timeoutIntervalForRequest = 8
            configuration.timeoutIntervalForResource = 8
            configuration.httpCookieStorage = nil
            configuration.httpShouldSetCookies = false
            configuration.urlCache = nil
            configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
            let session = URLSession(configuration: configuration)
            self.transport = { request in try await session.data(for: request) }
        }
    }

    var isAvailable: Bool { true }
    func prewarm() {}

    static func normalizedName(_ name: String) -> String {
        String(name.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(80))
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func suggestGift(named name: String, currency: SupportedCurrency) async -> GiftIntelligenceResult? {
        let normalized = Self.normalizedName(name)
        guard !Task.isCancelled, normalized.count >= 2 else { return nil }
        let installID = preferences.installID
        // The estimate is in the requested currency, so each currency has its own entry.
        let cacheKey = "\(currency.code)\n\(normalized)"
        if let cached = cache[cacheKey] { return cached }
        guard now() >= backoffUntil else { return nil }

        var request = URLRequest(url: baseURL.appendingPathComponent("v1/gift-icon"), timeoutInterval: 8)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(installID, forHTTPHeaderField: "X-Install-ID")
        request.httpBody = try? JSONEncoder().encode(["name": normalized, "currency": currency.code])

        do {
            let (data, response) = try await transport(request)
            // A cancelled edit must not publish or cache a late answer.
            guard !Task.isCancelled, let response = response as? HTTPURLResponse else { return nil }
            if response.statusCode == 429 || response.statusCode == 503 {
                // The server says how long to wait: briefly after a provider hiccup, until tomorrow
                // for a spent budget. A rate limit is never retried sooner than a minute.
                let retryAfter = response.value(forHTTPHeaderField: "Retry-After").flatMap(Double.init) ?? 60
                let minimum: TimeInterval = response.statusCode == 429 ? 60 : 15
                backoffUntil = now().addingTimeInterval(min(max(minimum, retryAfter), 86_400))
                return nil
            }
            guard response.statusCode == 200 else {
                analytics.report(
                    AnalyticsFailure(
                        operation: "cloud_icon_request", message: "HTTP \(response.statusCode)",
                        details: ["status": .int(response.statusCode)]))
                return nil
            }
            let decoded = try JSONDecoder().decode(IconResponse.self, from: data)
            // The server applies the confidence thresholds and returns no emoji or price below them.
            // The price is not snapped: for money it can be an amount written in the name.
            let single = decoded.emoji.flatMap(GiftEmoji.validated)
            let value = decoded.price.flatMap(Self.validatedPrice)
            // A composite is shown first. It only counts with a shown emoji that it ends with; after it the cycle
            // offers that emoji, then each other part on its own, then the ranked candidates.
            let composite = single.flatMap { single in
                decoded.composite.flatMap(GiftEmoji.validatedComposite).flatMap {
                    GiftEmoji.parts(of: $0).last == single ? $0 : nil
                }
            }
            let emoji = composite ?? single
            let parts = composite.map { GiftEmoji.parts(of: $0).reversed() } ?? []
            let alternatives = parts + decoded.alternatives
            // Nothing usable is still an answer, so asking again would only repeat it.
            let result = GiftIntelligenceResult(emoji: emoji, value: value, alternatives: alternatives)
            cache[cacheKey] = result
            cacheOrder.append(cacheKey)
            if cacheOrder.count > 100 {
                cache.removeValue(forKey: cacheOrder.removeFirst())
            }
            return result
        } catch let error as DecodingError {
            analytics.report(AnalyticsFailure(operation: "cloud_icon_decode", error: error))
            return nil
        } catch {
            // Being offline or cancelled is ordinary; anything else is worth a look.
            if !(error is URLError || error is CancellationError) {
                analytics.report(AnalyticsFailure(operation: "cloud_icon_request", error: error))
            }
            return nil
        }
    }

    private static func validatedPrice(_ price: Double) -> Int? {
        guard price.isFinite, price > 0, price <= maximumPrice else { return nil }
        let rounded = Int(price.rounded())
        return rounded > 0 ? rounded : nil
    }
}
