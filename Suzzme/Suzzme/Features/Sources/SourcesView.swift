import SwiftUI
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

struct SourcesView: View {
    var body: some View {
        #if os(macOS)
        KnowledgeSourcesPage()
        #else
        SourcesListView()
        #endif
    }
}

#if os(iOS)
private struct SourcesListView: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        content
        .navigationTitle("Sources")
        .task {
            await environment.restoreGmailSignIn()
            await environment.refreshSourcePermissions()
            await environment.inspectInformation()
        }
        .refreshable {
            await environment.restoreGmailSignIn()
            await environment.refreshSourcePermissions()
            await environment.refreshInformation(force: true)
        }
    }

    private var content: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: SuzzmeTheme.Spacing.small) {
                    Text("Context, with your permission")
                        .font(.title2.weight(.semibold))
                        .accessibilityAddTraits(.isHeader)
                    Text("Choose which authorized sources Suzzme can include in your Daily Summary. You can review access and recent updates for each source.")
                        .font(.subheadline)
                        .foregroundStyle(SuzzmeTheme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.vertical, SuzzmeTheme.Spacing.xs)
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            }
            Section("On this device") {
                ForEach([SuzzmeContextSourceKind.calendar, .reminders]) { kind in
                    NavigationLink { LocalSourceDetail(kind: kind) } label: { sourceRow(kind) }
                }
                NavigationLink { LocalKnowledgeView() } label: {
                    overview(symbol: "books.vertical.fill", title: "Local Knowledge & Files",
                             purpose: "Obsidian vaults, Markdown notes, and PDFs",
                             status: "\(environment.localKnowledge.notes.count) notes", health: nil)
                }
                if let error = environment.sourcePermissionError {
                    Text(error).font(.footnote).foregroundStyle(SuzzmeTheme.textSecondary)
                }
            }
            Section("Messages") {
                NavigationLink { GmailConnectionView() } label: {
                    overview(symbol: "envelope", title: "Gmail", purpose: "Important recent email", status: environment.gmailAccount.isConnected ? "Connected" : "Connect with Google", health: health(for: .gmail))
                }
                overview(symbol: "bubble.left.and.bubble.right", title: "WhatsApp",
                         purpose: "Choose chats in Suzzme on your Mac",
                         status: "Mac only", health: nil)
            }
            Section {
                NavigationLink { InformationInspectionView() } label: {
                    HStack(alignment: .top, spacing: SuzzmeTheme.Spacing.medium) {
                        Image(systemName: "clock.arrow.circlepath")
                            .font(.title3)
                            .foregroundStyle(SuzzmeTheme.textSecondary)
                            .frame(width: SuzzmeTheme.Spacing.extraLarge)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: SuzzmeTheme.Spacing.xxs) {
                            Text("Recent information").font(.headline)
                            Text("Review and clear saved source updates")
                                .font(.subheadline)
                                .foregroundStyle(SuzzmeTheme.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(.vertical, SuzzmeTheme.Spacing.xs)
                    .accessibilityElement(children: .combine)
                }
                if let error = environment.informationError {
                    Text(error).font(.footnote).foregroundStyle(SuzzmeTheme.textSecondary)
                }
            } header: { Text("Your controls") } footer: {
                Text("Access and recent updates are separate. Turning updates off stops intake; it does not change source items or Personal Memory.")
                        .lineLimit(nil).fixedSize(horizontal: false, vertical: true)
            }
        }
        .suzzmeReadableList()
    }

    private func health(for source: InformationSourceID) -> InformationHealth? {
        environment.informationHealth.first { $0.source == source }
    }
    private func sourceRow(_ kind: SuzzmeContextSourceKind) -> some View {
        let status = environment.sourcePermissions[kind] ?? .notDetermined
        return overview(symbol: kind.symbol, title: kind.title, purpose: kind.sourcePurpose, status: status.accessDescription, health: InformationSourceID(rawValue: kind.rawValue).flatMap { health(for: $0) })
    }
    private func overview(symbol: String, title: String, purpose: String, status: String, health: InformationHealth?) -> some View {
        HStack(alignment: .top, spacing: SuzzmeTheme.Spacing.medium) {
            IntegrationBrandMark(name: title, symbol: symbol)
                .frame(width: SuzzmeTheme.Spacing.extraLarge).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: SuzzmeTheme.Spacing.xs) {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: SuzzmeTheme.Spacing.small) {
                        Text(title).font(.headline).fixedSize()
                        Spacer(minLength: SuzzmeTheme.Spacing.small)
                        Text(status).font(.caption.weight(.medium))
                            .foregroundStyle(SuzzmeTheme.textSecondary)
                            .fixedSize()
                    }
                    VStack(alignment: .leading, spacing: SuzzmeTheme.Spacing.xxs) {
                        Text(title).font(.headline)
                        Text(status).font(.caption.weight(.medium))
                            .foregroundStyle(SuzzmeTheme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Text(purpose).font(.subheadline).foregroundStyle(SuzzmeTheme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let health {
                    Label(health.enabled ? health.state.label : "Recent updates off", systemImage: health.enabled ? health.state.overviewSymbol : "pause.circle")
                        .font(.caption).foregroundStyle(SuzzmeTheme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if let lastSuccess = health.lastSuccess {
                        Text("Last checked \(lastSuccess.formatted(date: .abbreviated, time: .shortened))")
                            .font(.caption)
                            .foregroundStyle(SuzzmeTheme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        .padding(.vertical, SuzzmeTheme.Spacing.xs)
        .accessibilityElement(children: .combine)
    }
}

#endif

#if os(macOS)
private struct KnowledgeSourcesPage: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var integration: IntegrationDirectoryItem?
    @State private var showsGranola = false
    @State private var previousSources: PreviousMacSources?
    @State private var restoreMessage: String?

    /// The Developer ID build has its own preferences domain outside the old
    /// sandbox. Offer only missing selections saved for the same Google account.
    private struct PreviousMacSources {
        let accountID: String
        let inbox: GmailSelection?
        let messages: AppleMessagesSource.Connection?

        static func load(account: String) -> Self? {
            guard let bundle = Bundle.main.bundleIdentifier,
                  !UserDefaults.standard.bool(forKey: "suzzme.sources.migrated.v1") else { return nil }
            let old = FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Library/Containers/\(bundle)/Data/Library/Preferences/\(bundle).plist")
            guard let data = try? Data(contentsOf: old), data.count < 4_000_000,
                  let values = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
                  let raw = values[GmailSelectionStore.key(account)] as? Data, raw.count <= 1024,
                  let selection = try? JSONDecoder().decode(GmailSelection.self, from: raw) else { return nil }
            let inbox = GmailSelectionStore.load(accountID: account) == nil ? selection : nil
            var messages: AppleMessagesSource.Connection?
            if AppleMessagesSource.Connection.current == nil,
               let previous = values[AppleMessagesSource.Connection.key] as? Data,
               let stored = try? PropertyListDecoder().decode(AppleMessagesSource.Connection.self, from: previous),
               !stored.chats.isEmpty {
                messages = stored
            }
            guard messages != nil || inbox != nil else { return nil }
            return .init(accountID: account, inbox: inbox, messages: messages)
        }
    }

    private func restorePreviousSources(_ previous: PreviousMacSources) async {
        guard previous.accountID == environment.gmailAccount.googleAccountIdentifier else { return }
        previousSources = nil
        do {
            if let inbox = previous.inbox, GmailSelectionStore.load(accountID: previous.accountID) == nil {
                try GmailSelectionStore.save(mode: inbox.mode, includeBodies: inbox.includeBodies, accountID: previous.accountID)
                await environment.setInformationEnabled(.gmail, enabled: true)
            }
            guard previous.accountID == environment.gmailAccount.googleAccountIdentifier else { return }
            if let connection = previous.messages, AppleMessagesSource.Connection.current == nil {
                try await environment.setMessageChats(connection.chats, bookmark: connection.bookmark)
            }
            UserDefaults.standard.set(true, forKey: "suzzme.sources.migrated.v1")
        } catch {
            restoreMessage = "Check Gmail and iMessage access to finish restoring your selections."
        }
    }
    @State private var showsWhatsApp = false
    @State private var workspace: ComposioWorkspace?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: SuzzmeTheme.Spacing.large) {
                introduction
                if let previousSources, previousSources.accountID == environment.gmailAccount.googleAccountIdentifier {
                    SuzzmeCard {
                        Text("Selections from your previous Mac build").font(.headline)
                        if let inbox = previousSources.inbox {
                            Text("Gmail · \(inbox.mode.title) · \(inbox.includeBodies ? "Message bodies included" : "Headers only")")
                        }
                        if let messages = previousSources.messages { Text("iMessage · \(messages.chats.count) selected chats") }
                        Button("Restore these selections for Daily Summary") {
                            Task { await restorePreviousSources(previousSources) }
                        }
                        .frame(minHeight: SuzzmeTheme.Layout.touchTarget)
                        .accessibilityIdentifier("suzzme-restore-previous-sources")
                    }
                }
                if let restoreMessage { Text(restoreMessage).foregroundStyle(SuzzmeTheme.warning) }
                emailAndCalendars
                messages
                Divider()
                appsAndNotes
                SourceFolders()
                Divider()
                connectedApps
                sourceHealth
            }
            .frame(maxWidth: SuzzmeTheme.Layout.readingWidth - SuzzmeTheme.Spacing.extraLarge, alignment: .leading)
            .padding(.horizontal, SuzzmeTheme.Spacing.extraLarge)
            .padding(.vertical, SuzzmeTheme.Spacing.large)
            .frame(maxWidth: SuzzmeTheme.Layout.workspaceWidth, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 0) {
                Divider()
                Label("You choose what Suzzme can read.", systemImage: "shield")
                    .font(.caption)
                    .foregroundStyle(SuzzmeTheme.textSecondary)
                    .padding(.vertical, SuzzmeTheme.Spacing.small)
                    .frame(maxWidth: .infinity)
            }
            .background(SuzzmeTheme.pageBackground)
        }
        .background(SuzzmeTheme.pageBackground)
        .navigationTitle("Sources")
        .task {
            await environment.restoreGmailSignIn()
            await environment.refreshSourcePermissions()
            await environment.inspectInformation()
            await environment.loadWhatsAppChats()
            await loadConnections()
            if let account = environment.gmailAccount.googleAccountIdentifier {
                previousSources = PreviousMacSources.load(account: account)
            }
        }
        .refreshable { await environment.refreshInformation(force: true) }
        .sheet(item: $integration, onDismiss: { Task { await loadConnections() } }) { item in
            if workspace?.accounts.contains(where: { $0.isActive && $0.service == item.id }) == true
                || ["slack", "outlook", "notion"].contains(item.id) && !hasDirectAccount(item) {
                ComposioSourceSheet(item: item)
            } else {
                AppIntegrationSheet(item: item)
            }
        }
        .sheet(isPresented: $showsGranola) { GranolaSourceSheet() }
    }

    private var introduction: some View {
        VStack(alignment: .leading, spacing: SuzzmeTheme.Spacing.xs) {
            Text("Knowledge Sources")
                .foregroundStyle(SuzzmeTheme.textPrimary)
                .font(.largeTitle.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
            Text("Choose what Suzzme can use to understand your day.")
            Text("Select a source to connect it or manage what goes into your Daily Summary.")
        }
        .foregroundStyle(SuzzmeTheme.textSecondary)
        .font(.body)
    }

    private var emailAndCalendars: some View {
        sourceGroup("Email & calendars", recommended: true,
                    note: "Apple Mail and Calendar use the access you grant on this Mac. Google and Outlook connect through the accounts you choose.") {
            source(.gmail, title: "Gmail", symbol: "envelope", artwork: "Knowledge-Gmail",
                   detail: "Recent email from your Google account") {
                GoogleSourcePanel(recipe: nil, artwork: "Knowledge-Gmail") { GmailConnectionView() }
            }
            googleSource(.googleCalendar, artwork: "Knowledge-GoogleCalendar", detail: "A calendar you choose")
            integrationSource("outlook", title: "Outlook Mail", artwork: "Knowledge-Outlook",
                              detail: "Selected inbox updates")
            KnowledgeSourceTile(title: "Outlook Calendar", symbol: "calendar", artwork: "Knowledge-Outlook",
                                detail: "Calendar access is unavailable", subtitle: "Unavailable", status: .unavailable)
            source(.mail, title: "Apple Mail", symbol: "envelope.badge", artwork: "Knowledge-AppleMail",
                   detail: "Mail accounts you choose on this Mac") { AppleMailAccountPicker().sourcePanelSize() }
            source(.calendar, title: "Apple Calendar", symbol: "calendar", artwork: "Knowledge-AppleCalendar",
                   detail: "Events and schedule changes") {
                SourceSettingsPanel { LocalSourceDetail(kind: .calendar) }
            }
        }
    }

    private var messages: some View {
        sourceGroup("Messages", note: "Suzzme checks the conversations you select on this Mac. You can change your selection at any time.") {
            Button { showsWhatsApp = true } label: {
                KnowledgeSourceTile(title: "WhatsApp", symbol: "bubble.left.and.bubble.right", artwork: "Knowledge-WhatsApp",
                                    detail: "Choose chats and groups on this Mac",
                                    subtitle: chatDetail(environment.whatsAppFolderConnected ? environment.selectedWhatsAppChats.count : 0),
                                    status: healthStatus(.whatsapp))
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("suzzme-source-whatsapp")
            .sheet(isPresented: $showsWhatsApp) {
                WhatsAppLocalView(onDone: { showsWhatsApp = false }).sourcePanelSize()
            }
            source(.messages, title: "iMessage", symbol: "message", artwork: "Knowledge-IMessage",
                   detail: "Choose conversations on this Mac", subtitle: chatDetail(environment.selectedMessageChats.count)) {
                MessagesChatPicker().sourcePanelSize()
            }
        }
    }

    private func chatDetail(_ count: Int) -> String {
        guard count > 0 else { return "Choose the chats that matter" }
        return "\(count) \(count == 1 ? "chat" : "chats") selected · Manage"
    }

    private var appsAndNotes: some View {
        VStack(alignment: .leading, spacing: SuzzmeTheme.Spacing.small) {
            sectionHeading("Apps & notes")
            KnowledgeSourceFlow {
                googleSource(.googleDrive, artwork: "Knowledge-GoogleDrive", detail: "Files you authorize", compact: true)
                integrationSource("slack", title: "Slack", artwork: "Knowledge-Slack",
                                  detail: "Selected channel messages", compact: true)
                integrationSource("notion", title: "Notion", artwork: "Knowledge-Notion",
                                  detail: "Pages you allow", subtitle: "Connect to Suzzme", compact: true)
                Button { showsGranola = true } label: {
                    KnowledgeSourceTile(title: "Granola", symbol: "person.3", artwork: "Knowledge-Granola",
                                        detail: "Meeting notes", subtitle: "Meeting notes",
                                        status: healthStatus(.granola), compact: true)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("suzzme-source-granola")
                source(.notes, title: "Apple Notes", symbol: "note.text", artwork: "Knowledge-AppleNotes",
                       detail: "Recent changes to your notes", compact: true) { SourceSettingsPanel { AppleNotesSummarySettings() } }
                source(.reminders, title: "Reminders", symbol: "checklist", detail: "Tasks and due dates", compact: true) {
                    SourceSettingsPanel { LocalSourceDetail(kind: .reminders) }
                }
            }
        }
    }

    private func loadConnections() async {
        await environment.integrations.load()
        let updated = environment.makeComposioWorkspace()
        await updated.load()
        workspace = updated
    }

    private func hasDirectAccount(_ item: IntegrationDirectoryItem) -> Bool {
        environment.integrations.accounts.contains { $0.service == item.integrationID && $0.state == .ready }
    }

    private func connected(_ item: IntegrationDirectoryItem) -> Bool {
        hasDirectAccount(item) || workspace?.accounts.contains { $0.service == item.id && $0.isActive } == true
    }

    private var connectedApps: some View {
        let apps = IntegrationDirectoryItem.catalog.filter { connected($0) }
        return VStack(alignment: .leading, spacing: SuzzmeTheme.Spacing.small) {
            sectionHeading("Connected apps")
            Text("Manage the accounts Suzzme can use when you ask.")
                .font(.callout).foregroundStyle(SuzzmeTheme.textSecondary)
            KnowledgeSourceFlow {
                ForEach(apps) { item in
                    Button { integration = item } label: {
                        KnowledgeSourceTile(title: item.name, symbol: item.symbol, artwork: IntegrationBrandMark.assets[item.name],
                                            detail: "Manage connection", subtitle: "Connected", status: .linked, compact: true)
                    }.buttonStyle(.plain)
                }
                NavigationLink { IntegrationsView() } label: {
                    KnowledgeSourceTile(title: apps.isEmpty ? "Browse apps" : "Add app", symbol: "square.grid.2x2",
                                        artwork: nil, detail: "Browse integrations", status: .setup("Browse integrations"), compact: true)
                }.buttonStyle(.plain)
            }
        }
    }

    @ViewBuilder private var sourceHealth: some View {
        let active = environment.informationHealth.filter { $0.enabled }
        if !active.isEmpty {
            DisclosureGroup {
                ForEach(active) { health in
                    VStack(alignment: .leading, spacing: SuzzmeTheme.Spacing.xs) {
                        Text(health.source.title).font(.headline)
                        Text(health.limited && health.state == .healthy ? "Checked with limits" : health.state.label)
                        if let date = health.lastSuccess {
                            Text("Last successful check · \(date.formatted())")
                        } else {
                            Text("No successful check yet")
                        }
                    }
                    .font(.subheadline)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, SuzzmeTheme.Spacing.small)
                    .accessibilityElement(children: .combine)
                }
            } label: {
                let issues = active.filter { $0.state != .healthy || $0.limited || $0.lastSuccess == nil }.count
                Label("Source health · \(active.count) enabled · \(issues) to review", systemImage: "checklist")
                    .frame(minHeight: SuzzmeTheme.Layout.touchTarget)
            }
        }
        NavigationLink { InformationInspectionView() } label: {
            Label("Recent source updates", systemImage: "clock.arrow.circlepath")
                .frame(minHeight: SuzzmeTheme.Layout.touchTarget)
        }
        if let error = environment.sourcePermissionError ?? environment.informationError {
            Label(error, systemImage: "exclamationmark.circle")
                .font(.footnote).foregroundStyle(SuzzmeTheme.textSecondary)
        }
    }

    private func sectionHeading(_ title: String) -> some View {
        Text(title)
            .font(.title2.weight(.semibold))
            .accessibilityAddTraits(.isHeader)
    }

    private func sourceGroup<Content: View>(_ title: String, recommended: Bool = false, note: String,
                                            @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: SuzzmeTheme.Spacing.small) {
            HStack(alignment: .firstTextBaseline) {
                sectionHeading(title)
                Spacer()
                if recommended {
                    Label("Recommended", systemImage: "sparkles")
                        .font(.callout)
                        .foregroundStyle(SuzzmeTheme.textSecondary)
                }
            }
            LazyVGrid(columns: [GridItem(dynamicTypeSize.isAccessibilitySize ? .flexible()
                : .adaptive(minimum: 252), spacing: SuzzmeTheme.Spacing.medium)],
                alignment: .leading, spacing: SuzzmeTheme.Spacing.xs) {
                content()
            }
            Label(note, systemImage: "lock")
                .font(.caption)
                .foregroundStyle(SuzzmeTheme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func source<Destination: View>(_ id: InformationSourceID, title: String, symbol: String,
                                          artwork: String? = nil, detail: String, subtitle: String? = nil,
                                          compact: Bool = false,
                                          @ViewBuilder destination: @escaping () -> Destination) -> some View {
        SourcePanelButton(destination: destination) {
            KnowledgeSourceTile(title: title, symbol: symbol, artwork: artwork, detail: detail, subtitle: subtitle,
                                status: healthStatus(id), compact: compact)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("suzzme-source-\(id.rawValue)")
    }

    @ViewBuilder private func googleSource(_ id: IntegrationID, artwork: String, detail: String, compact: Bool = false) -> some View {
        if let recipe = ProviderReadRecipe.find(id) {
            let status = googleSourceStatus(id)
            SourcePanelButton {
                GoogleSourcePanel(recipe: recipe, artwork: artwork) {
                    GoogleProviderConnectionView(recipe: recipe)
                }
            } label: {
                KnowledgeSourceTile(title: recipe.name, symbol: "app", artwork: artwork, detail: detail,
                    subtitle: id == .googleCalendar ? status.label : nil, status: status,
                    compact: compact)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("suzzme-source-\(id.rawValue)")
        }
    }

    private func googleSourceStatus(_ id: IntegrationID) -> KnowledgeSourceTile.Status {
        guard environment.gmailAccount.hasGoogleAccess(id) else {
            return id == .googleCalendar && environment.googleCalendarSelection?.enabled == true
                ? .attention("Review access") : .setup("Set up")
        }
        guard id == .googleCalendar else { return .ready("Access granted") }
        switch environment.googleCalendarSummaryState {
        case .disabled: return .manage("Daily Summary off")
        case .healthy: return .ready("Daily Summary on")
        case let state: return .attention(state.label)
        }
    }

    @ViewBuilder private func integrationSource(_ id: String, title: String, artwork: String, detail: String,
                                                subtitle: String? = nil, compact: Bool = false) -> some View {
        if let item = IntegrationDirectoryItem.catalog.first(where: { $0.id == id }) {
            Button { integration = item } label: {
                KnowledgeSourceTile(title: title, symbol: item.symbol, artwork: artwork, detail: detail,
                                    subtitle: connected(item) ? nil : subtitle,
                                    status: connected(item) ? .ready("Connected") : .manage("Manage connection"), compact: compact)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("suzzme-source-\(id)")
        }
    }

    private func healthStatus(_ id: InformationSourceID) -> KnowledgeSourceTile.Status {
        guard let health = environment.informationHealth.first(where: { $0.source == id }) else {
            return .manage("View settings")
        }
        guard health.enabled else { return .setup("Summary off") }
        if id == .messages, environment.selectedMessageChats.isEmpty {
            return .setup("Choose chats for Daily Summary")
        }
        switch health.state {
        case .healthy:
            if health.lastSuccess == nil { return .manage("Waiting for first check") }
            if health.limited { return .attention("Checked with limits") }
            return .ready(health.considered == 0 ? "No new updates" : "Ready")
        case .permissionRequired, .permissionDenied: return .attention("Review access")
        case .authorizationExpired: return .attention("Review connection")
        case .stale: return .attention("Needs a refresh")
        case .temporarilyUnavailable: return .attention("Temporarily unavailable")
        case .unsupported: return .attention("Unavailable on this Mac")
        case .error: return .attention("Couldn’t save updates")
        case .disabled: return .manage("Updates paused")
        }
    }
}

private extension View {
    func sourcePanelSize() -> some View {
        frame(minWidth: 390, idealWidth: 480, maxWidth: 640,
              minHeight: 420, idealHeight: 650, maxHeight: 760)
    }
}

private struct SourcePanelButton<Destination: View, Label: View>: View {
    @ViewBuilder let destination: () -> Destination
    @ViewBuilder let label: () -> Label
    @State private var presented = false

    var body: some View {
        Button { presented = true } label: { label() }
            .sheet(isPresented: $presented, content: destination)
    }
}

private struct SourceSettingsPanel<Content: View>: View {
    @Environment(\.dismiss) private var dismiss
    @ViewBuilder let content: () -> Content

    var body: some View {
        NavigationStack {
            content()
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
                    }
                }
        }
        .sourcePanelSize()
    }
}

private struct GoogleSourcePanel<Settings: View>: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    let recipe: ProviderReadRecipe?
    let artwork: String
    @ViewBuilder let settings: () -> Settings
    @State private var showingSettings = false
    private var account: GmailAccountController { environment.gmailAccount }
    private var name: String { recipe?.name ?? "Gmail" }
    private var accessDescription: String {
        guard let recipe else {
            return "Allow read-only access to Gmail headers. You can choose your inbox and decide whether to include message bodies later."
        }
        switch recipe.id {
        case .googleDrive:
            return "Allow read-only access to file details like names and modification dates. Then choose a file for Suzzme to check."
        case .googleCalendar:
            return "Allow read-only access to your calendar events. Then choose which calendar Suzzme should check."
        default:
            return recipe.permissions
        }
    }

    var body: some View {
        if showingSettings || (recipe.map { account.hasGoogleAccess($0.id) } ?? account.isConnected) {
            SourceSettingsPanel { settings() }
                .onAppear { showingSettings = true }
        } else {
            VStack(spacing: SuzzmeTheme.Spacing.medium) {
                Image(artwork).resizable().scaledToFit()
                    .frame(width: 36, height: 36).accessibilityHidden(true)
                Text(name).font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
                Text(accessDescription)
                    .foregroundStyle(SuzzmeTheme.textSecondary)
                if !account.isConfigured {
                    Text("Google sign-in isn’t configured for this build.").foregroundStyle(SuzzmeTheme.warning)
                } else if let error = account.errorMessage {
                    Text(error).foregroundStyle(SuzzmeTheme.warning)
                }
                Button {
                    guard let window = NSApp.keyWindow ?? NSApp.mainWindow else { return }
                    if let recipe { account.connectGoogle(service: recipe.id, presenting: window) }
                    else { account.connect(presenting: window) }
                } label: {
                    Label(account.isConnecting ? "Waiting for Google…" : "Connect \(name)", systemImage: "arrow.up.right")
                        .frame(maxWidth: .infinity, minHeight: SuzzmeTheme.Layout.touchTarget)
                        .foregroundStyle(SuzzmeTheme.backgroundPrimary)
                        .background(SuzzmeTheme.textPrimary, in: Capsule())
                }
                .disabled(!account.isConfigured || account.isConnecting)
                Button { dismiss() } label: {
                    Label("Done", systemImage: "checkmark")
                        .frame(maxWidth: .infinity, minHeight: SuzzmeTheme.Layout.touchTarget)
                        .foregroundStyle(.black)
                        .background(SuzzmeTheme.success, in: Capsule())
                }
            }
            .buttonStyle(.plain)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .padding(SuzzmeTheme.Spacing.extraLarge)
            .frame(width: 420)
            .background(SuzzmeTheme.pageBackground)
            .overlay(alignment: .topLeading) {
                Button("Close", systemImage: "xmark") { dismiss() }
                    .labelStyle(.iconOnly).buttonStyle(.plain)
                    .keyboardShortcut(.cancelAction)
                    .padding(SuzzmeTheme.Spacing.medium)
            }
        }
    }
}

private struct SourceFolders: View {
    @Environment(AppEnvironment.self) private var environment
    private var library: LocalKnowledgeController { environment.localKnowledge }

    var body: some View {
        VStack(alignment: .leading, spacing: SuzzmeTheme.Spacing.small) {
            Text("Folders on this Mac")
                .font(.title2.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
            KnowledgeSourceFlow {
                folder("Desktop", symbol: "desktopcomputer", directory: .desktopDirectory)
                folder("Downloads", symbol: "arrow.down.to.line", directory: .downloadsDirectory)
                folder("Documents", symbol: "doc", directory: .documentDirectory)
                folder("Add Folder", symbol: "folder.badge.plus", directory: nil)
                NavigationLink { LocalKnowledgeView() } label: {
                    KnowledgeSourceTile(title: "Local Knowledge", symbol: "books.vertical", artwork: nil,
                                        detail: "Manage saved excerpts and vaults", status: .linked, compact: true)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("suzzme-source-localKnowledge")
            }
            Label("Import a folder to save excerpts on this Mac. Folders aren’t watched for changes.", systemImage: "lock")
                .font(.caption).foregroundStyle(SuzzmeTheme.textSecondary)
            if library.isWorking {
                HStack {
                    ProgressView().controlSize(.small)
                    Text(library.status ?? "Importing…")
                    Button("Cancel") { library.cancel() }
                }
            } else if let error = library.error {
                Text(error).foregroundStyle(SuzzmeTheme.warning)
            } else if let status = library.status {
                Text(status).foregroundStyle(SuzzmeTheme.textSecondary)
            }
        }
    }

    private func folder(_ title: String, symbol: String, directory: FileManager.SearchPathDirectory?) -> some View {
        Button {
            let panel = NSOpenPanel()
            panel.canChooseDirectories = true
            panel.canChooseFiles = false
            panel.allowsMultipleSelection = false
            panel.prompt = "Import Folder"
            panel.message = "Choose a folder to import into Local Knowledge on this Mac."
            if let directory {
                panel.directoryURL = FileManager.default.urls(for: directory, in: .userDomainMask).first
            }
            panel.begin { response in
                guard response == .OK, let url = panel.url else { return }
                library.importFolder(url)
            }
        } label: {
            KnowledgeSourceTile(title: title, symbol: symbol, artwork: nil, detail: "Choose a folder to import",
                                status: .setup("Choose folder"), compact: true)
        }
        .buttonStyle(.plain)
        .disabled(library.isWorking)
    }
}

private struct KnowledgeSourceTile: View {
    enum Status {
        case ready(String), attention(String), setup(String), manage(String), unavailable, linked

        var label: String {
            switch self {
            case let .ready(label), let .attention(label), let .setup(label), let .manage(label): label
            case .unavailable: "Unavailable"
            case .linked: "Manage"
            }
        }

        var symbol: String {
            switch self {
            case .ready: "checkmark"
            case .attention: "exclamationmark.circle"
            case .setup, .manage: "plus"
            case .unavailable: "minus"
            case .linked: "chevron.right"
            }
        }

        var color: Color {
            switch self {
            case .ready: SuzzmeTheme.success
            case .attention: SuzzmeTheme.warning
            case .setup, .manage, .unavailable, .linked: SuzzmeTheme.textSecondary
            }
        }

        var isReady: Bool {
            if case .ready = self { return true }
            return false
        }
    }

    @Environment(\.colorSchemeContrast) private var contrast
    @State private var hovering = false
    let title: String
    let symbol: String
    let artwork: String?
    let detail: String
    var subtitle: String?
    let status: Status
    var compact = false

    var body: some View {
        HStack(spacing: compact ? SuzzmeTheme.Spacing.xs : SuzzmeTheme.Spacing.small) {
            Group {
                if let artwork {
                    Image(artwork).resizable().scaledToFit()
                } else {
                    Image(systemName: symbol).font(.title3).foregroundStyle(SuzzmeTheme.textSecondary)
                }
            }
            .frame(width: compact ? 20 : 24, height: compact ? 20 : 24)
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(compact ? .callout.weight(.semibold) : .body.weight(.semibold))
                    .foregroundStyle(SuzzmeTheme.textPrimary)
                if let subtitle {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(SuzzmeTheme.textSecondary)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            if !compact { Spacer(minLength: 0) }
            Image(systemName: status.symbol)
                .font(.callout.weight(.medium))
                .foregroundStyle(status.color)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, compact ? SuzzmeTheme.Spacing.small : SuzzmeTheme.Spacing.medium)
        .padding(.vertical, compact ? SuzzmeTheme.Spacing.xxs : SuzzmeTheme.Spacing.xs)
        .frame(maxWidth: compact ? nil : .infinity, minHeight: compact ? 36 : 50, alignment: .leading)
        .background(status.isReady ? SuzzmeTheme.success.opacity(hovering ? 0.16 : 0.09)
                    : SuzzmeTheme.textPrimary.opacity(hovering ? 0.07 : 0.02),
                    in: Capsule())
        .overlay {
            Capsule()
                .strokeBorder(outline)
                .allowsHitTesting(false)
        }
        .frame(minHeight: SuzzmeTheme.Layout.touchTarget)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .help("\(title) · \(status.label)\n\(detail)")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(accessibilityStatus)
        .accessibilityHint(detail)
    }

    private var accessibilityStatus: String {
        guard let subtitle, subtitle != status.label else { return status.label }
        return "\(subtitle). \(status.label)"
    }

    private var outline: Color {
        if contrast == .increased { return SuzzmeTheme.textSecondary }
        if hovering { return status.isReady ? SuzzmeTheme.success : SuzzmeTheme.textPrimary.opacity(0.36) }
        return status.isReady ? SuzzmeTheme.success.opacity(0.43) : SuzzmeTheme.textPrimary.opacity(0.20)
    }
}

private struct KnowledgeSourceFlow: Layout {
    private let spacing = SuzzmeTheme.Spacing.xs

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? subviews.map { $0.sizeThatFits(.unspecified).width }.reduce(0, +)
            + spacing * CGFloat(max(0, subviews.count - 1))
        return CGSize(width: width, height: arrange(width: width, subviews: subviews).height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let arrangement = arrange(width: bounds.width, subviews: subviews)
        for (subview, cell) in zip(subviews, arrangement.cells) {
            subview.place(at: CGPoint(x: bounds.minX + cell.minX, y: bounds.minY + cell.minY),
                          anchor: .topLeading, proposal: ProposedViewSize(cell.size))
        }
    }

    private func arrange(width: CGFloat, subviews: Subviews) -> (cells: [CGRect], height: CGFloat) {
        var cells: [CGRect] = []
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        for subview in subviews {
            let idealWidth = subview.sizeThatFits(.unspecified).width
            let size = subview.sizeThatFits(ProposedViewSize(width: min(width, idealWidth), height: nil))
            if x > 0 && x + size.width > width {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            cells.append(CGRect(origin: CGPoint(x: x, y: y), size: size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
        return (cells, y + rowHeight)
    }
}

private struct AppleNotesSummarySettings: View {
    var body: some View {
        List {
            Section("Daily Summary") {
                InformationSourceControls(source: .notes)
            }
            Section("Access") {
                Text("Daily Summary uses titles and edit times from unlocked notes changed in the 12-hour summary window. Suzzme skips note bodies and attachments.")
                Button("Review Notes Automation Access") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") {
                        NSWorkspace.shared.open(url)
                    }
                }
            }
        }
        .suzzmeReadableList()
        .navigationTitle("Apple Notes")
    }
}

private struct AppleMailAccountPicker: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    @State private var accounts: [AppleMailSource.Account] = []
    @State private var selected = AppleMailSource.selectedAccounts
    @State private var readsMail = false
    @State private var loading = true
    @State private var loadError: String?
    @State private var saving = false

    var body: some View {
        VStack(spacing: SuzzmeTheme.Spacing.large) {
            Image("Knowledge-AppleMail").resizable().scaledToFit()
                .frame(width: 36, height: 36).accessibilityHidden(true)
            Text("Apple Mail").font(SuzzmeTheme.Typography.title)
                .accessibilityAddTraits(.isHeader)
            Text("Choose the accounts to include.").foregroundStyle(SuzzmeTheme.textSecondary)
            if loading {
                ProgressView("Finding Mail accounts…")
            } else if let loadError {
                Text(loadError).foregroundStyle(SuzzmeTheme.textSecondary)
                Button("Retry") { Task { await load() } }
                Button("Open Automation Settings") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") {
                        NSWorkspace.shared.open(url)
                    }
                }
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: SuzzmeTheme.Spacing.small) {
                        Text("\(accounts.count) available · \(selected.count) selected")
                            .font(.caption).foregroundStyle(SuzzmeTheme.textSecondary)
                        if accounts.isEmpty { Text("No enabled Mail accounts or local mailboxes found.") }
                        ForEach(accounts) { account in
                            Toggle(account.name, isOn: Binding(
                                get: { selected.contains(account.id) },
                                set: { enabled in
                                    if enabled { selected.insert(account.id) }
                                    else { selected.remove(account.id) }
                                }
                            ))
                            .toggleStyle(.checkbox)
                            .frame(minHeight: 24)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(minHeight: SuzzmeTheme.Layout.touchTarget)
                Toggle("Read emails from selected accounts", isOn: $readsMail)
                    .toggleStyle(.checkbox)
                    .disabled(selected.isEmpty)
                Text("Suzzme reads recent inbox messages from selected accounts and recent messages in local mailboxes when you select On My Mac. Apple Mail reads happen on this Mac.")
                    .font(.caption).foregroundStyle(SuzzmeTheme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let error = environment.informationError {
                    Text(error).font(.caption).foregroundStyle(SuzzmeTheme.warning)
                }
            }

            HStack(spacing: SuzzmeTheme.Spacing.small) {
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .frame(maxWidth: .infinity)
                Button(saving ? "Saving…" : "Done") {
                    let shouldRead = readsMail && !selected.isEmpty
                    saving = true
                    UserDefaults.standard.set(selected.sorted(), forKey: AppleMailSource.selectionKey)
                    Task {
                        await environment.setInformationEnabled(.mail, enabled: shouldRead)
                        saving = false
                        if environment.informationError == nil { dismiss() }
                    }
                }
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.capsule)
                .keyboardShortcut(.defaultAction)
                .frame(maxWidth: .infinity)
                .disabled(loading || loadError != nil)
            }
            .controlSize(.large)
            Button("Deselect all") { selected.removeAll() }
                .buttonStyle(.link)
                .disabled(selected.isEmpty || loading || loadError != nil)
        }
        .padding(SuzzmeTheme.Spacing.extraLarge)
        .frame(maxWidth: SuzzmeTheme.Layout.readingWidth)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .navigationTitle("Apple Mail")
        .background(SuzzmeTheme.pageBackground)
        .disabled(saving)
        .interactiveDismissDisabled(saving)
        .task {
            await environment.inspectInformation()
            readsMail = environment.informationHealth.contains { $0.source == .mail && $0.enabled }
                && !selected.isEmpty
            await load()
        }
    }

    private func load() async {
        loading = true
        defer { loading = false }
        do {
            accounts = try await AppleMailSource().accounts()
            selected.formIntersection(accounts.map(\.id))
            loadError = nil
        } catch InformationError.permissionDenied {
            loadError = "Allow Suzzme to access Mail in System Settings, then retry."
        } catch {
            loadError = "Mail accounts couldn’t be loaded. Open Apple Mail, then retry."
        }
    }
}

struct MessagesChatPicker: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var chats: [AppleMessagesSource.ChatChoice] = []
    @State private var selection = AppleMessagesSource.selectedChats ?? []
    @State private var bookmark = AppleMessagesSource.Connection.current?.bookmark
    @State private var search = ""
    @State private var loading = false
    @State private var loaded = false
    @State private var accessError: AppleMessagesSource.AccessError?
    @State private var saveError: String?
    @State private var retryAfterSettings = false
    @State private var confirmDisconnect = false

    private var busy: Bool { loading || environment.savingMessagesSelection }
    private var connected: Bool { !environment.selectedMessageChats.isEmpty }
    private var health: InformationHealth? { environment.informationHealth.first { $0.source == .messages } }

    var body: some View {
        VStack(alignment: .leading, spacing: SuzzmeTheme.Spacing.small) {
            Text(loaded ? "Choose chats & groups" : "Connect iMessage")
                .font(.title.weight(.semibold)).accessibilityAddTraits(.isHeader)
            if loading {
                ProgressView("Loading conversations…").frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if loaded {
                Text("Messages · \(selection.count) selected · \(chats.count) active in the last 90 days")
                    .font(.caption).foregroundStyle(SuzzmeTheme.textSecondary)
                HStack {
                    SourceChatSearch(search: $search)
                    Button("Refresh chats", systemImage: "arrow.clockwise") { Task { await load() } }
                        .labelStyle(.iconOnly).help("Refresh conversations")
                }
                SourceChatList(chats: chats.map {
                    .init(id: $0.id, name: $0.name, isGroup: $0.isGroup, count: $0.count, lastMessage: $0.lastMessage)
                }, query: search, selection: $selection)
                Text("Done includes these chats in Daily Summary. Suzzme checks up to 100 messages from the last 12 hours, including SMS.")
                    .font(.caption).foregroundStyle(SuzzmeTheme.textSecondary)
                if connected, let health {
                    Text(status(health)).font(.caption).foregroundStyle(SuzzmeTheme.textSecondary)
                }
            } else {
                setup
            }
            if let saveError {
                Text(saveError).foregroundStyle(SuzzmeTheme.warning).fixedSize(horizontal: false, vertical: true)
            }
            Divider()
            HStack {
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                if connected {
                    Button("Disconnect…", role: .destructive) { confirmDisconnect = true }
                }
                Spacer()
                if loaded {
                    Button(environment.savingMessagesSelection ? "Saving…" : "Done") {
                        if selection.isEmpty { confirmDisconnect = true }
                        else { save(selection) }
                    }
                    .buttonStyle(SourceChatDoneStyle())
                    .keyboardShortcut(.defaultAction)
                    .disabled(!connected && selection.isEmpty)
                }
            }
        }
        .disabled(busy)
        .padding(SuzzmeTheme.Spacing.large)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(SuzzmeTheme.pageBackground)
        .interactiveDismissDisabled(environment.savingMessagesSelection)
        .confirmationDialog("Disconnect iMessage and clear its local summary entries?", isPresented: $confirmDisconnect) {
            Button("Disconnect iMessage", role: .destructive) { save([]) }
        } message: {
            Text("Your conversations in Messages and manually imported excerpts won’t be deleted.")
        }
        .task { if bookmark != nil { await load() } }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active && retryAfterSettings {
                retryAfterSettings = false
                Task { await load() }
            }
        }
    }

    private func status(_ health: InformationHealth) -> String {
        guard health.enabled, health.state == .healthy, let date = health.lastSuccess else {
            return "Daily Summary · \(health.state.label)"
        }
        return "Last checked \(date.formatted(date: .abbreviated, time: .shortened)) · \(health.considered) messages checked"
    }

    private var setup: some View {
        VStack(spacing: SuzzmeTheme.Spacing.medium) {
            Spacer()
            Image("Knowledge-IMessage").resizable().scaledToFit().frame(width: 52, height: 52)
                .accessibilityHidden(true)
            Text("Choose the Messages folder on this Mac")
                .font(.title3.weight(.semibold))
            Text("Select ~/Library/Messages to list recent conversations. Then choose which iMessage and SMS chats to include in Daily Summary. Access is read-only.")
                .foregroundStyle(SuzzmeTheme.textSecondary)
            if let accessError {
                Text(explanation(accessError)).foregroundStyle(SuzzmeTheme.warning)
                if accessError == .permission {
                    Button("Open Full Disk Access Settings") {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
                            retryAfterSettings = NSWorkspace.shared.open(url)
                        }
                    }
                }
            }
            Button("Choose Messages Folder…", action: chooseFolder)
                .buttonStyle(.borderedProminent).controlSize(.large)
                .accessibilityIdentifier("suzzme-messages-choose-folder")
            if bookmark != nil { Button("Retry") { Task { await load() } } }
            Spacer()
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
    }

    private func explanation(_ error: AppleMessagesSource.AccessError) -> String {
        switch error {
        case .wrongFolder: "Select the Messages folder in your home Library."
        case .missingDatabase: "Open Messages and let your conversations sync on this Mac, then retry."
        case .expired: "Folder access has expired. Choose the Messages folder again."
        case .permission: "macOS blocked access. Allow Full Disk Access for Suzzme in System Settings, then reopen Suzzme and retry."
        case .database: "Suzzme couldn’t read the Messages database. Let Messages finish syncing and try again."
        }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = AppleMessagesSource.messagesDirectory
        panel.prompt = "Choose Messages"
        panel.message = "Choose the Messages folder to list conversations. Only chats you select will be included in Daily Summary."
        panel.begin { response in
            guard response == .OK, let folder = panel.url else { return }
            do {
                bookmark = try AppleMessagesSource.bookmark(for: folder)
                Task { await load() }
            } catch { accessError = error as? AppleMessagesSource.AccessError ?? .permission }
        }
    }

    private func load() async {
        guard let bookmark, !busy else { return }
        loading = true
        loaded = false
        accessError = nil
        saveError = nil
        defer { loading = false }
        do {
            chats = try await Task.detached(priority: .userInitiated) {
                try AppleMessagesSource.chatChoices(bookmark: bookmark)
            }.value
            loaded = true
        } catch { accessError = error as? AppleMessagesSource.AccessError ?? .database }
    }

    private func save(_ chats: Set<String>) {
        saveError = nil
        Task {
            do {
                try await environment.setMessageChats(chats, bookmark: bookmark)
                dismiss()
            } catch {
                saveError = "Daily Summary couldn’t finish updating. Check folder access and retry."
            }
        }
    }
}

private struct KnowledgeSourceAvailability: View {
    @Environment(\.dismiss) private var dismiss
    let title: String

    var body: some View {
        VStack(spacing: 12) {
            ContentUnavailableView(title, systemImage: "lock", description: Text("This source is unavailable in Suzzme."))
            Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
        }
        .padding(24)
        .frame(minWidth: 360, minHeight: 200)
    }
}
#endif

#if os(macOS)
struct WhatsAppSourceSheet: View {
    var body: some View {
        AppIntegrationSheet(item: .init(id: "whatsapp", name: "WhatsApp", section: .communication,
            symbol: "bubble.left.and.bubble.right", monogram: "WA", brand: "whatsapp",
            summary: "Summarize selected chats on this Mac.", integrationID: nil, availability: .connectable))
    }
}
#endif

private struct LocalSourceDetail: View {
    @Environment(AppEnvironment.self) private var environment
    let kind: SuzzmeContextSourceKind
    private var status: SuzzmePermissionState { environment.sourcePermissions[kind] ?? .notDetermined }

    var body: some View {
        List {
            Section {
                Text(kind.sourcePurpose).font(.headline)
                    .fixedSize(horizontal: false, vertical: true)
                Text(kind.sourceScope).font(.subheadline).foregroundStyle(SuzzmeTheme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Section {
                Label(status.accessDescription, systemImage: status.accessSymbol)
                if status == .notDetermined || status == .writeOnly {
                    Button(status == .writeOnly ? "Allow Full Access" : "Connect \(kind.title)") {
                        Task { await environment.requestSourcePermission(kind) }
                    }.buttonStyle(.bordered)
                } else if status == .denied || status == .restricted {
                    Button("Open Settings", action: openSettings).buttonStyle(.bordered)
                }
            } header: {
                Text("Access")
            } footer: {
                Text("Suzzme requests only this source. Other features remain available if you choose not to allow access.")
                        .lineLimit(nil).fixedSize(horizontal: false, vertical: true)
            }
            if let source = InformationSourceID(rawValue: kind.rawValue) {
                Section("Recent updates") {
                    InformationSourceControls(source: source, canEnable: status == .authorized)
                }
            }
            if let error = environment.sourcePermissionError {
                Section { Text(error).font(.footnote).foregroundStyle(SuzzmeTheme.textSecondary) }
            }
        }
        .suzzmeReadableList()
        .navigationTitle(kind.title)
        .task { await environment.refreshSourcePermissions(); await environment.inspectInformation() }
    }
    private func openSettings() {
        #if os(iOS)
        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
        #elseif os(macOS)
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy") { NSWorkspace.shared.open(url) }
        #endif
    }
}

private extension SuzzmeContextSourceKind {
    var sourcePurpose: String {
        switch self {
        case .calendar: "Your schedule and what is coming next"
        case .reminders: "Unfinished work and upcoming commitments"
        case .contacts: "The people you ask Suzzme about"
        }
    }
    var sourceScope: String {
        switch self {
        case .calendar: "Daily Summary includes events that started in its 12-hour window across calendars available on this Mac. Changing an event requires your confirmation."
        case .reminders: "Daily Summary checks all your lists for open reminders due in the last 12 hours and undated reminders added or updated in that window. Changes to reminders require your confirmation."
        case .contacts: "Suzzme looks up people when your question needs it. Contacts are not copied into Personal Memory."
        }
    }
}

private extension SuzzmePermissionState {
    var accessSymbol: String {
        switch self {
        case .authorized: "checkmark.circle"
        case .notDetermined: "circle"
        case .writeOnly, .denied, .restricted: "exclamationmark.circle"
        case .unavailable: "xmark.circle"
        }
    }

    var accessDescription: String {
        switch self {
        case .authorized: "Access allowed"
        case .notDetermined: "Not connected"
        case .writeOnly: "Full access needed"
        case .denied: "Access off"
        case .restricted: "Restricted by system settings"
        case .unavailable: "Unavailable on this device"
        }
    }
}

private extension InformationHealthState {
    var overviewSymbol: String {
        switch self {
        case .disabled: "pause.circle"
        case .healthy: "checkmark.circle"
        case .permissionRequired, .permissionDenied, .authorizationExpired, .stale: "exclamationmark.circle"
        case .temporarilyUnavailable, .unsupported, .error: "xmark.circle"
        }
    }
}

#if os(macOS)
/// The source catalog is a view over the existing permission and intake owners.
/// A connected account is only marked included when its separate summary opt-in is active.
private struct MacKnowledgeSourcesView: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var googleAccountID: String?
    @State private var composioWorkspace: ComposioWorkspace?
    @State private var openedAuthorizationAttempt: String?
    @State private var connectionCode = ""
    @State private var showsConnectionCode = false
    @State private var selectedIntegrationItem: IntegrationDirectoryItem?
    private let composioGmailResource = "https://mail.google.com/mail/u/0/"
    private let composioCalendarResource = "https://calendar.google.com/calendar/u/0/r"
    @State private var catalogSearch = ""
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var expandedSections: Set<IntegrationDirectorySection> = [.productivity]


    private var catalogColumns: [GridItem] {
        [GridItem(dynamicTypeSize.isAccessibilitySize ? .flexible() : .adaptive(minimum: 210),
                  spacing: SuzzmeTheme.Spacing.small)]
    }
    private var visibleCatalogItems: [IntegrationDirectoryItem] {
        let query = catalogSearch.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return IntegrationDirectoryItem.catalog }
        return IntegrationDirectoryItem.catalog.filter {
            $0.name.localizedCaseInsensitiveContains(query)
                || $0.section.title.localizedCaseInsensitiveContains(query)
        }
    }

    private var columns: [GridItem] {
        [GridItem(dynamicTypeSize.isAccessibilitySize ? .flexible() : .adaptive(minimum: 340),
                  spacing: SuzzmeTheme.Spacing.small)]
    }
    private var compactColumns: [GridItem] {
        [GridItem(dynamicTypeSize.isAccessibilitySize ? .flexible() : .adaptive(minimum: 165),
                  spacing: SuzzmeTheme.Spacing.xs)]
    }
    private func health(_ id: InformationSourceID) -> InformationHealth? {
        environment.informationHealth.first { $0.source == id }
    }
    private func included(_ id: InformationSourceID) -> Bool { health(id)?.enabled == true }
    private func localAccess(_ kind: SuzzmeContextSourceKind) -> Bool {
        environment.sourcePermissions[kind] == .authorized
    }
    private func googleSelection(_ service: IntegrationID) -> GoogleResourceSelection? {
        googleAccountID.flatMap { GoogleProviderScopeStore.selection(service, accountID: $0) }
    }
    private func googleIncluded(_ service: IntegrationID) -> Bool {
        included(.connectedApps) && googleSelection(service)?.enabled == true
    }
    private func connectedSummary(_ service: IntegrationID) -> Bool {
        included(.connectedApps) && environment.integrations.accounts.contains {
            $0.service == service && $0.state == .ready && !$0.summaryResourceURLs.isEmpty
        }
    }
    private func composioIncluded(_ service: String, resource: String) -> Bool {
        guard included(.connectedApps), let account = composioWorkspace?.accounts.first(where: { $0.service == service && $0.isActive }) else { return false }
        return composioWorkspace?.summaryResources(for: account.id).contains(resource) == true
    }
    private func composioStatus(_ service: String, resource: String) -> String {
        guard let workspace = composioWorkspace else { return "Checking Composio" }
        guard workspace.configured else { return "Configure Composio connector" }
        if workspace.services.isEmpty {
            return workspace.error == nil ? "Checking Composio" : "Connector unavailable"
        }
        guard workspace.services.contains(where: { $0.id == service }) else { return "Auth config required" }
        guard let account = workspace.accounts.first(where: { $0.service == service && $0.isActive }) else { return "Connect in browser" }
        return workspace.summaryResources(for: account.id).contains(resource) && included(.connectedApps)
            ? "Included in Daily Summary" : "Connected · updates off"
    }
    private func gmailStatus() -> String { composioStatus("gmail", resource: composioGmailResource) }
    private func googleStatus(_ service: IntegrationID) -> String {
        guard let accountID = googleAccountID else {
            return environment.gmailAccount.isConfigured ? "Connect Google account" : "Google OAuth setup required"
        }
        guard environment.gmailAccount.hasGoogleAccess(service) else { return "Google permission needed" }
        guard let selection = GoogleProviderScopeStore.selection(service, accountID: accountID) else {
            return "Choose and verify resources"
        }
        if selection.health != .healthy { return selection.health.label }
        return included(.connectedApps) ? "Included in Daily Summary" : "Selected · updates off"
    }
    private func integrationStatus(_ service: IntegrationID) -> String {
        let accounts = environment.integrations.accounts.filter { $0.service == service }
        guard !accounts.isEmpty else {
            if service == .slack { return "Composio setup · selected-message reads only" }
            return IntegrationDescriptor.catalog.first(where: { $0.id == service })?.supportsRead == true
                ? "Connect account" : "Catalog only · no working connector"
        }
        if accounts.count > 1 && !accounts.contains(where: { $0.isDefault }) { return "Choose account" }
        guard let account = accounts.first(where: \.isDefault) ?? accounts.first else { return "Connect account" }
        switch account.state {
        case .ready:
            if account.summaryResourceURLs.isEmpty { return "Connected · not in Daily Summary" }
            return included(.connectedApps) ? "Included in Daily Summary" : "Selected · updates off"
        case .unconfigured: return "Connect account"
        case .authorizing: return "Authorizing"
        case .connecting: return "Verifying connection"
        case .authExpired: return "Reconnect required"
        case .unavailable: return "Needs verification"
        case .disabled: return "Disconnected"
        }
    }

    var body: some View {
        SuzzmePage(contentWidth: SuzzmeTheme.Layout.workspaceWidth) {
            HStack(alignment: .firstTextBaseline, spacing: SuzzmeTheme.Spacing.small) {
                Text("Knowledge Sources")
                    .font(SuzzmeTheme.Typography.display)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: SuzzmeTheme.Spacing.small)
                Text("\(IntegrationDirectoryItem.catalog.count) apps")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(SuzzmeTheme.textSecondary)
                    .accessibilityIdentifier("suzzme-sources-app-count")
            }

            HStack(spacing: SuzzmeTheme.Spacing.small) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(SuzzmeTheme.textSecondary)
                    .accessibilityHidden(true)
                TextField("Search apps", text: $catalogSearch)
                    .textFieldStyle(.plain)
                    .accessibilityLabel("Search apps")
                    .accessibilityIdentifier("suzzme-sources-search")
                if !catalogSearch.isEmpty {
                    Button { catalogSearch = "" } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(SuzzmeTheme.textSecondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear search")
                }
            }
            .padding(.horizontal, SuzzmeTheme.Spacing.medium)
            .frame(minHeight: SuzzmeTheme.Layout.touchTarget)
            .suzzmeGlassControlSurface(cornerRadius: SuzzmeTheme.Radius.control,
                                       tint: SuzzmeTheme.intelligencePrimary.opacity(0.1))

            if let workspace = composioWorkspace, let pending = workspace.pending {
                HStack(spacing: SuzzmeTheme.Spacing.small) {
                    Text("Finish \(workspace.pendingService ?? "app") sign-in in your browser.")
                    Spacer(minLength: SuzzmeTheme.Spacing.xs)
                    if pending.supportsStatus == true {
                        Button("Check sign-in") { workspace.checkConnection() }
                    } else {
                        Button("Enter code") { showsConnectionCode = true }
                    }
                    Button("Cancel", role: .cancel) { workspace.disappear() }
                }
                .font(.subheadline)
                .padding(SuzzmeTheme.Spacing.small)
                .suzzmeGlassControlSurface(cornerRadius: SuzzmeTheme.Radius.control)
            }
            if let error = composioWorkspace?.error {
                Label(error, systemImage: "exclamationmark.circle")
                    .font(.footnote).foregroundStyle(SuzzmeTheme.warning)
            }

            if !catalogSearch.isEmpty {
                if visibleCatalogItems.isEmpty {
                    VStack(spacing: SuzzmeTheme.Spacing.small) {
                        Image(systemName: "magnifyingglass")
                            .font(.largeTitle)
                            .foregroundStyle(SuzzmeTheme.textSecondary)
                        Text("No apps found")
                            .font(.headline)
                            .foregroundStyle(SuzzmeTheme.textPrimary)
                        Text("No integrations matched \"\(catalogSearch)\"")
                            .font(.subheadline)
                            .foregroundStyle(SuzzmeTheme.textSecondary)
                    }
                    .frame(maxWidth: .infinity, minHeight: 160)
                } else {
                    VStack(alignment: .leading, spacing: SuzzmeTheme.Spacing.small) {
                        Text("Search Results (\(visibleCatalogItems.count))")
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(SuzzmeTheme.textPrimary)
                        LazyVGrid(columns: catalogColumns, alignment: .leading,
                                  spacing: SuzzmeTheme.Spacing.small) {
                            ForEach(visibleCatalogItems) { item in
                                catalogAppCard(item)
                            }
                        }
                    }
                }
            } else {
                let featured = IntegrationDirectoryItem.featuredCatalog
                sourceGroup("Email & calendar", detail: "Connect your inbox and schedule.",
                            items: featured.filter { $0.section == .productivity || $0.section == .scheduling })
                sourceGroup("Chats", detail: "Choose the conversations Suzzme can use.",
                            items: featured.filter { $0.section == .communication })
                Divider()

                VStack(alignment: .leading, spacing: SuzzmeTheme.Spacing.medium) {
                    Text("Other apps")
                        .font(.title3.weight(.semibold))
                        .accessibilityAddTraits(.isHeader)
                    ForEach(IntegrationDirectorySection.allCases) { section in
                        let items = IntegrationDirectoryItem.catalog.filter { $0.section == section }
                        if !items.isEmpty {
                            DisclosureGroup(isExpanded: Binding(
                                get: { expandedSections.contains(section) },
                                set: { expanded in
                                    withAnimation(reduceMotion ? nil : .easeOut(duration: SuzzmeTheme.Motion.quick)) {
                                        if expanded { expandedSections.insert(section) }
                                        else { expandedSections.remove(section) }
                                    }
                                }
                            )) {
                                LazyVGrid(columns: catalogColumns, spacing: SuzzmeTheme.Spacing.small) {
                                    ForEach(items) { catalogAppCard($0) }
                                }
                                .padding(.top, SuzzmeTheme.Spacing.small)
                            } label: {
                                Text(section.title)
                                    .font(.headline)
                                    .frame(minHeight: SuzzmeTheme.Layout.touchTarget)
                            }
                            Divider()
                        }
                    }
                    .accessibilityIdentifier("suzzme-sources-all-grid")
                }
            }
        }
        .navigationTitle("Knowledge Sources")
        .task { await environment.restoreGmailSignIn(); await refreshStatus() }
        .refreshable { await refreshStatus() }
        .onChange(of: composioWorkspace?.pending?.attempt) { _, _ in
            guard let pending = composioWorkspace?.pending, openedAuthorizationAttempt != pending.attempt else { return }
            openedAuthorizationAttempt = pending.attempt
            openURL(pending.url)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active, composioWorkspace?.pending?.supportsStatus == true {
                composioWorkspace?.checkConnection()
            } else if phase == .active, composioWorkspace?.pending != nil {
                showsConnectionCode = true
            }
        }
        .alert("Finish connecting \(composioWorkspace?.pendingService ?? "app")", isPresented: $showsConnectionCode) {
            TextField("Confirmation code", text: $connectionCode)
            Button("Verify") { composioWorkspace?.complete(code: connectionCode); connectionCode = "" }
            Button("Cancel", role: .cancel) { composioWorkspace?.disappear(); connectionCode = "" }
        } message: {
            Text("Enter the code shown in your browser after sign-in.")
        }
        .sheet(item: $selectedIntegrationItem, onDismiss: {
            if let workspace = composioWorkspace, workspace.configured { workspace.refresh() }
        }) { item in
            if Self.browserSignInIDs.contains(item.id) {
                ComposioSourceSheet(item: item)
                    .environment(environment)
            } else {
                AppIntegrationSheet(item: item)
                    .environment(environment)
            }
        }
    }

    private func refreshStatus() async {
        await environment.loadWhatsAppChats()
        await environment.localKnowledge.load()
        googleAccountID = await environment.gmailAccount.googleIdentity()
        await environment.integrations.load()
        let workspace = environment.makeComposioWorkspace()
        await workspace.load()
        composioWorkspace = workspace
        await environment.refreshSourcePermissions()
        await environment.inspectInformation()
    }

    private func serviceAvailable(_ id: String) -> Bool {
        composioWorkspace?.services.contains(where: { $0.id == id }) == true
    }

    private func composioServiceID(for item: IntegrationDirectoryItem) -> String? {
        switch item.id {
        case "linkedin", "slack", "gmail", "outlook": item.id
        default: nil
        }
    }

    private static let browserSignInIDs: Set<String> = ["slack", "notion", "github"]

    @ViewBuilder
    private func sourceGroup(_ title: String, detail: String, items: [IntegrationDirectoryItem]) -> some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: SuzzmeTheme.Spacing.small) {
                Text(title).font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
                Text(detail).font(.subheadline).foregroundStyle(SuzzmeTheme.textSecondary)
                LazyVGrid(columns: catalogColumns, spacing: SuzzmeTheme.Spacing.small) {
                    ForEach(items) { catalogAppCard($0) }
                }
            }
        }
    }

    private func catalogAppCard(_ item: IntegrationDirectoryItem) -> some View {
        let usesBrowserSignIn = Self.browserSignInIDs.contains(item.id)
        let browserAccounts = usesBrowserSignIn ? (composioWorkspace?.accounts.filter {
            $0.service == item.id && $0.isActive
        } ?? []) : []
        let connected: Bool
        if !browserAccounts.isEmpty {
            connected = true
        } else if item.id == "whatsapp" {
            connected = environment.whatsAppFolderConnected
        } else if item.id == "apple-mail" || item.id == "mail" {
            connected = health(.mail)?.enabled == true
        } else if item.id == "apple-notes" || item.id == "notes" {
            connected = health(.notes)?.enabled == true
        } else if item.id == "apple-messages" || item.id == "messages" || item.id == "imessage" {
            connected = health(.messages)?.enabled == true
        } else if item.id == "gmail" {
            connected = environment.gmailAccount.isConnected || composioWorkspace?.accounts.contains { $0.service == "gmail" && $0.isActive } == true
        } else if item.id == "github" {
            connected = environment.integrations.accounts.contains { $0.service == .github && $0.state == .ready }
        } else if item.id == "notion" {
            connected = environment.integrations.accounts.contains { $0.service == .notion && $0.state == .ready }
        } else if item.id == "linear" {
            connected = environment.integrations.accounts.contains { $0.service == .linear && $0.state == .ready }
        } else if let service = item.integrationID,
                  let recipe = ProviderReadRecipe.find(service), recipe.googleScope != nil {
            connected = environment.gmailAccount.hasGoogleAccess(service)
        } else if let service = item.integrationID {
            connected = environment.integrations.accounts.contains { $0.service == service && $0.state == .ready }
        } else if let service = composioServiceID(for: item) {
            connected = composioWorkspace?.accounts.contains { $0.service == service && $0.isActive } == true
        } else {
            connected = false
        }
        let selectedWhatsAppChats: Bool
        #if os(macOS)
        selectedWhatsAppChats = item.id == "whatsapp" && connected
            && !environment.selectedWhatsAppChats.isEmpty && included(.whatsapp)
        #else
        selectedWhatsAppChats = false
        #endif
        let selectedCalendar = item.integrationID == .googleCalendar && environment.googleCalendarSummaryState == .healthy
        let inSummary = selectedCalendar || selectedWhatsAppChats || (usesBrowserSignIn && included(.connectedApps) && (
            browserAccounts.contains { composioWorkspace?.summaryResources(for: $0.id).isEmpty == false }
                || (IntegrationID(rawValue: item.id).map { connectedSummary($0) } ?? false)
        ))
        let available = item.availability != .listedOnly
        let status = inSummary ? "included in Daily Summary" : connected ? "connected" : available ? "ready to connect" : "unavailable"

        return Button {
            selectedIntegrationItem = item
        } label: {
            HStack(spacing: SuzzmeTheme.Spacing.small) {
                catalogAppIcon(item)
                Text(item.name)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(SuzzmeTheme.textPrimary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if available {
                    catalogConnectLabel(connected: connected, inSummary: inSummary)
                } else {
                    Text("Unavailable").font(.caption).foregroundStyle(SuzzmeTheme.textSecondary)
                }
            }
            .padding(.horizontal, SuzzmeTheme.Spacing.small)
            .padding(.vertical, SuzzmeTheme.Spacing.xs)
            .frame(maxWidth: .infinity, minHeight: 58, alignment: .leading)
            .background(SuzzmeTheme.pageBackground, in: Capsule())
            .overlay {
                Capsule()
                    .strokeBorder(SuzzmeTheme.separator, lineWidth: SuzzmeTheme.hairline)
            }
        }
        .buttonStyle(SuzzmeWorkspaceButtonStyle())
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(item.name), \(status)")
    }

    private func catalogConnectLabel(connected: Bool, inSummary: Bool) -> some View {
        HStack(spacing: SuzzmeTheme.Spacing.xxs) {
            Image(systemName: connected ? "checkmark" : "plus")
                .font(.caption.weight(.bold))
                .accessibilityHidden(true)
            if inSummary {
                Text("In Summary").font(.caption.weight(.semibold))
            } else if !connected {
                Text("Connect").font(.caption.weight(.semibold))
            }
        }
        .foregroundStyle(connected ? SuzzmeTheme.success : SuzzmeTheme.textPrimary)
        .padding(.horizontal, SuzzmeTheme.Spacing.small)
        .frame(minHeight: 32)
        .background(SuzzmeTheme.controlFill, in: Capsule())
        .contentShape(Capsule())
    }

    private func catalogAppIcon(_ item: IntegrationDirectoryItem) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: SuzzmeTheme.Radius.control)
                .fill(IntegrationBrandMark.assets[item.name] == nil ? catalogAccent(for: item.section) : .white)
            if IntegrationBrandMark.assets[item.name] != nil {
                IntegrationBrandMark(name: item.name, symbol: item.symbol)
            } else {
                Text(item.monogram)
                    .font(.system(size: item.monogram.count > 2 ? 9 : 12, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }
        }
        .frame(width: 34, height: 34)
        .accessibilityHidden(true)
    }

    private func catalogAccent(for section: IntegrationDirectorySection) -> Color {
        switch section {
        case .development: Color(red: 0.28, green: 0.34, blue: 0.46)
        case .productivity: Color(red: 0.20, green: 0.48, blue: 0.75)
        case .projects: Color(red: 0.48, green: 0.35, blue: 0.82)
        case .communication: Color(red: 0.18, green: 0.55, blue: 0.72)
        case .business: Color(red: 0.86, green: 0.40, blue: 0.24)
        case .marketing: Color(red: 0.82, green: 0.29, blue: 0.40)
        case .analytics: Color(red: 0.25, green: 0.47, blue: 0.74)
        case .finance: Color(red: 0.20, green: 0.58, blue: 0.42)
        case .scheduling: Color(red: 0.29, green: 0.43, blue: 0.76)
        case .design: Color(red: 0.62, green: 0.32, blue: 0.73)
        }
    }

    private func browserSource(_ title: String, symbol: String, service: String, detail: String, resource: String) -> some View {
        Button {
            guard let workspace = composioWorkspace,
                  let provider = workspace.services.first(where: { $0.id == service }),
                  !workspace.isWorking, workspace.pending == nil else { return }
            workspace.connect(provider)
        } label: {
            tile(title, symbol: symbol, detail: detail,
                 included: !resource.isEmpty && composioIncluded(service, resource: resource),
                 status: composioStatus(service, resource: resource), available: true)
        }
        .buttonStyle(.plain)
        .disabled(composioWorkspace?.isWorking == true || composioWorkspace?.pending != nil)
        .accessibilityHint("Opens \(title) sign-in in your browser")
    }

    @ViewBuilder private var summaryActions: some View {
        Button("Prepare Now") { Task { await environment.scheduledBriefing.runNow() } }
            .buttonStyle(.borderedProminent).suzzmeProminentContrast()
            .disabled(!environment.scheduledBriefing.canRunNow || environment.isPreparingBriefing)
        NavigationLink("Background Tasks") { BackgroundTasksView() }
            .buttonStyle(.bordered)
        NavigationLink("Summary Settings") { ProactiveIntelligenceSettingsView() }
            .buttonStyle(.bordered)
    }

    private func sourceGroup<Content: View>(_ title: String, note: String, compact: Bool = false, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: SuzzmeTheme.Spacing.medium) {
            HStack {
                Text(title)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(SuzzmeTheme.textPrimary)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                if title == "Email & calendar" {
                    Label("Recommended", systemImage: "sparkle")
                        .font(.caption).foregroundStyle(SuzzmeTheme.textSecondary)
                }
            }
            LazyVGrid(columns: compact ? compactColumns : columns, alignment: .leading,
                      spacing: compact ? SuzzmeTheme.Spacing.xs : SuzzmeTheme.Spacing.small) { content() }
            Label(note, systemImage: "lock")
                .font(.caption).foregroundStyle(SuzzmeTheme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.top, SuzzmeTheme.Spacing.xs)
    }

    private func sourceLink<Destination: View>(_ title: String, symbol: String, detail: String,
        included: Bool, status: String, @ViewBuilder destination: () -> Destination) -> some View {
        NavigationLink { destination() } label: {
            tile(title, symbol: symbol, detail: detail, included: included, status: status, available: true)
        }
        .buttonStyle(.plain)
        .accessibilityHint("Opens \(title) source controls")
    }

    private func unavailable(_ title: String, symbol: String, detail: String) -> some View {
        tile(title, symbol: symbol, detail: detail, included: false, status: "Unavailable", available: false)
            .accessibilityLabel("\(title), unavailable. \(detail)")
    }

    private func googleSource(_ title: String, service: IntegrationID, symbol: String, detail: String) -> some View {
        sourceLink(title, symbol: symbol, detail: detail, included: googleIncluded(service),
                   status: googleStatus(service)) {
            if let recipe = ProviderReadRecipe.find(service) { GoogleProviderConnectionView(recipe: recipe) }
        }
    }

    private func tile(_ title: String, symbol: String, detail: String, included: Bool, status: String, available: Bool) -> some View {
        HStack(spacing: SuzzmeTheme.Spacing.small) {
                Group {
                    if title == "GitHub" || title == "Notion" {
                        ZStack {
                            RoundedRectangle(cornerRadius: SuzzmeTheme.Spacing.xxs).fill(.white)
                            Image(title == "GitHub" ? "Integration-github" : "Integration-notion")
                                .renderingMode(.template).resizable().scaledToFit().foregroundStyle(.black)
                                .padding(SuzzmeTheme.Spacing.xxs)
                        }
                    } else if IntegrationBrandMark.assets[title] != nil {
                        IntegrationBrandMark(name: title, symbol: symbol)
                    } else {
                        Image(systemName: symbol).font(.title3).foregroundStyle(SuzzmeTheme.textSecondary)
                    }
                }
                .frame(width: SuzzmeTheme.Spacing.large, height: SuzzmeTheme.Spacing.large)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: SuzzmeTheme.Spacing.xxs) {
                Text(title)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(SuzzmeTheme.textPrimary)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                if title == "WhatsApp" || title == "Shared messages" || !available {
                    Text(available ? status : "Unavailable")
                        .font(.caption).foregroundStyle(SuzzmeTheme.textSecondary)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                }
            }
            Spacer(minLength: SuzzmeTheme.Spacing.xxs)
            Image(systemName: included ? "checkmark" : available ? "plus" : "minus")
                .font(.body.weight(.medium))
                .foregroundStyle(included ? SuzzmeTheme.success : SuzzmeTheme.textSecondary)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, SuzzmeTheme.Spacing.medium)
        .padding(.vertical, SuzzmeTheme.Spacing.small)
        .frame(maxWidth: .infinity, minHeight: SuzzmeTheme.Layout.touchTarget + SuzzmeTheme.Spacing.small, alignment: .leading)
        .background(included ? SuzzmeTheme.success.opacity(0.08) : SuzzmeTheme.pageBackground,
                    in: RoundedRectangle(cornerRadius: SuzzmeTheme.Radius.hero))
        .overlay {
            RoundedRectangle(cornerRadius: SuzzmeTheme.Radius.hero)
                .strokeBorder(included ? SuzzmeTheme.success.opacity(0.5) : SuzzmeTheme.separator,
                              lineWidth: SuzzmeTheme.hairline)
        }
        .contentShape(RoundedRectangle(cornerRadius: SuzzmeTheme.Radius.hero))
        .help("\(title): \(status). \(detail)")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title), \(status). \(detail)")
    }

}

private struct ComposioSourceSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var showsDirectSetup = false
    let item: IntegrationDirectoryItem

    var body: some View {
        NavigationStack {
            ComposioIntegrationsView(initialServiceID: item.id)
                .toolbar {
                    if item.id == "github" || item.id == "notion" {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Direct Setup…") { showsDirectSetup = true }
                        }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { dismiss() }
                    }
                }
        }
        .frame(minWidth: 460, idealWidth: 540, minHeight: 520, idealHeight: 620)
        .sheet(isPresented: $showsDirectSetup) { AppIntegrationSheet(item: item) }
    }
}

#Preview("Knowledge Sources · Mac") {
    NavigationStack { SourcesView() }
        .environment(AppEnvironment.preview)
        .frame(minWidth: SuzzmeTheme.Layout.windowMinWidth, minHeight: SuzzmeTheme.Layout.windowMinHeight)
}
#endif
