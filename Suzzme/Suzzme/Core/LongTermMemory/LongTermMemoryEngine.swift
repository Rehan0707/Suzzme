import Foundation

struct LongTermMemoryEngine: Sendable {
    enum Command: Sendable { case remember(type: SuzzmeMemoryType, name: String, detail: String), preference(name: String, slot: SuzzmeMemorySemanticSlot?), temporal(place: String), relate(person: String, project: String), forgetRelationship(person: String, project: String), bulkForget(project: String), forget(query: String), retrieve(query: String), none }
    func command(for text: String) -> Command {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = value.lowercased()
        if lower.hasPrefix("forget ") {
            let query = String(value.dropFirst(7)).trimmingCharacters(in: .whitespacesAndNewlines)
            if let range = query.range(of: "everything about project ", options: [.caseInsensitive]) { return .bulkForget(project: String(query[range.upperBound...]).trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters))) }
            if let match = query.range(of: " helps with ", options: [.caseInsensitive]) { return .forgetRelationship(person: String(query[..<match.lowerBound]).trimmingCharacters(in: .whitespaces), project: String(query[match.upperBound...]).trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters))) }
            return .forget(query: query)
        }
        if lower.contains("prefer ") && lower.contains("meeting") {
            let name = lower.contains("afternoon") ? "afternoon" : lower.contains("morning") ? "morning" : value
            return .preference(name: name, slot: .meetingTimePreference)
        }
        if lower.hasPrefix("i prefer ") || lower.hasPrefix("i actually prefer ") {
            guard let range = value.range(of: "prefer ", options: [.caseInsensitive]) else { return .none }
            return .preference(name: clean(String(value[range.upperBound...])), slot: nil)
        }
        if lower.hasPrefix("i like ") { return .preference(name: String(value.dropFirst(7)).trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters)), slot: nil) }
        guard lower.hasPrefix("remember ") else { return lower.contains("what do you remember") || lower.contains("my main project") || lower.contains("who is helping") || lower.contains("what project is") ? .retrieve(query: value) : .none }
        guard !lower.contains("password") && !lower.contains("otp") && !lower.contains("api key") && !lower.contains("access token") && !lower.contains("bearer token") && !lower.contains("verification code") else { return .none }
        var body = String(value.dropFirst(9)).trimmingCharacters(in: .whitespacesAndNewlines)
        if body.lowercased().hasPrefix("that ") { body.removeFirst(5) }
        if let range = body.range(of: "my project is called ", options: [.caseInsensitive]) { return .remember(type: .project, name: clean(String(body[range.upperBound...])), detail: "Your project") }
        if let range = body.range(of: "my project is ", options: [.caseInsensitive]) { return .remember(type: .project, name: clean(String(body[range.upperBound...])), detail: "Your project") }
        if let range = body.range(of: "my main project is ", options: [.caseInsensitive]) { return .remember(type: .project, name: clean(String(body[range.upperBound...]).replacingOccurrences(of: "now ", with: "", options: [.caseInsensitive])), detail: "Your main project") }
        if body.lowercased().contains("staying in "),
           body.lowercased().contains("this weekend"),
           let range = body.range(of: "staying in ", options: [.caseInsensitive]) {
            let place = String(body[range.upperBound...]).replacingOccurrences(of: " this weekend", with: "", options: [.caseInsensitive])
            return .temporal(place: clean(place))
        }
        if let match = body.range(of: " is helping me build ", options: [.caseInsensitive]) { return .relate(person: String(body[..<match.lowerBound]).trimmingCharacters(in: .whitespaces), project: String(body[match.upperBound...]).trimmingCharacters(in: .whitespaces)) }
        if let range = body.range(of: "prefer ", options: [.caseInsensitive]) { return .preference(name: String(body[range.upperBound...]).trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters)), slot: nil) }
        return .none
    }

    private func clean(_ value: String) -> String {
        value.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters))
    }
    func relevantMemories(_ memories: [SuzzmeMemoryRecord], query: String) -> [SuzzmeMemoryRecord] {
        let terms = Set(StoredSuzzmeMemory.normalize(query).split(separator: " ").map(String.init))
        return memories.filter { memory in terms.contains(memory.normalizedName) || terms.contains(where: { memory.detail.lowercased().contains($0) }) }.prefix(6).map { $0 }
    }
}

/// Asynchronously and defensibly extracts durable personal facts from user conversation exchanges.
/// Follows the defensive design of OpenJarvis FactExtractor: runs in the background, rejects sensitive
/// tokens through PrivacyEngine, and degrades to an empty result on any unexpected condition.
struct PassiveFactDistiller: Sendable {
    private let privacy: PrivacyEngine

    init(privacy: PrivacyEngine = PrivacyEngine()) {
        self.privacy = privacy
    }

    /// Distills durable facts from a single user/assistant conversation turn.
    /// This method is defensive and never throws.
    func distill(userText: String, assistantText: String = "") -> [SuzzmeDistilledFact] {
        let trimmed = userText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        // Privacy Gate: Never process secrets, OTPs, passwords, or high-risk identifiers.
        guard privacy.classify(trimmed).policy != .neverProcess else { return [] }

        // Trivial Input Gate: Skip common acknowledgments and non-informative conversational fillers.
        guard !isTrivialExchange(trimmed) else { return [] }

        var results: [SuzzmeDistilledFact] = []
        var seenNames: Set<String> = []

        // Extract candidate facts using deterministic linguistic pattern matching.
        let candidates = extractHeuristicFacts(from: trimmed)

        for candidate in candidates {
            let normalized = candidate.name.lowercased()
            guard !normalized.isEmpty, normalized.count >= 2, normalized.count <= 120 else { continue }
            guard candidate.detail.count <= 300 else { continue }
            guard !seenNames.contains(normalized) else { continue }

            // Validate that the extracted fact itself contains no restricted or sensitive information.
            guard privacy.classify("\(candidate.name) \(candidate.detail)").policy != .neverProcess else { continue }

            seenNames.insert(normalized)
            results.append(candidate)

            // Cap at 3 durable facts per exchange to avoid context bloat.
            if results.count >= 3 { break }
        }

        return results
    }

    private func isTrivialExchange(_ text: String) -> Bool {
        let lower = text.lowercased().trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters))
        let trivialSet: Set<String> = [
            "yes", "no", "yeah", "yep", "nope", "ok", "okay", "sure", "thanks", "thank you",
            "hello", "hi", "hey", "good morning", "good evening", "bye", "goodbye",
            "cancel", "stop", "what can you do", "help"
        ]
        return trivialSet.contains(lower) || lower.count < 3
    }

    private func extractHeuristicFacts(from text: String) -> [SuzzmeDistilledFact] {
        var facts: [SuzzmeDistilledFact] = []
        let lower = text.lowercased()

        // 1. Meeting time preferences (Semantic Slot: meetingTimePreference)
        if lower.contains("prefer ") && lower.contains("meeting") {
            let isAfternoon = lower.contains("afternoon")
            let isMorning = lower.contains("morning")
            if isAfternoon {
                facts.append(.init(
                    type: .preference,
                    name: "afternoon",
                    detail: "Prefers afternoon meetings",
                    semanticSlot: .meetingTimePreference,
                    confidence: 0.90
                ))
            } else if isMorning {
                facts.append(.init(
                    type: .preference,
                    name: "morning",
                    detail: "Prefers morning meetings",
                    semanticSlot: .meetingTimePreference,
                    confidence: 0.90
                ))
            }
        }

        // 2. Main Project / Project affiliation
        if let match = matchPattern(#"(?:my main project is now|my main project is|i am working on|i'm working on|i am currently building|my project is called|my project is)\s+([A-Za-z0-9_\-\s]{2,50})"#, in: text) {
            let projectName = cleanEntity(match)
            if !projectName.isEmpty && !isCommonStopword(projectName) {
                let isMain = lower.contains("main project")
                facts.append(.init(
                    type: .project,
                    name: projectName,
                    detail: isMain ? "Your main project" : "Project: \(projectName)",
                    semanticSlot: isMain ? .mainProject : nil,
                    confidence: 0.90
                ))
            }
        }

        // 3. General Preferences: "I prefer X", "I usually drink/eat/use X", "I like X", "I love X", "I don't like X"
        if let match = matchPattern(#"(?:i usually prefer|i actually prefer|i prefer)\s+([A-Za-z0-9_\-\s]{2,50})"#, in: text) {
            let pref = cleanEntity(match)
            if !pref.isEmpty && !pref.lowercased().contains("meeting") && !isCommonStopword(pref) {
                facts.append(.init(type: .preference, name: pref, detail: "Prefers \(pref)", confidence: 0.85))
            }
        } else if let match = matchPattern(#"(?:i usually drink|i usually eat|i usually use)\s+([A-Za-z0-9_\-\s]{2,40})"#, in: text) {
            let habit = cleanEntity(match)
            if !habit.isEmpty && !isCommonStopword(habit) {
                facts.append(.init(type: .preference, name: habit, detail: "Habitual preference: \(habit)", confidence: 0.85))
            }
        } else if let match = matchPattern(#"(?:i don't like|i dislike|i hate)\s+([A-Za-z0-9_\-\s]{2,40})"#, in: text) {
            let dislike = cleanEntity(match)
            if !dislike.isEmpty && !isCommonStopword(dislike) {
                facts.append(.init(type: .preference, name: dislike, detail: "Dislikes \(dislike)", confidence: 0.85))
            }
        }

        // 4. Dietary & Medical Constraints: "I am allergic to X", "I don't eat X", "I am vegan/vegetarian"
        if let match = matchPattern(#"(?:i am allergic to|i'm allergic to)\s+([A-Za-z0-9_\-\s]{2,40})"#, in: text) {
            let allergen = cleanEntity(match)
            if !allergen.isEmpty && !isCommonStopword(allergen) {
                facts.append(.init(type: .preference, name: "\(allergen) allergy", detail: "Allergic to \(allergen)", confidence: 0.95))
            }
        } else if lower.contains("i am vegan") || lower.contains("i'm vegan") {
            facts.append(.init(type: .preference, name: "vegan", detail: "Follows a vegan diet", confidence: 0.95))
        } else if lower.contains("i am vegetarian") || lower.contains("i'm vegetarian") {
            facts.append(.init(type: .preference, name: "vegetarian", detail: "Follows a vegetarian diet", confidence: 0.95))
        }

        // 5. People & Roles: "My manager is X", "My colleague is X", "My doctor is X", "I work with X"
        if let match = matchPattern(#"(?:my manager is|my boss is)\s+([A-Z][a-z]+(?:\s+[A-Z][a-z]+)?)"#, in: text) {
            let person = cleanEntity(match)
            if !person.isEmpty {
                facts.append(.init(type: .person, name: person, detail: "Manager at work", confidence: 0.90))
            }
        } else if let match = matchPattern(#"(?:my colleague is|my coworker is|i work closely with)\s+([A-Z][a-z]+(?:\s+[A-Z][a-z]+)?)"#, in: text) {
            let person = cleanEntity(match)
            if !person.isEmpty {
                facts.append(.init(type: .person, name: person, detail: "Colleague at work", confidence: 0.85))
            }
        } else if let match = matchPattern(#"(?:my doctor is)\s+([A-Za-z0-9_\-\.\s]{2,40})"#, in: text) {
            let person = cleanEntity(match)
            if !person.isEmpty {
                facts.append(.init(type: .person, name: person, detail: "Personal doctor", confidence: 0.90))
            }
        }

        // 6. Residence & Location: "I live in X", "I am based in X", "I moved to X"
        if let match = matchPattern(#"(?:i live in|i am based in|i'm based in|i moved to)\s+([A-Z][a-z]+(?:\s+[A-Z][a-z]+)?)"#, in: text) {
            let city = cleanEntity(match)
            if !city.isEmpty && !isCommonStopword(city) {
                facts.append(.init(type: .place, name: city, detail: "Based in \(city)", confidence: 0.85))
            }
        }

        return facts
    }

    private func cleanEntity(_ raw: String) -> String {
        var value = raw.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters))
        if let range = value.range(of: #"\s+(?:with|for|at|on|because|since|when|over|instead of|and also|so|please|right now|right|now|currently|this year|today)\b.*$"#, options: [.regularExpression, .caseInsensitive]) {
            value = String(value[..<range.lowerBound])
        }
        return value.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters))
    }

    private func isCommonStopword(_ word: String) -> Bool {
        let stop: Set<String> = [
            "it", "this", "that", "something", "anything", "nothing", "a lot", "there", "here",
            "today", "tomorrow", "yesterday", "now", "them", "some", "the", "a", "an"
        ]
        return stop.contains(word.lowercased())
    }

    private func matchPattern(_ pattern: String, in text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        guard let match = regex.firstMatch(in: text, options: [], range: range),
              match.numberOfRanges > 1 else { return nil }
        guard let swiftRange = Range(match.range(at: 1), in: text) else { return nil }
        return String(text[swiftRange])
    }
}
