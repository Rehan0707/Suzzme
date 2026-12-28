import Foundation
#if os(macOS)
import AppKit
#endif

// MARK: - Zoom Models

/// Represents a detected Zoom meeting with its connection metadata and participants.
struct ZoomMeetingDetail: Identifiable, Codable, Sendable, Equatable {
    let id: UUID
    let title: String
    let meetingID: String?
    let passcode: String?
    let joinURL: URL?
    let startTime: Date
    let endTime: Date?
    let attendees: [String]
    let notes: String
    let source: String

    var isLive: Bool {
        let now = Date.now
        if let end = endTime {
            return now >= startTime && now <= end
        }
        return now >= startTime && now <= startTime.addingTimeInterval(3600)
    }

    var isUpcomingSoon: Bool {
        let now = Date.now
        let windowStart = now.addingTimeInterval(-300) // 5m past
        let windowEnd = now.addingTimeInterval(1800)   // 30m ahead
        return startTime >= windowStart && startTime <= windowEnd
    }
}

/// An executive pre-meeting briefing card prepared for a Zoom call.
struct ZoomMeetingBrief: Identifiable, Codable, Sendable, Equatable {
    let id: UUID
    let meeting: ZoomMeetingDetail
    let executiveSummary: String
    let attendeeHighlights: [String]
    let whatToRemember: [String]
    let pendingAsks: [String]
    let generatedAt: Date

    init(
        id: UUID = UUID(),
        meeting: ZoomMeetingDetail,
        executiveSummary: String,
        attendeeHighlights: [String],
        whatToRemember: [String],
        pendingAsks: [String],
        generatedAt: Date = .now
    ) {
        self.id = id
        self.meeting = meeting
        self.executiveSummary = executiveSummary
        self.attendeeHighlights = attendeeHighlights
        self.whatToRemember = whatToRemember
        self.pendingAsks = pendingAsks
        self.generatedAt = generatedAt
    }
}

/// A commitment or request extracted from post-meeting notes or transcript.
struct ZoomMeetingActionItem: Identifiable, Codable, Sendable, Equatable {
    let id: UUID
    let meetingTitle: String
    let actionText: String
    let collaborator: String?
    let isUserCommitment: Bool
    let dueDate: Date?
    let priority: LearningBuddyPriority

    init(
        id: UUID = UUID(),
        meetingTitle: String,
        actionText: String,
        collaborator: String? = nil,
        isUserCommitment: Bool = true,
        dueDate: Date? = nil,
        priority: LearningBuddyPriority = .normal
    ) {
        self.id = id
        self.meetingTitle = meetingTitle
        self.actionText = actionText
        self.collaborator = collaborator
        self.isUserCommitment = isUserCommitment
        self.dueDate = dueDate
        self.priority = priority
    }
}

// MARK: - Zoom Meeting Intelligence Engine

/// 100% on-device AI system for Zoom meetings in Suzzme.
/// - Detects Zoom invitations from Calendar, Mail, Gmail, and WhatsApp.
/// - Prepares pre-meeting executive briefs on attendees, past threads, and pending asks.
/// - Observes active meeting status on macOS and timeline.
/// - Extracts commitments & next steps from post-meeting notes into LearningBuddy.
actor ZoomMeetingIntelligenceEngine {
    static let shared = ZoomMeetingIntelligenceEngine()

    private var cachedMeetings: [ZoomMeetingDetail] = []
    private var cachedBriefs: [UUID: ZoomMeetingBrief] = [:]
    private var activeActionItems: [ZoomMeetingActionItem] = []

    // MARK: - Ingestion & Link Detection

    /// Ingests InformationEvents (calendar, messages, mail) and parses any Zoom meeting links.
    @discardableResult
    func ingest(events: [InformationEvent], now: Date = .now) -> [ZoomMeetingDetail] {
        var found: [ZoomMeetingDetail] = []

        for event in events {
            guard event.freshness(at: now) != .expired && event.freshness(at: now) != .superseded else { continue }
            let combinedText = "\(event.title)\n\(event.location)"

            if let meeting = parseZoomMeeting(from: event, combinedText: combinedText, now: now) {
                found.append(meeting)
            }
        }

        // Deduplicate by meeting ID or title + start time
        var unique: [ZoomMeetingDetail] = []
        var seen = Set<String>()

        for m in (found + cachedMeetings).sorted(by: { $0.startTime < $1.startTime }) {
            let key = m.meetingID ?? "\(m.title):\(m.startTime.timeIntervalSince1970)"
            if seen.insert(key).inserted {
                // Keep upcoming or recently finished meetings (within 24 hours)
                if m.startTime > now.addingTimeInterval(-86400) {
                    unique.append(m)
                }
            }
        }

        cachedMeetings = unique
        return unique
    }

    /// Finds the next upcoming or currently active Zoom meeting.
    func nextMeeting(now: Date = .now) -> ZoomMeetingDetail? {
        cachedMeetings.first { m in
            m.isLive || (m.startTime >= now && m.startTime <= now.addingTimeInterval(86400))
        }
    }

    /// Prepares a 30-second executive pre-meeting briefing for an upcoming Zoom meeting.
    func prepareBriefing(for meeting: ZoomMeetingDetail, insights: [LearnedSourceInsight] = []) -> ZoomMeetingBrief {
        if let existing = cachedBriefs[meeting.id],
           Date.now.timeIntervalSince(existing.generatedAt) < 1800 {
            return existing
        }

        var attendeeHighlights: [String] = []
        var whatToRemember: [String] = []
        var pendingAsks: [String] = []

        for attendee in meeting.attendees {
            let clean = ContactNameResolver.shared.resolve(handle: attendee)
            // Correlate with learned insights from WhatsApp, Gmail, Granola
            let matchingInsights = insights.filter { insight in
                if let collab = insight.collaborator, collab.localizedCaseInsensitiveContains(clean) || clean.localizedCaseInsensitiveContains(collab) {
                    return true
                }
                return false
            }

            if let recent = matchingInsights.first {
                attendeeHighlights.append("\(clean) · Last active on \(recent.source.rawValue.capitalized)")
                whatToRemember.append("\(clean): \(recent.topic)")
                if let ask = recent.pendingAsk {
                    pendingAsks.append("\(clean) requested: \(ask)")
                }
            } else {
                attendeeHighlights.append(clean)
            }
        }

        let summaryText: String
        let timeStr = meeting.startTime.formatted(date: .omitted, time: .shortened)
        if meeting.isLive {
            summaryText = "Zoom meeting active now: \(meeting.title). \(attendeeHighlights.count) participant\(attendeeHighlights.count == 1 ? "" : "s")."
        } else {
            summaryText = "Upcoming Zoom meeting at \(timeStr): \(meeting.title)."
        }

        let brief = ZoomMeetingBrief(
            meeting: meeting,
            executiveSummary: summaryText,
            attendeeHighlights: attendeeHighlights,
            whatToRemember: whatToRemember.isEmpty ? ["Prepare agenda items for discussion."] : whatToRemember,
            pendingAsks: pendingAsks,
            generatedAt: .now
        )

        cachedBriefs[meeting.id] = brief
        return brief
    }

    /// Extracts action items from meeting notes, transcripts, or user input.
    @discardableResult
    func extractActionItems(from notes: String, meetingTitle: String, now: Date = .now) -> [ZoomMeetingActionItem] {
        let lines = notes.components(separatedBy: .newlines)
        var items: [ZoomMeetingActionItem] = []

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }

            let lower = trimmed.lowercased()

            // User commitments ("I will...", "I promised...", "Action item for me:")
            let userCommitmentMarkers = ["i will", "i'll", "i promised", "i need to", "my action", "action item for me", "i am going to"]
            let isUser = userCommitmentMarkers.contains { lower.contains($0) }

            // Other attendee requests ("Alex to send...", "Sarah will...", "Alex to review...")
            let requestMarkers = ["promised", "action:", "todo:", "follow up", "will send", "will share", "deliver by", "to review", "to send", "to check", "to complete", "to prepare"]
            let hasNameToVerb = trimmed.range(of: #"^[A-Z][a-z]+\s+to\s+[a-z]+"#, options: .regularExpression) != nil
            let isAction = isUser || requestMarkers.contains { lower.contains($0) } || hasNameToVerb

            if isAction {
                let priority: LearningBuddyPriority = (lower.contains("urgent") || lower.contains("asap") || lower.contains("eod")) ? .urgent : .normal
                let item = ZoomMeetingActionItem(
                    meetingTitle: meetingTitle,
                    actionText: trimmed,
                    collaborator: isUser ? nil : extractCollaboratorName(from: trimmed),
                    isUserCommitment: isUser,
                    dueDate: nil,
                    priority: priority
                )
                items.append(item)
            }
        }

        activeActionItems.append(contentsOf: items)
        return items
    }

    /// Converts Zoom action items into forward LearningBuddy action plans.
    nonisolated func forwardActionPlans(from items: [ZoomMeetingActionItem]) -> [LearningBuddyActionPlan] {
        items.map { item in
            LearningBuddyActionPlan(
                title: "\(item.meetingTitle): \(String(item.actionText.prefix(60)))",
                detail: item.actionText,
                source: .calendar,
                collaborator: item.collaborator,
                suggestedResponse: item.collaborator.map { "Hi \($0), following up on our Zoom sync regarding \(item.actionText)." },
                category: item.isUserCommitment ? .createReminder : .followUp,
                priority: item.priority,
                estimatedMinutes: 20,
                suggestedPrompt: "Follow up on Zoom meeting action item: \(item.actionText)"
            )
        }
    }

    // MARK: - macOS Process & Status

    /// Checks if Zoom application is actively running on macOS.
    var isZoomAppRunning: Bool {
        #if os(macOS)
        return NSWorkspace.shared.runningApplications.contains { app in
            app.bundleIdentifier == "us.zoom.xos" || (app.localizedName?.localizedCaseInsensitiveContains("zoom") == true)
        }
        #else
        return false
        #endif
    }

    // MARK: - Link & Attendee Parsing Helpers

    private func parseZoomMeeting(from event: InformationEvent, combinedText: String, now: Date) -> ZoomMeetingDetail? {
        let (joinURL, meetingID, passcode) = extractZoomCredentials(from: combinedText)
        let hasZoomIndicator = joinURL != nil
            || combinedText.localizedCaseInsensitiveContains("zoom.us")
            || event.title.localizedCaseInsensitiveContains("zoom")
            || event.location.localizedCaseInsensitiveContains("zoom")

        guard hasZoomIndicator else { return nil }

        let attendees = event.entities.map { ContactNameResolver.shared.resolve(handle: $0) }
        let startTime = event.effectiveAt ?? event.observedAt
        let endTime = event.effectiveUntil

        return ZoomMeetingDetail(
            id: event.id,
            title: event.title,
            meetingID: meetingID,
            passcode: passcode,
            joinURL: joinURL,
            startTime: startTime,
            endTime: endTime,
            attendees: attendees,
            notes: event.location,
            source: event.source.rawValue.capitalized
        )
    }

    nonisolated func extractZoomCredentials(from text: String) -> (url: URL?, meetingID: String?, passcode: String?) {
        // Regex for Zoom URL
        let urlPattern = #"https?://(?:[a-zA-Z0-9.-]+\.)?zoom\.us/(?:j|my)/([a-zA-Z0-9_.-]+)(?:\?([a-zA-Z0-9_=&.-]+))?"#
        guard let regex = try? NSRegularExpression(pattern: urlPattern, options: .caseInsensitive) else {
            return (nil, nil, nil)
        }

        let nsString = text as NSString
        let match = regex.firstMatch(in: text, options: [], range: NSRange(location: 0, length: nsString.length))

        var joinURL: URL? = nil
        var meetingID: String? = nil
        var passcode: String? = nil

        if let match = match {
            let fullURLString = nsString.substring(with: match.range)
            joinURL = URL(string: fullURLString)

            if match.numberOfRanges > 1 && match.range(at: 1).location != NSNotFound {
                meetingID = nsString.substring(with: match.range(at: 1))
            }

            if match.numberOfRanges > 2 && match.range(at: 2).location != NSNotFound {
                let query = nsString.substring(with: match.range(at: 2))
                for item in query.components(separatedBy: "&") {
                    let parts = item.components(separatedBy: "=")
                    if parts.count == 2 && parts[0].lowercased() == "pwd" {
                        passcode = parts[1]
                    }
                }
            }
        }

        // If passcode was not in URL, search for "Passcode: XYZ" or "Password: XYZ"
        if passcode == nil {
            let passPattern = #"(?i)(?:passcode|password|pwd):\s*([a-zA-Z0-9@#$_-]+)"#
            if let passRegex = try? NSRegularExpression(pattern: passPattern) {
                if let passMatch = passRegex.firstMatch(in: text, options: [], range: NSRange(location: 0, length: nsString.length)),
                   passMatch.numberOfRanges > 1 {
                    passcode = nsString.substring(with: passMatch.range(at: 1))
                }
            }
        }

        return (joinURL, meetingID, passcode)
    }

    private func extractCollaboratorName(from text: String) -> String? {
        if let match = text.range(of: #"^([A-Z][a-z]+)\s+to\s+"#, options: .regularExpression) {
            let name = String(text[match].split(separator: " ").first ?? "")
            if !name.isEmpty {
                return ContactNameResolver.shared.resolve(handle: name)
            }
        }
        let parts = text.components(separatedBy: ":")
        if parts.count > 1 {
            let candidate = parts[0].trimmingCharacters(in: .whitespacesAndNewlines)
            if candidate.count < 30 && !candidate.contains(" ") {
                return ContactNameResolver.shared.resolve(handle: candidate)
            }
        }
        return nil
    }
}
