import Foundation

/// Represents a distinct section within a markdown document.
struct MarkdownSection: Sendable, Equatable {
    let heading: String
    let text: String
}

/// Represents the extracted structured content and metadata from an Obsidian / Markdown document.
struct ParsedMarkdownNote: Sendable, Equatable {
    let title: String
    let cleanBody: String
    let frontmatter: [String: String]
    let tags: [String]
    let wikilinks: [String]
    let aliases: [String]
    let sections: [MarkdownSection]
}

/// Parses Obsidian and standard Markdown documents, extracting YAML frontmatter,
/// inline #tags, [[wikilinks]], aliases, and heading-based semantic sections.
enum MarkdownVaultParser {
    static func parse(text: String, fallbackTitle: String = "Untitled Note") -> ParsedMarkdownNote {
        let (frontmatter, rawBody) = extractFrontmatter(from: text)

        let title = frontmatter["title"] ?? extractFirstH1(from: rawBody) ?? fallbackTitle
        let tags = extractAllTags(frontmatter: frontmatter, body: rawBody)
        let wikilinks = extractWikilinks(from: rawBody)
        let aliases = extractAliases(from: frontmatter)
        let sections = extractSections(from: rawBody)

        return ParsedMarkdownNote(
            title: title.trimmingCharacters(in: .whitespacesAndNewlines),
            cleanBody: rawBody.trimmingCharacters(in: .whitespacesAndNewlines),
            frontmatter: frontmatter,
            tags: tags,
            wikilinks: wikilinks,
            aliases: aliases,
            sections: sections
        )
    }

    // MARK: - Frontmatter Extraction

    private static func extractFrontmatter(from text: String) -> (frontmatter: [String: String], body: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("---") else {
            return ([:], text)
        }

        let lines = text.components(separatedBy: .newlines)
        guard lines.first?.trimmingCharacters(in: .whitespaces) == "---" else {
            return ([:], text)
        }

        var frontmatterLines: [String] = []
        var bodyStartIndex: Int? = nil

        for (index, line) in lines.dropFirst().enumerated() {
            if line.trimmingCharacters(in: .whitespaces) == "---" {
                bodyStartIndex = index + 2 // +1 for dropFirst, +1 for 0-index offset
                break
            }
            frontmatterLines.append(line)
        }

        guard let bodyStart = bodyStartIndex else {
            return ([:], text)
        }

        var metadata: [String: String] = [:]
        var currentKey: String? = nil
        var currentArray: [String] = []

        for line in frontmatterLines {
            let lineTrimmed = line.trimmingCharacters(in: .whitespaces)
            if lineTrimmed.isEmpty || lineTrimmed.hasPrefix("#") { continue }

            if lineTrimmed.hasPrefix("- ") && currentKey != nil {
                let item = String(lineTrimmed.dropFirst(2)).trimmingCharacters(in: CharacterSet.whitespaces.union(["\"", "'"]))
                currentArray.append(item)
                metadata[currentKey!] = currentArray.joined(separator: ", ")
                continue
            }

            if let colonIndex = lineTrimmed.firstIndex(of: ":") {
                let key = String(lineTrimmed[..<colonIndex]).trimmingCharacters(in: .whitespaces).lowercased()
                let rawValue = String(lineTrimmed[lineTrimmed.index(after: colonIndex)...]).trimmingCharacters(in: .whitespaces)

                currentKey = key
                currentArray = []

                if rawValue.hasPrefix("[") && rawValue.hasSuffix("]") {
                    let inner = String(rawValue.dropFirst().dropLast())
                    let items = inner.split(separator: ",").map { $0.trimmingCharacters(in: CharacterSet.whitespaces.union(["\"", "'"])) }
                    metadata[key] = items.joined(separator: ", ")
                } else if !rawValue.isEmpty {
                    let cleaned = rawValue.trimmingCharacters(in: CharacterSet.whitespaces.union(["\"", "'"]))
                    metadata[key] = cleaned
                }
            }
        }

        let body = lines.suffix(from: min(bodyStart, lines.count)).joined(separator: "\n")
        return (metadata, body)
    }

    // MARK: - Wikilinks and Tag Extraction

    private static func extractWikilinks(from text: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: #"\[\[([^\|\]\n]+)(?:\|[^\]\n]+)?\]\]"#, options: []) else { return [] }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        let matches = regex.matches(in: text, options: [], range: range)

        var links: [String] = []
        var seen: Set<String> = []

        for match in matches where match.numberOfRanges > 1 {
            if let swiftRange = Range(match.range(at: 1), in: text) {
                let link = String(text[swiftRange]).trimmingCharacters(in: .whitespacesAndNewlines)
                if !link.isEmpty && !seen.contains(link.lowercased()) {
                    seen.insert(link.lowercased())
                    links.append(link)
                }
            }
        }
        return links
    }

    private static func extractAllTags(frontmatter: [String: String], body: String) -> [String] {
        var tags: [String] = []
        var seen: Set<String> = []

        if let frontmatterTags = frontmatter["tags"] ?? frontmatter["tag"] {
            for item in frontmatterTags.split(separator: ",") {
                let clean = item.trimmingCharacters(in: CharacterSet.whitespaces.union(["#"]))
                if !clean.isEmpty && !seen.contains(clean.lowercased()) {
                    seen.insert(clean.lowercased())
                    tags.append(clean)
                }
            }
        }

        guard let regex = try? NSRegularExpression(pattern: #"(?<=^|\s)#([a-zA-Z0-9_\-\/]+)\b"#, options: []) else { return tags }
        let range = NSRange(body.startIndex..<body.endIndex, in: body)
        let matches = regex.matches(in: body, options: [], range: range)

        for match in matches where match.numberOfRanges > 1 {
            if let swiftRange = Range(match.range(at: 1), in: body) {
                let tag = String(body[swiftRange]).trimmingCharacters(in: .whitespacesAndNewlines)
                if !tag.isEmpty && !seen.contains(tag.lowercased()) {
                    seen.insert(tag.lowercased())
                    tags.append(tag)
                }
            }
        }
        return tags
    }

    private static func extractAliases(from frontmatter: [String: String]) -> [String] {
        guard let raw = frontmatter["aliases"] ?? frontmatter["alias"] else { return [] }
        return raw.split(separator: ",").map { $0.trimmingCharacters(in: CharacterSet.whitespaces.union(["\"", "'"])) }.filter { !$0.isEmpty }
    }

    private static func extractFirstH1(from text: String) -> String? {
        for line in text.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("# ") {
                let heading = String(trimmed.dropFirst(2)).trimmingCharacters(in: .whitespaces)
                if !heading.isEmpty { return heading }
            }
        }
        return nil
    }

    // MARK: - Semantic Heading Section Chunking

    private static func extractSections(from text: String) -> [MarkdownSection] {
        let lines = text.components(separatedBy: .newlines)
        var sections: [MarkdownSection] = []

        var currentHeading = "Overview"
        var currentLines: [String] = []

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("# ") || trimmed.hasPrefix("## ") || trimmed.hasPrefix("### ") {
                let sectionText = currentLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                if !sectionText.isEmpty {
                    sections.append(MarkdownSection(heading: currentHeading, text: sectionText))
                }
                currentLines = []

                if trimmed.hasPrefix("# ") {
                    currentHeading = String(trimmed.dropFirst(2)).trimmingCharacters(in: .whitespaces)
                } else if trimmed.hasPrefix("## ") {
                    currentHeading = String(trimmed.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                } else {
                    currentHeading = String(trimmed.dropFirst(4)).trimmingCharacters(in: .whitespaces)
                }
            } else {
                currentLines.append(line)
            }
        }

        let remainingText = currentLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        if !remainingText.isEmpty {
            sections.append(MarkdownSection(heading: currentHeading, text: remainingText))
        }

        return sections
    }
}
