import Foundation

struct ProactiveDeliveryRecord: Codable, Sendable, Equatable {
    let key: String
    let deliveredAt: Date
}

private struct ProactiveStoredState: Codable, Sendable {
    var schemaVersion = 1
    var preferences = ProactivePreferences()
    var briefings: [ProactiveBriefing] = []
    var opportunities: [SuzzmeOpportunity] = []
    var deliveries: [ProactiveDeliveryRecord] = []
    var dailyContext: DailyContextSnapshot?
    var urgentItems: [ProactiveBriefingItem]?
    var urgentGeneratedAt: Date?
    var currentBriefingMissing: Bool?
    var calendarPreparation: CalendarPreparation?
    var meetingTasks: [MeetingPreparationTask]?
    var meetingRoutine: MeetingPreparationRoutine?
    var queuedMeetingRoutineDays: [String]?
    var followUpDrafts: [FollowUpDraftTask]?
}

actor ProactiveIntelligenceStore {
    private let fileURL: URL
    private let write: @Sendable (Data, URL) throws -> Void
    private var state = ProactiveStoredState()
    private var loaded = false
    private var generationID: UUID?

    init(fileURL: URL, write: @escaping @Sendable (Data, URL) throws -> Void = { try RecoverableJSONFile.write($0, to: $1) }) {
        self.fileURL = fileURL
        self.write = write
    }

    static func defaultURL() -> URL {
        let manager = FileManager.default
        let base = manager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? manager.temporaryDirectory
        return base.appendingPathComponent("Suzzme", isDirectory: true)
            .appendingPathComponent("proactive-intelligence-v1.json")
    }

    func preferences() throws -> ProactivePreferences {
        try loadIfNeeded()
        return state.preferences.validated()
    }

    func updatePreferences(_ value: ProactivePreferences) throws {
        try loadIfNeeded()
        state.preferences = value.validated()
        if !state.preferences.preparedAssistanceEnabled { state.calendarPreparation = nil }
        generationID = nil
        try persist()
    }

    func applySettings(_ plan: SuzzmeSettingsPlan, authorization: SuzzmeSettingsAuthorization) throws {
        try loadIfNeeded()
        try authorization.commit(plan) {
            switch (plan.capability, plan.value) {
            case let (.dailySummary, .enabled(value)): state.preferences.dailyBriefingEnabled = value
            case let (.dailySummary, .summaryTime(hour, minute, identifier)):
                state.preferences.briefingHour = hour; state.preferences.briefingMinute = minute
                state.preferences.timeZoneIdentifier = identifier
            case let (.timeCriticalIntelligence, .enabled(value)): state.preferences.timeCriticalEnabled = value
            case let (.preparedAssistance, .enabled(value)):
                state.preferences.preparedAssistanceEnabled = value
                if !value { state.calendarPreparation = nil }
            default: throw SuzzmeSettingsCapabilityError.malformed
            }
            generationID = nil
            try persist()
        }
    }

    func beginGeneration() throws -> (UUID, ProactivePreferences) {
        try loadIfNeeded()
        let id = UUID()
        generationID = id
        return (id, state.preferences.validated())
    }

    func commit(_ snapshot: ProactiveSnapshot, generation: UUID, now: Date) throws {
        try loadIfNeeded()
        guard generationID == generation else { throw ProactiveError.staleGeneration }
        generationID = nil
        let previous = state
        if let briefing = snapshot.briefing {
            var calendar = Calendar.current
            calendar.timeZone = TimeZone(identifier: state.preferences.timeZoneIdentifier) ?? calendar.timeZone
            state.briefings.removeAll { calendar.isDate($0.informationCutoff, inSameDayAs: briefing.informationCutoff) }
            state.briefings.insert(briefing, at: 0)
            state.briefings = Array(state.briefings.prefix(ProactiveLimits.storedBriefings))
            state.currentBriefingMissing = false
        } else {
            // A completed generation with no supported content invalidates the
            // previous current briefing instead of presenting it as fresh.
            state.currentBriefingMissing = true
        }
        let dismissed = Dictionary(state.opportunities.filter { $0.state == .dismissed }.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
        state.opportunities = snapshot.opportunities.map { value in
            var copy = value
            if dismissed[value.key] != nil { copy.state = .dismissed }
            return copy
        }
        state.opportunities = Array(state.opportunities.filter { $0.expiresAt > now }.prefix(ProactiveLimits.storedOpportunities))
        state.dailyContext = snapshot.dailyContext
        state.calendarPreparation = snapshot.calendarPreparation
        state.urgentItems = Array(snapshot.timeCriticalItems.prefix(ProactiveLimits.briefingItems))
        state.urgentGeneratedAt = snapshot.generatedAt
        try cleanup(now: now, persistChanges: false)
        do { try persist() }
        catch { state = previous; throw error }
    }

    func cancelGeneration(respectingTaskCancellation: Bool = false) {
        guard !respectingTaskCancellation || !Task.isCancelled else { return }
        generationID = nil
    }

    func current(now: Date) throws -> ProactiveSnapshot {
        try loadIfNeeded()
        try cleanup(now: now, persistChanges: true)
        let priorContextDay = state.dailyContext?.localDay
        let dailyContext = rolledDailyContext(now: now)
        if priorContextDay != state.dailyContext?.localDay { try persist() }
        var briefing = state.currentBriefingMissing == true ? nil : state.briefings.first
        if var value = briefing, (value.edition?.nextDelivery ?? .distantPast) <= now,
           now.timeIntervalSince(value.createdAt) > ProactiveLimits.briefingFreshness {
            value.deliveryState = .stale
            briefing = value
        }
        return .init(
            generatedAt: briefing?.createdAt ?? now,
            briefing: briefing,
            opportunities: state.opportunities.filter { $0.state == .active },
            timeCriticalItems: state.urgentGeneratedAt.map { now.timeIntervalSince($0) >= 0 && now.timeIntervalSince($0) < 900 } == true
                ? (state.urgentItems ?? []) : [],
            dailyContext: dailyContext,
            calendarPreparation: state.calendarPreparation?.current(at: now)
        )
    }

    func savedBriefings(now: Date) throws -> [ProactiveBriefing] {
        try loadIfNeeded()
        try cleanup(now: now, persistChanges: true)
        return state.briefings
    }

    func canDeliver(key: String, now: Date) throws -> Bool {
        try loadIfNeeded()
        guard let prior = state.deliveries.first(where: { $0.key == key }) else { return true }
        return now.timeIntervalSince(prior.deliveredAt) >= ProactiveLimits.deliveryCooldown
    }

    func canInterrupt(key: String, now: Date) throws -> Bool {
        try loadIfNeeded()
        guard state.preferences.timeCriticalEnabled else { return false }
        var calendar = Calendar.current
        calendar.timeZone = TimeZone(identifier: state.preferences.timeZoneIdentifier) ?? .current
        let hour = calendar.component(.hour, from: now)
        guard (8..<22).contains(hour) else { return false }
        let today = state.deliveries.filter { calendar.isDate($0.deliveredAt, inSameDayAs: now) }
        guard today.count < 2, !today.contains(where: { $0.key == key }) else { return false }
        return try canDeliver(key: key, now: now)
    }

    func markDelivered(key: String, at date: Date) throws {
        try loadIfNeeded()
        state.deliveries.removeAll { $0.key == key }
        state.deliveries.insert(.init(key: key, deliveredAt: date), at: 0)
        state.deliveries = Array(state.deliveries.prefix(ProactiveLimits.deliveryRecords))
        try persist()
    }

    func markBriefingDelivered(id: UUID, partial: Bool) throws {
        try loadIfNeeded()
        guard let index = state.briefings.firstIndex(where: { $0.id == id }) else { return }
        state.briefings[index].deliveryState = partial ? .partiallyDelivered : .delivered
        try persist()
    }

    func dismissOpportunity(id: UUID) throws {
        try loadIfNeeded()
        guard let index = state.opportunities.firstIndex(where: { $0.id == id }) else { return }
        state.opportunities[index].state = .dismissed
        try persist()
    }

    func meetingTasks(now: Date) throws -> [MeetingPreparationTask] {
        try loadIfNeeded()
        return (state.meetingTasks ?? []).filter { $0.expiresAt > now }
    }

    func meetingRoutine() throws -> (MeetingPreparationRoutine, Set<String>) {
        try loadIfNeeded()
        return (state.meetingRoutine ?? .init(), Set(state.queuedMeetingRoutineDays ?? []))
    }

    func saveMeetingRoutine(_ routine: MeetingPreparationRoutine) throws {
        try loadIfNeeded()
        guard routine.isValid else { throw ProactiveError.invalidState }
        state.meetingRoutine = routine
        try persist()
    }

    /// The daily receipt and the task enter the same durable snapshot. A restart,
    /// cancelled task, or repeated timer callback cannot queue the same day again.
    func queueScheduledMeeting(routine: MeetingPreparationRoutine, day: String, expiresAt: Date, now: Date) throws -> Bool {
        try loadIfNeeded()
        guard state.meetingRoutine == routine, routine.enabled, expiresAt > now,
              !(state.queuedMeetingRoutineDays ?? []).contains(day) else { return false }
        let tasks = try meetingTasks(now: now)
        guard tasks.count < 12 else { return false }
        let task = MeetingPreparationTask(id: UUID(), target: routine.target, createdAt: now, expiresAt: expiresAt, routineDay: day)
        state.meetingTasks = [task] + tasks
        state.queuedMeetingRoutineDays = Array(([day] + (state.queuedMeetingRoutineDays ?? [])).prefix(14))
        try persist()
        return true
    }

    func enqueueMeetingTask(_ task: MeetingPreparationTask) throws -> MeetingPreparationTask {
        let tasks = try meetingTasks(now: task.createdAt)
        if let existing = tasks.first(where: { $0.id == task.id }) { return existing }
        guard tasks.count < 12 else { throw ProactiveError.invalidState }
        try saveMeetingTasks([task] + tasks)
        return task
    }

    func resolveMeetingTasks(_ results: [UUID: MeetingPreparationTask.Result], now: Date) throws -> [MeetingPreparationTask] {
        let tasks = try meetingTasks(now: now).map { task in
            guard let result = results[task.id] else { return task }
            var resolved = task
            resolved.checkedAt = now
            resolved.result = result
            return resolved
        }
        try saveMeetingTasks(tasks)
        return tasks
    }

    func cancelMeetingTask(id: UUID, now: Date) throws -> [MeetingPreparationTask] {
        let remaining = try meetingTasks(now: now).filter { $0.id != id }
        try saveMeetingTasks(remaining)
        return remaining
    }

    func retireMeetingResults(now: Date) throws -> [MeetingPreparationTask] {
        let tasks = try meetingTasks(now: now).map { task in
            var pending = task
            pending.checkedAt = nil
            pending.result = nil
            return pending
        }
        if tasks != state.meetingTasks { try saveMeetingTasks(tasks) }
        return tasks
    }

    private func saveMeetingTasks(_ tasks: [MeetingPreparationTask]) throws {
        let previous = state.meetingTasks
        state.meetingTasks = tasks
        do { try persist() }
        catch { state.meetingTasks = previous; throw error }
    }

    func followUpDrafts(scope: String, now: Date) throws -> [FollowUpDraftTask] {
        try loadIfNeeded()
        let stored = state.followUpDrafts ?? []
        let current = stored.filter { $0.expiresAt > now }
        if current.count != stored.count { try saveFollowUpDrafts(current) }
        return current.filter { $0.scope == scope }
    }

    func enqueueFollowUpDraft(_ task: FollowUpDraftTask) throws -> [FollowUpDraftTask] {
        let current = try followUpDrafts(scope: task.scope, now: task.createdAt)
        if current.contains(where: { $0.id == task.id }) { return current }
        guard current.count < FollowUpDraftTask.limit else { throw ProactiveError.invalidState }
        let tasks = [task] + current
        try saveFollowUpDrafts(tasks)
        return tasks
    }

    /// A recheck that races with editing, clearing, or cancellation cannot
    /// replace the newer revision or restore a removed draft.
    func updateFollowUpDraft(_ original: FollowUpDraftTask, result: FollowUpDraftTask.Result?, now: Date) throws -> [FollowUpDraftTask] {
        var current = try followUpDrafts(scope: original.scope, now: now)
        guard let index = current.firstIndex(of: original) else { return current }
        current[index].checkedAt = now
        current[index].result = result
        try saveFollowUpDrafts(current)
        return current
    }

    func removeFollowUpDraft(id: UUID, scope: String, now: Date) throws -> [FollowUpDraftTask] {
        let current = try followUpDrafts(scope: scope, now: now)
        let remaining = current.filter { $0.id != id }
        if remaining.count != current.count { try saveFollowUpDrafts(remaining) }
        return remaining
    }

    private func saveFollowUpDrafts(_ tasks: [FollowUpDraftTask]) throws {
        let previous = state.followUpDrafts
        state.followUpDrafts = tasks
        do { try persist() }
        catch { state.followUpDrafts = previous; throw error }
    }

    func clearProactiveContent() throws {
        try loadIfNeeded()
        generationID = nil
        state.briefings.removeAll()
        state.currentBriefingMissing = nil
        state.opportunities.removeAll()
        state.deliveries.removeAll()
        state.dailyContext = nil
        state.calendarPreparation = nil
        state.meetingTasks = nil
        state.followUpDrafts = nil
        state.urgentItems = nil
        state.urgentGeneratedAt = nil
        try persist()
    }

    /// User-confirmed recovery of this store only, including its preferences.
    func reset() throws {
        generationID = nil
        let empty = ProactiveStoredState()
        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try write(JSONEncoder().encode(empty), fileURL)
            state = empty; loaded = true
        } catch {
            state = ProactiveStoredState(); loaded = false
            throw ProactiveError.persistence
        }
    }

    private func rolledDailyContext(now: Date) -> DailyContextSnapshot? {
        guard let current = state.dailyContext else { return nil }
        var calendar = Calendar.current
        if let identifier = current.timeZoneIdentifier, let timeZone = TimeZone(identifier: identifier) { calendar.timeZone = timeZone }
        let today = calendar.startOfDay(for: now)
        guard !calendar.isDate(current.localDay, inSameDayAs: today) else { return current }
        let carried = current.entries.filter { entry in
            guard entry.state == .active || entry.state == .corrected else { return false }
            return (entry.effectiveUntil ?? entry.effectiveAt ?? .distantPast) >= today
        }
        let rolled = DailyContextSnapshot(
            localDay: today,
            generatedAt: now,
            entries: Array(carried.prefix(ProactiveLimits.dailyContextItems)),
            sourceLimitations: current.sourceLimitations,
            timeZoneIdentifier: current.timeZoneIdentifier
        )
        state.dailyContext = rolled
        return rolled
    }

    func deliveryCount() throws -> Int {
        try loadIfNeeded()
        return state.deliveries.count
    }

    func retainedCounts() throws -> (briefings: Int, opportunities: Int) {
        try loadIfNeeded()
        return (state.briefings.count, state.opportunities.count)
    }

    private func cleanup(now: Date, persistChanges: Bool) throws {
        let oldBriefingCount = state.briefings.count
        state.briefings.removeAll { now.timeIntervalSince($0.createdAt) > ProactiveLimits.briefingRetention }
        let oldOpportunityCount = state.opportunities.count
        let oldDeliveryCount = state.deliveries.count
        state.opportunities = state.opportunities.compactMap { value in
            var copy = value
            if copy.expiresAt <= now { copy.state = .expired }
            return copy.state == .expired || copy.createdAt < now.addingTimeInterval(-ProactiveLimits.opportunityRetention) ? nil : copy
        }
        state.deliveries.removeAll { $0.deliveredAt < now.addingTimeInterval(-ProactiveLimits.opportunityRetention) }
        if persistChanges && (oldBriefingCount != state.briefings.count || oldOpportunityCount != state.opportunities.count || oldDeliveryCount != state.deliveries.count) {
            try persist()
        }
    }

    private func loadIfNeeded() throws {
        guard !loaded else { return }
        loaded = true
        do {
            guard let data = try RecoverableJSONFile.read(from: fileURL, validate: { _ = try Self.decode($0) }) else { return }
            let decoded = try Self.decode(data)
            state = decoded
            state.preferences = state.preferences.validated()
        } catch {
            loaded = false
            throw ProactiveError.persistence
        }
    }

    private static func decode(_ data: Data) throws -> ProactiveStoredState {
            let decoded = try JSONDecoder().decode(ProactiveStoredState.self, from: data)
        try validatePrivacy(decoded, encoded: data)
            guard decoded.schemaVersion == 1,
                  decoded.briefings.count <= ProactiveLimits.storedBriefings,
                  decoded.briefings.allSatisfy({ briefing in
                      let updates = briefing.edition?.updates ?? []
                      return updates.count <= ProactiveLimits.briefingItems &&
                          (briefing.items + updates).allSatisfy { $0.sensitivity != .restricted }
                  }),
                  decoded.dailyContext?.entries.allSatisfy({ $0.sensitivity != .restricted }) ?? true,
                  decoded.opportunities.count <= ProactiveLimits.storedOpportunities,
                  decoded.deliveries.count <= ProactiveLimits.deliveryRecords,
                  Set(decoded.opportunities.map(\.key)).count == decoded.opportunities.count,
                  Set(decoded.briefings.map(\.id)).count == decoded.briefings.count,
                  Set(decoded.deliveries.map(\.key)).count == decoded.deliveries.count,
                  (decoded.dailyContext?.entries.count ?? 0) <= ProactiveLimits.dailyContextItems,
                  (decoded.meetingTasks?.count ?? 0) <= 12,
                  Set((decoded.meetingTasks ?? []).map(\.id)).count == (decoded.meetingTasks?.count ?? 0),
                  decoded.meetingRoutine?.isValid != false,
                  (decoded.queuedMeetingRoutineDays?.count ?? 0) <= 14,
                  (decoded.followUpDrafts?.count ?? 0) <= FollowUpDraftTask.limit,
                  Set((decoded.followUpDrafts ?? []).map(\.id)).count == (decoded.followUpDrafts?.count ?? 0),
                  TimeZone(identifier: decoded.preferences.timeZoneIdentifier) != nil else { throw ProactiveError.persistence }
            return decoded
    }

    private static func validatePrivacy(_ value: ProactiveStoredState, encoded: Data) throws {
        let privacy = PrivacyEngine()
        var priorFields = encoded
        if let drafts = value.followUpDrafts {
            // Provider IDs and machine timestamps can contain digit runs
            // that resemble personal identifiers. Validate the typed draft
            // records, then apply the existing guard to the other fields.
            guard drafts.allSatisfy(\.isValidForStorage) else { throw ProactiveError.persistence }
            var projected = value
            projected.followUpDrafts = nil
            priorFields = try JSONEncoder().encode(projected)
        }
        guard privacy.classify(String(decoding: priorFields, as: UTF8.self)).policy != .neverProcess else {
            throw ProactiveError.persistence
        }
    }

    private func persist() throws {
        do {
            let directory = fileURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(state)
            try Self.validatePrivacy(state, encoded: data)
            guard state.briefings.flatMap(\.items).allSatisfy({ $0.sensitivity != .restricted }),
                  state.dailyContext?.entries.allSatisfy({ $0.sensitivity != .restricted }) ?? true else { throw ProactiveError.persistence }
            try write(data, fileURL)
        } catch {
            // A failed disk commit must never be observable as verified state.
            state = ProactiveStoredState(); loaded = false; generationID = nil
            throw ProactiveError.persistence
        }
    }
}
