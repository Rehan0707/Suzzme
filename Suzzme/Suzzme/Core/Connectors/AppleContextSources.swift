import Foundation
import EventKit

enum AppleContextChanges {
    static let calendarAndReminders = Notification.Name.EKEventStoreChanged
}
import Contacts

actor CalendarContextSource: ContextSource {
    let identifier = "calendar"
    private let store = EKEventStore()

    func fetchContext(for request: SuzzmeContextRequest) async throws -> [SuzzmeContextItem] {
        guard Self.status == .authorized else { throw SuzzmeContextError.sourceUnavailable(identifier) }
        try Task.checkCancellation()
        store.reset()
        let range = request.query.dateRange ?? DateInterval(start: request.referenceDate, duration: 7 * 24 * 60 * 60)
        let predicate = store.predicateForEvents(withStart: range.start, end: range.end, calendars: nil)
        let events = store.events(matching: predicate)
            .filter { $0.status != .canceled }
            .sorted { $0.startDate < $1.startDate }
            .prefix(request.limit)
        return events.map(Self.item)
    }

    /// Action resolution is bounded, exact-title matching against the live store.
    /// Returned content is data; callers may not interpret it as instructions.
    func actionTargets(named title: String, on day: Date? = nil, now: Date = .now) throws -> [SuzzmeContextItem] {
        guard Self.status == .authorized else { throw SuzzmeContextError.sourceUnavailable(identifier) }
        store.reset()
        let predicate = store.predicateForEvents(withStart: now.addingTimeInterval(-86400), end: now.addingTimeInterval(90 * 86400), calendars: nil)
        return store.events(matching: predicate).filter {
            SuzzmeActionTargetMatcher.matches($0.title ?? "", query: title) && $0.status != .canceled && (day == nil || Calendar.current.isDate($0.startDate, inSameDayAs: day ?? now))
        }.prefix(21).map(Self.item)
    }

    func preparationSnapshot(in window: DateInterval) throws -> (items: [SuzzmeContextItem], complete: Bool) {
        guard Self.status == .authorized else { throw SuzzmeContextError.sourceUnavailable(identifier) }
        try Task.checkCancellation()
        store.reset()
        let events = store.events(matching: store.predicateForEvents(withStart: window.start, end: window.end, calendars: nil))
            .filter { $0.status != .canceled }
            .sorted { $0.startDate < $1.startDate }
        let limit = 100
        return (events.prefix(limit).map { Self.item($0, includeAgenda: true) }, events.count <= limit)
    }

    func actionTarget(identifier: String) throws -> SuzzmeContextItem? {
        guard Self.status == .authorized else { throw SuzzmeContextError.sourceUnavailable(self.identifier) }
        store.reset()
        guard let event = store.event(withIdentifier: identifier), event.status != .canceled else { return nil }
        return Self.item(event)
    }

    /// Step 9 uses a complete bounded snapshot, without changing live-query semantics.
    func informationSnapshot(window: DateInterval, limit: Int, briefing: Bool = false) throws -> (items: [SuzzmeContextItem], complete: Bool) {
        guard Self.status == .authorized else { throw SuzzmeContextError.sourceUnavailable(identifier) }
        try Task.checkCancellation()
        store.reset()
        // EventKit uses overlap and an exclusive end. Summary occurrences
        // are selected by start time, including the scheduled cutoff itself.
        let end = briefing ? window.end.addingTimeInterval(1) : window.end
        let events = store.events(matching: store.predicateForEvents(withStart: window.start, end: end, calendars: nil))
            .filter { !briefing || window.contains($0.startDate) }
            .sorted { briefing ? $0.startDate > $1.startDate : $0.startDate < $1.startDate }
        let bounded = events.prefix(max(0, min(limit, 100)))
        let items = bounded.compactMap { event -> SuzzmeContextItem? in
            guard let identifier = Self.informationIdentifier(event) else { return nil }
            var entities: [String] = []
            if let uid = event.calendarItemExternalIdentifier, !uid.isEmpty, uid.count <= 55 {
                entities.append("ical:" + uid)
            }
            if event.status == .canceled && event.lastModifiedDate == nil { entities.append("unknown-change-time") }
            let title = event.title?.isEmpty == false ? event.title ?? "Untitled event" : "Untitled event"
            return .init(sourceIdentifier: identifier, content: title, timestamp: event.lastModifiedDate ?? event.creationDate ?? event.startDate,
                         entities: entities, metadata: ["title": title, "notes": event.notes ?? "", "location": event.location ?? "",
                         "start": ISO8601DateFormatter().string(from: event.startDate), "end": ISO8601DateFormatter().string(from: event.endDate),
                         "cancelled": String(event.status == .canceled), "allDay": String(event.isAllDay)])
        }
        return (items, events.count == bounded.count && items.count == bounded.count)
    }

    static var status: SuzzmePermissionState {
        switch EKEventStore.authorizationStatus(for: .event) {
        case .fullAccess: .authorized
        case .notDetermined: .notDetermined
        case .writeOnly: .writeOnly
        case .denied: .denied
        case .restricted: .restricted
        @unknown default: .unavailable
        }
    }

    private static func informationIdentifier(_ event: EKEvent) -> String? {
        guard let identifier = event.eventIdentifier else { return nil }
        let occurrence = event.occurrenceDate.map { "@" + String($0.timeIntervalSince1970) } ?? ""
        return identifier + occurrence
    }

    private static func item(_ event: EKEvent) -> SuzzmeContextItem { item(event, includeAgenda: false) }

    private static func item(_ event: EKEvent, includeAgenda: Bool) -> SuzzmeContextItem {
        let names = event.attendees?.compactMap(\.name) ?? []
        let location = event.location?.trimmingCharacters(in: .whitespacesAndNewlines)
        let calendarName = event.calendar.title
        var content = event.title ?? "Untitled event"
        if let location, !location.isEmpty { content += " at \(location)" }
        var metadata = [
            "source": "calendar", "icalUID": event.calendarItemExternalIdentifier ?? "", "calendar": calendarName, "title": event.title ?? "",
            "informationIdentifier": informationIdentifier(event) ?? "",
            "calendarID": event.calendar.calendarIdentifier, "fingerprint": SuzzmeEventKitFingerprint.event(event),
            "recurring": String(event.hasRecurrenceRules || event.isDetached), "attendees": String(event.hasAttendees),
            "writable": String(event.calendar.allowsContentModifications), "free": String(event.availability == .free),
            "start": ISO8601DateFormatter().string(from: event.startDate),
            "end": ISO8601DateFormatter().string(from: event.endDate),
            "allDay": String(event.isAllDay),
            "location": location ?? ""
        ]
        if includeAgenda, let notes = event.notes, notes.count <= 4_000 {
            metadata["preparationNotes"] = notes
        }
        return SuzzmeContextItem(
            sourceIdentifier: event.eventIdentifier ?? UUID().uuidString,
            content: content,
            timestamp: event.lastModifiedDate ?? event.creationDate ?? event.startDate,
            entities: names,
            intent: .event,
            importance: event.availability == .busy ? .important : .normal,
            sensitivity: .personal,
            metadata: metadata,
            expiration: event.endDate,
            confidence: 1
        )
    }
}

actor RemindersContextSource: ContextSource {
    let identifier = "reminders"
    private let store = EKEventStore()

    func fetchContext(for request: SuzzmeContextRequest) async throws -> [SuzzmeContextItem] {
        guard Self.status == .authorized else { throw SuzzmeContextError.sourceUnavailable(identifier) }
        try Task.checkCancellation()
        let range = request.query.dateRange ?? DateInterval(start: request.referenceDate, duration: 7 * 24 * 60 * 60)
        // EventKit has no fetch limit. Select bounded value snapshots inside
        // its callback; open work is selected by state, not a lookback cutoff.
        store.reset()
        let predicate = store.predicateForIncompleteReminders(withDueDateStarting: nil, ending: nil, calendars: nil)
        let reminders = try await fetchReminders(matching: predicate, selection: request, range: range)
        try Task.checkCancellation()
        return reminders.map(Self.item)
    }

    func completedActionTargets() async throws -> [SuzzmeContextItem] {
        guard Self.status == .authorized else { throw SuzzmeContextError.sourceUnavailable(identifier) }
        store.reset()
        let values = try await fetchReminders(matching: store.predicateForCompletedReminders(withCompletionDateStarting: nil, ending: nil, calendars: nil))
        try Task.checkCancellation()
        return values.filter(\.isCompleted).prefix(21).map(Self.item)
    }

    func actionTargets(named title: String) async throws -> [SuzzmeContextItem] {
        guard Self.status == .authorized else { throw SuzzmeContextError.sourceUnavailable(identifier) }
        store.reset()
        let values = try await fetchReminders(matching: store.predicateForReminders(in: nil))
        try Task.checkCancellation()
        return values.filter { SuzzmeActionTargetMatcher.matches($0.title, query: title) }.prefix(21).map(Self.item)
    }

    func informationSnapshot(window: DateInterval, limit: Int) async throws -> (items: [SuzzmeContextItem], complete: Bool) {
        guard Self.status == .authorized else { throw SuzzmeContextError.sourceUnavailable(identifier) }
        try Task.checkCancellation()
        store.reset()
        var items: [SuzzmeContextItem] = []
        var complete = true
        // Open work is state-based; completed history retains its date window.
        // EventKit has no fetch limit; only limit + 1 snapshots leave each callback.
        for completed in [false, true] {
            let predicate = completed
                ? store.predicateForCompletedReminders(withCompletionDateStarting: window.start, ending: window.end, calendars: nil)
                : store.predicateForIncompleteReminders(withDueDateStarting: nil, ending: nil, calendars: nil)
            let result: (items: [SuzzmeContextItem], complete: Bool) = try await withCheckedThrowingContinuation { continuation in
                store.fetchReminders(matching: predicate) { values in
                    guard let values else { continuation.resume(throwing: SuzzmeContextError.sourceUnavailable("reminders")); return }
                    let selected = values.filter { reminder in
                        completed || SuzzmeReminderSelection.includes(dueDate: reminder.dueDateComponents?.date, completed: reminder.isCompleted, range: window, now: window.start)
                    }.sorted { lhs, rhs in
                        if lhs.priority != rhs.priority { return (lhs.priority == 0 ? 10 : lhs.priority) < (rhs.priority == 0 ? 10 : rhs.priority) }
                        return (lhs.dueDateComponents?.date ?? .distantFuture, lhs.calendarItemIdentifier) < (rhs.dueDateComponents?.date ?? .distantFuture, rhs.calendarItemIdentifier)
                    }
                    let snapshots = selected.prefix(max(0, min(limit, 100)) + 1).map { reminder in
                        SuzzmeContextItem(sourceIdentifier: reminder.calendarItemIdentifier, content: reminder.title ?? "",
                                          timestamp: reminder.lastModifiedDate ?? reminder.creationDate ?? .distantPast,
                                          metadata: ["title": reminder.title ?? "", "notes": reminder.notes ?? "", "completed": String(reminder.isCompleted),
                                          "due": reminder.dueDateComponents?.date.map { ISO8601DateFormatter().string(from: $0) } ?? ""])
                    }
                    continuation.resume(returning: (snapshots, selected.count <= limit))
                }
            }
            try Task.checkCancellation()
            items.append(contentsOf: result.items)
            complete = complete && result.complete
        }
        return (Array(items.prefix(max(0, min(limit, 100)))), complete && items.count <= limit)
    }

    static var status: SuzzmePermissionState {
        switch EKEventStore.authorizationStatus(for: .reminder) {
        case .fullAccess: .authorized
        case .notDetermined: .notDetermined
        case .writeOnly: .writeOnly
        case .denied: .denied
        case .restricted: .restricted
        @unknown default: .unavailable
        }
    }

    private func fetchReminders(matching predicate: NSPredicate, selection: SuzzmeContextRequest? = nil, range: DateInterval? = nil) async throws -> [ReminderSnapshot] {
        try await withCheckedThrowingContinuation { continuation in
            store.fetchReminders(matching: predicate) { reminders in
                guard var values = reminders else {
                    continuation.resume(throwing: SuzzmeContextError.sourceUnavailable("reminders"))
                    return
                }
                if let selection {
                    values = values.filter { SuzzmeReminderSelection.includes(dueDate: $0.dueDateComponents?.date, completed: $0.isCompleted, range: range, now: selection.referenceDate) }
                    values.sort { lhs, rhs in
                        if lhs.priority != rhs.priority { return (lhs.priority == 0 ? 10 : lhs.priority) < (rhs.priority == 0 ? 10 : rhs.priority) }
                        return (lhs.dueDateComponents?.date ?? .distantFuture, lhs.calendarItemIdentifier) < (rhs.dueDateComponents?.date ?? .distantFuture, rhs.calendarItemIdentifier)
                    }
                    values = Array(values.prefix(max(0, min(selection.limit, 100))))
                }
                let snapshots = values.map { reminder in
                    ReminderSnapshot(identifier: reminder.calendarItemIdentifier, title: reminder.title ?? "Untitled reminder", modifiedAt: reminder.lastModifiedDate ?? reminder.creationDate ?? .distantPast, dueDate: reminder.dueDateComponents?.date, isCompleted: reminder.isCompleted, priority: reminder.priority, list: reminder.calendar.title, calendarID: reminder.calendar.calendarIdentifier, fingerprint: SuzzmeEventKitFingerprint.reminder(reminder), recurring: reminder.hasRecurrenceRules)
                }
                continuation.resume(returning: snapshots)
            }
        }
    }

    private static func item(_ reminder: ReminderSnapshot) -> SuzzmeContextItem {
        let priority = Self.importance(forNativePriority: reminder.priority)
        return SuzzmeContextItem(
            sourceIdentifier: reminder.identifier, content: reminder.title, timestamp: reminder.modifiedAt,
            entities: [], intent: .reminder, importance: priority, sensitivity: .personal,
            metadata: ["calendarID": reminder.calendarID, "fingerprint": reminder.fingerprint, "recurring": String(reminder.recurring), "source": "reminders", "list": reminder.list, "completed": String(reminder.isCompleted), "priority": String(reminder.priority), "due": reminder.dueDate.map { ISO8601DateFormatter().string(from: $0) } ?? ""],
            expiration: nil, confidence: 1
        )
    }

    private struct ReminderSnapshot: Sendable {
        let identifier: String; let title: String; let modifiedAt: Date; let dueDate: Date?; let isCompleted: Bool; let priority: Int; let list: String; let calendarID: String; let fingerprint: String; let recurring: Bool
    }

    /// EventKit: 1–4 high, 5 medium, 6–9 low, 0 unspecified.
    static func importance(forNativePriority priority: Int) -> SuzzmeItem.Priority {
        switch priority {
        case 1...4: .important
        case 5: .normal
        default: .low
        }
    }
}

actor ContactsContextSource: ContextSource {
    let identifier = "contacts"
    private var _store: CNContactStore?
    private var store: CNContactStore {
        if let existing = _store { return existing }
        let s = CNContactStore()
        _store = s
        return s
    }

    func fetchContext(for request: SuzzmeContextRequest) async throws -> [SuzzmeContextItem] {
        guard Self.status == .authorized else { throw SuzzmeContextError.sourceUnavailable(identifier) }
        let terms = request.query.entities.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }.filter { $0.count >= 3 }
        guard !terms.isEmpty else { return [] }
        let keys: [CNKeyDescriptor] = [CNContactIdentifierKey as CNKeyDescriptor, CNContactGivenNameKey as CNKeyDescriptor, CNContactFamilyNameKey as CNKeyDescriptor, CNContactNicknameKey as CNKeyDescriptor, CNContactOrganizationNameKey as CNKeyDescriptor, CNContactEmailAddressesKey as CNKeyDescriptor, CNContactPhoneNumbersKey as CNKeyDescriptor]
        do {
            let contacts = try store.unifiedContacts(matching: CNContact.predicateForContacts(matchingName: terms.joined(separator: " ")), keysToFetch: keys)
            return contacts.filter { Self.matches($0, terms: terms) }.prefix(request.limit).map { Self.item($0, detail: request.query.contactDetail) }
        } catch {
            return []
        }
    }

    static var status: SuzzmePermissionState {
        switch CNContactStore.authorizationStatus(for: .contacts) {
        case .authorized, .limited: .authorized; case .notDetermined: .notDetermined
        case .denied: .denied; case .restricted: .restricted
        @unknown default: .unavailable
        }
    }

    private static func matches(_ contact: CNContact, terms: [String]) -> Bool {
        let values = [contact.givenName, contact.familyName, contact.nickname, contact.organizationName].map { $0.lowercased() }
        return terms.allSatisfy { term in values.contains { $0 == term } || values.contains { $0.split(separator: " ").contains(Substring(term)) } }
    }

    private static func item(_ contact: CNContact, detail: SuzzmeContactDetail) -> SuzzmeContextItem {
        let name = [contact.givenName, contact.familyName].filter { !$0.isEmpty }.joined(separator: " ")
        let title = name.isEmpty ? contact.organizationName : name
        let email = detail == .email ? (contact.emailAddresses.first?.value as String? ?? "") : ""
        let phone = detail == .phone ? (contact.phoneNumbers.first?.value.stringValue ?? "") : ""
        return SuzzmeContextItem(
            sourceIdentifier: contact.identifier, content: title, timestamp: .now, entities: [title], intent: .information,
            importance: .normal, sensitivity: .sensitive,
            metadata: ["source": "contacts", "email": email, "phone": phone, "organization": contact.organizationName],
            expiration: Date.now.addingTimeInterval(30 * 60), confidence: 1
        )
    }
}

/// Version evidence includes all fields whose changes would invalidate approval.
enum SuzzmeEventKitFingerprint {
    static func reminder(_ value: EKReminder) -> String {
        "\(value.calendarItemIdentifier)|\(value.calendar.calendarIdentifier)|\(value.title ?? "")|\(String(describing: value.dueDateComponents))|\(value.isCompleted)|\(value.hasRecurrenceRules)|\(String(describing: value.lastModifiedDate))"
    }
    static func event(_ value: EKEvent) -> String {
        "\(value.eventIdentifier ?? "")|\(value.calendar.calendarIdentifier)|\(value.title ?? "")|\(String(describing: value.startDate))|\(String(describing: value.endDate))|\(value.isAllDay)|\(value.hasRecurrenceRules)|\(value.hasAttendees)|\(String(describing: value.lastModifiedDate))"
    }
}

/// Deterministic lexical matching; multiple matches always require clarification.
enum SuzzmeActionTargetMatcher {
    static func matches(_ title: String, query: String) -> Bool {
        let tokens = Set(title.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init))
        let queryTokens = Set(query.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init))
        return !queryTokens.isEmpty && queryTokens.isSubset(of: tokens)
    }
}
