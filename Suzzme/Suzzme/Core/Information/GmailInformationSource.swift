import Foundation
import CryptoKit

enum GmailScope {
    static let metadata = "https://www.googleapis.com/auth/gmail.metadata"
    static let readonly = "https://www.googleapis.com/auth/gmail.readonly"
}

enum GmailLimits {
    static let messagesPerRefresh = 30
    static let bodiesPerRefresh = 4
    static let responseBytes = 256 * 1024
    static let refreshSeconds: TimeInterval = 60
}

struct GmailBodySummary: Sendable {
    let text: String
    let usedOnDeviceModel: Bool
}

struct GmailDraftEvidence: Codable, Equatable, Sendable {
    let threadID: String
    let messageID: String
    let revision: String
    let subject: String
    let receivedAt: Date
}

enum GmailDraftReadError: Error {
    case noMatch, ambiguous, changed, noReadableContent
}

struct GmailInformationSource: InformationSource {
    let id = InformationSourceID.gmail
    let account: any GmailAuthorizationProviding
    var transport: @Sendable (URLRequest) async throws -> (Data, URLResponse) = { request in
        try await GmailHTTPTransport.send(request)
    }
    var canSummarize: @Sendable () async -> Bool = { false }
    var summarize: @Sendable (String) async throws -> GmailBodySummary = { _ in
        GmailBodySummary(text: "", usedOnDeviceModel: false)
    }

    func authorization() async -> InformationHealthState {
        guard let selection = await account.gmailSelection() else { return .permissionRequired }
        if selection.includeBodies {
            guard await account.gmailBodyAccess() else { return .permissionRequired }
        }
        return await account.authorization()
    }

    func fetchForBriefing(now: Date, checkpoint: Date?, cutoff: Date, calendar: Calendar) async throws -> InformationBatch {
        try await fetch(now: min(now, cutoff), checkpoint: checkpoint)
    }

    func fetch(now: Date, checkpoint: Date?) async throws -> InformationBatch {
        guard let selection = await account.gmailSelection() else { throw InformationError.authorizationRequired }
        let grant = try await account.accessGrant()
        let deadline = ContinuousClock.now.advanced(by: .seconds(GmailLimits.refreshSeconds))
        let window = DateInterval(start: now.addingTimeInterval(-InformationSourceID.summaryLookback), end: now)
        let canUseModel = selection.includeBodies ? await canSummarize() : false
        let useBodies = selection.includeBodies && canUseModel
        // Gmail disallows search with metadata-only access. A read-only grant
        // permits date filters even when the user chooses headers only.
        let searchWindow = await account.gmailBodyAccess() ? window : nil
        let (references, truncated) = try await listInboxMessages(grant: grant, selection: selection,
                                                                 window: searchWindow, deadline: deadline)
        var limited = truncated
        var observations: [InformationObservation] = []
        var validatedIDs: [String] = []
        var bodyCandidates: [(index: Int, id: String, internalDate: String?)] = []

        for reference in references.prefix(GmailLimits.messagesPerRefresh) {
            try Task.checkCancellation()
            guard ContinuousClock.now < deadline else { limited = true; break }
            let metadata: GmailMessageMetadataResponse?
            do { metadata = try await message(id: reference.id, full: false, grant: grant, deadline: deadline) }
            catch InformationError.unavailable where !observations.isEmpty { limited = true; break }
            guard let metadata, Self.isSelected(metadata.labelIds, by: selection),
                  let observation = metadata.observation(), window.contains(observation.modifiedAt) else { continue }
            validatedIDs.append(grant.accountNamespace + selection.prefix + metadata.id)
            observations.append(InformationObservation(
                externalID: grant.accountNamespace + selection.prefix + observation.externalID,
                title: observation.title, entities: observation.entities,
                modifiedAt: observation.modifiedAt, effectiveAt: observation.modifiedAt, kindHint: observation.kindHint
            ))
            if useBodies {
                bodyCandidates.append((observations.count - 1, reference.id, metadata.internalDate))
            }
        }

        // Keep the authorized header snapshot even if local generation exhausts
        // the refresh budget. Raw message bodies never enter the stored batch.
        let rankedBodyCandidates = bodyCandidates.sorted {
            let left = observations[$0.index]
            let right = observations[$1.index]
            let leftImportant = left.title.hasPrefix("Important email · ")
            let rightImportant = right.title.hasPrefix("Important email · ")
            if leftImportant != rightImportant { return leftImportant }
            return left.modifiedAt > right.modifiedAt
        }
        for candidate in rankedBodyCandidates.prefix(GmailLimits.bodiesPerRefresh) {
            try Task.checkCancellation()
            guard ContinuousClock.now < deadline else { limited = true; break }
            let full: GmailMessageMetadataResponse?
            do { full = try await message(id: candidate.id, full: true, grant: grant, deadline: deadline) }
            catch GmailAPIError.tooLarge { continue }
            catch InformationError.unavailable { break }
            guard let full, Self.isSelected(full.labelIds, by: selection), full.internalDate == candidate.internalDate,
                  let body = full.readableBody() else { continue }
            let header = observations[candidate.index]
            let input = "\(header.title)\n\(body)"
            guard PrivacyEngine().classify(input).policy != .neverProcess else { continue }
            do {
                let result = try await summarize(input)
                guard result.usedOnDeviceModel, !result.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                      PrivacyEngine().classify(result.text).policy != .neverProcess,
                      result.text.range(of: #"(?i)(?:https?://|www\.|\b[a-z0-9._%+-]+@[a-z0-9.-]+\.[a-z]{2,})"#,
                          options: .regularExpression) == nil else { continue }
                observations[candidate.index] = InformationObservation(
                    externalID: header.externalID,
                    title: (header.title.hasPrefix("Important email · ") ? "Important email · " : "Email · ") + String(result.text.prefix(210)),
                    entities: header.entities.filter { $0 != "email-subject-only" && !$0.hasPrefix(MailOrderDate.entityPrefix) } + ["email-body-summary"]
                        + (MailOrderDate.extract(from: body, receivedAt: header.modifiedAt).map { [$0.entity] } ?? []),
                    modifiedAt: header.modifiedAt, effectiveAt: header.modifiedAt,
                    kindHint: header.kindHint
                )
            } catch is CancellationError { throw CancellationError() }
            catch { /* Keep the authorized header; never persist the raw body. */ }
        }

        try await account.validate(grant)
        guard await account.gmailSelection() == selection else { throw InformationError.staleCycle }
        return InformationBatch(
            observations: observations,
            complete: false,
            window: window,
            coverageLimited: limited, validatedExternalIDs: validatedIDs
        )
    }

    func permitsSavedReference(_ reference: String) async -> Bool? {
        guard let selection = await account.gmailSelection(), let grant = try? await account.accessGrant() else { return false }
        do { try await account.validate(grant) } catch { return false }
        return reference.hasPrefix(grant.accountNamespace + selection.prefix)
    }

    func permits(_ event: InformationEvent, now: Date) async -> Bool {
        await account.permitsGmailEvent(event)
    }

    /// Only the selected inbox and the thread of its exact subject match are
    /// read. The draft input body is returned in memory and never stored here.
    func readDraftEvidence(subject: String, scope: String, now: Date = .now) async throws -> (GmailDraftEvidence, String) {
        let (grant, selection) = try await draftAccess(scope: scope)
        let deadline = ContinuousClock.now.advanced(by: .seconds(30))
        let search = subject.split { !$0.isLetter && !$0.isNumber }.prefix(12).joined(separator: " ")
        guard !search.isEmpty else { throw GmailDraftReadError.noMatch }
        var components = URLComponents(string: "https://gmail.googleapis.com/gmail/v1/users/me/messages")
        components?.queryItems = [
            .init(name: "maxResults", value: "10"),
            .init(name: "q", value: "subject:(\(search))"),
            .init(name: "fields", value: "messages(id,threadId),nextPageToken")
        ] + selection.mode.labelIDs.map { .init(name: "labelIds", value: $0) }
        guard let url = components?.url else { throw InformationError.malformed }
        let data = try await request(url: url, grant: grant, deadline: deadline, draftSelection: selection)
        let list = try JSONDecoder().decode(GmailMessageListResponse.self, from: data)
        guard list.nextPageToken == nil else { throw GmailDraftReadError.ambiguous }
        let references = list.messages ?? []
        guard references.count <= 10, references.allSatisfy({ Self.validMessageID($0.id) }) else {
            throw InformationError.malformed
        }
        var matches: [(threadID: String, messageID: String, receivedAt: Date)] = []
        for reference in references {
            guard let threadID = reference.threadId, Self.validMessageID(threadID),
                  let header = try await message(id: reference.id, full: false, grant: grant, deadline: deadline, draftSelection: selection),
                  header.threadId == threadID, Self.isSelected(header.labelIds, by: selection),
                  let observation = header.observation(),
                  observation.modifiedAt >= now.addingTimeInterval(-7 * 86_400), observation.modifiedAt <= now,
                  Self.subject(of: header).map({ Self.sameSubject($0, subject) }) == true else { continue }
            matches.append((threadID, reference.id, observation.modifiedAt))
        }
        guard let match = matches.max(by: { ($0.receivedAt, $0.messageID) < ($1.receivedAt, $1.messageID) }) else {
            throw GmailDraftReadError.noMatch
        }
        guard matches.allSatisfy({ $0.threadID == match.threadID }) else { throw GmailDraftReadError.ambiguous }
        let revision = try await draftThreadRevision(threadID: match.threadID, messageID: match.messageID,
                                                     grant: grant, selection: selection, deadline: deadline)
        guard let full = try await message(id: match.messageID, full: true, grant: grant, deadline: deadline, draftSelection: selection),
              full.threadId == match.threadID, Self.isSelected(full.labelIds, by: selection),
              full.observation()?.modifiedAt == match.receivedAt, let readSubject = Self.subject(of: full),
              Self.sameSubject(readSubject, subject), let body = full.readableBody(),
              PrivacyEngine().classify(readSubject + "\n" + body).policy != .neverProcess else {
            throw GmailDraftReadError.noReadableContent
        }
        try await validateDraftAccess(grant: grant, selection: selection)
        return (GmailDraftEvidence(threadID: match.threadID, messageID: match.messageID, revision: revision,
                 subject: String(readSubject.prefix(180)), receivedAt: match.receivedAt), body)
    }

    func validateDraftEvidence(threadID: String, messageID: String, revision expectedRevision: String, scope: String) async throws {
        let (grant, selection) = try await draftAccess(scope: scope)
        let revision = try await draftThreadRevision(threadID: threadID, messageID: messageID,
            grant: grant, selection: selection, deadline: ContinuousClock.now.advanced(by: .seconds(15)))
        guard revision == expectedRevision else { throw GmailDraftReadError.changed }
    }

    private func draftAccess(scope: String) async throws -> (GmailAccessGrant, GmailSelection) {
        guard let selection = await account.gmailSelection(), selection.includeBodies,
              await account.gmailBodyAccess() else { throw InformationError.authorizationRequired }
        let grant = try await account.accessGrant()
        guard grant.accountNamespace + selection.prefix == scope else { throw InformationError.staleCycle }
        try await validateDraftAccess(grant: grant, selection: selection)
        return (grant, selection)
    }

    private func validateDraftAccess(grant: GmailAccessGrant, selection: GmailSelection) async throws {
        try Task.checkCancellation()
        guard await account.gmailSelection() == selection, await account.gmailBodyAccess() else {
            throw InformationError.staleCycle
        }
        try await account.validate(grant)
    }

    private func draftThreadRevision(threadID: String, messageID: String, grant: GmailAccessGrant,
                                     selection: GmailSelection, deadline: ContinuousClock.Instant) async throws -> String {
        struct ThreadSnapshot: Decodable {
            struct Message: Decodable { let id: String; let labelIds: [String]? }
            let id: String
            let messages: [Message]
        }
        guard Self.validMessageID(threadID),
              let url = URL(string: "https://gmail.googleapis.com/gmail/v1/users/me/threads/\(threadID)?format=minimal&fields=id,messages(id,labelIds)") else {
            throw InformationError.malformed
        }
        let data: Data
        do { data = try await request(url: url, grant: grant, deadline: deadline, draftSelection: selection) }
        catch GmailAPIError.notFound { throw GmailDraftReadError.changed }
        let thread = try JSONDecoder().decode(ThreadSnapshot.self, from: data)
        guard thread.id == threadID, thread.messages.count <= 100,
              thread.messages.allSatisfy({ Self.validMessageID($0.id) }),
              Set(thread.messages.map(\.id)).count == thread.messages.count else { throw InformationError.malformed }
        guard let anchor = thread.messages.first(where: { $0.id == messageID }),
              Self.isSelected(anchor.labelIds, by: selection) else { throw GmailDraftReadError.changed }
        try await validateDraftAccess(grant: grant, selection: selection)
        let membership = thread.messages.filter { $0.labelIds?.contains("DRAFT") != true }.map(\.id).sorted()
        return SHA256.hash(data: Data(membership.joined(separator: ",").utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private static func subject(of message: GmailMessageMetadataResponse) -> String? {
        message.payload?.headers?.first { $0.name.caseInsensitiveCompare("subject") == .orderedSame }?.value
            .filter { character in
                !character.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
            }.trimmingCharacters(in: .whitespaces)
    }

    private static func sameSubject(_ lhs: String, _ rhs: String) -> Bool {
        func normalized(_ value: String) -> String {
            value.replacingOccurrences(of: #"(?i)^\s*((re|fw|fwd):\s*)+"#, with: "", options: .regularExpression)
                .split(whereSeparator: \.isWhitespace).joined(separator: " ")
        }
        return normalized(lhs).localizedCaseInsensitiveCompare(normalized(rhs)) == .orderedSame
    }

    private static func isSelected(_ labels: [String]?, by selection: GmailSelection) -> Bool {
        let labels = Set(labels ?? [])
        return Set(selection.mode.labelIDs).isSubset(of: labels) && labels.isDisjoint(with: ["SPAM", "TRASH", "DRAFT", "SENT"])
    }

    private func listInboxMessages(grant: GmailAccessGrant, selection: GmailSelection, window: DateInterval?,
                                   deadline: ContinuousClock.Instant) async throws -> ([GmailMessageReference], Bool) {
        var references: [GmailMessageReference] = []
        var tokens = Set<String>()
        var ids = Set<String>()
        var token: String?
        // Follow short pages without increasing the message or wall-clock budget.
        for _ in 0..<3 {
            let remaining = GmailLimits.messagesPerRefresh - references.count
            var components = URLComponents(string: "https://gmail.googleapis.com/gmail/v1/users/me/messages")
            var query = [
                URLQueryItem(name: "maxResults", value: String(remaining)),
                URLQueryItem(name: "fields", value: "messages(id),nextPageToken")
            ] + selection.mode.labelIDs.map { URLQueryItem(name: "labelIds", value: $0) }
            if let window {
                // Pad the exclusive second boundaries. The local filter checks
                // the exact millisecond timestamps, including the cutoff.
                let after = Int(window.start.timeIntervalSince1970.rounded(.down)) - 1
                let before = Int(window.end.timeIntervalSince1970.rounded(.down)) + 1
                query.append(URLQueryItem(name: "q", value: "after:\(after) before:\(before)"))
            }
            if let token { query.append(URLQueryItem(name: "pageToken", value: token)) }
            components?.queryItems = query
            guard let url = components?.url else { throw InformationError.malformed }
            let data = try await request(url: url, grant: grant, deadline: deadline)
            let page = try JSONDecoder().decode(GmailMessageListResponse.self, from: data)
            let rows = page.messages ?? []
            guard rows.count <= remaining, rows.allSatisfy({ Self.validMessageID($0.id) }),
                  Set(rows.map(\.id)).count == rows.count else { throw InformationError.malformed }
            references += rows.filter { ids.insert($0.id).inserted }
            guard let next = page.nextPageToken else { return (references, false) }
            guard references.count < GmailLimits.messagesPerRefresh, !next.isEmpty,
                  next.utf8.count <= 2048, tokens.insert(next).inserted else { break }
            token = next
        }
        return (references, true)
    }

    private func message(id: String, full: Bool, grant: GmailAccessGrant, deadline: ContinuousClock.Instant,
                         draftSelection: GmailSelection? = nil) async throws -> GmailMessageMetadataResponse? {
        guard var components = URLComponents(string: "https://gmail.googleapis.com/gmail/v1/users/me/messages/\(id)") else {
            throw InformationError.malformed
        }
        components.queryItems = [
            URLQueryItem(name: "format", value: full ? "full" : "metadata"),
            URLQueryItem(name: "fields", value: full ? "id,threadId,internalDate,labelIds,payload" : "id,threadId,internalDate,labelIds,payload(headers(name,value))")
        ] + (full ? [] : [URLQueryItem(name: "metadataHeaders", value: "From"),
                           URLQueryItem(name: "metadataHeaders", value: "Subject"),
                           URLQueryItem(name: "metadataHeaders", value: "List-Id"),
                           URLQueryItem(name: "metadataHeaders", value: "List-Unsubscribe")])
        guard let url = components.url else { throw InformationError.malformed }
        do {
            let data = try await request(url: url, grant: grant, deadline: deadline, draftSelection: draftSelection)
            let message = try JSONDecoder().decode(GmailMessageMetadataResponse.self, from: data)
            guard message.id == id else { throw InformationError.malformed }
            return message
        } catch GmailAPIError.notFound {
            return nil
        }
    }

    private func request(url: URL, grant: GmailAccessGrant, deadline: ContinuousClock.Instant,
                         draftSelection: GmailSelection? = nil) async throws -> Data {
        try Task.checkCancellation()
        if let draftSelection { try await validateDraftAccess(grant: grant, selection: draftSelection) }
        else { try await account.validate(grant) }
        let remaining = ContinuousClock.now.duration(to: deadline).components
        let seconds = Double(remaining.seconds) + Double(remaining.attoseconds) / 1e18
        guard seconds > 0 else { throw InformationError.unavailable }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = min(20, seconds)
        request.setValue("Bearer \(grant.token)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await transport(request)
        try Task.checkCancellation()
        if let draftSelection { try await validateDraftAccess(grant: grant, selection: draftSelection) }
        else { try await account.validate(grant) }
        guard let response = response as? HTTPURLResponse else { throw InformationError.unavailable }
        guard response.url == url else { throw InformationError.malformed }
        guard data.count <= GmailLimits.responseBytes else { throw GmailAPIError.tooLarge }
        switch response.statusCode {
        case 200...299: return data
        case 401:
            await account.invalidate(grant, state: .authorizationExpired)
            throw InformationError.authorizationExpired
        case 403:
            await account.invalidate(grant, state: .permissionDenied)
            throw InformationError.permissionDenied
        case 404: throw GmailAPIError.notFound
        default: throw InformationError.unavailable
        }
    }

    private static func validMessageID(_ value: String) -> Bool {
        !value.isEmpty && value.utf8.count <= 128 && value.utf8.allSatisfy {
            (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45 || $0 == 95
        }
    }
}

/// Native, fixed-origin metadata reads. No cookies, cache, redirects or cloud inference.
/// Stream limits apply before decoding, rather than after an unbounded allocation.
enum GmailHTTPTransport {
    static func send(_ request: URLRequest) async throws -> (Data, URLResponse) {
        guard permits(request) else { throw InformationError.malformed }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForRequest = request.timeoutInterval
        configuration.timeoutIntervalForResource = request.timeoutInterval
        configuration.waitsForConnectivity = false
        let session = URLSession(configuration: configuration, delegate: GmailRedirectBlocker(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let (bytes, response) = try await session.bytes(for: request)
        defer { bytes.task.cancel() }
        guard response.url == request.url, let http = response as? HTTPURLResponse,
              !(300...399).contains(http.statusCode),
              response.expectedContentLength <= Int64(GmailLimits.responseBytes) else { throw GmailAPIError.tooLarge }
        // Error bodies are unnecessary and may contain private upstream details.
        guard (200...299).contains(http.statusCode) else { return (Data(), response) }
        var data = Data()
        for try await byte in bytes {
            try Task.checkCancellation()
            guard data.count < GmailLimits.responseBytes else { throw GmailAPIError.tooLarge }
            data.append(byte)
        }
        return (data, response)
    }

    static func permits(_ request: URLRequest) -> Bool {
        guard request.httpMethod == "GET", request.httpBody == nil,
              let url = request.url, let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.scheme == "https", parts.host == "gmail.googleapis.com", parts.port == nil,
              parts.user == nil, parts.password == nil, parts.fragment == nil,
              let authorization = request.value(forHTTPHeaderField: "Authorization"),
              authorization.hasPrefix("Bearer "), authorization.count > 7 else { return false }
        let root = "/gmail/v1/users/me/messages"
        if parts.path == root { return true }
        let threads = "/gmail/v1/users/me/threads/"
        let prefix: String
        if parts.path.hasPrefix(threads) {
            guard parts.queryItems == [.init(name: "format", value: "minimal"), .init(name: "fields", value: "id,messages(id,labelIds)")] else {
                return false
            }
            prefix = threads
        } else {
            prefix = root + "/"
            guard parts.path.hasPrefix(prefix) else { return false }
        }
        let id = parts.path.dropFirst(prefix.count)
        return !id.isEmpty && id.utf8.count <= 128 && id.utf8.allSatisfy {
            (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45 || $0 == 95
        }
    }
}

private final class GmailRedirectBlocker: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

private enum GmailAPIError: Error {
    case notFound, tooLarge
}
