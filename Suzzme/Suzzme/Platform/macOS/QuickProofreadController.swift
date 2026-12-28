#if os(macOS)
import AppKit
import ApplicationServices
import Observation

/// Snapshot of the macOS pasteboard to restore previous user clipboard state.
/// Preserves multiple types per item and only restores if the pasteboard has not been
/// modified externally since our proofread operation started.
@MainActor
struct ProofreadClipboardSnapshot {
    let board: NSPasteboard
    let originalChangeCount: Int
    let items: [[NSPasteboard.PasteboardType: Data]]

    static func capture(from board: NSPasteboard = .general) -> ProofreadClipboardSnapshot? {
        let count = board.changeCount
        let existing = board.pasteboardItems ?? []
        guard existing.count <= 16 else { return nil }
        var collectedItems: [[NSPasteboard.PasteboardType: Data]] = []
        var totalBytes = 0

        for item in existing {
            guard item.types.count <= 32 else { return nil }
            var formats: [NSPasteboard.PasteboardType: Data] = [:]
            for type in item.types {
                guard let data = item.data(forType: type) else { continue }
                totalBytes += data.count
                guard totalBytes <= 4_000_000 else { return nil }
                formats[type] = data
            }
            if !formats.isEmpty {
                collectedItems.append(formats)
            }
        }

        return board.changeCount == count ? ProofreadClipboardSnapshot(board: board, originalChangeCount: count, items: collectedItems) : nil
    }

    func restore(ifOwned changeCount: Int) {
        guard board.changeCount == changeCount else { return }
        let objects = items.map { formats -> NSPasteboardItem in
            let item = NSPasteboardItem()
            for (type, data) in formats {
                item.setData(data, forType: type)
            }
            return item
        }
        board.clearContents()
        if !objects.isEmpty {
            board.writeObjects(objects)
        }
    }
}

/// In-place selection proofreader controller for macOS.
/// Proofreads the selected text when invoked from Suzzme’s menu.
/// Strictly non-destructive: verifies text change, preserves indentation/newlines, and restores clipboard.
@MainActor
@Observable
final class QuickProofreadController {
    static let shared = QuickProofreadController()

    private(set) var isProofreading = false
    private(set) var lastError: String? = nil
    private let engine: QuickProofreadEngine

    init(engine: QuickProofreadEngine = QuickProofreadEngine()) {
        self.engine = engine
    }

    /// Triggers in-place proofread for the current selected text in the active application.
    @discardableResult
    func triggerProofread() async -> Bool {
        guard !isProofreading else { return false }

        // Accessibility check
        guard AXIsProcessTrusted() else {
            let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
            _ = AXIsProcessTrustedWithOptions(options)
            lastError = "Accessibility permission required to proofread selection."
            return false
        }

        isProofreading = true
        lastError = nil
        defer { isProofreading = false }

        guard let snapshot = ProofreadClipboardSnapshot.capture() else {
            lastError = "Couldn't safely capture clipboard."
            return false
        }

        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        var currentChangeCount = pasteboard.changeCount

        // 1. Post ⌘C to copy selection
        guard postCommand(8) else { // 8 = kVK_ANSI_C
            snapshot.restore(ifOwned: currentChangeCount)
            lastError = "Failed to copy selection."
            return false
        }

        // 2. Poll for copied text (up to ~300ms)
        var copiedText: String? = nil
        for _ in 0..<15 {
            try? await Task.sleep(for: .milliseconds(20))
            if pasteboard.changeCount != currentChangeCount {
                currentChangeCount = pasteboard.changeCount
                copiedText = pasteboard.string(forType: .string)
                break
            }
        }

        guard let originalText = copiedText,
              !originalText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            snapshot.restore(ifOwned: currentChangeCount)
            lastError = "Select some text to proofread."
            return false
        }

        guard originalText.utf8.count <= QuickProofreadEngine.maximumInputBytes else {
            snapshot.restore(ifOwned: currentChangeCount)
            lastError = "Selected text is too large to proofread."
            return false
        }

        // 3. Process correction
        let correctedText: String
        do {
            correctedText = try await engine.correct(originalText)
        } catch {
            snapshot.restore(ifOwned: currentChangeCount)
            lastError = error.localizedDescription
            return false
        }

        // If text is already perfect, do not modify target
        if correctedText == originalText {
            snapshot.restore(ifOwned: currentChangeCount)
            indicateCompletion(success: true)
            return true
        }

        // 4. Place corrected text on pasteboard
        pasteboard.clearContents()
        guard pasteboard.setString(correctedText, forType: .string) else {
            snapshot.restore(ifOwned: currentChangeCount)
            lastError = "Failed to write corrected text."
            return false
        }

        let pasteChangeCount = pasteboard.changeCount

        // 5. Post ⌘V to replace selection
        guard postCommand(9) else { // 9 = kVK_ANSI_V
            snapshot.restore(ifOwned: pasteChangeCount)
            lastError = "Failed to paste corrected text."
            return false
        }

        // 6. Give the target app a moment to consume the paste, then restore clipboard
        try? await Task.sleep(for: .milliseconds(300))
        snapshot.restore(ifOwned: pasteChangeCount)

        indicateCompletion(success: true)
        return true
    }

    private func postCommand(_ key: CGKeyCode) -> Bool {
        let source = CGEventSource(stateID: .combinedSessionState)
        guard let down = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: false) else { return false }
        down.flags = .maskCommand
        up.flags = .maskCommand
        down.post(tap: .cghidEventTap)
        up.post(tap: .cghidEventTap)
        return true
    }

    private func indicateCompletion(success: Bool) {
        if success {
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .default)
        }
    }
}
#endif
