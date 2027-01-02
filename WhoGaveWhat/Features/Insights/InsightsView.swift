import SwiftUI

enum InsightsLayout {
    /// One column is as wide as the cards on the other tabs.
    static let columnWidth = ReadableWidth.content - 2 * horizontalPadding
    static let columnSpacing: CGFloat = 24
    static let horizontalPadding: CGFloat = 16
    /// Two columns can fill a window, so they keep a wider margin than one centered column needs.
    static let twoColumnPadding: CGFloat = 32
    /// Narrower columns would wrap the compare card's names and amounts.
    static let minColumnWidth: CGFloat = 420
    static let twoColumnMaxWidth = 2 * columnWidth + columnSpacing + 2 * twoColumnPadding
    static let twoColumnMinWidth = 2 * minColumnWidth + columnSpacing + 2 * twoColumnPadding

    /// Two columns once both fit at their minimum width, except at accessibility text sizes.
    static func usesTwoColumns(width: CGFloat, dynamicTypeSize: DynamicTypeSize) -> Bool {
        width >= twoColumnMinWidth && !dynamicTypeSize.isAccessibilitySize
    }
}

/// Two people compared, and everyone who exchanged gifts with each other. A wide window shows them side by side.
struct InsightsView: View {
    let composition: AppComposition
    @Environment(\.adaptiveLayout) private var layout
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var selectedYear: Int?
    @State private var selection = InsightsPeopleSelection()
    @State private var picker: InsightsPickerSlot?
    @State private var width: CGFloat = 0
    @State private var scrollPosition = ScrollPosition(edge: .top)

    var body: some View {
        ScrollView {
            content
                .padding(.top, 4)
                .padding(.bottom, 12)
        }
        .scrollPosition($scrollPosition)
        .readableColumn(maxWidth: InsightsLayout.twoColumnMaxWidth)
        .scrollIndicators(.hidden)
        .softBottomScrollEdge()
        .background(Color.appBackground)
        .toolbar {
            if years.count > 1 {
                ToolbarItem(placement: .topBarTrailing) {
                    YearMenu(years: years, selection: yearBinding)
                }
            }
        }
    }

    private var content: some View {
        Group {
            if data.gifts.isEmpty {
                // Before the first gift every number would be zero, so one centred column leads to it instead.
                // Without a loaded snapshot an empty list means nothing, so only the failure shows.
                VStack(alignment: .leading, spacing: 16) {
                    ScreenHeading(title: "Insights", topSpacing: ScreenHeading.scrollViewTopSpacing, bottomSpacing: 0)
                    loadFailure
                    if data.showsGiftsWelcome {
                        InsightsWelcome(router: composition.router)
                            // The card is as wide as the Home and People welcomes.
                            .padding(.horizontal, WelcomeMetrics.horizontalInset - InsightsLayout.horizontalPadding)
                            .padding(.top, 8)
                            .padding(.bottom, 24)
                            .transition(.opacity)
                    }
                }
                .frame(maxWidth: InsightsLayout.columnWidth)
                .frame(maxWidth: .infinity)
            } else if InsightsLayout.usesTwoColumns(width: width, dynamicTypeSize: dynamicTypeSize) {
                VStack(alignment: .leading, spacing: 16) {
                    ScreenHeading(title: "Insights", topSpacing: ScreenHeading.scrollViewTopSpacing)
                    loadFailure
                    HStack(alignment: .top, spacing: InsightsLayout.columnSpacing) {
                        compareSection
                            .frame(maxWidth: .infinity)
                        pairsSection
                            .frame(maxWidth: .infinity)
                    }
                }
                .padding(.horizontal, InsightsLayout.twoColumnPadding - InsightsLayout.horizontalPadding)
            } else {
                VStack(alignment: .leading, spacing: 24) {
                    ScreenHeading(title: "Insights", topSpacing: ScreenHeading.scrollViewTopSpacing, bottomSpacing: 0)
                    loadFailure
                    compareSection
                    pairsSection
                }
                // The scroll view allows two columns' width, so a single column keeps the other tabs' width.
                .frame(maxWidth: InsightsLayout.columnWidth)
                .frame(maxWidth: .infinity)
            }
        }
        .padding(.horizontal, InsightsLayout.horizontalPadding)
        // The first saved gift and the last deleted one swap the welcome and the sections smoothly.
        .animation(.default, value: data.gifts.isEmpty)
        .animation(.default, value: data.isLoadFailing)
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.width
        } action: { newWidth in
            width = newWidth
        }
        .sheet(item: compactPicker) { slot in
            picker(for: slot)
        }
    }

    /// The retry for gifts that could not be loaded, above whatever loaded last.
    @ViewBuilder
    private var loadFailure: some View {
        if data.isLoadFailing {
            LoadFailedCard { composition.reloadData() }
                .padding(.horizontal, WelcomeMetrics.horizontalInset - InsightsLayout.horizontalPadding)
                .padding(.top, 8)
        }
    }

    private func picker(for slot: InsightsPickerSlot, isPopover: Bool = false) -> InsightsPersonPicker {
        InsightsPersonPicker(
            title: pickerTitle(for: slot),
            isPopover: isPopover,
            people: composition.insightsPickerPeople(for: slot, selectedID: selectedID(for: slot)),
            selectedID: selectedID(for: slot),
            onSelect: { id in
                if id != selectedID(for: slot) { composition.haptics.play(.selection) }
                composition.recordInsightsPick(id, for: slot)
                selection.select(id, for: slot, in: selectionContext)
                picker = nil
            })
    }

    /// Compact windows choose a person in a sheet.
    private var compactPicker: Binding<InsightsPickerSlot?> {
        Binding(
            get: { layout.usesFormSheets ? nil : picker },
            set: { picker = $0 })
    }

    /// Regular-width windows choose a person in a popover on the button that opened it.
    private func popoverIsPresented(for slot: InsightsPickerSlot) -> Binding<Bool> {
        Binding(
            get: { layout.usesFormSheets && picker == slot },
            set: { isPresented in
                if !isPresented, picker == slot { picker = nil }
            })
    }

    // MARK: State

    private var data: AppData { composition.data }
    private var useCase: BuildInsightsUseCase { composition.buildInsights }

    private var years: [Int] { useCase.availableYears(gifts: data.gifts) }

    /// The picked year while it still has gifts; nil stands for all time.
    private var year: Int? { selectedYear.flatMap { years.contains($0) ? $0 : nil } }

    private var yearBinding: Binding<Int?> {
        Binding(
            get: { year },
            set: { chosen in
                selectedYear = chosen
                let currentYear = Calendar.current.component(.year, from: Date())
                composition.analytics.track(.insightsYearChanged(isCurrentYear: chosen == currentYear))
            })
    }

    private func pickerTitle(for slot: InsightsPickerSlot) -> LocalizedStringResource {
        switch slot {
        case .compareA: "Person A"
        case .compareB: "Person B"
        }
    }

    private var selectionContext: InsightsPeopleSelection.Context {
        InsightsPeopleSelection.Context(
            gifts: data.gifts, people: data.people, selfPersonID: data.selfPersonID, selectedYear: year,
            insights: useCase)
    }

    private var compareA: Person? { selection.person(for: .compareA, in: selectionContext) }
    private var compareB: Person? { selection.person(for: .compareB, in: selectionContext) }

    private func selectedID(for slot: InsightsPickerSlot) -> String? {
        selection.person(for: slot, in: selectionContext)?.id
    }

    // MARK: Pairs

    private var pairsSection: some View {
        let pairs = useCase.pairs(gifts: data.gifts, people: data.people, selfPersonID: data.selfPersonID, year: year)
        return VStack(alignment: .leading, spacing: 10) {
            Text("Who with whom")
                .font(Font.app(20, .bold)).foregroundStyle(Color.textPrimary)
                .padding(.horizontal, 4)
                .accessibilityAddTraits(.isHeader)
            Card {
                VStack(spacing: 0) {
                    ForEach(pairs) { pair in
                        Button {
                            composition.haptics.play(.selection)
                            withAnimation(.easeInOut(duration: 0.25)) {
                                selection.compare(pair.a.id, pair.b.id)
                                scrollPosition.scrollTo(edge: .top)
                            }
                        } label: {
                            PairRow(pair: pair)
                        }
                        .buttonStyle(.plain)
                        if pair.id != pairs.last?.id { RowDivider().padding(.leading, 90) }
                    }
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("insights.pairs")
    }

    // MARK: Comparison

    private var compareSection: some View {
        Card {
            VStack(alignment: .leading, spacing: 18) {
                if let a = compareA, let b = compareB {
                    HStack(alignment: .top, spacing: 0) {
                        personButton(a, caption: "Person A", slot: .compareA)
                            .accessibilityIdentifier("insights.compare.a")
                        swapButton
                        personButton(b, caption: "Person B", slot: .compareB)
                            .accessibilityIdentifier("insights.compare.b")
                    }
                    comparisonDetails(useCase.comparison(gifts: data.gifts, a: a, b: b, year: year))
                } else {
                    Text("Add two people to compare them")
                        .font(Font.app(15, .regular)).foregroundColor(Color.textSecondary)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("insights.compare")
    }

    /// Swaps Person A and Person B, so the flows and net read from the other side.
    private var swapButton: some View {
        Button {
            composition.haptics.play(.selection)
            withAnimation(.easeInOut(duration: 0.2)) {
                selection.swapCompared(in: selectionContext)
            }
        } label: {
            Image(systemName: "arrow.left.arrow.right")
                .font(.system(size: 16, weight: .semibold)).foregroundColor(Color.brand)
                .frame(width: 46, height: 46)
                .background(Circle().fill(Color.fillTrack))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .frame(height: AvatarSize.large.points)
        .accessibilityLabel("Swap people")
        .accessibilityIdentifier("insights.compare.swap")
    }

    private func comparisonDetails(_ comparison: PersonComparison) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            flowRow(
                from: comparison.a, to: comparison.b, value: comparison.aToBValue, count: comparison.aToBCount,
                color: Color.given)
            flowRow(
                from: comparison.b, to: comparison.a, value: comparison.bToAValue, count: comparison.bToACount,
                color: Color.received)
            // Values in different currencies cannot be set against each other, so the bar shows only
            // when every gift between the two is in the same currency.
            if let values = CurrencyAmounts.comparable(comparison.aToBValue, comparison.bToAValue) {
                PairBar(
                    first: values.0,
                    second: values.1,
                    firstColor: Color.given,
                    secondColor: Color.received)
            }
            RowDivider()
            HStack {
                Text("Balance — \(comparison.a.name)")
                    .font(Font.app(16, .semibold)).foregroundColor(Color.textPrimary)
                Spacer(minLength: 8)
                NetBadge(net: comparison.net, preferredCurrency: composition.defaultCurrency)
            }
        }
    }

    /// `color` is the direction as seen by Person A, shared with the bar: given by A, then received by A.
    private func flowRow(
        from giver: Person, to recipient: Person, value: CurrencyAmounts, count: Int, color: Color
    ) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Circle().fill(color).frame(width: 10, height: 10)
            Text(verbatim: "\(giver.name) → \(recipient.name)")
                .font(Font.app(15, .regular)).foregroundColor(Color.textPrimary)
                .frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .trailing, spacing: 2) {
                AmountsText(amounts: value, preferred: composition.defaultCurrency, alignment: .trailing)
                    .font(Font.app(18, .bold, rounded: true)).foregroundColor(color)
                Text(verbatim: LocalizedCount.gifts(count))
                    .font(Font.app(13, .regular)).foregroundColor(Color.textSecondary)
            }
            .fixedSize(horizontal: true, vertical: false)
        }
        .accessibilityElement(children: .combine)
    }

    private func personButton(_ person: Person, caption: LocalizedStringKey, slot: InsightsPickerSlot) -> some View {
        Button {
            picker = slot
        } label: {
            VStack(spacing: 10) {
                AvatarView(person: person, size: .large)
                HStack(spacing: 6) {
                    Text(person.name)
                        .font(Font.app(16, .semibold)).foregroundColor(Color.textPrimary)
                        .multilineTextAlignment(.center)
                        // One long word shrinks to fit instead of breaking in the middle.
                        .lineLimit(person.name.contains(" ") ? 3 : 1)
                        .minimumScaleFactor(0.6)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 11, weight: .semibold)).foregroundColor(Color.textSecondary)
                }
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("\(Text(caption)): \(person.name)"))
        .popover(isPresented: popoverIsPresented(for: slot)) {
            picker(for: slot, isPopover: true)
                .pickerPopoverFrame(height: PickerPopover.listHeight(rows: data.people.count))
        }
    }
}

private struct PairRow: View {
    let pair: GiftPair

    var body: some View {
        HStack(spacing: 12) {
            HStack(spacing: -10) {
                AvatarView(person: pair.a, size: .compact)
                AvatarView(person: pair.b, size: .compact)
                    .overlay { Circle().strokeBorder(Color.surface, lineWidth: 2).padding(-2) }
            }
            VStack(alignment: .leading, spacing: 2) {
                Text("\(pair.a.name) and \(pair.b.name)")
                    .font(Font.app(16, .semibold)).foregroundStyle(Color.textPrimary)
                Text(verbatim: LocalizedCount.gifts(pair.giftCount))
                    .font(Font.app(13, .regular)).foregroundStyle(Color.textSecondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            Chevron()
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// Modal list for choosing one person, in the style of the Add gift pickers.
private struct InsightsPersonPicker: View {
    let title: LocalizedStringResource
    let isPopover: Bool
    let people: [Person]
    let selectedID: String?
    let onSelect: (String) -> Void
    @State private var detent = PresentationDetent.medium

    var body: some View {
        IntrinsicModalScaffold(title: title) {
            ScrollView {
                Card {
                    VStack(spacing: 0) {
                        ForEach(people) { person in
                            let isSelected = person.id == selectedID
                            Button {
                                onSelect(person.id)
                            } label: {
                                PersonPickerRow(person: person, isSelected: isSelected)
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("insights.picker.person.\(person.id)")
                            .accessibilityAddTraits(isSelected ? .isSelected : [])
                            if person.id != people.last?.id { RowDivider().padding(.leading, 14) }
                        }
                    }
                }
                .padding(16)
            }
            .scrollIndicators(.hidden)
        }
        .sheetDetents(isEnabled: !isPopover, [.medium, .large], selection: $detent)
        .presentationBackground(Color.appBackground)
    }
}
