import SwiftUI
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

/// Native on-device Google & Gmail connection view.
/// Connects directly using Google Sign-In with OAuth 2.0 and Keychain token storage,
/// zero server proxies, and on-device privacy.
struct GmailConnectionView: View {
    @Environment(AppEnvironment.self) private var environment
    @State private var selection: GmailSelection?
    @State private var requestingBodiesFor: String?
    @State private var isSyncing = false
    @State private var syncStatus: String?

    private var account: GmailAccountController { environment.gmailAccount }
    private var health: InformationHealth? { environment.informationHealth.first { $0.source == .gmail } }
    private var included: Bool { selection != nil && health?.enabled == true }

    var body: some View {
        List {
            headerSection
            connectionSection

            if account.isConnected {
                inboxSettingsSection
                syncSection
            }

            privacySection
        }
        .suzzmeReadableList()
        .navigationTitle("Gmail")
        .task {
            await environment.restoreGmailSignIn()
            selection = account.gmailSelection()
            await environment.inspectInformation()
        }
        .onChange(of: account.emailAddress) {
            selection = account.gmailSelection()
            syncStatus = nil
        }
        .onChange(of: account.isConnecting) { _, connecting in
            guard !connecting, let owner = requestingBodiesFor else { return }
            requestingBodiesFor = nil
            if owner == account.googleAccountIdentifier, account.hasBodyAccess, account.errorMessage == nil,
               let selection, included {
                saveSelection(mode: selection.mode, bodies: true)
            }
        }
    }

    // MARK: - Sections

    private var headerSection: some View {
        Section {
            VStack(alignment: .leading, spacing: SuzzmeTheme.Spacing.small) {
                HStack(spacing: SuzzmeTheme.Spacing.medium) {
                    Image("Integration-gmail")
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(width: 44, height: 44)
                        .clipShape(RoundedRectangle(cornerRadius: SuzzmeTheme.Radius.control, style: .continuous))

                    VStack(alignment: .leading, spacing: 2) {
                        Text("Gmail")
                            .font(.title2.weight(.bold))
                        Text("Direct on-device Google sync")
                            .font(.caption)
                            .foregroundStyle(SuzzmeTheme.textSecondary)
                    }
                }

                Text("Daily Summary checks up to \(GmailLimits.messagesPerRefresh) messages from your selected inbox over the past 12 hours. Message bodies are optional.")
                    .font(.subheadline)
                    .foregroundStyle(SuzzmeTheme.textSecondary)
            }
            .padding(.vertical, SuzzmeTheme.Spacing.xs)
        }
    }

    private var connectionSection: some View {
        Section("Google Account") {
            if account.isConnected {
                HStack {
                    Label(account.emailAddress ?? "Google Account", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(SuzzmeTheme.success)
                    Spacer()
                    Text("Connected")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(SuzzmeTheme.success)
                }

                HStack {
                    Text("Header Access")
                    Spacer()
                    Text(account.hasMetadataAccess ? "Read-only" : "None")
                        .font(.caption)
                        .foregroundStyle(SuzzmeTheme.textSecondary)
                }

                HStack {
                    Text("Message body access")
                    Spacer()
                    Text(account.hasBodyAccess ? "Allowed" : "Not granted")
                        .font(.caption)
                        .foregroundStyle(SuzzmeTheme.textSecondary)
                }
                if let error = account.errorMessage {
                    Text(error).font(.caption).foregroundStyle(SuzzmeTheme.warning)
                }

                Button(role: .destructive) {
                    Task {
                        await environment.disconnectGmail()
                    }
                } label: {
                    Label("Disconnect Google Account", systemImage: "rectangle.portrait.and.arrow.right")
                }
            } else {
                VStack(alignment: .leading, spacing: SuzzmeTheme.Spacing.small) {
                    Text("Sign in with Google to grant read-only access to your inbox metadata.")
                        .font(.subheadline)
                        .foregroundStyle(SuzzmeTheme.textSecondary)

                    if let error = account.errorMessage {
                        Text(error)
                            .font(.caption)
                            .foregroundStyle(SuzzmeTheme.warning)
                    }

                    Button {
                        connectGoogle()
                    } label: {
                        HStack {
                            if account.isConnecting {
                                ProgressView()
                                    .controlSize(.small)
                                    .padding(.trailing, 4)
                            } else {
                                Image(systemName: "person.badge.key.fill")
                            }
                            Text(account.isConnecting ? "Connecting to Google…" : "Connect with Google")
                                .fontWeight(.semibold)
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(SuzzmeTheme.intelligencePrimary)
                    .disabled(account.isConnecting || !account.isConfigured)
                }
                .padding(.vertical, SuzzmeTheme.Spacing.xs)
            }
        }
    }

    private var inboxSettingsSection: some View {
        Section("Daily Summary") {
            Toggle("Include Gmail in Daily Summary", isOn: Binding(get: { included }, set: { enabled in
                if enabled && selection == nil {
                    saveSelection(mode: .recentInbox, bodies: false)
                } else {
                    syncStatus = nil
                    Task { await environment.setInformationEnabled(.gmail, enabled: enabled) }
                }
            }))
            .disabled(health == nil || isSyncing || account.isConnecting)
            if included, let selection {
                Picker("Inbox", selection: Binding(get: { selection.mode }, set: {
                    saveSelection(mode: $0, bodies: selection.includeBodies)
                })) {
                    ForEach(GmailSelection.Mode.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .disabled(isSyncing || account.isConnecting)
                Toggle("Summarize message bodies with on-device AI", isOn: Binding(get: {
                    selection.includeBodies
                }, set: { enabled in
                    if enabled && !account.hasBodyAccess {
                        requestingBodiesFor = account.googleAccountIdentifier
                        requestBodyAccess()
                    } else {
                        saveSelection(mode: selection.mode, bodies: enabled)
                    }
                }))
                .disabled(isSyncing || account.isConnecting)
            }
        }
    }

    private var syncSection: some View {
        Section("Sync") {
            if included, let health {
                if let date = health.lastSuccess {
                    Text("Last checked \(date.formatted(date: .abbreviated, time: .shortened))")
                }
                if health.state == .healthy && health.limited {
                    Text("Only part of the inbox could be checked. Try a narrower inbox or refresh again.")
                        .font(.caption).foregroundStyle(SuzzmeTheme.warning)
                }
            }
            Button {
                triggerSync()
            } label: {
                HStack {
                    if isSyncing {
                        ProgressView().controlSize(.small).padding(.trailing, 4)
                    }
                    Text(isSyncing ? "Checking Gmail…" : "Check Gmail Now")
                }
            }
            .disabled(!included || isSyncing || account.isConnecting || environment.isRefreshingInformation || environment.isPreparingBriefing)

            if let syncStatus {
                Text(syncStatus)
                    .font(.caption)
                    .foregroundStyle(SuzzmeTheme.textSecondary)
            }
        }
    }

    private var privacySection: some View {
        Section("Privacy & Security") {
            VStack(alignment: .leading, spacing: SuzzmeTheme.Spacing.xs) {
                Label("Zero Server Proxy", systemImage: "lock.shield.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(SuzzmeTheme.intelligencePrimary)
                Text("Your Google OAuth tokens remain strictly inside your device's Keychain. All queries connect directly from this device to Google's servers. Raw emails are never forwarded or shared with third parties.")
                    .font(.caption)
                    .foregroundStyle(SuzzmeTheme.textSecondary)
            }
            .padding(.vertical, 4)
        }
    }

    // MARK: - Actions

    private func connectGoogle() {
        #if os(macOS)
        if let window = NSApplication.shared.windows.first(where: { $0.isKeyWindow }) ?? NSApplication.shared.windows.first {
            account.connect(presenting: window)
        }
        #elseif os(iOS)
        if let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene,
           let root = scene.windows.first(where: { $0.isKeyWindow })?.rootViewController {
            account.connect(presenting: root)
        }
        #endif
    }

    private func requestBodyAccess() {
        #if os(macOS)
        if let window = NSApplication.shared.windows.first(where: { $0.isKeyWindow }) ?? NSApplication.shared.windows.first {
            account.requestBodyAccess(presenting: window)
        }
        #elseif os(iOS)
        if let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene,
           let root = scene.windows.first(where: { $0.isKeyWindow })?.rootViewController {
            account.requestBodyAccess(presenting: root)
        }
        #endif
    }

    private func saveSelection(mode: GmailSelection.Mode, bodies: Bool) {
        guard let accountID = account.googleAccountIdentifier else { return }
        let previous = account.gmailSelection()
        guard previous?.mode != mode || previous?.includeBodies != bodies else { return }
        do {
            try GmailSelectionStore.save(mode: mode, includeBodies: bodies, accountID: accountID)
            selection = account.gmailSelection()
            syncStatus = nil
            isSyncing = true
            Task {
                defer { isSyncing = false }
                let prefix = previous.map { GmailAccessGrant.namespace(for: accountID) + $0.prefix }
                await environment.gmailSelectionChanged(retiredPrefix: prefix)
            }
        } catch {
            syncStatus = "Failed to save selection."
        }
    }

    private func triggerSync() {
        guard !isSyncing else { return }
        isSyncing = true
        syncStatus = "Checking inbox messages…"
        Task {
            let requestedAt = Date.now
            await environment.refreshInformation(force: true, source: .gmail, updatesAutomaticSummary: false)
            let health = environment.informationHealth.first { $0.source == .gmail }
            if let health, health.state == .healthy, let checkedAt = health.lastSuccess, checkedAt >= requestedAt {
                syncStatus = health.considered == 0 ? "No matching recent messages." : "Gmail check complete."
                await environment.prepareProactiveBriefing()
            } else {
                syncStatus = "Gmail couldn’t be checked. Review its connection and try again."
            }
            isSyncing = false
        }
    }
}
