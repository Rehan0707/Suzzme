import Foundation
import SQLite3
import AppKit

enum SharedAppError: Error { case image, noText, tooMuchText }
enum SharedAppSnapshot { static let maximumCharacters = 4_500 }

// A controllable model keeps the SQLite and PDF integration tests independent of model availability.
actor SuzzmeUnderstandingPipeline {
    func capability() -> Capability { .init(usesFoundationModels: true) }
    private(set) var summaryInputs: [String] = []
    private var result = SuzzmeGroundedSummary(text: "Fixture summary", usedOnDeviceModel: true)

    func setResult(_ text: String, usedOnDeviceModel: Bool = true) {
        result = .init(text: text, usedOnDeviceModel: usedOnDeviceModel)
    }

    func summarizeGroundedFacts(_ value: String) throws -> SuzzmeGroundedSummary {
        summaryInputs.append(value)
        return result
    }
    struct Capability { let usesFoundationModels: Bool }
}

struct SuzzmeGroundedSummary { let text: String; let usedOnDeviceModel: Bool }

@main struct WhatsAppLocalChecks {
    static func main() async throws {
        precondition(ConversationCue.detect("Could you review Project Atlas tomorrow?", outgoing: false) == .request)
        precondition(ConversationCue.detect("I’ll send the notes.", outgoing: true) == .promise)
        precondition(ConversationCue.detect("I will not send it", outgoing: true) == nil)
        precondition(ConversationCue.detect("Let’s meet Friday", outgoing: false) == .meeting)
        precondition(WhatsAppMessageParser.extractInsights(chatName: "Design", text: "You: I will send it", outgoing: false).isEmpty)
        let proposed = WhatsAppMessageParser.extractInsights(chatName: "Design", text: "Maya: Let’s meet tomorrow at 3:15 PM.")
        precondition(proposed.first?.date.map { Calendar.current.isDateInTomorrow($0) && Calendar.current.component(.hour, from: $0) == 15 } == true)
        let ambiguous = WhatsAppMessageParser.extractInsights(chatName: "Design", text: "Maya: Let's meet at :")
        guard case .meeting(nil, _) = ambiguous.first?.kind else { fatalError("Must not invent meeting time") }
        let mail = PreparedDayEntry(source: "Mail", title: "Review Project Atlas", date: nil)
        let meeting = PreparedDayEntry(source: "Calendar", title: "Project Atlas kickoff", date: .now)
        precondition(PreparedDayEntry.groups([mail, meeting]).first?.items.count == 2)
        precondition(PreparedDayEntry.groups([mail, mail]).isEmpty)
        precondition(PreparedDayEntry.groups([mail, .init(source: "Calendar", title: "Project AtlasPro", date: nil)]).isEmpty)
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("suzzme-whatsapp-fixture-\(UUID())")
        let directory = base.appendingPathComponent("group.net.whatsapp.WhatsApp.shared", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let path = directory.appendingPathComponent("ChatStorage.sqlite")
        var database: OpaquePointer?
        guard sqlite3_open(path.path, &database) == SQLITE_OK else { fatalError("Fixture database") }
        defer { if let database { sqlite3_close(database) } }
        let now = Calendar.current.date(bySettingHour: 12, minute: 0, second: 0, of: Date())!
        let recent = now.addingTimeInterval(-3600).timeIntervalSinceReferenceDate
        let old = now.addingTimeInterval(-3 * 86_400).timeIntervalSinceReferenceDate
        let statements = [
            "CREATE TABLE ZWACHATSESSION (Z_PK INTEGER PRIMARY KEY, ZCONTACTJID TEXT, ZPARTNERNAME TEXT, ZSESSIONTYPE INTEGER)",
            "CREATE TABLE ZWAMESSAGE (Z_PK INTEGER PRIMARY KEY, ZCHATSESSION INTEGER, ZMESSAGEDATE REAL, ZISFROMME INTEGER, ZTEXT TEXT, ZPUSHNAME TEXT, ZGROUPMEMBER INTEGER)",
            "CREATE TABLE ZWAGROUPMEMBER (Z_PK INTEGER PRIMARY KEY, ZCONTACTNAME TEXT, ZFIRSTNAME TEXT)",
            "INSERT INTO ZWACHATSESSION VALUES (1, 'alex@s.whatsapp.net', 'Alex', 0)",
            "INSERT INTO ZWACHATSESSION VALUES (2, 'team@g.us', 'Team', 1)",
            "INSERT INTO ZWACHATSESSION VALUES (3, 'news@g.us', 'News', 1)",
            "INSERT INTO ZWACHATSESSION VALUES (4, 'community@g.us', 'News', 4)",
            "INSERT INTO ZWAGROUPMEMBER VALUES (1, 'Sam', '')",
            "INSERT INTO ZWAMESSAGE VALUES (10, 1, \(recent - 60), 0, 'Meeting at three', NULL, NULL)",
            "INSERT INTO ZWAMESSAGE VALUES (11, 1, \(recent), 1, 'I will attend', NULL, NULL)",
            "INSERT INTO ZWAMESSAGE VALUES (12, 2, \(recent), 0, 'Team update', NULL, 1)",
            "INSERT INTO ZWAMESSAGE VALUES (13, 3, \(recent), 0, 'Announcement', NULL, NULL)",
            "INSERT INTO ZWAMESSAGE VALUES (14, 1, \(old), 0, 'Old message', NULL, NULL)"
            ,"INSERT INTO ZWAMESSAGE VALUES (15, 1, \(Calendar.current.startOfDay(for: now).addingTimeInterval(-60).timeIntervalSinceReferenceDate), 0, 'Yesterday message', NULL, NULL)"
            ,"INSERT INTO ZWAMESSAGE VALUES (16, 1, \(now.addingTimeInterval(60).timeIntervalSinceReferenceDate), 0, 'After cutoff message', NULL, NULL)"
        ]
        for sql in statements { guard sqlite3_exec(database, sql, nil, nil, nil) == SQLITE_OK else { fatalError("Fixture SQL") } }
        precondition(sqlite3_exec(database, "PRAGMA journal_mode=WAL; BEGIN IMMEDIATE;", nil, nil, nil) == SQLITE_OK)
        precondition(sqlite3_exec(database, "INSERT INTO ZWAMESSAGE VALUES (99, 1, \(recent + 1), 0, 'Pending transaction', NULL, NULL)", nil, nil, nil) == SQLITE_OK)
        let readerBeforeCommit = try WhatsAppReadDatabase(url: path)
        let before = try readerBeforeCommit.windows(selected: ["alex@s.whatsapp.net"], now: now)
        precondition(before.first?.lastRowID == 11, "A read transaction excludes uncommitted messages")
        precondition(sqlite3_exec(database, "COMMIT", nil, nil, nil) == SQLITE_OK)
        let stillBefore = try readerBeforeCommit.windows(selected: ["alex@s.whatsapp.net"], now: now)
        precondition(stillBefore.first?.lastRowID == 11, "The same read transaction retains its original view")
        let after = try WhatsAppReadDatabase(url: path).windows(selected: ["alex@s.whatsapp.net"], now: now)
        precondition(after.first?.lastRowID == 99, "Refresh sees committed WAL messages while WhatsApp is open")

        let suite = "suzzme.whatsapp.fixture.\(UUID())"
        let preferences = UserDefaults(suiteName: suite)!
        defer { preferences.removePersistentDomain(forName: suite) }
        let connection = WhatsAppLocalAccess(suiteName: suite)
        let choices = try await connection.connect(folder: directory)
        precondition(choices.count == 2)
        let initial = await connection.selectedChatIDs()
        precondition(initial.isEmpty)
        try await connection.select(["alex@s.whatsapp.net"])
        let plain = try directory.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
        preferences.set(plain, forKey: "whatsapp.local.folder.bookmark.v1")
        let reopened = WhatsAppLocalAccess(suiteName: suite)
        let adapter = WhatsAppLocalSource(access: reopened, understanding: SuzzmeUnderstandingPipeline())
        let authorization = await adapter.authorization()
        precondition(authorization == .healthy)
        let batch = try await adapter.fetchForBriefing(now: now.addingTimeInterval(3600), checkpoint: nil,
                                                      cutoff: now, calendar: .current)
        let reference = "chat12:\(WhatsAppLocalAccess.hash("alex@s.whatsapp.net")):99"
        precondition(batch.observations.map(\.externalID) == [reference])
        _ = try await reopened.connect(folder: directory)
        try await reopened.select(["team@g.us"])
        precondition(sqlite3_exec(database, "UPDATE ZWAMESSAGE SET ZMESSAGEDATE = 1 WHERE Z_PK = 12", nil, nil, nil) == SQLITE_OK)
        let limited = try await reopened.connect(folder: directory)
        precondition(limited.count == 1)
        let retained = await reopened.selectedChatIDs()
        precondition(retained == ["team@g.us"], "Reconnecting must not drop an older selection")
        precondition(sqlite3_exec(database, "UPDATE ZWAMESSAGE SET ZMESSAGEDATE = \(recent) WHERE Z_PK = 12", nil, nil, nil) == SQLITE_OK)
        let permitted = await reopened.permits(reference)
        precondition(!permitted)
        await reopened.disconnect()
        let disconnected = await adapter.authorization()
        precondition(disconnected == .permissionRequired)

        let understanding = SuzzmeUnderstandingPipeline()
        let source = WhatsAppLocalSource(access: WhatsAppLocalAccess(), understanding: understanding)
        let chat = WhatsAppLocalAccess.hash("alex@s.whatsapp.net")
        let first = try await source.localUpdates(for: after, committedRows: [chat: 11], calendar: .current, includeEarlierWindows: false)
        let firstInputs = await understanding.summaryInputs
        precondition(first.observations.first?.externalID == "chat12:\(chat):99" && firstInputs.count == 1)
        precondition(firstInputs[0].contains("Alex: Pending transaction") && !firstInputs[0].contains("I will attend"))
        let retry = try await source.localUpdates(for: after, committedRows: [chat: 99], calendar: .current,
                                                  includeEarlierWindows: false, verifiedOnly: true)
        precondition(retry.observations.isEmpty && retry.validatedIDs.contains(reference))
        let repeated = try await source.localUpdates(for: after, committedRows: [chat: 99], calendar: .current, includeEarlierWindows: false)
        let inputsAfterRepeat = await understanding.summaryInputs
        precondition(repeated.observations.isEmpty && repeated.validatedIDs.contains("chat12:\(chat):99") && inputsAfterRepeat.count == 1,
                     "Unchanged chats revalidate their existing summary without another model call")
        precondition(sqlite3_exec(database, "DELETE FROM ZWAMESSAGE WHERE Z_PK=99", nil, nil, nil) == SQLITE_OK)

        let reader = try WhatsAppReadDatabase(url: path)
        let chats = try reader.chats()
        precondition(Set(chats.map(\.id)) == ["alex@s.whatsapp.net", "team@g.us"], "Only real recent chats appear")
        let windows = try reader.windows(selected: ["alex@s.whatsapp.net"], now: now)
        precondition(windows.count == 1 && windows[0].lastRowID == 11, "Only the chosen chat is read")
        precondition(windows[0].text.contains("Alex: Meeting at three") && windows[0].text.contains("You: I will attend"), "Speaker attribution survives")
        precondition(!windows[0].text.contains("Old message") && !windows[0].text.contains("Team update"), "Old and unselected messages stay out")
        precondition(!windows[0].text.contains("Yesterday message") && !windows[0].text.contains("After cutoff message"), "Only messages from today through the cutoff are summarized")
        let group = try reader.windows(selected: ["team@g.us"], now: now)
        precondition(group.count == 1 && group[0].text.contains("Sam: Team update"), "Group sender attribution survives")
        let longMessage = String(repeating: "例", count: 500)
        for offset in 1...410 {
            let insert = "INSERT INTO ZWAMESSAGE VALUES (\(200 + offset), 1, \(recent + Double(offset)), 0, '\(longMessage)', NULL, NULL)"
            precondition(sqlite3_exec(database, insert, nil, nil, nil) == SQLITE_OK)
        }
        let newChat = """
        INSERT INTO ZWACHATSESSION VALUES (5, 'new@s.whatsapp.net', 'New chat', 0);
        INSERT INTO ZWAMESSAGE VALUES (611, 5, \(recent + 411), 0, 'A new chat synced', NULL, NULL);
        INSERT INTO ZWAMESSAGE VALUES (612, 1, \(recent + 412), 0, 'Newest plan is at four', NULL, NULL);
        """
        precondition(sqlite3_exec(database, newChat, nil, nil, nil) == SQLITE_OK)
        let refreshed = try WhatsAppReadDatabase(url: path)
        let refreshedChats = try refreshed.chats()
        precondition(refreshedChats.contains { $0.id == "new@s.whatsapp.net" }, "A newly synced chat appears on refresh")
        let refreshedWindows = try refreshed.windows(selected: ["alex@s.whatsapp.net", "team@g.us"], now: now)
        precondition(refreshedWindows.count == 2, "A busy chat cannot crowd out another selected chat")
        let newest = refreshedWindows.first { $0.chatID == "alex@s.whatsapp.net" }
        precondition(newest?.text.contains("Newest plan is at four") == true && (newest?.text.utf8.count ?? Int.max) <= 4_000,
                     "Long chats retain the newest message within the local character limit")
        precondition(!refreshedWindows.contains { $0.chatID == "new@s.whatsapp.net" }, "New chats stay outside the summary until selected")
        let mediaSQL = """
        CREATE TABLE ZWAMEDIAITEM (Z_PK INTEGER PRIMARY KEY, ZMEDIALOCALPATH TEXT);
        ALTER TABLE ZWAMESSAGE ADD COLUMN ZMEDIAITEM INTEGER;
        INSERT INTO ZWAMEDIAITEM VALUES (7, 'Media/timetable.pdf');
        UPDATE ZWAMESSAGE SET ZMEDIAITEM = 7 WHERE Z_PK = 12;
        """
        precondition(sqlite3_exec(database, mediaSQL, nil, nil, nil) == SQLITE_OK)
        let media = try WhatsAppReadDatabase(url: path).windows(selected: ["team@g.us"], now: now)
        precondition(media.first?.messages.first?.mediaPath == "Media/timetable.pdf")
        precondition(WhatsAppLocalAccess.attachmentURL(path: "../outside.pdf", root: directory) == nil)
        precondition(WhatsAppLocalAccess.attachmentURL(path: "/tmp/outside.pdf", root: directory) == nil)
        let pdf = directory.appendingPathComponent("timetable.pdf")
        let view = NSTextView(frame: NSRect(x: 0, y: 0, width: 400, height: 120))
        view.string = "Final Skill Assessment · 15 Nov 2026 · 9:30 AM"
        try view.dataWithPDF(inside: view.bounds).write(to: pdf)
        let extracted = try await WhatsAppLocalAccess.readAttachment(pdf)
        precondition(extracted?.contains("9:30 AM") == true, "PDF extraction preserves the listed time")
        let timetable = WhatsAppLocalSource.timetableLines("""
        Final Skill Assessment | 15th Nov 2026
        AI For Finance | MCQ | 9:30 AM | 10:00 AM
        Backend Development | Coding | 11:30 AM
        """)
        precondition(timetable.first == "AI For Finance (MCQ) · 15th Nov 2026 · 9:30 AM–10:00 AM")
        precondition(timetable.last?.hasPrefix("Needs review") == true)
        for notice in [
            "📢 Announcement: The library will open at noon.",
            "Attention everyone! The shuttle pickup has moved.",
            "Important update: Bring your ID to check-in.",
            "Important notice for members: registration is required by Friday.",
            "Please note: The venue has changed.",
            "*Dear Students,* Please download and install the latest version of Safe Exam Browser.",
            "Final Skill Assessment tomorrow. Report 15 minutes early."
        ] {
            precondition(WhatsAppLocalSource.isAnnouncement(notice), "Expected notice: \(notice)")
        }
        for (notice, category) in [
            ("The neighborhood meeting has been called off.", "Cancellation"),
            ("Pickup moved to the east gate.", "Schedule change"),
            ("Submit your availability before Friday.", "Deadline"),
            ("Please confirm your attendance.", "Request")
        ] {
            precondition(WhatsAppLocalSource.isAnnouncement(notice))
            precondition(WhatsAppLocalSource.announcementCategory(notice) == category)
        }
        precondition(WhatsAppLocalSource.announcementAttachmentLines("Submit your application before Friday.")
            == ["Needs review · Submit your application before Friday."])
        for chat in [
            "That was an important conversation.",
            "I didn't pay attention in class.",
            "Did anyone see the announcement?",
            "Important",
            "Dear students, please enjoy your weekend.",
            "This song is urgent lol"
        ] {
            precondition(!WhatsAppLocalSource.isAnnouncement(chat), "Casual chat flagged: \(chat)")
        }
        try await checkLongAnnouncements(database: database, path: path, recent: recent, now: now)
        let manyChats = """
        WITH RECURSIVE ids(n) AS (VALUES(10000) UNION ALL SELECT n + 1 FROM ids WHERE n < 10100)
        INSERT INTO ZWACHATSESSION SELECT n, n || '@s.whatsapp.net', 'Fixture ' || n, 0 FROM ids;
        INSERT INTO ZWAMESSAGE (Z_PK, ZCHATSESSION, ZMESSAGEDATE, ZISFROMME, ZTEXT)
        SELECT Z_PK, Z_PK, \(recent + 3600), 0, 'Synced' FROM ZWACHATSESSION WHERE Z_PK >= 10000;
        """
        precondition(sqlite3_exec(database, manyChats, nil, nil, nil) == SQLITE_OK)
        let allChats = try WhatsAppReadDatabase(url: path).chats()
        precondition(allChats.count > 100 && allChats.contains { $0.id == "team@g.us" },
                     "Busy accounts can still pick older conversations")
        print("WhatsApp local reader and long-announcement checks passed")
    }

    private static func checkLongAnnouncements(database: OpaquePointer?, path: URL, recent: TimeInterval, now: Date) async throws {
        let filler = String(repeating: "The program guide includes background for all participants.\n", count: 54)
        let change = "Correction: The registration deadline is now 18 Dec 2026 at 5 PM."
        let superseded = "Registration deadline: 15 Dec 2026."
        let caption = "Announcement: Registration is open.\n" + superseded + "\n" + filler + change
        precondition(caption.count > 3_000)
        let insert = "INSERT INTO ZWAMESSAGE (Z_PK, ZCHATSESSION, ZMESSAGEDATE, ZISFROMME, ZTEXT) VALUES (900, 2, \(recent + 900), 0, '\(caption)')"
        precondition(sqlite3_exec(database, insert, nil, nil, nil) == SQLITE_OK)
        let windows = try WhatsAppReadDatabase(url: path).windows(selected: ["team@g.us"], now: now)
        precondition(windows.first?.messages.last?.announcementCaption?.hasSuffix(change) == true)
        precondition(windows.first?.text.contains(change) == false)
        let understanding = SuzzmeUnderstandingPipeline()
        let source = WhatsAppLocalSource(access: .init(), understanding: understanding)
        let started = ContinuousClock.now
        let verified = try await source.localUpdates(for: windows, committedRows: [:], calendar: .current,
            includeEarlierWindows: false, verifiedOnly: true)
        let fastInputs = await understanding.summaryInputs
        precondition(started.duration(to: .now) < .seconds(1))
        precondition(fastInputs.isEmpty && verified.observations.first?.title.contains(change) == true)
        let unchanged = try await source.localUpdates(for: windows,
            committedRows: [WhatsAppLocalAccess.hash("team@g.us"): 900], calendar: .current,
            includeEarlierWindows: false, verifiedOnly: true)
        precondition(unchanged.observations.isEmpty, "The verified pass keeps existing refinements for unchanged rows.")
        for (reply, usedModel) in [
            ("Registration is open.", true),
            ("Registration is open", true),
            ("", false)
        ] {
            await understanding.setResult(reply, usedOnDeviceModel: usedModel)
            let updates = try await source.localUpdates(for: windows, committedRows: [:], calendar: .current, includeEarlierWindows: true)
            let title = updates.observations.first?.title ?? ""
            precondition(updates.observations.first?.entities.contains("announcement") == true)
            precondition(title.contains(change) && !title.contains(superseded))
            precondition(title.count <= InformationLimits.announcementCharacters)
        }
        let inputs = await understanding.summaryInputs
        precondition(inputs.count == 3 && inputs.allSatisfy {
            $0.hasPrefix("Message: " + change) && $0.count <= 3_000 && !$0.contains(superseded)
        })

        let requirement = "Volunteers must bring a photo ID."
        let lateDeadline = "Travel reimbursement deadline: 28 Dec 2026."
        let attachment = requirement + "\n" + filler + requirement + "\n" + lateDeadline
        let pdf = path.deletingLastPathComponent().appendingPathComponent("volunteer-guide.pdf")
        try await MainActor.run {
            let view = NSTextView(frame: NSRect(x: 0, y: 0, width: 650, height: 1_300))
            view.string = attachment
            try view.dataWithPDF(inside: view.bounds).write(to: pdf)
        }
        let extracted = try await WhatsAppLocalAccess.readAttachment(pdf) ?? ""
        precondition(extracted.count > 3_000 && extracted.contains(lateDeadline))
        let selected = try WhatsAppAnnouncementEvidence.select(caption: "Announcement: Volunteer instructions.", attachment: extracted)
        precondition(selected.prompt.hasPrefix("Attachment: " + lateDeadline))
        precondition(selected.fallback.components(separatedBy: requirement).count == 2)
        precondition(selected.accepts(lateDeadline + " " + requirement))
        precondition(!selected.accepts(requirement))
        precondition(!selected.accepts(lateDeadline + " The meeting is at 8 PM."))

        let conflict = try WhatsAppAnnouncementEvidence.select(caption: superseded + "\n" + filler,
            attachment: "Registration deadline: 19 Dec 2026.\n" + lateDeadline)
        precondition(conflict.needsReview && conflict.fallback.hasPrefix("Needs review"))
        precondition(conflict.fallback.contains("15 Dec 2026") && conflict.fallback.contains("19 Dec 2026"))
        let separateDeadlines = try WhatsAppAnnouncementEvidence.select(caption: superseded, attachment: lateDeadline)
        precondition(!separateDeadlines.needsReview)
        let headings = try WhatsAppAnnouncementEvidence.select(caption: "",
            attachment: "Travel reimbursement\nDeadline: Tuesday.\nWorkshop registration\nDeadline: Friday.")
        precondition(!headings.needsReview && headings.fallback.contains("Workshop registration Deadline: Friday."))
        let changeOnNextLine = try WhatsAppAnnouncementEvidence.select(caption: superseded,
            attachment: "Correction:\nRegistration deadline: 19 Dec 2026.")
        precondition(!changeOnNextLine.needsReview && changeOnNextLine.fallback.hasPrefix("Correction: Registration"))
        precondition(!changeOnNextLine.fallback.contains("15 Dec 2026"))

        let crowd = (0..<60).map { "Please submit form \($0) by Friday." }.joined(separator: "\n")
        let bounded = try WhatsAppAnnouncementEvidence.select(caption: caption, attachment: crowd)
        precondition(bounded.omittedDetails && bounded.prompt.count <= 3_000 && bounded.fallback.count <= 1_450)
        precondition(bounded.fallback.hasPrefix(change))

        let short = "Please confirm your attendance."
        let restricted = "Announcement: " + filler + "Private key attached."
        let recentMessage = WhatsAppWindow.Message(rowID: 901, date: now, line: "Sam: " + short)
        let restrictedMessage = WhatsAppWindow.Message(rowID: 902, date: now, line: "Sam: Announcement:", announcementCaption: restricted)
        let shortWindow = WhatsAppWindow(chatID: "team@g.us", name: "Team", lastRowID: 902, lastMessage: now,
            messages: [recentMessage, restrictedMessage])
        _ = try await source.localUpdates(for: [shortWindow], committedRows: [:], calendar: .current, includeEarlierWindows: true)
        let shortInputs = await understanding.summaryInputs
        precondition(Array(shortInputs.dropFirst(inputs.count)) == [short])
        do {
            _ = try await source.localUpdates(for: [shortWindow], committedRows: [:], calendar: .current,
                includeEarlierWindows: true, owner: UUID())
            preconditionFailure("A stale source selection must stop processing")
        } catch InformationError.staleCycle {}
        let staleInputs = await understanding.summaryInputs
        precondition(staleInputs == shortInputs)
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try WhatsAppAnnouncementEvidence.select(caption: caption, attachment: attachment)
        }
        task.cancel()
        do {
            _ = try await task.value
            preconditionFailure("Cancelled preparation must stop")
        } catch is CancellationError {}
    }

}
