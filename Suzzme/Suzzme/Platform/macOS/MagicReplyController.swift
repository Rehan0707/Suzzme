#if os(macOS)
import AppKit
import ApplicationServices
import Observation

/// In-place Magic Reply controller for macOS.
/// Bound to ⌘⇧R (Command-Shift-R) shortcut to draft contextual replies directly into any reply field.
/// Gathers visible thread/message context, consults grounded Knowledge Sources, drafts an authentic reply on-device,
/// and pastes it as an unsent draft without overwriting the user's clipboard.
@MainActor
@Observable
final class MagicReplyController {
    static let shared = MagicReplyController()

    /// Hook for AppEnvironment to supply grounded facts from Calendar, Granola meetings, and Notes.
    nonisolated(unsafe) static var knowledgeFactProvider: (@Sendable (String) async -> [String])? = nil

    private(set) var isDrafting = false
    private(set) var lastDraft: String? = nil
    private(set) var lastError: String? = nil
    private(set) var lastFactsCount = 0

    private let engine: MagicReplyEngine

    init(engine: MagicReplyEngine = MagicReplyEngine()) {
        self.engine = engine
    }

    /// Triggers in-place Magic Reply in the active frontmost application.
    @discardableResult
    func triggerMagicReply(preference: String = "") async -> Bool {
        guard !isDrafting else { return false }

        // Accessibility check
        guard AXIsProcessTrusted() else {
            let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
            _ = AXIsProcessTrustedWithOptions(options)
            lastError = "Accessibility permission required for Magic Reply."
            return false
        }

        isDrafting = true
        lastError = nil
        defer { isDrafting = false }

        // 1. Extract context and user instructions from the focused element / thread
        lastDraft = nil
        guard let target = safeFocusedElement() else {
            lastError = "Focus a non-secure reply field first."
            return false
        }
        let (context, userInstruction) = extractContext(from: target)
        guard !context.isEmpty || userInstruction != nil else {
            lastError = "Select a message or enter writing instructions first."
            return false
        }

        // 2. Query grounded knowledge sources
        var groundedFacts: [String] = []
        if let factProvider = Self.knowledgeFactProvider {
            groundedFacts = await factProvider(context.isEmpty ? (userInstruction ?? "") : context)
        }
        lastFactsCount = groundedFacts.count

        let tone = UserDefaults.standard.string(forKey: "suzzme.reply.tone") ?? "Natural"
        let length = UserDefaults.standard.string(forKey: "suzzme.reply.length") ?? "Short"
        let style = "\(tone), \(length.lowercased())"
        let approved: String
        while true {
            // 3. Draft reply via on-device MagicReplyEngine
            let draft: MagicReplyDraft
            do {
                draft = try await engine.draft(
                    incomingContext: context.isEmpty ? (userInstruction ?? "Respond politely to the conversation.") : context,
                    userInstructions: userInstruction,
                    groundedFacts: groundedFacts,
                    userTone: preference.isEmpty ? style : preference
                )
            } catch {
                lastError = "Couldn’t draft reply on this device."
                return false
            }

            guard !draft.text.isEmpty else {
                lastError = "Generated draft was empty."
                return false
            }
            guard !Task.isCancelled, let current = safeFocusedElement(), CFEqual(current, target) else {
                lastError = "Focus changed. Nothing was inserted."
                return false
            }
            let review = NSAlert()
            review.messageText = "Review Magic Reply"
            review.informativeText = "Context · " + String((context.isEmpty ? userInstruction ?? "" : context).prefix(160)) + "\n\nReview and edit before use. You send it yourself."
            let editor = NSTextView(frame: NSRect(x: 0, y: 0, width: 420, height: 160))
            editor.isRichText = false
            editor.font = .preferredFont(forTextStyle: .body)
            editor.string = draft.text
            editor.setAccessibilityLabel("Reply draft")
            let scroll = NSScrollView(frame: editor.frame)
            scroll.hasVerticalScroller = true
            scroll.documentView = editor
            review.accessoryView = scroll
            review.addButton(withTitle: "Copy")
            review.addButton(withTitle: "Insert")
            review.addButton(withTitle: "Regenerate")
            review.addButton(withTitle: "Cancel").keyEquivalent = "\u{1b}"
            let choice = review.runModal()
            if choice == .alertThirdButtonReturn { continue }
            approved = editor.string.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !Task.isCancelled, !approved.isEmpty else { return false }
            if choice == .alertFirstButtonReturn {
                NSPasteboard.general.clearContents()
                return NSPasteboard.general.setString(approved, forType: .string)
            }
            guard choice == .alertSecondButtonReturn else { return false }
            break
        }
        guard let destination = safeFocusedElement(), CFEqual(destination, target),
              extractContext(from: destination) == (context, userInstruction) else {
            lastError = "The reply field changed. Nothing was inserted."
            return false
        }
        lastDraft = approved

        // 4. Capture current clipboard for non-destructive restoration
        guard let snapshot = ProofreadClipboardSnapshot.capture() else {
            lastError = "Couldn’t safely capture clipboard."
            return false
        }

        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        guard pasteboard.setString(approved, forType: .string) else {
            snapshot.restore(ifOwned: pasteboard.changeCount)
            return false
        }
        let pasteChangeCount = pasteboard.changeCount

        // 5. Post ⌘V to insert draft into the focused field
        guard postCommand(9) else { // 9 = kVK_ANSI_V
            snapshot.restore(ifOwned: pasteChangeCount)
            lastError = "Failed to paste draft into field."
            return false
        }

        // 6. Allow target app a moment to consume the paste event, then restore clipboard
        try? await Task.sleep(for: .milliseconds(300))
        snapshot.restore(ifOwned: pasteChangeCount)

        indicateCompletion(success: true)
        return true
    }

    // MARK: - Accessibility Context Extraction

    private func safeFocusedElement() -> AXUIElement? {
        let systemWide = AXUIElementCreateSystemWide()
        var focusedElementRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(systemWide, kAXFocusedUIElementAttribute as CFString, &focusedElementRef) == .success,
              let focusedElementRef, CFGetTypeID(focusedElementRef) == AXUIElementGetTypeID() else {
            return nil
        }
        let focusedElement = focusedElementRef as! AXUIElement
        var role: CFTypeRef?
        guard AXUIElementCopyAttributeValue(focusedElement, kAXRoleAttribute as CFString, &role) == .success,
              let roleName = role as? String,
              ["AXTextField", "AXTextArea", "AXComboBox", "AXWebArea"].contains(roleName) else { return nil }

        // 1. Security Check: Never read or paste into secure text fields
        var subroleRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(focusedElement, kAXSubroleAttribute as CFString, &subroleRef) == .success,
           let subrole = subroleRef as? String, subrole == (kAXSecureTextFieldSubrole as String) {
            return nil
        }

        return focusedElement
    }

    private func extractContext(from focusedElement: AXUIElement) -> (context: String, instruction: String?) {
        // 2. Check if user selected text in the thread
        var selectedTextRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(focusedElement, kAXSelectedTextAttribute as CFString, &selectedTextRef) == .success,
           let selected = selectedTextRef as? String, !selected.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return (String(selected.prefix(3000)), nil)
        }

        // 3. Check if user typed guidance into the field
        var valueRef: CFTypeRef?
        var userInstruction: String? = nil
        if AXUIElementCopyAttributeValue(focusedElement, kAXValueAttribute as CFString, &valueRef) == .success,
           let val = valueRef as? String, !val.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            userInstruction = String(val.trimmingCharacters(in: .whitespacesAndNewlines).prefix(1000))
        }

        // 4. Walk up parent hierarchy to extract surrounding conversation text
        var conversationPieces: [String] = []
        var current: AXUIElement? = focusedElement
        for _ in 0..<3 {
            guard let elem = current else { break }
            var parentRef: CFTypeRef?
            guard AXUIElementCopyAttributeValue(elem, kAXParentAttribute as CFString, &parentRef) == .success,
                  let parentRef, CFGetTypeID(parentRef) == AXUIElementGetTypeID() else { break }
            let parent = parentRef as! AXUIElement
            current = parent

            var childrenRef: CFTypeRef?
            if AXUIElementCopyAttributeValue(parent, kAXChildrenAttribute as CFString, &childrenRef) == .success,
               let children = childrenRef as? [AXUIElement] {
                for child in children.prefix(10) {
                    if child == focusedElement { continue }
                    var role: CFTypeRef?
                    guard AXUIElementCopyAttributeValue(child, kAXRoleAttribute as CFString, &role) == .success,
                          role as? String == kAXStaticTextRole as String else { continue }
                    var childVal: CFTypeRef?
                    if AXUIElementCopyAttributeValue(child, kAXValueAttribute as CFString, &childVal) == .success,
                       let str = childVal as? String, !str.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, str.count < 3000 {
                        conversationPieces.append(str.trimmingCharacters(in: .whitespacesAndNewlines))
                    } else if AXUIElementCopyAttributeValue(child, kAXTitleAttribute as CFString, &childVal) == .success,
                              let str = childVal as? String, !str.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, str.count < 3000 {
                        conversationPieces.append(str.trimmingCharacters(in: .whitespacesAndNewlines))
                    }
                }
            }
            if !conversationPieces.isEmpty { break }
        }

        let combined = conversationPieces.joined(separator: "\n").prefix(3000)
        return (String(combined), userInstruction)
    }

    // MARK: - Synthetic Event & Haptics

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
