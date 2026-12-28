import Foundation
#if os(macOS)
import AppKit
#endif

/// Structured meeting record parsed from Granola (AI Meeting Notes).
struct GranolaMeeting: Codable, Sendable, Identifiable, Equatable {
    let id: String
    let title: String
    let date: Date
    let participants: [String]
    let privateNotes: String
    let enhancedSummary: String
    let actionItems: [String]
    let url: String?

    var combinedText: String {
        var parts: [String] = []
        if !title.isEmpty { parts.append(title) }
        if !participants.isEmpty { parts.append("Attendees: " + participants.joined(separator: ", ")) }
        if !enhancedSummary.isEmpty { parts.append(enhancedSummary) }
        if !privateNotes.isEmpty { parts.append("Notes: " + privateNotes) }
        if !actionItems.isEmpty { parts.append("Action items: " + actionItems.joined(separator: "; ")) }
        return parts.joined(separator: "\n")
    }
}

/// Native on-device reader for Granola AI Meeting Notes on macOS.
/// Ingests meeting summaries, action items, attendee lists, and private notes.
/// Operates 100% on-device with zero cloud dependencies or unauthorized data transfers.
struct GranolaSource: InformationSource {
    let id: InformationSourceID = .granola

    static let folderURLKey = "suzzme.granola.folderURL"
    static let folderBookmarkKey = "suzzme.granola.folderBookmark"
    static let maxMeetings = 100

    #if os(macOS)
    static var defaultGranolaDirectory: URL {
        let home = getpwuid(getuid()).map { String(cString: $0.pointee.pw_dir) }
            ?? FileManager.default.homeDirectoryForCurrentUser.path
        return URL(fileURLWithPath: home, isDirectory: true)
            .appendingPathComponent("Library/Application Support/Granola", isDirectory: true)
    }

    static var configuredFolderURL: URL? {
        get {
            if let data = UserDefaults.standard.data(forKey: folderBookmarkKey) {
                var stale = false
                if let resolved = try? URL(resolvingBookmarkData: data, options: [.withoutUI], relativeTo: nil, bookmarkDataIsStale: &stale) {
                    if stale, let refreshed = try? resolved.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil) {
                        UserDefaults.standard.set(refreshed, forKey: folderBookmarkKey)
                    }
                    return resolved
                }
            }
            guard let path = UserDefaults.standard.string(forKey: folderURLKey) else { return nil }
            return URL(fileURLWithPath: path, isDirectory: true)
        }
        set {
            if let newValue {
                UserDefaults.standard.set(newValue.path, forKey: folderURLKey)
                let bookmark = (try? newValue.bookmarkData(options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess], includingResourceValuesForKeys: nil, relativeTo: nil))
                    ?? (try? newValue.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil))
                if let bookmark {
                    UserDefaults.standard.set(bookmark, forKey: folderBookmarkKey)
                }
            } else {
                UserDefaults.standard.removeObject(forKey: folderURLKey)
                UserDefaults.standard.removeObject(forKey: folderBookmarkKey)
            }
        }
    }
    #endif

    func authorization() async -> InformationHealthState {
        #if os(macOS)
        let fm = FileManager.default
        if let custom = Self.configuredFolderURL, fm.isReadableFile(atPath: custom.path) {
            return .healthy
        }
        if fm.fileExists(atPath: Self.defaultGranolaDirectory.path) {
            return .healthy
        }
        return .disabled
        #else
        return .unsupported
        #endif
    }

    func fetch(now: Date, checkpoint: Date?) async throws -> InformationBatch {
        let window = DateInterval(start: now.addingTimeInterval(-30 * 86400), end: now)
        #if os(macOS)
        let meetings = loadLocalMeetings(now: now)
        let observations = meetings.map { meeting -> InformationObservation in
            InformationObservation(
                externalID: "granola:\(meeting.id)",
                title: meeting.title,
                privateNotes: meeting.enhancedSummary.isEmpty ? meeting.privateNotes : meeting.enhancedSummary,
                location: meeting.participants.joined(separator: ", "),
                entities: meeting.participants + ["meeting", "granola"],
                modifiedAt: meeting.date,
                effectiveAt: meeting.date,
                effectiveUntil: meeting.date.addingTimeInterval(3600),
                state: .active,
                kindHint: .eventUpdate
            )
        }
        return InformationBatch(
            observations: observations,
            complete: true,
            window: window,
            validatedExternalIDs: observations.map(\.externalID)
        )
        #else
        return InformationBatch(observations: [], complete: true, window: window)
        #endif
    }

    func permits(_ event: InformationEvent, now: Date) async -> Bool {
        event.externalID.hasPrefix("granola:")
    }

    #if os(macOS)
    // MARK: - Local Files Ingestion

    func loadLocalMeetings(now: Date = .now) -> [GranolaMeeting] {
        var directories: [URL] = []
        if let custom = Self.configuredFolderURL {
            directories.append(custom)
        }
        directories.append(Self.defaultGranolaDirectory)

        let fm = FileManager.default
        var collectedMeetings: [GranolaMeeting] = []
        var seenIDs = Set<String>()

        for dir in directories {
            let scoped = dir.startAccessingSecurityScopedResource()
            defer { if scoped { dir.stopAccessingSecurityScopedResource() } }
            guard fm.fileExists(atPath: dir.path) else { continue }

            // 1. Check for single aggregate meetings.json or cache.json
            for fileName in ["meetings.json", "cache.json"] {
                let fileURL = dir.appendingPathComponent(fileName)
                if let data = try? Data(contentsOf: fileURL),
                   let string = String(data: data, encoding: .utf8) {
                    let parsed = Self.parseMeetings(from: string)
                    for meeting in parsed where seenIDs.insert(meeting.id).inserted {
                        collectedMeetings.append(meeting)
                    }
                }
            }

            // 2. Scan directory for individual meeting JSON files
            if let enumerator = fm.enumerator(at: dir, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles, .skipsPackageDescendants]) {
                for case let fileURL as URL in enumerator {
                    guard fileURL.pathExtension.lowercased() == "json",
                          let data = try? Data(contentsOf: fileURL),
                          let string = String(data: data, encoding: .utf8) else { continue }
                    if let single = Self.parseSingleMeeting(from: string), seenIDs.insert(single.id).inserted {
                        collectedMeetings.append(single)
                    } else {
                        let batch = Self.parseMeetings(from: string)
                        for meeting in batch where seenIDs.insert(meeting.id).inserted {
                            collectedMeetings.append(meeting)
                        }
                    }
                    if collectedMeetings.count >= Self.maxMeetings { break }
                }
            }

            if !collectedMeetings.isEmpty { break }
        }

        return collectedMeetings.sorted(by: { $0.date > $1.date })
    }
    #endif

    // MARK: - JSON Parsing & Normalization

    /// Parses a JSON string that may contain an array of Granola meetings or a keyed object.
    static func parseMeetings(from jsonString: String) -> [GranolaMeeting] {
        guard let data = jsonString.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) else { return [] }

        var results: [GranolaMeeting] = []

        if let array = json as? [[String: Any]] {
            for dict in array {
                if let meeting = parseMeetingDictionary(dict) {
                    results.append(meeting)
                }
            }
        } else if let dict = json as? [String: Any] {
            // Check common root wrappers: "meetings", "data", "items"
            for key in ["meetings", "data", "items", "notes"] {
                if let subArray = dict[key] as? [[String: Any]] {
                    for subDict in subArray {
                        if let meeting = parseMeetingDictionary(subDict) {
                            results.append(meeting)
                        }
                    }
                    if !results.isEmpty { break }
                }
            }
            if results.isEmpty, let single = parseMeetingDictionary(dict) {
                results.append(single)
            }
        }

        return results
    }

    /// Parses a single meeting from JSON.
    static func parseSingleMeeting(from jsonString: String) -> GranolaMeeting? {
        guard let data = jsonString.data(using: .utf8),
              let dict = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        return parseMeetingDictionary(dict)
    }

    private static func parseMeetingDictionary(_ dict: [String: Any]) -> GranolaMeeting? {
        let rawID = (dict["id"] as? String) ?? (dict["meeting_id"] as? String) ?? UUID().uuidString
        let rawTitle = (dict["title"] as? String) ?? (dict["name"] as? String) ?? "Untitled Meeting"

        // Parse date
        var date = Date()
        if let timestamp = dict["date"] as? Double ?? dict["created_at"] as? Double ?? dict["start_time"] as? Double {
            date = timestamp > 10_000_000_000 ? Date(timeIntervalSince1970: timestamp / 1000) : Date(timeIntervalSince1970: timestamp)
        } else if let dateStr = dict["date"] as? String ?? dict["created_at"] as? String ?? dict["start_time"] as? String {
            date = ISO8601DateFormatter().date(from: dateStr) ?? Date()
        }

        // Parse participants
        var participants: [String] = []
        if let rawAttendees = dict["participants"] as? [Any] ?? dict["attendees"] as? [Any] {
            for item in rawAttendees {
                if let name = item as? String, !name.isEmpty {
                    participants.append(name)
                } else if let obj = item as? [String: Any] {
                    if let name = obj["name"] as? String, !name.isEmpty {
                        participants.append(name)
                    } else if let email = obj["email"] as? String, !email.isEmpty {
                        participants.append(email)
                    }
                }
            }
        }

        let privateNotes = (dict["private_notes"] as? String) ?? (dict["notes"] as? String) ?? ""
        let enhancedSummary = (dict["enhanced_notes"] as? String) ?? (dict["summary"] as? String) ?? (dict["takeaways"] as? String) ?? ""

        // Parse action items
        var actionItems: [String] = []
        if let rawActions = dict["action_items"] as? [String] ?? dict["actions"] as? [String] ?? dict["next_steps"] as? [String] {
            actionItems = rawActions.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        }

        let url = dict["url"] as? String

        return GranolaMeeting(
            id: rawID,
            title: rawTitle.trimmingCharacters(in: .whitespacesAndNewlines),
            date: date,
            participants: participants,
            privateNotes: privateNotes.trimmingCharacters(in: .whitespacesAndNewlines),
            enhancedSummary: enhancedSummary.trimmingCharacters(in: .whitespacesAndNewlines),
            actionItems: actionItems,
            url: url
        )
    }
}
