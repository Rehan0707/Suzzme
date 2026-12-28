import Foundation

/// Presentation only: keep a bounded GitHub activity URL out of narration.
/// Opening or reading a resource still requires the connector's URL policy.
enum InformationSummaryPresentation {
    static func isLowPriorityMail(_ text: String) -> Bool {
        let normalized = text.lowercased()
        return ["job recommendations", "job recommendation", "job alert", "new jobs",
                "people viewed your profile", "newsletter", "weekly digest", "daily digest",
                "unsubscribe", "promotional offer", "limited-time offer"].contains { normalized.contains($0) }
    }

    /// Remove presentation scaffolding without inventing missing facts.
    static func conciseSummary(_ text: String) -> String {
        let body = text.components(separatedBy: "Source details · verify against the original").first ?? text
        let fields: Set<String> = ["event", "requirement", "restriction", "date", "date and time", "location", "content", "update", "action", "deadline"]
        let unknown: Set<String> = ["", "unspecified", "not stated", "not specified", "unknown", "n/a"]
        var lines: [String] = []
        var incomplete = false
        for raw in body.components(separatedBy: .newlines) {
            let line = raw.replacingOccurrences(of: "Announcement · Attention: ", with: "")
                .split(whereSeparator: \.isWhitespace).joined(separator: " ")
            guard !line.isEmpty else { continue }
            var value = line
            if let colon = line.firstIndex(of: ":"), fields.contains(String(line[..<colon]).lowercased()) {
                value = String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespacesAndNewlines)
                if unknown.contains(value.lowercased().trimmingCharacters(in: .punctuationCharacters)) {
                    let field = String(line[..<colon]).lowercased()
                    if ["requirement", "restriction", "deadline", "action"].contains(field) { incomplete = true }
                    continue
                }
            }
            let lastWord = value.lowercased().split(whereSeparator: { !$0.isLetter }).last.map(String.init) ?? ""
            if ["and", "or", "for", "with", "to", "the", "is", "strictly"].contains(lastWord) {
                incomplete = true
                continue
            }
            let key = summaryKey(value)
            let existing = " " + summaryKey(lines.joined(separator: " ")) + " "
            guard !key.isEmpty, !existing.contains(" " + key + " ") else { continue }
            lines.append(line)
        }
        if incomplete { lines.append("Some details are incomplete; review the original update.") }
        return lines.joined(separator: "\n")
    }

    static func summaryKey(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber }).joined(separator: " ")
    }

    /// A bounded excerpt ends at a sentence or word, never halfway through one.
    static func boundedSummary(_ text: String, limit: Int) -> String {
        guard limit > 0 else { return "" }
        guard text.count > limit else { return text }
        let prefix = String(text.prefix(max(0, limit - 1)))
        var sentenceEnd: String.Index?
        prefix.enumerateSubstrings(in: prefix.startIndex..<prefix.endIndex, options: .bySentences) { _, range, _, _ in
            let sentence = prefix[range].trimmingCharacters(in: .whitespacesAndNewlines)
            if sentence.last.map({ ".!?".contains($0) }) == true { sentenceEnd = range.upperBound }
        }
        if let end = sentenceEnd, prefix.distance(from: prefix.startIndex, to: end) >= limit / 2 {
            return String(prefix[..<end]).trimmingCharacters(in: .whitespacesAndNewlines) + "…"
        }
        guard let space = prefix.lastIndex(where: \.isWhitespace) else { return String(prefix) + "…" }
        return String(prefix[..<space]).trimmingCharacters(in: .whitespacesAndNewlines) + "…"
    }

    static func displayTitle(_ title: String) -> String {
        guard let suffix = title.range(
            of: #" · https://github\.com/[A-Za-z0-9_-]{1,39}/[A-Za-z0-9_.-]{1,100}/(?:commit/[0-9a-f]{7}|pull/[1-9][0-9]{0,9})$"#,
            options: .regularExpression) else { return title }
        return String(title[..<suffix.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
import CryptoKit

enum InformationSourceID: String, Codable, CaseIterable, Sendable, Identifiable {
    case calendar, reminders, mail, gmail, messages, whatsapp, watchedWeb, connectedApps, localKnowledge, notes, granola
    static let summaryLookback: TimeInterval = 12 * 3_600
    static let dailySummarySources: Set<Self> = [.gmail, .whatsapp, .calendar, .reminders, .mail, .messages, .notes, .connectedApps, .watchedWeb, .localKnowledge, .granola]

    var id: String { rawValue }
    var title: String {
        switch self {
        case .mail: "Apple Mail"
        case .gmail: "Gmail"
        case .messages: "Messages"
        case .whatsapp: "WhatsApp"
        case .watchedWeb: "Watched Links"
        case .connectedApps: "Connected apps"
        case .localKnowledge: "Local Knowledge"
        case .calendar: "Calendar"
        case .reminders: "Reminders"
        case .notes: "Apple Notes"
        case .granola: "Granola"
        }
    }
}
enum SelectedMessageImportResult: Sendable, Equatable { case imported, rejected, unavailable }
enum InformationKind: String, Codable, Sendable { case eventUpdate, scheduleChange, locationChange, reminderChange, emailUpdate, cancellation, generalUpdate }
enum InformationObjectState: String, Codable, Sendable { case active, completed, cancelled, absent }
enum InformationFreshness: String, Sendable { case current, future, stale, expired, superseded }
enum InformationHealthState: String, Codable, Sendable {
    case disabled, healthy, permissionRequired, permissionDenied, authorizationExpired, temporarilyUnavailable, unsupported, stale, error
    var label: String {
        switch self {
        case .disabled: "Updates off"
        case .healthy: "Checked successfully"
        case .permissionRequired: "Permission needed"
        case .permissionDenied: "Access unavailable"
        case .authorizationExpired: "Access changed"
        case .temporarilyUnavailable: "Try again later"
        case .unsupported: "Not supported"
        case .stale: "Refresh needed"
        case .error: "Could not save updates"
        }
    }
}
enum InformationLimits {
    static let intake = 100
    static let content = 720
    static let persistedPerCycle = 200
    static let rawContent = 16384
    static let retrieval = 20
    static let records = 300
    static let versions = 3
    static let retention: TimeInterval = 30 * 86400
    static let freshness: TimeInterval = 6 * 3600
    static let debounce: TimeInterval = 60
    static let selectedMessageCharacters = 720
    static let announcementCharacters = 1_800
    static func titleCharacters(source: InformationSourceID, entities: [String]) -> Int {
        if source == .whatsapp && entities.contains("announcement") { return announcementCharacters }
        return source == .messages ? selectedMessageCharacters : 240
    }
}
struct InformationObservation: Sendable {
    let externalID: String
    let title: String
    var privateNotes = ""
    var location = ""
    var entities: [String] = []
    let modifiedAt: Date
    var effectiveAt: Date?
    var effectiveUntil: Date?
    var state: InformationObjectState = .active
    var kindHint: InformationKind?
    var isAllDay: Bool?
}
struct InformationBatch: Sendable {
    let observations: [InformationObservation]
    /// False means absence must never be interpreted as deletion.
    let complete: Bool
    let window: DateInterval
    /// Unlike complete (absence/deletion authority), this describes a failed or truncated read.
    var coverageLimited: Bool = false
    var validatedExternalIDs: [String] = []
    var coversUndated: Bool = false
    var coversOpenReminders: Bool = false
    var sourceRevision: UUID? = nil
    /// Replace only the rolling Messages projection. Manual excerpts share the
    /// same source ID, but are independent of a live Messages read.
    var replacesMessagesWindow = false
}
struct InformationEvent: Identifiable, Sendable, Equatable {
    let id: UUID
    let source: InformationSourceID
    let externalID: String
    let kind: InformationKind
    let title: String
    let location: String
    let entities: [String]
    let sourceUpdatedAt: Date
    let observedAt: Date
    let effectiveAt: Date?
    let effectiveUntil: Date?
    let expiresAt: Date
    let sensitivity: SuzzmeContextSensitivity
    let fingerprint: String
    let objectState: InformationObjectState
    let supersedes: UUID?
    let isSuperseded: Bool
    let normalizationVersion: Int
    var isAllDay: Bool? = nil

    func freshness(at now: Date) -> InformationFreshness {
        if isSuperseded { return .superseded }
        if expiresAt <= now { return .expired }
        if now.timeIntervalSince(observedAt) > InformationLimits.freshness { return .stale }
        if let effectiveAt, effectiveAt > now { return .future }
        return .current
    }
    var summary: String {
        if source == .whatsapp, entities.contains("announcement"), !location.isEmpty, objectState == .active {
            return title + "\n\nSource details · verify against the original\n" + location
        }
        if source == .whatsapp, entities.contains("task"), objectState == .active { return title }
        if objectState == .absent { return "No longer present in the checked range: \(title)" }
        return switch kind {
        case .cancellation: "No longer active: \(title)"
        case .scheduleChange: "Schedule updated: \(title)"
        case .locationChange: "Location updated: \(title) — \(location)"
        case .reminderChange: objectState == .completed ? "Completed: \(title)" : "Reminder updated: \(title)"
        case .emailUpdate: title
        case .eventUpdate, .generalUpdate: title
        }
    }
}
struct InformationHealth: Identifiable, Sendable {
    let source: InformationSourceID
    let enabled: Bool
    let state: InformationHealthState
    let lastAttempt: Date?
    let lastSuccess: Date?
    let checkpoint: Date?
    let considered: Int
    let accepted: Int
    let rejected: Int
    let deduplicated: Int
    let consolidated: Int
    let expired: Int
    let limited: Bool
    var id: InformationSourceID { source }
}
struct InformationQuery: Sendable {
    var sources: Set<InformationSourceID> = Set(InformationSourceID.allCases)
    var since: Date?
    var window: DateInterval?
    var entity: String?
    var limit = InformationLimits.retrieval
    var includeFuture = true
}
enum InformationError: Error { case unsupported, disabled, staleCycle, unavailable, malformed, authorizationRequired, authorizationExpired, permissionDenied, clearConfirmationRequired, persistence }

protocol InformationSource: Sendable {
    var id: InformationSourceID { get }
    func authorization() async -> InformationHealthState
    func fetch(now: Date, checkpoint: Date?) async throws -> InformationBatch
    func fetchForBriefing(now: Date, checkpoint: Date?, cutoff: Date, calendar: Calendar) async throws -> InformationBatch
    func fetchVerifiedForBriefing(now: Date, checkpoint: Date?, cutoff: Date, calendar: Calendar) async throws -> InformationBatch
    func permitsSavedReference(_ reference: String) async -> Bool?
    func owns(_ event: InformationEvent) async -> Bool
    func permits(_ event: InformationEvent, now: Date) async -> Bool
    func didCommit(_ batch: InformationBatch) async
}
extension InformationSource {
    // nil means the adapter requires a current, permitted observation instead.
    func permitsSavedReference(_ reference: String) async -> Bool? { nil }

    func fetchVerifiedForBriefing(now: Date, checkpoint: Date?, cutoff: Date, calendar: Calendar) async throws -> InformationBatch {
        try await fetchForBriefing(now: now, checkpoint: checkpoint, cutoff: cutoff, calendar: calendar)
    }

    func fetchForBriefing(now: Date, checkpoint: Date?, cutoff: Date, calendar: Calendar) async throws -> InformationBatch {
        try await fetch(now: now, checkpoint: checkpoint)
    }
    func owns(_ event: InformationEvent) async -> Bool { false }
    func permits(_ event: InformationEvent, now: Date) async -> Bool { true }
    func didCommit(_ batch: InformationBatch) async {}
}
struct InformationSourceRegistry: Sendable {
    private let sources: [InformationSourceID: any InformationSource]
    init(_ sources: [any InformationSource]) {
        self.sources = Dictionary(sources.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }
    var registeredIDs: Set<InformationSourceID> { Set(sources.keys) }

    func source(_ id: String) throws -> any InformationSource {
        guard let key = InformationSourceID(rawValue: id), let source = sources[key] else { throw InformationError.unsupported }
        return source
    }
}

enum InformationNormalizer {
    static func normalize(_ observation: InformationObservation, source: InformationSourceID, now: Date) -> InformationEvent? {
        let text = ([observation.title, observation.privateNotes, observation.location, observation.externalID] + observation.entities).joined(separator: " ")
        guard text.count <= InformationLimits.rawContent, !observation.externalID.isEmpty, observation.externalID.count <= 512,
              observation.modifiedAt.timeIntervalSince1970.isFinite, observation.modifiedAt <= now.addingTimeInterval(300),
              [observation.effectiveAt, observation.effectiveUntil].compactMap({ $0 }).allSatisfy({ $0.timeIntervalSince1970.isFinite }) else { return nil }
        let decision = PrivacyEngine().classify(text)
        guard decision.policy != .neverProcess else { return nil }
        let titleLimit = InformationLimits.titleCharacters(source: source, entities: observation.entities)
        let title = String(observation.title.trimmingCharacters(in: .whitespacesAndNewlines).prefix(titleLimit))
        guard !title.isEmpty else { return nil }
        if let start = observation.effectiveAt, let end = observation.effectiveUntil, end < start { return nil }
        let attachment = source == .whatsapp && observation.entities.contains("announcement")
        let location = String(observation.location.prefix(attachment ? 2_400 : 180))
        let entities = observation.entities.prefix(5).map { String($0.prefix(60)) }.sorted()
        var semantics = [source.rawValue, observation.externalID, title, location, entities.joined(separator: "|"), observation.state.rawValue,
                         observation.effectiveAt.map { String($0.timeIntervalSince1970) } ?? "", observation.effectiveUntil.map { String($0.timeIntervalSince1970) } ?? ""]
        // Preserve legacy fingerprints when no authoritative all-day metadata exists.
        if let isAllDay = observation.isAllDay { semantics.append("allDay:\(isAllDay)") }
        // Length-prefixed fields avoid concatenation collisions.
        let key = semantics.map { "\($0.utf8.count):\($0)" }.joined()
        let fingerprint = SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
        let expiry = min(now.addingTimeInterval(InformationLimits.retention), max(now.addingTimeInterval(86400), (observation.effectiveUntil ?? observation.effectiveAt ?? now.addingTimeInterval(6 * 86400)).addingTimeInterval(86400)))
        let kind = observation.state == .cancelled ? InformationKind.cancellation
            : observation.kindHint ?? (source == .calendar ? .eventUpdate : source == .reminders ? .reminderChange : .generalUpdate)
        return .init(id: UUID(), source: source, externalID: observation.externalID, kind: kind,
                     title: title, location: location, entities: entities, sourceUpdatedAt: observation.modifiedAt, observedAt: now,
                     effectiveAt: observation.effectiveAt, effectiveUntil: observation.effectiveUntil, expiresAt: expiry,
                     sensitivity: max(.personal, decision.sensitivity), fingerprint: fingerprint, objectState: observation.state,
                     supersedes: nil, isSuperseded: false, normalizationVersion: 1, isAllDay: observation.isAllDay)
    }
}

/// A calendar date explicitly associated with shipping or delivery in authorized
/// email content. The UTC anchor preserves the stated day across device time zones.
struct MailOrderDate: Codable, Equatable, Sendable {
    enum Kind: String, Codable, Sendable {
        case ships, delivery, estimate
    }

    let kind: Kind
    let day: Date

    static let entityPrefix = "mail-order-date:"
    static let timeZone = TimeZone(secondsFromGMT: 0)!
    private static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar
    }

    var isValid: Bool {
        day.timeIntervalSince1970.isFinite
            && (2000...2100).contains(Self.calendar.component(.year, from: day))
            && Self.calendar.startOfDay(for: day) == day
    }

    var entity: String {
        let parts = Self.calendar.dateComponents([.year, .month, .day], from: day)
        return Self.entityPrefix + kind.rawValue + ":" + String(format: "%04d-%02d-%02d",
            parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    static func fromEntities(_ entities: [String]) -> Self? {
        guard entities.contains("email-body-summary"), !entities.contains("email-subject-only") else { return nil }
        let tags = entities.filter { $0.hasPrefix(entityPrefix) }
        guard tags.count == 1, let tag = tags.first else { return nil }
        let fields = tag.dropFirst(entityPrefix.count).split(separator: ":")
        guard fields.count == 2, let kind = Kind(rawValue: String(fields[0])),
              let date = parse(String(fields[1]), receivedAt: nil) else { return nil }
        return Self(kind: kind, day: date)
    }

    static func extract(from body: String, receivedAt: Date) -> Self? {
        let text = body.prefix(8_000).split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
            .prefix { line in
                let value = line.trimmingCharacters(in: .whitespaces).lowercased()
                return !value.hasPrefix("-----original message")
                    && !value.hasPrefix("---------- forwarded message")
                    && value != "begin forwarded message:"
                    && !(value.hasPrefix("on ") && value.hasSuffix(" wrote:"))
            }.joined(separator: "\n")
        // Require a shipping or delivery phrase immediately before a whole date.
        // Quoted replies and ranges do not establish a single current date.
        let pattern = #"(?im)^[ \t]*(estimated delivery(?: date)?|expected delivery(?: date)?|delivery date|(?:your (?:order|package) )?(?:will ship|ships)(?: on)?|(?:your (?:order|package) )?(?:will arrive|arrives|will be delivered|is scheduled for delivery)(?: on)?|scheduled delivery)[ \t]*(?:[:–-][ \t]*|[ \t]+)([^\r\n]+)$"#
        guard let expression = try? NSRegularExpression(pattern: pattern) else { return nil }
        var results: [Self] = []
        for match in expression.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let labelRange = Range(match.range(at: 1), in: text),
                  let valueRange = Range(match.range(at: 2), in: text) else { continue }
            let label = text[labelRange].lowercased()
            let value = text[valueRange].trimmingCharacters(in: .whitespacesAndNewlines)
                .trimmingCharacters(in: CharacterSet(charactersIn: "."))
            guard let day = parse(value, receivedAt: receivedAt) else { continue }
            let kind: Kind = if label.contains("ship") { .ships }
                else if label.hasPrefix("estimated") || label.hasPrefix("expected") { .estimate }
                else { .delivery }
            let candidate = Self(kind: kind, day: day)
            if !results.contains(candidate) { results.append(candidate) }
        }
        let deliveries = results.filter { $0.kind != .ships }
        let preferred = deliveries.isEmpty ? results : deliveries
        guard let first = preferred.first, preferred.allSatisfy({ $0.day == first.day }) else { return nil }
        return preferred.first { $0.kind == .estimate } ?? first
    }

    private static func parse(_ value: String, receivedAt: Date?) -> Date? {
        let formats = ["yyyy-MM-dd", "MMMM d, yyyy", "MMMM d yyyy", "d MMMM yyyy",
                       "MMM d, yyyy", "MMM d yyyy", "d MMM yyyy"]
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = calendar
        formatter.timeZone = timeZone
        formatter.isLenient = false

        func exactDate(_ text: String, formats: [String]) -> Date? {
            for format in formats {
                formatter.dateFormat = format
                if let date = formatter.date(from: text),
                   formatter.string(from: date).caseInsensitiveCompare(text) == .orderedSame,
                   (2000...2100).contains(calendar.component(.year, from: date)) {
                    return date
                }
            }
            return nil
        }

        if let explicit = exactDate(value, formats: formats) { return explicit }
        guard let receivedAt, receivedAt.timeIntervalSince1970.isFinite else { return nil }
        let year = calendar.component(.year, from: receivedAt)
        let receivedDay = calendar.startOfDay(for: receivedAt)
        for candidateYear in [year, year + 1] {
            if let date = exactDate(value + " " + String(candidateYear),
                                    formats: ["MMMM d yyyy", "d MMMM yyyy", "MMM d yyyy", "d MMM yyyy"]),
               (-7 * 86_400.0...120 * 86_400.0).contains(date.timeIntervalSince(receivedDay)) {
                return date
            }
        }
        return nil
    }
}

/// Local hints only. A message timestamp is never a promised deadline.
enum ConversationCue: String, Codable, Sendable {
    case request = "communication-request"
    case promise = "communication-promise"
    case meeting = "communication-meeting"

    /// Imperative phrases indicating someone asked for something or gave an action item.
    private static let requestTriggers: [String] = [
        "can you", "could you", "please", "make sure", "don't forget",
        "do check", "send me", "share the", "review the", "submit the",
        "ping me", "let me know", "call me", "look into", "check this",
        "follow up", "update me"
    ]

    /// Phrases indicating the speaker made a promise or commitment.
    private static let promiseTriggers: [String] = [
        "i will", "i'll", "will do", "will send", "working on it",
        "on it", "sending now", "will check", "sharing shortly"
    ]

    /// Phrases indicating a scheduled call or meeting.
    private static let meetingTriggers: [String] = [
        "let's meet", "lets meet", "quick sync", "sync call", "zoom at",
        "call at", "meet at", "catch up at", "google meet", "huddle at"
    ]


    static func detect(_ text: String, outgoing: Bool) -> Self? {
        let words = text.prefix(500).lowercased().replacingOccurrences(of: "’", with: "'")
            .split { !$0.isLetter && !$0.isNumber && $0 != "'" }.joined(separator: " ")
        let body = " " + words + " "
        func contains(_ phrases: [String]) -> Bool {
            phrases.contains { body.contains(" " + $0 + " ") }
        }
        guard !contains(["do not", "don't need", "please don't", "can't", "will not", "won't", "cancelled", "canceled"]) else { return nil }
        if contains(meetingTriggers) { return .meeting }
        if outgoing { return contains(promiseTriggers) ? .promise : nil }
        return contains(requestTriggers) ? .request : nil
    }

    var suggestion: String {
        switch self {
        case .meeting: "Confirm the proposed time and check Calendar before adding a meeting."
        case .promise: "Check whether you’ve already recorded or fulfilled this possible commitment."
        case .request: "Check the thread for a reply and confirm the requested work and timing."
        }
    }
}

/// Match explicit project labels and ticket IDs only. Never infer identity from a
/// shared person, a common verb, or the day two events happened.
struct PreparedDayEntry: Sendable {
    let source: String
    let title: String
    let date: Date?

    var allDay = false

    static func groups(_ entries: [Self]) -> [(name: String, items: [Self])] {
        var buckets: [String: [Self]] = [:]
        var labels: [String: String] = [:]
        for entry in entries {
            let text = String(entry.title.prefix(300))
            guard let range = text.range(of: #"\b(?:(?i:project)\s+[\p{Lu}][\p{L}\d_-]{2,30}|[A-Z]{2,10}-[1-9]\d{0,8})\b"#, options: .regularExpression) else { continue }
            let label = text[range].split(whereSeparator: \.isWhitespace).joined(separator: " ")
            let key = label.lowercased()
            guard !["project update", "project review", "project meeting", "project status", "project deadline"].contains(key) else { continue }
            labels[key] = label
            buckets[key, default: []].append(entry)
        }
        return buckets.keys.sorted().compactMap { key in
            guard let items = buckets[key], let name = labels[key],
                  Set(items.map(\.source)).count > 1 else { return nil }
            return (name, items)
        }
    }
}
