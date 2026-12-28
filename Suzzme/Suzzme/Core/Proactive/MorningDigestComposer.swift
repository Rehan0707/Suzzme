import Foundation

/// Represents a tailored, oral-optimized morning briefing script.
struct MorningDigestScript: Sendable, Equatable {
    let headline: String
    let spokenNarration: String
    let estimatedDurationSeconds: Int
    let hasTimeCriticalItems: Bool
    let activeProject: String?
}

/// Synthesizes an oral-optimized morning digest script from grounded briefing context and personal memory.
/// Follows the OpenJarvis morning_digest pattern: strict word budget (~150-200 words), zero visual markdown,
/// prioritized pacing (greeting -> focus project -> urgent tasks -> upcoming schedule -> inbox updates).
enum MorningDigestComposer {
    static func compose(
        from briefing: ProactiveBriefing,
        activeProject: String? = nil,
        meetingPreference: String? = nil,
        profileName: String? = nil,
        now: Date = .now,
        calendar: Calendar = .current,
        recentMeetings: [GranolaMeeting] = [],
        recentNotes: [LocalKnowledgeNote] = []
    ) -> MorningDigestScript {
        let hour = calendar.component(.hour, from: now)
        let salutation = (hour >= 5 && hour < 12) ? "Good morning" : (hour >= 12 && hour < 17) ? "Good afternoon" : "Good evening"
        let name = profileName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let greeting = name.isEmpty ? "\(salutation)." : "\(salutation), \(name)."

        var sentences: [String] = [greeting]

        // 1. Memory Focus: Ground in active main project
        if let project = activeProject?.trimmingCharacters(in: .whitespacesAndNewlines), !project.isEmpty {
            sentences.append("Your focus project today is \(project).")
        }

        let items = briefing.items
        let timeCritical = items.filter { $0.delivery == .timeCritical || $0.kind == .deadline || $0.kind == .reminder }
        let schedule = items.filter { [.schedule, .scheduleChange, .cancellation].contains($0.kind) }
        let inbox = items.filter { $0.sourceEvidence.contains("gmail") || $0.sourceEvidence.contains("mail") || $0.sourceEvidence.contains("whatsapp") || $0.sourceEvidence.contains("messages") }
        let meetingItems = items.filter { $0.sourceEvidence.contains("granola") }
        let noteItems = items.filter { $0.sourceEvidence.contains("notes") || $0.sourceEvidence.contains("localKnowledge") }

        // 2. Urgent / Time-Critical Tasks
        if !timeCritical.isEmpty {
            let taskCount = timeCritical.count
            let lead = taskCount == 1 ? "You have one priority item to take care of." : "You have \(taskCount) priority items."
            sentences.append(lead)
            for item in timeCritical.prefix(2) {
                sentences.append(cleanSpokenText(item.summary))
            }
        }

        // 3. Today's Schedule & Meeting Preferences
        if !schedule.isEmpty {
            let nextEvents = schedule.sorted { ($0.effectiveTime ?? .distantFuture) < ($1.effectiveTime ?? .distantFuture) }
            if let first = nextEvents.first, let time = first.effectiveTime {
                let timeStr = ProactiveDatePresentation.label(time, isAllDay: first.isAllDay == true, relativeTo: now, calendar: calendar)
                sentences.append("On your calendar, \(cleanSpokenText(first.summary)) is scheduled for \(timeStr).")
            } else if let first = nextEvents.first {
                sentences.append("On your calendar: \(cleanSpokenText(first.summary)).")
            }
            if nextEvents.count > 1 {
                sentences.append("You have \(nextEvents.count) events in total on your schedule.")
            }
            if let pref = meetingPreference, !pref.isEmpty {
                sentences.append("Keeping your preference for \(pref) meetings in mind.")
            }
        } else {
            sentences.append("Your calendar is completely open today.")
        }

        // 4. Meeting Highlights & Action Items (Granola)
        if let topMeeting = recentMeetings.first {
            if let firstAction = topMeeting.actionItems.first, !firstAction.isEmpty {
                sentences.append("From your meeting '\(cleanSpokenText(topMeeting.title))', action item: \(cleanSpokenText(firstAction)).")
            } else if !topMeeting.enhancedSummary.isEmpty {
                sentences.append("From your meeting '\(cleanSpokenText(topMeeting.title))': \(cleanSpokenText(topMeeting.enhancedSummary)).")
            }
        } else if let firstMeetingItem = meetingItems.first {
            sentences.append("From your recent meeting: \(cleanSpokenText(firstMeetingItem.summary)).")
        }

        // 5. Recent Note Highlights (Apple Notes / Obsidian)
        if let topNote = recentNotes.first {
            sentences.append("You have recent notes in '\(cleanSpokenText(topNote.title))'.")
        } else if let firstNoteItem = noteItems.first {
            sentences.append("From your notes: \(cleanSpokenText(firstNoteItem.summary)).")
        }

        // 6. Inbox Highlights
        if !inbox.isEmpty {
            let inboxCount = inbox.count
            sentences.append(inboxCount == 1 ? "There is one message requiring attention." : "There are \(inboxCount) messages worth reviewing in your summary.")
        }

        // 7. Source limitations if any
        if let limitation = briefing.healthLimitations.first {
            sentences.append(cleanSpokenText(limitation))
        }

        // Assemble and cap to ~180-200 words
        let spoken = enforceWordBudget(sentences.joined(separator: " "), maxWords: 190)
        let wordCount = spoken.split(separator: " ").count
        let duration = max(Int(Double(wordCount) / 2.5), 15)

        let headline: String
        if !timeCritical.isEmpty {
            headline = "\(timeCritical.count) priority \(timeCritical.count == 1 ? "task" : "tasks") · \(schedule.count) \(schedule.count == 1 ? "event" : "events")"
        } else if !schedule.isEmpty {
            headline = "\(schedule.count) \(schedule.count == 1 ? "event" : "events") scheduled today"
        } else if !meetingItems.isEmpty || !recentMeetings.isEmpty {
            let mCount = max(meetingItems.count, recentMeetings.count)
            headline = "\(mCount) meeting \(mCount == 1 ? "takeaway" : "takeaways") to review"
        } else {
            headline = "Calendar is open today"
        }

        return MorningDigestScript(
            headline: headline,
            spokenNarration: spoken,
            estimatedDurationSeconds: duration,
            hasTimeCriticalItems: !timeCritical.isEmpty,
            activeProject: activeProject
        )
    }

    /// Strips markdown characters, hashtags, bullets, emojis, and brackets to produce clear speech.
    static func cleanSpokenText(_ text: String) -> String {
        var clean = text
        clean = clean.replacingOccurrences(of: #"[#*_`~\[\]\(\)]"#, with: "", options: .regularExpression)
        clean = clean.replacingOccurrences(of: #"^\s*[-*•]\s*"#, with: "", options: .regularExpression)
        clean = clean.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        return clean.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func enforceWordBudget(_ text: String, maxWords: Int) -> String {
        let words = text.split(separator: " ")
        guard words.count > maxWords else { return text }
        let truncated = words.prefix(maxWords).joined(separator: " ")
        if let lastPunctuation = truncated.lastIndex(where: { [".", "!", "?"].contains($0) }) {
            return String(truncated[...lastPunctuation])
        }
        return truncated + "."
    }
}

