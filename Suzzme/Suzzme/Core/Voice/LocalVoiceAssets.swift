import Foundation
import Observation
import CryptoKit
import SuzzmeSpeechKit

/// The English voice ships inside Suzzme. A previously installed verified copy
/// remains a compatibility fallback for existing installations.
@MainActor @Observable
final class LocalVoiceAssets {
    private(set) var isReady: Bool

    init() { isReady = LocalVoiceAssetStore.hasReadyAssets }
}

enum LocalVoiceAssetStore {
    struct Manifest: Decodable, Sendable {
        let revision: String
        let files: [Asset]
    }
    struct Asset: Decodable, Sendable {
        let path: String
        let bytes: Int
        let sha256: String
    }
    enum AssetError: Error { case missingAssets }

    private static var writableRoot: URL {
        URL.applicationSupportDirectory.appendingPathComponent("Suzzme/Voice", isDirectory: true)
    }
    static var root: URL { readyRoot ?? writableRoot }
    static var manifest: Manifest? {
        guard let url = Bundle.main.url(forResource: "LocalVoiceManifest", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let manifest = try? JSONDecoder().decode(Manifest.self, from: data),
              manifest.revision.count == 40, !manifest.files.isEmpty,
              manifest.files.allSatisfy({ $0.path.hasPrefix("v2.1/english/") && !$0.path.contains("..") && $0.sha256.count == 64 }) else { return nil }
        return manifest
    }
    static var readyRoot: URL? {
        guard let manifest else { return nil }
        if let bundled = Bundle.main.url(forResource: "SuzzmeVoice", withExtension: "bundle"),
           containsAllAssets(in: bundled, manifest: manifest) {
            return bundled
        }
        guard let revision = try? String(
            contentsOf: writableRoot.appendingPathComponent("ready-revision"), encoding: .utf8
        ), revision == manifest.revision, containsAllAssets(in: writableRoot, manifest: manifest) else { return nil }
        return writableRoot
    }
    static var hasReadyAssets: Bool { readyRoot != nil }

    private static func containsAllAssets(in root: URL, manifest: Manifest) -> Bool {
        manifest.files.allSatisfy {
            let url = root.appendingPathComponent("Models/pocket-tts/\($0.path)")
            let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
            return (attributes?[.size] as? NSNumber)?.intValue == $0.bytes
        }
    }

    nonisolated static func validFile(_ url: URL, asset: Asset) throws -> Bool {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              (attributes[.size] as? NSNumber)?.intValue == asset.bytes else { return false }
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        var hash = SHA256()
        while let data = try file.read(upToCount: 1_048_576), !data.isEmpty {
            try Task.checkCancellation()
            hash.update(data: data)
        }
        return hash.finalize().map { String(format: "%02x", $0) }.joined() == asset.sha256
    }
}

/// The vendored renderer has no network implementation. Only the predefined
/// Alba voice is enabled; response text lives in memory for this request only.
actor LocalSpeechRenderer {
    static let shared = LocalSpeechRenderer()
    private var manager: PocketTtsManager?
    private var loading: Task<PocketTtsManager, Error>?
    private var isRendering = false

    func warmUp() async {
        _ = try? await readyManager()
    }

    func render(_ text: String) async throws -> Data {
        guard !isRendering else { throw LocalVoiceAssetStore.AssetError.missingAssets }
        isRendering = true
        defer { isRendering = false }
        try Task.checkCancellation()
        let renderer = try await readyManager()
        try Task.checkCancellation()
        let data = try await renderer.synthesize(text: text, voice: "alba", temperature: 0.6)
        try Task.checkCancellation()
        return data
    }

    func streamBriefing(_ text: String, receive: @MainActor @Sendable ([Float], Double) throws -> Void) async throws {
        let renderer = try await readyManager()
        try Task.checkCancellation()
        let frames = try await renderer.synthesizeStreaming(text: text, voice: "alba", temperature: 0.6)
        for try await frame in frames {
            try Task.checkCancellation()
            let progress = Double(frame.chunkIndex) / Double(max(1, frame.chunkCount))
            try await receive(frame.samples, progress)
        }
        try Task.checkCancellation()
    }

    private func readyManager() async throws -> PocketTtsManager {
        if let manager { return manager }
        if let loading { return try await loading.value }
        guard let root = LocalVoiceAssetStore.readyRoot else { throw LocalVoiceAssetStore.AssetError.missingAssets }
        // Warming and the first readout share one model load. It contains no narration.
        let task = Task {
            let renderer = PocketTtsManager(directory: root, precision: .int8)
            try await renderer.initialize()
            return renderer
        }
        loading = task
        defer { loading = nil }
        let renderer = try await task.value
        manager = renderer
        return renderer
    }
}
