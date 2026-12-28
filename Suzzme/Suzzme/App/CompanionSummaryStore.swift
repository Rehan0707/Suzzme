import CryptoKit
import FirebaseAuth
import FirebaseCore
import Foundation

/// Prepared facts and separately opted-in bounded JPEG previews may leave the
/// Mac. Original files, paths, source references, credentials and action capabilities
/// are excluded.
struct CompanionAttachmentPreview: Codable, Sendable, Equatable {
    let jpegBase64: String
    let isPDF: Bool
    var isValid: Bool {
        guard jpegBase64.utf8.count <= 2_800, let data = Data(base64Encoded: jpegBase64),
              data.count <= 2_000, data.count > 2 else { return false }
        return data.starts(with: [0xff, 0xd8])
    }
}

struct CompanionSummaryItem: Codable, Sendable, Equatable, Identifiable {
    let id: Int
    let title: String
    let detail: String
    let source: String
    let kind: ProactiveCandidateKind
    let effectiveAt: Date?
    var allDay: Bool? = nil
    var communicationCue: ConversationCue? = nil
    var readingScope: String? = nil
    var reviewNote: String? = nil
    var whyItMatters: String? = nil
    var suggestedNextStep: String? = nil
    var attachmentPreview: CompanionAttachmentPreview? = nil
    var orderDate: MailOrderDate? = nil

    func section(at now: Date) -> ProactiveBriefingSectionKind {
        ProactiveBriefingSectionKind.section(kind: kind, summary: title + " " + detail,
                                            effectiveAt: effectiveAt, now: now)
    }
}

struct CompanionSourceCheck: Codable, Sendable, Equatable {
    let source: String
    let status: String
    let checkedAt: Date?
    let needsAttention: Bool
}

/// A bounded, read-only projection. These records carry no provider IDs,
/// calendar notes, participants, draft text, or action arguments.
struct CompanionPreparedReview: Codable, Sendable, Equatable, Identifiable {
    enum Kind: String, Codable, Sendable { case meetingBrief, calendarOverlap }

    struct Event: Codable, Sendable, Equatable {
        let title: String
        let start: Date
        let end: Date

        var isValid: Bool {
            !title.isEmpty && title.count <= 120 && start < end
                && start.timeIntervalSince1970.isFinite && end.timeIntervalSince1970.isFinite
                && PrivacyEngine().classify(title).sensitivity < .sensitive
        }
    }

    static let limit = 3
    let id: String
    let kind: Kind
    let events: [Event]
    let checkedAt: Date
    let expiresAt: Date
    /// Seconds since Unix epoch. The database derives only a generic alert
    /// from this field and the opaque review ID.
    let notifyUntil: Int?

    var isValid: Bool {
        id.count == 64 && id.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
            && events.count == (kind == .meetingBrief ? 1 : 2) && events.allSatisfy(\.isValid)
            && checkedAt < expiresAt && expiresAt.timeIntervalSince(checkedAt) <= ProactiveLimits.briefingFreshness
            && events.allSatisfy { expiresAt <= (kind == .meetingBrief ? $0.start : $0.end) }
            && (notifyUntil.map {
                let deadline = Date(timeIntervalSince1970: TimeInterval($0))
                return deadline > checkedAt && deadline <= expiresAt && deadline.timeIntervalSince(checkedAt) <= 900
            } ?? true)
    }

    static func project(calendar: CalendarPreparation?, delegated: [MeetingPreparationTask], notify: Bool,
                        now: Date = .now) -> [Self] {
        let current = calendar?.current(at: now)
        var reviews: [Self] = []
        if let current, let conflict = current.conflict, let begins = conflict.events.map(\.interval.start).max(),
           let ends = conflict.events.map(\.interval.end).min(),
           let review = make(.calendarOverlap, events: conflict.events, checkedAt: current.checkedAt, endsAt: ends,
                            notify: notify && begins > now && begins.timeIntervalSince(now) <= 2 * 3_600, now: now) {
            reviews.append(review)
        }
        let requested = delegated.compactMap { task -> Self? in
            guard case let .ready(event) = task.result, let checkedAt = task.checkedAt, task.expiresAt > now else { return nil }
            return make(.meetingBrief, events: [event], checkedAt: checkedAt, endsAt: min(event.interval.start, task.expiresAt),
                        notify: notify, now: now)
        }
        let observed = current.map { prepared in
            prepared.briefs.compactMap {
                make(.meetingBrief, events: [$0], checkedAt: prepared.checkedAt, endsAt: $0.interval.start, notify: false, now: now)
            }
        } ?? []
        var seen = Set<String>()
        return Array((reviews + requested + observed).filter { seen.insert($0.id).inserted }.prefix(limit))
    }

    private static func make(_ kind: Kind, events: [CalendarPreparation.Event], checkedAt: Date, endsAt: Date,
                             notify: Bool, now: Date) -> Self? {
        let expiry = min(endsAt, checkedAt.addingTimeInterval(ProactiveLimits.briefingFreshness))
        guard checkedAt <= now, expiry > now else { return nil }
        let entries = events.map {
            Event(title: String($0.title.prefix(120)), start: $0.interval.start, end: $0.interval.end)
        }
        // Classify the whole local title before projecting it to a shorter form.
        guard events.allSatisfy({ PrivacyEngine().classify($0.title).sensitivity < .sensitive }) else { return nil }
        let identity = ([kind.rawValue] + events.map(\.id).sorted()).joined(separator: "|")
        let id = SHA256.hash(data: Data(identity.utf8)).map { String(format: "%02x", $0) }.joined()
        let notificationExpiry = min(expiry, checkedAt.addingTimeInterval(900)).timeIntervalSince1970.rounded(.down)
        let review = Self(id: id, kind: kind, events: entries, checkedAt: checkedAt, expiresAt: expiry,
                          notifyUntil: notify && notificationExpiry > now.timeIntervalSince1970 ? Int(notificationExpiry) : nil)
        return review.isValid ? review : nil
    }
}

struct CompanionSummary: Codable, Sendable, Equatable {
    let version: Int
    var generatedAt: Date
    let localDay: Date
    let timeZoneIdentifier: String
    let narration: String
    var items: [CompanionSummaryItem]
    let sources: [String]
    let limitations: [String]
    var delivery: CompanionSummaryDelivery?
    var checkedSources: [String]? = nil
    var origin: String? = nil
    var sourceChecks: [CompanionSourceCheck]? = nil
    var coverageStart: Date? = nil
    var coverageEnd: Date? = nil
    var preparedReviews: [CompanionPreparedReview]? = nil

    var isCloudAgenda: Bool { origin == "cloudAgenda" }

    var isPartial: Bool { limitations.contains { !$0.hasPrefix("Only part of your ") } }

    func visiblePreparedReviews(at now: Date) -> [CompanionPreparedReview] {
        guard !isCloudAgenda else { return [] }
        return preparedReviews?.filter { $0.checkedAt <= now && now < $0.expiresAt } ?? []
    }

    func archivedSummary() -> Self {
        var copy = self
        copy.preparedReviews = nil
        return copy
    }

    func hasSameVisibleContent(as other: Self, includePreviews: Bool) -> Bool {
        func comparableItems(_ items: [CompanionSummaryItem]) -> [CompanionSummaryItem] {
            guard !includePreviews else { return items }
            return items.map { item in
                var item = item
                item.attachmentPreview = nil
                return item
            }
        }
        func comparableChecks(_ checks: [CompanionSourceCheck]?) -> [CompanionSourceCheck]? {
            checks?.map { .init(source: $0.source, status: $0.status, checkedAt: nil, needsAttention: $0.needsAttention) }
        }
        let reviews = preparedReviews ?? []
        let previousReviews = other.preparedReviews ?? []
        let sameReviews = reviews.count == previousReviews.count && zip(reviews, previousReviews).allSatisfy { current, previous in
            current.id == previous.id && current.events == previous.events
                && (current.notifyUntil == nil || previous.notifyUntil != nil)
                && (current.expiresAt <= previous.expiresAt || previous.expiresAt > generatedAt.addingTimeInterval(60))
        }
        return version == other.version && localDay == other.localDay && timeZoneIdentifier == other.timeZoneIdentifier
            && origin == other.origin && narration == other.narration && sources == other.sources
            && limitations == other.limitations && checkedSources == other.checkedSources
            && comparableItems(items) == comparableItems(other.items)
            && comparableChecks(sourceChecks) == comparableChecks(other.sourceChecks)
            && delivery?.schedule == other.delivery?.schedule
            && delivery?.urgentUpdates.map(\.id) == other.delivery?.urgentUpdates.map(\.id)
            && delivery?.urgentUpdates.map(\.text) == other.delivery?.urgentUpdates.map(\.text)
            && sameReviews
    }

    init(version: Int, generatedAt: Date, localDay: Date, timeZoneIdentifier: String,
         narration: String, items: [CompanionSummaryItem], sources: [String], limitations: [String], delivery: CompanionSummaryDelivery? = nil) {
        self.version = version
        self.generatedAt = generatedAt
        self.localDay = localDay
        self.timeZoneIdentifier = timeZoneIdentifier
        self.narration = narration
        self.items = items
        self.sources = sources
        self.limitations = limitations
        self.delivery = delivery
    }

    init?(snapshot: ProactiveSnapshot, preferences: ProactivePreferences? = nil, profileName: String? = nil, sourceHealth: [InformationHealth] = [], attachmentPreviews: [String: CompanionAttachmentPreview] = [:]) {
        guard let day = snapshot.dailyContext else { return nil }
        version = 1
        generatedAt = day.generatedAt
        coverageStart = snapshot.briefing?.lookbackStart
        coverageEnd = snapshot.briefing?.lookbackStart == nil ? nil : snapshot.briefing?.informationCutoff
        localDay = day.localDay
        timeZoneIdentifier = day.timeZoneIdentifier ?? TimeZone.current.identifier
        sourceChecks = sourceHealth.filter {
            $0.enabled && InformationSourceID.dailySummarySources.contains($0.source)
        }.map { health in
            CompanionSourceCheck(source: health.source.title,
                status: health.state == .healthy ? (health.limited ? "Partially checked" : health.lastSuccess == nil ? "Not checked yet" : "Checked successfully") : health.state.label,
                checkedAt: health.lastSuccess,
                needsAttention: health.state != .healthy || health.limited || health.lastSuccess == nil)
        }.sorted { $0.source < $1.source }
        checkedSources = sourceHealth.filter {
            $0.enabled && $0.state == .healthy && !$0.limited && $0.lastSuccess != nil
                && InformationSourceID.dailySummarySources.contains($0.source)
        }.map { $0.source.title }.sorted()
        let recentIDs = snapshot.briefing.flatMap { briefing in
            briefing.lookbackStart.map { _ in Set(briefing.items.map(\.candidateID)) }
        }
        var seenUpdates: Set<String> = []
        let eligibleEntries = day.activeEntries.filter {
            (recentIDs?.contains($0.id) ?? true)
                && seenUpdates.insert(InformationSummaryPresentation.summaryKey($0.summary)).inserted
        }
        var representedSources: Set<String> = []
        let representatives = eligibleEntries.filter { representedSources.insert($0.source).inserted }
        let representativeIDs = Set(representatives.map(\.id))
        let sharedEntries = representatives + eligibleEntries.filter { !representativeIDs.contains($0.id) }
        let briefingSources = snapshot.briefing?.sourceEvidence ?? []
        let fallback = sharedEntries.isEmpty
            ? "Nothing new needs your attention in the sources checked."
            : "Your Mac found updates for today. Review them below."
        // Sharing is explicitly enabled by the account owner. Only the prepared
        // summary and bounded day items cross devices, never source files.
        let shareableNarration = snapshot.briefing?.narration ?? fallback
        narration = String(shareableNarration.prefix(ProactiveLimits.narrationCharacters))
        items = sharedEntries.prefix(12).enumerated().map { index, entry in
            let item = snapshot.briefing?.items.first { $0.candidateID == entry.id }
            return CompanionSummaryItem(id: index, title: InformationSummaryPresentation.boundedSummary(InformationSummaryPresentation.conciseSummary(entry.title), limit: 140),
                detail: InformationSummaryPresentation.boundedSummary(InformationSummaryPresentation.conciseSummary(entry.summary), limit: 300), source: Self.displaySource(entry.source),
                kind: entry.kind, effectiveAt: entry.effectiveAt, allDay: entry.isAllDay,
                communicationCue: entry.entities.compactMap(ConversationCue.init(rawValue:)).first,
                readingScope: entry.entities.contains("email-subject-only") ? "Email subject only"
                    : entry.entities.contains("email-body-summary") ? "Email content summarized on your Mac"
                    : entry.entities.contains("outgoing") ? "Outgoing message · prepared on your Mac"
                    : entry.entities.contains("incoming") ? "Incoming message · prepared on your Mac"
                    : "Prepared from selected source information",
                reviewNote: entry.summary.localizedCaseInsensitiveContains("needs review")
                    || entry.summary.localizedCaseInsensitiveContains("unreadable")
                    ? "Some details need review. Check the original source before acting." : nil,
                whyItMatters: item.map { InformationSummaryPresentation.boundedSummary($0.whyRelevant, limit: 300) },
                suggestedNextStep: ProactiveIntelligenceEngine.suggestedNextStep(kind: entry.kind,
                    summary: entry.summary, entities: entry.entities),
                attachmentPreview: attachmentPreviews[entry.id],
                orderDate: ProactiveIntelligenceEngine.isEmailSource(entry.source) ? MailOrderDate.fromEntities(entry.entities) : nil)
        }
        sources = Array(Set(items.map(\.source) + briefingSources.map(Self.displaySource))).sorted()
        limitations = Array((day.sourceLimitations + (snapshot.briefing?.healthLimitations ?? []))
            .reduce(into: [String]()) { result, value in
                if !result.contains(value) { result.append(value) }
            }.prefix(4).map { String($0.prefix(240)) })
        delivery = preferences.map { preferences in
            let shareableUpdates = snapshot.timeCriticalItems
            let updates = preferences.timeCriticalEnabled ? shareableUpdates.prefix(3).map { item in
                CompanionUrgentUpdate(
                    id: SHA256.hash(data: Data(item.candidateID.utf8)).map { String(format: "%02x", $0) }.joined(),
                    text: String(item.summary.prefix(400)), createdAt: snapshot.generatedAt,
                    expiresAt: snapshot.generatedAt.addingTimeInterval(900))
            } : []
            return CompanionSummaryDelivery(schedule: CompanionSummarySchedule(
                enabled: preferences.dailyBriefingEnabled, hour: preferences.briefingHour,
                minute: preferences.briefingMinute, timeZoneIdentifier: preferences.timeZoneIdentifier),
                urgentUpdates: updates)
        }
    }

    var isValid: Bool {
        version == 1 && items.count <= 12 && sources.count <= 16 && limitations.count <= 4
            && (delivery?.isValid ?? true)
            && narration.count <= ProactiveLimits.narrationCharacters
            && items.allSatisfy {
                $0.title.count <= 140 && $0.detail.count <= 300 && $0.source.count <= 40
                    && ($0.readingScope?.count ?? 0) <= 120 && ($0.reviewNote?.count ?? 0) <= 240
                    && ($0.whyItMatters?.count ?? 0) <= 300 && ($0.suggestedNextStep?.count ?? 0) <= 300
                    && ($0.orderDate?.isValid ?? true)
                    && ($0.attachmentPreview?.isValid ?? true)
                    && ($0.attachmentPreview == nil || $0.source == "WhatsApp")
            }
            && sources.allSatisfy { $0.count <= 40 }
            && (sourceChecks.map { $0.count <= 16 && $0.allSatisfy { $0.source.count <= 40 && $0.status.count <= 100 } } ?? true)
            && (coverageStart.map { $0 <= (coverageEnd ?? generatedAt) } ?? true)
            && (coverageEnd.map { $0 <= generatedAt.addingTimeInterval(300) } ?? true)
            && (checkedSources.map { $0.count <= 16 && $0.allSatisfy { $0.count <= 40 } } ?? true)
            && (preparedReviews.map { reviews in
                !isCloudAgenda && reviews.count <= CompanionPreparedReview.limit
                    && Set(reviews.map(\.id)).count == reviews.count
                    && reviews.allSatisfy { $0.isValid && $0.checkedAt <= generatedAt.addingTimeInterval(300) }
            } ?? true)
            && limitations.allSatisfy { $0.count <= 240 }
            && TimeZone(identifier: timeZoneIdentifier) != nil
            && generatedAt <= Date.now.addingTimeInterval(300)
    }

    private static func displaySource(_ value: String) -> String {
        switch value.lowercased() {
        case "calendar": "Calendar"
        case "reminders": "Reminders"
        case "gmail": "Gmail"
        case "whatsapp": "WhatsApp"
        case "mail": "Apple Mail"
        case "notes": "Apple Notes"
        case "localknowledge": "Local Knowledge"
        case "messages": "Messages"
        case "granola": "Granola"
        case "shared messages": "Shared messages"
        case "connectedapps", "connected apps": "Connected apps"
        case "watchedweb", "watched pages": "Watched pages"
        default: "Selected source"
        }
    }
}

/// Read-only answers grounded in account-owned summaries, never live-source claims.
enum CompanionSummaryAnswers {
    static func answer(_ question: String, summaries: [CompanionSummary], now: Date = .now) -> String? {
        let query = question.lowercased()
        let reviewQuestion = query.contains("help me review") || query.contains("review this saved update")
        let deadlineQuestion = query.contains("deadline") || query.contains("due") || query.contains("need my attention")
        let calendarQuestion = query.contains("calendar") || query.contains("schedule") || query.contains("meeting")
        let reminderQuestion = query.contains("reminder") || query.contains("task") || query.contains("to do")
        let mailQuestion = query.contains("email") || query.contains("inbox")
        let messageQuestion = query.contains("message") || query.contains("whatsapp")
        let replyQuestion = query.contains("unanswered") || query.contains("not answered") || query.contains("haven’t replied")
        let commitmentQuestion = query.contains("commitment") || query.contains("promise")
        let summaryQuestion = query.contains("what happened") || query.contains("summary") || query.contains("summar") || query.contains("my day")
            || query.contains("what matters") || query.contains("what did") || query.contains("what we")
        guard mailQuestion || messageQuestion || replyQuestion || commitmentQuestion || calendarQuestion || reminderQuestion || summaryQuestion || deadlineQuestion || reviewQuestion else { return nil }
        // Creating or changing something still belongs to the action pipeline.
        guard !["send ", "reply ", "create ", "delete ", "cancel ", "add ", "reschedule ", "mark "]
            .contains(where: { query.hasPrefix($0) }) else { return nil }
        let values = summaries.filter(\.isValid).sorted { $0.generatedAt > $1.generatedAt }
        var calendar = Calendar.current
        calendar.timeZone = values.first.flatMap { TimeZone(identifier: $0.timeZoneIdentifier) } ?? .current
        let daysAgo = query.contains("day before yesterday") ? 2 : query.contains("yesterday") ? 1 : 0
        let requestedDay = calendar.date(byAdding: .day, value: -daysAgo, to: now) ?? now
        let selected: CompanionSummary?
        if reviewQuestion && query.contains("saved summary date:") {
            selected = values.first {
                query.contains("saved summary date: " + $0.localDay.formatted(date: .abbreviated, time: .omitted).lowercased() + ".")
            }
        } else {
            selected = daysAgo > 0
                ? values.first { calendar.isDate($0.localDay, inSameDayAs: requestedDay) }
                : values.first
        }
        guard let selected else {
            return daysAgo > 0
                ? "There is no saved summary for \(requestedDay.formatted(date: .abbreviated, time: .omitted)). Open Suzzme on your Mac to prepare and share available updates."
                : "No saved summary has arrived yet. Open Suzzme on your Mac to prepare and share your day."
        }
        let heading = "Saved summary · " + selected.localDay.formatted(date: .complete, time: .omitted)
        let staleNote = daysAgo == 0 && !calendar.isDate(selected.localDay, inSameDayAs: now)
            ? "\nThis is the latest saved summary, not today’s. Turn on your Mac for newer updates.\n" : ""

        if reviewQuestion {
            guard let item = selected.items.first(where: { !$0.title.isEmpty && query.contains($0.title.lowercased()) }) else {
                return heading + "\n\nI couldn’t match that update to this saved summary. Open Daily Summary and choose the update to review."
            }
            let parts = [item.title, item.detail.isEmpty ? nil : item.detail,
                item.whyItMatters.map { "Why it matters: " + $0 },
                item.suggestedNextStep.map { "Next step: " + $0 },
                "Nothing has been submitted or changed. Review the original source on your Mac before acting."]
                .compactMap { $0 }
            return heading + staleNote + "\n\n" + parts.joined(separator: "\n\n")
        }
        if mailQuestion || messageQuestion || replyQuestion || commitmentQuestion {
            let matches = selected.items.filter { item in
                let mail = ["Gmail", "Apple Mail", "Outlook Mail"].contains(item.source)
                let message = ["WhatsApp", "Messages", "Shared messages", "Slack"].contains(item.source)
                if mailQuestion && !mail { return false }
                if messageQuestion && !message { return false }
                if query.contains("whatsapp") && item.source != "WhatsApp" { return false }
                if commitmentQuestion {
                    return item.kind == .commitment || item.communicationCue == .promise
                }
                if replyQuestion {
                    return item.communicationCue == .request
                }
                return true
            }
            let note = replyQuestion
                ? "Possible requests only. This saved summary cannot verify whether you replied."
                : "From prepared items only. Check the original before acting."
            let lines = matches.map { "• " + $0.source + " — " + $0.title }
            return heading + staleNote + "\n\n" + note + "\n\n" +
                (lines.isEmpty ? "No matching items in this saved summary." : lines.joined(separator: "\n"))
        }
        if summaryQuestion && !calendarQuestion && !reminderQuestion && !deadlineQuestion {
            let text = ProactiveIntelligenceEngine.cleanNarrationForDisplay(selected.narration, limitations: selected.limitations, for: selected.generatedAt)
            return heading + staleNote + "\n\n" + text
        }
        let source = deadlineQuestion ? "Deadlines and requests" : calendarQuestion ? "Calendar" : "Reminders"
        let items = selected.items.filter {
            if deadlineQuestion {
                let text = ($0.title + " " + $0.detail).lowercased()
                return [.deadline, .reminder, .commitment].contains($0.kind)
                    || (query.contains("attention") && $0.section(at: now) == .needsAttention)
                    || text.contains("deadline") || text.contains("due by") || text.contains("due on")
            }
            return $0.source.localizedCaseInsensitiveContains(source)
        }.sorted { ($0.effectiveAt ?? .distantFuture) < ($1.effectiveAt ?? .distantFuture) }
        guard !items.isEmpty else {
            if deadlineQuestion {
                return heading + "\n\nNo deadlines or requests were included in this saved summary. This reflects the sources and time window checked, not a live check of every deadline."
            }
            let checked = (selected.checkedSources ?? []).contains { $0.localizedCaseInsensitiveContains(source) }
            return heading + "\n\n" + (checked
                ? "No \(source.lowercased()) items were included in this saved summary."
                : "This saved summary has no verified \(source.lowercased()) details. On your Mac, check that \(source) is enabled and has access in Sources, then refresh Daily Summary.")
        }
        let details = items.map { item in
            let timing = item.effectiveAt.map { " · " + $0.formatted(date: .abbreviated, time: .shortened) } ?? ""
            return "• " + item.title + timing + (item.detail.isEmpty ? "" : "\n" + item.detail)
        }.joined(separator: "\n\n")
        return heading + staleNote + "\n\n" + source + "\n" + details + "\n\nBased on the saved summary, updated "
            + selected.generatedAt.formatted(date: .abbreviated, time: .shortened) + "."
    }
}

/// Firebase identity is verified by Supabase before its per-user RLS policies.
/// The local cache is keyed by UID and protected by iOS file protection.
enum CompanionSummaryStore {
    static var currentUser: User? { !FirebaseApp.isConfigured ? nil : Auth.auth().currentUser }

    static func load(expectedUID: String) async throws -> CompanionSummary? {
        let (url, key, user, token) = try await configuration()
        guard user.uid == expectedUID else { throw CompanionSummaryStoreError.noAccount }
        let transport = CompanionSummaryTransport(projectURL: url, publishableKey: key, uid: user.uid, token: token)
        let data = try await transport.load()
        try Task.checkCancellation()
        guard currentUser?.uid == expectedUID else { throw CompanionSummaryStoreError.noAccount }
        let rows = try decoder.decode([SummaryRow].self, from: data)
        guard rows.count <= 1 else { throw CompanionSummaryStoreError.invalidResponse }
        guard let row = rows.first else {
            try? FileManager.default.removeItem(at: cacheURL(for: user.uid))
            return nil
        }
        guard row.firebase_uid == expectedUID, row.payload.isValid else {
            throw CompanionSummaryStoreError.invalidResponse
        }
        if let cached = cached(for: user.uid) {
            if cached.generatedAt > row.payload.generatedAt { return cached }
            if cached == row.payload { return cached }
        }
        saveCache(row.payload, for: user.uid)
        return row.payload
    }

    private struct Receipt: Decodable {
        let iphone_received_at: String?
        let iphone_received_generation: String?
    }

    static func acknowledge(_ summary: CompanionSummary, expectedUID: String) async throws {
        let (url, key, user, token) = try await configuration()
        guard user.uid == expectedUID, currentUser?.uid == expectedUID else {
            throw CompanionSummaryStoreError.noAccount
        }
        let generation = ISO8601DateFormatter().string(from: summary.generatedAt)
        try await CompanionSummaryTransport(projectURL: url, publishableKey: key, uid: user.uid, token: token)
            .acknowledge(generation: generation)
    }

    static func receipt(expectedUID: String) async throws -> (receivedAt: Date, generation: Date)? {
        let (url, key, user, token) = try await configuration()
        guard user.uid == expectedUID else { throw CompanionSummaryStoreError.noAccount }
        let data = try await CompanionSummaryTransport(projectURL: url, publishableKey: key, uid: user.uid, token: token)
            .loadReceipt()
        let receipt = try JSONDecoder().decode([Receipt].self, from: data).first
        let formatter = ISO8601DateFormatter()
        guard let timestamp = receipt?.iphone_received_at,
              let generation = receipt?.iphone_received_generation.flatMap(formatter.date(from:)) else { return nil }
        formatter.formatOptions.insert(.withFractionalSeconds)
        let fractional = formatter.date(from: timestamp)
        formatter.formatOptions.remove(.withFractionalSeconds)
        guard let date = fractional ?? formatter.date(from: timestamp) else { return nil }
        return (date, generation)
    }

    #if os(macOS)
    static func pending(for uid: String) -> CompanionSummary? {
        guard let data = try? Data(contentsOf: pendingURL(for: uid)),
              let summary = try? decoder.decode(CompanionSummary.self, from: data), summary.isValid else { return nil }
        return summary
    }

    static func savePending(_ summary: CompanionSummary, for uid: String) throws {
        let url = pendingURL(for: uid)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try encoder.encode(summary).write(to: url, options: .atomic)
    }

    static func removePending(for uid: String) {
        try? FileManager.default.removeItem(at: pendingURL(for: uid))
    }

    private static func pendingURL(for uid: String) -> URL {
        cacheURL(for: uid).deletingPathExtension().appendingPathExtension("pending.json")
    }
    #endif

    static func publish(_ summary: CompanionSummary, expectedUID: String) async throws {
        var summary = summary
        #if os(macOS)
        if !CompanionSummarySharing.previewsEnabled(for: expectedUID) {
            for index in summary.items.indices { summary.items[index].attachmentPreview = nil }
        }
        #endif
        guard summary.isValid else { throw CompanionSummaryStoreError.invalidResponse }
        let (url, key, user, token) = try await configuration()
        guard user.uid == expectedUID else { throw CompanionSummaryStoreError.noAccount }
        // A restored Firebase session may predate account storage setup. Ensure
        // the parent row exists before the summary's foreign-key upsert.
        try await SupabaseAccountStore.save(user)
        guard currentUser?.uid == expectedUID else { throw CompanionSummaryStoreError.noAccount }
        #if os(macOS)
        if !CompanionSummarySharing.preparedReviewsEnabled(for: expectedUID) || CalendarContextSource.status != .authorized {
            summary.preparedReviews = nil
        } else {
            summary.preparedReviews = summary.preparedReviews.map { $0.filter { $0.expiresAt > .now } }
        }
        #endif
        try await CompanionSummaryTransport(projectURL: url, publishableKey: key, uid: user.uid, token: token)
            .publish(summary)
        // Only report a shared summary after the same account can read back
        // the exact published payload through the phone's authenticated path.
        let expected = try decoder.decode(CompanionSummary.self, from: encoder.encode(summary))
        guard let received = try await load(expectedUID: expectedUID), received == expected else {
            throw CompanionSummaryStoreError.invalidResponse
        }
    }

    static func removeSharedSummary(expectedUID: String) async throws {
        let (url, key, user, token) = try await configuration()
        guard user.uid == expectedUID else { throw CompanionSummaryStoreError.noAccount }
        try await CompanionSummaryTransport(projectURL: url, publishableKey: key, uid: user.uid, token: token)
            .remove()
        removeCache(for: user.uid)
    }

    static func cached(for uid: String) -> CompanionSummary? {
        guard let data = try? Data(contentsOf: cacheURL(for: uid)),
              let summary = try? decoder.decode(CompanionSummary.self, from: data), summary.isValid else { return nil }
        return summary
    }

    /// These are summaries previously received by this device for this account.
    static func cachedDays(for uid: String) -> [CompanionSummary] {
        guard let data = try? Data(contentsOf: historyURL(for: uid)),
              let summaries = try? decoder.decode([CompanionSummary].self, from: data) else { return [] }
        return summaries.filter { $0.isValid && Date.now.timeIntervalSince($0.generatedAt) < ProactiveLimits.briefingRetention }
            .map { $0.archivedSummary() }
    }

    static func removeCache(for uid: String) {
        try? FileManager.default.removeItem(at: cacheURL(for: uid))
        try? FileManager.default.removeItem(at: historyURL(for: uid))
    }

    private static func saveCache(_ summary: CompanionSummary, for uid: String) {
        guard let data = try? encoder.encode(summary) else { return }
        let url = cacheURL(for: uid)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        var calendar = Calendar.current
        calendar.timeZone = TimeZone(identifier: summary.timeZoneIdentifier) ?? .current
        var history = cachedDays(for: uid).filter { !calendar.isDate($0.localDay, inSameDayAs: summary.localDay) }
        history.insert(summary.archivedSummary(), at: 0)
        if let historyData = try? encoder.encode(Array(history.prefix(ProactiveLimits.storedBriefings))) {
            #if os(iOS)
            try? historyData.write(to: historyURL(for: uid), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            #else
            try? historyData.write(to: historyURL(for: uid), options: .atomic)
            #endif
        }
        #if os(iOS)
        try? data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        #else
        try? data.write(to: url, options: .atomic)
        #endif
    }

    private static func historyURL(for uid: String) -> URL {
        cacheURL(for: uid).deletingPathExtension().appendingPathExtension("history.json")
    }

    private static func cacheURL(for uid: String) -> URL {
        let digest = SHA256.hash(data: Data(uid.utf8)).map { String(format: "%02x", $0) }.joined()
        let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return root.appending(path: "Suzzme/CompanionSummaries/\(digest).json")
    }

    static func configuration() async throws -> (URL, String, User, String) {
        guard let rawURL = Bundle.main.object(forInfoDictionaryKey: "SupabaseURL") as? String,
              let url = URL(string: rawURL), url.scheme == "https",
              let key = Bundle.main.object(forInfoDictionaryKey: "SupabasePublishableKey") as? String,
              !key.isEmpty, !key.contains("$(") else { throw CompanionSummaryStoreError.configuration }
        guard let user = currentUser else { throw CompanionSummaryStoreError.noAccount }
        let token = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<String, Error>) in
            user.getIDToken { token, error in
                if let error { continuation.resume(throwing: error) }
                else if let token { continuation.resume(returning: token) }
                else { continuation.resume(throwing: CompanionSummaryStoreError.unavailable) }
            }
        }
        try Task.checkCancellation()
        guard currentUser?.uid == user.uid else { throw CompanionSummaryStoreError.noAccount }
        return (url, key, user, token)
    }

    private static var encoder: JSONEncoder {
        let value = JSONEncoder()
        value.dateEncodingStrategy = .iso8601
        return value
    }
    private static var decoder: JSONDecoder {
        let value = JSONDecoder()
        value.dateDecodingStrategy = .iso8601
        return value
    }

    private struct SummaryRow: Decodable {
        let firebase_uid: String
        let payload: CompanionSummary
    }
}

#if os(macOS)
enum CompanionSummarySharing {
    static func preparedReviewsEnabled(for uid: String) -> Bool {
        UserDefaults.standard.bool(forKey: "suzzme.companion.preparedReviews.\(uid)")
    }
    static func setPreparedReviewsEnabled(_ enabled: Bool, for uid: String) {
        UserDefaults.standard.set(enabled, forKey: "suzzme.companion.preparedReviews.\(uid)")
    }
    static func previewsEnabled(for uid: String) -> Bool {
        UserDefaults.standard.bool(forKey: "suzzme.companion.previews.\(uid)")
    }
    static func setPreviewsEnabled(_ enabled: Bool, for uid: String) {
        UserDefaults.standard.set(enabled, forKey: "suzzme.companion.previews.\(uid)")
    }
    static func isEnabled(for uid: String) -> Bool {
        UserDefaults.standard.bool(forKey: key(for: uid))
    }
    static func setEnabled(_ enabled: Bool, for uid: String) {
        UserDefaults.standard.set(enabled, forKey: key(for: uid))
    }
    static func needsRemoval(for uid: String) -> Bool {
        UserDefaults.standard.bool(forKey: removalKey(for: uid))
    }
    static func setNeedsRemoval(_ needed: Bool, for uid: String) {
        UserDefaults.standard.set(needed, forKey: removalKey(for: uid))
    }
    private static func key(for uid: String) -> String { "suzzme.companion.share.\(uid)" }
    private static func removalKey(for uid: String) -> String { "suzzme.companion.remove.\(uid)" }
}
#endif
