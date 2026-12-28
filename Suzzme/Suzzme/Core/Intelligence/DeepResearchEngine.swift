import Foundation

/// The decomposed multi-domain query breakdown.
struct DeepResearchDecomposedQuery: Sendable, Equatable {
    let originalQuery: String
    let domains: Set<DeepResearchSourceType>
    let searchTerms: [String]
}

/// The synthesized research result containing the final answer and structured citations.
struct DeepResearchResult: Sendable, Equatable {
    let question: String
    let answer: String
    let citations: [DeepResearchCitation]
    let usedModel: Bool
}

/// Multi-Hop Deep Research Engine that decomposes cross-domain questions,
/// retrieves grounded evidence from Markdown notes/vaults, calendars, reminders,
/// and long-term memory, and synthesizes answers with verified bracketed citations.
actor DeepResearchEngine {
    private let pipeline: SuzzmeUnderstandingPipeline
    private let privacy: PrivacyEngine

    init(
        pipeline: SuzzmeUnderstandingPipeline = SuzzmeUnderstandingPipeline(),
        privacy: PrivacyEngine = PrivacyEngine()
    ) {
        self.pipeline = pipeline
        self.privacy = privacy
    }

    // MARK: - Query Classification & Decomposition

    /// Determines whether a user question is a multi-hop deep research request.
    static func isDeepResearchQuery(_ text: String) -> Bool {
        let lower = text.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)

        let explicitTriggers = [
            "deep research", "cross reference", "cross-reference",
            "cross reference notes", "compare notes with", "compare my notes with",
            "synthesize", "multi-hop", "investigate", "research what"
        ]
        if explicitTriggers.contains(where: { lower.contains($0) }) {
            return true
        }

        let mentionsNotes = lower.contains("note") || lower.contains("notes") || lower.contains("vault") || lower.contains("obsidian") || lower.contains("document")
        let mentionsMeetings = lower.contains("meeting") || lower.contains("granola") || lower.contains("transcript") || lower.contains("sync") || lower.contains("standup") || lower.contains("takeaways")
        let mentionsComms = lower.contains("message") || lower.contains("imessage") || lower.contains("text") || lower.contains("whatsapp") || lower.contains("chat") || lower.contains("email") || lower.contains("mail") || lower.contains("gmail")
        let mentionsScheduleOrTasks = lower.contains("calendar") || lower.contains("schedule") || lower.contains("conflict") || lower.contains("reminder") || lower.contains("task") || lower.contains("todo")
        let mentionsMemory = lower.contains("memory") || lower.contains("remember") || lower.contains("preference") || lower.contains("who is")

        let domainsMentioned = [mentionsNotes, mentionsMeetings, mentionsComms, mentionsScheduleOrTasks, mentionsMemory].filter { $0 }.count
        return domainsMentioned >= 2 || (mentionsNotes && (mentionsScheduleOrTasks || mentionsMemory || mentionsMeetings || mentionsComms))
    }

    /// Decomposes a multi-part query into target domains and search terms.
    static func decompose(query: String) -> DeepResearchDecomposedQuery {
        let lower = query.lowercased()
        var domains: Set<DeepResearchSourceType> = []

        if lower.contains("note") || lower.contains("notes") || lower.contains("vault") || lower.contains("obsidian") || lower.contains("document") || lower.contains("research") {
            domains.insert(.note)
        }
        if lower.contains("meeting") || lower.contains("granola") || lower.contains("transcript") || lower.contains("sync") || lower.contains("standup") || lower.contains("takeaway") {
            domains.insert(.meeting)
        }
        if lower.contains("message") || lower.contains("imessage") || lower.contains("text") || lower.contains("whatsapp") || lower.contains("chat") || lower.contains("said") {
            domains.insert(.communication)
        }
        if lower.contains("email") || lower.contains("mail") || lower.contains("gmail") || lower.contains("inbox") || lower.contains("sent") {
            domains.insert(.mail)
        }
        if lower.contains("calendar") || lower.contains("schedule") || lower.contains("event") || lower.contains("conflict") || lower.contains("tomorrow") || lower.contains("today") || lower.contains("next week") {
            domains.insert(.calendar)
        }
        if lower.contains("reminder") || lower.contains("task") || lower.contains("todo") || lower.contains("to-do") || lower.contains("due") {
            domains.insert(.reminder)
        }
        if lower.contains("memory") || lower.contains("remember") || lower.contains("preference") || lower.contains("who is") || lower.contains("collaborator") || lower.contains("manager") {
            domains.insert(.memory)
        }

        if domains.isEmpty {
            domains = [.note, .meeting, .communication, .mail, .calendar, .reminder, .memory]
        }

        let stopwords = Set([
            "what", "did", "we", "plan", "for", "in", "my", "and", "the", "a", "an",
            "is", "are", "do", "does", "any", "with", "it", "to", "on", "of", "about",
            "deep", "research", "check", "if", "there", "have", "has", "me", "our",
            "notes", "note", "calendar", "reminders", "reminder", "vault", "obsidian",
            "meeting", "messages", "email"
        ])
        let words = lower.components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { $0.count > 2 && !stopwords.contains($0) }

        return DeepResearchDecomposedQuery(originalQuery: query, domains: domains, searchTerms: words)
    }

    // MARK: - Research Execution

    /// Executes multi-hop deep research over the provided notes, context items, memory records, and information events.
    func research(
        query: String,
        notes: [LocalKnowledgeNote] = [],
        contextItems: [SuzzmeContextItem] = [],
        memories: [SuzzmeMemoryRecord] = [],
        informationEvents: [InformationEvent] = []
    ) async throws -> DeepResearchResult {
        let decomposition = Self.decompose(query: query)
        var candidateItems: [(type: DeepResearchSourceType, title: String, text: String)] = []

        // 1. Gather note evidence
        if (decomposition.domains.contains(.note) || decomposition.domains.isEmpty) && !notes.isEmpty {
            let matchedNotes = LocalKnowledgeEngine.retrieve(query, from: notes)
            for note in matchedNotes.prefix(2) {
                let noteText = note.excerpts.prefix(2).joined(separator: " ")
                if !noteText.isEmpty && privacy.classify(noteText).sensitivity < .sensitive {
                    candidateItems.append((.note, note.title, String(noteText.prefix(300))))
                }
            }
        }

        // 2. Gather calendar and reminder context items
        for item in contextItems {
            let source = item.metadata["source"] ?? item.sourceIdentifier
            let isCalendar = source == "calendar" || item.intent == .event
            let isReminder = source == "reminders" || item.intent == .task

            if isCalendar && (decomposition.domains.contains(.calendar) || decomposition.domains.isEmpty) {
                if matchesAnyTerm(text: item.content, terms: decomposition.searchTerms) || decomposition.searchTerms.isEmpty {
                    if privacy.classify(item.content).sensitivity < .sensitive {
                        let title = item.metadata["title"] ?? item.content
                        candidateItems.append((.calendar, title, String(item.content.prefix(300))))
                    }
                }
            } else if isReminder && (decomposition.domains.contains(.reminder) || decomposition.domains.isEmpty) {
                if matchesAnyTerm(text: item.content, terms: decomposition.searchTerms) || decomposition.searchTerms.isEmpty {
                    if privacy.classify(item.content).sensitivity < .sensitive {
                        candidateItems.append((.reminder, item.content, String(item.content.prefix(300))))
                    }
                }
            }
        }

        // 3. Gather long-term memory facts
        if decomposition.domains.contains(.memory) || decomposition.domains.isEmpty {
            for memory in memories {
                let combined = "\(memory.name) \(memory.detail)"
                if matchesAnyTerm(text: combined, terms: decomposition.searchTerms) || decomposition.searchTerms.isEmpty {
                    if privacy.classify(combined).sensitivity < .sensitive {
                        candidateItems.append((.memory, memory.name, String(memory.detail.prefix(300))))
                    }
                }
            }
        }

        // 4. Gather meetings, messages, and email from information events
        for event in informationEvents {
            let combined = event.title + " " + event.location + " " + event.entities.joined(separator: " ")
            let matches = matchesAnyTerm(text: combined, terms: decomposition.searchTerms) || decomposition.searchTerms.isEmpty
            guard matches, privacy.classify(combined).sensitivity < .sensitive else { continue }

            if event.source == .granola && (decomposition.domains.contains(.meeting) || decomposition.domains.isEmpty) {
                candidateItems.append((.meeting, event.title, String(combined.prefix(300))))
            } else if (event.source == .messages || event.source == .whatsapp) && (decomposition.domains.contains(.communication) || decomposition.domains.isEmpty) {
                let channel = event.source == .whatsapp ? "WhatsApp" : "iMessage"
                candidateItems.append((.communication, "\(channel): \(event.title)", String(combined.prefix(300))))
            } else if (event.source == .gmail || event.source == .mail) && (decomposition.domains.contains(.mail) || decomposition.domains.isEmpty) {
                let provider = event.source == .gmail ? "Gmail" : "Mail"
                candidateItems.append((.mail, "\(provider): \(event.title)", String(combined.prefix(300))))
            } else if event.source == .calendar && (decomposition.domains.contains(.calendar) || decomposition.domains.isEmpty) {
                candidateItems.append((.calendar, event.title, String(combined.prefix(300))))
            } else if event.source == .reminders && (decomposition.domains.contains(.reminder) || decomposition.domains.isEmpty) {
                candidateItems.append((.reminder, event.title, String(combined.prefix(300))))
            }
        }

        // Deduplicate and cap to 6 high-confidence items
        var seenTexts = Set<String>()
        var uniqueCandidates: [(type: DeepResearchSourceType, title: String, text: String)] = []
        for candidate in candidateItems {
            if seenTexts.insert(candidate.text).inserted {
                uniqueCandidates.append(candidate)
            }
            if uniqueCandidates.count >= 6 { break }
        }

        // If no evidence found across all domains
        guard !uniqueCandidates.isEmpty else {
            return DeepResearchResult(
                question: query,
                answer: "I couldn’t find matching evidence in your notes, schedule, or memory for that research query.",
                citations: [],
                usedModel: false
            )
        }

        // Build numbered citations
        var citations: [DeepResearchCitation] = []
        var evidenceBlocks: [String] = []

        for (index, candidate) in uniqueCandidates.enumerated() {
            let citationID = index + 1
            let citation = DeepResearchCitation(
                id: citationID,
                sourceTitle: candidate.title,
                sourceType: candidate.type,
                excerpt: candidate.text
            )
            citations.append(citation)
            evidenceBlocks.append("[\(citationID)] \(candidate.type.rawValue): \(candidate.title)\n\(candidate.text)")
        }

        let evidenceBundle = evidenceBlocks.joined(separator: "\n\n")

        // 4. Synthesize answer with citations using Apple Intelligence if available
        if let reply = try? await pipeline.answerKnowledge(question: query, evidence: evidenceBundle) {
            let validSourceNumbers = Set(reply.sourceNumbers.filter { (1...citations.count).contains($0) })
            let filteredCitations = validSourceNumbers.isEmpty ? citations : citations.filter { validSourceNumbers.contains($0.id) }
            let trimmedAnswer = reply.answer.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedAnswer.isEmpty && privacy.classify(trimmedAnswer).sensitivity < .sensitive {
                return DeepResearchResult(
                    question: query,
                    answer: trimmedAnswer,
                    citations: filteredCitations,
                    usedModel: true
                )
            }
        }

        // Deterministic Grounded Fallback: Synthesize concise bulleted answer with bracketed citations
        var bulletPoints: [String] = []
        for citation in citations {
            bulletPoints.append("• [\(citation.id)] \(citation.sourceType.rawValue) (\(citation.sourceTitle)): \(citation.excerpt)")
        }
        let fallbackAnswer = "Based on your verified sources:\n" + bulletPoints.joined(separator: "\n")

        return DeepResearchResult(
            question: query,
            answer: fallbackAnswer,
            citations: citations,
            usedModel: false
        )
    }

    private func matchesAnyTerm(text: String, terms: [String]) -> Bool {
        guard !terms.isEmpty else { return true }
        let lower = text.lowercased()
        return terms.contains { lower.contains($0) }
    }
}
