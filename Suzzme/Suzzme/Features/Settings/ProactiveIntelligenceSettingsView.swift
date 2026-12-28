import SwiftUI

struct ProactiveIntelligenceSettingsView: View {
    @Environment(AppEnvironment.self) private var environment
    @State private var dailyBriefingEnabled = true
    @State private var timeCriticalEnabled = false
    @State private var preparedAssistanceEnabled = true
    @State private var selectedTime = Date.now
    @State private var timeZoneIdentifier = TimeZone.current.identifier
    @State private var loaded = false
    @State private var confirmsClear = false
    @State private var confirmsReset = false
    @State private var pendingSave: Task<Void, Never>?

    var body: some View {
        Form {
            Section("Daily Summary") {
                Toggle("Daily Summary", isOn: $dailyBriefingEnabled)
                DatePicker("Preferred Time", selection: $selectedTime, displayedComponents: .hourAndMinute)
                    .disabled(!dailyBriefingEnabled)
                Text("Choose when you’d like to be reminded. Open Daily Summary to check for fresh context. Notifications can be delayed or silenced by Apple.")
                    .font(.caption)
                    .foregroundStyle(SuzzmeTheme.textSecondary)
                if dailyBriefingEnabled && !environment.summaryNotificationsAuthorized {
                    Text("Notifications are off or unavailable. You can still open Daily Summary anytime.")
                        .font(.caption).foregroundStyle(SuzzmeTheme.textSecondary)
                    Button("Enable Summary Notifications") { Task { await environment.requestSummaryNotificationAuthorization() } }
                }
            }

            #if os(macOS)
            ScheduledBriefingSettingsSection()
            if let uid = CompanionAccountDeliveryStore.currentUID {
                CloudAgendaSettingsSection(uid: uid, scheduleReady: environment.companionDeliveryPreferences != nil)
                    .id(uid)
            }
            Section("Share with iPhone") {
                if let email = environment.companionAccountEmail {
                    LabeledContent("Account", value: email)
                        .textSelection(.enabled)
                    if environment.companionDeliveryPreferences != nil {
                        Label("Schedule synced", systemImage: "checkmark.circle")
                    }
                    if let error = environment.companionDeliveryError {
                        Text(error).foregroundStyle(SuzzmeTheme.destructive)
                    }
                    Button("Refresh shared schedule") {
                        Task { await environment.refreshCompanionSchedule(); load() }
                    }
                    Toggle("Share prepared Daily Summary with iPhone", isOn: Binding(
                        get: { environment.sharesSummaryWithIPhone },
                        set: { enabled in Task { await environment.setCompanionSharing(enabled) } }
                    ))
                    .disabled(!dailyBriefingEnabled && !timeCriticalEnabled)
                    if !dailyBriefingEnabled && !timeCriticalEnabled {
                        Text("Turn on Daily Summary or Time-Sensitive Help before sharing updates with iPhone.")
                            .font(.caption).foregroundStyle(SuzzmeTheme.textSecondary)
                    }
                    Text("Shares prepared summaries from every source you enable, including WhatsApp, Mail, Messages, and Notes, plus short day items and source check times. Raw emails, messages, files, credentials, and Mac permissions stay on this Mac.")
                        .font(.caption).foregroundStyle(SuzzmeTheme.textSecondary)
                    Text("Your reminder time and time zone sync while Suzzme is running on this Mac.")
                        .font(.caption).foregroundStyle(SuzzmeTheme.textSecondary)
                    if environment.sharesSummaryWithIPhone {
                        Toggle("Share Calendar reviews with iPhone", isOn: Binding(
                            get: { environment.sharesPreparedReviewsWithIPhone },
                            set: { enabled in Task { await environment.setCompanionPreparedReviews(enabled) } }
                        ))
                        Text("Adds event titles and times from prepared meeting briefs and overlaps to iPhone Today. With Time-Sensitive Help and iPhone alerts enabled, Suzzme can notify you when a review is ready.")
                            .font(.caption).foregroundStyle(SuzzmeTheme.textSecondary)
                        Toggle("Share WhatsApp attachment previews", isOn: Binding(
                            get: { environment.sharesAttachmentPreviewsWithIPhone },
                            set: { enabled in Task { await environment.setCompanionAttachmentPreviews(enabled) } }
                        ))
                        Text("Optional: sends small image thumbnails or PDF first-page previews from selected chats to your Suzzme account and iPhone. Original files stay on this Mac. Turning this off stops future preview sharing; copies already received may remain in iPhone history.")
                            .font(.caption).foregroundStyle(SuzzmeTheme.textSecondary)
                        if let publishedAt = environment.lastCompanionPublishAt {
                            LabeledContent("Shared this session") {
                                Text(publishedAt, format: .dateTime.hour().minute())
                            }
                        }
                        if let receivedAt = environment.lastCompanionReceiptAt {
                            LabeledContent("Last received by iPhone") {
                                Text(receivedAt, format: .dateTime.month().day().hour().minute())
                            }
                        }
                        if environment.companionUploadPending {
                            Text("A newer summary is waiting to upload. Suzzme will retry automatically.")
                                .font(.caption).foregroundStyle(SuzzmeTheme.textSecondary)
                        } else if environment.companionAwaitingIPhone {
                            Text("Shared and waiting for iPhone to receive it.")
                                .font(.caption).foregroundStyle(SuzzmeTheme.textSecondary)
                        }
                        Button("Prepare and share now") {
                            Task { await environment.prepareProactiveBriefing(showActivity: true) }
                        }
                        .disabled(environment.isPreparingBriefing)
                    }
                    if let snapshot = environment.proactiveSnapshot,
                       let shared = CompanionSummary(snapshot: snapshot) {
                        DisclosureGroup("Preview what iPhone receives") {
                            Text(shared.narration).font(.subheadline)
                            ForEach(shared.items) { item in
                                LabeledContent(item.title, value: item.source)
                            }
                            Text("Sources: \(shared.sources.joined(separator: ", "))")
                                .font(.caption).foregroundStyle(SuzzmeTheme.textSecondary)
                        }
                    }
                } else {
                    Text("Sign in to the same Suzzme account on Mac and iPhone to sync your schedule and share a prepared Daily Summary.")
                        .font(.subheadline).foregroundStyle(SuzzmeTheme.textSecondary)
                    NavigationLink("Open Account") { ProfileSettingsView() }
                }
                if let error = environment.companionError {
                    Label(error, systemImage: "exclamationmark.circle")
                        .font(.caption).foregroundStyle(SuzzmeTheme.textSecondary)
                }
            }
            MacLaunchAtLoginSettingsSection()
            #endif

            Section("Optional assistance") {
                Toggle("Time-sensitive help", isOn: $timeCriticalEnabled)
                Text("Allows rare, privacy-preserving alerts when waiting would make useful information less useful.")
                    .font(.caption)
                    .foregroundStyle(SuzzmeTheme.textSecondary)
                #if os(macOS)
                if timeCriticalEnabled {
                    Text("This Mac can send up to two alerts a day, between 8 AM and 10 PM in your summary time zone.")
                        .font(.caption)
                        .foregroundStyle(SuzzmeTheme.textSecondary)
                }
                #endif

                Toggle("Prepare suggestions", isOn: $preparedAssistanceEnabled)
                Text("Suzzme may prepare a suggestion for you to review. It never authorizes or performs an action.")
                    .font(.caption)
                    .foregroundStyle(SuzzmeTheme.textSecondary)
            }

            Section("History") {
                Button("Clear Daily Summary and suggestion history", role: .destructive) {
                    confirmsClear = true
                }
                Text("This clears Daily Summary, suggestions, and delivery history. Personal Memory, Calendar, Reminders, and source information stay unchanged.")
                    .font(.caption)
                    .foregroundStyle(SuzzmeTheme.textSecondary)
            }

            if let error = environment.proactiveError {
                Section {
                    Label(error, systemImage: "exclamationmark.circle")
                        .foregroundStyle(SuzzmeTheme.textSecondary)
                    Button("Reset Proactive Data and Preferences…", role: .destructive) { confirmsReset = true }
                }
            }
        }
        .suzzmeSettingsForm()
        .navigationTitle("Daily Summary")
        .confirmationDialog("Reset proactive data and preferences?", isPresented: $confirmsReset, titleVisibility: .visible) {
            Button("Reset Proactive Data", role: .destructive) { Task { await environment.resetProactiveData(); load() } }
            Button("Cancel", role: .cancel) { }
        } message: {
            Text("This deletes Daily Summary, Today context, suggestions, and delivery history, and restores proactive preferences. Pending Suzzme alerts are cancelled. Personal Memory and source information are kept. This cannot be undone.")
        }
        .task {
            await environment.loadProactiveState()
            #if os(macOS)
            environment.loadCompanionSharingState()
            #endif
            load()
        }
        .onChange(of: environment.proactivePreferences.timeZoneIdentifier) { _, _ in load() }
        .onChange(of: dailyBriefingEnabled) { _, _ in saveIfLoaded() }
        .onChange(of: timeCriticalEnabled) { _, _ in saveIfLoaded() }
        .onChange(of: preparedAssistanceEnabled) { _, _ in saveIfLoaded() }
        .onChange(of: selectedTime) { _, _ in saveIfLoaded() }
        .onDisappear {
            pendingSave?.cancel()
            pendingSave = nil
            saveIfLoaded(debounce: false)
        }
        .confirmationDialog(
            "Clear proactive intelligence data?",
            isPresented: $confirmsClear,
            titleVisibility: .visible
        ) {
            Button("Clear Briefings and Suggestions", role: .destructive) {
                Task { await environment.clearProactiveContent() }
            }
            Button("Cancel", role: .cancel) { }
        } message: {
            Text("Personal Memory and source information will not be deleted.")
        }
    }

    private func load() {
        let preferences = environment.proactivePreferences
        dailyBriefingEnabled = preferences.dailyBriefingEnabled
        timeCriticalEnabled = preferences.timeCriticalEnabled
        preparedAssistanceEnabled = preferences.preparedAssistanceEnabled
        timeZoneIdentifier = preferences.timeZoneIdentifier
        var calendar = Calendar.current
        calendar.timeZone = TimeZone(identifier: timeZoneIdentifier) ?? .current
        selectedTime = calendar.date(bySettingHour: preferences.briefingHour, minute: preferences.briefingMinute, second: 0, of: .now) ?? .now
        loaded = true
    }

    private func saveIfLoaded(debounce: Bool = true) {
        guard loaded else { return }
        var calendar = Calendar.current
        calendar.timeZone = TimeZone(identifier: timeZoneIdentifier) ?? .current
        let components = calendar.dateComponents([.hour, .minute], from: selectedTime)
        let preferences = ProactivePreferences(
            dailyBriefingEnabled: dailyBriefingEnabled,
            briefingHour: components.hour ?? 8,
            briefingMinute: components.minute ?? 0,
            timeZoneIdentifier: timeZoneIdentifier,
            timeCriticalEnabled: timeCriticalEnabled,
            preparedAssistanceEnabled: preparedAssistanceEnabled
        )
        pendingSave?.cancel()
        pendingSave = Task { @MainActor in
            if debounce {
                do { try await Task.sleep(for: .milliseconds(180)) }
                catch { return }
            }
            guard !Task.isCancelled else { return }
            await environment.updateProactivePreferences(preferences)
            pendingSave = nil
        }
    }
}

#Preview {
    NavigationStack { ProactiveIntelligenceSettingsView() }
        .environment(AppEnvironment.preview)
        #if os(macOS)
        .environment(MacLaunchAtLoginController())
        #endif
}

#if os(macOS)
private struct CloudAgendaSettingsSection: View {
    let uid: String
    let scheduleReady: Bool
    @State private var text = ""
    @State private var savedEntries: [String] = []
    @State private var isLoaded = false
    @State private var isSaving = false
    @State private var message: String?

    private var entries: [String] {
        text.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    var body: some View {
        Section("Cloud Agenda") {
            Text("Save agenda entries to your Suzzme account to receive them at your preferred time, even when your Mac is off. Entries repeat daily until you change or remove them.")
                .font(.caption)
                .foregroundStyle(SuzzmeTheme.textSecondary)
            Text("Cloud Agenda uses only the entries you save here. Your Mac checks its connected sources when it can run.")
                .font(.caption)
                .foregroundStyle(SuzzmeTheme.textSecondary)
            if isLoaded {
                TextEditor(text: $text)
                    .frame(minHeight: 76)
                    .accessibilityLabel("Cloud agenda entries")
                    .disabled(isSaving)
                Text("Up to 8 entries, one per line, with 140 characters per entry.")
                    .font(.caption)
                if !scheduleReady {
                    Text("Sync your Daily Summary schedule before enabling Cloud Agenda.")
                        .font(.caption)
                }
                Button(savedEntries.isEmpty ? "Enable Cloud Agenda" : "Save Cloud Agenda") {
                    Task { await save(entries) }
                }
                .disabled(isSaving || !scheduleReady || entries.isEmpty || entries == savedEntries
                    || entries.count > 8 || entries.contains { $0.count > 140 })
                if !savedEntries.isEmpty {
                    Button("Turn off Cloud Agenda") { Task { await save([]) } }
                        .disabled(isSaving)
                }
            } else {
                Button("Check Cloud Agenda") { Task { await load() } }
            }
            if let message { Text(message).font(.caption) }
        }
        .task { await load() }
    }

    private func load() async {
        do {
            savedEntries = try await CompanionAccountDeliveryStore.loadCloudAgenda(expectedUID: uid)
            text = savedEntries.joined(separator: "\n")
            isLoaded = true
            message = nil
        } catch {
            guard !Task.isCancelled else { return }
            message = "Cloud Agenda is unavailable. Check your connection and try again."
        }
    }

    private func save(_ entries: [String]) async {
        guard !isSaving else { return }
        isSaving = true
        defer { isSaving = false }
        do {
            try await CompanionAccountDeliveryStore.saveCloudAgenda(entries, expectedUID: uid)
            savedEntries = entries
            text = entries.joined(separator: "\n")
            message = entries.isEmpty ? "Cloud Agenda is off." : "Cloud Agenda is on."
        } catch {
            message = "Your changes couldn’t be saved. Try again."
        }
    }
}
#endif
