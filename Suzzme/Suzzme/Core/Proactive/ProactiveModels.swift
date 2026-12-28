import Foundation

enum ProactiveLimits {
    static let informationCandidates = 20
    static let liveContextCandidates = 16
    static let memoryEvidence = 12
    static let evidencePerItem = 4
    static let briefingItems = 8
    static let opportunities = 5
    static let storedBriefings = 30
    static let briefingRetention: TimeInterval = 30 * 86_400
    static let storedOpportunities = 12
    static let deliveryRecords = 64
    static let narrationCharacters = 6_000
    static let opportunityRetention: TimeInterval = 7 * 86_400
    static let deliveryCooldown: TimeInterval = 6 * 3_600
    static let briefingFreshness: TimeInterval = 2 * 3_600
    static let dailyContextItems = 24
    static let dailyContextLimitations = 4
}

enum DailyContextEntryState: String, Codable, Sendable {
    case active, completed, cancelled, corrected, superseded
}

/// A compact, replaceable view of today. This is deliberately a snapshot,
/// not an event log and not a second memory store.
struct DailyContextEntry: Identifiable, Codable, Sendable, Equatable {
    let id: String
    let kind: ProactiveCandidateKind
    let title: String
    let summary: String
    let source: String
    let sourceReference: String
    let effectiveAt: Date?
    let effectiveUntil: Date?
    let entities: [String]
    let sensitivity: SuzzmeContextSensitivity
    let freshness: ProactiveCandidateFreshness
    let state: DailyContextEntryState
    let confidence: Double
    /// A proposal boundary only. The Daily Context layer never writes memory.
    let mayBeDurableCandidate: Bool
    // Optional preserves decoding of the validated pre-existing JSON records.
    var isAllDay: Bool? = nil
}

struct DailyContextSnapshot: Codable, Sendable, Equatable {
    let localDay: Date
    let generatedAt: Date
    let entries: [DailyContextEntry]
    let sourceLimitations: [String]
    let timeZoneIdentifier: String?

    init(localDay: Date, generatedAt: Date, entries: [DailyContextEntry], sourceLimitations: [String], timeZoneIdentifier: String? = nil) {
        self.localDay = localDay
        self.generatedAt = generatedAt
        self.entries = entries
        self.sourceLimitations = sourceLimitations
        self.timeZoneIdentifier = timeZoneIdentifier
    }

    var activeEntries: [DailyContextEntry] {
        entries.filter { $0.state == .active || $0.state == .corrected }
    }
}

struct ProactivePreferences: Codable, Sendable, Equatable {
    var dailyBriefingEnabled = true
    var briefingHour = 8
    var briefingMinute = 0
    var timeZoneIdentifier = TimeZone.current.identifier
    var timeCriticalEnabled = false
    var preparedAssistanceEnabled = true

    func validated() -> Self {
        var copy = self
        copy.briefingHour = min(max(copy.briefingHour, 0), 23)
        copy.briefingMinute = min(max(copy.briefingMinute, 0), 59)
        if TimeZone(identifier: copy.timeZoneIdentifier) == nil {
            copy.timeZoneIdentifier = TimeZone.current.identifier
        }
        return copy
    }
}

enum ProactiveCandidateKind: String, Codable, Sendable {
    case schedule, scheduleChange, cancellation, reminder, deadline, commitment, information
}

enum ProactiveCandidateFreshness: String, Codable, Sendable {
    case current, future, stale, expired, superseded
}

struct ProactiveCandidate: Identifiable, Codable, Sendable, Equatable {
    let id: String
    let kind: ProactiveCandidateKind
    let title: String
    let summary: String
    let source: String
    let sourceReference: String
    let effectiveAt: Date?
    let effectiveUntil: Date?
    let sourceUpdatedAt: Date?
    let entities: [String]
    let sensitivity: SuzzmeContextSensitivity
    let freshness: ProactiveCandidateFreshness
    let isCompleted: Bool
    let sourceHealthy: Bool
    let confidence: Double
    let isAllDay: Bool?

    init(
        id: String,
        kind: ProactiveCandidateKind,
        title: String,
        summary: String,
        source: String,
        sourceReference: String,
        effectiveAt: Date? = nil,
        effectiveUntil: Date? = nil,
        sourceUpdatedAt: Date? = nil,
        entities: [String] = [],
        sensitivity: SuzzmeContextSensitivity = .personal,
        freshness: ProactiveCandidateFreshness = .current,
        isCompleted: Bool = false,
        sourceHealthy: Bool = true,
        confidence: Double = 1,
        isAllDay: Bool = false
    ) {
        self.id = id
        self.kind = kind
        self.title = title
        self.summary = summary
        self.source = source
        self.sourceReference = sourceReference
        self.effectiveAt = effectiveAt
        self.effectiveUntil = effectiveUntil
        self.sourceUpdatedAt = sourceUpdatedAt
        self.entities = Array(entities.prefix(5))
        self.sensitivity = sensitivity
        self.freshness = freshness
        self.isCompleted = isCompleted
        self.sourceHealthy = sourceHealthy
        self.confidence = min(max(confidence, 0), 1)
        self.isAllDay = isAllDay
    }
}

enum RelevanceEvidenceKind: String, Codable, Sendable {
    case explicitPreference, project, commitment, person, schedule, reminder, temporal, sourceReliability
}

struct RelevanceEvidence: Identifiable, Codable, Sendable, Equatable {
    let id: String
    let kind: RelevanceEvidenceKind
    let explanation: String
    let reference: String
}

enum PersonalRelevance: String, Codable, Sendable { case irrelevant, useful, strong }

struct RelevanceDecision: Codable, Sendable, Equatable {
    let candidateID: String
    let relevance: PersonalRelevance
    let evidence: [RelevanceEvidence]
    var explanation: String {
        evidence.map(\.explanation).joined(separator: " ")
    }
}

enum TemporalUsefulness: String, Codable, Sendable {
    case obsolete, canWait, beforeNextBriefing, immediate
}

enum ProactiveDeliveryClassification: String, Codable, Sendable {
    case ignore, brief, timeCritical
}

enum ProactiveBriefingState: String, Codable, Sendable {
    case notPrepared, preparing, ready, delivered, partiallyDelivered, stale
}

enum ProactiveBriefingSectionKind: String, Codable, Sendable, CaseIterable {
    case opening, today, changes, needsAttention, later

    static let summaryOrder: [Self] = [.needsAttention, .today, .later]

    static func section(kind: ProactiveCandidateKind, summary: String, effectiveAt: Date?, now: Date) -> Self {
        if [.deadline, .reminder, .commitment, .scheduleChange, .cancellation].contains(kind) {
            return .needsAttention
        }
        // These labels are produced by the WhatsApp announcement classifier.
        if [": Request · ", ": Deadline · ", ": Cancellation · ", ": Schedule change · "]
            .contains(where: { summary.contains($0) }) { return .needsAttention }
        if kind == .schedule, let effectiveAt, effectiveAt >= now { return .today }
        return .later
    }

    var title: String {
        switch self {
        case .opening: "Overview"
        case .today: "Upcoming"
        case .changes: "Changes"
        case .needsAttention: "Needs action"
        case .later: "Other updates"
        }
    }
}

struct ProactiveBriefingItem: Identifiable, Codable, Sendable, Equatable {
    let id: UUID
    let candidateID: String
    let kind: ProactiveCandidateKind
    let summary: String
    let whyRelevant: String
    let effectiveTime: Date?
    let sourceEvidence: [String]
    let relatedEntities: [String]
    let freshness: ProactiveCandidateFreshness
    let confidence: Double
    let sensitivity: SuzzmeContextSensitivity
    let delivery: ProactiveDeliveryClassification
    var isAllDay: Bool? = nil
    /// Local source identity only; never a file path or a transferable capability.
    var sourceReference: String? = nil
}

enum ProactiveDatePresentation {
    static func label(_ date: Date, isAllDay: Bool, relativeTo now: Date = .now, calendar: Calendar = .current) -> String {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateStyle = calendar.isDate(date, inSameDayAs: now) ? .none : .medium
        formatter.timeStyle = isAllDay ? .none : .short
        if isAllDay {
            return formatter.dateStyle == .none ? "All day" : "\(formatter.string(from: date)) · All day"
        }
        return formatter.string(from: date)
    }
}

struct ProactiveBriefingSection: Identifiable, Codable, Sendable, Equatable {
    let kind: ProactiveBriefingSectionKind
    let items: [ProactiveBriefingItem]
    var id: ProactiveBriefingSectionKind { kind }
}

/// Bounded provenance for derived watched-page text. No page body is duplicated.
struct ProactiveWatchedReference: Codable, Sendable, Hashable {
    let externalID: String
    let fingerprint: String

    var isValid: Bool {
        !externalID.isEmpty && externalID.count <= 512 && externalID.hasPrefix("web:https://")
            && fingerprint.utf8.count == 64
            && fingerprint.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }
}

/// Stored only for a scheduled delivery. Legacy and on-demand briefings have no edition.
struct ScheduledSummaryEdition: Codable, Sendable, Equatable {
    let key: String
    let timeZoneIdentifier: String
    let nextDelivery: Date
    var checks: [String: String]
    var updates: [ProactiveBriefingItem] = []

    var retrySources: Set<InformationSourceID> {
        var result = Set<InformationSourceID>()
        for (key, status) in checks where status != "healthy" && status != "disabled" {
            if key == "googleCalendar" { result.insert(.connectedApps) }
            else if let source = InformationSourceID(rawValue: key) { result.insert(source) }
        }
        return result
    }
}

struct ProactiveBriefing: Identifiable, Codable, Sendable, Equatable {
    let id: UUID
    let createdAt: Date
    let coverageWindow: DateInterval
    let informationCutoff: Date
    let sections: [ProactiveBriefingSection]
    let sourceEvidence: [String]
    let liveContextEvidence: [String]
    let memoryEvidence: [String]
    let healthLimitations: [String]
    var narration: String
    var deliveryState: ProactiveBriefingState
    /// nil identifies a legacy cache with incomplete watched-source provenance.
    /// [] records that this newly generated artifact used no watched facts.
    var watchedSourceReferences: [ProactiveWatchedReference]? = nil
    var lookbackStart: Date? = nil
    var edition: ScheduledSummaryEdition? = nil

    var items: [ProactiveBriefingItem] { sections.flatMap(\.items) }
    var isPartial: Bool { !healthLimitations.isEmpty }
}

enum SuzzmeOpportunityKind: String, Codable, Sendable { case deadline, conflict, meaningfulChange, preparation }
enum SuzzmeOpportunityState: String, Codable, Sendable { case active, dismissed, expired, superseded }
enum ProactiveCapabilityPreview: String, Codable, Sendable { case reminders, calendar }
enum ProactiveRiskPreview: String, Codable, Sendable { case reviewOnly, consequentialChange, destructiveChange }

struct PreparedAssistanceProposal: Identifiable, Codable, Sendable, Equatable {
    let id: UUID
    let summary: String
    let suggestedRequest: String
    let requiredCapabilities: [ProactiveCapabilityPreview]
    let risk: ProactiveRiskPreview
    let expiresAt: Date
}

struct SuzzmeOpportunity: Identifiable, Codable, Sendable, Equatable {
    let id: UUID
    let key: String
    let kind: SuzzmeOpportunityKind
    let createdAt: Date
    let expiresAt: Date
    let summary: String
    let reason: String
    let supportingInformation: [String]
    let supportingMemory: [String]
    let supportingLiveContext: [String]
    let possibleAssistance: PreparedAssistanceProposal?
    let requiredCapabilities: [ProactiveCapabilityPreview]
    let riskPreview: ProactiveRiskPreview
    let freshness: ProactiveCandidateFreshness
    let confidence: Double
    var state: SuzzmeOpportunityState
    var watchedSourceReferences: [ProactiveWatchedReference]? = nil
}

struct ProactiveHealthLimitation: Codable, Sendable, Equatable {
    let source: String
    let message: String
}

struct ProactiveInput: Sendable {
    let candidates: [ProactiveCandidate]
    let memories: [SuzzmeMemoryRecord]
    let healthLimitations: [ProactiveHealthLimitation]
    let generatedAt: Date

    init(candidates: [ProactiveCandidate], memories: [SuzzmeMemoryRecord] = [], healthLimitations: [ProactiveHealthLimitation] = [], generatedAt: Date = .now) {
        self.candidates = Array(candidates.prefix(ProactiveLimits.informationCandidates + ProactiveLimits.liveContextCandidates))
        self.memories = Array(memories.prefix(ProactiveLimits.memoryEvidence))
        self.healthLimitations = Array(healthLimitations.prefix(4))
        self.generatedAt = generatedAt
    }
}

struct CalendarPreparation: Codable, Sendable, Equatable {
    struct Event: Identifiable, Codable, Sendable, Equatable {
        let id: String
        let title: String
        let calendarName: String
        let interval: DateInterval
        let location: String?
        let attendees: [String]
        var agenda: [String]? = nil
    }

    struct Conflict: Identifiable, Codable, Sendable, Equatable {
        var id: String { events.map(\.id).joined(separator: "|") }
        let events: [Event]
        let move: Move?
    }

    struct Move: Codable, Sendable, Equatable {
        let event: Event
        let eventIdentifier: String
        let fingerprint: String
        let options: [DateInterval]
    }

    let checkedAt: Date
    let timeZoneIdentifier: String
    let briefs: [Event]
    let conflict: Conflict?
    let complete: Bool

    func current(at now: Date) -> Self? {
        var calendar = Calendar.current
        guard let zone = TimeZone(identifier: timeZoneIdentifier),
              now.timeIntervalSince(checkedAt) >= 0,
              now.timeIntervalSince(checkedAt) < ProactiveLimits.briefingFreshness else { return nil }
        calendar.timeZone = zone
        guard calendar.isDate(now, inSameDayAs: checkedAt) else { return nil }
        let upcoming = briefs.filter { $0.interval.start > now }
        let activeConflict = conflict.flatMap { value in
            value.events.allSatisfy { $0.interval.end > now } ? value : nil
        }
        guard !upcoming.isEmpty || activeConflict != nil else { return nil }
        return .init(checkedAt: checkedAt, timeZoneIdentifier: timeZoneIdentifier, briefs: upcoming,
                     conflict: activeConflict, complete: complete)
    }
}

struct MeetingPreparationTask: Identifiable, Codable, Sendable, Equatable {
    enum Target: Codable, Sendable, Equatable {
        case nextMeeting
        case time(hour: Int, minute: Int)
        case title(String)
    }

    enum Result: Codable, Sendable, Equatable {
        case ready(CalendarPreparation.Event)
        case noMatch
        case ambiguous
        case incompleteCalendar
    }

    let id: UUID
    let target: Target
    let createdAt: Date
    let expiresAt: Date
    var checkedAt: Date?
    var result: Result?
    var routineDay: String? = nil

    var label: String {
        switch target {
        case .nextMeeting: "Next meeting"
        case let .time(hour, minute):
            "\(hour % 12 == 0 ? 12 : hour % 12):\(String(format: "%02d", minute)) \(hour < 12 ? "AM" : "PM") meeting"
        case let .title(title): title
        }
    }

    static func target(from request: String) -> Target? {
        let text = request.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters))
        let prefixes = ["prepare me for ", "prepare a brief for ", "prepare a meeting brief for "]
        guard let prefix = prefixes.first(where: { text.lowercased().hasPrefix($0) }) else { return nil }
        var title = String(text.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
        if title.lowercased().hasPrefix("my ") { title = String(title.dropFirst(3)) }
        if title.lowercased().hasSuffix(" today") { title = String(title.dropLast(6)) }
        if ["next meeting", "next call", "next appointment"].contains(title.lowercased()) { return .nextMeeting }
        guard !title.isEmpty, title.count <= 160, PrivacyEngine().classify(title).policy != .neverProcess else { return nil }
        let pattern = /(?i)^([1-9]|1[0-2])(?::([0-5][0-9]))?\s*(am|pm)(?:\s+(?:meeting|call|appointment))?$/
        if let match = title.wholeMatch(of: pattern), let hour = Int(match.1) {
            return .time(hour: hour % 12 + (match.3.lowercased() == "pm" ? 12 : 0),
                         minute: match.2.flatMap { Int($0) } ?? 0)
        }
        return .title(title)
    }

    func match(in events: [CalendarPreparation.Event], complete: Bool, calendar: Calendar) -> Result {
        guard complete else { return .incompleteCalendar }
        let matches: [CalendarPreparation.Event] = switch target {
        case .nextMeeting: Array(events.prefix(1))
        case let .time(hour, minute):
            events.filter {
                let time = calendar.dateComponents([.hour, .minute], from: $0.interval.start)
                return time.hour == hour && time.minute == minute
            }
        case let .title(title): events.filter { $0.title.localizedCaseInsensitiveContains(title) }
        }
        if matches.count > 1 { return .ambiguous }
        return matches.first.map(Result.ready) ?? .noMatch
    }
}

struct MeetingPreparationRoutine: Codable, Sendable, Equatable {
    enum Frequency: String, Codable, Sendable, CaseIterable, Identifiable {
        case weekdays, daily
        var id: Self { self }
        var title: String { self == .weekdays ? "Weekdays" : "Every day" }
    }

    var enabled = false
    var hour = 8
    var minute = 0
    var frequency: Frequency = .weekdays
    var meetingTitle = ""

    var target: MeetingPreparationTask.Target { meetingTitle.isEmpty ? .nextMeeting : .title(meetingTitle) }
    var isValid: Bool {
        (0...23).contains(hour) && (0...59).contains(minute)
            && meetingTitle.count <= 160 && !meetingTitle.contains(where: \.isNewline)
            && PrivacyEngine().classify(meetingTitle).policy != .neverProcess
    }
}

struct FollowUpDraftTask: Identifiable, Codable, Sendable, Equatable {
    struct Draft: Codable, Sendable, Equatable {
        let threadID: String
        let messageID: String
        let revision: String
        let subject: String
        let receivedAt: Date
        var text: String
    }

    enum Result: Codable, Sendable, Equatable {
        case ready(Draft)
        case noMatch, ambiguous, changed, noReadableContent, unavailable
    }

    static let limit = 8
    static let lifetime: TimeInterval = 2 * 86_400
    let id: UUID
    let subject: String
    let scope: String
    let createdAt: Date
    var checkedAt: Date?
    var result: Result?

    var expiresAt: Date { createdAt.addingTimeInterval(Self.lifetime) }

    var isValidForStorage: Bool {
        let privacy = PrivacyEngine()
        guard !subject.isEmpty, subject.count <= 160, privacy.classify(subject).policy != .neverProcess,
              createdAt.timeIntervalSince1970.isFinite, checkedAt?.timeIntervalSince1970.isFinite != false,
              scope.range(of: #"^gmail:[a-f0-9]{64}:selection:[a-fA-F0-9-]{36}:triaged:$"#, options: .regularExpression) != nil
        else { return false }
        guard case let .ready(draft) = result else { return true }
        let identifiers = [draft.threadID, draft.messageID]
        return identifiers.allSatisfy { $0.range(of: #"^[A-Za-z0-9_-]{1,128}$"#, options: .regularExpression) != nil }
            && draft.revision.range(of: #"^[a-f0-9]{64}$"#, options: .regularExpression) != nil
            && draft.receivedAt.timeIntervalSince1970.isFinite
            && !draft.subject.isEmpty && draft.subject.count <= 180 && privacy.classify(draft.subject).policy != .neverProcess
            && Self.checkedText(draft.text) == draft.text
    }

    static func subject(from request: String) -> String? {
        let text = request.trimmingCharacters(in: .whitespacesAndNewlines)
        let prefixes = ["draft a follow-up to ", "draft a follow-up about ", "draft a follow up to ", "draft a follow up about ",
                        "draft a reply to ", "draft a reply about "]
        guard let prefix = prefixes.first(where: { text.lowercased().hasPrefix($0) }) else { return nil }
        let subject = text.dropFirst(prefix.count).trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\"“”")))
        guard !subject.isEmpty, subject.count <= 160, subject.allSatisfy({ !$0.isNewline }),
              PrivacyEngine().classify(subject).policy != .neverProcess else { return nil }
        return subject
    }

    static func checkedText(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 2_000,
              PrivacyEngine().classify(trimmed).policy != .neverProcess else { return nil }
        return trimmed
    }
}

struct ProactiveSnapshot: Codable, Sendable, Equatable {
    let generatedAt: Date
    let briefing: ProactiveBriefing?
    let opportunities: [SuzzmeOpportunity]
    let timeCriticalItems: [ProactiveBriefingItem]
    let dailyContext: DailyContextSnapshot?
    let calendarPreparation: CalendarPreparation?

    init(
        generatedAt: Date,
        briefing: ProactiveBriefing?,
        opportunities: [SuzzmeOpportunity],
        timeCriticalItems: [ProactiveBriefingItem],
        dailyContext: DailyContextSnapshot? = nil,
        calendarPreparation: CalendarPreparation? = nil
    ) {
        self.generatedAt = generatedAt
        self.briefing = briefing
        self.opportunities = opportunities
        self.timeCriticalItems = timeCriticalItems
        self.dailyContext = dailyContext
        self.calendarPreparation = calendarPreparation
    }
}

enum ProactiveError: Error, Sendable {
    case staleGeneration, disabled, invalidState, persistence
}
