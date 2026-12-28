import Foundation
import AppKit
import SwiftData
import SQLite3

@main
struct AppleNativeSourcesChecks {
    @MainActor
    static func checkMessages(in folder: URL, expect: (Bool, String) -> Void) async throws {
        let now = Date()
        let db = folder.appendingPathComponent("chat.db")
        var writer: OpaquePointer?
        guard sqlite3_open(db.path, &writer) == SQLITE_OK else { throw InformationError.unavailable }
        defer { sqlite3_close(writer) }
        func ns(_ seconds: Double) -> Int64 { Int64(now.addingTimeInterval(seconds).timeIntervalSinceReferenceDate * 1e9) }
        let encoded = Data([0x84, 0x01, 0x2b])
        let text = "Could you review the sketch by Friday?"
        let body = (Data("NSString".utf8) + Data([1, 2, 3]) + encoded + Data([UInt8(text.utf8.count)]) + Data(text.utf8))
            .map { String(format: "%02x", $0) }.joined()
        // Keep the writer open to exercise uncheckpointed WAL data. Some macOS
        // versions omit the optional chat filtering columns.
        let sql = """
            PRAGMA journal_mode=WAL;
            CREATE TABLE chat (guid TEXT, display_name TEXT, chat_identifier TEXT, style INTEGER);
            CREATE TABLE message (date INTEGER, is_from_me INTEGER, text TEXT, attributedBody BLOB,
                handle_id INTEGER, associated_message_type INTEGER, item_type INTEGER);
            CREATE TABLE chat_message_join (chat_id INTEGER, message_id INTEGER);
            CREATE TABLE handle (id TEXT);
            INSERT INTO chat VALUES ('iMessage;+;team', 'Design', 'team', 43), ('other', '', 'Private', 45);
            INSERT INTO message VALUES
                (\(ns(-120)), 0, '', X'\(body)', 0, 0, 0),
                (\(ns(-60)), 0, 'Unselected update', NULL, 0, 0, 0),
                (\(ns(-43260)), 0, 'Yesterday update', NULL, 0, 0, 0),
                (\(ns(-50)), 0, 'Reaction', NULL, 0, 2000, 0),
                (\(ns(60)), 0, 'Future update', NULL, 0, 0, 0);
            INSERT INTO chat_message_join VALUES (1,1), (2,2), (1,3), (1,4), (1,5);
            """
        guard sqlite3_exec(writer, sql, nil, nil, nil) == SQLITE_OK else { throw InformationError.malformed }
        let bookmark = try folder.bookmarkData(options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess],
                                               includingResourceValuesForKeys: nil, relativeTo: nil)
        let chats = try AppleMessagesSource.chatChoices(bookmark: bookmark)
        expect(chats.count == 2 && chats.contains { $0.isGroup && $0.name == "Design" }, "Picker lists direct and group chats from live WAL")
        let connection = AppleMessagesSource.Connection(bookmark: bookmark, chats: ["iMessage;+;team"])
        let source = AppleMessagesSource { connection }
        let batch = try await source.fetch(now: now, checkpoint: nil)
        expect(batch.observations.count == 1 && batch.observations.first?.title.contains(text) == true,
               "Selected Messages include decoded text and exclude reactions, unselected, old and future rows")
        let earlier = try await source.fetchForBriefing(now: now, checkpoint: nil, cutoff: now.addingTimeInterval(-180), calendar: .current)
        expect(earlier.observations.count == 1 && earlier.observations.first?.title.contains("Yesterday update") == true,
               "Messages use the requested rolling 12-hour cutoff")
        let empty = try await AppleMessagesSource(connection: { nil }).fetch(now: now, checkpoint: nil)
        expect(empty.observations.isEmpty, "No database read without selected conversations")
        let schema = Schema([StoredInformationEvent.self, StoredInformationSource.self])
        let container = try ModelContainer(for: schema, configurations: ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none))
        let information = InformationEngine(registry: InformationSourceRegistry([source]), store: InformationStore(modelContainer: container))
        try await information.setEnabled(.messages, enabled: true)
        for _ in 0..<2 {
            try await information.refresh(source: .messages, force: true, now: now, briefingCutoff: now, verifiedOnly: true)
        }
        let events = try await information.retrieve(.init(sources: [.messages]), now: now)
        expect(events.count == 1 && events.first?.title.contains(text) == true, "Repeated verified refresh deduplicates selected Messages")
        let engine = ProactiveIntelligenceEngine(store: ProactiveIntelligenceStore(fileURL: folder.appendingPathComponent("summary.json")), information: information)
        try await engine.updatePreferences(.init(dailyBriefingEnabled: true, briefingHour: 8, briefingMinute: 0,
                                                  timeZoneIdentifier: "UTC", timeCriticalEnabled: false, preparedAssistanceEnabled: false))
        let snapshot = try await engine.prepare(from: [], now: now, summaryCutoff: now, informationSources: InformationSourceID.dailySummarySources)
        expect(snapshot.briefing?.items.contains { $0.sourceEvidence.contains("messages") && $0.summary.contains(text) } == true,
               "Selected Messages reach the Daily Summary with source evidence")
        expect(snapshot.briefing?.narration.contains("From Messages.") == true, "Daily Summary names Messages in narration")
        let earlierSQL = """
            INSERT INTO message VALUES (\(ns(-240)), 0, 'An earlier update', NULL, 0, 0, 0);
            INSERT INTO chat_message_join VALUES (1,6);
            """
        guard sqlite3_exec(writer, earlierSQL, nil, nil, nil) == SQLITE_OK else { throw InformationError.malformed }
        try await information.refresh(source: .messages, force: true, now: now, briefingCutoff: now)
        let repeated = try await engine.prepare(from: [], now: now, summaryCutoff: now, informationSources: [.messages])
        expect(repeated.briefing?.items.count == 1 && repeated.briefing?.items.first?.summary.contains(text) == true,
               "One chat cannot take both Daily Summary slots")
        let revoked = AppleMessagesSource(connection: { nil })
        let allowed = await revoked.permits(events[0], now: now)
        expect(!allowed, "Disconnect rejects previously stored Messages")
        try await information.importSelectedMessage("Shared excerpt", now: now)
        let hasImport = try await information.hasImportedMessages()
        expect(hasImport, "Manual imports stay independently identifiable")
        guard sqlite3_exec(writer, "DELETE FROM message", nil, nil, nil) == SQLITE_OK else { throw InformationError.malformed }
        try await information.refresh(source: .messages, force: true, now: now, briefingCutoff: now)
        let afterRemoval = try await information.retrieve(.init(sources: [.messages]), now: now)
        expect(afterRemoval.count == 1 && afterRemoval.first?.title == "Shared excerpt", "A successful empty read retires withdrawn Messages while retaining imports")
        try await information.removeObjects(source: .messages, prefix: "imessage:")
        let retained = try await information.retrieve(.init(sources: [.messages]), now: now)
        expect(retained.count == 1 && retained.first?.title == "Shared excerpt", "Disconnect keeps separately shared excerpts")
    }

    static func main() async {
        var passed = 0
        func expect(_ condition: Bool, _ message: String) {
            precondition(condition, message)
            passed += 1
            print("PASS \(message)")
        }

        print("=== Testing Apple Native Sources & On-Device Parity ===")

        // 1. InformationSourceID checks
        expect(InformationSourceID.allCases.contains(.notes), "InformationSourceID includes .notes")
        expect(InformationSourceID.allCases.contains(.messages), "InformationSourceID includes .messages")
        expect(InformationSourceID.notes.title == "Apple Notes", "notes source title is Apple Notes")
        expect(InformationSourceID.messages.title == "Messages", "messages source title is Messages")

        // 2. AppleNotesSource properties
        let notesSource = AppleNotesSource()
        expect(notesSource.id == .notes, "AppleNotesSource id is .notes")
        expect(notesSource.dbPath.contains("NoteStore.sqlite"), "AppleNotesSource points to NoteStore.sqlite")

        do { try checkNotes(expect: expect) }
        catch { fatalError("Apple Notes fixture failed: \(error)") }

        // 4. AppleMessagesSource properties
        let messagesSource = AppleMessagesSource()
        expect(messagesSource.id == .messages, "AppleMessagesSource id is .messages")
        expect(messagesSource.dbPath.contains("chat.db"), "AppleMessagesSource points to chat.db")

        // 5. AppleMessagesSource typedstream body decoding
        // Test 1-byte length typedstream blob
        let testString1 = "Meeting confirmed at 3pm tomorrow"
        var typedstreamBlob1 = Data("some_prefix_data_".utf8)
        typedstreamBlob1.append(Data("NSString".utf8))
        typedstreamBlob1.append(Data([0x01, 0x02, 0x03, 0x04, 0x05])) // 5-byte preamble
        typedstreamBlob1.append(UInt8(testString1.utf8.count)) // 1-byte length
        typedstreamBlob1.append(Data(testString1.utf8))
        typedstreamBlob1.append(Data("_trailer_data".utf8))

        let decodedMsg1 = AppleMessagesSource.decodeTypedstreamBody(typedstreamBlob1)
        expect(decodedMsg1 == testString1, "AppleMessagesSource decodes 1-byte length NSString typedstream")

        // Test 0x81 2-byte little endian length typedstream blob
        let longString = String(repeating: "Project update: sprint milestone achieved. ", count: 10)
        let longBytes = Array(longString.utf8)
        var typedstreamBlob2 = Data("preamble_".utf8)
        typedstreamBlob2.append(Data("NSMutableString".utf8))
        typedstreamBlob2.append(Data([0x00, 0x00, 0x00, 0x00, 0x00])) // 5-byte preamble
        typedstreamBlob2.append(0x81) // length marker for 2-byte LE
        let countUInt16 = UInt16(longBytes.count)
        typedstreamBlob2.append(UInt8(countUInt16 & 0xFF))
        typedstreamBlob2.append(UInt8((countUInt16 >> 8) & 0xFF))
        typedstreamBlob2.append(contentsOf: longBytes)

        let decodedMsg2 = AppleMessagesSource.decodeTypedstreamBody(typedstreamBlob2)
        expect(decodedMsg2 == longString, "AppleMessagesSource decodes 2-byte little-endian NSMutableString typedstream")

        // Test corrupt typedstream fails closed
        let corruptBlob = Data("random binary data with no string marker".utf8)
        expect(AppleMessagesSource.decodeTypedstreamBody(corruptBlob) == nil, "AppleMessagesSource fails closed on non-typedstream blob")

        // 6. SuzzmeSQLiteDB walSafeCopy safety check
        let tempTestDir = FileManager.default.temporaryDirectory.appendingPathComponent("test-sqlite-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: tempTestDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempTestDir) }

        do {
            try await checkMessages(in: tempTestDir, expect: expect)
        } catch {
            preconditionFailure("Messages fixture failed: \(error)")
        }

        let sampleDB = tempTestDir.appendingPathComponent("test.db")
        try? "SAMPLE_SQLITE_DATA".write(to: sampleDB, atomically: true, encoding: .utf8)
        let sampleWAL = tempTestDir.appendingPathComponent("test.db-wal")
        try? "SAMPLE_WAL_DATA".write(to: sampleWAL, atomically: true, encoding: .utf8)

        do {
            let (copiedDB, copiedDir) = try SuzzmeSQLiteDB.walSafeCopy(of: sampleDB.path)
            defer { try? FileManager.default.removeItem(at: copiedDir) }

            expect(FileManager.default.fileExists(atPath: copiedDB.path), "walSafeCopy copies the main database file")
            expect(FileManager.default.fileExists(atPath: copiedDB.path + "-wal"), "walSafeCopy copies the -wal sidecar file")

            let attrs = try FileManager.default.attributesOfItem(atPath: copiedDir.path)
            let perms = (attrs[.posixPermissions] as? NSNumber)?.intValue ?? 0
            expect(perms == 0o700, "walSafeCopy creates private temporary directory with 0o700 permissions")
        } catch {
            preconditionFailure("walSafeCopy failed: \(error)")
        }

        // 7. DayPlannerEngine with notes & messages entries
        let now = Date()
        let notesContext = DailyContextEntry(
            id: UUID().uuidString,
            kind: .information,
            title: "Focus Time: Prepare Q4 Strategy Document",
            summary: "Extracted from Apple Notes project scratchpad",
            source: "notes",
            sourceReference: "notes:123",
            effectiveAt: now,
            effectiveUntil: now.addingTimeInterval(3600 * 2),
            entities: ["Work"],
            sensitivity: .personal,
            freshness: .current,
            state: .active,
            confidence: 1.0,
            mayBeDurableCandidate: false,
            isAllDay: false
        )

        let plan = DayPlannerEngine.analyze(entries: [notesContext], now: now)
        expect(!plan.pendingTasks.isEmpty, "DayPlannerEngine includes active notes commitments in pending tasks")
        expect(plan.proposedFocusBlocks.contains { $0.title.contains("Prepare Q4 Strategy Document") },
               "DayPlannerEngine schedules focus block targeting notes commitment")

        // 8. "The One Thing" Priority Synthesis & Executive Briefing
        expect(plan.primaryObjective != nil, "DayPlannerEngine synthesizes primary objective The One Thing")
        expect(plan.primaryObjective?.title.contains("Prepare Q4 Strategy Document") == true,
               "The One Thing highlights urgent notes task as top priority")
        expect(plan.primaryObjective?.source == "Apple Notes",
               "The One Thing correctly tracks source provenance as Apple Notes")

        let executiveScript = DayPlannerEngine.executiveBriefingScript(timeline: plan, profileName: "Alex", now: now)
        expect(executiveScript.contains("Alex"), "Executive briefing greets user by profile name")
        expect(executiveScript.contains("Prepare Q4 Strategy Document"),
               "Executive briefing articulates The One Thing priority")
        expect(executiveScript.contains("focus block"),
               "Executive briefing suggests dedicated focus block")
        expect(executiveScript.contains("meaningful progress"),
               "Executive briefing concludes with encouraging closing")

        // Fallback check: key meeting on calendar without pending tasks
        let cal = Calendar.current
        let meetingReference = cal.date(bySettingHour: 9, minute: 0, second: 0, of: now)!
        let meetingStart = cal.date(byAdding: .hour, value: 2, to: meetingReference) ?? meetingReference
        let meetingContext = DailyContextEntry(
            id: UUID().uuidString,
            kind: .schedule,
            title: "Client Architecture Review",
            summary: "Quarterly technical roadmap review with stakeholders",
            source: "calendar",
            sourceReference: "cal:456",
            effectiveAt: meetingStart,
            effectiveUntil: meetingStart.addingTimeInterval(3600),
            entities: ["Client"],
            sensitivity: .personal,
            freshness: .current,
            state: .active,
            confidence: 1.0,
            mayBeDurableCandidate: false,
            isAllDay: false
        )
        let meetingPlan = DayPlannerEngine.analyze(entries: [meetingContext], now: meetingReference)
        expect(meetingPlan.primaryObjective?.title.contains("Client Architecture Review") == true,
               "The One Thing falls back to high-impact meeting preparation when no tasks pending")

        // 9. Milestone 3: Mac Notch Focus Island & Sentient Dynamic Presence
        let focusStart = now
        let focusEnd = now.addingTimeInterval(1500) // 25 minutes
        let focusSession = MacFocusActivity(
            title: "Write Q4 Roadmap",
            targetTasks: ["Draft technical specs", "Review team commitments"],
            startDate: focusStart,
            endDate: focusEnd,
            isPaused: false
        )
        expect(focusSession.durationMinutes == 25, "MacFocusActivity calculates 25-minute focus session")
        expect(focusSession.remainingSeconds > 1400 && focusSession.remainingSeconds <= 1500,
               "MacFocusActivity reports remaining countdown accurately")
        expect(!focusSession.isPaused, "Focus session starts in active running state")

        // Pause focus session
        let pausedSession = focusSession.paused()
        expect(pausedSession.isPaused, "MacFocusActivity successfully pauses focus session")
        expect(pausedSession.pausedRemainingSeconds != nil, "MacFocusActivity freezes remaining countdown on pause")
        let frozenRemaining = pausedSession.remainingSeconds

        // Resume focus session
        let resumedSession = pausedSession.resumed()
        expect(!resumedSession.isPaused, "MacFocusActivity successfully resumes focus session")
        expect(resumedSession.pausedRemainingSeconds == nil, "MacFocusActivity clears paused snapshot upon resumption")
        expect(abs(resumedSession.remainingSeconds - frozenRemaining) < 2.0,
               "MacFocusActivity preserves remaining seconds upon resumption")

        print("All Apple Native Source, Milestone 2 & Milestone 3 checks passed: \(passed) / 0 failed")
    }

    private static func checkNotes(expect: (Bool, String) -> Void) throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        var db: OpaquePointer?
        guard sqlite3_open(url.path, &db) == SQLITE_OK else { throw InformationError.unavailable }
        defer { sqlite3_close(db) }
        func execute(_ sql: String) throws {
            guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw InformationError.malformed }
        }
        let window = DateInterval(start: Date(timeIntervalSinceReferenceDate: 100000), duration: 43200)
        try execute("""
            PRAGMA journal_mode=WAL;
            CREATE TABLE ZICCLOUDSYNCINGOBJECT(Z_PK INTEGER PRIMARY KEY, ZIDENTIFIER TEXT, ZTITLE1 TEXT,
                ZMODIFICATIONDATE1 REAL, ZCREATIONDATE1 REAL, ZFOLDER INTEGER, ZNOTEDATA INTEGER,
                ZISPASSWORDPROTECTED INTEGER, ZMARKEDFORDELETION INTEGER, ZFOLDERTYPE INTEGER);
            INSERT INTO ZICCLOUDSYNCINGOBJECT VALUES
                (1,NULL,NULL,NULL,NULL,NULL,NULL,NULL,0,0),(2,NULL,NULL,NULL,NULL,NULL,NULL,NULL,0,1),
                (3,'edit','Revised title',120000,1,1,1,0,0,NULL),
                (4,'locked','Excluded',120000,1,1,2,1,0,NULL),
                (5,'deleted','Excluded',120000,1,1,3,0,1,NULL),
                (6,'early','Excluded',99999,1,1,4,0,0,NULL),
                (7,'late','Excluded',143201,1,1,5,0,0,NULL),
                (8,'trash','Excluded',120000,1,2,6,0,0,NULL);
            """)
        let batch = try AppleNotesSource.snapshot(path: url.path, window: window)
        expect(batch.complete && batch.observations.map(\.title) == ["Revised title"], "Notes limits by edit time and skips protected and removed records")
        let edit = batch.observations.first
        expect(edit?.modifiedAt == Date(timeIntervalSinceReferenceDate: 120000) && edit?.effectiveAt == edit?.modifiedAt,
               "Editing an older note preserves the actual edit time")
        expect(edit?.privateNotes == "" && edit?.location == "" && edit?.entities.isEmpty == true, "Notes omits bodies and folders")
        try execute("""
            WITH RECURSIVE ids(n) AS (VALUES(10) UNION ALL SELECT n+1 FROM ids WHERE n<110)
            INSERT INTO ZICCLOUDSYNCINGOBJECT SELECT n,n,'Title',120000+n,1,1,n,0,0,NULL FROM ids;
            """)
        let crowded = try AppleNotesSource.snapshot(path: url.path, window: window)
        expect(!crowded.complete && crowded.coverageLimited && crowded.observations.count == InformationLimits.intake,
               "Truncated Notes snapshots never infer deletions")
        let source = AppleNotesSource.script(window: window)
        expect(!source.contains("plaintext") && !source.contains("body of") && source.contains("password protected"),
               "Automation requests only unlocked titles, identifiers and timestamps")
        var error: NSDictionary?
        let compiled = NSAppleScript(source: source)?.compileAndReturnError(&error)
        if let error { print(error) }
        expect(compiled == true, "Notes automation compiles without executing it")
    }
}
