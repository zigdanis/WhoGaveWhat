import StoreKit
import SwiftUI

/// Native iOS 26 shell: a Liquid Glass tab bar floating over four navigation
/// stacks (Home, People, Insights, Settings), with a floating "Add a gift" glass button
/// pinned just above it on Home and on a person's screen. Person detail is a native push;
/// "Add a gift" is a native sheet.
struct RootAppView: View {
    let composition: AppComposition
    @Environment(\.requestReview) private var requestReview

    var body: some View {
        TabView(selection: tabSelection) {
            stack(.home, "Home", image: "Home") {
                // Home is its own native List (smooth swipe-to-delete), so it
                // carries its own background and the floating "Add a gift" button.
                HomeView(composition: composition)
                    .tabRootTitle("Who gave what")
            }
            stack(.people, "People", image: "People") {
                // People is its own native List (swipe-to-delete a person), so it
                // carries its own background + floating button like Home.
                PeopleView(composition: composition)
                    .tabRootTitle("People")
            }
            stack(.insights, "Insights", image: "Insights") {
                // Insights is a read-only summary, so it has no floating "Add a gift" button.
                ScrollView {
                    InsightsView(composition: composition)
                        .padding(.top, 4)
                        .padding(.bottom, 12)
                }
                .readableColumn(maxWidth: InsightsLayout.twoColumnMaxWidth)
                .scrollIndicators(.hidden)
                .softBottomScrollEdge()
                .background(Color.appBackground)
                .tabRootTitle("Insights")
            }
            // Settings is a preferences screen, so it has no floating "Add a gift" button.
            Tab("Settings", systemImage: "gearshape", value: AppTab.settings) {
                NavigationStack {
                    SettingsView(composition: composition)
                }
            }
        }
        .tint(Color.brand)
        .minimizingTabBar()
        .sheet(item: giftSheetBinding) { route in
            AddGiftSheet(route: route, composition: composition)
        }
        .task(id: composition.reviewPrompt.isRequestPending) {
            await requestReviewIfPending()
        }
    }

    /// Asks for an App Store rating a moment after a new gift lands on Home, unless the user has
    /// moved on in the meantime: left Home, opened the gift sheet again or left the app.
    private func requestReviewIfPending() async {
        guard composition.reviewPrompt.isRequestPending else { return }
        // Lets the gift sheet finish closing and the saved gift show up before the system sheet.
        try? await Task.sleep(for: .seconds(2))
        // Another window of the app may have taken this moment already.
        guard !Task.isCancelled, composition.reviewPrompt.isRequestPending else { return }
        // Only Home is checked: the other tabs' sheets (Add person, Rename, Insights pickers) live there.
        guard composition.isSceneActive, composition.router.tab == .home, composition.router.giftSheet == nil else {
            composition.reviewPrompt.requestSkipped()
            return
        }
        requestReview()
        composition.reviewRequestPresented()
    }

    /// One tab: a navigation stack that pushes `PersonDetailView` for any entity id.
    /// `image` is a custom (template-rendered) asset name from `Assets.xcassets`.
    private func stack<Content: View>(
        _ value: AppTab, _ title: LocalizedStringKey, image: String,
        @ViewBuilder _ content: () -> Content
    ) -> some TabContent<AppTab> {
        Tab(title, image: image, value: value) {
            NavigationStack {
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
        Binding(get: { composition.router.tab }, set: { composition.router.selectTab($0) })
    }

    private var giftSheetBinding: Binding<GiftSheetRoute?> {
        Binding(
            get: { composition.router.giftSheet },
            // Only a dismissal arrives here; presenting goes through the router's tracked methods.
            set: { if $0 == nil { composition.router.dismissGiftSheet() } })
    }
}

extension View {
    /// The "Add a gift" action while `isVisible`: pinned above the bottom tab bar, or in the top toolbar of a
    /// regular-width iPad window, where the tab bar sits at the top and the bottom center is out of reach.
    /// On a person's screen `personID` opens the sheet with that person already in it.
    func addGiftAction(composition: AppComposition, isVisible: Bool = true, personID: String? = nil) -> some View {
        modifier(AddGiftAction(router: composition.router, isVisible: isVisible, personID: personID))
    }
}

private struct AddGiftAction: ViewModifier {
    let router: AppRouter
    let isVisible: Bool
    let personID: String?
    @Environment(\.adaptiveLayout) private var layout

    func body(content: Content) -> some View {
        content
            .safeAreaInset(edge: .bottom) {
                if isVisible && !layout.placesAddActionInToolbar {
                    FloatingActionButton(title: "Add a gift") { present(from: .floatingButton) }
                }
            }
            .toolbar {
                if isVisible && layout.placesAddActionInToolbar {
                    ToolbarItem(placement: .primaryAction) {
                        ToolbarAddButton(title: "Add a gift") {
                            present(from: .toolbarButton)
                        }
                    }
                }
            }
    }

    /// A person's screen reports its own source whichever button was used.
    private func present(from source: GiftSheetSource) {
        router.presentNewGift(from: personID == nil ? source : .personDetail, personID: personID)
    }
}
