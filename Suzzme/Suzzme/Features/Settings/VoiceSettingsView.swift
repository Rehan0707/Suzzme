import SwiftUI

struct VoiceSettingsView: View {
    @Environment(AppEnvironment.self) private var environment
    private var voice: VoiceSessionController { environment.voice }
    @AppStorage(SuzzmeHaptics.preferenceKey) private var hapticsEnabled = true
    @Environment(\.openURL) private var openURL
    @State private var settingsCouldNotOpen = false

    var body: some View {
        Form {
            Section {
                HStack {
                    Text(VoiceSessionController.voiceName)
                    Spacer()
                    Image(systemName: "checkmark")
                        .foregroundStyle(SuzzmeTheme.intelligencePrimary)
                }
                .accessibilityLabel("\(VoiceSessionController.voiceName), selected voice")
                Button(voice.isPreviewing ? "Stop Preview" : "Preview Voice", systemImage: voice.isPreviewing ? "stop.circle" : "play.circle") {
                    if voice.isPreviewing { voice.stopPreview() }
                    else { voice.previewVoice() }
                }
                .frame(minHeight: SuzzmeTheme.Layout.touchTarget)
                .disabled(!voice.canStartSpeech || !canPreviewVoice)
                Toggle("Speak Suzzme’s responses", isOn: Binding(
                    get: { voice.speaksResponses }, set: { voice.speaksResponses = $0 }
                ))
                if voice.isPreparingSpeech { Label("Preparing voice…", systemImage: "waveform") }
                if let message = voice.message { Text(message).foregroundStyle(SuzzmeTheme.textSecondary) }
            } header: { Text(VoiceSessionController.voiceName) } footer: {
                #if canImport(SuzzmeSpeechKit)
                VStack(alignment: .leading, spacing: SuzzmeTheme.Spacing.xs) {
                    Text("Suzzme’s Voice works offline and reads English. Responses in other languages are available as text.")
                    Link("Voice credits and license", destination: URL(string: "https://huggingface.co/FluidInference/pocket-tts-coreml")!)
                    Text("PocketTTS by Kyutai · CoreML conversion by Fluid Inference · Model assets CC BY 4.0")
                }
                .fixedSize(horizontal: false, vertical: true)
                #endif
            }
            #if os(macOS)
            Section {
                LabeledContent("Microphone", value: voice.microphonePermission.displayName)
                LabeledContent("Speech Recognition", value: voice.speechPermission.displayName)
                if voice.microphonePermission == .denied || voice.speechPermission == .denied {
                    Button("Open Privacy Settings", action: openPrivacySettings)
                        .frame(minHeight: SuzzmeTheme.Layout.touchTarget)
                    if settingsCouldNotOpen {
                        Text("Open System Settings and allow Suzzme to use the required voice permissions.")
                            .foregroundStyle(SuzzmeTheme.textSecondary)
                    }
                }
            } header: { Text("Permissions") } footer: {
                Text("Suzzme asks for access when you start a voice conversation.")
            }
            #endif
            #if os(iOS)
            Section {
                Toggle("Interaction feedback", isOn: $hapticsEnabled)
                    .disabled(!SuzzmeHaptics.isSupported)
            } header: { Text("Haptics") } footer: {
                Text(SuzzmeHaptics.isSupported
                    ? "Gentle feedback marks listening, confirmations and completion. Suzzme also shows every state on screen."
                    : "Haptic feedback is available on supported iPhones. Every state is also shown on screen.")
            }
            #elseif os(macOS)
            Section {
                Toggle("Trackpad feedback", isOn: $hapticsEnabled)
            } header: { Text("Haptics") } footer: {
                Text("Brief feedback marks confirmations and completion on supported trackpads. Every state is also shown on screen.")
            }
            #endif
        }
        .suzzmeSettingsForm()
        .navigationTitle("Voice")
        .onDisappear { voice.stopPreview() }
    }

    private var canPreviewVoice: Bool {
        #if canImport(SuzzmeSpeechKit)
        voice.naturalVoiceAssets.isReady
        #else
        true
        #endif
    }

    #if os(macOS)
    private func openPrivacySettings() {
        let pane = voice.microphonePermission == .denied ? "Privacy_Microphone" : "Privacy_SpeechRecognition"
        let address = "x-apple.systempreferences:com.apple.preference.security?\(pane)"
        guard let url = URL(string: address) else { settingsCouldNotOpen = true; return }
        openURL(url) { accepted in settingsCouldNotOpen = !accepted }
    }
    #endif
}

private extension VoiceSessionController.Permission {
    var displayName: String {
        switch self {
        case .notDetermined: "Not Requested"
        case .authorized: "Allowed"
        case .denied: "Off"
        case .restricted: "Restricted"
        case .unavailable: "Unavailable"
        }
    }
}
