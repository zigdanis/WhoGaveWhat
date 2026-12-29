import SwiftUI

/// The year review: a gift box opens onto one highlight per page, moved by swiping or Next and never on its
/// own, ending with a picture to share. It shows the review it was opened with.
struct YearReviewStory: View {
    let review: YearReview
    let onClose: () -> Void
    private let pages: [YearReviewPage]
    @State private var page = YearReviewPage.overview
    @State private var isUnwrapped = false
    /// The page whose celebration Share, Close or the background ended; turning the page allows the next one.
    @State private var stoppedPage: YearReviewPage?
    @State private var isClosing = false
    @State private var sharedImage: ExportedFile?
    @State private var sharingFailed = false
    @Environment(\.analytics) private var analytics
    @Environment(\.compactVerticalSpace) private var isCompact
    @Environment(\.haptics) private var haptics
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var isVoiceOverOn

    init(review: YearReview, onClose: @escaping () -> Void) {
        self.review = review
        self.onClose = onClose
        pages = YearReviewPage.pages(for: review)
    }

    var body: some View {
        VStack(spacing: isCompact ? 8 : 16) {
            topBar
                .opacity(isOpen ? 1 : 0)
                .accessibilityHidden(!isOpen)
                .overlay(alignment: .trailing) { closeButton.padding(.horizontal, 20) }
            TabView(selection: $page) {
                ForEach(pages, id: \.self) { item in
                    YearReviewPageView(review: review, page: item, isCurrent: isOpen && item == page)
                        .tag(item)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .opacity(isOpen ? 1 : 0)
            .allowsHitTesting(isOpen)
            .accessibilityHidden(!isOpen)
            mainButton
                .opacity(isOpen ? 1 : 0)
                .disabled(!isOpen)
                .accessibilityHidden(!isOpen)
        }
        .overlay {
            if !isOpen {
                YearReviewGiftBox(isClosing: isClosing, onOpen: unwrap)
                    .transition(.scale(scale: 2.4).combined(with: .opacity))
            }
        }
        .padding(.vertical, isCompact ? 8 : 12)
        .foregroundStyle(Color.onFill)
        .background {
            LinearGradient(colors: [page.backdrop.top, page.backdrop.bottom], startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
                .animation(.easeInOut(duration: 0.5), value: page)
            if let celebration, celebration.isBehindContent {
                YearReviewCelebrationView(celebration: celebration)
                    .id(page)
                    .transition(.identity)
            }
        }
        .overlay {
            if let celebration, !celebration.isBehindContent {
                YearReviewCelebrationView(celebration: celebration)
                    .id(page)
                    .transition(.identity)
            }
        }
        .task(id: Arrival(page: isOpen ? page : nil, reduceMotion: reduceMotion), greetPage)
        .onChange(of: scenePhase) { _, phase in
            // After a stay in the background the rockets would all go off at once.
            if phase == .background, isOpen { stoppedPage = page }
        }
        .accessibilityAction(.escape, close)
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

    /// The gift box is all motion, so it is skipped with Reduce Motion and for VoiceOver.
    private var isOpen: Bool { isUnwrapped || reduceMotion || isVoiceOverOn }

    private func unwrap() {
        guard !isClosing else { return }
        withAnimation(.easeOut(duration: 0.35)) { isUnwrapped = true }
    }

    /// The celebration of the page on screen, unless it was stopped.
    private var celebration: YearReviewCelebration? {
        guard isOpen, !isClosing, !reduceMotion, stoppedPage != page else { return nil }
        return page.celebration(for: review)
    }

    /// Marks a page that has no celebration, or comes forward with Reduce Motion, with one soft tap.
    @Sendable private func greetPage() async {
        guard isOpen, !isClosing else { return }
        // Turning off the setting that skipped the box must not bring it back.
        isUnwrapped = true
        if stoppedPage != page { stoppedPage = nil }
        if celebration == nil, stoppedPage == nil { haptics.play(.softImpact) }
    }

    private func close() {
        isClosing = true
        stoppedPage = page
        onClose()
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
        }
        .frame(minHeight: 44)
        .padding(.horizontal, 20)
    }

    private var closeButton: some View {
        Button(action: close) {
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
            .foregroundStyle(page.backdrop.bottom)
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
        stoppedPage = page
        analytics.track(.yearReviewShared)
        do {
            sharedImage = ExportedFile(url: try YearReviewShareImage.write(YearReviewShareContent(review: review)))
        } catch {
            analytics.report(AnalyticsFailure(operation: "share_year_review", error: error))
            sharingFailed = true
        }
    }
}

/// A page coming forward.
private struct Arrival: Equatable {
    let page: YearReviewPage?
    let reduceMotion: Bool
}

/// One page: centred while it fits, scrolling when large text or a short window needs more room.
private struct YearReviewPageView: View {
    let review: YearReview
    let page: YearReviewPage
    let isCurrent: Bool
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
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
                iconGrid(review.icons, size: 46)
                texts(caption: Text("Your \(String(review.year)) in gifts")) {
                    countUp(review.giftCount, text: LocalizedCount.gifts)
                } detail: {
                    Text("\(review.peopleCount) people gave or received them")
                }
            }
        case .directions:
            if let directions = review.directions {
                VStack(spacing: 24) {
                    caption(Text("Received and given"))
                    directionTile(.received, count: directions.receivedCount)
                        .modifier(appear(1))
                    directionTile(.given, count: directions.givenCount)
                        .modifier(appear(3))
                }
            }
        case .topGivers:
            leaderboard(Text("Top giver of the year"), leaders: review.topGivers)
        case .topRecipients:
            leaderboard(Text("Top recipient of the year"), leaders: review.topRecipients)
        case .closestPerson:
            if let closest = review.closestPerson {
                VStack(spacing: 28) {
                    portrait(closest.person)
                    texts(caption: Text("Your gift person of the year")) {
                        Text(verbatim: closest.person.name)
                    } detail: {
                        Text("\(closest.giftCount) gifts between you two")
                    }
                }
            }
        case .busiestMonth:
            if let month = review.busiestMonth {
                VStack(spacing: 28) {
                    iconGrid(Array(month.icons.prefix(8)), size: 46)
                    texts(caption: Text("Busiest month")) {
                        Text(verbatim: month.title())
                    } detail: {
                        countUp(month.giftCount, text: LocalizedCount.gifts)
                    }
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

    private func appear(_ order: Int = 0) -> Appear {
        Appear(isCurrent: isCurrent, reduceMotion: reduceMotion, order: order)
    }

    private func caption(_ text: Text) -> some View {
        text
            .font(Font.app(18, .semibold))
            .multilineTextAlignment(.center)
            .foregroundStyle(Color.onFill.opacity(0.85))
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
    }

    private func texts(
        caption: Text, @ViewBuilder headline: () -> some View, @ViewBuilder detail: () -> some View
    ) -> some View {
        VStack(spacing: 8) {
            self.caption(caption)
            headline()
                .font(.system(size: headlineSize, weight: .bold, design: .rounded))
                .multilineTextAlignment(.center)
                .lineLimit(8)
                .minimumScaleFactor(0.4)
            detail()
                .font(Font.app(18, .regular))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// The count climbs from zero each time the page comes forward.
    private func countUp(_ count: Int, text: @escaping (Int) -> String) -> some View {
        CountUpText(value: isCurrent || reduceMotion ? Double(count) : 0, count: count, text: text)
            .animation(
                reduceMotion
                    ? nil : isCurrent ? .easeOut(duration: 1.1).delay(0.15) : .linear(duration: 0.01).delay(0.6),
                value: isCurrent)
    }

    /// The winner under a crown, then the runners-up.
    @ViewBuilder
    private func leaderboard(_ title: Text, leaders: [YearReview.PersonCount]) -> some View {
        if let winner = leaders.first {
            VStack(spacing: 28) {
                portrait(winner.person)
                    .overlay(alignment: .top) {
                        Text(verbatim: "👑")
                            .font(.system(size: 54))
                            .modifier(appear(5))
                            .offset(y: -42)
                            .accessibilityHidden(true)
                    }
                    .padding(.top, 36)
                texts(caption: title) {
                    Text(verbatim: winner.person.name)
                } detail: {
                    countUp(winner.giftCount, text: LocalizedCount.gifts)
                }
                if leaders.count > 1 {
                    VStack(spacing: 0) {
                        ForEach(Array(leaders.dropFirst().enumerated()), id: \.element.id) { index, leader in
                            if index > 0 {
                                Rectangle().fill(Color.onFill.opacity(0.2)).frame(height: 1).padding(.horizontal, 16)
                            }
                            runnerUp(leader, place: index + 2)
                        }
                    }
                    .background(
                        Color.onFill.opacity(0.14),
                        in: RoundedRectangle(cornerRadius: DesignMetrics.radiusXLarge, style: .continuous)
                    )
                    .modifier(appear(6))
                }
            }
        }
    }

    private func runnerUp(_ leader: YearReview.PersonCount, place: Int) -> some View {
        HStack(spacing: 12) {
            Text(verbatim: "\(place)")
                .font(Font.app(17, .bold, rounded: true))
            AvatarView(person: leader.person, size: .compact)
                .accessibilityHidden(true)
            // Accessibility text sizes need the row's full width for the name.
            let layout =
                dynamicTypeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2)) : AnyLayout(HStackLayout(spacing: 12))
            layout {
                Text(verbatim: leader.person.name)
                    .font(Font.app(17, .semibold))
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(verbatim: LocalizedCount.gifts(leader.giftCount))
                    .font(Font.app(15, .regular))
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .accessibilityElement(children: .combine)
    }

    private func portrait(_ person: Person) -> some View {
        AvatarView(person: person, size: .hero)
            .overlay(Circle().strokeBorder(Color.onFill, lineWidth: 4))
            .modifier(appear())
            .accessibilityHidden(true)
    }

    /// Gift icons, four to a row, that fade in one after another.
    private func iconGrid(_ icons: [String], size: CGFloat) -> some View {
        let rows = stride(from: 0, to: icons.count, by: 4).map { Array($0..<min($0 + 4, icons.count)) }
        return VStack(spacing: 12) {
            ForEach(rows, id: \.self) { row in
                HStack(spacing: size * 0.35) {
                    ForEach(row, id: \.self) { index in
                        GiftIconText(icon: icons[index], size: size)
                            .frame(width: size * 1.4, height: size * 1.4)
                            .modifier(appear(index))
                    }
                }
            }
        }
        .accessibilityHidden(true)
    }

    private func directionTile(_ direction: GiftDirection, count: Int) -> some View {
        VStack(spacing: 4) {
            if let label = direction.appearance.label {
                Text(label).font(Font.app(18, .semibold))
            }
            countUp(count, text: LocalizedCount.gifts)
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
            .modifier(appear())
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("year-review.share-card")
    }
}

/// Fades a piece in while it rises into place, after the pieces before it. The page left behind hides its pieces
/// only once it is off screen. The state follows `isCurrent` itself, so a piece cannot stay hidden.
private struct Appear: ViewModifier {
    let isCurrent: Bool
    let reduceMotion: Bool
    let order: Int

    func body(content: Content) -> some View {
        let isShown = isCurrent || reduceMotion
        content
            .opacity(isShown ? 1 : 0)
            .offset(y: isShown ? 0 : 18)
            .animation(animation, value: isCurrent)
    }

    private var animation: Animation? {
        if reduceMotion { return nil }
        return isCurrent
            ? .smooth(duration: 0.5).delay(0.1 + 0.05 * Double(order))
            : .linear(duration: 0.01).delay(0.6)
    }
}

/// A count on its way to `count`. VoiceOver reads only where it ends.
private struct CountUpText: View, Animatable {
    var value: Double
    let count: Int
    let text: (Int) -> String

    nonisolated var animatableData: Double {
        get { value }
        set { value = newValue }
    }

    var body: some View {
        Text(verbatim: text(Int(value.rounded())))
            .monospacedDigit()
            .accessibilityLabel(text(count))
    }
}

/// The closed gift the story starts with. It shakes harder and harder, then opens by itself; a tap opens it sooner.
private struct YearReviewGiftBox: View {
    let isClosing: Bool
    let onOpen: () -> Void
    @State private var tilt = 0.0
    @State private var swelling = 1.0
    @Environment(\.haptics) private var haptics

    var body: some View {
        Button(action: onOpen) {
            Text(verbatim: "🎁")
                .font(.system(size: 150))
                .rotationEffect(.degrees(tilt), anchor: .bottom)
                .scaleEffect(swelling)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // The close button above stays reachable.
        .padding(.top, 70)
        .accessibilityIdentifier("year-review.gift-box")
        .task(id: isClosing) {
            guard !isClosing else { return }
            do {
                try await Task.sleep(for: .seconds(0.45))
                for shake in 1...7 {
                    let reach = 4 + 2 * Double(shake)
                    withAnimation(.easeInOut(duration: 0.14)) {
                        tilt = shake.isMultiple(of: 2) ? reach : -reach
                        swelling = 1 + 0.03 * Double(shake)
                    }
                    haptics.play(.selection)
                    try await Task.sleep(for: .seconds(0.15))
                }
                onOpen()
            } catch {
                // Tapped open or closed first.
            }
        }
    }
}
