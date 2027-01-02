import PhotosUI
import SwiftUI

/// Adds or edits a person: photo, name, birthday and whether they are the user.
struct PersonEditorSheet: View {
    let title: LocalizedStringResource
    let initialName: String
    let deleteConfirmationMessage: String?
    let onCancel: () -> Void
    let onSave: (PersonDraft) throws -> Void
    /// Runs after the user confirms Delete; on `failed` the sheet stays open and says nothing was deleted.
    let onDelete: (() -> DeletionResult)?

    /// On a short window the hero photo would push the fields under the keyboard, so it shrinks.
    @Environment(\.compactVerticalSpace) private var isCompact
    @Environment(\.adaptiveLayout) private var layout
    @Environment(\.analytics) private var analytics
    @Environment(\.haptics) private var haptics
    @State private var draft: PersonDraft
    @State private var photoImport = PersonPhotoImport<PhotosPickerItem>()
    @State private var isPhotoPickerPresented = false
    @State private var errorMessage: String?
    /// The alert title for `errorMessage`: a photo or name problem unless deleting failed.
    @State private var errorTitle: LocalizedStringResource = "Photo and name"
    @FocusState private var nameIsFocused: Bool

    init(
        title: LocalizedStringResource,
        initialDraft: PersonDraft,
        deleteConfirmationMessage: String? = nil,
        onCancel: @escaping () -> Void,
        onSave: @escaping (PersonDraft) throws -> Void,
        onDelete: (() -> DeletionResult)? = nil
    ) {
        self.title = title
        initialName = initialDraft.name
        self.deleteConfirmationMessage = deleteConfirmationMessage
        self.onCancel = onCancel
        self.onSave = onSave
        self.onDelete = onDelete
        _draft = State(initialValue: initialDraft)
    }

    var body: some View {
        let savesFromHeader = layout.usesFormSheets
        IntrinsicModalScaffold(
            title: title,
            leadingActionTitle: "Cancel",
            onLeadingAction: onCancel,
            trailingActionTitle: savesFromHeader ? "Save" : nil,
            onTrailingAction: savesFromHeader ? save : nil,
            trailingActionIsEnabled: canSave,
            trailingActionAccessibilityIdentifier: "person-editor.save",
            titleAccessibilityIdentifier: "person-editor.title"
        ) {
            ScrollView {
                VStack(spacing: isCompact ? 16 : 24) {
                    PersonEditorPhotoControl(
                        imageData: draft.imageData,
                        isLoading: photoImport.isLoading,
                        isCompact: isCompact,
                        isPickerPresented: $isPhotoPickerPresented,
                        onRemove: removePhoto
                    )
                    Card {
                        VStack(spacing: 0) {
                            nameRow
                            RowDivider().padding(.leading, 14)
                            BirthdayRow(birthday: $draft.birthday) { nameIsFocused = false }
                            RowDivider().padding(.leading, 14)
                            Toggle("This is me", isOn: $draft.isSelf)
                                .tint(Color.brandFill)
                                .padding(.horizontal, 14)
                                .frame(minHeight: 52)
                                .accessibilityIdentifier("person-editor.is-me")
                        }
                        .font(Font.app(16, .regular)).foregroundStyle(Color.textPrimary)
                    }
                    if onDelete != nil {
                        PersonEditorDeleteAction(
                            name: initialName,
                            confirmationMessage: deleteConfirmationMessage ?? "",
                            isDisabled: photoImport.isLoading,
                            action: delete
                        )
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 16)
            }
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize)
            .scrollDismissesKeyboard(.interactively)
            .accessibilityIdentifier("person-editor.scroll")
            .safeAreaInset(edge: .bottom) {
                if !savesFromHeader {
                    SheetSaveButton(isEnabled: canSave, identifier: "person-editor.save", action: save)
                }
            }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .presentationBackground(Color.appBackground)
        .interactiveDismissDisabled(photoImport.isLoading)
        .onAppear {
            if onDelete == nil { nameIsFocused = true }
        }
        .photosPicker(
            isPresented: $isPhotoPickerPresented,
            selection: $photoImport.selection,
            matching: .images
        )
        .onChange(of: photoImport.selection) { _, item in
            loadPhoto(item)
        }
        .fullScreenCover(item: $photoImport.cropSession) { session in
            PersonPhotoCropView(
                image: session.image,
                onCancel: { photoImport.finishCrop() },
                onConfirm: { data in
                    draft.imageData = data
                    photoImport.finishCrop()
                }
            )
        }
        .alert(
            Text(errorTitle),
            isPresented: $errorMessage.isPresent()
        ) {
            Button("OK", role: .cancel) { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }
        .onDisappear {
            photoImport.stop()
        }
    }

    private var nameRow: some View {
        HStack(spacing: 12) {
            Text("Name")
                .fixedSize()
                .accessibilityHidden(true)
            TextField("Required", text: $draft.name)
                .fontWeight(.semibold)
                .multilineTextAlignment(.trailing)
                .textInputAutocapitalization(.words)
                .focused($nameIsFocused)
                .submitLabel(.done)
                .accessibilityLabel(Text("Name"))
                .accessibilityIdentifier("person-editor.name")
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 52)
        .contentShape(Rectangle())
        .onTapGesture { nameIsFocused = true }
    }

    private var canSave: Bool {
        !draft.name.trimmingCharacters(in: .whitespaces).isEmpty && !photoImport.isLoading
    }

    private func save() {
        guard canSave else { return }
        do {
            try onSave(draft)
        } catch PersonUpdateError.duplicateName {
            showError(NSLocalizedString("A person with this name already exists.", comment: ""))
            haptics.play(.warning)
        } catch {
            showError(NSLocalizedString("Could not save person changes.", comment: ""))
            haptics.play(.error)
        }
    }

    /// The composition already played the error haptic and reported the failure.
    private func delete() {
        guard onDelete?() == .failed else { return }
        showError(NSLocalizedString("Nothing was deleted. Try again.", comment: ""), title: "Could not delete this person")
    }

    private func showError(_ message: String, title: LocalizedStringResource = "Photo and name") {
        errorTitle = title
        errorMessage = message
    }

    private func removePhoto() {
        photoImport.discard()
        draft.imageData = nil
    }

    private func loadPhoto(_ item: PhotosPickerItem?) {
        photoImport.load(item) { item in
            try await item.loadTransferable(type: Data.self)
        } onFailure: { error in
            analytics.report(AnalyticsFailure(operation: "load_person_photo", error: error))
            showError(NSLocalizedString("Could not load that photo.", comment: ""))
        }
    }
}

/// The birthday and, once tapped, the day and month wheels under it.
private struct BirthdayRow: View {
    @Binding var birthday: Birthday?
    let onExpand: () -> Void
    @State private var isExpanded = false

    var body: some View {
        VStack(spacing: 0) {
            Button {
                onExpand()
                withAnimation(.easeInOut(duration: 0.2)) {
                    isExpanded.toggle()
                    if isExpanded, birthday == nil { birthday = Birthday.on(Date()) }
                }
            } label: {
                HStack(spacing: 12) {
                    Text("Birthday")
                    Text(birthday?.label() ?? String(localized: "Not set"))
                        .fontWeight(birthday == nil ? .regular : .semibold)
                        .foregroundStyle(birthday == nil ? Color.textTertiary : Color.textPrimary)
                        .multilineTextAlignment(.trailing)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                    Chevron().rotationEffect(.degrees(isExpanded ? 90 : 0))
                }
                .padding(.horizontal, 14)
                .frame(minHeight: 52)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(birthday?.label() ?? String(localized: "Not set"))
            .accessibilityIdentifier("person-editor.birthday")
            if isExpanded {
                wheels
                Button("Remove birthday", role: .destructive) {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        birthday = nil
                        isExpanded = false
                    }
                }
                .foregroundStyle(Color.destructive)
                .padding(.bottom, 14)
                .accessibilityIdentifier("person-editor.birthday.remove")
            }
        }
    }

    private var wheels: some View {
        HStack(spacing: 0) {
            if Self.startsWithDay {
                dayWheel
                monthWheel
            } else {
                monthWheel
                dayWheel
            }
        }
        .pickerStyle(.wheel)
        .frame(height: 160)
        .clipped()
    }

    private static let startsWithDay =
        DateFormatter.dateFormat(fromTemplate: "dMMMM", options: 0, locale: .current)?.hasPrefix("d") ?? false

    private var dayWheel: some View {
        Picker("Day", selection: part(\.day)) {
            ForEach(1...Birthday.days(inMonth: birthday?.month ?? 1), id: \.self) { Text(verbatim: "\($0)") }
        }
    }

    private var monthWheel: some View {
        Picker("Month", selection: part(\.month)) {
            ForEach(Array(Calendar.current.standaloneMonthSymbols.enumerated()), id: \.offset) { index, name in
                Text(verbatim: name).tag(index + 1)
            }
        }
    }

    private func part(_ part: KeyPath<Birthday, Int>) -> Binding<Int> {
        Binding(
            get: { birthday?[keyPath: part] ?? 1 },
            set: { value in
                guard let birthday else { return }
                let month = part == \.month ? value : birthday.month
                let day = part == \.day ? value : birthday.day
                self.birthday = Birthday(month: month, day: min(day, Birthday.days(inMonth: month)))
            })
    }
}

private struct PersonEditorPhotoControl: View {
    let imageData: Data?
    let isLoading: Bool
    let isCompact: Bool
    @Binding var isPickerPresented: Bool
    let onRemove: () -> Void
    @State private var isShowingOptions = false

    var body: some View {
        avatarButton
            .onChange(of: imageData == nil) { _, isEmpty in
                if isEmpty { isShowingOptions = false }
            }
    }

    private var avatarButton: some View {
        Button {
            if imageData == nil {
                isPickerPresented = true
            } else {
                isShowingOptions = true
            }
        } label: {
            ZStack(alignment: .bottomTrailing) {
                AvatarView(initials: "", color: Color.avatarPlaceholder, size: isCompact ? .large : .hero, imageData: imageData)
                Image(systemName: isLoading ? "hourglass" : "plus")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(Color.onFill)
                    .frame(width: 28, height: 28)
                    .background(Color.brandFill, in: Circle())
                    .overlay(Circle().stroke(Color.appBackground, lineWidth: 2))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isLoading)
        .accessibilityLabel(imageData == nil ? Text("Choose photo") : Text("Change photo"))
        .accessibilityHint(imageData == nil ? Text(verbatim: "") : Text("Shows options to change or remove the photo."))
        .accessibilityIdentifier("person-editor.photo")
        .confirmationDialog("Photo", isPresented: $isShowingOptions, titleVisibility: .hidden) {
            Button("Change photo") { isPickerPresented = true }
                .accessibilityIdentifier("person-editor.choose-photo")
            Button("Remove photo", role: .destructive, action: onRemove)
                .accessibilityIdentifier("person-editor.remove-photo")
            Button("Cancel", role: .cancel) {}
        }
    }
}

private struct PersonEditorDeleteAction: View {
    let name: String
    let confirmationMessage: String
    let isDisabled: Bool
    let action: () -> Void
    @State private var isConfirming = false

    var body: some View {
        Button {
            isConfirming = true
        } label: {
            Label("Delete", systemImage: "trash")
                .font(.body.weight(.semibold))
                .foregroundStyle(Color.destructive)
                .frame(maxWidth: .infinity)
                .frame(minHeight: 58)
                .background(
                    Color.surface,
                    in: RoundedRectangle(cornerRadius: DesignMetrics.radiusLarge, style: .continuous)
                )
                .contentShape(RoundedRectangle(cornerRadius: DesignMetrics.radiusLarge, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .accessibilityIdentifier("person-editor.delete")
        .alert("Delete \(name)?", isPresented: $isConfirming) {
            Button("Cancel", role: .cancel) {}
            Button("Delete", role: .destructive, action: action)
        } message: {
            Text(confirmationMessage)
        }
    }
}
