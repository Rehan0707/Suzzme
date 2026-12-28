#if os(macOS)
import Foundation
import MLX
import MLXLMCommon
import MLXLLM
import MLXHuggingFace
import HuggingFace
import Tokenizers

public enum SmolModelTier: String, CaseIterable, Sendable, Identifiable {
    case smol135M = "mlx-community/SmolLM2-135M-Instruct"
    case smol360M = "mlx-community/SmolLM2-360M-Instruct"
    case smol17B  = "mlx-community/SmolLM2-1.7B-Instruct"

    public var id: String { rawValue }

    public var shortName: String {
        switch self {
        case .smol135M: "SmolLM2 135M"
        case .smol360M: "SmolLM2 360M"
        case .smol17B:  "SmolLM2 1.7B"
        }
    }

    public var displayName: String {
        switch self {
        case .smol135M: "SmolLM2 135M (Ultra Fast, ~100MB)"
        case .smol360M: "SmolLM2 360M (Fast Micro, ~250MB)"
        case .smol17B:  "SmolLM2 1.7B (Recommended, ~1.0GB)"
        }
    }

    public var parameterCount: String {
        switch self {
        case .smol135M: "135 Million"
        case .smol360M: "360 Million"
        case .smol17B:  "1.7 Billion"
        }
    }

    public var memoryFootprint: String {
        switch self {
        case .smol135M: "~100 MB"
        case .smol360M: "~250 MB"
        case .smol17B:  "~1.0 GB"
        }
    }

    public var recommendationNote: String {
        switch self {
        case .smol135M: "Lightest footprint. Ideal for instant short completions and low-memory Macs."
        case .smol360M: "Sub-second drafts and notifications with micro memory usage."
        case .smol17B:  "Best reasoning, context grounding, and structured task extraction. Default for Suzzme."
        }
    }

    public var cacheDirectoryName: String {
        "models--" + rawValue.replacingOccurrences(of: "/", with: "--")
    }

    public var isCachedLocally: Bool {
        Self.isCached(directoryName: cacheDirectoryName)
    }

    private static func isCached(directoryName: String) -> Bool {
        var candidateDirectories = [
            URL.cachesDirectory.appendingPathComponent("huggingface").appendingPathComponent("hub")
        ]
        #if os(macOS)
        candidateDirectories.append(
            FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent(".cache/huggingface/hub")
        )
        #endif

        for base in candidateDirectories {
            let snapshotsDir = base.appendingPathComponent(directoryName).appendingPathComponent("snapshots")
            if FileManager.default.fileExists(atPath: snapshotsDir.path),
               let contents = try? FileManager.default.contentsOfDirectory(atPath: snapshotsDir.path), !contents.isEmpty {
                return true
            }
        }
        return false
    }
}

public struct LocalLLMGenerationResult: Sendable {
    public let text: String
    public let tokenCount: Int
    public let durationSeconds: Double

    public var tokensPerSecond: Double {
        guard durationSeconds > 0 else { return 0 }
        return Double(tokenCount) / durationSeconds
    }

    public init(text: String, tokenCount: Int, durationSeconds: Double) {
        self.text = text
        self.tokenCount = tokenCount
        self.durationSeconds = durationSeconds
    }
}

public actor LocalLLMRunner {
    public static let shared = LocalLLMRunner(defaultTier: LocalLLMRunner.preferredInitialTier())

    private static func preferredInitialTier() -> SmolModelTier {
        if let saved = UserDefaults.standard.string(forKey: "suzzme.localModelTier"),
           let tier = SmolModelTier(rawValue: saved) {
            return tier
        }
        if SmolModelTier.smol360M.isCachedLocally {
            return .smol360M
        }
        if SmolModelTier.smol17B.isCachedLocally {
            return .smol17B
        }
        if SmolModelTier.smol135M.isCachedLocally {
            return .smol135M
        }
        return .smol17B
    }

    private var currentTier: SmolModelTier = .smol17B
    private var container: ModelContainer?
    private var downloadFraction: Double = 0.0
    private var downloading: Bool = false

    public var isLoaded: Bool {
        container != nil
    }

    public var isDownloading: Bool {
        downloading
    }

    public var progress: Double {
        downloadFraction
    }

    public var tier: SmolModelTier {
        currentTier
    }

    public var isCurrentTierCached: Bool {
        currentTier.isCachedLocally
    }

    public init(defaultTier: SmolModelTier = .smol17B) {
        self.currentTier = defaultTier
    }

    public func setTier(_ tier: SmolModelTier) {
        guard tier != currentTier else { return }
        self.currentTier = tier
        self.container = nil
        self.downloadFraction = 0.0
    }

    @discardableResult
    public func preloadModel(
        progressHandler: (@Sendable (Progress) -> Void)? = nil
    ) async throws -> Bool {
        _ = try await ensureModelLoaded(progressHandler: progressHandler)
        return true
    }

    public func ensureModelLoaded(
        progressHandler: (@Sendable (Progress) -> Void)? = nil
    ) async throws -> ModelContainer {
        if let container = self.container {
            return container
        }

        downloading = true
        defer { downloading = false }

        let config = ModelConfiguration(id: currentTier.rawValue)
        let loadedContainer = try await loadModelContainer(
            from: #hubDownloader(),
            using: #huggingFaceTokenizerLoader(),
            configuration: config,
            progress: .download { [weak self] p in
                Task { [weak self] in
                    await self?.updateProgress(p.fractionCompleted)
                }
                progressHandler?(p)
            }
        )

        self.container = loadedContainer
        self.downloadFraction = 1.0
        return loadedContainer
    }

    private func updateProgress(_ fraction: Double) {
        self.downloadFraction = fraction
    }

    public func generate(
        prompt: String,
        systemPrompt: String? = nil,
        maxTokens: Int = 1024,
        temperature: Float = 0.6
    ) async throws -> String {
        let result = try await generateDetailed(
            prompt: prompt,
            systemPrompt: systemPrompt,
            maxTokens: maxTokens,
            temperature: temperature
        )
        return result.text
    }

    public func generateDetailed(
        prompt: String,
        systemPrompt: String? = nil,
        maxTokens: Int = 1024,
        temperature: Float = 0.6
    ) async throws -> LocalLLMGenerationResult {
        let startTime = ContinuousClock.now
        let container = try await ensureModelLoaded()

        var chat: [Chat.Message] = []
        if let systemPrompt, !systemPrompt.isEmpty {
            chat.append(.system(systemPrompt))
        }
        chat.append(.user(prompt))
        let userInput = UserInput(chat: chat)

        let input = try await container.prepare(input: userInput)
        var params = GenerateParameters(temperature: temperature)
        params.maxTokens = maxTokens

        let stream = try await container.generate(input: input, parameters: params)
        var fullText = ""
        var tokens = 0
        for await generation in stream {
            tokens += 1
            if let chunk = generation.chunk {
                fullText += chunk
            }
        }

        let elapsed = ContinuousClock.now - startTime
        let seconds = Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) * 1e-18

        return LocalLLMGenerationResult(
            text: fullText,
            tokenCount: tokens,
            durationSeconds: seconds
        )
    }

    public func stream(
        prompt: String,
        systemPrompt: String? = nil,
        maxTokens: Int = 1024,
        temperature: Float = 0.6
    ) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            Task {
                do {
                    let container = try await self.ensureModelLoaded()
                    var chat: [Chat.Message] = []
                    if let systemPrompt, !systemPrompt.isEmpty {
                        chat.append(.system(systemPrompt))
                    }
                    chat.append(.user(prompt))
                    let userInput = UserInput(chat: chat)

                    let input = try await container.prepare(input: userInput)
                    var params = GenerateParameters(temperature: temperature)
                    params.maxTokens = maxTokens

                    let stream = try await container.generate(input: input, parameters: params)
                    for await generation in stream {
                        if let chunk = generation.chunk {
                            continuation.yield(chunk)
                        }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
        }
    }

    public func unload() {
        self.container = nil
        self.downloadFraction = 0.0
    }
}
#endif
