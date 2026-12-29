import SwiftUI

/// The year review: one highlight per page, moved by swiping or Next and never on its own, ending with a
/// picture to share. It shows the review it was opened with.
struct YearReviewStory: View {
    let review: YearReview
    let onClose: () -> Void
    private let pages: [YearReviewPage]
    @State private var page = YearReviewPage.overview
    @State private var sharedImage: ExportedFile?
    @State private var sharingFailed = false
    @Environment(\.analytics) private var analytics
    @Environment(\.compactVerticalSpace) private var isCompact
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(review: YearReview, onClose: @escaping () -> Void) {
        self.review = review
        self.onClose = onClose
        pages = YearReviewPage.pages(for: review)
    }

    var body: some View {
        VStack(spacing: isCompact ? 8 : 16) {
            topBar
            TabView(selection: $page) {
                ForEach(pages, id: \.self) { item in
                    YearReviewPageView(review: review, page: item, isCurrent: item == page)
                        .tag(item)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            mainButton
        }
        .padding(.vertical, isCompact ? 8 : 12)
        .foregroundStyle(Color.onFill)
        .background {
            LinearGradient(colors: [Color.brandFill, Color.brandDeep], startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
        }
        .accessibilityAction(.escape, onClose)
        .sheet(item: $sharedImage) { file in
            ActivityShareSheet(url: file.url)
                .presentationDetents([.medium, .large])
                .ignoresSafeArea()
        }
        .alert("Couldn't create the picture", isPresented: $sharingFailed) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Try again in a moment.")
        }
    }

    private var index: Int { pages.firstIndex(of: page) ?? 0 }

    private var topBar: some View {
        HStack(spacing: 12) {
            HStack(spacing: 6) {
                ForEach(pages, id: \.self) { item in
                    Capsule()
                        .fill(Color.onFill.opacity(item == page ? 1 : 0.35))
                        .frame(width: item == page ? 22 : 8, height: 8)
                }
            }
            .animation(reduceMotion ? nil : .snappy, value: page)
            .accessibilityElement()
            .accessibilityLabel("Page \(index + 1) of \(pages.count)")
            .accessibilityIdentifier("year-review.page")
            Spacer()
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 15, weight: .bold))
                    .frame(width: 44, height: 44)
                    .background(Color.onFill.opacity(0.18), in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close")
            .accessibilityIdentifier("year-review.close")
        }
        .padding(.horizontal, 20)
    }

    private var mainButton: some View {
        Button(action: page == .share ? share : showNext) {
            Group {
                if page == .share {
                    Label("Share", systemImage: "square.and.arrow.up")
                } else {
                    Text("Next")
                }
            }
            .font(Font.app(17, .semibold))
            .foregroundStyle(Color.brandDeep)
            .frame(maxWidth: .infinity, minHeight: 52)
            .background(Color.onFill, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .frame(maxWidth: ReadableWidth.content)
        .padding(.horizontal, 24)
        .accessibilityIdentifier(page == .share ? "year-review.share" : "year-review.next")
    }

    private func showNext() {
        guard pages.indices.contains(index + 1) else { return }
        withAnimation(reduceMotion ? nil : .default) { page = pages[index + 1] }
        // Next keeps its place, so VoiceOver is told to start over from the new page's number.
        AccessibilityNotification.ScreenChanged().post()
    }

    private func share() {
        analytics.track(.yearReviewShared)
        do {
            sharedImage = ExportedFile(url: try YearReviewShareImage.write(YearReviewShareContent(review: review)))
        } catch {
            analytics.report(AnalyticsFailure(operation: "share_year_review", error: error))
            sharingFailed = true
        }
    }
}

/// One page: centred while it fits, scrolling when large text or a short window needs more room.
private struct YearReviewPageView: View {
    let review: YearReview
    let page: YearReviewPage
    let isCurrent: Bool
    @ScaledMetric(relativeTo: .largeTitle) private var headlineSize: CGFloat = 52
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        // Read outside the scroll view, which widens with its content: the share card is sized to fit the page.
        GeometryReader { proxy in
            ScrollView {
                content(viewport: proxy.size)
                    .frame(maxWidth: ReadableWidth.content)
                    .padding(.horizontal, 24)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity, minHeight: proxy.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollIndicators(.hidden)
        }
    }

    @ViewBuilder
    private func content(viewport: CGSize) -> some View {
        switch page {
        case .overview:
            VStack(spacing: 28) {
                iconGrid
                texts(
                    caption: Text("Your \(String(review.year)) in gifts"),
                    headline: LocalizedCount.gifts(review.giftCount),
                    detail: Text("\(review.peopleCount) people gave or received them"))
            }
        case .directions:
            if let directions = review.directions {
                VStack(spacing: 24) {
                    caption(Text("Received and given"))
                    directionTile(.received, count: directions.receivedCount)
                    directionTile(.given, count: directions.givenCount)
                }
            }
        case .topPerson:
            if let top = review.topPerson {
                VStack(spacing: 28) {
                    AvatarView(person: top.person, size: .hero)
                        .overlay(Circle().strokeBorder(Color.onFill, lineWidth: 4))
                        .modifier(settling)
                        .accessibilityHidden(true)
                    switch top.role {
                    case .sharedMost:
                        texts(
                            caption: Text("Your gift person of the year"), headline: top.person.name,
                            detail: Text("\(top.giftCount) gifts between you two"))
                    case .gaveMost:
                        texts(
                            caption: Text("Gave the most gifts"), headline: top.person.name,
                            detail: Text(verbatim: LocalizedCount.gifts(top.giftCount)))
                    }
                }
            }
        case .busiestMonth:
            if let month = review.busiestMonth {
                VStack(spacing: 28) {
                    symbol("calendar")
                    texts(
                        caption: Text("Busiest month"), headline: month.title(),
                        detail: Text(verbatim: LocalizedCount.gifts(month.giftCount)))
                }
            }
        case .topOccasion:
            if let occasion = review.topOccasion {
                VStack(spacing: 28) {
                    symbol("party.popper.fill")
                    texts(
                        caption: Text("Top occasion"), headline: occasion.title,
                        detail: Text(verbatim: LocalizedCount.gifts(occasion.giftCount)))
                }
            }
        case .share:
            VStack(spacing: 14) {
                shareCard(viewport: viewport)
                Text("The picture has no names or amounts.")
                    .font(Font.app(14, .regular))
                    .multilineTextAlignment(.center)
                    .foregroundStyle(Color.onFill.opacity(0.85))
            }
        }
    }

    // MARK: Parts

    private var settling: SettlingArt { SettlingArt(isCurrent: isCurrent, reduceMotion: reduceMotion) }

    private func caption(_ text: Text) -> some View {
        text
            .font(Font.app(18, .semibold))
            .multilineTextAlignment(.center)
            .foregroundStyle(Color.onFill.opacity(0.85))
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
    }

    private func texts(caption: Text, headline: String, detail: Text) -> some View {
        VStack(spacing: 8) {
            self.caption(caption)
            Text(verbatim: headline)
                .font(.system(size: headlineSize, weight: .bold, design: .rounded))
                .multilineTextAlignment(.center)
                .lineLimit(8)
                .minimumScaleFactor(0.4)
            detail
                .font(Font.app(18, .regular))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func symbol(_ name: String) -> some View {
        Image(systemName: name)
            .font(.system(size: 52, weight: .semibold))
            .frame(width: AvatarSize.hero.points, height: AvatarSize.hero.points)
            .background(Color.onFill.opacity(0.16), in: Circle())
            .modifier(settling)
            .accessibilityHidden(true)
    }

    private var iconGrid: some View {
        let rows = stride(from: 0, to: review.icons.count, by: 4).map {
            Array(review.icons[$0..<min($0 + 4, review.icons.count)])
        }
        return VStack(spacing: 12) {
            ForEach(rows, id: \.self) { row in
                YearReviewIcons(icons: row, size: 32, tint: Color.onFill.opacity(0.16))
            }
        }
        .modifier(settling)
    }

    private func directionTile(_ direction: GiftDirection, count: Int) -> some View {
        VStack(spacing: 4) {
            if let label = direction.appearance.label {
                Text(label).font(Font.app(18, .semibold))
            }
            Text(verbatim: LocalizedCount.gifts(count))
                .font(.system(size: headlineSize * 0.8, weight: .bold, design: .rounded))
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .minimumScaleFactor(0.4)
        }
        .frame(maxWidth: .infinity)
        .padding(20)
        .background(
            Color.onFill.opacity(0.16),
            in: RoundedRectangle(cornerRadius: DesignMetrics.radiusXLarge, style: .continuous)
        )
        .modifier(settling)
        .accessibilityElement(children: .combine)
    }

    /// The picture as it will be shared, scaled down when the page is narrower or shorter than it.
    private func shareCard(viewport: CGSize) -> some View {
        let size = YearReviewShareCard.size
        let fit = min((viewport.width - 48) / size.width, (viewport.height - 60) / size.height)
        let scale = min(1.2, max(0.7, fit))
        return YearReviewShareCard(content: YearReviewShareContent(review: review))
            .clipShape(RoundedRectangle(cornerRadius: DesignMetrics.radiusXLarge, style: .continuous))
            .scaleEffect(scale)
            .frame(width: size.width * scale, height: size.height * scale)
            .modifier(settling)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("year-review.share-card")
    }
}

/// Grows the page's art from slightly smaller each time its page comes forward. The page left behind
/// shrinks its art only once it is off screen. The size follows `isCurrent` itself, so it cannot stay small.
private struct SettlingArt: ViewModifier {
    let isCurrent: Bool
    let reduceMotion: Bool

    func body(content: Content) -> some View {
        content
            .scaleEffect(isCurrent || reduceMotion ? 1 : 0.8)
            .animation(animation, value: isCurrent)
    }

    private var animation: Animation? {
        if reduceMotion { return nil }
        return isCurrent ? .spring(duration: 0.6, bounce: 0.35).delay(0.1) : .linear(duration: 0.01).delay(0.6)
    }
}

/// The year's gift icons in tiles on a centred line. Decorative, so VoiceOver skips it.
private struct YearReviewIcons: View {
    let icons: [String]
    let size: CGFloat
    let tint: Color

    var body: some View {
        HStack(spacing: size * 0.35) {
            ForEach(icons, id: \.self) { icon in
                GiftSquare(emoji: icon, tint: tint, size: size * 1.8, fontSize: size)
            }
        }
        .accessibilityHidden(true)
    }
}
