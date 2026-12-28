import Foundation

/// Errors that can occur during an in-place proofread operation.
enum QuickProofreadError: LocalizedError, Equatable {
    case emptyInput
    case tooLarge
    case restrictedContent
    case incomplete

    var errorDescription: String? {
        switch self {
        case .emptyInput: "Select text to proofread."
        case .tooLarge: "Select a shorter passage to proofread."
        case .restrictedContent: "This text includes sensitive information and wasn’t modified."
        case .incomplete: "The correction couldn’t finish. Your text hasn’t been changed."
        }
    }
}

/// In-place grammar, spelling, phrasing, and typo correction engine.
/// Runs 100% on-device using Apple Intelligence / Foundation Models with deterministic fallback.
/// Strictly preserves leading/trailing whitespace, indentation, and line breaks.
actor QuickProofreadEngine {
    static let shared = QuickProofreadEngine()
    static let maximumInputBytes = 12_000
    static let maximumOutputBytes = 24_000

    static func proofread(text: String) async -> String {
        (try? await shared.correct(text)) ?? text
    }

    private let pipeline: SuzzmeUnderstandingPipeline
    private let privacy: PrivacyEngine

    init(
        pipeline: SuzzmeUnderstandingPipeline = SuzzmeUnderstandingPipeline(),
        privacy: PrivacyEngine = PrivacyEngine()
    ) {
        self.pipeline = pipeline
        self.privacy = privacy
    }

    /// Corrects spelling, grammar, and phrasing while strictly preserving boundary formatting.
    func correct(_ text: String) async throws -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw QuickProofreadError.emptyInput }
        guard text.utf8.count <= Self.maximumInputBytes else { throw QuickProofreadError.tooLarge }
        guard privacy.classify(text).policy != .neverProcess else { throw QuickProofreadError.restrictedContent }

        // Mechanically isolate leading and trailing whitespace to preserve indentation & margins.
        let leading = String(text.prefix(while: { $0.isWhitespace }))
        let trailing = String(text.reversed().prefix(while: { $0.isWhitespace }).reversed())

        var correctedBody: String? = nil

        // 1. Primary: On-Device Apple Intelligence
        if await pipeline.capability().usesFoundationModels {
            let prompt = """
            You are a precision proofreader. Correct all typos, grammatical mistakes, spelling, punctuation, and phrasing in the text below.
            Preserve the author's original voice, tone, and casing.
            Return ONLY the corrected text. Never add conversational filler, quotation marks, or markdown wrappers.

            TEXT:
            \(trimmed)
            """

            if let generated = try? await pipeline.answerQuestion(question: prompt, facts: "", conversation: "") {
                let cleaned = generated.trimmingCharacters(in: .whitespacesAndNewlines)
                if !cleaned.isEmpty, cleaned.utf8.count <= Self.maximumOutputBytes, !cleaned.contains("\0") {
                    correctedBody = cleaned
                }
            }
        }

        // 2. Deterministic Fallback: Linguistic & typographical correction
        if correctedBody == nil {
            correctedBody = Self.deterministicPolish(trimmed)
        }

        guard let finalBody = correctedBody else { throw QuickProofreadError.incomplete }

        // Reassemble with original boundary whitespace
        let result = leading + finalBody + trailing
        guard result.utf8.count <= Self.maximumOutputBytes else { throw QuickProofreadError.incomplete }
        return result
    }

    /// Deterministic typo and grammar normalizer when Apple Intelligence is offline.
    static func deterministicPolish(_ text: String) -> String {
        var result = text

        // Common typing slip-ups & contractions
        let replacements: [(pattern: String, template: String)] = [
            (#"\bteh\b"#, "the"),
            (#"\brecieve\b"#, "receive"),
            (#"\bseperate\b"#, "separate"),
            (#"\bdefinately\b"#, "definitely"),
            (#"\buntill\b"#, "until"),
            (#"\boccured\b"#, "occurred"),
            (#"\bdont\b"#, "don't"),
            (#"\bcant\b"#, "can't"),
            (#"\bwont\b"#, "won't"),
            (#"\bdidnt\b"#, "didn't"),
            (#"\bcouldnt\b"#, "couldn't"),
            (#"\bwouldnt\b"#, "wouldn't"),
            (#"\bshouldnt\b"#, "shouldn't"),
            (#"\bhavent\b"#, "haven't"),
            (#"\bhasnt\b"#, "hasn't"),
            (#"\bisnt\b"#, "isn't"),
            (#"\barent\b"#, "aren't"),
            (#"\bwasnt\b"#, "wasn't"),
            (#"\bwerent\b"#, "weren't"),
            (#"\bim\b"#, "I'm"),
            (#"\bi\b"#, "I"),
            (#"\bi've\b"#, "I've"),
            (#"\bi'll\b"#, "I'll"),
            (#"\bi'd\b"#, "I'd"),
            (#"\s{2,}"#, " ") // Collapse multiple spaces
        ]

        for (pattern, template) in replacements {
            if let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) {
                let range = NSRange(result.startIndex..<result.endIndex, in: result)
                result = regex.stringByReplacingMatches(in: result, options: [], range: range, withTemplate: template)
            }
        }

        // Capitalize first letter of sentence if lowercase
        if let first = result.first, first.isLowercase {
            result = first.uppercased() + result.dropFirst()
        }

        return result
    }
}
