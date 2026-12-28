#if os(macOS)
import Foundation

/// Represents an extracted actionable item or scheduled meeting from a WhatsApp chat conversation.
struct WhatsAppExtractedInsight: Sendable, Equatable {
    enum InsightKind: Sendable, Equatable {
        case request(requester: String)
        case promise(speaker: String)
        case meeting(time: Date?, participants: String)
    }

    let kind: InsightKind
    let title: String
    let detail: String
    let date: Date?
    let kindHint: InformationKind
}

/// Parses conversational WhatsApp chat text to identify grounded action items,
/// requests, commitments, and mentioned meeting times while strictly preserving attribution.
enum WhatsAppMessageParser {

    /// Extracts actionable insights from a formatted WhatsApp conversation transcript.
    /// Format expected: `Speaker: Message text`
    static func extractInsights(
        chatName: String,
        text: String,
        referenceDate: Date = .now,
        calendar: Calendar = .current,
        outgoing: Bool? = nil
    ) -> [WhatsAppExtractedInsight] {
        var insights: [WhatsAppExtractedInsight] = []
        let lines = text.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        for line in lines {
            // Parse "Speaker: message"
            guard let colonIndex = line.firstIndex(of: ":") else { continue }
            let speaker = String(line[..<colonIndex]).trimmingCharacters(in: .whitespaces)
            let rawMessage = String(line[line.index(after: colonIndex)...]).trimmingCharacters(in: .whitespaces)
            guard !speaker.isEmpty, !rawMessage.isEmpty else { continue }
            let sent = outgoing ?? (speaker.caseInsensitiveCompare("You") == .orderedSame)
            let cue = ConversationCue.detect(rawMessage, outgoing: sent)

            // 1. Check for Meeting / Call Mentions
            if cue == .meeting {
                let time = extractTime(from: rawMessage, referenceDate: referenceDate, calendar: calendar)
                let contactName = sent ? chatName : speaker
                let title = "WhatsApp · Possible meeting with \(contactName): \(rawMessage.prefix(140))"
                let detail = String(rawMessage.prefix(180))
                insights.append(WhatsAppExtractedInsight(
                    kind: .meeting(time: time, participants: contactName),
                    title: title,
                    detail: detail,
                    date: time ?? referenceDate,
                    kindHint: .eventUpdate
                ))
                continue
            }

            // 2. Check for Promises made by "You"
            if sent {
                if cue == .promise {
                    let cleaned = cleanActionText(rawMessage)
                    let title = "WhatsApp · Possible commitment to \(chatName): \(cleaned)"
                    insights.append(WhatsAppExtractedInsight(
                        kind: .promise(speaker: "You"),
                        title: String(title.prefix(200)),
                        detail: rawMessage,
                        date: referenceDate,
                        kindHint: .reminderChange
                    ))
                    continue
                }
            }

            // 3. Check for Requests made by the other contact
            if !sent {
                if cue == .request {
                    let cleaned = cleanActionText(rawMessage)
                    let title = "WhatsApp · \(speaker) requested: \(cleaned)"
                    insights.append(WhatsAppExtractedInsight(
                        kind: .request(requester: speaker),
                        title: String(title.prefix(200)),
                        detail: rawMessage,
                        date: referenceDate,
                        kindHint: .reminderChange
                    ))
                }
            }
        }

        // Return up to 3 most relevant actionable insights per chat window
        return Array(insights.suffix(3))
    }

    /// Cleans and formats conversational message text into a concise task title.
    private static func cleanActionText(_ text: String) -> String {
        var clean = text
        for trigger in ["can you please ", "could you please ", "please ", "can you ", "could you ", "make sure to ", "don't forget to "] {
            if let range = clean.range(of: trigger, options: .caseInsensitive) {
                clean.removeSubrange(range)
            }
        }
        let firstLetter = clean.prefix(1).uppercased()
        let rest = clean.dropFirst()
        let result = firstLetter + rest
        return String(result.prefix(120))
    }

    /// Extracts approximate time from message strings like "at 4 PM", "at 3:30", "at 11am".
    private static func extractTime(from text: String, referenceDate: Date, calendar: Calendar) -> Date? {
        // Avoid guessing AM/PM or silently resolving a weekday to today.
        let lower = text.lowercased()
        guard let match = lower.firstMatch(of: /\b(today|tomorrow|sunday|monday|tuesday|wednesday|thursday|friday|saturday)\s+at\s+(1[0-2]|0?[1-9])(?::([0-5][0-9]))?\s*(am|pm)\b/),
              let hour = Int(match.2) else { return nil }
        let days = ["sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday"]
        let offset: Int
        if let index = days.firstIndex(of: String(match.1)) {
            offset = (index + 1 - calendar.component(.weekday, from: referenceDate) + 7) % 7
        } else { offset = match.1 == "tomorrow" ? 1 : 0 }
        guard let day = calendar.date(byAdding: .day, value: offset, to: referenceDate),
              let date = calendar.date(bySettingHour: hour % 12 + (match.4 == "pm" ? 12 : 0),
                                       minute: match.3.flatMap { Int($0) } ?? 0, second: 0, of: day,
                                       matchingPolicy: .strict),
              calendar.isDate(date, inSameDayAs: day), date >= referenceDate else { return nil }
        return date
    }
}
#endif
