import Foundation
#if os(macOS)
import AppKit
#endif

/// Reads selected Messages conversations through a read-only folder grant.
/// Imported text shares the source ID but never grants database access.
struct AppleMessagesSource: InformationSource {
    let id: InformationSourceID = .messages
    static let maxMessages = InformationLimits.intake
    static let maxContentChars = InformationLimits.selectedMessageCharacters

    #if os(macOS)
    struct Connection: Codable, Sendable, Equatable {
        let bookmark: Data
        let chats: Set<String>

        static let key = "suzzme.messages.connection.v1"
        static var current: Self? {
            guard let data = UserDefaults.standard.data(forKey: key) else { return nil }
            return try? PropertyListDecoder().decode(Self.self, from: data)
        }

        static func save(_ connection: Self?) throws {
            if let connection, !connection.chats.isEmpty {
                UserDefaults.standard.set(try PropertyListEncoder().encode(connection), forKey: key)
            } else {
                UserDefaults.standard.removeObject(forKey: key)
            }
            UserDefaults.standard.removeObject(forKey: "suzzme.messages.selectedChats")
        }
    }

    private let connection: @Sendable () -> Connection?
    init(connection: @escaping @Sendable () -> Connection? = { Connection.current }) {
        self.connection = connection
    }

    static var selectedChats: Set<String>? { Connection.current?.chats }

    // The sandbox's home directory is the app container. This location is
    // only a starting point for NSOpenPanel, never a grant to read the folder.
    static var messagesDirectory: URL {
        let home = getpwuid(getuid()).map { String(cString: $0.pointee.pw_dir) } ?? NSHomeDirectory()
        return URL(fileURLWithPath: home, isDirectory: true).appendingPathComponent("Library/Messages", isDirectory: true)
    }

    var dbPath: String { Self.messagesDirectory.appendingPathComponent("chat.db").path }

    enum AccessError: Error { case wrongFolder, missingDatabase, permission, expired, database }

    static func bookmark(for folder: URL) throws -> Data {
        guard folder.standardizedFileURL.path == messagesDirectory.standardizedFileURL.path else {
            throw AccessError.wrongFolder
        }
        return try folder.bookmarkData(options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess],
                                       includingResourceValuesForKeys: nil, relativeTo: nil)
    }

    private static func withDatabase<T>(_ bookmark: Data, read: (URL) throws -> T) throws -> T {
        var stale = false
        guard let folder = try? URL(resolvingBookmarkData: bookmark, options: [.withSecurityScope, .withoutUI],
                                    relativeTo: nil, bookmarkDataIsStale: &stale),
              !stale, folder.startAccessingSecurityScopedResource() else { throw AccessError.expired }
        defer { folder.stopAccessingSecurityScopedResource() }
        let url = folder.appendingPathComponent("chat.db")
        do {
            let handle = try FileHandle(forReadingFrom: url)
            try handle.close()
        } catch CocoaError.fileReadNoSuchFile {
            throw AccessError.missingDatabase
        } catch {
            throw AccessError.permission
        }
        return try read(url)
    }
    #endif

    func authorization() async -> InformationHealthState {
        #if os(macOS)
        guard let configuration = connection(), !configuration.chats.isEmpty else { return .healthy }
        do {
            return try Self.withDatabase(configuration.bookmark) { _ in .healthy }
        } catch AccessError.expired { return .authorizationExpired }
        catch AccessError.missingDatabase { return .temporarilyUnavailable }
        catch { return .permissionDenied }
        #else
        return .unsupported
        #endif
    }

    func fetch(now: Date, checkpoint: Date?) async throws -> InformationBatch {
        try await fetchForBriefing(now: now, checkpoint: checkpoint, cutoff: now, calendar: .current)
    }

    func fetchForBriefing(now: Date, checkpoint: Date?, cutoff: Date, calendar: Calendar) async throws -> InformationBatch {
        #if os(macOS)
        guard let configuration = connection(), !configuration.chats.isEmpty else {
            return try await UserSelectedMessageSource().fetch(now: now, checkpoint: checkpoint)
        }
        let end = min(cutoff, now)
        let window = DateInterval(start: end.addingTimeInterval(-InformationSourceID.summaryLookback), end: end)
        let batch = try Self.withDatabase(configuration.bookmark) { url in
            try Self.readMessages(url: url, window: window, selected: configuration.chats)
        }
        try Task.checkCancellation()
        guard connection() == configuration else { throw InformationError.staleCycle }
        return batch
        #else
        throw InformationError.unsupported
        #endif
    }

    func permits(_ event: InformationEvent, now: Date) async -> Bool {
        if event.externalID.hasPrefix("selected-message:") { return true }
        return await permitsSavedReference(event.externalID) == true
    }

    func permitsSavedReference(_ reference: String) async -> Bool? {
        if reference.hasPrefix("selected-message:") { return nil }
        #if os(macOS)
        guard let selected = connection()?.chats else { return false }
        let parts = reference.split(separator: ":")
        guard parts.count == 3, parts[0] == "imessage",
              let data = Data(base64Encoded: String(parts[1])),
              let guid = String(data: data, encoding: .utf8) else { return false }
        return selected.contains(guid)
        #else
        return false
        #endif
    }

    #if os(macOS)
    struct ChatChoice: Identifiable, Sendable {
        let id: String
        let name: String
        let isGroup: Bool
        let count: Int
        let lastMessage: Date
    }

    static func chatChoices(bookmark: Data) throws -> [ChatChoice] {
        try withDatabase(bookmark) { try chatChoices(url: $0) }
    }

    // Messages schemas vary by macOS version. Only use optional filters when
    // present, and never treat a failed query as a successful empty read.
    private static func chatFilter(_ reader: SuzzmeSQLiteReader) throws -> String {
        var columns = Set<String>()
        try reader.forEachRow("PRAGMA table_info(chat)") { row in
            if let name = row.text(1) { columns.insert(name) }
        }
        return ["is_blackholed", "is_filtered"].filter(columns.contains)
            .map { " AND COALESCE(c.\($0), 0) = 0" }.joined()
    }

    private static func chatChoices(url: URL) throws -> [ChatChoice] {
        let reader = try SuzzmeSQLiteReader(path: url.path, readOnly: true)
        let filter = try chatFilter(reader)
        let now = Date.now
        let floor = Int64(now.addingTimeInterval(-90 * 86400).timeIntervalSinceReferenceDate * 1e9)
        let ceiling = Int64(now.timeIntervalSinceReferenceDate * 1e9)
        var choices: [ChatChoice] = []
        try reader.forEachRow("""
            SELECT c.guid, COALESCE(NULLIF(c.display_name, ''), c.chat_identifier),
                   c.style, COUNT(*), MAX(m.date)
            FROM chat c
            JOIN chat_message_join j ON j.chat_id = c.ROWID
            JOIN message m ON m.ROWID = j.message_id
            WHERE m.date BETWEEN \(floor) AND \(ceiling) \(filter)
            GROUP BY c.ROWID ORDER BY MAX(m.date) DESC
            """) { row in
            try Task.checkCancellation()
            guard let id = row.text(0), !id.isEmpty else { return }
            choices.append(.init(id: id, name: row.text(1) ?? "Conversation", isGroup: row.int(2) == 43,
                                 count: Int(row.int(3)),
                                 lastMessage: Date(timeIntervalSinceReferenceDate: Double(row.int(4)) / 1e9)))
        }
        return choices
    }

    // MARK: - Direct SQLite Ingestion

    private static func readMessages(url: URL, window: DateInterval, selected: Set<String>) throws -> InformationBatch {
        let reader = try SuzzmeSQLiteReader(path: url.path, readOnly: true)
        let filter = try chatFilter(reader)
        let floorNS = Int64(window.start.timeIntervalSinceReferenceDate * 1e9)
        let endNS = Int64(window.end.timeIntervalSinceReferenceDate * 1e9)
        try reader.forEachRow("BEGIN") { _ in }

        // Load chat metadata
        var chatNames: [Int64: String] = [:]
        var chatGUIDs: [Int64: String] = [:]
        try reader.forEachRow("""
            SELECT ROWID, display_name, chat_identifier, guid FROM chat c WHERE 1 \(filter)
            """) { row in
            guard let guid = row.text(3), selected.contains(guid) else { return }
            chatGUIDs[row.int(0)] = guid
            let explicit = (row.text(1) ?? "").trimmingCharacters(in: .whitespaces)
            let identifier = row.text(2) ?? "Chat"
            chatNames[row.int(0)] = !explicit.isEmpty ? explicit : identifier
        }

        let ids = chatGUIDs.keys.sorted()
        guard !ids.isEmpty else { throw InformationError.authorizationExpired }
        let chatFilter = "AND cmj.chat_id IN (\(ids.map(String.init).joined(separator: ",")))"
        var observations: [InformationObservation] = []
        var seenChats = Set<Int64>()
        var limited = ids.count < selected.count
        var scanned = 0
        try reader.forEachRow("""
            SELECT m.ROWID, m.date, m.is_from_me, m.text, m.attributedBody, cmj.chat_id, h.id
            FROM message m
            JOIN chat_message_join cmj ON cmj.message_id = m.ROWID
            LEFT JOIN handle h ON h.ROWID = m.handle_id
            WHERE m.date BETWEEN \(floorNS) AND \(endNS) \(chatFilter)
              AND COALESCE(m.associated_message_type, 0) = 0
              AND COALESCE(m.item_type, 0) = 0
              AND ((m.text IS NOT NULL AND length(m.text) > 0) OR m.attributedBody IS NOT NULL)
            ORDER BY m.date DESC, m.ROWID DESC LIMIT \(Self.maxMessages + 1)
            """) { row in
            try Task.checkCancellation()
            scanned += 1
            guard scanned <= Self.maxMessages else { limited = true; return }
            let rowID = row.int(0)
            let dateNS = row.int(1)
            let isFromMe = row.int(2) == 1
            var body = row.text(3)

            if body?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty != false, let blob = row.blob(4) {
                body = Self.decodeTypedstreamBody(blob)
                if body == nil { limited = true }
            }

            guard let rawBody = body?.replacingOccurrences(of: "\u{fffc}", with: "").trimmingCharacters(in: .whitespacesAndNewlines),
                  !rawBody.isEmpty else {
                return
            }

            let messageDate = Date(timeIntervalSinceReferenceDate: Double(dateNS) / 1e9)
            let chatID = row.int(5)
            guard let guid = chatGUIDs[chatID] else { return }
            let scopedID = Data(guid.utf8).base64EncodedString() + ":"
            let chatName = chatNames[chatID] ?? "Messages"
            let rawHandle = row.text(6) ?? "Contact"
            let resolvedName = ContactNameResolver.shared.resolve(handle: rawHandle)
            let isRawChatName = chatName.isEmpty || chatName == "Messages" || chatName.contains("@") || chatName.hasPrefix("+")
            let sender = isFromMe ? "You" : (rawHandle == "Contact" && !isRawChatName ? chatName : resolvedName)
            var tags = [sender, isFromMe ? "outgoing" : "incoming"]
            if chatID != 0, seenChats.insert(chatID).inserted,
               let cue = ConversationCue.detect(rawBody, outgoing: isFromMe) {
                tags.append(cue.rawValue)
            }

            let snippet = String(rawBody.prefix(Self.maxContentChars))
            observations.append(InformationObservation(
                externalID: "imessage:\(scopedID)\(rowID)",
                title: "\(sender): \(snippet.prefix(160))",
                privateNotes: "From: \(sender) · \(chatName)\n\(snippet)",
                location: chatName,
                entities: tags,
                modifiedAt: messageDate,
                effectiveAt: messageDate,
                effectiveUntil: messageDate.addingTimeInterval(InformationSourceID.summaryLookback),
                state: .active,
                kindHint: .generalUpdate
            ))
        }

        return InformationBatch(observations: observations, complete: false, window: window,
                                coverageLimited: limited, validatedExternalIDs: observations.map(\.externalID), replacesMessagesWindow: true)
    }

    // MARK: - Typedstream Attributed Body Decoding

    /// Extracts plain text from Apple typedstream serialized blobs.
    /// Modern Messages store rows where `text == NULL` and `attributedBody` contains the data.
    static func decodeTypedstreamBody(_ blob: Data) -> String? {
        let marker = blob.range(of: Data("NSString".utf8))
            ?? blob.range(of: Data("NSMutableString".utf8))
        guard let marker else { return nil }

        // The NSString payload follows the "+" type descriptor. Class versions
        // and shared references can change the size of the preamble.
        let header = marker.upperBound..<min(blob.endIndex, marker.upperBound + 12)
        var i = blob.range(of: Data([0x84, 0x01, 0x2b]), in: header)?.upperBound ?? marker.upperBound + 5
        guard i < blob.endIndex else { return nil }
        var length = Int(blob[i])
        if blob[i] == 0x82 {
            guard i + 4 < blob.endIndex else { return nil }
            length = 0
            for offset in 0..<4 { length |= Int(blob[i + offset + 1]) << (8 * offset) }
            i += 5
        } else if blob[i] == 0x81 {
            guard i + 2 < blob.endIndex else { return nil }
            length = Int(blob[i + 1]) | (Int(blob[i + 2]) << 8) // 2-byte little endian
            i += 3
        } else {
            i += 1
        }
        guard length > 0, i + length <= blob.endIndex else { return nil }
        return String(data: blob[i ..< (i + length)], encoding: .utf8)
    }

    #endif
}
