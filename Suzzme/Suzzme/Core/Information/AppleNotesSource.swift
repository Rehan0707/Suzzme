import Foundation
#if os(macOS)
import AppKit
#endif

/// Only note identity, title and edit time cross the source boundary.
struct AppleNotesSource: InformationSource {
    let id: InformationSourceID = .notes

    #if os(macOS)
    var dbPath: String {
        let home = getpwuid(getuid()).map { String(cString: $0.pointee.pw_dir) }
            ?? FileManager.default.homeDirectoryForCurrentUser.path
        return URL(fileURLWithPath: home, isDirectory: true)
            .appendingPathComponent("Library/Group Containers/group.com.apple.notes/NoteStore.sqlite").path
    }
    #endif

    func authorization() async -> InformationHealthState {
        #if os(macOS)
        if (try? SuzzmeSQLiteReader(path: dbPath, readOnly: true)) != nil { return .healthy }
        do {
            _ = try await Self.automation(window: nil)
            return .healthy
        } catch InformationError.permissionDenied { return .permissionDenied }
        catch { return .temporarilyUnavailable }
        #else
        return .unsupported
        #endif
    }

    func fetch(now: Date, checkpoint: Date?) async throws -> InformationBatch {
        try await fetchForBriefing(now: now, checkpoint: checkpoint, cutoff: now, calendar: .current)
    }

    func fetchForBriefing(now: Date, checkpoint: Date?, cutoff: Date, calendar: Calendar) async throws -> InformationBatch {
        #if os(macOS)
        let end = min(now, cutoff)
        let window = DateInterval(start: end.addingTimeInterval(-InformationSourceID.summaryLookback), end: end)
        if let result = try? Self.snapshot(path: dbPath, window: window) { return result }
        try Task.checkCancellation()
        return try await Self.automation(window: window)
        #else
        throw InformationError.unsupported
        #endif
    }

    func permits(_ event: InformationEvent, now: Date) async -> Bool {
        event.objectState == .active && event.externalID.hasPrefix("notes:metadata:")
    }

    #if os(macOS)
    private static func note(_ identifier: String, _ title: String, _ date: Date) -> InformationObservation {
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return .init(externalID: "notes:metadata:" + identifier, title: name.isEmpty ? "Untitled note" : String(name.prefix(720)),
                     modifiedAt: date, effectiveAt: date, kindHint: .generalUpdate)
    }

    private static func batch(_ notes: [InformationObservation], window: DateInterval, truncated: Bool = false) -> InformationBatch {
        let limited = truncated || notes.count > InformationLimits.intake
        let recent = Array(notes.sorted { $0.modifiedAt > $1.modifiedAt }.prefix(InformationLimits.intake))
        return .init(observations: recent, complete: !limited, window: window, coverageLimited: limited,
                     validatedExternalIDs: recent.map(\.externalID))
    }

    // One read-only statement sees a consistent WAL snapshot without copying any note bodies.
    static func snapshot(path: String, window: DateInterval) throws -> InformationBatch {
        let reader = try SuzzmeSQLiteReader(path: path, readOnly: true)
        var columns = Set<String>()
        try reader.forEachRow("PRAGMA table_info(ZICCLOUDSYNCINGOBJECT)") { row in
            if let name = row.text(1) { columns.insert(name) }
        }
        guard let modified = ["ZMODIFICATIONDATE1", "ZMODIFICATIONDATE"].first(where: columns.contains) else {
            throw InformationError.unsupported
        }
        var notes: [InformationObservation] = []
        try reader.forEachRow("""
            SELECT n.ZIDENTIFIER, n.ZTITLE1, n.\(modified)
            FROM ZICCLOUDSYNCINGOBJECT n
            JOIN ZICCLOUDSYNCINGOBJECT f ON f.Z_PK = n.ZFOLDER
            WHERE n.ZNOTEDATA IS NOT NULL AND n.ZISPASSWORDPROTECTED IS NOT 1
              AND n.ZMARKEDFORDELETION IS NOT 1 AND f.ZMARKEDFORDELETION IS NOT 1
              AND f.ZFOLDERTYPE IS NOT 1
              AND n.\(modified) BETWEEN \(window.start.timeIntervalSinceReferenceDate) AND \(window.end.timeIntervalSinceReferenceDate)
            ORDER BY n.\(modified) DESC, n.Z_PK DESC LIMIT \(InformationLimits.intake + 1)
            """) { row in
                guard let identifier = row.text(0), !identifier.isEmpty else { throw InformationError.malformed }
                notes.append(note(identifier, row.text(1) ?? "", Date(timeIntervalSinceReferenceDate: row.double(2))))
            }
        return batch(notes, window: window)
    }

    static func script(window: DateInterval?) -> String {
        guard let window else {
            return """
                with timeout of 5 seconds
                    tell application id "com.apple.Notes" to count accounts
                end timeout
                """
        }
        // Use a broad date predicate to tolerate AppleScript's second precision.
        // Check both exact boundaries before accepting a row in Swift.
        let age = Int(Date().timeIntervalSince(window.start).rounded(.up)) + 2
        let offset = Int(Date().timeIntervalSince(window.end).rounded(.down)) - 2
        return """
            with timeout of 10 seconds
                set anchorDate to current date
                set lowerDate to anchorDate - (\(age))
                set upperDate to anchorDate - (\(offset))
                tell application id "com.apple.Notes"
                    set matchesList to (every note whose password protected is false and modification date ≥ lowerDate and modification date ≤ upperDate)
                    set outputRows to {}
                    repeat with n in matchesList
                        if password protected of n is false then
                            set end of outputRows to {(id of n as text), (name of n as text), modification date of n}
                            if (count outputRows) > \(InformationLimits.intake) then exit repeat
                        end if
                    end repeat
                    return outputRows
                end tell
            end timeout
            """
    }

    @concurrent private static func automation(window: DateInterval?) async throws -> InformationBatch {
        guard let script = NSAppleScript(source: Self.script(window: window)) else { throw InformationError.unavailable }
        var error: NSDictionary?
        let result = script.executeAndReturnError(&error)
        if let error {
            if (error[NSAppleScript.errorNumber] as? NSNumber)?.intValue == -1743 {
                throw InformationError.permissionDenied
            }
            throw InformationError.unavailable
        }
        guard let window else {
            return .init(observations: [], complete: false, window: DateInterval())
        }
        guard result.descriptorType == typeAEList else { throw InformationError.malformed }
        var notes: [InformationObservation] = []
        for i in 0..<result.numberOfItems {
            guard let row = result.atIndex(i + 1), let id = row.atIndex(1)?.stringValue, !id.isEmpty,
                  let title = row.atIndex(2)?.stringValue, let date = row.atIndex(3)?.dateValue else {
                throw InformationError.malformed
            }
            if window.contains(date) { notes.append(note(id, title, date)) }
        }
        return batch(notes, window: window, truncated: result.numberOfItems > InformationLimits.intake)
    }
    #endif
}
