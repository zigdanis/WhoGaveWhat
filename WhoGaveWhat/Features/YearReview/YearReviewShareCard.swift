import SwiftUI

/// Everything the shared picture shows. It leaves the user's hands, so it carries no names, no amounts and
/// no occasion the user typed. An imported backup can hold any text as an icon, so only emoji are kept.
struct YearReviewShareContent: Equatable {
    let year: Int
    let giftCount: Int
    let peopleCount: Int
    let directions: YearReview.Directions?
    let busiestMonth: String?
    let topOccasion: String?
    let icons: [String]

    init(review: YearReview, locale: Locale = .current) {
        year = review.year
        giftCount = review.giftCount
        peopleCount = review.peopleCount
        directions = review.directions.flatMap { $0.receivedCount + $0.givenCount > 0 ? $0 : nil }
        busiestMonth = review.busiestMonth?.title(locale: locale)
        topOccasion = review.topOccasion.flatMap { $0.isBuiltIn ? $0.title : nil }
        icons = review.icons.filter { GiftEmoji.validated($0) != nil || GiftEmoji.validatedComposite($0) != nil }
    }
}

/// The picture itself, always the same size, light and at one text size, whatever the device uses.
struct YearReviewShareCard: View {
    static let size = CGSize(width: 360, height: 450)

    let content: YearReviewShareContent

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Who gave what")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Color.brand)
            Text("Your \(String(content.year)) in gifts")
                .font(.system(size: 30, weight: .bold, design: .rounded))
                .padding(.top, 4)
            icons
                .padding(.top, 20)
            Spacer(minLength: 12)
            Text(verbatim: LocalizedCount.gifts(content.giftCount))
                .font(.system(size: 46, weight: .bold, design: .rounded))
                .foregroundStyle(Color.brand)
            Text(verbatim: LocalizedCount.people(content.peopleCount))
                .font(.system(size: 17, weight: .semibold))
            if let directions = content.directions {
                Text("\(directions.receivedCount) received · \(directions.givenCount) given")
                    .font(.system(size: 15))
                    .foregroundStyle(Color.textSecondary)
                    .padding(.top, 2)
            }
            if content.busiestMonth != nil || content.topOccasion != nil {
                HStack(alignment: .top, spacing: 12) {
                    if let month = content.busiestMonth { highlight("Busiest month", value: month) }
                    if let occasion = content.topOccasion { highlight("Top occasion", value: occasion) }
                }
                .padding(.top, 18)
            }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.5)
        .foregroundStyle(Color.textPrimary)
        .padding(28)
        .frame(width: Self.size.width, height: Self.size.height, alignment: .leading)
        .background {
            LinearGradient(colors: [Color.white, Color.receivedTint], startPoint: .top, endPoint: .bottom)
        }
        .environment(\.colorScheme, .light)
        .dynamicTypeSize(.large)
    }

    /// Up to two rows of six.
    private var icons: some View {
        let rows = stride(from: 0, to: content.icons.count, by: 6).map {
            Array(content.icons[$0..<min($0 + 6, content.icons.count)])
        }
        return VStack(alignment: .leading, spacing: 8) {
            ForEach(rows, id: \.self) { row in
                HStack(spacing: 8) {
                    ForEach(row, id: \.self) { icon in
                        GiftSquare(emoji: icon, tint: Color.receivedTint, size: 44, fontSize: 24)
                    }
                }
            }
        }
        .accessibilityHidden(true)
    }

    private func highlight(_ caption: LocalizedStringKey, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(caption)
                .font(.system(size: 13))
                .foregroundStyle(Color.textSecondary)
            Text(verbatim: value)
                .font(.system(size: 18, weight: .semibold))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Writes the card as a PNG for the share sheet.
@MainActor
enum YearReviewShareImage {
    static let scale: CGFloat = 3

    struct RenderingError: Error {}

    static func write(_ content: YearReviewShareContent, to directory: URL = .temporaryDirectory) throws -> URL {
        let renderer = ImageRenderer(content: YearReviewShareCard(content: content))
        renderer.scale = scale
        renderer.isOpaque = true
        guard let data = renderer.uiImage?.pngData() else { throw RenderingError() }
        let url = directory.appending(path: "Who Gave What \(content.year).png")
        try data.write(to: url, options: .atomic)
        return url
    }
}
