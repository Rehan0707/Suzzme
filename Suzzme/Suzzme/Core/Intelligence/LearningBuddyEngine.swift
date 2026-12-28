import Foundation
import Contacts

// MARK: - Action Categories & Priorities

enum LearningBuddyActionCategory: String, Codable, Sendable, CaseIterable {
    case replyMessage = "Reply"
    case followUp = "Follow-up"
    case reviewDocument = "Review"
    case calendarBlock = "Focus Time"
    case createReminder = "Task"

    var symbol: String {
        switch self {
        case .replyMessage: "arrowshape.turn.up.left.fill"
        case .followUp: "person.crop.circle.badge.clock"
        case .reviewDocument: "doc.text.magnifyingglass"
        case .calendarBlock: "calendar.badge.clock"
        case .createReminder: "checklist"
        }
    }
}

enum LearningBuddyPriority: String, Codable, Sendable, Comparable {
    case urgent = "Urgent"
    case high = "High"
    case normal = "Normal"

    static func < (lhs: LearningBuddyPriority, rhs: LearningBuddyPriority) -> Bool {
        lhs.sortOrder < rhs.sortOrder
    }

    private var sortOrder: Int {
        switch self {
        case .urgent: 0
        case .high: 1
        case .normal: 2
        }
    }
}

// MARK: - Core Data Models

/// An insight distilled from user communication and productivity sources.
/// Captures collaborator, workstream/topic, pending ask, communication style,
/// and source provenance so Suzzme "understands how things work".
struct LearnedSourceInsight: Identifiable, Codable, Sendable, Equatable {
    let id: UUID
    let source: InformationSourceID
    let sourceTitle: String
    let collaborator: String?
    let topic: String
    let pendingAsk: String?
    let communicationStyle: String
    let howToRespondGuidance: String
    let suggestedNextAction: String?
    let confidence: Double
    let timestamp: Date
    let sourceReference: String

    init(
        id: UUID = UUID(),
        source: InformationSourceID,
        sourceTitle: String,
        collaborator: String? = nil,
        topic: String,
        pendingAsk: String? = nil,
        communicationStyle: String,
        howToRespondGuidance: String,
        suggestedNextAction: String? = nil,
        confidence: Double = 0.85,
        timestamp: Date = .now,
        sourceReference: String = ""
    ) {
        self.id = id
        self.source = source
        self.sourceTitle = sourceTitle
        self.collaborator = collaborator
        self.topic = topic
        self.pendingAsk = pendingAsk
        self.communicationStyle = communicationStyle
        self.howToRespondGuidance = howToRespondGuidance
        self.suggestedNextAction = suggestedNextAction
        self.confidence = confidence
        self.timestamp = timestamp
        self.sourceReference = sourceReference
    }
}

/// A forward action plan synthesized by Learning Buddy ("plans the further things").
struct LearningBuddyActionPlan: Identifiable, Codable, Sendable, Equatable {
    let id: UUID
    let title: String
    let detail: String
    let source: InformationSourceID
    let collaborator: String?
    let suggestedResponse: String?
    let category: LearningBuddyActionCategory
    let priority: LearningBuddyPriority
    let estimatedMinutes: Int
    let suggestedPrompt: String

    init(
        id: UUID = UUID(),
        title: String,
        detail: String,
        source: InformationSourceID,
        collaborator: String? = nil,
        suggestedResponse: String? = nil,
        category: LearningBuddyActionCategory,
        priority: LearningBuddyPriority = .normal,
        estimatedMinutes: Int = 15,
        suggestedPrompt: String = ""
    ) {
        self.id = id
        self.title = title
        self.detail = detail
        self.source = source
        self.collaborator = collaborator
        self.suggestedResponse = suggestedResponse
        self.category = category
        self.priority = priority
        self.estimatedMinutes = estimatedMinutes
        self.suggestedPrompt = suggestedPrompt.isEmpty ? title : suggestedPrompt
    }
}

// MARK: - Learning Buddy Engine

/// The Learning Buddy Engine for Suzzme.
/// Ingests messages (WhatsApp, Messages, Mail, Gmail) and sources (Granola, Notes, Calendar, Reminders, Knowledge),
/// understands how things work (collaborators, project threads, active asks, channel norms),
/// plans further things (forward action plans, next steps),
/// and guides responses strictly according to source provenance.
actor LearningBuddyEngine {
    static let shared = LearningBuddyEngine()

    private var activeInsights: [LearnedSourceInsight]
    private var cachedActionPlans: [LearningBuddyActionPlan]
    private let storageURL: URL?

    init(storageURL: URL? = nil) {
        let url: URL?
        if let storageURL {
            url = storageURL
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            url = appSupport?.appendingPathComponent("Suzzme/learning_buddy_insights.json")
        }
        self.storageURL = url
        let loaded = Self.loadPersistedState(from: url)
        self.activeInsights = loaded.insights
        self.cachedActionPlans = loaded.plans
    }

    // MARK: - State Accessors

    func currentInsights() -> [LearnedSourceInsight] {
        activeInsights
    }

    func currentActionPlans() -> [LearningBuddyActionPlan] {
        cachedActionPlans
    }

    // MARK: - Learning & Distillation

    /// Learns continuously from messages and information events.
    /// Distills structured knowledge of collaborators, pending asks, communication style,
    /// and synthesizes forward-looking action plans.
    @discardableResult
    func learn(
        events: [InformationEvent],
        contextItems: [SuzzmeContextItem] = [],
        now: Date = .now
    ) -> [LearnedSourceInsight] {
        var distilled: [LearnedSourceInsight] = []

        for event in events {
            guard event.freshness(at: now) != .expired && event.freshness(at: now) != .superseded else { continue }

            switch event.source {
            case .whatsapp, .messages:
                if let insight = distillMessageInsight(from: event, now: now) {
                    distilled.append(insight)
                }
            case .gmail, .mail:
                if let insight = distillEmailInsight(from: event, now: now) {
                    distilled.append(insight)
                }
            case .granola:
                if let insight = distillGranolaInsight(from: event, now: now) {
                    distilled.append(insight)
                }
            case .notes:
                if let insight = distillNoteInsight(from: event, now: now) {
                    distilled.append(insight)
                }
            case .calendar, .reminders:
                if let insight = distillTaskInsight(from: event, now: now) {
                    distilled.append(insight)
                }
            default:
                break
            }
        }

        // Also process context items if available
        for item in contextItems {
            if let insight = distillContextItemInsight(from: item, now: now) {
                distilled.append(insight)
            }
        }

        // Merge with existing insights, deduplicating by source and topic/collaborator
        var merged: [LearnedSourceInsight] = []
        var seenKeys = Set<String>()

        for insight in (distilled + activeInsights).sorted(by: { $0.timestamp > $1.timestamp }) {
            let key = "\(insight.source.rawValue):\(insight.collaborator ?? ""):\(insight.topic.lowercased())"
            if seenKeys.insert(key).inserted {
                merged.append(insight)
            }
        }

        // Cap to bounded memory size
        activeInsights = Array(merged.prefix(30))
        cachedActionPlans = Self.synthesizeActionPlans(insights: activeInsights, now: now)
        persistState()

        return activeInsights
    }

    // MARK: - Forward Planning ("plans the further things")

    /// Evaluates distilled source insights and plans forward action items.
    func planFurtherThings(
        insights: [LearnedSourceInsight],
        schedule: [DailyContextEntry] = [],
        now: Date = .now
    ) -> [LearningBuddyActionPlan] {
        Self.synthesizeActionPlans(insights: insights, schedule: schedule, now: now)
    }

    static func synthesizeActionPlans(
        insights: [LearnedSourceInsight],
        schedule: [DailyContextEntry] = [],
        now: Date = .now
    ) -> [LearningBuddyActionPlan] {
        var plans: [LearningBuddyActionPlan] = []
        var seenPlanTitles = Set<String>()

        for insight in insights {
            guard let ask = insight.pendingAsk, !ask.isEmpty else { continue }

            let title: String
            let category: LearningBuddyActionCategory
            let priority: LearningBuddyPriority
            let estMinutes: Int

            let lowerAsk = ask.lowercased()
            let isUrgent = lowerAsk.contains("urgent") || lowerAsk.contains("asap") || lowerAsk.contains("today") || lowerAsk.contains("by eod")
            priority = isUrgent ? .urgent : (insight.source == .whatsapp || insight.source == .messages ? .high : .normal)

            if let collaborator = insight.collaborator, !collaborator.isEmpty {
                if insight.source == .whatsapp || insight.source == .messages {
                    title = "Reply to \(collaborator) on \(insight.sourceTitle)"
                    category = .replyMessage
                    estMinutes = 5
                } else if insight.source == .gmail || insight.source == .mail {
                    title = "Reply to \(collaborator): \(insight.topic)"
                    category = .replyMessage
                    estMinutes = 10
                } else {
                    title = "Follow up with \(collaborator)"
                    category = .followUp
                    estMinutes = 15
                }
            } else if insight.source == .granola {
                title = "Action: \(ask)"
                category = .followUp
                estMinutes = 20
            } else if insight.source == .notes {
                title = "Review: \(insight.topic)"
                category = .reviewDocument
                estMinutes = 15
            } else {
                title = "Complete: \(ask)"
                category = .createReminder
                estMinutes = 15
            }

            let boundedTitle = String(title.prefix(45))
            if seenPlanTitles.insert(boundedTitle.lowercased()).inserted {
                let suggestedResponse: String?
                if category == .replyMessage, let col = insight.collaborator {
                    suggestedResponse = generateSuggestedReply(for: insight, collaborator: col)
                } else {
                    suggestedResponse = nil
                }

                let plan = LearningBuddyActionPlan(
                    title: boundedTitle,
                    detail: "\(insight.sourceTitle) · \(ask)",
                    source: insight.source,
                    collaborator: insight.collaborator,
                    suggestedResponse: suggestedResponse,
                    category: category,
                    priority: priority,
                    estimatedMinutes: estMinutes,
                    suggestedPrompt: "Help me \(boundedTitle.lowercased())"
                )
                plans.append(plan)
            }
        }

        // Add calendar/reminder focus items if open slots exist
        let pendingReminders = schedule.filter { $0.kind == .reminder && $0.state == .active }
        for reminder in pendingReminders.prefix(2) {
            let title = "Finish: \(reminder.title)"
            let boundedTitle = String(title.prefix(45))
            if seenPlanTitles.insert(boundedTitle.lowercased()).inserted {
                plans.append(
                    LearningBuddyActionPlan(
                        title: boundedTitle,
                        detail: "Scheduled reminder due today",
                        source: .reminders,
                        category: .createReminder,
                        priority: .normal,
                        estimatedMinutes: 15,
                        suggestedPrompt: "Remind me to finish \(reminder.title)"
                    )
                )
            }
        }

        return plans.sorted { $0.priority < $1.priority }
    }

    // MARK: - Query Evaluation & Next Actions ("how to respond according to the sources")

    /// Checks if a query is asking for forward planning, learning buddy status, or source-grounded reply guidance.
    func isLearningBuddyQuery(_ query: String) -> Bool {
        let lower = query.lowercased().trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        let triggers = [
            "what should i do next",
            "what to do next",
            "plan the further things",
            "plan my next steps",
            "what are my next steps",
            "what are my next actions",
            "what do i need to follow up on",
            "help me plan",
            "what did i learn from my sources",
            "what has been learned",
            "how should i respond",
            "how to respond",
            "what did they ask for",
            "what did she ask for",
            "what did he ask for"
        ]

        if triggers.contains(where: { lower.contains($0) }) {
            return true
        }

        if lower.contains("what did") && (lower.contains("ask") || lower.contains("want") || lower.contains("need") || lower.contains("request")) {
            return true
        }

        if (lower.hasPrefix("how should i reply") || lower.hasPrefix("how do i reply") || lower.hasPrefix("how should i respond")) {
            return true
        }

        return false
    }

    /// Generates a response strictly grounded in learned source context.
    func handleQuery(_ query: String) -> (text: String, nextActions: [String])? {
        let lower = query.lowercased()

        // 1. "How should I respond to [Contact]?"
        if lower.contains("respond to") || lower.contains("reply to") {
            if let matchedInsight = findInsightForContact(in: query) {
                let col = matchedInsight.collaborator ?? "the sender"
                let sourceName = matchedInsight.sourceTitle
                let askText = matchedInsight.pendingAsk.map { " In response to their message: “\($0)”. " } ?? " "
                let draft = matchedInsight.suggestedNextAction ?? Self.generateSuggestedReply(for: matchedInsight, collaborator: col)
                let guidance = matchedInsight.howToRespondGuidance

                let response = "According to your recent \(sourceName) thread with \(col),\(askText)Here is the recommended response:\n\n“\(draft)”\n\nProvenance guidance: \(guidance)"
                let actions = [
                    "Copy reply for \(col)",
                    "Ask Suzzme to revise draft"
                ]
                return (response, actions)
            }
        }

        // 2. "What should I do next?" / "Plan the further things" / "What are my next steps?"
        if isPlanningQuery(query) {
            let plans = cachedActionPlans.isEmpty ? Self.synthesizeActionPlans(insights: activeInsights) : cachedActionPlans
            guard !plans.isEmpty else {
                return (
                    "I reviewed your connected messages and sources. You're all caught up on pending requests and immediate asks! Everything looks clear for now.",
                    ["Plan afternoon focus", "Review reminders"]
                )
            }

            var parts = ["Here is what I've planned next based on your messages and sources:\n"]
            for (idx, plan) in plans.prefix(4).enumerated() {
                let priorityMark = plan.priority == .urgent ? "🔥 " : ""
                parts.append("\(idx + 1). \(priorityMark)**\(plan.title)** (\(plan.source.title))\n   \(plan.detail)")
            }

            let nextPills = plans.prefix(2).map { $0.title }
            return (parts.joined(separator: "\n"), Array(nextPills))
        }

        // 3. "What did [Contact] ask for?"
        if lower.contains("what did") && (lower.contains("ask") || lower.contains("want") || lower.contains("need")) {
            if let matchedInsight = findInsightForContact(in: query) {
                let col = matchedInsight.collaborator ?? "Contact"
                let ask = matchedInsight.pendingAsk ?? "no pending requests"
                let response = "In \(matchedInsight.sourceTitle), \(col) asked: “\(ask)”. Suggested next action: \(matchedInsight.suggestedNextAction ?? "Follow up directly")."
                return (response, ["Reply to \(col)", "Plan follow-up"])
            }
        }

        return nil
    }

    /// Provides 1-2 concise next action button titles (under 40 chars each) for any given query/response.
    func suggestedNextActions(for query: String, responseText: String) -> [String] {
        if !cachedActionPlans.isEmpty {
            let matching = cachedActionPlans.filter { plan in
                return !responseText.localizedCaseInsensitiveContains(plan.title)
            }
            if let first = matching.first {
                return [String(first.title.prefix(38)), "What should I do next?"]
            }
        }

        let lower = query.lowercased()
        if lower.contains("today") || lower.contains("schedule") || lower.contains("day") {
            return ["What should I do next?", "Review unread messages"]
        }
        if lower.contains("email") || lower.contains("mail") || lower.contains("gmail") {
            return ["Check WhatsApp asks", "Plan next steps"]
        }
        if lower.contains("meeting") || lower.contains("granola") {
            return ["Review action items", "Plan focus time"]
        }

        return ["What should I do next?", "Plan my day"]
    }

    /// Returns a contextual summary of what Suzzme currently understands about active work and contacts,
    /// formatted for injection into the model's grounded reasoning pipeline.
    func contextPrompt(for query: String) -> String {
        guard !activeInsights.isEmpty else { return "" }

        var lines = ["Verified source knowledge (learned from user communication & productivity sources):"]
        for insight in activeInsights.prefix(6) {
            let colText = insight.collaborator.map { " with \($0)" } ?? ""
            let askText = insight.pendingAsk.map { "; pending request: \($0)" } ?? ""
            lines.append("- [\(insight.sourceTitle)\(colText)] Topic: \(insight.topic)\(askText). Communication guidance: \(insight.howToRespondGuidance)")
        }
        return lines.joined(separator: "\n")
    }

    // MARK: - Private Distillation Helpers

    private func distillMessageInsight(from event: InformationEvent, now: Date) -> LearnedSourceInsight? {
        let content = event.title
        guard !content.isEmpty else { return nil }

        let collaborator = resolveCollaborator(from: event)
        let topic = extractTopic(from: content, fallback: event.source == .whatsapp ? "WhatsApp Conversation" : "iMessage Thread")
        let ask = extractPendingAsk(from: content)

        let guidance = "Respond casually and concisely in \(event.source.title). Acknowledge questions directly."
        let nextAction = ask.map { "Reply to \(collaborator ?? "message"): \($0)" } ?? "Check thread with \(collaborator ?? "contact")"

        return LearnedSourceInsight(
            source: event.source,
            sourceTitle: event.source.title,
            collaborator: collaborator,
            topic: topic,
            pendingAsk: ask,
            communicationStyle: "Casual, direct, brief",
            howToRespondGuidance: guidance,
            suggestedNextAction: String(nextAction.prefix(45)),
            timestamp: event.sourceUpdatedAt,
            sourceReference: event.externalID
        )
    }

    private func distillEmailInsight(from event: InformationEvent, now: Date) -> LearnedSourceInsight? {
        // Exclude bulk mail
        if InformationSummaryPresentation.isLowPriorityMail(event.title) { return nil }

        let collaborator = resolveCollaborator(from: event)
        let topic = event.title.components(separatedBy: "·").first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? event.title
        let ask = extractEmailAsk(from: event.title)

        let guidance = "Respond professionally via \(event.source.title). Include relevant details and requested attachments."
        let nextAction = "Reply to \(collaborator ?? "email"): \(String(topic.prefix(25)))"

        return LearnedSourceInsight(
            source: event.source,
            sourceTitle: event.source.title,
            collaborator: collaborator,
            topic: topic,
            pendingAsk: ask,
            communicationStyle: "Professional, structured, asynchronous",
            howToRespondGuidance: guidance,
            suggestedNextAction: String(nextAction.prefix(45)),
            timestamp: event.sourceUpdatedAt,
            sourceReference: event.externalID
        )
    }

    private func distillGranolaInsight(from event: InformationEvent, now: Date) -> LearnedSourceInsight? {
        let topic = event.title
        let participants = event.entities.filter { $0 != "meeting" && $0 != "granola" }
        let collaborator = participants.first

        // Granola location contains attendee/action item metadata
        let ask: String? = event.location.isEmpty ? nil : "Meeting takeaway: \(String(event.location.prefix(80)))"
        let guidance = "Ground answers in agreed meeting action items and decisions."
        let nextAction = "Review Granola takeaways for \(String(topic.prefix(25)))"

        return LearnedSourceInsight(
            source: .granola,
            sourceTitle: "Granola",
            collaborator: collaborator,
            topic: topic,
            pendingAsk: ask,
            communicationStyle: "Action-oriented, collaborative, meeting summary",
            howToRespondGuidance: guidance,
            suggestedNextAction: String(nextAction.prefix(45)),
            timestamp: event.sourceUpdatedAt,
            sourceReference: event.externalID
        )
    }

    private func distillNoteInsight(from event: InformationEvent, now: Date) -> LearnedSourceInsight? {
        let topic = event.title
        let guidance = "Reference key points noted in Apple Notes."

        return LearnedSourceInsight(
            source: .notes,
            sourceTitle: "Apple Notes",
            topic: topic,
            pendingAsk: "Review note details",
            communicationStyle: "Reference note, personal knowledge",
            howToRespondGuidance: guidance,
            suggestedNextAction: "Review \(String(topic.prefix(30)))",
            timestamp: event.sourceUpdatedAt,
            sourceReference: event.externalID
        )
    }

    private func distillTaskInsight(from event: InformationEvent, now: Date) -> LearnedSourceInsight? {
        guard event.objectState == .active else { return nil }
        let isCalendar = event.source == .calendar
        let topic = event.title
        let ask = isCalendar ? "Upcoming event" : "Pending reminder due"

        return LearnedSourceInsight(
            source: event.source,
            sourceTitle: event.source.title,
            topic: topic,
            pendingAsk: ask,
            communicationStyle: "Schedule management",
            howToRespondGuidance: "Respect user's calendar commitments.",
            suggestedNextAction: "Prepare for \(String(topic.prefix(30)))",
            timestamp: event.sourceUpdatedAt,
            sourceReference: event.externalID
        )
    }

    private func distillContextItemInsight(from item: SuzzmeContextItem, now: Date) -> LearnedSourceInsight? {
        guard let sourceKey = item.metadata["source"],
              let sourceID = InformationSourceID(rawValue: sourceKey) else { return nil }

        let collaborator = item.entities.first
        let topic = item.metadata["title"] ?? item.content

        return LearnedSourceInsight(
            source: sourceID,
            sourceTitle: sourceID.title,
            collaborator: collaborator,
            topic: topic,
            pendingAsk: item.content,
            communicationStyle: "Direct context",
            howToRespondGuidance: "Ground response in \(sourceID.title) facts.",
            timestamp: item.timestamp,
            sourceReference: item.sourceIdentifier
        )
    }

    private func resolveCollaborator(from event: InformationEvent) -> String? {
        // 1. Entities
        for entity in event.entities {
            if !["announcement", "meeting", "granola", "calendar", "mail", "gmail"].contains(entity.lowercased()) {
                let resolved = ContactNameResolver.shared.resolve(handle: entity)
                if !resolved.isEmpty && resolved != "Contact" { return resolved }
            }
        }

        // 2. Title prefix (e.g. "Alex: Can you...")
        if let colonIndex = event.title.firstIndex(of: ":") {
            let candidate = String(event.title[..<colonIndex]).trimmingCharacters(in: .whitespacesAndNewlines)
            if candidate.count >= 2 && candidate.count <= 25 && !candidate.contains(" ") {
                let resolved = ContactNameResolver.shared.resolve(handle: candidate)
                return resolved.isEmpty ? candidate : resolved
            }
        }

        return nil
    }

    private func extractTopic(from text: String, fallback: String) -> String {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if clean.count <= 40 { return clean }
        return String(clean.prefix(38)) + "…"
    }

    private func extractPendingAsk(from text: String) -> String? {
        let lower = text.lowercased()
        let questionOrRequestWords = ["can you", "could you", "please", "let's", "are you free", "do you have", "send me", "need", "urgent", "when can", "update on"]
        for word in questionOrRequestWords {
            if lower.contains(word) {
                return String(text.prefix(80))
            }
        }
        if text.contains("?") {
            return String(text.prefix(80))
        }
        return nil
    }

    private func extractEmailAsk(from subject: String) -> String? {
        let lower = subject.lowercased()
        let actionable = [
            "action required", "request", "please review", "review", "send", "update",
            "feedback", "invitation", "invoice", "approval", "question", "urgent",
            "needed", "need", "confirm", "follow up"
        ]
        for word in actionable {
            if lower.contains(word) { return subject }
        }
        return nil
    }

    private static func generateSuggestedReply(for insight: LearnedSourceInsight, collaborator: String) -> String {
        let lowerAsk = (insight.pendingAsk ?? "").lowercased()

        if lowerAsk.contains("free") || lowerAsk.contains("meet") || lowerAsk.contains("call") || lowerAsk.contains("sync") {
            return "Hi \(collaborator), I'd be happy to sync! Let me know what time works best on your end."
        }
        if lowerAsk.contains("send") || lowerAsk.contains("update") || lowerAsk.contains("status") {
            return "Hi \(collaborator), thanks for checking in. Working on this now and will send the update shortly!"
        }
        if lowerAsk.contains("review") || lowerAsk.contains("look") || lowerAsk.contains("pr") {
            return "Hi \(collaborator), I'll review this today and share feedback as soon as possible."
        }

        return "Hi \(collaborator), thanks for reaching out! Let me check on this and get right back to you."
    }

    private func findInsightForContact(in query: String) -> LearnedSourceInsight? {
        let lower = query.lowercased()
        for insight in activeInsights {
            if let col = insight.collaborator, lower.contains(col.lowercased()) {
                return insight
            }
        }
        return activeInsights.first(where: { $0.collaborator != nil })
    }

    private func isPlanningQuery(_ query: String) -> Bool {
        let lower = query.lowercased()
        return lower.contains("what should i do next")
            || lower.contains("what to do next")
            || lower.contains("plan the further things")
            || lower.contains("plan my next steps")
            || lower.contains("what are my next steps")
            || lower.contains("what are my next actions")
            || lower.contains("what do i need to follow up on")
            || lower.contains("help me plan")
    }

    // MARK: - State Persistence

    private func persistState() {
        guard let url = storageURL else { return }
        do {
            let parentDir = url.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: parentDir, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = .prettyPrinted
            let data = try encoder.encode(activeInsights)
            try data.write(to: url, options: .atomic)
        } catch {
            // Silently maintain in-memory state on persistence failure
        }
    }

    private static func loadPersistedState(from url: URL?) -> (insights: [LearnedSourceInsight], plans: [LearningBuddyActionPlan]) {
        guard let url, FileManager.default.fileExists(atPath: url.path) else { return ([], []) }
        do {
            let data = try Data(contentsOf: url)
            let decoded = try JSONDecoder().decode([LearnedSourceInsight].self, from: data)
            let plans = synthesizeActionPlans(insights: decoded)
            return (decoded, plans)
        } catch {
            return ([], [])
        }
    }
}
