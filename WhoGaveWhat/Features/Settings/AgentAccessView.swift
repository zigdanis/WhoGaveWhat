import AuthenticationServices
import SwiftUI

/// The row in Settings that leads to agent access and says whether it is on.
struct AgentAccessSettingsRow: View {
    let composition: AppComposition
    let access: AgentAccessService

    var body: some View {
        NavigationLink {
            AgentAccessView(composition: composition, access: access)
        } label: {
            SettingsValueRow(icon: "sparkles", label: "Agent access", value: String(localized: value))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("settings.agents")
    }

    private var value: LocalizedStringResource {
        switch access.status {
        case .on: "On"
        case .off, .signedOut: "Off"
        // Agents may still have access, so this is not "Off".
        case .expired: "Sign-in needed"
        }
    }
}

/// Settings → Agent access: turning it on with a passkey, and then the switch, the address to give to an agent, the
/// state of the last sync and the deletion of the server's copy.
struct AgentAccessView: View {
    let composition: AppComposition
    let access: AgentAccessService
    @Environment(\.authorizationController) private var authorizationController
    @State private var isConfirmingDeletion = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                switch access.status {
                case .signedOut, .expired: signedOut
                case .on, .off: signedIn
                }
            }
            .padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 30)
        }
        .readableColumn()
        .scrollIndicators(.hidden)
        .background(Color.appBackground)
        .navigationTitle("Agent access")
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("agents.screen")
    }

    // MARK: - Signed out

    @ViewBuilder
    private var signedOut: some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                Text(
                    "Claude, ChatGPT and other agents will be able to view, add, change and delete gifts and people, even when the app is closed."
                )
                .foregroundStyle(Color.textPrimary)
                Text(
                    "A copy of your gifts and people, without photos, is kept on the app's server. Agents get access only after you approve it with your passkey."
                )
                .foregroundStyle(Color.textSecondary)
            }
            .font(Font.app(16, .regular))
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
        }
        if let problem = access.problem {
            ProblemText(problem: problem).padding(.top, 10)
        } else if access.status == .expired {
            SettingsFootnote(text: Text("You were signed out. Sign in with your passkey again."))
                .padding(.top, 10)
                .accessibilityIdentifier("agents.expired")
        }
        VStack(spacing: 4) {
            // Someone whose session ended already has an account, and a new passkey would make another one.
            if access.status == .expired {
                mainButton("Sign in with a passkey", .login)
                quietButton("Create a new passkey", .register)
            } else {
                mainButton("Turn on with a passkey", .register)
                quietButton("I already have a passkey", .login)
            }
        }
        .disabled(access.isBusy)
        .padding(.top, 20)
    }

    private func mainButton(_ title: LocalizedStringResource, _ ceremony: PasskeyCeremony) -> some View {
        Button {
            signIn(ceremony)
        } label: {
            HStack(spacing: 8) {
                if access.isBusy { ProgressView().tint(Color.onFill) }
                Text(title)
            }
            .font(Font.app(17, .semibold))
            .foregroundStyle(Color.onFill)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 4)
        }
        .prominentCapsuleButton()
        .accessibilityIdentifier("agents.\(ceremony.rawValue)")
    }

    private func quietButton(_ title: LocalizedStringResource, _ ceremony: PasskeyCeremony) -> some View {
        Button {
            signIn(ceremony)
        } label: {
            Text(title)
                .font(Font.app(16, .regular))
                .foregroundStyle(Color.brand)
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("agents.\(ceremony.rawValue)")
    }

    private func signIn(_ ceremony: PasskeyCeremony) {
        Task {
            await access.signIn(ceremony) { options in
                try PasskeyCredential(await authorizationController.performRequest(options.request()))
            }
        }
    }

    // MARK: - Signed in

    @ViewBuilder
    private var signedIn: some View {
        Card {
            HStack(spacing: 12) {
                SettingsIconTile(name: "sparkles")
                Toggle(isOn: Binding(get: { access.status == .on }, set: setEnabled)) {
                    Text("Agent access").font(Font.app(16, .regular)).foregroundColor(Color.textPrimary)
                }
                .tint(Color.brandFill)
                .disabled(access.isBusy)
            }
            .padding(.horizontal, 14).padding(.vertical, 7)
            .accessibilityIdentifier("agents.toggle")
        }
        status.padding(.top, 7)

        if access.status == .on {
            SectionHeader(text: "Address for agents").padding(.top, 24).padding(.bottom, 7)
            Card { AgentAddressRow() }
            SettingsFootnote(
                text: Text("Add it to your agent as a connector or MCP server, then approve access with your passkey.")
            )
            .padding(.top, 7)
            changesNote.padding(.top, 24)
        }

        Card {
            Button {
                isConfirmingDeletion = true
            } label: {
                Text("Delete data from the server")
                    .font(Font.app(16, .regular)).foregroundStyle(Color.destructive)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 14).padding(.vertical, 6)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(access.isBusy)
            .accessibilityIdentifier("agents.delete")
            .confirmationDialog(
                "Delete your data from the server?", isPresented: $isConfirmingDeletion, titleVisibility: .visible
            ) {
                Button("Delete from Server", role: .destructive) {
                    Task { await access.deleteServerData() }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Agents will lose access. Your gifts and people in the app stay as they are.")
            }
        }
        .padding(.top, 24)
    }

    private func setEnabled(_ isOn: Bool) {
        Task { await access.setEnabled(isOn) }
    }

    @ViewBuilder
    private var status: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let problem = access.problem { ProblemText(problem: problem) }
            if access.isBusy {
                // The switch has moved, but the server has not confirmed it yet.
                SettingsFootnote(text: Text("Waiting for the server…"))
            } else if access.status == .off {
                SettingsFootnote(
                    text: Text("Agents can't see your gifts and people. The copy on the server stays until you delete it."))
            } else if access.isSyncing {
                SettingsFootnote(text: Text("Syncing…"))
            } else {
                if let date = access.lastSyncedAt {
                    let time = date.formatted(.relative(presentation: .named, unitsStyle: .wide))
                    SettingsFootnote(text: Text("Last synced \(time).", comment: "Relative time, e.g. 2 minutes ago."))
                }
                if access.problem != nil, access.isSyncProblem {
                    Button {
                        Task { await access.syncNow() }
                    } label: {
                        Text("Try again")
                            .font(Font.app(16, .regular)).foregroundStyle(Color.brand)
                            .padding(.horizontal, 14)
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("agents.retry")
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("agents.status")
    }

    @ViewBuilder
    private var changesNote: some View {
        if composition.iCloudBackup?.canBackUp == true {
            SettingsFootnote(
                text: Text(
                    "Agents' changes appear when you open the app. If they delete people or gifts, you can bring them back with Restore from iCloud."
                ))
        } else {
            VStack(alignment: .leading, spacing: 6) {
                SettingsFootnote(text: Text("Agents' changes appear when you open the app."))
                Warning(text: Text("There is no iCloud backup now, so people and gifts that agents delete can't be brought back."))
                    .accessibilityIdentifier("agents.no-backup")
            }
        }
    }
}

/// The address with a button that copies it.
private struct AgentAddressRow: View {
    @Environment(\.haptics) private var haptics
    @State private var isCopied = false

    var body: some View {
        Button {
            UIPasteboard.general.string = JournalServer.agentAddress
            haptics.play(.softImpact)
            isCopied = true
        } label: {
            HStack(spacing: 12) {
                Text(verbatim: JournalServer.agentAddress)
                    .font(Font.app(16, .regular)).foregroundStyle(Color.textPrimary)
                    .lineLimit(1).minimumScaleFactor(0.7).truncationMode(.middle)
                Spacer(minLength: 8)
                Label(isCopied ? "Copied" : "Copy", systemImage: isCopied ? "checkmark" : "doc.on.doc")
                    .labelStyle(.iconOnly)
                    .font(.system(size: 17, weight: .regular)).foregroundStyle(Color.brand)
                    .contentTransition(.symbolEffect(.replace))
            }
            .padding(.horizontal, 14).padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("agents.address")
        .task(id: isCopied) {
            guard isCopied, (try? await Task.sleep(for: .seconds(2))) != nil else { return }
            isCopied = false
        }
    }
}

private struct ProblemText: View {
    let problem: AgentAccessService.Problem

    var body: some View {
        Warning(text: Text(message)).accessibilityIdentifier("agents.problem")
    }

    private var message: LocalizedStringResource {
        switch problem {
        case .offline: "Couldn't reach the server. Check your internet connection."
        case .noPlaces: "The test has no free places yet. Try again later."
        case .unknownPasskey: "This passkey doesn't work any more. Turn on access with a new one."
        case .journalFull: "There is too much data for the server, so new changes don't get there."
        case .copyFailed:
            "Agents deleted something, but a copy of your data couldn't be saved to iCloud first. Their changes will appear once it can be saved."
        case .tryLater: "Something went wrong. Try again a little later."
        }
    }
}

private struct Warning: View {
    let text: Text

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(Color.even)
                .accessibilityHidden(true)
            text.foregroundStyle(Color.textPrimary)
        }
        .font(Font.app(13, .regular))
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}
