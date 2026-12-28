import Foundation

/// Read-only native inbox reader for Apple Mail on macOS.
/// Queries recent messages safely using bounded AppleScript with strict timeouts,
/// zero server proxies, and complete on-device privacy.
struct AppleMailSource: InformationSource {
    private static let localID = "suzzme:on-my-mac"
    static let selectionKey = "suzzme.mail.selectedAccounts"
    static var selectedAccounts: Set<String> {
        Set(UserDefaults.standard.stringArray(forKey: selectionKey) ?? [])
    }

    let id: InformationSourceID = .mail
    var summarize: (@Sendable (String) async throws -> SuzzmeGroundedSummary)? = nil

    func authorization() async -> InformationHealthState {
        #if os(macOS)
        do { _ = try await accounts(); return .healthy }
        catch InformationError.permissionDenied { return .permissionDenied }
        catch { return .temporarilyUnavailable }
        #else
        return .unsupported
        #endif
    }

    func fetch(now: Date, checkpoint: Date?) async throws -> InformationBatch {
        let window = DateInterval(start: now.addingTimeInterval(-7 * 86400), end: now)
        #if os(macOS)
        var observations = try await fetchInboxMessages(now: now)
        if let summarize {
            for index in observations.indices.prefix(4) {
                try Task.checkCancellation()
                let original = observations[index]
                let excerpt = original.privateNotes
                guard !excerpt.isEmpty,
                      PrivacyEngine().classify(excerpt).policy != .neverProcess else { continue }
                guard let result = try? await summarize("Email content excerpt: " + excerpt),
                      result.usedOnDeviceModel, !result.text.isEmpty,
                      PrivacyEngine().classify(result.text).policy != .neverProcess else { continue }
                observations[index] = InformationObservation(
                    externalID: original.externalID,
                    title: "Email · " + String(result.text.prefix(240)),
                    entities: original.entities.filter { $0 != "email-subject-only" && !$0.hasPrefix(MailOrderDate.entityPrefix) } + ["email-body-summary", "email-body-excerpt"]
                        + (MailOrderDate.extract(from: excerpt, receivedAt: original.modifiedAt).map { [$0.entity] } ?? []),
                    modifiedAt: original.modifiedAt, effectiveAt: original.effectiveAt, kindHint: original.kindHint)
            }
        }
        return InformationBatch(
            observations: observations,
            complete: false,
            window: window,
            validatedExternalIDs: observations.map(\.externalID)
        )
        #else
        return InformationBatch(observations: [], complete: true, window: window)
        #endif
    }

    func permits(_ event: InformationEvent, now: Date) async -> Bool {
        let parts = event.externalID.split(separator: ":", maxSplits: 2)
        return parts.count == 3 && parts[0] == "applemail" && Self.selectedAccounts.contains(String(parts[1]))
    }

    #if os(macOS)
    struct Account: Identifiable, Sendable {
        let id: String
        let name: String
    }

    func accounts() async throws -> [Account] {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    let result = try Self.run("""
                        with timeout of 5 seconds
                            tell application "Mail"
                                set rows to {}
                                repeat with a in (every account whose enabled is true)
                                    set end of rows to {(id of a as text), (name of a as text)}
                                end repeat
                                if (count of every mailbox) > 0 then set end of rows to {"\(Self.localID)", "On My Mac"}
                                return rows
                            end tell
                        end timeout
                        """)
                    let accounts = (0..<result.numberOfItems).compactMap { index -> Account? in
                        guard let row = result.atIndex(index + 1),
                              let id = row.atIndex(1)?.stringValue, !id.isEmpty,
                              let name = row.atIndex(2)?.stringValue else { return nil }
                        return Account(id: Data(id.utf8).base64EncodedString(), name: name)
                    }
                    continuation.resume(returning: accounts)
                } catch { continuation.resume(throwing: error) }
            }
        }
    }

    private static func run(_ source: String) throws -> NSAppleEventDescriptor {
        guard let script = NSAppleScript(source: source) else { throw InformationError.unavailable }
        var error: NSDictionary?
        let result = script.executeAndReturnError(&error)
        if let error {
            if (error[NSAppleScript.errorNumber] as? NSNumber)?.intValue == -1743 {
                throw InformationError.permissionDenied
            }
            throw InformationError.unavailable
        }
        return result
    }

    private func fetchInboxMessages(now: Date) async throws -> [InformationObservation] {
        let allowed = try await accounts().filter { Self.selectedAccounts.contains($0.id) }
        guard !allowed.isEmpty else { return [] }
        let identifiers = allowed.compactMap { Data(base64Encoded: $0.id) }
            .compactMap { String(data: $0, encoding: .utf8) }
            .filter { !$0.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) }
            .map { "\"" + $0.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\"" }
            .joined(separator: ", ")
        return try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let fetchScript = """
                with timeout of 4 seconds
                        tell application "Mail"
                            set msgList to {}
                            set totalCount to 0
                            repeat with accountID in {\(identifiers)}
                            if totalCount is greater than or equal to 100 then exit repeat
                            set currentAccountID to contents of accountID
                            if currentAccountID is "\(Self.localID)" then
                                set boxes to every mailbox
                            else
                                set selectedAccount to first account whose id is currentAccountID
                                set boxes to {mailbox "INBOX" of selectedAccount}
                            end if
                            set maxCount to 25
                            set currentCount to 0
                            repeat with ibox in boxes
                            if currentCount is greater than or equal to maxCount or totalCount is greater than or equal to 100 then exit repeat
                            set msgs to (messages of ibox whose date received > ((current date) - 7 * days))
                            repeat with m in msgs
                                if currentCount is greater than or equal to maxCount or totalCount is greater than or equal to 100 then exit repeat
                                set currentCount to currentCount + 1
                                set totalCount to totalCount + 1
                                
                                set mId to ""
                                try
                                    set mId to (message id of m as string)
                                end try
                                if mId is "" then
                                    try
                                        set mId to (id of m as string)
                                    end try
                                end if
                                
                                set mSub to ""
                                try
                                    set mSub to (subject of m as string)
                                end try
                                
                                set mSender to ""
                                try
                                    set mSender to (sender of m as string)
                                end try
                                
                                set mDate to ""
                                try
                                    set mDate to ((date received of m) as «class isot» as string)
                                end try
                                
                                set mRead to false
                                try
                                    set mRead to (read status of m as boolean)
                                end try
                                
                                set mSnippet to ""
                                try
                                    set cnt to content of m as string
                                    if length of cnt > 250 then
                                        set mSnippet to text 1 thru 250 of cnt
                                    else
                                        set mSnippet to cnt
                                    end if
                                end try
                                
                                set end of msgList to {(contents of accountID), mId, mSub, mSender, mDate, (mRead as string), mSnippet}
                            end repeat
                            end repeat
                            end repeat
                            return msgList
                        end tell
                end timeout
                """

                let descriptor: NSAppleEventDescriptor
                do { descriptor = try Self.run(fetchScript) }
                catch { continuation.resume(throwing: error); return }

                var results: [InformationObservation] = []
                let isoFormatter = ISO8601DateFormatter()

                for i in 1...max(1, descriptor.numberOfItems) {
                    guard let item = descriptor.atIndex(i), item.numberOfItems == 7,
                          let accountID = item.atIndex(1)?.stringValue else { continue }
                    let scope = Data(accountID.utf8).base64EncodedString()
                    guard Self.selectedAccounts.contains(scope) else { continue }
                    let rawID = item.atIndex(2)?.stringValue ?? ""
                    let subject = item.atIndex(3)?.stringValue ?? ""
                    let sender = item.atIndex(4)?.stringValue ?? ""
                    let dateStr = item.atIndex(5)?.stringValue ?? ""
                    let isRead = item.atIndex(6)?.stringValue == "true"
                    let snippet = item.atIndex(7)?.stringValue ?? ""

                    guard !subject.isEmpty || !snippet.isEmpty else { continue }

                    let senderName = Self.cleanSenderName(from: sender)
                    let date = isoFormatter.date(from: dateStr) ?? now

                    let isUrgent = Self.isImportant(subject: subject, snippet: snippet)
                    let prefix: String
                    if !isRead && isUrgent {
                        prefix = "Important unread email · "
                    } else if isUrgent {
                        prefix = "Important email · "
                    } else if !isRead {
                        prefix = "Unread email · "
                    } else {
                        prefix = "Email · "
                    }

                    let cleanSubject = String(subject.filter { !$0.isNewline && !$0.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) }.prefix(160)).trimmingCharacters(in: .whitespacesAndNewlines)
                    let title = "\(prefix)\(senderName): \(cleanSubject.isEmpty ? "No Subject" : cleanSubject)"

                    results.append(InformationObservation(
                        externalID: "applemail:\(scope):" + (rawID.isEmpty ? UUID().uuidString : rawID),
                        title: title,
                        privateNotes: String(snippet.prefix(300)),
                        entities: [senderName, "email-subject-only"],
                        modifiedAt: date,
                        effectiveAt: date,
                        kindHint: .emailUpdate
                    ))
                }

                continuation.resume(returning: results)
            }
        }
    }

    private static func cleanSenderName(from header: String) -> String {
        let trimmed = header.trimmingCharacters(in: .whitespacesAndNewlines)
        if let bracketIndex = trimmed.firstIndex(of: "<") {
            let name = trimmed[..<bracketIndex]
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
            if !name.isEmpty {
                return String(name.prefix(60))
            }
        }
        let resolved = ContactNameResolver.shared.resolve(email: trimmed)
        if !resolved.isEmpty && resolved != trimmed {
            return String(resolved.prefix(60))
        }
        if trimmed.contains("@") {
            let parts = trimmed.components(separatedBy: "@")
            if let first = parts.first, !first.isEmpty {
                return String(first.capitalized.prefix(60))
            }
        }
        return String(trimmed.prefix(60))
    }

    private static func isImportant(subject: String, snippet: String) -> Bool {
        let text = "\(subject) \(snippet)".lowercased()
        let keywords = [
            "urgent", "action required", "important", "billing", "invoice",
            "payment", "overdue", "alert", "security alert", "verify",
            "deadline", "appointment", "flight", "reservation", "interview",
            "offer", "reminder", "failed", "cancelled", "confirmed"
        ]
        return keywords.contains { text.contains($0) }
    }
    #endif
}
