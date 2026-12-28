#if os(macOS)
import Foundation

/// Selects literal evidence from long notices before a single model call.
enum WhatsAppAnnouncementEvidence {
    static let promptLimit = 3_000
    private static let chunkLimit = 1_500
    private static let excerptLimit = chunkLimit / 2
    private static let summaryLimit = 1_450

    struct Selection {
        let prompt: String
        let fallback: String
        let needsReview: Bool
        let omittedDetails: Bool
        fileprivate let requiredExcerpts: [String]
        fileprivate let allowedDates: Set<String>

        func accepts(_ summary: String) -> Bool {
            guard summary.last.map({ ".!?".contains($0) }) == true,
                  summary.count <= WhatsAppAnnouncementEvidence.summaryLimit else { return false }
            let key = " " + InformationSummaryPresentation.summaryKey(summary) + " "
            let lead = InformationSummaryPresentation.summaryKey(String(summary.prefix(240)))
            // Preserve the whole changed instruction, including negation and
            // which date replaces which, rather than checking the date alone.
            return (requiredExcerpts.first.map { lead.contains(InformationSummaryPresentation.summaryKey($0)) } ?? true)
                && requiredExcerpts.allSatisfy {
                key.contains(" " + InformationSummaryPresentation.summaryKey($0) + " ")
            } && Set(WhatsAppAnnouncementEvidence.dates(in: summary)).isSubset(of: allowedDates)
        }
    }

    private struct Excerpt {
        let source: String
        let text: String
        let priority: Int
        let deadline: String?
        let dates: [String]

        var critical: Bool { priority >= 2 }
    }

    private static var correction: Regex<Substring> { #/(?i)\b(?:correction|corrected|revised|rescheduled|postponed|brought forward|moved (?:to|from)|new deadline|extended (?:to|until)|(?:time|date|venue|location|schedule|deadline) (?:has )?changed|cancelled|canceled|called off|will not take place)\b/# }
    private static var deadline: Regex<Substring> { #/(?i)\b(?:deadline|due (?:by|on|today|tomorrow)|(?:submit|apply|register|complete)\b.{0,80}\b(?:by|before|no later than))\b/# }
    private static var instruction: Regex<Substring> { #/(?i)\b(?:must|required|mandatory|bring|submit|register|install|report|confirm|venue)\b|https?:\/\//# }
    private static var date: Regex<Substring> { #/(?ix)\b(?:\d{4}-\d{2}-\d{2}|\d{1,2}[\/.-]\d{1,2}[\/.-]\d{2,4}|\d{1,2}(?:st|nd|rd|th)?\s+(?:jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)[a-z]*(?:\s+\d{4})?|(?:jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)[a-z]*\s+\d{1,2}(?:st|nd|rd|th)?(?:,?\s+\d{4})?|(?:\d{1,2}:)?\d{1,2}\s*(?:am|pm)|(?:[01]?\d|2[0-3]):[0-5]\d|today|tomorrow|tonight|(?:mon|tues|wednes|thurs|fri|satur|sun)day)\b/# }

    static func select(caption: String, attachment: String) throws -> Selection {
        try Task.checkCancellation()
        var excerpts: [Excerpt] = []
        var seen: Set<String> = []
        for (source, text) in [("Message", caption), ("Attachment", attachment)] {
            let units = evidenceUnits(in: text)
            var consumed: Set<Int> = []
            for chunk in chunks(of: units) {
                try Task.checkCancellation()
                for index in chunk {
                    guard consumed.insert(index).inserted else { continue }
                    let unit = units[index]
                    let hasChange = unit.firstMatch(of: correction) != nil
                    var scope = unit.firstMatch(of: deadline).map { _ in deadlineScope(unit) }
                    let unitDates = dates(in: unit)
                    let hasInstruction = unit.firstMatch(of: instruction) != nil
                    guard hasChange || scope != nil || hasInstruction || !unitDates.isEmpty || index == 0 else { continue }

                    var excerpt = unit
                    if (hasChange || scope != nil), unitDates.isEmpty, units.indices.contains(index + 1) {
                        let next = units[index + 1]
                        if next.count <= 160, !dates(in: next).isEmpty,
                           next.firstMatch(of: correction) == nil,
                           (scope == nil && hasChange) || next.firstMatch(of: deadline) == nil {
                            excerpt += " " + next
                            scope = scope ?? next.firstMatch(of: deadline).map { _ in deadlineScope(next) }
                            consumed.insert(index + 1)
                        }
                    } else if !hasInstruction && !unitDates.isEmpty && !hasChange && scope == nil && index > 0 {
                        let previous = units[index - 1]
                        if previous.count <= 120, dates(in: previous).isEmpty,
                           previous.firstMatch(of: correction) == nil, previous.firstMatch(of: deadline) == nil {
                            excerpt = previous + " " + excerpt
                        }
                    }
                    if scope == "", index > 0 {
                        let heading = units[index - 1]
                        if heading.count <= 70, heading.last.map({ !".!?".contains($0) }) == true,
                           heading.firstMatch(of: correction) == nil, heading.firstMatch(of: deadline) == nil,
                           dates(in: heading).isEmpty {
                            scope = InformationSummaryPresentation.summaryKey(heading)
                            excerpt = heading + " " + excerpt
                        }
                    }
                    let key = excerpt.split(whereSeparator: \.isWhitespace).joined(separator: " ").lowercased()
                    guard seen.insert(key).inserted else { continue }
                    excerpts.append(.init(source: source, text: excerpt,
                        priority: hasChange ? 3 : scope != nil ? 2 : hasInstruction || !unitDates.isEmpty ? 1 : 0,
                        deadline: scope, dates: dates(in: excerpt)))
                }
            }
        }

        let datedDeadlines = excerpts.filter { $0.deadline != nil && !$0.dates.isEmpty }
        let namedScopes = Set(datedDeadlines.compactMap(\.deadline)).subtracting([""])
        let deadlines = Dictionary(grouping: datedDeadlines) {
            $0.deadline == "" && namedScopes.count == 1 ? namedScopes.first ?? "" : $0.deadline ?? ""
        }
        var conflicts: Set<String> = []
        var superseded: Set<String> = []
        for group in deadlines.values {
            let changes = group.filter { $0.priority == 3 }
            let active = changes.isEmpty ? group : changes
            if Set(active.map(\.dates)).count > 1 {
                conflicts.formUnion(active.map(\.text))
            }
            if !changes.isEmpty {
                superseded.formUnion(group.filter { $0.priority < 3 }.map(\.text))
            }
        }

        let ranked = excerpts.enumerated().filter { !superseded.contains($0.element.text) }.sorted { first, second in
            let firstPriority = conflicts.contains(first.element.text) ? 4 : first.element.priority
            let secondPriority = conflicts.contains(second.element.text) ? 4 : second.element.priority
            return firstPriority == secondPriority ? first.offset < second.offset : firstPriority > secondPriority
        }.map(\.element)
        let review = !conflicts.isEmpty
        var prompt: [String] = []
        var fallback = review ? ["Needs review · Different deadlines are listed. Check the original."] : []
        var promptRemaining = promptLimit
        var fallbackRemaining = summaryLimit - (fallback.first?.count ?? 0) - fallback.count
        var required: [String] = []
        var allowedDates: Set<String> = []
        var omitted = false
        for excerpt in ranked {
            let line = "\(excerpt.source): \(excerpt.text)"
            if line.count < promptRemaining {
                prompt.append(line)
                promptRemaining -= line.count + 1
                allowedDates.formUnion(excerpt.dates)
            } else {
                omitted = omitted || excerpt.critical || excerpt.priority == 1
            }
            if excerpt.text.count < fallbackRemaining {
                fallback.append(excerpt.text)
                fallbackRemaining -= excerpt.text.count + 1
                if excerpt.critical { required.append(excerpt.text) }
            } else {
                omitted = omitted || excerpt.critical || excerpt.priority == 1
            }
        }

        return .init(prompt: prompt.joined(separator: "\n"), fallback: fallback.joined(separator: "\n"),
                     needsReview: review, omittedDetails: omitted, requiredExcerpts: required, allowedDates: allowedDates)
    }

    private static func dates(in text: String) -> [String] {
        text.matches(of: date).map { InformationSummaryPresentation.summaryKey(String($0.output)) }
    }

    private static func deadlineScope(_ text: String) -> String {
        guard let match = text.firstMatch(of: deadline) else { return "" }
        let start = text[..<match.range.lowerBound].replacing(correction, with: "")
        let key = InformationSummaryPresentation.summaryKey(String(start))
            .replacing(#/^(?:(?:the|new|updated|extended) )+/#, with: "")
        if key == "the" || key == "new" || key.isEmpty {
            let matched = InformationSummaryPresentation.summaryKey(String(match.output))
            return matched.hasPrefix("due ") || matched == "deadline" ? "" : matched
        }
        return key
    }

    private static func evidenceUnits(in text: String) -> [String] {
        var units: [String] = []
        for line in text.split(whereSeparator: \.isNewline) {
            let paragraph = String(line)
            paragraph.enumerateSubstrings(in: paragraph.startIndex..<paragraph.endIndex, options: .bySentences) { sentence, _, _, _ in
                guard var remaining = sentence?.trimmingCharacters(in: .whitespaces), !remaining.isEmpty else { return }
                while remaining.count > excerptLimit {
                    let limit = remaining.index(remaining.startIndex, offsetBy: excerptLimit)
                    let boundary = remaining[..<limit].lastIndex(where: \.isWhitespace) ?? limit
                    units.append(String(remaining[..<boundary]))
                    remaining = remaining[boundary...].trimmingCharacters(in: .whitespaces)
                }
                if !remaining.isEmpty { units.append(remaining) }
            }
        }
        return units
    }

    private static func chunks(of units: [String]) -> [Range<Int>] {
        guard !units.isEmpty else { return [] }
        var chunks: [Range<Int>] = []
        var start = 0
        var size = units[0].count
        for index in units.indices.dropFirst() {
            let count = units[index].count
            if size + count + 1 > chunkLimit {
                chunks.append(start..<index)
                let previous = units[index - 1].count
                start = previous + count + 1 <= chunkLimit ? index - 1 : index
                size = start == index ? count : previous + 1 + count
            } else {
                size += count + 1
            }
        }
        chunks.append(start..<units.count)
        return chunks
    }
}
#endif
