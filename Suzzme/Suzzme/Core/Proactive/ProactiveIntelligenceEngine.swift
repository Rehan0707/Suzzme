import Foundation
import CryptoKit

actor ProactiveIntelligenceEngine {
    private let store: ProactiveIntelligenceStore
    private let information: InformationEngine?
    private let memoryStore: LongTermMemoryStore?
    private let contextEngine: ContextEngine
    private let privacy: PrivacyEngine
    private var preparationRevision: UInt64 = 0
    private var meetingPreparationRevision: UInt64 = 0

    init(
        store: ProactiveIntelligenceStore,
        information: InformationEngine? = nil,
        memoryStore: LongTermMemoryStore? = nil,
        contextEngine: ContextEngine = ContextEngine(),
        privacy: PrivacyEngine = PrivacyEngine()
    ) {
        self.store = store
        self.information = information
        self.memoryStore = memoryStore
        self.contextEngine = contextEngine
        self.privacy = privacy
    }

    func preferences() async throws -> ProactivePreferences {
        try await store.preferences()
    }

    func canInterrupt(candidateID: String, now: Date) async throws -> Bool {
        try await store.canInterrupt(key: candidateID, now: now)
    }

    func enqueueMeetingTask(id: UUID, target: MeetingPreparationTask.Target, now: Date = .now, calendar: Calendar = .current) async throws -> MeetingPreparationTask {
        guard let day = calendar.dateInterval(of: .day, for: now) else { throw ProactiveError.invalidState }
        return try await store.enqueueMeetingTask(.init(id: id, target: target, createdAt: now, expiresAt: day.end))
    }

    func cancelMeetingTask(id: UUID, now: Date = .now) async throws -> [MeetingPreparationTask] {
        try await store.cancelMeetingTask(id: id, now: now)
    }

    func meetingRoutine() async throws -> (MeetingPreparationRoutine, Set<String>) {
        try await store.meetingRoutine()
    }

    func saveMeetingRoutine(_ routine: MeetingPreparationRoutine) async throws {
        try await store.saveMeetingRoutine(routine)
    }

    func queueScheduledMeeting(routine: MeetingPreparationRoutine, day: String, expiresAt: Date, now: Date) async throws -> Bool {
        try await store.queueScheduledMeeting(routine: routine, day: day, expiresAt: expiresAt, now: now)
    }

    func prepareMeetingTasks(source: CalendarContextSource, now: Date = .now, calendar: Calendar = .current) async throws -> [MeetingPreparationTask] {
        meetingPreparationRevision &+= 1
        let owner = meetingPreparationRevision
        let tasks = try await store.meetingTasks(now: now)
        guard !tasks.isEmpty else { return [] }
        guard let day = calendar.dateInterval(of: .day, for: now),
              let read = try? await source.preparationSnapshot(in: day), CalendarContextSource.status == .authorized else {
            try Task.checkCancellation()
            guard owner == meetingPreparationRevision else { throw CancellationError() }
            return try await store.retireMeetingResults(now: now)
        }
        try Task.checkCancellation()
        guard owner == meetingPreparationRevision else { throw CancellationError() }
        let events = Self.prepareCalendar(items: read.items, complete: read.complete, now: now, calendar: calendar,
                                          briefLimit: read.items.count)?.briefs ?? []
        let results = Dictionary(uniqueKeysWithValues: tasks.map {
            ($0.id, $0.match(in: events, complete: read.complete, calendar: calendar))
        })
        return try await store.resolveMeetingTasks(results, now: now)
    }

    func updatePreferences(_ value: ProactivePreferences) async throws {
        try await store.updatePreferences(value)
    }

    func applySettings(_ plan: SuzzmeSettingsPlan, authorization: SuzzmeSettingsAuthorization) async throws {
        try await store.applySettings(plan, authorization: authorization)
    }

    func cancel(respectingTaskCancellation: Bool = false) async {
        guard !respectingTaskCancellation || !Task.isCancelled else { return }
        preparationRevision &+= 1
        await store.cancelGeneration(respectingTaskCancellation: respectingTaskCancellation)
    }

    func current(now: Date = .now) async throws -> ProactiveSnapshot {
        let cached = try await revalidateWatchedContent(try await store.current(now: now), now: now)
        if let information, let briefing = cached.briefing {
            let evidence = Set(briefing.sourceEvidence + (briefing.edition?.updates.compactMap { $0.sourceEvidence.first } ?? []))
            for source in [InformationSourceID.calendar, .reminders] where evidence.contains(source.rawValue) {
                guard try await information.isEnabled(source, now: now), await information.isAuthorized(source) else {
                    return .init(generatedAt: now, briefing: nil, opportunities: [], timeCriticalItems: [], dailyContext: nil)
                }
            }
        }
        if let briefing = cached.briefing, let edition = briefing.edition, let information {
            var references: [InformationSourceID: Set<String>] = [:]
            for item in briefing.items + edition.updates {
                guard let raw = item.sourceEvidence.first, let id = InformationSourceID(rawValue: raw) else { continue }
                if id == .calendar || id == .reminders { continue }
                if let reference = item.sourceReference {
                    references[id, default: []].insert(reference)
                }
            }
            // Local message windows rotate. A saved edition must still use the
            // selected account and chats, even after live rows age out.
            for entry in cached.dailyContext?.entries ?? [] {
                guard let id = InformationSourceID(rawValue: entry.source),
                      [.connectedApps, .gmail, .whatsapp, .mail, .notes, .messages, .granola].contains(id) else { continue }
                references[id, default: []].insert(entry.sourceReference)
            }
            guard try await information.permitsEdition(references, now: now) else {
                return .init(generatedAt: now, briefing: nil, opportunities: [], timeCriticalItems: [], dailyContext: nil)
            }
            return cached
        }
        let protectedSources: [InformationSourceID] = [.connectedApps, .gmail, .whatsapp, .mail, .notes, .messages]
        let entries = Dictionary(grouping: cached.dailyContext?.entries ?? [], by: \.source)
        for source in protectedSources {
            let references = Set((entries[source.rawValue] ?? []).map(\.sourceReference))
            guard !references.isEmpty else { continue }
            let permitted = Set((try await information?.retrieve(.init(sources: [source]), now: now) ?? []).map(\.externalID))
            if !references.isSubset(of: permitted) {
                // Withhold content while access cannot be revalidated. A
                // temporary source failure must not erase saved daily history.
                return .init(generatedAt: now, briefing: nil, opportunities: [], timeCriticalItems: [], dailyContext: nil)
            }
        }
        return cached
    }

    func savedBriefings(now: Date = .now) async throws -> [ProactiveBriefing] {
        let saved = try await store.savedBriefings(now: now)
        var result: [ProactiveBriefing] = []
        let enabled = Set(try await information?.health(now: now).filter(\.enabled).map(\.source) ?? [])
        for var briefing in saved {
            // History shows only the delivered window. Live activity belongs
            // to the current screen and has its own access checks.
            briefing.edition?.updates = []
            var allowed = true
            for source in [InformationSourceID.calendar, .reminders] where briefing.sourceEvidence.contains(source.rawValue) {
                guard enabled.contains(source), await information?.isAuthorized(source) == true else { allowed = false; break }
            }
            guard allowed else { continue }
            let snapshot = ProactiveSnapshot(generatedAt: briefing.createdAt, briefing: briefing, opportunities: [], timeCriticalItems: [], dailyContext: nil)
            guard try await revalidateWatchedContent(snapshot, now: now).briefing != nil else { continue }
            let protectedItems = briefing.items.filter { item in
                !Set(item.sourceEvidence).isDisjoint(with: ["gmail", "whatsapp", "connectedApps", "mail", "notes", "messages", "granola"])
            }
            let events = try await information?.retrieveHistorical(.init(sources: [.connectedApps, .gmail, .whatsapp, .mail, .notes, .messages, .granola], limit: InformationLimits.records), asOf: briefing.createdAt, now: now) ?? []
            let permitted = Set(events.map(\.fingerprint))
            guard protectedItems.allSatisfy({ permitted.contains($0.candidateID) }) else { continue }
            result.append(briefing)
        }
        return result
    }

    private func revalidateWatchedContent(_ cached: ProactiveSnapshot, now: Date) async throws -> ProactiveSnapshot {
        func withheld() -> ProactiveSnapshot {
            // Derived content can be rebuilt. Preserve saved JSON, preferences,
            // delivery history and dismissed items; reading never resets them.
            .init(generatedAt: now, briefing: nil, opportunities: [], timeCriticalItems: [], dailyContext: nil)
        }
        if let briefing = cached.briefing {
            if briefing.sourceEvidence.contains("watchedWeb") {
                guard let references = briefing.watchedSourceReferences, !references.isEmpty else { return withheld() }
            }
            if let references = briefing.watchedSourceReferences,
               references.count > ProactiveLimits.briefingItems || !references.allSatisfy(\.isValid) { return withheld() }
        }
        // Legacy opportunities have opaque keys and no reliable source marker.
        // Withhold those artifacts until a fresh generation supplies provenance.
        let opportunities = cached.opportunities.filter { $0.watchedSourceReferences != nil }
        guard opportunities.allSatisfy({ opportunity in
            let references = opportunity.watchedSourceReferences ?? []
            return references.count <= 2 && references.allSatisfy(\.isValid)
        }) else { return withheld() }
        let contextReferences = (cached.dailyContext?.entries ?? []).filter { $0.source == "watchedWeb" }.map {
            ProactiveWatchedReference(externalID: $0.sourceReference, fingerprint: $0.id)
        }
        let references = Set((cached.briefing?.watchedSourceReferences ?? [])
            + opportunities.flatMap { $0.watchedSourceReferences ?? [] } + contextReferences)
        guard references.count <= ProactiveLimits.dailyContextItems + ProactiveLimits.briefingItems + 2 * ProactiveLimits.opportunities,
              references.allSatisfy(\.isValid) else { return withheld() }
        if !references.isEmpty {
            let events = try await information?.retrieve(.init(sources: [.watchedWeb], limit: InformationLimits.records), now: now) ?? []
            try Task.checkCancellation()
            let permitted = Set(events.map { ProactiveWatchedReference(externalID: $0.externalID, fingerprint: $0.fingerprint) })
            guard references.isSubset(of: permitted) else { return withheld() }
        }
        guard opportunities.count != cached.opportunities.count else { return cached }
        return .init(generatedAt: cached.generatedAt, briefing: cached.briefing, opportunities: opportunities,
                     timeCriticalItems: cached.timeCriticalItems, dailyContext: cached.dailyContext,
                     calendarPreparation: cached.calendarPreparation)
    }

    func prepare(
        from sources: [any ContextSource],
        now: Date = .now,
        calendar: Calendar = .current,
        profileName: String? = nil,
        summaryCutoff: Date? = nil,
        informationSources: Set<InformationSourceID>? = nil,
        agendaDay: DateInterval? = nil,
        edition: ScheduledSummaryEdition? = nil
    ) async throws -> ProactiveSnapshot {
        if agendaDay == nil { preparationRevision &+= 1 }
        let owner = preparationRevision
        let effectiveCutoff = summaryCutoff
        // EventKit access for direct requests is independent of Daily Summary consent.
        var permittedSources = informationSources
        if agendaDay == nil, let information, let informationSources {
            for source in [InformationSourceID.calendar, .reminders] where informationSources.contains(source) {
                if try await !information.isEnabled(source, now: now) { permittedSources?.remove(source) }
            }
        }
        let liveSources = if let informationSources = permittedSources {
            sources.filter { source in
                source.identifier == SuzzmeItemContextSource.sourceIdentifier
                    || informationSources.contains { $0.rawValue == source.identifier }
            }
        } else { sources }
        async let informationResult = informationInput(now: now, sources: informationSources, cutoff: effectiveCutoff)
        async let liveResult = liveInput(from: liveSources, now: now, calendar: calendar, cutoff: effectiveCutoff)
        async let memoryResult = memoryInput(now: now)
        async let calendarResult = calendarPreparation(from: liveSources, now: now, calendar: calendar)
        let (informationValues, liveValues, memories, preparedCalendar) = try await (informationResult, liveResult, memoryResult, calendarResult)
        try Task.checkCancellation()
        guard agendaDay != nil || owner == preparationRevision else { throw CancellationError() }
        let hasLiveReminders = liveSources.contains { $0.identifier == "reminders" }
            && !liveValues.limitations.contains { $0.source == "reminders" }
        // Current open-work selection is authoritative over cached reminders.
        // Keep information-only operation when live access is unavailable.
        let liveCalendarReferences = Set(liveValues.candidates.filter { $0.source == "calendar" }.map(\.sourceReference))
        let cached = informationValues.candidates.filter {
            (!hasLiveReminders || $0.source != "reminders")
                && ($0.source != "calendar" || !liveCalendarReferences.contains($0.sourceReference))
        }
        let live = liveValues.candidates.map { current in
            // Keep a reported change only when the live event still agrees with
            // it. A fresh event moved earlier must replace the old later time.
            guard current.source == "calendar",
                  let verifiedChange = informationValues.candidates.first(where: {
                      $0.source == "calendar" && $0.sourceReference == current.sourceReference
                          && $0.kind == .scheduleChange && $0.title == current.title
                          && Self.sameNativeTime($0.effectiveAt, current.effectiveAt)
                          && Self.sameNativeTime($0.effectiveUntil, current.effectiveUntil)
                          && $0.sourceHealthy && !$0.isCompleted
                          && ($0.freshness == .current || $0.freshness == .future)
                  }) else { return current }
            return verifiedChange
        }
        let candidates = (cached + live).filter { candidate in
            guard let agendaDay, let effective = candidate.effectiveAt else { return true }
            return effective < agendaDay.end
        }
        let input = ProactiveInput(
            candidates: candidates,
            memories: memories,
            healthLimitations: informationValues.limitations + liveValues.limitations,
            generatedAt: now
        )
        return try await prepare(input: input, now: now, calendar: calendar, profileName: profileName,
                                 summaryCutoff: summaryCutoff, calendarPreparation: preparedCalendar, savesBriefing: agendaDay == nil, edition: edition)
    }

    func prepare(input: ProactiveInput, now: Date? = nil, calendar: Calendar = .current, profileName: String? = nil, summaryCutoff: Date? = nil,
                 calendarPreparation: CalendarPreparation? = nil, savesBriefing: Bool = true, edition: ScheduledSummaryEdition? = nil) async throws -> ProactiveSnapshot {
        if savesBriefing { preparationRevision &+= 1 }
        let owner = preparationRevision
        let reference = now ?? input.generatedAt
        let cutoff = min(summaryCutoff ?? reference, reference)
        let enforceCutoff = summaryCutoff != nil
        let generation: UUID?
        let preferences: ProactivePreferences
        if savesBriefing {
            (generation, preferences) = try await store.beginGeneration()
            guard owner == preparationRevision else { throw CancellationError() }
            guard preferences.dailyBriefingEnabled || preferences.timeCriticalEnabled || preferences.preparedAssistanceEnabled else {
                await store.cancelGeneration()
                throw ProactiveError.disabled
            }
        } else {
            generation = nil
            preferences = try await store.preferences()
        }
        try Task.checkCancellation()
        let nextBriefing = Self.nextBriefing(after: reference, preferences: preferences, calendar: calendar)
        let candidates = Self.consolidate(input.candidates, privacy: privacy, now: reference)
        var evaluated: [(ProactiveCandidate, RelevanceDecision, TemporalUsefulness, ProactiveDeliveryClassification)] = []
        for candidate in candidates {
            let relevance = Self.relevance(for: candidate, memories: input.memories, now: reference)
            let temporal = Self.temporalUsefulness(for: candidate, now: reference, nextBriefing: nextBriefing, calendar: calendar)
            let delivery = try await classification(
                candidate: candidate,
                relevance: relevance,
                temporal: temporal,
                preferences: preferences,
                now: reference
            )
            evaluated.append((candidate, relevance, temporal, delivery))
        }
        try Task.checkCancellation()
        var briefing = (preferences.dailyBriefingEnabled || !savesBriefing)
            ? Self.makeBriefing(from: evaluated, input: input, now: reference, nextBriefing: nextBriefing, profileName: profileName, calendar: calendar, cutoff: cutoff, enforceCutoff: enforceCutoff)
            : nil
        if savesBriefing, enforceCutoff, var fresh = briefing {
            let prior = try await store.current(now: reference).briefing
            if let prior, let saved = prior.edition, reference < saved.nextDelivery,
               edition == nil || edition?.key == saved.key {
                if let edition {
                    fresh = Self.recover(prior, with: fresh, checks: edition.checks, profileName: profileName, calendar: calendar)
                } else {
                    fresh = prior
                }
            } else if let edition {
                fresh.edition = edition
            }
            if var active = fresh.edition {
                let newer = evaluated.filter { (Self.briefingTimestamp($0.0) ?? .distantPast) > fresh.informationCutoff }
                let changes = Self.makeBriefing(from: newer, input: input, now: reference, nextBriefing: nextBriefing,
                    profileName: profileName, calendar: calendar, cutoff: reference, enforceCutoff: true)?.items ?? []
                var seen = Set(fresh.items.map(\.candidateID))
                var updateKeys = Set<String>()
                active.updates = Array((changes + active.updates).filter { item in
                    guard seen.insert(item.candidateID).inserted else { return false }
                    let key = (item.sourceEvidence.first ?? "") + "|" + (item.sourceReference ?? item.candidateID)
                    return updateKeys.insert(key).inserted
                }.prefix(ProactiveLimits.briefingItems))
                fresh.edition = active
            }
            briefing = fresh
        }
        let opportunities = Self.makeOpportunities(
            from: evaluated,
            memories: input.memories,
            preferences: preferences,
            now: reference
        )
        let timeCritical = Self.urgentItems(from: evaluated)
        let dailyContext = Self.makeDailyContext(
            from: evaluated,
            limitations: input.healthLimitations,
            now: reference,
            calendar: calendar,
            cutoff: enforceCutoff ? cutoff : nil
        )
        let snapshot = ProactiveSnapshot(
            generatedAt: reference,
            briefing: briefing,
            opportunities: opportunities,
            timeCriticalItems: timeCritical,
            dailyContext: dailyContext,
            calendarPreparation: preferences.preparedAssistanceEnabled ? calendarPreparation : nil
        )
        try Task.checkCancellation()
        guard let generation else { return snapshot }
        guard owner == preparationRevision else { throw CancellationError() }
        try await store.commit(snapshot, generation: generation, now: reference)
        let current: ProactiveSnapshot
        if briefing?.edition != nil { current = try await self.current(now: reference) }
        else { current = try await revalidateWatchedContent(try await store.current(now: reference), now: reference) }
        guard owner == preparationRevision else { throw CancellationError() }
        return current
    }

    func dismissOpportunity(id: UUID) async throws {
        try await store.dismissOpportunity(id: id)
    }

    func markDelivered(candidateID: String, at date: Date = .now) async throws {
        try await store.markDelivered(key: candidateID, at: date)
    }

    func markBriefingDelivered(id: UUID, partial: Bool) async throws {
        try await store.markBriefingDelivered(id: id, partial: partial)
    }

    func reset() async throws {
        preparationRevision &+= 1
        try await store.reset()
    }

    func clearProactiveContent() async throws {
        preparationRevision &+= 1
        try await store.clearProactiveContent()
    }

    private func informationInput(now: Date, sources: Set<InformationSourceID>?, cutoff: Date?) async throws -> (candidates: [ProactiveCandidate], limitations: [ProactiveHealthLimitation]) {
        guard let information else { return ([], []) }
        let events: [InformationEvent]
        let health: [InformationHealth]
        do {
            if let sources {
                var collected: [InformationEvent] = []
                for source in InformationSourceID.allCases where sources.contains(source) {
                    collected += try await information.retrieve(
                        .init(sources: [source], limit: ProactiveLimits.informationCandidates), now: now)
                }
                events = collected
            } else {
                events = try await information.retrieve(.init(limit: ProactiveLimits.informationCandidates), now: now)
            }
            health = try await information.health(now: now)
        } catch {
            return ([], [.init(source: "information", message: "Recent source information could not be checked. This summary may be incomplete.")])
        }
        let healthy = Dictionary(uniqueKeysWithValues: health.map { ($0.source, $0.state == .healthy) })
        // Local WhatsApp observations are versioned by the newest message row
        // in each chat. Prefer that version within the requested time window.
        var latestChatRows: [String: Int64] = [:]
        func chatRow(_ event: InformationEvent) -> (chat: String, row: Int64)? {
            guard event.source == .whatsapp, !event.entities.contains("announcement") else { return nil }
            let parts = event.externalID.split(separator: ":")
            guard parts.count >= 3, (parts[0] == "chat" || parts[0] == "chat12"), let row = Int64(parts[2]) else { return nil }
            return (String(parts[1]), row)
        }
        let eligible = events.filter { event in
            guard event.source == .whatsapp, let cutoff else { return true }
            return event.sourceUpdatedAt <= cutoff
        }
        for event in eligible {
            if let (chat, row) = chatRow(event) { latestChatRows[chat] = max(latestChatRows[chat, default: 0], row) }
        }
        let latest = eligible.filter { event in
            if event.source == .whatsapp && event.entities.contains("announcement-source-row") { return false }
            guard let (chat, row) = chatRow(event) else { return true }
            return latestChatRows[chat] == row
        }
        let ranked: [InformationEvent]
        if sources != nil {
            let grouped = Dictionary(grouping: latest, by: \.source)
            let batches = InformationSourceID.allCases.compactMap { grouped[$0] }
            var mixed: [InformationEvent] = []
            for index in 0..<(batches.map(\.count).max() ?? 0) {
                for batch in batches where batch.indices.contains(index) {
                    mixed.append(batch[index])
                }
                if mixed.count >= ProactiveLimits.informationCandidates { break }
            }
            ranked = Array(mixed.prefix(ProactiveLimits.informationCandidates))
        } else {
            ranked = latest
        }
        let candidates = ranked.map {
            Self.candidate(from: $0, sourceHealthy: healthy[$0.source] == true, now: now)
        }
        let limitations = health.compactMap { value -> ProactiveHealthLimitation? in
            if let sources {
                guard sources.contains(value.source) else { return nil }
            }
            guard value.enabled, value.state != .healthy || value.limited else { return nil }
            if sources == nil, value.source == .gmail && value.state == .permissionRequired {
                // If Gmail has not been connected yet, do not mark the briefing as incomplete
                return nil
            }
            if value.state == .healthy && value.limited {
                return .init(source: value.source.rawValue, message: "Some updates from \(value.source.title) could not be processed in this check.")
            }
            return .init(source: value.source.rawValue, message: "I couldn’t check your \(value.source.title.lowercased()), so this briefing may be incomplete.")
        }
        return (candidates, limitations)
    }

    private func liveInput(from sources: [any ContextSource], now: Date, calendar: Calendar, cutoff: Date?) async throws -> (candidates: [ProactiveCandidate], limitations: [ProactiveHealthLimitation]) {
        guard !sources.isEmpty else { return ([], []) }
        let startOfToday = calendar.startOfDay(for: now)
        // Keep future agenda and urgent items, but avoid consuming the live
        // event limit on the week preceding a scheduled summary.
        let start = cutoff.map { min(now, $0).addingTimeInterval(-InformationSourceID.summaryLookback) }
            ?? calendar.date(byAdding: .day, value: -7, to: startOfToday) ?? now.addingTimeInterval(-7 * 86_400)
        let end = calendar.date(byAdding: .day, value: 2, to: startOfToday) ?? now.addingTimeInterval(2 * 86_400)
        let query = SuzzmeContextQuery(sources: [.calendar, .reminders], dateRange: DateInterval(start: start, end: end), limit: ProactiveLimits.liveContextCandidates)
        let result = try await contextEngine.collectWithHealth(from: sources, request: .init(referenceDate: now, query: query))
        let limitations = result.unavailableSources.map { id in
            ProactiveHealthLimitation(source: id, message: "A live source could not be checked. This summary may be incomplete.")
        }
        return (result.items.prefix(ProactiveLimits.liveContextCandidates).map { Self.candidate(from: $0, now: now) }, limitations)
    }

    private func calendarPreparation(from sources: [any ContextSource], now: Date, calendar: Calendar) async -> CalendarPreparation? {
        guard (try? await store.preferences().preparedAssistanceEnabled) == true,
              let source = sources.first(where: { $0.identifier == "calendar" }) as? CalendarContextSource,
              let day = calendar.dateInterval(of: .day, for: now),
              let read = try? await source.preparationSnapshot(in: day) else { return nil }
        return Self.prepareCalendar(items: read.items, complete: read.complete, now: now, calendar: calendar)
    }

    private struct CalendarEntry {
        let item: SuzzmeContextItem
        let interval: DateInterval
        let event: CalendarPreparation.Event?

        var blocksTime: Bool { item.metadata["free"] != "true" }
        var isTimed: Bool { item.metadata["allDay"] == "false" }
        var canMove: Bool {
            item.metadata["writable"] == "true" && item.metadata["recurring"] == "false"
                && item.metadata["attendees"] == "false" && item.metadata["fingerprint"]?.isEmpty == false
        }
    }

    static func prepareCalendar(items: [SuzzmeContextItem], complete: Bool, now: Date, calendar: Calendar,
                                briefLimit: Int = 2) -> CalendarPreparation? {
        let privacy = PrivacyEngine()
        let events = items.compactMap { item -> CalendarEntry? in
            guard item.metadata["source"] == "calendar",
                  let start = date(item.metadata["start"]), let end = date(item.metadata["end"]), end > start, end > now else { return nil }
            let interval = DateInterval(start: start, end: end)
            let title = item.metadata["title"] ?? item.content
            let calendarName = item.metadata["calendar"] ?? ""
            let location = item.metadata["location"].flatMap { $0.isEmpty ? nil : $0 }
            let attendees = Array(item.entities.prefix(8)).map { String($0.prefix(120)) }
            let displayText = [title, calendarName, location ?? ""] + attendees
            guard !title.isEmpty, privacy.classify(displayText.joined(separator: " ")).policy != .neverProcess else {
                // Private or unusable events still occupy time.
                return .init(item: item, interval: interval, event: nil)
            }
            let identity = item.metadata["informationIdentifier"].flatMap { $0.isEmpty ? nil : $0 } ?? item.sourceIdentifier
            let id = stableUUID(identity + "|" + (item.metadata["fingerprint"] ?? "")).uuidString
            let agenda = item.metadata["preparationNotes"].map { notes in
                Array(notes.split(whereSeparator: \.isNewline).compactMap { line -> String? in
                    let line = line.trimmingCharacters(in: .whitespaces)
                    let fields = ["agenda:", "prep:", "preparation:"]
                    guard let prefix = fields.first(where: { line.lowercased().hasPrefix($0) }) else { return nil }
                    let point = line.dropFirst(prefix.count).trimmingCharacters(in: .whitespaces)
                    guard !point.isEmpty, point.count <= 180,
                          privacy.classify(point).policy != .neverProcess else { return nil }
                    return point
                }.prefix(3))
            }
            let event = CalendarPreparation.Event(id: id, title: String(title.prefix(240)),
                calendarName: String(calendarName.prefix(120)), interval: interval,
                location: location.map { String($0.prefix(240)) }, attendees: attendees, agenda: agenda)
            return .init(item: item, interval: interval, event: event)
        }.sorted { ($0.interval.start, $0.item.sourceIdentifier) < ($1.interval.start, $1.item.sourceIdentifier) }

        let timed = events.filter { $0.isTimed && $0.event != nil }
        var seen = Set<String>()
        let distinct = timed.filter { value in
            let identity = value.item.metadata["icalUID"].flatMap { $0.isEmpty ? nil : $0 } ?? value.item.sourceIdentifier
            return seen.insert("\(identity)|\(value.interval.start.timeIntervalSince1970)|\(value.interval.end.timeIntervalSince1970)").inserted
        }
        let briefs = Array(distinct.filter { $0.interval.start > now }.compactMap(\.event).prefix(briefLimit))
        let busy = distinct.filter(\.blocksTime)
        var conflict: CalendarPreparation.Conflict?
        for (first, next) in zip(busy, busy.dropFirst()) where next.interval.start < first.interval.end {
            guard let firstEvent = first.event, let nextEvent = next.event else { continue }
            let movable = [next, first].first { $0.interval.start > now && $0.canMove }
            let move: CalendarPreparation.Move?
            if complete, let movable, let event = movable.event, let fingerprint = movable.item.metadata["fingerprint"] {
                let occupied = events.filter {
                    $0.blocksTime && $0.event?.id != event.id
                }.map(\.interval)
                let options = calendarOptions(for: event.interval, occupied: occupied, now: now, calendar: calendar)
                move = options.isEmpty ? nil : .init(event: event, eventIdentifier: movable.item.sourceIdentifier,
                                                      fingerprint: fingerprint, options: options)
            } else {
                move = nil
            }
            conflict = .init(events: [firstEvent, nextEvent], move: move)
            break
        }
        return CalendarPreparation(checkedAt: now, timeZoneIdentifier: calendar.timeZone.identifier, briefs: briefs,
                                   conflict: conflict, complete: complete).current(at: now)
    }

    private static func calendarOptions(for event: DateInterval, occupied: [DateInterval], now: Date, calendar: Calendar) -> [DateInterval] {
        guard let start = calendar.date(bySettingHour: 9, minute: 0, second: 0, of: now),
              let end = calendar.date(bySettingHour: 18, minute: 0, second: 0, of: now) else { return [] }
        let earliest = now.addingTimeInterval(15 * 60)
        var options: [DateInterval] = []
        var cursor = start
        while cursor.addingTimeInterval(event.duration) <= end, options.count < 2 {
            let candidate = DateInterval(start: cursor, duration: event.duration)
            if cursor >= earliest, !occupied.contains(where: { cursor < $0.end && $0.start < candidate.end }) {
                options.append(candidate)
                cursor = candidate.end
            } else {
                cursor = cursor.addingTimeInterval(15 * 60)
            }
        }
        return options
    }

    private func memoryInput(now: Date) async throws -> [SuzzmeMemoryRecord] {
        guard let memoryStore else { return [] }
        return Array(try await memoryStore.memories(limit: ProactiveLimits.memoryEvidence, now: now).prefix(ProactiveLimits.memoryEvidence))
    }

    private func classification(
        candidate: ProactiveCandidate,
        relevance: RelevanceDecision,
        temporal: TemporalUsefulness,
        preferences: ProactivePreferences,
        now: Date
    ) async throws -> ProactiveDeliveryClassification {
        guard relevance.relevance != .irrelevant,
              candidate.sourceHealthy,
              !candidate.isCompleted,
              candidate.freshness == .current || candidate.freshness == .future,
              temporal != .obsolete else { return .ignore }
        let materiallyTimeSensitive = [.deadline, .reminder, .scheduleChange, .cancellation].contains(candidate.kind)
        let deliveryAvailable = try await store.canDeliver(key: candidate.id, now: now)
        let mayInterrupt = preferences.timeCriticalEnabled
            && materiallyTimeSensitive
            && relevance.evidence.count >= 2
            && (temporal == .immediate || temporal == .beforeNextBriefing)
            && deliveryAvailable
        return mayInterrupt ? .timeCritical : .brief
    }

    static func nextBriefing(after now: Date, preferences: ProactivePreferences, calendar base: Calendar = .current) -> Date {
        let preferences = preferences.validated()
        var calendar = base
        calendar.timeZone = TimeZone(identifier: preferences.timeZoneIdentifier) ?? base.timeZone
        let components = DateComponents(hour: preferences.briefingHour, minute: preferences.briefingMinute)
        return calendar.nextDate(
            after: now,
            matching: components,
            matchingPolicy: .nextTime,
            repeatedTimePolicy: .first,
            direction: .forward
        ) ?? now.addingTimeInterval(86_400)
    }

    static func makeDailyContext(
        from evaluated: [(ProactiveCandidate, RelevanceDecision, TemporalUsefulness, ProactiveDeliveryClassification)],
        limitations: [ProactiveHealthLimitation],
        now: Date,
        calendar: Calendar,
        cutoff: Date? = nil
    ) -> DailyContextSnapshot {
        let enforceCutoff = cutoff != nil
        let cutoff = min(cutoff ?? now, now)
        let past12Hours = cutoff.addingTimeInterval(-12 * 3600)
        let day = calendar.startOfDay(for: cutoff)
        let end = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: cutoff)) ?? cutoff.addingTimeInterval(86_400)
        let entries = evaluated
            .filter { candidate, relevance, temporal, _ in
                if !enforceCutoff {
                    guard candidate.freshness != .expired else { return false }
                    let effective = candidate.effectiveAt ?? now
                    let withinToday = effective >= min(day, past12Hours) && effective < end
                    if candidate.isCompleted { return withinToday }
                    guard temporal != .obsolete else { return false }
                    return withinToday || (effective >= end && [.deadline, .reminder, .commitment, .schedule].contains(candidate.kind)) || relevance.relevance != .irrelevant
                }
                if candidate.isCompleted {
                    guard candidate.sourceUpdatedAt.map({ $0 <= cutoff }) ?? true else { return false }
                    return candidate.effectiveAt.map { $0 >= past12Hours && $0 <= cutoff } ?? false
                }
                guard temporal != .obsolete || isCalendarOccurrence(candidate) else { return false }
                return belongsToDailyBriefing(candidate, relevance: relevance, now: cutoff)
            }
            .sorted { lhs, rhs in
                func priority(_ candidate: ProactiveCandidate) -> Int {
                    if candidate.kind == .cancellation { return 0 }
                    if candidate.kind == .scheduleChange { return 1 }
                    if [.deadline, .reminder, .commitment].contains(candidate.kind) { return 2 }
                    if candidate.isCompleted { return 3 }
                    return candidate.kind == .schedule ? 4 : 5
                }
                let leftPriority = priority(lhs.0), rightPriority = priority(rhs.0)
                if leftPriority != rightPriority { return leftPriority < rightPriority }
                let left = lhs.0.effectiveAt ?? .distantFuture
                let right = rhs.0.effectiveAt ?? .distantFuture
                if left != right { return left < right }
                return lhs.0.id < rhs.0.id
            }
            .prefix(ProactiveLimits.dailyContextItems)
            .map { candidate, relevance, _, _ in
                let state: DailyContextEntryState = if candidate.isCompleted { .completed }
                else if candidate.kind == .cancellation { .cancelled }
                else if candidate.freshness == .superseded { .superseded }
                else if candidate.kind == .scheduleChange { .corrected }
                else { .active }
                return DailyContextEntry(
                    id: candidate.id,
                    kind: candidate.kind,
                    title: candidate.title,
                    summary: candidate.summary,
                    source: candidate.source,
                    sourceReference: candidate.sourceReference,
                    effectiveAt: candidate.effectiveAt,
                    effectiveUntil: candidate.effectiveUntil,
                    entities: Array(candidate.entities.prefix(5)),
                    sensitivity: candidate.sensitivity,
                    freshness: candidate.freshness,
                    state: state,
                    confidence: candidate.confidence,
                    mayBeDurableCandidate: relevance.relevance == .strong
                        && candidate.confidence >= 0.8
                        && candidate.sensitivity != .restricted
                        && [.commitment, .deadline].contains(candidate.kind),
                    isAllDay: candidate.isAllDay
                )
            }
        return .init(
            localDay: day,
            generatedAt: now,
            entries: Array(entries),
            sourceLimitations: Array(limitations.prefix(ProactiveLimits.dailyContextLimitations).map(\.message)),
            timeZoneIdentifier: calendar.timeZone.identifier
        )
    }

    private static func isCalendarOccurrence(_ candidate: ProactiveCandidate) -> Bool {
        guard candidate.kind == .schedule || candidate.kind == .scheduleChange else { return false }
        return candidate.source == "calendar"
            || (candidate.source == "connectedApps" && candidate.entities.contains("googleCalendar"))
    }

    // A meeting can be booked months before it happens. Other connected-app
    // updates, including cancellations, belong to the time of the change.
    private static func briefingTimestamp(_ candidate: ProactiveCandidate) -> Date? {
        if isCalendarOccurrence(candidate) { return candidate.effectiveAt }
        if candidate.source == "calendar", candidate.kind == .cancellation { return candidate.sourceUpdatedAt }
        // Undated work can be new without having a deadline. Preserve nil for display.
        if candidate.source == "reminders" { return candidate.effectiveAt ?? candidate.sourceUpdatedAt }
        let isUpdate = ["gmail", "mail", "whatsapp", "messages", "notes", "connectedApps", "localKnowledge"].contains(candidate.source)
        return isUpdate ? candidate.sourceUpdatedAt ?? candidate.effectiveAt : candidate.effectiveAt
    }

    private static func belongsToDailyBriefing(_ candidate: ProactiveCandidate,
        relevance: RelevanceDecision, now: Date, calendar: Calendar = .current) -> Bool {
        if candidate.entities.contains("unknown-change-time") { return false }
        let start = now.addingTimeInterval(-InformationSourceID.summaryLookback)
        guard let timestamp = briefingTimestamp(candidate), (start...now).contains(timestamp), candidate.sourceHealthy,
              candidate.sourceUpdatedAt.map({ $0 <= now }) ?? true else { return false }
        if isEmailSource(candidate.source), InformationSummaryPresentation.isLowPriorityMail(candidate.title) { return false }
        return relevance.relevance != .irrelevant ||
            [.schedule, .scheduleChange, .cancellation, .deadline, .reminder, .commitment].contains(candidate.kind)
    }

    static func relevance(for candidate: ProactiveCandidate, memories: [SuzzmeMemoryRecord], now: Date) -> RelevanceDecision {
        var evidence: [RelevanceEvidence] = []
        func add(_ kind: RelevanceEvidenceKind, _ explanation: String, _ reference: String) {
            guard evidence.count < ProactiveLimits.evidencePerItem,
                  !evidence.contains(where: { $0.kind == kind && $0.reference == reference }) else { return }
            evidence.append(.init(id: "\(kind.rawValue):\(reference)", kind: kind, explanation: explanation, reference: reference))
        }
        if candidate.sourceHealthy { add(.sourceReliability, "It comes from a source Suzzme could check.", candidate.source) }
        if candidate.source == "connectedApps" {
            add(.explicitPreference, "You explicitly selected this resource for Daily Summary.", candidate.sourceReference)
        } else if ["gmail", "mail", "whatsapp", "messages", "notes", "watchedWeb", "localKnowledge"].contains(candidate.source) {
            add(.explicitPreference, "You selected this source for Daily Summary.", candidate.sourceReference)
        }
        if candidate.source == "whatsapp" && candidate.entities.contains("announcement") {
            add(.schedule, "A selected chat shared an announcement that may need attention.", candidate.sourceReference)
        }
        if ["messages", "whatsapp"].contains(candidate.source),
           let cue = candidate.entities.compactMap(ConversationCue.init(rawValue:)).first {
            add(.commitment, cue.suggestion, candidate.sourceReference)
        }
        switch candidate.kind {
        case .schedule, .scheduleChange, .cancellation:
            add(.schedule, "It affects your current schedule.", candidate.sourceReference)
        case .reminder, .deadline:
            add(.reminder, "It is tied to an unfinished commitment.", candidate.sourceReference)
        case .commitment:
            add(.commitment, "It matches a commitment you asked Suzzme to remember.", candidate.sourceReference)
        case .information:
            break
        }
        if let date = candidate.effectiveAt, date >= now, date.timeIntervalSince(now) <= 48 * 3_600 {
            add(.temporal, "Its timing makes it useful soon.", candidate.sourceReference)
        }
        let candidateTerms = Self.terms([candidate.title, candidate.summary] + candidate.entities)
        for memory in memories.prefix(ProactiveLimits.memoryEvidence) {
            let memoryTerms = Self.terms([memory.name, memory.detail])
            guard !candidateTerms.intersection(memoryTerms).isEmpty else { continue }
            let kind: RelevanceEvidenceKind = switch memory.type {
            case .preference: .explicitPreference
            case .project: .project
            case .commitment, .task: .commitment
            case .person, .organization: .person
            default: .commitment
            }
            let explanation: String = switch kind {
            case .explicitPreference: "It matches an explicit preference."
            case .project: "It relates to an active project."
            case .commitment: "It relates to something you committed to."
            case .person: "It involves someone or a group already in your context."
            default: "It has supporting context."
            }
            add(kind, explanation, memory.id.uuidString)
        }
        let relevance: PersonalRelevance = evidence.count >= 3 ? .strong : evidence.count >= 2 ? .useful : .irrelevant
        return .init(candidateID: candidate.id, relevance: relevance, evidence: evidence)
    }

    static func temporalUsefulness(for candidate: ProactiveCandidate, now: Date, nextBriefing: Date,
                                   calendar: Calendar = .current) -> TemporalUsefulness {
        if candidate.freshness == .expired || candidate.freshness == .superseded || candidate.freshness == .stale || candidate.isCompleted {
            return .obsolete
        }
        if candidate.kind == .cancellation, candidate.source == "calendar",
           let changed = candidate.sourceUpdatedAt, changed <= now,
           changed >= now.addingTimeInterval(-InformationSourceID.summaryLookback) { return .canWait }
        if let end = candidate.effectiveUntil, end <= now { return .obsolete }
        guard let date = candidate.effectiveAt else { return .canWait }
        if date < now.addingTimeInterval(-30 * 60) {
            // A selected inbox, chat, or connected app is a record of today's activity, even
            // when its update arrived hours before the summary runs.
            let past12Hours = now.addingTimeInterval(-12 * 3600)
            if candidate.kind == .information, ["gmail", "whatsapp", "connectedApps", "mail", "messages", "notes"].contains(candidate.source),
               (date >= past12Hours || calendar.isDate(date, inSameDayAs: now)) { return .canWait }
            // An unfinished due item remains useful after its due time. Past
            // calendar events age out, while overdue work stays actionable.
            if [.reminder, .commitment].contains(candidate.kind), !candidate.isCompleted {
                return .immediate
            }
            return .obsolete
        }
        let interval = date.timeIntervalSince(now)
        if interval <= 3 * 3_600 { return .immediate }
        if date < nextBriefing, interval <= 12 * 3_600 { return .beforeNextBriefing }
        return .canWait
    }

    private static func consolidate(_ values: [ProactiveCandidate], privacy: PrivacyEngine, now: Date) -> [ProactiveCandidate] {
        var result: [String: ProactiveCandidate] = [:]
        for candidate in values.prefix(ProactiveLimits.informationCandidates + ProactiveLimits.liveContextCandidates) {
            guard candidate.sensitivity != .restricted,
                  privacy.classify(([candidate.title, candidate.summary, candidate.sourceReference] + candidate.entities).joined(separator: " ")).policy != .neverProcess,
                  candidate.confidence >= 0.5 else { continue }
            let key = candidate.source + ":" + candidate.sourceReference
            if let prior = result[key] {
                let priorDate = prior.effectiveAt ?? .distantPast
                let newDate = candidate.effectiveAt ?? .distantPast
                if newDate >= priorDate { result[key] = candidate }
            } else {
                result[key] = candidate
            }
        }
        // Per-source retrieval and live EventKit queries are combined here.
        // Prefer the native occurrence only when both providers identify it.
        let native = result.values.filter { $0.source == "calendar" && $0.sourceHealthy && isCalendarOccurrence($0) }
        return result.values.filter { candidate in
            guard candidate.source == "connectedApps", isCalendarOccurrence(candidate),
                  let uid = candidate.entities.first(where: { $0.hasPrefix("ical:") }) else { return true }
            return !native.contains { $0.entities.contains(uid) && $0.title == candidate.title
                && $0.effectiveAt == candidate.effectiveAt && $0.effectiveUntil == candidate.effectiveUntil
                && $0.isAllDay == candidate.isAllDay }
        }.sorted {
            ($0.effectiveAt ?? .distantFuture, $0.title) < ($1.effectiveAt ?? .distantFuture, $1.title)
        }
    }

    private static func urgentItems(from values: [(ProactiveCandidate, RelevanceDecision, TemporalUsefulness, ProactiveDeliveryClassification)]) -> [ProactiveBriefingItem] {
        values.filter { $0.3 == .timeCritical }.prefix(ProactiveLimits.briefingItems).map { candidate, relevance, _, delivery in
            ProactiveBriefingItem(id: stableUUID(candidate.id), candidateID: candidate.id, kind: candidate.kind,
                summary: InformationSummaryPresentation.boundedSummary(candidate.summary,
                    limit: candidate.source == "whatsapp" && candidate.entities.contains("announcement") ? 2_700 : 600), whyRelevant: String(relevance.explanation.prefix(300)),
                effectiveTime: candidate.effectiveAt, sourceEvidence: Array(relevance.evidence.map(\.reference).prefix(ProactiveLimits.evidencePerItem)),
                relatedEntities: Array(candidate.entities.prefix(5)), freshness: candidate.freshness,
                confidence: candidate.confidence, sensitivity: candidate.sensitivity, delivery: delivery, isAllDay: candidate.isAllDay, sourceReference: candidate.sourceReference)
        }
    }

    private static func makeBriefing(
        from values: [(ProactiveCandidate, RelevanceDecision, TemporalUsefulness, ProactiveDeliveryClassification)],
        input: ProactiveInput,
        now: Date,
        nextBriefing: Date,
        profileName: String?,
        calendar: Calendar,
        cutoff: Date,
        enforceCutoff: Bool
    ) -> ProactiveBriefing? {
        var sourceCounts: [String: Int] = [:]
        let ranked = enforceCutoff ? values.sorted {
            let left = Self.briefingPriority($0.0, relevance: $0.1)
            let right = Self.briefingPriority($1.0, relevance: $1.1)
            if left != right { return left > right }
            let lhs = briefingTimestamp($0.0) ?? .distantPast
            let rhs = briefingTimestamp($1.0) ?? .distantPast
            return lhs == rhs ? $0.0.id < $1.0.id : lhs > rhs
        } : values
        var includedChats: Set<String> = []
        var includedAnnouncements: Set<String> = []
        var includedUpdates: Set<String> = []
        var relevantEmailCount = 0
        let eligible = ranked.filter { candidate, relevance, _, delivery in
            let historicalCalendar = isCalendarOccurrence(candidate)
                || (candidate.source == "calendar" && candidate.kind == .cancellation)
            if enforceCutoff {
                guard (delivery != .ignore || historicalCalendar || (["whatsapp", "notes"].contains(candidate.source) && !candidate.isCompleted)),
                      belongsToDailyBriefing(candidate, relevance: relevance, now: cutoff, calendar: calendar) else { return false }
            } else {
                if delivery == .ignore { return false }
                if isEmailSource(candidate.source), InformationSummaryPresentation.isLowPriorityMail(candidate.title) { return false }
            }
            if enforceCutoff && !isCalendarOccurrence(candidate) {
                let text = candidate.source == "calendar" ? candidate.title : candidate.summary
                let normalizedSummary = candidate.kind.rawValue + ":"
                    + InformationSummaryPresentation.summaryKey(InformationSummaryPresentation.displayTitle(text))
                    + (candidate.effectiveAt.map { ":" + String($0.timeIntervalSince1970) } ?? "")
                guard includedUpdates.insert(normalizedSummary).inserted else { return false }
            }
            if let fingerprint = Self.announcementFingerprint(source: candidate.source,
                                                                reference: candidate.sourceReference) {
                guard includedAnnouncements.insert(fingerprint).inserted else { return false }
            }
            if candidate.kind == .information, Self.isEmailSource(candidate.source) {
                relevantEmailCount += 1
            }
            if enforceCutoff, candidate.source == "messages", candidate.sourceReference.hasPrefix("imessage:") {
                let chat = candidate.sourceReference.split(separator: ":").prefix(2).joined(separator: ":")
                guard includedChats.insert(chat).inserted else { return false }
            }
            if candidate.kind == .information, ["gmail", "whatsapp", "connectedApps", "mail", "messages"].contains(candidate.source) {
                let isWhatsAppNotice = candidate.source == "whatsapp" && candidate.entities.contains("announcement")
                let limit = enforceCutoff ? (isWhatsAppNotice ? 4 : 2) : (candidate.source == "connectedApps" ? 4 : 3)
                guard sourceCounts[candidate.source, default: 0] < limit else { return false }
                sourceCounts[candidate.source, default: 0] += 1
            }
            if enforceCutoff && candidate.source == "whatsapp" && !candidate.entities.contains("announcement") {
                let chat = candidate.sourceReference.split(separator: ":").prefix(2).joined(separator: ":")
                guard includedChats.insert(chat).inserted else { return false }
            }
            return true
        }
        // Reserve a place for each connected source in a crowded briefing.
        // Within WhatsApp, surface a detected announcement ahead of a general chat update.
        let whatsappNotice = enforceCutoff ? eligible.firstIndex {
            $0.0.source == "whatsapp" && $0.0.entities.contains("announcement")
        } : nil
        var represented: Set<String> = []
        let representatives = eligible.indices.filter { index in
            let source = eligible[index].0.source
            guard let id = InformationSourceID(rawValue: source), InformationSourceID.dailySummarySources.contains(id) else { return false }
            if id == .whatsapp, let whatsappNotice, index != whatsappNotice { return false }
            return represented.insert(source).inserted
        }
        let representativeSet = Set(representatives)
        let remaining = eligible.indices.filter { !representativeSet.contains($0) }
        let selectedIndices = (representatives + remaining).prefix(ProactiveLimits.briefingItems).sorted()
        let selected = selectedIndices.map { eligible[$0] }
        let items = selected.map { candidate, relevance, _, delivery in
            ProactiveBriefingItem(
                id: stableUUID(candidate.id),
                candidateID: candidate.id,
                kind: candidate.kind,
                summary: String(candidate.summary.prefix(candidate.source == "whatsapp" && candidate.entities.contains("announcement") ? 2_700 : 240)),
                whyRelevant: String(relevance.explanation.prefix(300)),
                effectiveTime: candidate.effectiveAt,
                sourceEvidence: Array(relevance.evidence.map(\.reference).prefix(ProactiveLimits.evidencePerItem)),
                relatedEntities: Array(candidate.entities.prefix(5)),
                freshness: candidate.freshness,
                confidence: candidate.confidence,
                sensitivity: candidate.sensitivity,
                delivery: delivery == .ignore ? .brief : delivery,
                isAllDay: candidate.isAllDay,
                sourceReference: candidate.sourceReference
            )
        }
        let limitations = input.healthLimitations.map(\.message)
        guard enforceCutoff || !items.isEmpty || !limitations.isEmpty else { return nil }
        var buckets: [ProactiveBriefingSectionKind: [ProactiveBriefingItem]] = [:]
        for item in items {
            let section = item.delivery == .timeCritical ? ProactiveBriefingSectionKind.needsAttention
                : ProactiveBriefingSectionKind.section(kind: item.kind, summary: item.summary,
                                                      effectiveAt: item.effectiveTime, now: now)
            buckets[section, default: []].append(item)
        }
        let sections = ProactiveBriefingSectionKind.summaryOrder.compactMap { kind -> ProactiveBriefingSection? in
            guard kind != .opening, let values = buckets[kind], !values.isEmpty else { return nil }
            return .init(kind: kind, items: values)
        }
        let narrationItems = zip(selected, items).map { candidate, item in
            (item: item, source: candidate.0.source)
        }
        let narration = makeNarration(items: narrationItems, relevantEmailCount: relevantEmailCount,
                                      limitations: limitations, now: now, profileName: profileName, calendar: calendar)
        let sources = Array(Set(selected.map { $0.0.source })).sorted()
        let live = Array(Set(selected.filter { $0.0.source == "calendar" || $0.0.source == "reminders" }.map { $0.0.sourceReference })).prefix(8).map { $0 }
        let memory = Array(Set(selected.flatMap { $0.1.evidence.filter { [.project, .commitment, .person, .explicitPreference].contains($0.kind) }.map(\.reference) })).prefix(ProactiveLimits.memoryEvidence).map { $0 }
        return .init(
            id: UUID(), createdAt: now,
            coverageWindow: .init(start: now, end: max(nextBriefing, now.addingTimeInterval(24 * 3_600))),
            informationCutoff: cutoff,
            sections: sections,
            sourceEvidence: sources,
            liveContextEvidence: live,
            memoryEvidence: memory,
            healthLimitations: limitations,
            narration: narration,
            deliveryState: limitations.isEmpty ? .ready : .partiallyDelivered,
            watchedSourceReferences: watchedReferences(from: selected.map { $0.0 }),
            lookbackStart: cutoff.addingTimeInterval(-InformationSourceID.summaryLookback)
        )
    }

    /// Retry only incomplete sources. Successful rows and the delivery ID stay fixed.
    private static func recover(_ prior: ProactiveBriefing, with fresh: ProactiveBriefing,
                                checks: [String: String], profileName: String?, calendar: Calendar) -> ProactiveBriefing {
        guard var edition = prior.edition, prior.informationCutoff == fresh.informationCutoff else { return prior }
        let retries = edition.retrySources
        guard !retries.isEmpty else { return prior }
        var sections = prior.sections
        var retained = prior.items
        for section in fresh.sections {
            var additions: [ProactiveBriefingItem] = []
            for item in section.items {
                guard let raw = item.sourceEvidence.first, let source = InformationSourceID(rawValue: raw),
                      retries.contains(source), !retained.contains(where: { $0.candidateID == item.candidateID ||
                          (item.sourceReference != nil && $0.sourceReference == item.sourceReference && $0.sourceEvidence.first == raw)
                      }) else { continue }
                if item.relatedEntities.contains("googleCalendar"), edition.checks["googleCalendar"] == "healthy" { continue }
                if let uid = item.relatedEntities.first(where: { $0.hasPrefix("ical:") }),
                   retained.contains(where: { $0.relatedEntities.contains(uid) && $0.summary == item.summary &&
                       $0.effectiveTime == item.effectiveTime && $0.isAllDay == item.isAllDay }) { continue }
                additions.append(item)
                retained.append(item)
            }
            guard !additions.isEmpty else { continue }
            if let index = sections.firstIndex(where: { $0.kind == section.kind }) {
                sections[index] = .init(kind: section.kind, items: sections[index].items + additions)
            } else { sections.append(.init(kind: section.kind, items: additions)) }
        }
        for (key, value) in checks where edition.checks[key] != "healthy" { edition.checks[key] = value }
        let limitations = edition.retrySources.sorted { $0.rawValue < $1.rawValue }.map {
            "Some updates from \($0.title) could not be checked."
        }
        let pairs = retained.map { (item: $0, source: $0.sourceEvidence.first ?? "") }
        let narration = makeNarration(items: pairs, relevantEmailCount: pairs.filter { isEmailSource($0.source) }.count,
            limitations: limitations, now: prior.informationCutoff, profileName: profileName, calendar: calendar)
        let retainedIDs = Set(retained.map(\.candidateID))
        let watched = Array(Set((prior.watchedSourceReferences ?? []) + (fresh.watchedSourceReferences ?? []).filter {
            retainedIDs.contains($0.fingerprint)
        }))
        return .init(id: prior.id, createdAt: prior.createdAt, coverageWindow: prior.coverageWindow,
            informationCutoff: prior.informationCutoff, sections: sections, sourceEvidence: Array(Set(pairs.map(\.source))).sorted(),
            liveContextEvidence: prior.liveContextEvidence, memoryEvidence: prior.memoryEvidence, healthLimitations: limitations,
            narration: narration, deliveryState: limitations.isEmpty ? .ready : .partiallyDelivered,
            watchedSourceReferences: watched, lookbackStart: prior.lookbackStart, edition: edition)
    }

    private static func briefingPriority(_ candidate: ProactiveCandidate, relevance: RelevanceDecision) -> Int {
        switch candidate.kind {
        case .cancellation, .scheduleChange, .deadline, .reminder, .commitment: return 4
        case .schedule: return 3
        case .information:
            if ["messages", "whatsapp"].contains(candidate.source),
               candidate.entities.contains(where: { ConversationCue(rawValue: $0) != nil }) { return 3 }
            if isEmailSource(candidate.source), isImportantEmail(candidate.title) { return 3 }
            return relevance.relevance == .strong ? 2 : 1
        }
    }

    static func announcementFingerprint(source: String, reference: String) -> String? {
        guard source == "whatsapp" else { return nil }
        let parts = reference.split(separator: ":")
        guard parts.count == 5, parts[0] == "chat12", parts[3] == "announcement",
              parts[4].count == 64, parts[4].utf8.allSatisfy({
                  (48...57).contains($0) || (97...102).contains($0)
              }) else { return nil }
        return String(parts[4])
    }

    static func isEmailSource(_ source: String) -> Bool {
        source == InformationSourceID.gmail.rawValue || source == InformationSourceID.mail.rawValue
    }

    static func makeNarration(
        items: [(item: ProactiveBriefingItem, source: String)], relevantEmailCount: Int,
        limitations: [String], now: Date, profileName: String?, calendar: Calendar
    ) -> String {
        let hour = calendar.component(.hour, from: now)
        let greeting = (hour >= 5 && hour < 12) ? "Good morning" : (hour >= 12 && hour < 18) ? "Good afternoon" : "Good evening"
        let name = String((profileName ?? "").split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(60))
        let opening = name.isEmpty ? "\(greeting)." : "\(greeting), \(name)."
        let closing = limitations.isEmpty ? nil : "This summary is incomplete because some sources need attention. Review Sources on your Mac."
        var narration = opening
        var narratedDetails: Set<String> = []
        let availableLength = ProactiveLimits.narrationCharacters - (closing.map { $0.count + 1 } ?? 0)
        @discardableResult func append(_ paragraph: String, newTopic: Bool = false) -> Bool {
            let separator = newTopic ? "\n\n" : " "
            guard narration.count + paragraph.count + separator.count <= availableLength else { return false }
            guard narratedDetails.insert(InformationSummaryPresentation.summaryKey(paragraph)).inserted else { return false }
            narration += separator + paragraph
            return true
        }

        if items.isEmpty {
            append(closing == nil ? "There isn’t anything new that needs your attention." : "No verified updates were available from this check.")
        } else if !items.isEmpty {
            append("Here’s what stood out.")
            let email = items.filter { isEmailSource($0.source) }
                .sorted { isImportantEmail($0.item.summary) && !isImportantEmail($1.item.summary) }
            let chats = items.filter { $0.source == InformationSourceID.whatsapp.rawValue }
            let messages = items.filter { $0.source == InformationSourceID.messages.rawValue }
            let otherItems = items.filter {
                !isEmailSource($0.source) && $0.source != InformationSourceID.whatsapp.rawValue
                    && $0.source != InformationSourceID.messages.rawValue
            }
            let updates = otherItems.filter { $0.item.kind == .information }
            let tasks = otherItems.filter { [.deadline, .reminder, .commitment].contains($0.item.kind) }
            let schedule = otherItems.filter { [.schedule, .scheduleChange, .cancellation].contains($0.item.kind) }

            for (lead, group) in [
                ("For your to-do list.", tasks),
                ("On your calendar.", schedule),
                (updates.count == 1 ? "One other update." : "A few other updates.", updates)
            ] where !group.isEmpty {
                let details = group.map { spokenUpdate($0.item, isEmail: false, now: now, calendar: calendar) }
                if append(lead + " " + details[0], newTopic: true) {
                    for detail in details.dropFirst() { append(detail, newTopic: true) }
                }
            }
            if relevantEmailCount > 0 {
                let count = relevantEmailCount == 1 ? "one email worth flagging" : "\(relevantEmailCount) emails worth flagging"
                let lead = "I found \(count) in the mail I checked."
                var seenEmailSubjects: Set<String> = []
                let highlights = email.compactMap { value -> String? in
                    // Subject-only records remain inspectable in the feed, but
                    // are not a content summary and must not be read as one.
                    guard !value.item.relatedEntities.contains("email-subject-only") else { return nil }
                    let detail = spokenUpdate(value.item, isEmail: true, now: now, calendar: calendar)
                    // Read duplicate subjects once while retaining distinct updates.
                    let subject = detail.lowercased().split(whereSeparator: \.isWhitespace)
                        .joined(separator: " ").trimmingCharacters(in: CharacterSet(charactersIn: ".… "))
                    guard seenEmailSubjects.insert(String(subject)).inserted else { return nil }
                    return detail
                }
                if !highlights.isEmpty {
                    append(lead, newTopic: true)
                    for highlight in highlights { append(highlight, newTopic: true) }
                }
                if email.contains(where: { $0.item.relatedEntities.contains("email-subject-only") }) {
                    append("Some mail has only subject access. Enable email content summaries in Sources for an explanation of those messages.", newTopic: true)
                }
            }
            if !messages.isEmpty {
                append("From Messages.", newTopic: true)
                for message in messages {
                    append(spokenUpdate(message.item, isEmail: false, now: now, calendar: calendar), newTopic: true)
                }
            }
            if !chats.isEmpty {
                append("From your selected WhatsApp chats.", newTopic: true)
                for chat in chats {
                    append(spokenUpdate(chat.item, isEmail: false, now: now, calendar: calendar), newTopic: true)
                }
            }


        }
        if let closing { narration += "\n" + closing }
        return narration
    }

    private static func isImportantEmail(_ title: String) -> Bool {
        title.hasPrefix("Important email · ") || title.hasPrefix("Important unread email · ")
    }

    private static func spokenUpdate(_ item: ProactiveBriefingItem, isEmail: Bool, now: Date, calendar: Calendar) -> String {
        let detail = spokenDetail(item, isEmail: isEmail, now: now, calendar: calendar)
        guard let nextStep = suggestedNextStep(kind: item.kind, summary: item.summary, entities: item.relatedEntities) else { return detail }
        return detail + " " + nextStep
    }

    private static func spokenDetail(_ item: ProactiveBriefingItem, isEmail: Bool, now: Date, calendar: Calendar) -> String {
        let summaryText = InformationSummaryPresentation.conciseSummary(item.summary)
        var title = InformationSummaryPresentation.displayTitle(summaryText)
            .replacingOccurrences(of: "Announcement · Attention: ", with: "")
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
        if isEmail {
            let prefixes = ["Important unread email · ", "Important email · ", "Unread email · ", "Email · ", "Unread · "]
            if let prefix = prefixes.first(where: { title.hasPrefix($0) }) {
                title.removeFirst(prefix.count)

            }
        }
        if isEmail && item.relatedEntities.contains("email-subject-only") {
            return "Email content is needed to explain this message. Enable content summaries in Sources."
        }
        guard let time = item.effectiveTime else { return sentence(title) }
        let date = ProactiveDatePresentation.label(time, isAllDay: false, relativeTo: now, calendar: calendar)
        switch item.kind {
        case .schedule, .scheduleChange:
            if item.isAllDay == true {
                let label = ProactiveDatePresentation.label(time, isAllDay: true, relativeTo: now, calendar: calendar)
                let day = calendar.isDate(time, inSameDayAs: now) ? "Today" : "On " + label.replacingOccurrences(of: " · All day", with: "")
                return sentence("\(day), \(title) is an all-day event")
            }
            return sentence("\(title) is scheduled for \(date)")
        case .deadline, .reminder, .commitment:
            return sentence(title) + (time < now ? " That was due " : " That’s due ") + sentence(date)
        case .cancellation, .information:
            return sentence(title)
        }
    }

    private static func sentence(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let last = trimmed.last, !".!?…".contains(last) else { return trimmed }
        return trimmed + "."
    }

    /// A grounded review prompt, never an authorization to perform an action.
    static func suggestedNextStep(kind: ProactiveCandidateKind, summary: String, entities: [String]) -> String? {
        if let cue = entities.compactMap(ConversationCue.init(rawValue:)).first { return cue.suggestion }
        let text = summary.lowercased()
        if entities.contains("form-request") || text.contains("forms.gle/") || text.contains("docs.google.com/forms")
            || (entities.contains("announcement") && (text.contains("fill out") || text.contains("registration form"))) {
            return "Review the form and confirm the account and answers before submitting."
        }
        switch kind {
        case .deadline, .reminder, .commitment:
            return "Review the request and its due date; decide whether to add a reminder."
        case .scheduleChange:
            return "Verify the revised time in the original message before updating your calendar."
        case .cancellation:
            return "Check which event was cancelled before changing your calendar."
        case .schedule:
            return nil
        case .information:
            return entities.contains("announcement") ? "Read the original announcement for any instructions that apply to you." : nil
        }
    }

    private static func makeOpportunities(
        from values: [(ProactiveCandidate, RelevanceDecision, TemporalUsefulness, ProactiveDeliveryClassification)],
        memories: [SuzzmeMemoryRecord],
        preferences: ProactivePreferences,
        now: Date
    ) -> [SuzzmeOpportunity] {
        var opportunities: [SuzzmeOpportunity] = []
        let useful = values.filter { $0.1.relevance == .strong && $0.2 != .obsolete && $0.3 != .ignore }
        for (candidate, relevance, temporal, _) in useful {
            guard opportunities.count < ProactiveLimits.opportunities else { break }
            let kind: SuzzmeOpportunityKind?
            if [.deadline, .reminder].contains(candidate.kind), temporal == .immediate || temporal == .beforeNextBriefing { kind = .deadline }
            else if [.scheduleChange, .cancellation].contains(candidate.kind) { kind = .meaningfulChange }
            else if candidate.entities.contains("announcement") || candidate.entities.contains(where: { ConversationCue(rawValue: $0) != nil }),
                    suggestedNextStep(kind: candidate.kind, summary: candidate.summary, entities: candidate.entities) != nil {
                kind = .preparation
            } else { kind = nil }
            guard let kind else { continue }
            let expiry = max(now.addingTimeInterval(30 * 60), candidate.effectiveUntil ?? candidate.effectiveAt ?? now.addingTimeInterval(24 * 3_600))
            let capabilities: [ProactiveCapabilityPreview] = kind == .preparation ? []
                : [[.deadline, .reminder].contains(candidate.kind) ? .reminders : .calendar]
            let nextStep = suggestedNextStep(kind: candidate.kind, summary: candidate.summary, entities: candidate.entities)
            let proposal = preferences.preparedAssistanceEnabled ? PreparedAssistanceProposal(
                id: stableUUID(candidate.id + ":proposal"),
                summary: nextStep ?? "Suzzme can help you review a possible change.",
                suggestedRequest: "Help me review \(candidate.title). \(nextStep ?? "Explain the update before suggesting any change.") Do not submit or change anything yet.",
                requiredCapabilities: capabilities,
                risk: .reviewOnly,
                expiresAt: expiry
            ) : nil
            opportunities.append(.init(
                id: stableUUID(candidate.id + ":opportunity"), key: candidate.id, kind: kind,
                createdAt: now, expiresAt: expiry,
                summary: candidate.summary, reason: relevance.explanation,
                supportingInformation: candidate.source == "information" ? [candidate.sourceReference] : [],
                supportingMemory: Array(relevance.evidence.filter { [.project, .commitment, .person, .explicitPreference].contains($0.kind) }.map(\.reference).prefix(ProactiveLimits.memoryEvidence)),
                supportingLiveContext: candidate.source == "calendar" || candidate.source == "reminders" ? [candidate.sourceReference] : [],
                possibleAssistance: proposal, requiredCapabilities: capabilities, riskPreview: .reviewOnly,
                freshness: candidate.freshness, confidence: candidate.confidence, state: .active,
                watchedSourceReferences: watchedReferences(from: [candidate])
            ))
        }
        let schedule = useful.map(\.0).filter { $0.kind == .schedule || $0.kind == .scheduleChange }
        for firstIndex in schedule.indices {
            for secondIndex in schedule.indices where secondIndex > firstIndex {
                guard opportunities.count < ProactiveLimits.opportunities,
                      overlaps(schedule[firstIndex], schedule[secondIndex]) else { continue }
                let first = schedule[firstIndex], second = schedule[secondIndex]
                let key = [first.id, second.id].sorted().joined(separator: ":")
                let expiry = min(first.effectiveUntil ?? first.effectiveAt ?? now.addingTimeInterval(3_600), second.effectiveUntil ?? second.effectiveAt ?? now.addingTimeInterval(3_600))
                let proposal = preferences.preparedAssistanceEnabled ? PreparedAssistanceProposal(
                    id: stableUUID(key + ":proposal"), summary: "Suzzme can help you review this overlap.",
                    suggestedRequest: "Help me resolve the conflict between \(first.title) and \(second.title)",
                    requiredCapabilities: [.calendar], risk: .reviewOnly, expiresAt: expiry
                ) : nil
                opportunities.append(.init(
                    id: stableUUID(key), key: key, kind: .conflict, createdAt: now, expiresAt: expiry,
                    summary: "\(first.title) overlaps \(second.title).",
                    reason: "Both are present in your current schedule.", supportingInformation: [], supportingMemory: [],
                    supportingLiveContext: [first.sourceReference, second.sourceReference], possibleAssistance: proposal,
                    requiredCapabilities: [.calendar], riskPreview: .reviewOnly, freshness: .current,
                    confidence: min(first.confidence, second.confidence), state: .active,
                    watchedSourceReferences: watchedReferences(from: [first, second])
                ))
            }
        }
        return Array(opportunities.prefix(ProactiveLimits.opportunities))
    }

    private static func watchedReferences(from candidates: [ProactiveCandidate]) -> [ProactiveWatchedReference] {
        Array(Set(candidates.filter { $0.source == "watchedWeb" }.map {
            ProactiveWatchedReference(externalID: $0.sourceReference, fingerprint: $0.id)
        })).sorted { ($0.externalID, $0.fingerprint) < ($1.externalID, $1.fingerprint) }
    }

    private static func overlaps(_ lhs: ProactiveCandidate, _ rhs: ProactiveCandidate) -> Bool {
        guard let lhsStart = lhs.effectiveAt, let rhsStart = rhs.effectiveAt else { return false }
        let lhsEnd = lhs.effectiveUntil ?? lhsStart.addingTimeInterval(3_600)
        let rhsEnd = rhs.effectiveUntil ?? rhsStart.addingTimeInterval(3_600)
        return lhsStart < rhsEnd && rhsStart < lhsEnd
    }

    private static func terms(_ values: [String]) -> Set<String> {
        let ignored: Set<String> = ["the", "and", "for", "with", "your", "this", "that", "from", "into", "meeting", "reminder"]
        return Set(values.joined(separator: " ").lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init).filter { $0.count >= 3 && !ignored.contains($0) })
    }

    private static func candidate(from event: InformationEvent, sourceHealthy: Bool, now: Date) -> ProactiveCandidate {
        let kind: ProactiveCandidateKind = switch event.kind {
        // A chat observation may use the message time as its effective date.
        // Keep inferred requests and calls as updates, without a schedule or due date.
        case .reminderChange where event.source == .whatsapp,
             .eventUpdate where event.source == .whatsapp: .information
        case .scheduleChange, .locationChange: .scheduleChange
        case .cancellation: .cancellation
        case .reminderChange: .reminder
        case .eventUpdate: .schedule
        case .emailUpdate, .generalUpdate: .information
        }
        let freshness: ProactiveCandidateFreshness = switch event.freshness(at: now) {
        case .current: .current
        case .future: .future
        case .stale: .stale
        case .expired: .expired
        case .superseded: .superseded
        }
        return .init(
            id: event.fingerprint, kind: kind, title: event.title, summary: event.summary,
            source: event.source.rawValue, sourceReference: event.externalID,
            effectiveAt: event.effectiveAt, effectiveUntil: event.effectiveUntil, sourceUpdatedAt: event.sourceUpdatedAt, entities: event.entities,
            sensitivity: event.sensitivity, freshness: freshness,
            // A cancellation is a meaningful current change. Treating it as completed
            // would suppress the exact last-minute disruption Step 10 must surface.
            isCompleted: event.objectState == .completed || event.objectState == .absent,
            sourceHealthy: sourceHealthy, confidence: 1, isAllDay: event.isAllDay == true
        )
    }

    private static func candidate(from item: SuzzmeContextItem, now: Date) -> ProactiveCandidate {
        let source = item.metadata["source"] ?? (item.intent == .event ? "calendar" : item.intent == .reminder ? "reminders" : item.sourceIdentifier)
        let effectiveAt = date(item.metadata[item.intent == .event ? "start" : "due"]) ?? item.expiration
        let effectiveUntil = date(item.metadata["end"])
        let kind: ProactiveCandidateKind = switch item.intent {
        case .event: .schedule
        case .reminder, .task: .reminder
        case .deadline: .deadline
        default: .information
        }
        let completed = item.metadata["completed"] == "true"
        let reference = item.metadata["fingerprint"] ?? item.sourceIdentifier
        let sourceReference = source == "calendar"
            ? item.metadata["informationIdentifier"].flatMap { $0.isEmpty ? nil : $0 } ?? item.sourceIdentifier
            : item.sourceIdentifier
        var entities = item.entities
        if source == "calendar", let uid = item.metadata["icalUID"], !uid.isEmpty, uid.count <= 55 {
            entities.insert("ical:" + uid, at: 0)
        }
        return .init(
            id: source + ":" + reference, kind: kind,
            title: item.metadata["title"].flatMap { $0.isEmpty ? nil : $0 } ?? item.content,
            summary: item.content, source: source, sourceReference: sourceReference,
            effectiveAt: effectiveAt, effectiveUntil: effectiveUntil, sourceUpdatedAt: item.timestamp, entities: entities,
            sensitivity: item.sensitivity,
            freshness: item.expiration.map { $0 <= now ? .expired : .current } ?? .current,
            isCompleted: completed, sourceHealthy: true, confidence: item.confidence,
            isAllDay: item.metadata["allDay"] == "true"
        )
    }

    private static func date(_ value: String?) -> Date? {
        guard let value, !value.isEmpty else { return nil }
        return ISO8601DateFormatter().date(from: value)
    }

    private static func sameNativeTime(_ first: Date?, _ second: Date?) -> Bool {
        switch (first, second) {
        case (nil, nil): true
        // Native context's ISO8601 representation has whole-second precision.
        case let (first?, second?): abs(first.timeIntervalSince(second)) < 1
        default: false
        }
    }

    private static func stableUUID(_ value: String) -> UUID {
        let bytes = Array(SHA256.hash(data: Data(value.utf8)).prefix(16))
        let tuple: uuid_t = (bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7], bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15])
        return UUID(uuid: tuple)
    }

    static func timeAdjustedNarration(_ text: String, for date: Date = .now, calendar: Calendar = .current) -> String {
        let hour = calendar.component(.hour, from: date)
        let currentGreeting = (hour >= 5 && hour < 12) ? "Good morning" : (hour >= 12 && hour < 17) ? "Good afternoon" : "Good evening"
        for greeting in ["Good morning", "Good afternoon", "Good evening"] {
            if text.hasPrefix(greeting) {
                return currentGreeting + text.dropFirst(greeting.count)
            }
        }
        return text
    }

    static func cleanNarrationForDisplay(_ text: String, limitations: [String] = [], for date: Date = .now, calendar: Calendar = .current) -> String {
        var result = timeAdjustedNarration(text, for: date, calendar: calendar)
        if let range = result.range(of: "Source checks.", options: .backwards) {
            let ending = result[range.lowerBound...]
            if ending.contains("incomplete") || ending.contains("couldn’t check") || ending.contains("could not be checked") {
                result = String(result[..<range.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
                    + "\n\nThis summary is incomplete because some sources need attention. Review Sources on your Mac."
            }
        }
        let actionable = limitations.filter { !$0.hasPrefix("Only part of your ") }
        let notice = "This summary is incomplete because some sources need attention. Review Sources on your Mac."
        if !limitations.isEmpty && actionable.isEmpty {
            result = result.replacingOccurrences(of: notice, with: "").trimmingCharacters(in: .whitespacesAndNewlines)
        }
        for limit in limitations {
            let trimmedLimit = limit.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedLimit.isEmpty && result.hasSuffix(trimmedLimit) {
                result = String(result.dropLast(trimmedLimit.count)).trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        // Older shared summaries embed repeated mail flags in one paragraph.
        // Reflow those cached payloads as well as newly generated summaries.
        if result.contains("Flagged as important: ") {
            let parts = result.components(separatedBy: "Flagged as important: ")
            var seen: Set<String> = []
            var paragraphs = [parts[0].trimmingCharacters(in: .whitespacesAndNewlines)]
            for part in parts.dropFirst() {
                let detail = part.trimmingCharacters(in: .whitespacesAndNewlines)
                let key = detail.lowercased().split(whereSeparator: \.isWhitespace)
                    .joined(separator: " ").trimmingCharacters(in: CharacterSet(charactersIn: ".… "))
                if seen.insert(String(key)).inserted { paragraphs.append(detail) }
            }
            result = paragraphs.filter { !$0.isEmpty }.joined(separator: "\n\n")
        }
        return result
    }
}
