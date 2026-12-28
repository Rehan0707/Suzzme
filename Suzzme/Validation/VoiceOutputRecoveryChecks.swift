// Compiled with the real controller in a temporary file so private queue ownership
// can be checked. The local renderer fixture throws; no account, network, or microphone
// is used. Recovery briefly queues a synthetic utterance with the installed Apple voice.
import Foundation

enum SuzzmeCloudVoiceError: Error { case unavailable }
enum SuzzmeCloudVoice {
    static func temporaryTranscriptionToken() async throws -> String {
        throw SuzzmeCloudVoiceError.unavailable
    }
}

private actor LocalSpeechFailure {
    private var hold = false
    private var pending: CheckedContinuation<Data, any Error>?
    var isPending: Bool { pending != nil }

    func suspendNextRequests() { hold = true }
    func render(_ text: String) async throws -> Data {
        if hold { return try await withCheckedThrowingContinuation { pending = $0 } }
        throw Failure.unavailable
    }
    func failRequest() {
        pending?.resume(throwing: Failure.unavailable)
        pending = nil
    }

    enum Failure: Error { case unavailable }
}

extension VoiceSessionController {
    fileprivate var nativeQueued: Bool { !speechSegments.isEmpty }
    fileprivate var briefingOwner: UUID? { activeBriefingID }
    fileprivate var outputTask: Task<Void, Never>? { neuralTask }
    fileprivate var speechCharacters: Int { speechLength }
}

@main @MainActor struct VoiceRecoveryChecks {
    static var count = 0
    static func check(_ condition: Bool, _ label: String) {
        guard condition else { fatalError("FAIL: \(label)") }
        count += 1
        print("PASS: \(label)")
    }
    static func main() async {
        let name = "dev.suzzme.voice-recovery.\(UUID())"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(false, forKey: "suzzme.voice.deviceOnly")
        defaults.set("cloud", forKey: "suzzme.voice.engine")
        let assistant = AssistantStateController()
        defaults.set(0.6, forKey: "suzzme.voice.rate")
        defaults.set("calm", forKey: "suzzme.voice.delivery")
        defaults.set("removed.voice", forKey: "suzzme.voice.identifier")
        let failure = LocalSpeechFailure()
        let voice = VoiceSessionController(assistant: assistant, defaults: defaults, localSpeechRenderer: { try await failure.render($0) })
        let briefingID = UUID()
        assistant.transition(to: .understanding)
        voice.speakBriefing("Voice recovery check.", id: briefingID)
        check(voice.isPreparingSpeech, "legacy voice settings still start local synthesis")
        await voice.outputTask?.value
        check(!voice.nativeQueued, "failed local generation leaves alternate speech unqueued")
        check(!voice.isPreparingSpeech, "failed local generation leaves preparation")
        check(voice.briefingOwner == nil && voice.interruptedBriefingID == briefingID,
              "failed speech marks the briefing interrupted")
        check(voice.message == "Suzzme’s Voice is temporarily unavailable. You can still read this response.",
              "failure leaves a readable response")
        voice.stopSpeech()
        check(!voice.nativeQueued && voice.briefingOwner == nil,
              "stop cancels recovered native speech and briefing")

        let narration = "Your meeting is at nine. Your deadline is at noon. Your appointment is at four."
        voice.speak(narration, preserveFullText: true)
        await voice.outputTask?.value
        check(!voice.nativeQueued, "failed summary playback leaves alternate speech unqueued")
        voice.stopSpeech()

        await failure.suspendNextRequests()
        assistant.transition(to: .understanding)
        voice.speak("Cancelled recovery check.")
        let cancelledTask = voice.outputTask
        for _ in 0..<100 { if await failure.isPending { break }; await Task.yield() }
        check(await failure.isPending, "local render reaches suspension")
        voice.stopSpeech()
        await failure.failRequest()
        await cancelledTask?.value
        check(!voice.nativeQueued && !voice.isPreparingSpeech && !voice.isSpeaking,
              "late local failure cannot revive cancelled speech")

        assistant.transition(to: .understanding)
        voice.speak("Muted recovery check.")
        let mutedTask = voice.outputTask
        for _ in 0..<100 { if await failure.isPending { break }; await Task.yield() }
        check(await failure.isPending, "second local render reaches suspension")
        voice.speaksResponses = false
        await failure.failRequest()
        await mutedTask?.value
        check(!voice.nativeQueued && !voice.isPreparingSpeech,
              "turning spoken responses off prevents a late fallback")
        print("Voice recovery: \(count) checks passed")
    }
}
