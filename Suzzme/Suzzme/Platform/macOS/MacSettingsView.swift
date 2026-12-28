#if os(macOS)
import SwiftUI
import ApplicationServices
import AVFoundation
import CoreGraphics

/// Desktop navigation for the existing settings screens. Preferences remain
/// owned by their original controllers and persistence stores.
struct MacSettingsView: View {
    @Environment(AppEnvironment.self) private var environment
    @State private var selection: MacSettingsSection = .general

    var body: some View {
        NavigationSplitView {
            ScrollView {
                VStack(alignment: .leading, spacing: SuzzmeTheme.Spacing.large) {
                    VStack(spacing: SuzzmeTheme.Spacing.xxs) {
                        row(.profile)
                        row(.general)
                    }
                    sidebarSection("Companion") {
                        row(.voice)
                        row(.presence)
                        row(.shortcuts)
                        row(.localModel)
                    }
                    sidebarSection("Intelligence & privacy") {
                        row(.integrations)
                        row(.summary)
                        row(.permissionsHelp)
                        row(.privacy)
                    }
                    row(.about)
                    #if DEBUG
                    sidebarSection("Developer") {
                        row(.brainLab)
                        row(.motionLab)
                    }
                    #endif
                }
                .padding(.horizontal, SuzzmeTheme.Spacing.xs)
                .padding(.vertical, SuzzmeTheme.Spacing.medium)
            }
            .background(SuzzmeTheme.sidebar)
            .navigationTitle("Settings")
            .navigationSplitViewColumnWidth(
                min: SuzzmeTheme.Layout.sidebarMin,
                ideal: SuzzmeTheme.Layout.sidebarIdeal,
                max: SuzzmeTheme.Layout.sidebarMax
            )
        } detail: {
            NavigationStack {
                selectedContent
                    .navigationTitle(selection.title)
            }
            // Changing categories also resets a subpage, such as the voice
            // picker, rather than leaving it above a newly selected category.
            .id(selection)
        }
        .navigationSplitViewStyle(.balanced)
        .tint(SuzzmeTheme.controlAccent)
        .background(SuzzmeTheme.pageBackground)

    }

    private func row(_ section: MacSettingsSection) -> some View {
        MacGlassSidebarRow(
            title: section.title,
            symbol: section.symbol,
            isSelected: selection == section,
            identifier: "suzzme-settings-\(section.rawValue)"
        ) { selection = section }
    }

    private func sidebarSection<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: SuzzmeTheme.Spacing.xxs) {
            Text(title)
                .font(SuzzmeTheme.Typography.metadata)
                .tracking(SuzzmeTheme.Typography.metadataTracking)
                .textCase(.uppercase)
                .foregroundStyle(SuzzmeTheme.textSecondary)
                .padding(.horizontal, SuzzmeTheme.Spacing.small)
                .padding(.bottom, SuzzmeTheme.Spacing.xxs)
            content()
        }
    }

    @ViewBuilder private var selectedContent: some View {
        switch selection {
        case .profile: ProfileSettingsView()
        case .general: MacGeneralSettingsView()
        case .voice: VoiceSettingsView()
        case .presence: PresenceSettingsView()
        case .shortcuts: InvocationSettingsView()
        case .integrations: IntegrationsView(receivesBrowserSetup: true)
        case .summary: ProactiveIntelligenceSettingsView()
        case .localModel: LocalModelSettingsView()
        case .permissionsHelp: MacPermissionsHelpView()
        case .privacy: PrivacyView()
        case .about: AboutSuzzmeView()
        #if DEBUG
        case .brainLab: SuzzmeBrainLabView()
        case .motionLab: PresenceMotionLabView()
        #endif
        }
    }
}

struct MacPermissionsHelpView: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(MacLaunchAtLoginController.self) private var launchAtLogin
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    @State private var accessibilityAllowed = false
    @State private var screenRecordingAllowed = false
    @State private var microphoneAllowed = false

    private var permissions: [(title: String, granted: Bool)] {
        [
            ("Accessibility", accessibilityAllowed),
            ("Screen Recording", screenRecordingAllowed),
            ("Microphone", microphoneAllowed),
            ("Calendar", environment.sourcePermissions[.calendar] == .authorized),
            ("Reminders", environment.sourcePermissions[.reminders] == .authorized),
            ("Summary Notifications", environment.summaryNotificationsAuthorized)
        ]
    }

    var body: some View {
        Form {
            Section("Startup") {
                Toggle("Launch at login", isOn: Binding(
                    get: { launchAtLogin.isRequested },
                    set: { launchAtLogin.setRequested($0) }
                ))
                Text(launchAtLogin.statusMessage).font(.caption).foregroundStyle(SuzzmeTheme.textSecondary)
                if launchAtLogin.needsApproval || launchAtLogin.errorMessage != nil {
                    Button("Open Login Items Settings") { launchAtLogin.openLoginItemsSettings() }
                }
                if let error = launchAtLogin.errorMessage {
                    Text(error).font(.caption).foregroundStyle(SuzzmeTheme.textSecondary)
                }
            }
            Section("System access") {
                ForEach(permissions.indices, id: \.self) { index in
                    let permission = permissions[index]
                    LabeledContent(permission.title) {
                        Label(permission.granted ? "Granted" : "Not granted",
                              systemImage: permission.granted ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(permission.granted ? SuzzmeTheme.success : SuzzmeTheme.textSecondary)
                    }
                }
                Button("Review in System Settings…") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security") {
                        openURL(url)
                    }
                }
            }
        }
        .suzzmeSettingsForm()
        .navigationTitle("Permissions")
        .task { await refresh() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await refresh() } }
        }
    }

    private func refresh() async {
        launchAtLogin.refresh()
        accessibilityAllowed = AXIsProcessTrusted()
        screenRecordingAllowed = CGPreflightScreenCaptureAccess()
        microphoneAllowed = AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        await environment.refreshSourcePermissions()
    }
}

private struct MacGeneralSettingsView: View {
    @AppStorage("suzzme.appearance") private var appearancePreference = SuzzmeAppearance.system.rawValue
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        Form {
            Section {
                Picker("Appearance", selection: $appearancePreference) {
                    ForEach(SuzzmeAppearance.allCases) { appearance in
                        Text(appearance.title).tag(appearance.rawValue)
                    }
                }
                .accessibilityIdentifier("suzzme-appearance-picker")
            } header: {
                Text("App appearance")
            } footer: {
                Text("System follows your Mac’s Light or Dark appearance.")
            }
            Section {
                LabeledContent("Reduce Motion", value: reduceMotion ? "On" : "Off")
                LabeledContent("Reduce Transparency", value: reduceTransparency ? "On" : "Off")
            } header: {
                Text("Accessibility")
            } footer: {
                Text("Suzzme automatically follows your Mac’s System Accessibility preferences.")
            }
        }
        .suzzmeSettingsForm()
    }
}

private enum MacSettingsSection: String, Identifiable {
    case profile, general, voice, presence, shortcuts, localModel
    case integrations, summary, permissionsHelp, privacy, about
    #if DEBUG
    case brainLab, motionLab
    #endif

    var id: Self { self }

    var title: String {
        switch self {
        case .profile: "Profile"
        case .general: "General"
        case .voice: "Voice"
        case .presence: "Presence"
        case .shortcuts: "Shortcuts"
        case .localModel: "On-Device Model"
        case .integrations: "Integrations"
        case .summary: "Daily Summary"
        case .permissionsHelp: "Permissions"
        case .privacy: "Privacy"
        case .about: "About Suzzme"
        #if DEBUG
        case .brainLab: "Brain Lab"
        case .motionLab: "Motion Lab"
        #endif
        }
    }

    var symbol: String {
        switch self {
        case .profile: "person.crop.circle"
        case .general: "gearshape"
        case .voice: "speaker.wave.2"
        case .presence: "face.smiling"
        case .shortcuts: "command"
        case .localModel: "cpu"
        case .integrations: "puzzlepiece.extension"
        case .summary: "sun.horizon"
        case .permissionsHelp: "checkmark.shield"
        case .privacy: "lock.shield"
        case .about: "info.circle"
        #if DEBUG
        case .brainLab: "brain"
        case .motionLab: "waveform.path"
        #endif
        }
    }
}

#Preview("Mac Settings") {
    MacSettingsView()
        .environment(AppEnvironment.preview)
        .frame(width: 920, height: 720)
}
#endif
