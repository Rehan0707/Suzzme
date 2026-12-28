import SwiftUI
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

struct GoogleProviderConnectionView: View {
    @Environment(AppEnvironment.self) private var environment
    let recipe: ProviderReadRecipe
    @State private var resources: [String: String] = [:]
    @State private var preview: String?
    @State private var error: String?
    @State private var task: Task<Void, Never>?
    @State private var requestID: UUID?
    @State private var verified = false
    @State private var selection: GoogleResourceSelection?
    private var account: GmailAccountController { environment.gmailAccount }
    private var selectedService: Bool { GoogleSelectionPolicy.services.contains(recipe.id) }
    private var fields: [ProviderReadRecipe.Scope] { selectedService ? GoogleSelectionPolicy.fields(recipe.id) : recipe.scopes }
    private var valid: Bool { selectedService ? GoogleSelectionPolicy.validates(resources, service: recipe.id) : recipe.validates(resources) }
    private var isCalendar: Bool { recipe.id == .googleCalendar }
    private var savedCalendar: Bool {
        isCalendar && selection?.resources == resources && selection?.enabled == true && environment.googleCalendarSummaryState != .disabled
    }
    private var readVerified: Bool {
        verified || (savedCalendar && environment.googleCalendarSummaryState == .healthy)
    }
    var body: some View {
        List {
            Section("Google account") {
                Text(recipe.permissions).fixedSize(horizontal: false, vertical: true)
                if !account.isConfigured { Text("Setup required: registered platform Google OAuth client IDs and the enabled provider API. No account has been connected by this build.") }
                if let email = account.emailAddress { Text(email) }
                Label(account.hasGoogleAccess(recipe.id) ? readVerified ? "Read verified" : "Permission granted · verify selected source" : "Authorization required", systemImage: readVerified ? "checkmark.circle" : "checkmark.shield")
                Button(account.hasGoogleAccess(recipe.id) ? "Review or renew access" : "Connect with Google", action: connect)
                    .disabled(!account.isConfigured || account.isConnecting || task != nil)
                if account.isConnecting { ProgressView("Waiting for Google") }
            }
            Section(isCalendar ? "Selected calendar" : "Selected source") {
                if isCalendar {
                    Picker("Calendar", selection: Binding(get: { resources["calendar"] == "primary" }, set: {
                        updateResource("calendar", value: $0 ? "primary" : "")
                    })) {
                        Text("Primary calendar").tag(true)
                        Text("Other calendar").tag(false)
                    }
                }
                if !isCalendar || resources["calendar"] != "primary" {
                    ForEach(fields, id: \.key) { field in
                        TextField(isCalendar ? "Calendar ID" : field.label, text: Binding(
                            get: { resources[field.key] ?? "" }, set: { updateResource(field.key, value: $0) }))
                            .autocorrectionDisabled()
                    }
                }
                Button(isCalendar ? "Preview events" : "Verify and read selected source", action: read)
                    .disabled(!account.hasGoogleAccess(recipe.id) || !valid || task != nil)
                if task != nil { ProgressView("Reading selected source"); Button("Stop", action: stop) }
                Text(isCalendar
                     ? "Suzzme reads up to 30 events across the past 12 hours, today and tomorrow. Daily Summary covers the past 12 hours."
                     : "Document text and tracker values stay in this request. Only minimal metadata enters Daily Summary after separate consent.")
                    .font(.footnote).foregroundStyle(SuzzmeTheme.textSecondary)
            }
            if isCalendar {
                Section("Daily Summary") {
                    if let selection, selection.enabled, environment.googleCalendarSummaryState != .disabled {
                        LabeledContent("Included", value: selection.resources["calendar"] == "primary" ? "Primary calendar" : "Other calendar")
                        LabeledContent("Status", value: environment.googleCalendarSummaryState.label)
                        if let date = selection.lastSuccess {
                            LabeledContent("Last checked", value: date.formatted(date: .abbreviated, time: .shortened))
                        }
                        if environment.googleCalendarSummaryState == .healthy, let count = selection.recordCount {
                            LabeledContent("Events found", value: String(count))
                        }
                    } else {
                        Text("Google Calendar is off for Daily Summary.")
                    }
                    if savedCalendar {
                        #if os(macOS)
                        Button("Refresh Daily Summary") {
                            task = Task {
                                await environment.prepareProactiveBriefing(refresh: true, refreshSources: [.connectedApps])
                                reload()
                                task = nil
                            }
                        }.disabled(task != nil || environment.isPreparingBriefing)
                        #endif
                    } else {
                        Button("Include in Daily Summary") { save(enabled: true) }.disabled(!verified || task != nil)
                        if !verified {
                            Text("Preview events to verify this calendar first.")
                                .font(.footnote).foregroundStyle(SuzzmeTheme.textSecondary)
                        }
                    }
                    if selection != nil {
                        Button("Remove calendar from Daily Summary", role: .destructive) { remove() }.disabled(task != nil)
                    }
                }
            } else if selectedService {
                Section("Daily Summary") {
                    Text(selection?.enabled == true ? "Selected-source intake on" : "Intake off")
                    if let selection {
                        Text(selection.health.label)
                        if let date = selection.lastSuccess { Text("Last checked: \(date.formatted())").font(.footnote) }
                    }
                    Button("Include verified selection") { save(enabled: true) }.disabled(!verified || task != nil)
                    Button("Remove selection", role: .destructive) { remove() }.disabled(selection == nil)
                }
            }
            if let preview { Section("Authorized preview") { Text(preview).textSelection(.enabled); Button("Clear preview") { self.preview = nil } } }
            if let error = error ?? account.errorMessage { Section { Text(error).foregroundStyle(SuzzmeTheme.warning) } }
            Section("Account control") {
                Text("One active Google account is shared by Google services. To switch accounts, disconnect here first. Disconnect retires all Google intake before requesting provider revocation.")
                Button("Disconnect Google account", role: .destructive) { stop(); task = Task { await environment.disconnectGmail(); selection = nil; preview = nil; verified = false; task = nil } }
                    .disabled(account.googleAccountIdentifier == nil || task != nil)
                Link("Review Google permissions", destination: URL(string: "https://myaccount.google.com/connections")!)
                if let url = URL(string: recipe.documentation) { Link("Official API documentation", destination: url) }
            }
        }
        .suzzmeReadableList().navigationTitle(recipe.name)
        .task { await account.restorePreviousSignIn(); reload() }
        .onDisappear { stop(); preview = nil }
        .onChange(of: account.isConnecting) { _, _ in stop(); verified = false; preview = nil; reload() }
        .onChange(of: account.googleAccountIdentifier) { _, _ in stop(); verified = false; preview = nil; reload() }
    }
    private func updateResource(_ key: String, value: String) {
        stop()
        resources[key] = value.trimmingCharacters(in: .whitespacesAndNewlines)
        verified = false
        preview = nil
        error = nil
    }
    private func reload() {
        guard let id = account.googleAccountIdentifier else { resources = [:]; selection = nil; return }
        selection = GoogleProviderScopeStore.selection(recipe.id, accountID: id)
        resources = selection?.resources ?? GoogleProviderScopeStore.load(recipe.id, accountID: id)
        if resources.isEmpty {
            if recipe.id == .googleCalendar { resources = ["calendar": "primary"] }
            if recipe.id == .googleTasks { resources = ["list": "@default"] }
        }
    }
    private func connect() {
        stop(); preview = nil; verified = false
        #if os(iOS)
        guard let view = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).flatMap(\.windows).first(where: \.isKeyWindow)?.rootViewController else { error = "Open an active Suzzme window."; return }
        account.connectGoogle(service: recipe.id, presenting: view)
        #elseif os(macOS)
        guard let window = NSApp.keyWindow
            ?? NSApp.mainWindow
            ?? NSApp.windows.first(where: { $0.isVisible && $0.canBecomeKey })
            ?? NSApp.windows.first(where: \.isVisible) else {
            error = "Open an active Suzzme window."
            return
        }
        account.connectGoogle(service: recipe.id, presenting: window)
        #endif
    }
    private func read() {
        stop(); preview = nil; error = nil; verified = false
        let owner = UUID(), scope = resources; requestID = owner
        task = Task {
            defer { if requestID == owner { task = nil } }
            do {
                let value = try await environment.integrations.gateway.readGoogleContext(service: recipe.id, scope: scope, requestID: owner)
                try Task.checkCancellation()
                guard requestID == owner, resources == scope, await environment.integrations.gateway.validate(value, requestID: owner) else { return }
                preview = value.content; verified = true
                if !selectedService, let id = account.googleAccountIdentifier { try GoogleProviderScopeStore.save(scope, service: recipe.id, accountID: id) }
            } catch is CancellationError { }
            catch { if requestID == owner { self.error = (error as? IntegrationFailure)?.errorDescription ?? "The selected source could not be verified. Review access and try again." } }
            await environment.integrations.gateway.cancel(requestID: owner)
        }
    }
    private func save(enabled: Bool) {
        guard let id = account.googleAccountIdentifier, verified else { return }
        let retiredPrefix = selection.map { GoogleSelectionPolicy.namespace(accountID: id, service: recipe.id, generation: $0.generation) }
        do { try GoogleProviderScopeStore.select(resources, enabled: enabled, service: recipe.id, accountID: id); reload() }
        catch { self.error = "Selection could not be saved."; return }
        task = Task { await environment.googleSelectionsChanged(enableIntake: true, retiredPrefix: retiredPrefix); reload(); task = nil }
    }
    private func remove() {
        guard let id = account.googleAccountIdentifier else { return }; stop()
        let retiredPrefix = selection.map { GoogleSelectionPolicy.namespace(accountID: id, service: recipe.id, generation: $0.generation) }
        GoogleProviderScopeStore.clearSelection(recipe.id, accountID: id); selection = nil; verified = false; preview = nil
        task = Task { await environment.googleSelectionsChanged(enableIntake: false, retiredPrefix: retiredPrefix); task = nil }
    }
    private func stop() {
        task?.cancel(); task = nil
        if let id = requestID { Task { await environment.integrations.gateway.cancel(requestID: id) } }; requestID = nil
    }
}

struct GoogleAccountSourcesView: View {
    @Environment(AppEnvironment.self) private var environment
    var body: some View {
        List {
            Section("Google account") {
                if let email = environment.gmailAccount.emailAddress {
                    LabeledContent("Connected account", value: email)
                } else {
                    Text("Choose a service below to connect your Google account.")
                }
                Text("Connect the Google services you use, then choose what your Daily Summary includes. Google requests permission for each service as you connect it.")
                    .foregroundStyle(SuzzmeTheme.textSecondary)
            }
            Section("Email") {
                NavigationLink("Gmail") {
                    ComposioIntegrationsView(initialServiceID: "gmail")
                }
            }
            Section("Google services") {
                ForEach(ProviderReadRecipe.googleCatalog, id: \.id) { recipe in
                    NavigationLink {
                        GoogleProviderConnectionView(recipe: recipe)
                    } label: {
                        LabeledContent(recipe.name, value: recipe.id == .googleCalendar && environment.googleCalendarSummaryState == .healthy
                            ? "Daily Summary on" : environment.gmailAccount.hasGoogleAccess(recipe.id) ? "Access granted" : "Connect")
                    }
                }
            }
        }
        .suzzmeReadableList()
        .navigationTitle("Google account")
        .task { await environment.gmailAccount.restorePreviousSignIn() }
    }
}
