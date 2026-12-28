import Foundation

enum MagicReplyError: LocalizedError, Sendable, Equatable {
    case emptyInput
    case tooLarge
    case restrictedContent
    case generationFailed

    var errorDescription: String? {
        switch self {
        case .emptyInput: "No message context was provided."
        case .tooLarge: "Message context exceeds 12,000 bytes."
        case .restrictedContent: "Suzzme won’t process secret or sensitive credentials."
        case .generationFailed: "Could not draft reply on this device."
        }
    }
}

/// Represents a drafted inline reply ready for in-place insertion into a message or email field.
struct MagicReplyDraft: Sendable, Equatable {
    let text: String
    let usedModel: Bool
    let groundedFactsCount: Int
}

/// On-device engine for contextual Magic Reply drafting.
/// Strictly Apple-native: uses Apple Intelligence Foundation Models with grounded Knowledge Sources
/// (Calendar, Reminders, Granola AI meetings, Notes) and deterministic fallbacks.
/// Zero server proxies, zero data retention, and strict privacy boundaries.
actor MagicReplyEngine {
    private let pipeline: SuzzmeUnderstandingPipeline
    private let privacy: PrivacyEngine

    static let maxInputBytes = 12_000

    init(
        pipeline: SuzzmeUnderstandingPipeline = SuzzmeUnderstandingPipeline(),
        privacy: PrivacyEngine = PrivacyEngine()
    ) {
        self.pipeline = pipeline
        self.privacy = privacy
    }

    /// Generates a natural, contextual reply draft from the incoming message thread and grounded facts.
    func draft(
        incomingContext: String,
        userInstructions: String? = nil,
        groundedFacts: [String] = [],
        userTone: String? = nil
    ) async throws -> MagicReplyDraft {
        let cleanContext = incomingContext.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (userInstructions?.utf8.count ?? 0) <= Self.maxInputBytes else { throw MagicReplyError.tooLarge }
        guard privacy.classify(userInstructions ?? "").policy != .neverProcess else { throw MagicReplyError.restrictedContent }
        guard !cleanContext.isEmpty else {
            return fallbackReply(for: "", instructions: userInstructions ?? "", facts: groundedFacts)
        }

        // 1. Boundary & Privacy Validation
        guard cleanContext.utf8.count <= Self.maxInputBytes else {
            throw MagicReplyError.tooLarge
        }
        guard privacy.classify(cleanContext).policy != .neverProcess else {
            throw MagicReplyError.restrictedContent
        }

        // 2. Format Grounded Evidence
        let factsText = groundedFacts.isEmpty ? "" : groundedFacts.joined(separator: "\n")
        let instructionsText = userInstructions?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        // 3. Prompt Construction for Apple Intelligence
        var prompt = "Draft an authentic, concise, ready-to-send reply to the conversation above."
        if !instructionsText.isEmpty {
            prompt += " User wants to communicate: \(instructionsText)."
        }
        if let tone = userTone, !tone.isEmpty {
            prompt += " Style: \(tone)."
        }
        prompt += " Use the verified facts provided if relevant. Do not include AI pleasantries, quotes, or meta-commentary like 'Here is your reply:'. Output ONLY the message text."

        // 4. Attempt On-Device Apple Intelligence Generation
        if let modelOutput = try? await pipeline.answerQuestion(
            question: prompt,
            facts: factsText,
            conversation: cleanContext
        ), let cleaned = cleanModelOutput(modelOutput), !cleaned.isEmpty {
            return MagicReplyDraft(
                text: cleaned,
                usedModel: true,
                groundedFactsCount: groundedFacts.count
            )
        }

        // 5. Deterministic Grounded Fallback
        return fallbackReply(for: cleanContext, instructions: instructionsText, facts: groundedFacts)
    }

    // MARK: - Output Normalization

    private func cleanModelOutput(_ text: String) -> String? {
        var clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // Strip surrounding quotes if model added them
        if (clean.hasPrefix("\"") && clean.hasSuffix("\"")) || (clean.hasPrefix("“") && clean.hasSuffix("”")) {
            clean = String(clean.dropFirst().dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        // Strip common meta prefixes
        let prefixes = ["reply:", "draft:", "here is a reply:", "here's a draft:", "response:"]
        for prefix in prefixes {
            if clean.lowercased().hasPrefix(prefix) {
                clean = String(clean.dropFirst(prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
                break
            }
        }
        return clean.isEmpty ? nil : clean
    }

    // MARK: - Deterministic Grounded Fallback

    private func fallbackReply(
        for context: String,
        instructions: String,
        facts: [String]
    ) -> MagicReplyDraft {
        let lower = context.lowercased()
        let instLower = instructions.lowercased()

        // If user gave explicit directive like "say yes" or "decline"
        if instLower.contains("say yes") || instLower.contains("accept") || instLower.contains("agree") {
            let note = facts.first.map { " (\($0))" } ?? ""
            return MagicReplyDraft(text: "Sounds great! That works for me\(note). Looking forward to it.", usedModel: false, groundedFactsCount: facts.count)
        }
        if instLower.contains("decline") || instLower.contains("cannot") || instLower.contains("busy") {
            return MagicReplyDraft(text: "Thanks for checking in! Unfortunately I won't be able to make that work, but let's connect soon.", usedModel: false, groundedFactsCount: facts.count)
        }

        // Scheduling / Meeting request inquiry
        let isMeetingInquiry = lower.contains("free") || lower.contains("available") || lower.contains("time")
            || lower.contains("meet") || lower.contains("coffee") || lower.contains("call") || lower.contains("sync")

        if isMeetingInquiry {
            let hasConflict = facts.contains { fact in
                let fLower = fact.lowercased()
                return (fLower.contains("conflict") && !fLower.contains("no conflict")) || (fLower.contains("busy") && !fLower.contains("not busy"))
            }
            if hasConflict {
                return MagicReplyDraft(
                    text: "Thanks for reaching out! I have a scheduling conflict at that time, but could we connect an hour later or tomorrow instead?",
                    usedModel: false,
                    groundedFactsCount: facts.count
                )
            } else {
                return MagicReplyDraft(
                    text: "Thanks for reaching out! Let me check what time works for me and get back to you.",
                    usedModel: false,
                    groundedFactsCount: facts.count
                )
            }
        }

        // Project / Status update inquiry
        let isStatusInquiry = lower.contains("update") || lower.contains("status") || lower.contains("progress") || lower.contains("review")
        if isStatusInquiry {
            if let relevantFact = facts.first {
                return MagicReplyDraft(
                    text: "Hi! Here’s the latest update I have. \(relevantFact)",
                    usedModel: false,
                    groundedFactsCount: facts.count
                )
            }
            return MagicReplyDraft(
                text: "Thanks for checking in. I’ll review the latest details and get back to you.",
                usedModel: false,
                groundedFactsCount: facts.count
            )
        }

        // General friendly acknowledgment
        return MagicReplyDraft(
            text: "Thanks for following up! Received and noted — looking into this now and will follow up shortly.",
            usedModel: false,
            groundedFactsCount: facts.count
        )
    }
}
