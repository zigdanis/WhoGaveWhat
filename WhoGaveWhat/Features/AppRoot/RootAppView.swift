import StoreKit
import SwiftUI

/// Three navigation stacks (Home, People, Insights) under a native tab bar, with a round "Add a gift" button
/// beside the tabs.
struct RootAppView: View {
    let composition: AppComposition
    @Environment(\.requestReview) private var requestReview
    @Environment(\.adaptiveLayout) private var layout
    @Environment(\.haptics) private var haptics

    var body: some View {
        TabView(selection: tabSelection) {
            stack(.home, "Home", image: "Home") {
                HomeView(composition: composition)
                    .tabRootTitle("Who gave what")
            }
            stack(.people, "People", image: "People") {
                PeopleView(composition: composition)
                    .tabRootTitle("People")
            }
            stack(.insights, "Insights", image: "Insights") {
                InsightsView(composition: composition)
                    .tabRootTitle("Insights")
            }
            if showsAddTab {
                // Never opens: selecting it adds a gift.
                Tab(value: AppTab.addGift, role: .standout) {
                    Color.clear
                } label: {
                    Label {
                        TabRole.drawsStandoutAsButton ? Text("Add a gift") : Text("Add")
                    } icon: {
                        AddTabIcon.image
                    }
                }
            }
        }
        .tint(Color.brand)
        .minimizingTabBar()
        .sheet(item: giftSheetBinding) { route in
            AddGiftSheet(route: route, composition: composition)
        }
        .fullScreenCover(item: yearReviewBinding) { review in
            YearReviewStory(review: review) { composition.router.dismissYearReview() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged).receive(on: DispatchQueue.main)) { _ in
            composition.refreshToday()
        }
        .task(id: composition.reviewPrompt.isRequestPending) {
            await composition.presentPendingReviewRequest(present: { requestReview() })
        }
    }

    /// One tab: a navigation stack that pushes `PersonDetailView` for any entity id.
    /// `image` is a custom (template-rendered) asset name from `Assets.xcassets`.
    private func stack<Content: View>(
        _ value: AppTab, _ title: LocalizedStringKey, image: String,
        @ViewBuilder _ content: () -> Content
    ) -> some TabContent<AppTab> {
        Tab(title, image: image, value: value) {
            PushingStack {
                content()
                    .navigationDestination(for: String.self) { id in
                        PersonDetailView(entityId: id, composition: composition)
                    }
                    .navigationDestination(for: Gift.self) { gift in
                        GiftDetailView(giftId: gift.id, composition: composition)
                    }
            }
        }
    }

    private var tabSelection: Binding<AppTab> {
        Binding(
            get: { composition.router.tab },
            set: { tab in
                guard tab == .addGift else { return composition.router.selectTab(tab) }
                haptics.play(.softImpact)
                composition.router.presentNewGift(from: .floatingButton)
            })
    }

    /// An empty journal has the welcome card's button instead, and an iPad's tab bar sits at the top, out of reach.
    private var showsAddTab: Bool {
        !layout.placesAddActionInToolbar && !(composition.data.gifts.isEmpty && composition.data.people.isEmpty)
    }

    private var giftSheetBinding: Binding<GiftSheetRoute?> {
        Binding(
            get: { composition.router.giftSheet },
            // Only a dismissal arrives here; presenting goes through the router's tracked methods.
            set: { if $0 == nil { composition.router.dismissGiftSheet() } })
    }

    private var yearReviewBinding: Binding<YearReview?> {
        Binding(
            get: { composition.router.yearReview },
            set: { if $0 == nil { composition.router.dismissYearReview() } })
    }
}

/// A navigation stack whose content can also push through `PushButton`.
private struct PushingStack<Root: View>: View {
    @ViewBuilder var root: Root
    @State private var path = NavigationPath()

    var body: some View {
        NavigationStack(path: $path) { root }
            .environment(\.push, PushAction { path.append($0) })
    }
}

/// A white plus on a green disc, as large as the glass circle around it.
private enum AddTabIcon {
    static let image: Image = {
        let side: CGFloat = TabRole.drawsStandoutAsButton ? 60 : 28
        let size = CGSize(width: side, height: side)
        let drawn = UIGraphicsImageRenderer(size: size).image { context in
            UIColor(Color.brandFill).setFill()
            context.cgContext.fillEllipse(in: CGRect(origin: .zero, size: size))
            let plus = UIImage(systemName: "plus", withConfiguration: UIImage.SymbolConfiguration(pointSize: side * 0.4, weight: .semibold))?
                .withTintColor(.white, renderingMode: .alwaysOriginal)
            if let plus {
                plus.draw(at: CGPoint(x: (side - plus.size.width) / 2, y: (side - plus.size.height) / 2))
            }
        }
        return Image(uiImage: drawn.withRenderingMode(.alwaysOriginal))
    }()
}

extension View {
    /// "Add a gift" in the top toolbar of a regular-width iPad window, where the tab bar has no add button.
    func addGiftToolbarAction(router: AppRouter, isVisible: Bool = true) -> some View {
        modifier(AddGiftToolbarAction(router: router, isVisible: isVisible))
    }
}

private struct AddGiftToolbarAction: ViewModifier {
    let router: AppRouter
    let isVisible: Bool
    @Environment(\.adaptiveLayout) private var layout

    func body(content: Content) -> some View {
        content.toolbar {
            if isVisible && layout.placesAddActionInToolbar {
                ToolbarItem(placement: .primaryAction) {
                    ToolbarAddButton(title: "Add a gift") { router.presentNewGift(from: .toolbarButton) }
                }
            }
        }
    }
}
