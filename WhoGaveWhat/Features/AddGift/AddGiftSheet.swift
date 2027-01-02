import SwiftUI
import UIKit

struct AddGiftSheet: View {
    let composition: AppComposition
    @Environment(\.compactVerticalSpace) private var compactVerticalSpace
    @Environment(\.adaptiveLayout) private var layout
    @State private var state: AddGiftState
    @FocusState private var focus: AddGiftField?
    /// The picker shown as a popover. It follows `state.picker` once the software keyboard is down and the sheet
    /// has settled: a popover presented while the form moves is sized for the whole window and stretches.
    @State private var popoverPicker: AddGiftPicker?
    @State private var isKeyboardUp = false

    init(route: GiftSheetRoute, composition: AppComposition) {
        self.composition = composition
        _state = State(
            initialValue: AddGiftState(
                route: route,
                data: composition.data,
                suggestGift: composition.suggestGift,
                preferences: composition.preferences,
                analytics: composition.analytics
            ))
    }

    var body: some View {
        @Bindable var state = state

        // A regular-width window shows the sheet as a centered form that the keyboard can cover from below,
        // so Save moves to the header, which always stays above the keyboard.
        let savesFromHeader = layout.usesFormSheets
        IntrinsicModalScaffold(
            title: state.editingGiftID == nil ? "New gift" : "Edit gift",
            leadingActionTitle: "Cancel",
            onLeadingAction: { composition.router.dismissGiftSheet() },
            trailingActionTitle: savesFromHeader ? "Save" : nil,
            onTrailingAction: savesFromHeader ? { state.save(using: composition) } : nil,
            trailingActionIsEnabled: state.input.canSave,
            trailingActionAccessibilityIdentifier: "add-gift.save",
            titleAccessibilityIdentifier: "add-gift.title"
        ) {
            ScrollView {
                VStack(spacing: compactVerticalSpace ? 8 : 12) {
                    GiftNameRow(
                        name: $state.name,
                        emoji: state.effectiveEmoji,
                        isInferringEmoji: state.aiLoading,
                        onCycleEmoji: { state.cycleIcon() },
                        focus: $focus,
                        accent: fm.main
                    )
                    facesCard(.from, role: .giver, title: "From", selectedID: state.draft.fromID)
                    facesCard(.to, role: .recipient, title: "To", selectedID: state.draft.toID)
                    GiftDetailsSection(
                        dateLabel: state.draft.date.giftInputLabel(),
                        occasionLabel: state.draft.occasion.map(composition.data.localizedOccasion),
                        value: $state.valueText,
                        currency: $state.currency,
                        focus: $focus,
                        accent: fm.main,
                        tint: fm.tint,
                        showsEstimate: state.showsEstimate,
                        onSelectDate: { state.open(.date) },
                        onSelectOccasion: { state.open(.occasion) },
                        pickerPopover: pickerPopover
                    )
                }
                .padding(.horizontal, 16)
                .padding(.top, compactVerticalSpace ? 2 : 6)
                .padding(.bottom, 16)
                // Taps on any non-interactive part of the form (card padding,
                // section headers, gaps) drop keyboard focus. Buttons and text
                // fields consume their own taps first, so this only fires on the
                // "dead" areas — closing the keyboard no matter which field was up.
                .contentShape(Rectangle())
                .onTapGesture { focus = nil }
            }
            .scrollIndicators(.hidden)
            .accessibilityIdentifier("add-gift.scroll")
            .scrollDismissesKeyboard(.interactively)
            .safeAreaInset(edge: .bottom) {
                if !savesFromHeader {
                    SheetSaveButton(isEnabled: state.input.canSave, identifier: "add-gift.save") {
                        state.save(using: composition)
                    }
                }
            }
            // Empty scroll area below the content also dismisses the keyboard.
            .background(Color.appBackground.contentShape(Rectangle()).onTapGesture { focus = nil })
            // Opening a picker must drop keyboard focus so it doesn't bounce back
            // onto the previously-edited text field when the picker sheet closes.
            .onChange(of: state.picker) { _, _ in focus = nil }
            // Open the keyboard on the gift title the moment the sheet settles.
            .onAppear {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { focus = .name }
            }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .presentationBackground(Color.appBackground)
        // Compact windows stack the picker as a second sheet; regular-width ones use `pickerPopover`.
        .sheet(item: compactPicker) { kind in
            AddGiftPickerSheet(kind: kind, state: state, composition: composition)
        }
        // The sheet stays open with the draft, so the user can tap Save again.
        .alert("Could not save the gift", isPresented: $state.isShowingSaveError) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Everything you entered is still here. Tap Save to try again.")
        }
        .onChange(of: composition.data.people.map(\.id)) { _, ids in state.keepPeople(in: ids) }
        .onChange(of: state.picker) { _, picker in
            if picker == nil || !isKeyboardUp { popoverPicker = picker }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardDidShowNotification)) { _ in
            isKeyboardUp = true
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardDidHideNotification)) { _ in
            isKeyboardUp = false
            // The form sheet re-centers after the keyboard leaves; a popover anchored mid-move is sized wrong.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                if popoverPicker == nil { popoverPicker = state.picker }
            }
        }
        .onDisappear { state.cancel() }
    }

    private var compactPicker: Binding<AddGiftPicker?> {
        Binding(
            get: { layout.usesFormSheets ? nil : state.picker },
            set: { state.picker = $0 })
    }

    /// A regular-width window opens each picker as a popover on its row, so the form stays visible behind it.
    private func pickerPopover(_ kind: AddGiftPicker) -> AddGiftPickerPopover {
        AddGiftPickerPopover(
            kind: kind, state: state, composition: composition,
            isPresented: layout.usesFormSheets && popoverPicker == kind)
    }

    private func facesCard(
        _ kind: AddGiftPicker, role: PersonPickerRole, title: LocalizedStringKey, selectedID: String?
    ) -> some View {
        GiftFacesCard(
            title: title,
            people: composition.rankedPeople(for: role),
            selectedID: selectedID,
            otherSideID: role == .giver ? state.draft.toID : state.draft.fromID,
            identifier: role == .giver ? "add-gift.from" : "add-gift.to",
            onSelect: { id in
                focus = nil
                withAnimation(.easeOut(duration: 0.18)) { state.selectFace(id, for: role) }
            },
            onShowAll: { state.open(kind) },
            pickerPopover: pickerPopover(kind)
        )
    }

    /// Tint follows the derived direction for the form's controls.
    private var fm: GiftDirectionAppearance {
        GiftDirectionAppearance.appearance(
            for: state.direction(relativeTo: composition.data.selfPersonID))
    }
}

private enum AddGiftField: Hashable {
    case name
    case value
}

private struct GiftNameRow: View {
    @Binding var name: String
    let emoji: String
    let isInferringEmoji: Bool
    let onCycleEmoji: () -> Void
    @FocusState.Binding var focus: AddGiftField?
    let accent: Color

    var body: some View {
        HStack(spacing: 10) {
            emojiSlot
            nameField
        }
    }

    private var nameField: some View {
        TextField("Gift name", text: $name)
            .font(Font.app(18, .semibold)).foregroundColor(Color.textPrimary)
            .tint(accent)
            .focused($focus, equals: .name)
            .submitLabel(.done)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 14)
            .frame(height: 58)
            .background(fieldSurface)
            .contentShape(Rectangle())
            .onTapGesture { focus = .name }
            .accessibilityIdentifier("add-gift.name")
    }

    /// The icon the gift will get: the keyword guess at once, the selected model's
    /// pick when it arrives. Each tap shows the model's next suggestion and keeps it.
    private var emojiSlot: some View {
        Button(action: onCycleEmoji) {
            GiftIconText(icon: emoji, size: 28)
                .frame(width: 58, height: 58)
                .background(fieldSurface)
                .overlay(alignment: .bottomTrailing) {
                    if isInferringEmoji {
                        ProgressView().controlSize(.mini).padding(6)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Icon")
        .accessibilityValue(emoji)
        .accessibilityHint("Shows another icon")
        .accessibilityIdentifier("add-gift.emoji")
    }

    private var fieldSurface: some View {
        RoundedRectangle(cornerRadius: DesignMetrics.radiusLarge, style: .continuous)
            .fill(Color.surface)
    }
}

private struct GiftFacesCard: View {
    private static let maximumFaces = 5

    let title: LocalizedStringKey
    let people: [Person]
    let selectedID: String?
    let otherSideID: String?
    let identifier: String
    let onSelect: (String) -> Void
    let onShowAll: () -> Void
    let pickerPopover: AddGiftPickerPopover
    @Environment(\.haptics) private var haptics

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(title)
                        .font(Font.app(16, .regular))
                        .fixedSize()
                    Text(selected?.name ?? "")
                        .font(Font.app(16, .semibold))
                        .multilineTextAlignment(.trailing)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
                .foregroundStyle(Color.textPrimary)
                .accessibilityHidden(true)
                HStack(alignment: .top, spacing: 4) {
                    ForEach(faces) { person in
                        face(person)
                    }
                    showAllButton
                    // Keeps a few faces as narrow as in a full row.
                    ForEach(faces.count..<Self.maximumFaces, id: \.self) { _ in
                        Color.clear.frame(maxWidth: .infinity, maxHeight: 1)
                    }
                }
                .dynamicTypeSize(...DynamicTypeSize.xLarge)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
        }
    }

    private var selected: Person? { people.first { $0.id == selectedID } }

    private var faces: [Person] {
        var faces = Array(people.prefix(Self.maximumFaces))
        // The person from the other side is always here, so one tap turns the gift around.
        let chosen = people.filter { $0.id == selectedID || $0.id == otherSideID }
        for person in chosen where !faces.contains(where: { $0.id == person.id }) {
            if let index = faces.lastIndex(where: { face in !chosen.contains { $0.id == face.id } }) {
                faces.remove(at: index)
            }
            faces.append(person)
        }
        return faces
    }

    private func face(_ person: Person) -> some View {
        let isSelected = person.id == selectedID
        return Button {
            if !isSelected { haptics.play(.selection) }
            onSelect(person.id)
        } label: {
            VStack(spacing: 6) {
                AvatarView(person: person, size: .regular)
                    .overlay {
                        if isSelected { Circle().strokeBorder(Color.brand, lineWidth: 2.5).padding(-4.5) }
                    }
                    .overlay(alignment: .bottomTrailing) {
                        if isSelected {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 18, weight: .semibold))
                                .symbolRenderingMode(.palette)
                                .foregroundStyle(Color.onFill, Color.brandFill)
                                .background(Circle().fill(Color.surface).padding(-1.5))
                                .offset(x: 5, y: 5)
                        }
                    }
                caption(Text(verbatim: person.name.replacing(" ", with: "\n", maxReplacements: 1)))
                    // One long word shrinks instead of breaking in the middle.
                    .lineLimit(person.name.contains(" ") ? 2 : 1)
                    .fontWeight(isSelected ? .semibold : .regular)
                    .foregroundStyle(isSelected ? Color.brand : Color.textPrimary)
            }
            .padding(.top, 5)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("\(Text(title)): \(person.name)"))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("\(identifier).face.\(person.id)")
    }

    private var showAllButton: some View {
        Button(action: onShowAll) {
            VStack(spacing: 6) {
                Image(systemName: people.isEmpty ? "plus" : "person.2.fill")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Color.brand)
                    .frame(width: AvatarSize.regular.points, height: AvatarSize.regular.points)
                    .background(Circle().fill(Color.fillTrack))
                    .accessibilityHidden(true)
                caption(people.isEmpty ? Text("Add") : Text("All"))
                    .lineLimit(1)
                    .foregroundStyle(Color.textPrimary)
            }
            .padding(.top, 5)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .modifier(pickerPopover)
        .accessibilityLabel(Text(title))
        .accessibilityValue(selected?.name ?? String(localized: "Choose"))
        .accessibilityIdentifier(identifier)
    }

    private func caption(_ text: Text) -> some View {
        text
            .font(Font.app(12, .regular))
            .multilineTextAlignment(.center)
            .minimumScaleFactor(0.7)
            .frame(maxWidth: .infinity)
    }
}

private struct GiftDetailsSection: View {
    let dateLabel: String
    let occasionLabel: String?
    @Binding var value: String
    @Binding var currency: SupportedCurrency
    @FocusState.Binding var focus: AddGiftField?
    let accent: Color
    let tint: Color
    let showsEstimate: Bool
    let onSelectDate: () -> Void
    let onSelectOccasion: () -> Void
    let pickerPopover: (AddGiftPicker) -> AddGiftPickerPopover

    var body: some View {
        Card {
            VStack(spacing: 0) {
                GiftEntryRow(
                    icon: .system("party.popper.fill"),
                    label: "Occasion",
                    value: occasionLabel,
                    accent: accent,
                    tint: tint,
                    accessibilityIdentifier: "add-gift.occasion",
                    onTap: onSelectOccasion
                )
                .modifier(pickerPopover(.occasion))
                RowDivider().padding(.leading, 58)
                GiftEntryRow(
                    icon: .system("calendar"),
                    label: "Date",
                    value: dateLabel,
                    accent: accent,
                    tint: tint,
                    accessibilityIdentifier: "add-gift.date",
                    onTap: onSelectDate
                )
                .modifier(pickerPopover(.date))
                RowDivider().padding(.leading, 58)
                GiftPriceRow(
                    value: $value,
                    currency: $currency,
                    focus: $focus,
                    accent: accent,
                    tint: tint,
                    showsEstimate: showsEstimate
                )
            }
        }
    }
}

private struct GiftEntryRow: View {
    let icon: GiftFieldIcon
    let label: LocalizedStringKey
    let value: String?
    let accent: Color
    let tint: Color
    let accessibilityIdentifier: String
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 12) {
                GiftFieldIconView(icon: icon, accent: accent, tint: tint)
                Text(label).font(Font.app(16, .regular)).foregroundColor(Color.textPrimary)
                    .fixedSize(horizontal: true, vertical: false)
                Text(value ?? String(localized: "Choose"))
                    .font(Font.app(16, value == nil ? .regular : .semibold))
                    .foregroundColor(value == nil ? Color.textTertiary : accent)
                    .multilineTextAlignment(.trailing)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                Chevron()
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(accessibilityIdentifier)
        .accessibilityValue(value ?? String(localized: "Choose"))
    }
}

private struct GiftPriceRow: View {
    @Binding var value: String
    @Binding var currency: SupportedCurrency
    @FocusState.Binding var focus: AddGiftField?
    let accent: Color
    let tint: Color
    /// The shown number is a suggestion from the name, not something the user entered.
    let showsEstimate: Bool

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "banknote.fill")
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(accent)
                .frame(width: 34, height: 34)
                .background(RoundedRectangle(cornerRadius: DesignMetrics.radiusSmall, style: .continuous).fill(tint))
            VStack(alignment: .leading, spacing: 1) {
                Text("Price").font(Font.app(16, .regular)).foregroundColor(Color.textPrimary)
                if showsEstimate {
                    // The "≈" marks the number as an estimate until the user edits it.
                    HStack(spacing: 3) {
                        // The field's own accessibility value already says "Estimated".
                        Text(verbatim: "≈").accessibilityHidden(true)
                        Text("Suggested")
                    }
                    .font(Font.app(12, .regular)).foregroundColor(Color.textSecondary)
                }
            }
            Spacer(minLength: 8)
            TextField("Not set", text: $value)
                .font(Font.app(16, .semibold)).foregroundColor(Color.textPrimary)
                .keyboardType(.numberPad)
                .tint(accent)
                .focused($focus, equals: .value)
                .multilineTextAlignment(.trailing)
                .frame(minWidth: 60, maxWidth: 140)
                .accessibilityValue(showsEstimate ? String(localized: "Estimated \(value)") : value)
                .accessibilityIdentifier("add-gift.value")
            GiftCurrencyMenu(currency: $currency, accent: accent)
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .contentShape(Rectangle())
        .onTapGesture { focus = .value }
    }
}

/// The currency of this gift's value, next to the amount. A new gift starts in the default currency
/// from Settings; any gift can use another without changing the others.
private struct GiftCurrencyMenu: View {
    @Binding var currency: SupportedCurrency
    let accent: Color

    var body: some View {
        Menu {
            Picker("Currency", selection: $currency) {
                ForEach(SupportedCurrency.allCases) { option in
                    Text(verbatim: "\(currencyName(code: option.code)) \(currencySymbol(code: option.code))")
                        .tag(option)
                }
            }
        } label: {
            HStack(spacing: 3) {
                Text(verbatim: currencySymbol(code: currency.code))
                    .font(Font.app(16, .semibold)).foregroundColor(accent)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 10, weight: .semibold)).foregroundColor(Color.textTertiary)
            }
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
        }
        .accessibilityLabel(Text("Currency"))
        .accessibilityValue(Text(verbatim: currencyName(code: currency.code)))
        .accessibilityIdentifier("add-gift.currency")
    }
}

// MARK: - Picker bottom sheets

/// A picker as a popover on the row that opens it, in regular-width windows.
struct AddGiftPickerPopover: ViewModifier {
    let kind: AddGiftPicker
    let state: AddGiftState
    let composition: AppComposition
    let isPresented: Bool

    func body(content: Content) -> some View {
        content.popover(isPresented: presentation) {
            AddGiftPickerSheet(kind: kind, state: state, composition: composition, isPopover: true)
                .pickerPopoverFrame(height: height)
        }
    }

    private var presentation: Binding<Bool> {
        Binding(
            get: { isPresented },
            set: { isPresented in
                if !isPresented, state.picker == kind { state.closePicker() }
            })
    }

    /// Lists show every option up to a cap, below an add field.
    private var height: CGFloat {
        switch kind {
        case .from, .to: PickerPopover.listHeight(rows: composition.data.people.count, addField: true)
        case .occasion: PickerPopover.listHeight(rows: composition.rankedOccasions.count, addField: true)
        case .date: PickerPopover.dateHeight
        }
    }
}

/// One tap-to-reveal picker — from / to (a unified person list), occasion, or
/// date — the lists with manual-entry support so the user can add a new option
/// inline.
private struct AddGiftPickerSheet: View {
    let kind: AddGiftPicker
    let state: AddGiftState
    let composition: AppComposition
    /// A popover sizes itself from its content, so the sheet detents stay off; a detent would stretch it.
    let isPopover: Bool
    @State private var customText = ""
    @State private var fittedHeight: CGFloat = 520
    @State private var headerHeight: CGFloat = 56
    @State private var lastContentHeight: CGFloat = 0
    @State private var selectedDetent: PresentationDetent

    init(kind: AddGiftPicker, state: AddGiftState, composition: AppComposition, isPopover: Bool = false) {
        self.kind = kind
        self.state = state
        self.composition = composition
        self.isPopover = isPopover
        _selectedDetent = State(initialValue: kind == .date ? .height(520) : .medium)
    }

    var body: some View {
        IntrinsicModalScaffold(title: title) {
            content
                .background(Color.appBackground)
                .onGeometryChange(for: CGFloat.self) { geometry in
                    geometry.size.height
                } action: { contentHeight in
                    guard isDate else { return }
                    lastContentHeight = contentHeight
                    let height = min(max(contentHeight + headerHeight, 360), 700)
                    guard abs(height - fittedHeight) > 1 else { return }
                    fittedHeight = height
                    selectedDetent = .height(height)
                }
        }
        // No Cancel button — these sheets are dismissed with a swipe down.
        .sheetDetents(isEnabled: !isPopover, detents, selection: $selectedDetent)
        .onPreferenceChange(IntrinsicModalHeaderHeightKey.self) { height in
            headerHeight = height
            guard isDate else { return }
            let fitted = min(max(lastContentHeight + height, 360), 700)
            guard abs(fitted - fittedHeight) > 1 else { return }
            fittedHeight = fitted
            selectedDetent = .height(fitted)
        }
        .presentationBackground(Color.appBackground)
    }

    private var detents: Set<PresentationDetent> {
        isDate ? [.height(fittedHeight), .large] : [.medium, .large]
    }

    private var isDate: Bool { kind == .date }

    private var title: LocalizedStringResource {
        switch kind {
        case .from: "From"
        case .to: "To"
        case .occasion: "Occasion"
        case .date: "Pick a date"
        }
    }

    @ViewBuilder
    private var content: some View {
        switch kind {
        case .from:
            PersonPickerContent(
                people: composition.rankedPeople(for: .giver),
                selectedID: state.draft.fromID,
                counterpartID: state.draft.toID,
                onProvisionalSelection: state.previewFrom,
                onSelection: state.selectFrom,
                onCreatePerson: { composition.createPerson(name: $0, source: .giftPicker) }
            )
        case .to:
            PersonPickerContent(
                people: composition.rankedPeople(for: .recipient),
                selectedID: state.draft.toID,
                counterpartID: state.draft.fromID,
                onProvisionalSelection: state.previewTo,
                onSelection: state.selectTo,
                onCreatePerson: { composition.createPerson(name: $0, source: .giftPicker) }
            )
        case .occasion:
            occasionPicker
        case .date:
            datePicker
        }
    }

    // MARK: Occasion

    private var occasionPicker: some View {
        let occasions = composition.rankedOccasions
        return ScrollView {
            VStack(spacing: 16) {
                // Manual-entry first — add a new option from the top of the sheet.
                addRow(placeholder: "Add occasion", accessibilityPrefix: "add-gift.occasion") { occasion in
                    guard let occasion = composition.data.addOccasion(occasion) else { return }
                    composition.analytics.track(.occasionAdded)
                    state.selectOccasion(occasion)
                }
                Card {
                    VStack(spacing: 0) {
                        ForEach(Array(occasions.enumerated()), id: \.element.id) { idx, occasion in
                            Button {
                                state.selectOccasion(occasion.name)
                            } label: {
                                HStack {
                                    Text(composition.data.localizedOccasion(occasion.name)).font(Font.app(16, .regular)).foregroundColor(Color.textPrimary)
                                    Spacer(minLength: 8)
                                    if state.draft.occasion == occasion.name { checkmark }
                                }
                                .padding(.horizontal, 14).padding(.vertical, 12)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("add-gift.occasion.option.\(occasion.name)")
                            if idx < occasions.count - 1 { RowDivider().padding(.leading, 14) }
                        }
                    }
                }
            }
            .padding(16)
        }
        .scrollIndicators(.hidden)
    }

    // MARK: Date

    /// Today / Yesterday pills plus a UIKit calendar. Calendar page navigation is
    /// independent from day selection, so only an explicit day tap dismisses.
    private var datePicker: some View {
        VStack(spacing: 16) {
            HStack(spacing: 10) {
                quickDate("Today", AppDate.today, accessibilityIdentifier: "date-picker.today")
                quickDate("Yesterday", AppDate.yesterday, accessibilityIdentifier: "date-picker.yesterday")
            }
            Card {
                CalendarDatePicker(
                    selectedDate: state.draft.date,
                    onSelectDate: state.selectDate
                )
                .padding(.horizontal, 6)
            }
        }
        .padding(16)
    }

    private func quickDate(
        _ label: String,
        _ date: Date,
        accessibilityIdentifier: String
    ) -> some View {
        let selected = Calendar.current.isDate(state.draft.date, inSameDayAs: date)
        return Button {
            state.selectDate(date)
        } label: {
            Text(LocalizedStringKey(label))
                .font(Font.app(15, .semibold))
                .foregroundColor(selected ? Color.onFill : Color.textPrimary)
                .frame(maxWidth: .infinity).padding(.vertical, 13)
                .background(
                    RoundedRectangle(cornerRadius: DesignMetrics.radiusMedium, style: .continuous)
                        .fill(selected ? Color.brandFill : Color.surface))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(accessibilityIdentifier)
    }

    // MARK: Shared bits

    private var checkmark: some View {
        Image(systemName: "checkmark")
            .font(.system(size: 15, weight: .semibold))
            .foregroundColor(Color.brand)
    }

    private func addRow(
        placeholder: String,
        accessibilityPrefix: String,
        add: @escaping (String) -> Void
    ) -> some View {
        Card {
            HStack(spacing: 10) {
                TextField(LocalizedStringKey(placeholder), text: $customText)
                    .font(Font.app(16, .regular)).tint(Color.brand)
                    .accessibilityIdentifier("\(accessibilityPrefix).custom")
                Button {
                    add(customText); customText = ""
                } label: {
                    Text("Add").font(Font.app(15, .semibold)).foregroundColor(Color.onFill)
                        .padding(.horizontal, 16).padding(.vertical, 8)
                        .background(Capsule().fill(addDisabled ? Color.textTertiary : Color.brandFill))
                }
                .buttonStyle(.plain)
                .disabled(addDisabled)
                .accessibilityIdentifier("\(accessibilityPrefix).add")
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
        }
    }

    private var addDisabled: Bool {
        customText.trimmingCharacters(in: .whitespaces).isEmpty
    }
}

private struct PersonPickerContent: View {
    let onProvisionalSelection: (String?) -> Void
    let onSelection: (String) -> Void
    let onCreatePerson: (String) -> String?
    @State private var pickerState: PersonPickerState

    init(
        people: [Person],
        selectedID: String?,
        counterpartID: String?,
        onProvisionalSelection: @escaping (String?) -> Void,
        onSelection: @escaping (String) -> Void,
        onCreatePerson: @escaping (String) -> String?
    ) {
        self.onProvisionalSelection = onProvisionalSelection
        self.onSelection = onSelection
        self.onCreatePerson = onCreatePerson
        _pickerState = State(
            initialValue: PersonPickerState(
                people: people,
                selectedID: selectedID,
                counterpartID: counterpartID
            ))
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                queryRow
                if !pickerState.visiblePeople.isEmpty {
                    Card {
                        VStack(spacing: 0) {
                            ForEach(pickerState.visiblePeople) { person in
                                let isSelected = pickerState.selectedID == person.id
                                Button {
                                    pickerState.select(person.id)
                                    onSelection(person.id)
                                } label: {
                                    PersonPickerRow(person: person, isSelected: isSelected)
                                }
                                .buttonStyle(.plain)
                                .accessibilityIdentifier("person-picker.person.\(person.id)")
                                .accessibilityAddTraits(isSelected ? .isSelected : [])
                                .accessibilityValue(
                                    isSelected ? Text("Selected") : Text("Not selected")
                                )

                                if person.id != pickerState.visiblePeople.last?.id {
                                    RowDivider().padding(.leading, 14)
                                }
                            }
                        }
                    }
                }
            }
            .padding(16)
        }
        .scrollIndicators(.hidden)
        .onAppear {
            onProvisionalSelection(pickerState.selectedID)
        }
    }

    private var queryRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            queryField
            if pickerState.creationFailed {
                Text("Couldn't add this person. Try again.")
                    .font(Font.app(13, .regular))
                    .foregroundStyle(Color.destructive)
                    .padding(.horizontal, 14)
                    .accessibilityIdentifier("person-picker.add-failed")
            }
        }
    }

    private var queryField: some View {
        Card {
            HStack(spacing: 10) {
                TextField("Add person", text: queryBinding)
                    .font(Font.app(16, .regular))
                    .tint(Color.brand)
                    .textInputAutocapitalization(.words)
                    .submitLabel(.done)
                    .accessibilityIdentifier("person-picker.query")
                Button {
                    pickerState.createAndSelectPerson(
                        named: pickerState.query,
                        create: onCreatePerson,
                        select: onSelection
                    )
                } label: {
                    Text("Add")
                        .font(Font.app(15, .semibold))
                        .foregroundColor(Color.onFill)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                        .background(Capsule().fill(isAddDisabled ? Color.textTertiary : Color.brandFill))
                }
                .buttonStyle(.plain)
                .disabled(isAddDisabled)
                .accessibilityIdentifier("person-picker.add")
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
    }

    private var queryBinding: Binding<String> {
        Binding(
            get: { pickerState.query },
            set: { query in
                onProvisionalSelection(pickerState.updateQuery(query))
            }
        )
    }

    private var isAddDisabled: Bool {
        pickerState.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}
