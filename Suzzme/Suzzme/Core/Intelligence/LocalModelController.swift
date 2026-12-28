import Foundation
import Observation
#if os(macOS) && canImport(SuzzmeLLMKit)
import SuzzmeLLMKit
#endif

/// Controls and observes on-device SLM execution via Apple MLX and SuzzmeLLMKit.
/// Manages model tier preferences, downloading, unified memory loading, and live streaming tests.
@MainActor
@Observable
final class LocalModelController {
    static let shared = LocalModelController()

    private let tierKey = "suzzme.localModelTier"

    #if os(macOS) && canImport(SuzzmeLLMKit)
    private(set) var selectedTier: SmolModelTier {
        didSet {
            UserDefaults.standard.set(selectedTier.rawValue, forKey: tierKey)
        }
    }
    #endif

    var preferLocalMLX: Bool = LocalMLXIntelligenceService.prefersLocalMLX {
        didSet {
            LocalMLXIntelligenceService.prefersLocalMLX = preferLocalMLX
        }
    }

    private(set) var isLoaded: Bool = false
    private(set) var isDownloading: Bool = false
    private(set) var downloadProgress: Double = 0.0
    private(set) var isCachedLocally: Bool = false
    private(set) var isTestingInference: Bool = false
    private(set) var lastGenerationOutput: String?
    private(set) var lastTokensPerSecond: Double?
    private(set) var statusMessage: String?
    private(set) var errorMessage: String?

    init() {
        #if os(macOS) && canImport(SuzzmeLLMKit)
        if let savedRaw = UserDefaults.standard.string(forKey: tierKey),
           let tier = SmolModelTier(rawValue: savedRaw) {
            self.selectedTier = tier
        } else if SmolModelTier.smol360M.isCachedLocally {
            self.selectedTier = .smol360M
        } else {
            self.selectedTier = .smol17B
        }
        #endif

        Task {
            #if os(macOS) && canImport(SuzzmeLLMKit)
            await LocalLLMRunner.shared.setTier(self.selectedTier)
            #endif
            await refreshStatus()
        }
    }

    func refreshStatus() async {
        #if os(macOS) && canImport(SuzzmeLLMKit)
        let runner = LocalLLMRunner.shared
        self.isLoaded = await runner.isLoaded
        self.isDownloading = await runner.isDownloading
        self.downloadProgress = await runner.progress
        self.isCachedLocally = selectedTier.isCachedLocally
        #else
        self.isLoaded = false
        self.isDownloading = false
        self.downloadProgress = 0.0
        self.isCachedLocally = false
        #endif
    }

    #if os(macOS) && canImport(SuzzmeLLMKit)
    func selectTier(_ tier: SmolModelTier) async {
        guard tier != selectedTier else { return }
        self.selectedTier = tier
        self.errorMessage = nil
        self.statusMessage = "Switched to \(tier.shortName)."
        await LocalLLMRunner.shared.setTier(tier)
        await refreshStatus()
    }
    #endif

    func loadModel() async {
        #if os(macOS) && canImport(SuzzmeLLMKit)
        guard !isLoaded && !isDownloading else { return }
        isDownloading = true
        errorMessage = nil
        statusMessage = "Preparing \(selectedTier.shortName)…"

        do {
            _ = try await LocalLLMRunner.shared.ensureModelLoaded { [weak self] progress in
                Task { @MainActor [weak self] in
                    self?.downloadProgress = progress.fractionCompleted
                }
            }
            statusMessage = "\(selectedTier.shortName) loaded into unified memory."
        } catch {
            errorMessage = "Failed to load \(selectedTier.shortName): \(error.localizedDescription)"
            statusMessage = nil
        }

        await refreshStatus()
        #else
        errorMessage = "On-device MLX model is only supported on Apple Silicon macOS."
        #endif
    }

    func unloadModel() async {
        #if os(macOS) && canImport(SuzzmeLLMKit)
        await LocalLLMRunner.shared.unload()
        statusMessage = "Unloaded model from memory."
        errorMessage = nil
        await refreshStatus()
        #endif
    }

    func testInference(prompt: String = "Explain what Suzzme does in one short sentence.") async {
        #if os(macOS) && canImport(SuzzmeLLMKit)
        guard !isTestingInference else { return }
        isTestingInference = true
        errorMessage = nil
        lastGenerationOutput = ""
        statusMessage = "Generating on Apple Silicon Metal…"

        do {
            let start = ContinuousClock.now
            var tokenCount = 0
            let stream = await LocalLLMRunner.shared.stream(
                prompt: prompt,
                systemPrompt: "You are Suzzme, an intelligent on-device personal assistant.",
                maxTokens: 120,
                temperature: 0.3
            )
            var buffer = ""
            for try await chunk in stream {
                tokenCount += 1
                buffer += chunk
                self.lastGenerationOutput = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            let elapsed = ContinuousClock.now - start
            let seconds = max(Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) * 1e-18, 0.001)
            let tps = Double(tokenCount) / seconds
            self.lastTokensPerSecond = tps
            self.statusMessage = String(format: "Generated in %.2fs (%.1f tokens/sec)", seconds, tps)
        } catch {
            self.errorMessage = "Generation failed: \(error.localizedDescription)"
            self.statusMessage = nil
        }

        self.isTestingInference = false
        await refreshStatus()
        #else
        errorMessage = "On-device MLX model is only supported on Apple Silicon macOS."
        #endif
    }
}
