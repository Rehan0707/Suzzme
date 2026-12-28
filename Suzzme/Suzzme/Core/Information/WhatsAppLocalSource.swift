#if os(macOS)
import Foundation
import CryptoKit
import SQLite3
import PDFKit

struct WhatsAppChatChoice: Identifiable, Sendable, Equatable {
    let id: String
    let name: String
    let lastMessage: Date
    let messageCount: Int

    var isGroup: Bool { id.hasSuffix("@g.us") }
}

struct WhatsAppWindow: Sendable {
    struct Message: Sendable {
        let rowID: Int64
        let date: Date
        let line: String
        var outgoing: Bool? = nil
        var mediaPath: String? = nil
        var announcementCaption: String? = nil
        var captionWasClipped = false
    }

    let chatID: String
    let name: String
    let lastRowID: Int64
    let lastMessage: Date
    let messages: [Message]

    var text: String { messages.map(\.line).joined(separator: "\n") }


}

enum WhatsAppLocalError: Error {
    case access, schema, selection, unavailable
}

/// Owns the user's security-scoped folder grant and selected chat IDs. No
/// message content is persisted here; a read returns bounded in-memory text.
actor WhatsAppLocalAccess {
    struct ChangeSignal: Equatable, Sendable {
        struct FileStamp: Equatable, Sendable {
            let identity: UInt64
            let length: UInt64
            let modifiedAt: Date?
        }

        let generation: UUID
        let files: [FileStamp?]
    }

    static let shared = WhatsAppLocalAccess()
    static let selectionChanged = Notification.Name("suzzme.whatsapp.selectionChanged")
    private let bookmarkKey = "whatsapp.local.folder.bookmark.v1"
    private let chatsKey = "whatsapp.local.selected.chats.v1"
    private let highWaterKey = "whatsapp.local.committed.rows.v3"
    private var generation = UUID()

    private let defaults: UserDefaults

    init(suiteName: String? = nil) {
        defaults = suiteName.map { UserDefaults(suiteName: $0)! } ?? .standard
    }

    func hasFolder() -> Bool { defaults.data(forKey: bookmarkKey) != nil }
    func canRead() -> Bool {
        (try? withSavedFolder { folder in
            try withReader(folder: folder) { _ in true }
        }) == true
    }
    func selectedChatIDs() -> Set<String> { Set(defaults.stringArray(forKey: chatsKey) ?? []) }
    func currentGeneration() -> UUID { generation }

    /// Sample only writer-owned files. Opening SQLite or watching its shared
    /// memory file here would make Suzzme's own reads trigger refreshes.
    func changeSignal() -> ChangeSignal? {
        guard !selectedChatIDs().isEmpty else { return nil }
        return try? withSavedFolder { folder in
            let files = ["ChatStorage.sqlite", "ChatStorage.sqlite-wal"].map { name -> ChangeSignal.FileStamp? in
                guard let attributes = try? FileManager.default.attributesOfItem(atPath: folder.appendingPathComponent(name).path) else { return nil }
                return .init(identity: (attributes[.systemFileNumber] as? NSNumber)?.uint64Value ?? 0,
                             length: (attributes[.size] as? NSNumber)?.uint64Value ?? 0,
                             modifiedAt: attributes[.modificationDate] as? Date)
            }
            return .init(generation: generation, files: files)
        }
    }

    func connect(folder: URL) throws -> [WhatsAppChatChoice] {
        guard folder.lastPathComponent == "group.net.whatsapp.WhatsApp.shared" else { throw WhatsAppLocalError.access }
        let scoped = folder.startAccessingSecurityScopedResource()
        defer { if scoped { folder.stopAccessingSecurityScopedResource() } }
        let chats = try withReader(folder: folder) { db in try db.chats() }
        let bookmark = try makeBookmark(folder)
        let sameFolder = (try? savedFolder().url.standardizedFileURL.path) == folder.standardizedFileURL.path
        let retained = sameFolder ? selectedChatIDs() : []
        defaults.set(bookmark, forKey: bookmarkKey)
        defaults.set(retained.sorted(), forKey: chatsKey)
        defaults.removeObject(forKey: highWaterKey)
        generation = UUID()
        NotificationCenter.default.post(name: Self.selectionChanged, object: nil)
        return chats
    }

    func disconnect() {
        defaults.removeObject(forKey: bookmarkKey)
        defaults.removeObject(forKey: chatsKey)
        defaults.removeObject(forKey: highWaterKey)
        generation = UUID()
        NotificationCenter.default.post(name: Self.selectionChanged, object: nil)
    }

    func select(_ ids: Set<String>) throws {
        guard ids.count <= 20, ids.allSatisfy({ !$0.isEmpty && $0.utf8.count <= 256 }) else {
            throw WhatsAppLocalError.selection
        }
        let available = Set(try chats().map(\.id))
        guard ids.isSubset(of: available) else { throw WhatsAppLocalError.selection }
        defaults.set(ids.sorted(), forKey: chatsKey)
        defaults.removeObject(forKey: highWaterKey)
        generation = UUID()
        NotificationCenter.default.post(name: Self.selectionChanged, object: nil)
    }

    func chats() throws -> [WhatsAppChatChoice] {
        try withSavedFolder { folder in try withReader(folder: folder) { db in try db.chats() } }
    }

    func windows(now: Date, calendar: Calendar = .current) throws -> (generation: UUID, values: [WhatsAppWindow], committed: [String: Int64]) {
        let selected = selectedChatIDs()
        guard !selected.isEmpty else { throw WhatsAppLocalError.selection }
        let values = try withSavedFolder { folder in
            try withReader(folder: folder) { db in try db.windows(selected: selected, now: now, calendar: calendar) }
        }
        return (generation, values, committedRows())
    }

    func markCommitted(_ observations: [InformationObservation], owner: UUID) {
        guard owner == generation else { return }
        let selected = Set(selectedChatIDs().map(Self.hash))
        var committed = committedRows()
        for observation in observations {
            let fields = observation.externalID.split(separator: ":")
            guard fields.count == 3, fields[0] == "chat12", selected.contains(String(fields[1])),
                  let row = Int64(fields[2]), row > 0 else { continue }
            let key = String(fields[1])
            committed[key] = max(row, committed[key, default: 0])
        }
        defaults.set(committed, forKey: highWaterKey)
    }

    private func committedRows() -> [String: Int64] {
        (defaults.dictionary(forKey: highWaterKey) ?? [:]).compactMapValues {
            ($0 as? NSNumber)?.int64Value
        }
    }

    func attachmentText(path: String, owner: UUID) async -> String? {
        guard owner == generation else { return nil }
        guard let folder = try? savedFolder().url else { return nil }
        let scoped = folder.startAccessingSecurityScopedResource()
        defer { if scoped { folder.stopAccessingSecurityScopedResource() } }
        let root = folder.resolvingSymlinksInPath().standardizedFileURL
        guard let file = Self.attachmentURL(path: path, root: root) else { return nil }
        let text = try? await Self.readAttachment(file)
        return owner == generation ? text : nil
    }

    struct Attachment: Sendable {
        let data: Data
        let isPDF: Bool
    }

    func attachment(reference: String, now: Date = .now) throws -> Attachment? {
        guard permits(reference) else { return nil }
        let owner = generation
        let result = try windows(now: now)
        for window in result.values {
            let chat = Self.hash(window.chatID)
            guard reference.hasPrefix("chat12:" + chat + ":") else { continue }
            for message in window.messages {
                guard let path = message.mediaPath else { continue }
                let rowReference = "chat12:\(chat):\(message.rowID)"
                let noticeReference = "chat12:\(chat):0:announcement:\(Self.hash(String(message.rowID)))"
                guard reference == rowReference || reference == noticeReference else { continue }
                return try withSavedFolder { folder in
                    guard owner == generation else { return nil }
                    let root = folder.resolvingSymlinksInPath().standardizedFileURL
                    guard let file = Self.attachmentURL(path: path, root: root) else { return nil }
                    let info = try file.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
                    guard info.isRegularFile == true, let bytes = info.fileSize, bytes > 0, bytes <= 8_000_000 else { return nil }
                    let handle = try FileHandle(forReadingFrom: file)
                    defer { try? handle.close() }
                    guard let data = try handle.read(upToCount: 8_000_001), data.count <= 8_000_000 else { return nil }
                    return Attachment(data: data, isPDF: file.pathExtension.lowercased() == "pdf")
                }
            }
        }
        return nil
    }

    static func attachmentURL(path: String, root: URL) -> URL? {
        guard !path.isEmpty, !path.hasPrefix("/"), !path.split(separator: "/").contains("..") else { return nil }
        let root = root.resolvingSymlinksInPath().standardizedFileURL
        let original = root.appendingPathComponent(path)
        guard FileManager.default.fileExists(atPath: original.path) else { return nil }
        let url = original.resolvingSymlinksInPath().standardizedFileURL
        guard url.path.hasPrefix(root.path + "/"),
              ["pdf", "png", "jpg", "jpeg"].contains(url.pathExtension.lowercased()) else { return nil }
        return url
    }

    @concurrent static func readAttachment(_ file: URL) async throws -> String? {
        let info = try file.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
        guard info.isRegularFile == true, let size = info.fileSize,
              (1...8_000_000).contains(size) else { return nil }
        if file.pathExtension.lowercased() != "pdf" {
            return try await SharedAppScreenshot.read(file, groupTableRows: true)
        }
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        guard let data = try handle.read(upToCount: 8_000_001), data.count <= 8_000_000,
              let document = PDFDocument(data: data), !document.isLocked,
              (1...8).contains(document.pageCount) else { return nil }
        return (0..<document.pageCount).compactMap { document.page(at: $0)?.string }.joined(separator: "\n")
    }

    func isCurrent(_ owner: UUID) -> Bool { owner == generation && !selectedChatIDs().isEmpty && canRead() }

    func permits(_ externalID: String) -> Bool {
        guard canRead() else { return false }
        return selectedChatIDs().contains { id in
            externalID.hasPrefix("chat12:" + Self.hash(id) + ":")
        }
    }

    private func makeBookmark(_ folder: URL) throws -> Data {
        if let data = try? folder.bookmarkData(options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess],
                                               includingResourceValuesForKeys: nil, relativeTo: nil) {
            return data
        }
        return try folder.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
    }

    private func savedFolder() throws -> (url: URL, stale: Bool) {
        guard let bookmark = defaults.data(forKey: bookmarkKey) else { throw WhatsAppLocalError.access }
        var stale = false
        let scoped = try? URL(resolvingBookmarkData: bookmark, options: [.withSecurityScope, .withoutUI],
                              relativeTo: nil, bookmarkDataIsStale: &stale)
        let folder = try scoped ?? URL(resolvingBookmarkData: bookmark, options: .withoutUI,
                                       relativeTo: nil, bookmarkDataIsStale: &stale)
        guard folder.isFileURL, folder.lastPathComponent == "group.net.whatsapp.WhatsApp.shared" else {
            throw WhatsAppLocalError.access
        }
        return (folder, stale)
    }

    private func withSavedFolder<T>(_ work: (URL) throws -> T) throws -> T {
        let (folder, stale) = try savedFolder()
        // A Developer ID build may already have read access without a sandbox extension.
        let scoped = folder.startAccessingSecurityScopedResource()
        defer { if scoped { folder.stopAccessingSecurityScopedResource() } }
        let result = try work(folder)
        if stale, let renewed = try? makeBookmark(folder) {
            defaults.set(renewed, forKey: bookmarkKey)
        }
        return result
    }

    private func withReader<T>(folder: URL, work: (WhatsAppReadDatabase) throws -> T) throws -> T {
        let source = folder.appendingPathComponent("ChatStorage.sqlite")
        return try work(WhatsAppReadDatabase(url: source))
    }

    static func hash(_ value: String) -> String {
        SHA256.hash(data: Data(value.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}

/// A short read-only transaction sees committed WAL messages without copying
/// the WhatsApp database. The handle closes before any model work starts.
final class WhatsAppReadDatabase {
    private let handle: OpaquePointer?

    init(url: URL) throws {
        var opened: OpaquePointer?
        guard sqlite3_open_v2(url.path, &opened, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX, nil) == SQLITE_OK else {
            sqlite3_close(opened)
            throw WhatsAppLocalError.access
        }
        sqlite3_busy_timeout(opened, 2_000)
        guard sqlite3_exec(opened, "PRAGMA query_only=ON; BEGIN", nil, nil, nil) == SQLITE_OK else {
            sqlite3_close(opened)
            throw WhatsAppLocalError.unavailable
        }
        handle = opened
    }

    deinit { sqlite3_close(handle) }

    func chats() throws -> [WhatsAppChatChoice] {
        let floor = Date().addingTimeInterval(-90 * 86_400).timeIntervalSinceReferenceDate
        let sql = """
        SELECT s.ZCONTACTJID, COALESCE(s.ZPARTNERNAME, ''), COUNT(m.Z_PK), MAX(m.ZMESSAGEDATE)
        FROM ZWACHATSESSION s JOIN ZWAMESSAGE m ON m.ZCHATSESSION = s.Z_PK
        WHERE s.ZSESSIONTYPE IN (0, 1) AND s.ZCONTACTJID IS NOT NULL
          AND NOT (s.ZSESSIONTYPE = 1 AND s.ZPARTNERNAME IS NOT NULL AND s.ZPARTNERNAME IN
              (SELECT ZPARTNERNAME FROM ZWACHATSESSION
               WHERE ZSESSIONTYPE = 4 AND ZPARTNERNAME IS NOT NULL))
          AND m.ZTEXT IS NOT NULL AND length(m.ZTEXT) > 0
          AND m.ZMESSAGEDATE >= \(floor)
        GROUP BY s.ZCONTACTJID ORDER BY MAX(m.ZMESSAGEDATE) DESC, s.ZCONTACTJID
        """
        let statement = try prepare(sql)
        defer { sqlite3_finalize(statement) }
        var result: [WhatsAppChatChoice] = []
        var step = sqlite3_step(statement)
        while step == SQLITE_ROW {
            defer { step = sqlite3_step(statement) }
            guard let jid = text(statement, 0), !jid.isEmpty else { continue }
            let name = text(statement, 1).flatMap { $0.isEmpty ? nil : $0 } ?? "WhatsApp chat"
            result.append(.init(id: jid, name: String(name.prefix(100)),
                                lastMessage: Date(timeIntervalSinceReferenceDate: sqlite3_column_double(statement, 3)),
                                messageCount: Int(sqlite3_column_int64(statement, 2))))
        }
        guard step == SQLITE_DONE else { throw WhatsAppLocalError.unavailable }
        return result
    }

    func windows(selected: Set<String>, now: Date, calendar: Calendar = .current) throws -> [WhatsAppWindow] {
        guard !selected.isEmpty else { return [] }
        let placeholders = Array(repeating: "?", count: selected.count).joined(separator: ",")
        let mediaStatement = try? prepare("SELECT m.Z_PK, a.ZMEDIALOCALPATH FROM ZWAMESSAGE m LEFT JOIN ZWAMEDIAITEM a ON a.Z_PK = m.ZMEDIAITEM LIMIT 0")
        let hasMedia = mediaStatement != nil
        if let mediaStatement { sqlite3_finalize(mediaStatement) }
        let mediaColumn = hasMedia ? "a.ZMEDIALOCALPATH" : "NULL"
        let mediaJoin = hasMedia ? "LEFT JOIN ZWAMEDIAITEM a ON a.Z_PK = m.ZMEDIAITEM" : ""
        let sql = """
        WITH recent AS (
        SELECT s.ZCONTACTJID, COALESCE(s.ZPARTNERNAME, ''), m.Z_PK,
               m.ZMESSAGEDATE, m.ZISFROMME, m.ZTEXT,
               m.ZPUSHNAME, gm.ZCONTACTNAME, gm.ZFIRSTNAME, \(mediaColumn),
               ROW_NUMBER() OVER (PARTITION BY s.ZCONTACTJID ORDER BY m.ZMESSAGEDATE DESC, m.Z_PK DESC) AS position
        FROM ZWAMESSAGE m JOIN ZWACHATSESSION s ON m.ZCHATSESSION = s.Z_PK
        \(mediaJoin)
        LEFT JOIN ZWAGROUPMEMBER gm ON m.ZGROUPMEMBER = gm.Z_PK
        WHERE s.ZSESSIONTYPE IN (0, 1) AND s.ZCONTACTJID IN (\(placeholders))
          AND NOT (s.ZSESSIONTYPE = 1 AND s.ZPARTNERNAME IS NOT NULL AND s.ZPARTNERNAME IN
              (SELECT ZPARTNERNAME FROM ZWACHATSESSION
               WHERE ZSESSIONTYPE = 4 AND ZPARTNERNAME IS NOT NULL))
          AND (length(COALESCE(m.ZTEXT, '')) > 0 OR \(mediaColumn) IS NOT NULL)
          AND m.ZMESSAGEDATE >= ? AND m.ZMESSAGEDATE <= ?
        )
        SELECT * FROM recent WHERE position <= 30 ORDER BY ZMESSAGEDATE DESC, Z_PK DESC
        """
        let statement = try prepare(sql)
        defer { sqlite3_finalize(statement) }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (index, id) in selected.sorted().enumerated() {
            guard id.withCString({ sqlite3_bind_text(statement, Int32(index + 1), $0, -1, transient) }) == SQLITE_OK else {
                throw WhatsAppLocalError.unavailable
            }
        }
        let windowStart = now.addingTimeInterval(-InformationSourceID.summaryLookback)
        guard sqlite3_bind_double(statement, Int32(selected.count + 1), windowStart.timeIntervalSinceReferenceDate) == SQLITE_OK,
              sqlite3_bind_double(statement, Int32(selected.count + 2), now.timeIntervalSinceReferenceDate) == SQLITE_OK else {
            throw WhatsAppLocalError.unavailable
        }
        var grouped: [String: [WhatsAppWindow.Message]] = [:]
        var names: [String: String] = [:]
        var step = sqlite3_step(statement)
        while step == SQLITE_ROW {
            defer { step = sqlite3_step(statement) }
            guard let jid = text(statement, 0) else { continue }
            let body = text(statement, 5) ?? ""
            let name = text(statement, 1).flatMap { $0.isEmpty ? nil : $0 } ?? "WhatsApp chat"
            names[jid] = String(name.prefix(100))
            let speaker: String
            if sqlite3_column_int(statement, 4) == 1 { speaker = "You" }
            else if jid.hasSuffix("@g.us") {
                speaker = Self.cleanName(text(statement, 6))
                    ?? Self.cleanName(text(statement, 7))
                    ?? Self.cleanName(text(statement, 8))
                    ?? "Group member"
            } else { speaker = names[jid]! }
            // A pasted paragraph stays one attributed message for the parser.
            let inlineBody = body.prefix(500).split(whereSeparator: \.isNewline).joined(separator: " ")
            let line = "\(speaker): \(inlineBody)"
            // The ordinary chat preview stays short. Preserve line boundaries
            // and more of a long caption within the existing window byte cap.
            var captionBudget = 4_000
            let caption = body.prefix { character in
                captionBudget -= String(character).utf8.count
                return captionBudget >= 0
            }
            grouped[jid, default: []].append(.init(rowID: sqlite3_column_int64(statement, 2),
                date: Date(timeIntervalSinceReferenceDate: sqlite3_column_double(statement, 3)), line: line, outgoing: sqlite3_column_int(statement, 4) == 1,
                mediaPath: text(statement, 9), announcementCaption: String(caption),
                captionWasClipped: caption.endIndex != body.endIndex))
        }
        guard step == SQLITE_DONE else { throw WhatsAppLocalError.unavailable }
        return grouped.compactMap { jid, rows in
            guard let newest = rows.first else { return nil }
            var messages: [WhatsAppWindow.Message] = []
            var remaining = 4_000
            for row in rows {
                let cost = row.line.utf8.count + 1
                if cost > remaining {
                    if !messages.isEmpty { break }
                    // Preserve the beginning of the newest message at a
                    // character boundary even for unusually large graphemes.
                    let line = String(row.line.prefix { character in
                        remaining -= String(character).utf8.count
                        return remaining > 0
                    })
                    messages.append(.init(rowID: row.rowID, date: row.date, line: line, outgoing: row.outgoing,
                                          mediaPath: row.mediaPath, announcementCaption: row.announcementCaption,
                                          captionWasClipped: row.captionWasClipped))
                    break
                }
                messages.append(row)
                remaining -= cost
            }
            guard let lastRowID = messages.map(\.rowID).max() else { return nil }
            return WhatsAppWindow(chatID: jid, name: names[jid] ?? "WhatsApp chat",
                                  lastRowID: lastRowID, lastMessage: newest.date,
                                  messages: messages.reversed())
        }.sorted { $0.lastMessage > $1.lastMessage }
    }

    private func prepare(_ sql: String) throws -> OpaquePointer {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            sqlite3_finalize(statement)
            throw WhatsAppLocalError.schema
        }
        return statement
    }
    private func text(_ statement: OpaquePointer?, _ index: Int32) -> String? {
        guard let raw = sqlite3_column_text(statement, index) else { return nil }
        return String(cString: raw)
    }
    private static func cleanName(_ raw: String?) -> String? {
        guard let value = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return nil }
        if !value.contains(" ") && (value.contains("/") || value.count > 24) { return nil }
        return String(value.filter { !$0.isNewline && !$0.isControl }.prefix(80))
    }
}

private extension Character {
    var isControl: Bool { unicodeScalars.allSatisfy(CharacterSet.controlCharacters.contains) }
}

struct WhatsAppLocalSource: InformationSource {
    let id: InformationSourceID = .whatsapp
    let access: WhatsAppLocalAccess
    let understanding: SuzzmeUnderstandingPipeline

    func authorization() async -> InformationHealthState {
        guard await access.hasFolder() else { return .permissionRequired }
        guard !(await access.selectedChatIDs()).isEmpty else { return .permissionRequired }
        guard await access.canRead() else { return .authorizationExpired }
        return .healthy
    }

    func fetch(now: Date, checkpoint: Date?) async throws -> InformationBatch {
        try await fetchWindow(now: now, calendar: .current, includeEarlierWindows: false)
    }

    func fetchForBriefing(now: Date, checkpoint: Date?, cutoff: Date, calendar: Calendar) async throws -> InformationBatch {
        try await fetchWindow(now: cutoff, calendar: calendar, includeEarlierWindows: true)
    }

    func fetchVerifiedForBriefing(now: Date, checkpoint: Date?, cutoff: Date, calendar: Calendar) async throws -> InformationBatch {
        try await fetchWindow(now: cutoff, calendar: calendar, includeEarlierWindows: false, verifiedOnly: true)
    }

    private func fetchWindow(now: Date, calendar: Calendar, includeEarlierWindows: Bool, verifiedOnly: Bool = false) async throws -> InformationBatch {
        let hasLocal = !(await access.selectedChatIDs()).isEmpty
        let result = hasLocal ? try await access.windows(now: now, calendar: calendar) : nil
        let local = try await localUpdates(for: result?.values ?? [], committedRows: result?.committed ?? [:],
                                           calendar: calendar, includeEarlierWindows: includeEarlierWindows,
                                           owner: result?.generation, verifiedOnly: verifiedOnly)
        if let result, !(await access.isCurrent(result.generation)) { throw InformationError.staleCycle }
        let windowStart = now.addingTimeInterval(-InformationSourceID.summaryLookback)
        return .init(observations: local.observations, complete: false,
                     window: .init(start: windowStart, end: now),
                     validatedExternalIDs: local.validatedIDs, sourceRevision: result?.generation)
    }

    func localUpdates(for windows: [WhatsAppWindow], committedRows: [String: Int64],
                      calendar: Calendar, includeEarlierWindows: Bool, owner: UUID? = nil, verifiedOnly: Bool = false) async throws
        -> (observations: [InformationObservation], validatedIDs: [String]) {
        var observations: [InformationObservation] = []
        var validatedIDs: [String] = []

        for window in windows {
            try Task.checkCancellation()
            let chatKey = WhatsAppLocalAccess.hash(window.chatID)
            let committed = committedRows[chatKey, default: 0]
            var seenAnnouncements: Set<String> = []
            var announcementRows: Set<Int64> = []
            var attachmentChecks = 0
            for message in window.messages.reversed() {
                guard seenAnnouncements.count < 5 else { break }
                if verifiedOnly, message.rowID <= committed { continue }
                let preview = message.line.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false).last
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) } ?? ""
                let caption = message.announcementCaption?.trimmingCharacters(in: .whitespacesAndNewlines) ?? preview
                guard PrivacyEngine().classify(message.line).policy != .neverProcess,
                      PrivacyEngine().classify(caption).policy != .neverProcess else { continue }
                let captionIsNotice = Self.isAnnouncement(caption) || Self.isAnnouncement(preview)
                var attachmentText: String?
                if !verifiedOnly, let path = message.mediaPath, let owner, attachmentChecks < 4,
                   captionIsNotice || window.chatID.hasSuffix("@g.us") {
                    attachmentChecks += 1
                    attachmentText = await access.attachmentText(path: path, owner: owner)
                }
                try Task.checkCancellation()
                let readableAttachment = attachmentText.flatMap {
                    $0.count <= 12_000 && PrivacyEngine().classify($0).policy != .neverProcess ? $0 : nil
                }
                let attachmentLines = Self.announcementAttachmentLines(readableAttachment ?? "")
                guard captionIsNotice || readableAttachment.map(Self.isAnnouncement) == true ||
                    attachmentLines.contains(where: { !$0.hasPrefix("Needs review") }) else { continue }
                announcementRows.insert(message.rowID)
                let fingerprint = WhatsAppLocalAccess.hash(caption.isEmpty || message.mediaPath != nil
                    ? String(message.rowID)
                    : caption.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " "))
                guard seenAnnouncements.insert(fingerprint).inserted else { continue }
                let externalID = "chat12:\(chatKey):0:announcement:\(fingerprint)"
                validatedIDs.append(externalID)
                guard includeEarlierWindows || message.rowID > committed || !attachmentLines.isEmpty else { continue }
                let attachment = readableAttachment ?? ""
                let isLong = caption.count + attachment.count + 2 > WhatsAppAnnouncementEvidence.promptLimit
                    || caption.count > 500 || message.captionWasClipped
                let facts = [isLong ? caption : preview, attachment].filter { !$0.isEmpty }.joined(separator: "\n\n")
                let evidence = isLong
                    ? try WhatsAppAnnouncementEvidence.select(caption: caption, attachment: attachment) : nil
                if let owner, !(await access.isCurrent(owner)) { throw InformationError.staleCycle }
                let words = Set(preview.lowercased().split { !$0.isLetter })
                let messageDay = calendar.startOfDay(for: message.date)
                let announcedDay = evidence == nil && words.contains("tomorrow") && !words.contains("today")
                    ? calendar.date(byAdding: .day, value: 1, to: messageDay) : nil
                let dateLabel = announcedDay.map {
                    let formatter = DateFormatter()
                    formatter.calendar = calendar
                    formatter.timeZone = calendar.timeZone
                    formatter.dateStyle = .medium
                    return " · " + formatter.string(from: $0)
                } ?? ""
                let summary: SuzzmeGroundedSummary?
                if verifiedOnly || evidence?.needsReview == true {
                    summary = nil
                } else {
                    do {
                        summary = try await understanding.summarizeGroundedFacts(evidence?.prompt ?? facts)
                    } catch is CancellationError {
                        throw CancellationError()
                    } catch {
                        summary = nil
                    }
                }
                try Task.checkCancellation()
                let fallback = evidence?.fallback ?? facts
                let text = summary.map { result in
                    let value = result.text.trimmingCharacters(in: .whitespacesAndNewlines)
                    // A token-limited model answer must not replace a complete
                    // requirement with a sentence fragment. Keep grounded facts.
                    let complete = !result.usedOnDeviceModel || value.last.map { ".!?".contains($0) } == true
                    let preservesEvidence = evidence.map { result.usedOnDeviceModel && $0.accepts(value) } ?? true
                    return complete && preservesEvidence && PrivacyEngine().classify(value).policy != .neverProcess
                        ? value : fallback
                } ?? fallback
                let category = Self.announcementCategory(facts) ?? "Announcement"
                let original = message.date.formatted(date: .abbreviated, time: .shortened)
                let attachmentDetails = message.mediaPath == nil || verifiedOnly ? [] : (attachmentLines.isEmpty
                    ? ["Needs review · Attachment is unavailable or no key details could be read."]
                    : attachmentLines)
                let evidenceDetails = message.captionWasClipped || evidence?.omittedDetails == true
                    ? ["Needs review · Some details could not fit. Check the original update."] : []
                observations.append(.init(
                    externalID: externalID,
                    title: InformationSummaryPresentation.boundedSummary("WhatsApp · \(window.name)\(dateLabel): \(category) · \(text)", limit: InformationLimits.announcementCharacters),
                    privateNotes: preview,
                    location: (["Original message · \(original)"] + evidenceDetails + attachmentDetails).joined(separator: "\n"),
                    entities: ["whatsapp", "announcement"] + (message.mediaPath == nil ? [] : ["has-attachment"]) + [window.name]
                        + ((facts.localizedCaseInsensitiveContains("forms.gle/") || facts.localizedCaseInsensitiveContains("docs.google.com/forms")) ? ["form-request"] : []),
                    modifiedAt: message.date,
                    effectiveAt: ["Cancellation", "Schedule change"].contains(category) ? nil : announcedDay ?? message.date,
                    kindHint: category == "Cancellation" ? .cancellation
                        : category == "Schedule change" ? .scheduleChange : .generalUpdate,
                    isAllDay: announcedDay == nil ? nil : true
                ))
            }
            guard let message = window.messages.last(where: {
                let body = $0.line.split(separator: ":", maxSplits: 1).last ?? ""
                let words = body.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber })
                let acknowledgments: Set<String> = ["ok", "okay", "thanks", "thank you", "got it", "noted", "yes", "sure", "hi", "hello"]
                return !words.isEmpty && !acknowledgments.contains(words.joined(separator: " "))
            }) else { continue }
            let text = message.line
            guard PrivacyEngine().classify(text).policy != .neverProcess else { continue }
            let externalID = "chat12:\(chatKey):\(message.rowID)"
            let isNotice = announcementRows.contains(message.rowID)
                || Self.isAnnouncement(message.announcementCaption ?? "")
                || Self.isAnnouncement(String(text.split(separator: ":", maxSplits: 1).last ?? ""))
            let hasLaterReply = window.messages.contains { $0.rowID > message.rowID && $0.outgoing == true }
            var signals: [String] = []
            if !isNotice, let outgoing = message.outgoing {
                signals.append(outgoing ? "outgoing" : "incoming")
                if !hasLaterReply, let body = text.split(separator: ":", maxSplits: 1).last,
                   let cue = ConversationCue.detect(String(body), outgoing: outgoing) {
                    signals.append(cue.rawValue)
                }
            }
            let insights = isNotice || hasLaterReply ? [] : WhatsAppMessageParser.extractInsights(chatName: window.name,
                text: text, referenceDate: message.date, calendar: calendar, outgoing: message.outgoing)
            if message.rowID == committed && !includeEarlierWindows {
                validatedIDs.append(externalID)
                validatedIDs.append(contentsOf: insights.map { externalID + ":" + WhatsAppLocalAccess.hash($0.title) })
                continue
            }
            guard includeEarlierWindows || message.rowID > committed else { continue }

            let summaryText: String
            if isNotice || verifiedOnly {
                summaryText = text
            } else if let modelSummary = try? await understanding.summarizeGroundedFacts("WhatsApp \(window.name): \(text)"),
               modelSummary.usedOnDeviceModel,
               PrivacyEngine().classify(modelSummary.text).policy != .neverProcess {
                summaryText = modelSummary.text
            } else {
                summaryText = text
            }

            let title = "WhatsApp · \(window.name): \(summaryText)"
            observations.append(.init(
                externalID: externalID,
                title: String(title.prefix(240)),
                entities: (isNotice
                    ? ["whatsapp", "announcement-source-row", window.name] : ["whatsapp", window.name] + signals)
                    + (message.mediaPath == nil ? [] : ["has-attachment"]),
                modifiedAt: message.date,
                effectiveAt: message.date,
                kindHint: .generalUpdate
            ))

            for insight in insights {
                let insightID = externalID + ":" + WhatsAppLocalAccess.hash(insight.title)
                observations.append(.init(
                    externalID: insightID,
                    title: String(insight.title.prefix(240)),
                    privateNotes: insight.detail,
                    entities: ["whatsapp", "task", window.name] + signals,
                    modifiedAt: message.date,
                    effectiveAt: insight.date ?? message.date,
                    kindHint: insight.kindHint
                ))
            }
        }

        return (observations, validatedIDs)
    }

    static func timetableLines(_ text: String) -> [String] {
        guard text.count <= 12_000, PrivacyEngine().classify(text).policy != .neverProcess else { return [] }
        let lines = text.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let time = #/(?i)\b(?:0?[1-9]|1[0-2]):[0-5][0-9]\s*(?:am|pm)\b|\b(?:[01][0-9]|2[0-3]):[0-5][0-9]\b/#
        let date = #/(?i)\b[0-9]{1,2}(?:st|nd|rd|th)?\s+(?:jan[a-z]*|feb[a-z]*|mar[a-z]*|apr[a-z]*|may|jun[a-z]*|jul[a-z]*|aug[a-z]*|sep[a-z]*|oct[a-z]*|nov[a-z]*|dec[a-z]*)\s+[0-9]{4}\b|\b[0-9]{4}-[0-9]{2}-[0-9]{2}\b/#
        let dates = Set(lines.flatMap { $0.matches(of: date).map { String($0.output) } })
        let rows = lines.compactMap { line -> String? in
            let times = line.matches(of: time)
            guard !times.isEmpty, let first = times.first else { return nil }
            let cells = line.split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }
            let leading = String(line[..<first.range.lowerBound]).trimmingCharacters(in: .whitespaces)
            let subject = (cells.count > 1 ? cells.first : nil) ?? leading
            let rowDates = line.matches(of: date)
            let rowDate = rowDates.count == 1 ? rowDates.first.map { String($0.output) }
                : (rowDates.isEmpty && dates.count == 1 ? dates.first : nil)
            let hasSubject = subject.rangeOfCharacter(from: .letters) != nil
                && subject.firstMatch(of: date) == nil && subject.firstMatch(of: time) == nil
            guard times.count == 2, hasSubject, let rowDate else {
                return "Needs review · " + String(line.prefix(160))
            }
            let section = cells.dropFirst().first.flatMap { cell in
                cell.range(of: #"(?i)^(?:mcq['’]?s?|coding|practical|theory)$"#, options: .regularExpression) == nil
                    ? nil : " (\(cell))"
            } ?? ""
            return "\(subject)\(section) · \(rowDate) · \(times[0].output)–\(times[1].output)"
        }
        if rows.isEmpty {
            return lines.isEmpty ? [] : ["Needs review · Schedule rows couldn’t be matched. Check the original attachment."]
        }
        return Array(rows.prefix(20))
    }

    static func announcementAttachmentLines(_ text: String) -> [String] {
        let table = timetableLines(text)
        if table.contains(where: { !$0.hasPrefix("Needs review") }) { return table }
        let details = text.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { announcementCategory($0) != nil }
            .prefix(8)
        guard !details.isEmpty else { return table }
        return details.map { "Needs review · " + String($0.prefix(180)) }
    }

    static func announcementCategory(_ text: String) -> String? {
        let patterns = [
            ("Cancellation", #"\b(?:cancelled|canceled|called off|will not take place)\b"#),
            ("Schedule change", #"\b(?:rescheduled|postponed|brought forward|moved to|(?:time|date|venue|location|schedule) (?:has )?changed)\b"#),
            ("Deadline", #"\b(?:deadline|due (?:by|on|today|tomorrow)|(?:submit|apply|register|complete)\b.{0,80}\b(?:by|before|no later than))\b"#),
            ("Request", #"\b(?:action required|please\s+(?:submit|bring|complete|register|report|attend|confirm|reply|install|download|fill|review|send)|(?:everyone|all members)\s+(?:must|should))\b"#)
        ]
        for (category, pattern) in patterns where text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil {
            return category
        }
        return nil
    }

    static func isAnnouncement(_ text: String) -> Bool {
        let lower = text.lowercased()
        let words = Set(lower.split { !$0.isLetter && !$0.isNumber }.map(String.init))
        if !text.trimmingCharacters(in: .whitespacesAndNewlines).hasSuffix("?"),
           announcementCategory(text) != nil { return true }
        if lower.contains("forms.gle/") || lower.contains("docs.google.com/forms/") { return true }
        let topics: Set<String> = ["exam", "exams", "examination", "assessment", "timetable", "deadline", "registration", "submission"]
        let signals: Set<String> = ["tomorrow", "today", "scheduled", "rescheduled", "cancelled", "canceled",
                                    "mandatory", "submit", "report", "venue", "updated", "deadline"]
        if !words.isDisjoint(with: topics) && !words.isDisjoint(with: signals) { return true }

        // Notice-style headings carry more signal than the same words in conversation.
        if text.range(of: #"(?im)^\s*[^\p{L}\p{N}\r\n]*?(?:(?:important|urgent|official)\s+(?:announcement|notice|update|message|information)|announcement|attention(?:\s+(?:everyone|all|students|team))?|important|urgent|please\s+note|action\s+required)\s*[:!—–-]+\s*\S"#,
                      options: .regularExpression) != nil { return true }

        let groupGreeting = lower.range(of: #"^\s*[^\p{L}\p{N}]*dear\s+(?:students|members|team|everyone|all)\b"#,
                                        options: .regularExpression) != nil
        let groupRequests: Set<String> = ["install", "download", "bring", "complete", "submit", "register", "report", "attend"]
        if groupGreeting && words.contains("please") && !words.isDisjoint(with: groupRequests) { return true }

        let noticeCues: Set<String> = ["announcement", "notice", "important", "attention", "urgent", "mandatory"]
        let actionCues: Set<String> = ["deadline", "required", "submit", "register", "cancelled",
                                      "canceled", "rescheduled", "postponed", "venue", "closure"]
        let contextCues: Set<String> = ["students", "everyone", "attendees", "staff", "members",
                                       "today", "tomorrow", "by", "before", "from"]
        return !words.isDisjoint(with: noticeCues) && !words.isDisjoint(with: actionCues)
            && !words.isDisjoint(with: contextCues)
    }

    func permitsSavedReference(_ reference: String) async -> Bool? {
        await access.permits(reference)
    }

    func permits(_ event: InformationEvent, now: Date) async -> Bool {
        return await access.permits(event.externalID)
    }

    func didCommit(_ batch: InformationBatch) async {
        guard let owner = batch.sourceRevision else { return }
        await access.markCommitted(Array(batch.observations.prefix(InformationLimits.intake)), owner: owner)
    }
}
#endif

#if os(macOS)
/// Only explicitly shared browser chat snapshots. Raw text stays in memory;
/// existing InformationSource intake persists only grounded local summaries.
actor WhatsAppWebAccess {
    static let shared = WhatsAppWebAccess()
    static let enabledKey = "suzzme.whatsapp.web.enabled"

    struct Snapshot: Sendable, Codable {
        let id: String
        let chatName: String
        let text: String
        let capturedAt: Date
    }

    private var snapshots: [String: Snapshot] = [:]

    func enabled() -> Bool { UserDefaults.standard.bool(forKey: Self.enabledKey) }
    func setEnabled(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: Self.enabledKey)
        if !enabled { snapshots.removeAll() }
    }
    func clear() { snapshots.removeAll() }

    func receive(chatID: String, chatName: String = "WhatsApp Chat", text: String, now: Date = .now) -> Bool {
        guard enabled(), UUID(uuidString: chatID) != nil, !text.isEmpty, text.utf8.count <= 12000,
              PrivacyEngine().classify(text).policy != .neverProcess else { return false }
        snapshots = snapshots.filter { now.timeIntervalSince($0.value.capturedAt) < 86400 }
        guard snapshots[chatID] != nil || snapshots.count < 8 else { return false }
        snapshots[chatID] = .init(id: chatID, chatName: chatName, text: text, capturedAt: now)
        return true
    }

    /// Ingest a chat snapshot from direct web sync or manual chat import.
    @discardableResult
    func addWebChat(name: String, text: String, now: Date = .now) -> String? {
        setEnabled(true)
        let id = UUID().uuidString
        let success = receive(chatID: id, chatName: name.isEmpty ? "WhatsApp Web" : name, text: text, now: now)
        return success ? id : nil
    }

    func current(now: Date) -> [Snapshot] {
        guard enabled() else { return [] }
        return snapshots.values.filter { Calendar.current.isDate($0.capturedAt, inSameDayAs: now)
            && $0.capturedAt <= now }.sorted { $0.capturedAt < $1.capturedAt }
    }

    func permits(_ id: String, now: Date) -> Bool {
        let cleanID = id.replacingOccurrences(of: "web:", with: "").components(separatedBy: ":").first ?? id
        return enabled() && current(now: now).contains { $0.id == cleanID }
    }
}
#endif
