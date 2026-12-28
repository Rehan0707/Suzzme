#if os(macOS)
import AppKit
import Observation
import Network

/// One app-lifetime adapter. It survives the last window closing, but does not
/// install a helper, wake the Mac, request permissions, or run after app quit.
@MainActor final class MacScheduledBriefingController {
    private let environment: AppEnvironment
    private let connectivity = NWPathMonitor()
    private var running = true
    private var ready = false
    private var sleeping = false
    private var sessionActive = true
    private var suspended: Bool { sleeping || !sessionActive }
    private var generation = UUID()
    private var initialization: Task<Void, Never>?
    private var urgentUpdates: Task<Void, Never>?
    private var companionSyncUpdates: Task<Void, Never>?
    private var accountScheduleUpdates: Task<Void, Never>?
    private var whatsappWatcher: Task<Void, Never>?
    private var automaticRefresh: Task<Void, Never>?
    private var whatsappRefinement: Task<Void, Never>?
    private var pendingSources: Set<InformationSourceID> = []
    private var pendingCachedRefresh = false
    private static let localRefreshSources: Set<InformationSourceID> = [.whatsapp, .messages, .calendar, .reminders, .localKnowledge]
    private var appObservers: [NSObjectProtocol] = []
    private var workspaceObservers: [NSObjectProtocol] = []

    init(environment: AppEnvironment) {
        self.environment = environment
        installObservers()
        connectivity.pathUpdateHandler = { [weak self] path in
            guard path.status == .satisfied else { return }
            Task { @MainActor [weak self] in
                guard let self, self.running, self.ready, !self.suspended else { return }
                await self.environment.retryCompanionSync(connectionRestored: true)
            }
        }
        connectivity.start(queue: DispatchQueue(label: "rehan.Suzzme.companion-connectivity"))
        let owner = generation
        initialization = Task { [weak self] in
            guard let self else { return }
            await environment.loadProactiveState()
            guard self.running, self.generation == owner, !Task.isCancelled else { return }
            self.ready = true
            environment.setMeetingPreparationAvailable(!self.suspended)
            let preferences = environment.proactivePreferences
            environment.scheduledBriefing.start(schedule: Self.schedule(preferences),
                dailySummaryEnabled: preferences.dailyBriefingEnabled)
            if self.suspended { environment.scheduledBriefing.pause() }
            self.observePreferences()
            self.accountScheduleUpdates = Task { @MainActor [weak self] in
                while !Task.isCancelled {
                    guard let self, self.running else { return }
                    if !self.suspended {
                        self.environment.checkMeetingRoutineDue()
                        if self.environment.proactivePreferences.dailyBriefingEnabled,
                           !self.environment.selectedMessageChats.isEmpty,
                           let health = self.environment.informationHealth.first(where: { $0.source == .messages }),
                           health.enabled, health.state == .healthy || health.state == .stale || health.state == .temporarilyUnavailable,
                           Date.now.timeIntervalSince(health.lastAttempt ?? .distantPast) >= 5 * 60 {
                            self.requestAutomaticRefresh(sources: [.messages])
                        }
                        await self.environment.refreshCompanionSchedule()
                    }
                    do { try await Task.sleep(for: .seconds(60)) } catch { return }
                }
            }
            self.companionSyncUpdates = Task { @MainActor [weak self] in
                while !Task.isCancelled {
                    guard let self, self.running else { return }
                    if !self.suspended { await self.environment.retryCompanionSync() }
                    let interval = self.environment.companionUploadPending || self.environment.companionAwaitingIPhone ? 3 : 15
                    do { try await Task.sleep(for: .seconds(interval)) } catch { return }
                }
            }
            self.initialization = nil
        }
    }

    func stop() {
        guard running else { return }
        running = false
        connectivity.cancel()
        generation = UUID()
        initialization?.cancel(); initialization = nil
        urgentUpdates?.cancel(); urgentUpdates = nil
        accountScheduleUpdates?.cancel(); accountScheduleUpdates = nil
        companionSyncUpdates?.cancel(); companionSyncUpdates = nil
        stopAutomaticRefresh()
        environment.setMeetingPreparationAvailable(false)
        environment.scheduledBriefing.stop()
        for observer in appObservers { NotificationCenter.default.removeObserver(observer) }
        for observer in workspaceObservers { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        appObservers.removeAll(); workspaceObservers.removeAll()
    }

    func retire() async {
        let urgent = urgentUpdates
        stop()
        await urgent?.value
        await environment.scheduledBriefing.waitForCurrentRun()
    }

    private static func schedule(_ preferences: ProactivePreferences) -> ScheduledBriefingSchedule {
        .init(hour: preferences.briefingHour, minute: preferences.briefingMinute,
              timeZoneIdentifier: preferences.timeZoneIdentifier)
    }

    private func observePreferences() {
        guard running, ready else { return }
        let owner = generation
        let preferences = withObservationTracking {
            environment.proactivePreferences
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.running, self.generation == owner else { return }
                self.observePreferences()
            }
        }
        environment.scheduledBriefing.reconcile(schedule: Self.schedule(preferences),
            dailySummaryEnabled: preferences.dailyBriefingEnabled)
        reconcileAutomaticRefresh()
        reconcileUrgentUpdates()
    }

    private func reconcileAutomaticRefresh() {
        guard running, ready, !suspended, environment.proactivePreferences.dailyBriefingEnabled else {
            stopAutomaticRefresh()
            return
        }
        guard whatsappWatcher == nil else { return }
        whatsappWatcher = Task { @MainActor [weak self] in
            var previous = await WhatsAppLocalAccess.shared.changeSignal()
            guard !Task.isCancelled else { return }
            self?.requestAutomaticRefresh(sources: Self.localRefreshSources)
            while !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
                let current = await WhatsAppLocalAccess.shared.changeSignal()
                guard let self, !Task.isCancelled else { return }
                if current != previous {
                    previous = current
                    self.requestAutomaticRefresh(sources: [.whatsapp])
                }
            }
        }
    }

    private func requestAutomaticRefresh(sources: Set<InformationSourceID> = []) {
        guard running, ready, !suspended, environment.allowsAutomaticPreparation else { return }
        let sources = environment.proactivePreferences.dailyBriefingEnabled ? sources : sources.intersection([.calendar, .reminders])
        pendingSources.formUnion(sources)
        if sources.isEmpty { pendingCachedRefresh = true }
        if sources.contains(.whatsapp) {
            whatsappRefinement?.cancel()
            whatsappRefinement = nil
        }
        startAutomaticRefresh()
    }

    private func startAutomaticRefresh() {
        guard automaticRefresh == nil else { return }
        automaticRefresh = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .milliseconds(150)) } catch { return }
            guard let self, !Task.isCancelled else { return }
            defer { if !Task.isCancelled { self.automaticRefresh = nil } }
            while !Task.isCancelled, !self.pendingSources.isEmpty || self.pendingCachedRefresh {
                let sources = self.pendingSources
                self.pendingSources.removeAll()
                self.pendingCachedRefresh = false
                let didRefresh = await self.environment.refreshAutomaticSummary(sources: sources, verifiedOnly: true)
                guard !Task.isCancelled else { return }
                if !didRefresh {
                    self.pendingSources.formUnion(sources)
                    if sources.isEmpty { self.pendingCachedRefresh = true }
                    do { try await Task.sleep(for: .milliseconds(200)) } catch { return }
                } else if sources.contains(.whatsapp), !self.pendingSources.contains(.whatsapp) {
                    self.refineWhatsApp()
                }
            }
        }
    }

    private func refineWhatsApp() {
        whatsappRefinement?.cancel()
        whatsappRefinement = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .milliseconds(600)) } catch { return }
            guard let self, !Task.isCancelled else { return }
            defer { if !Task.isCancelled { self.whatsappRefinement = nil } }
            while !Task.isCancelled {
                if await self.environment.refreshAutomaticSummary(sources: [.whatsapp], verifiedOnly: false) { return }
                do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
            }
        }
    }

    private func stopAutomaticRefresh() {
        whatsappWatcher?.cancel(); whatsappWatcher = nil
        automaticRefresh?.cancel(); automaticRefresh = nil
        whatsappRefinement?.cancel(); whatsappRefinement = nil
        pendingSources.removeAll()
        pendingCachedRefresh = false
    }

    private func reconcileUrgentUpdates() {
        guard running, ready, !suspended, environment.proactivePreferences.timeCriticalEnabled else {
            urgentUpdates?.cancel()
            urgentUpdates = nil
            return
        }
        guard urgentUpdates == nil else { return }
        urgentUpdates = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                if let self {
                    guard self.running, !self.suspended else { return }
                    await self.environment.refreshUrgentCompanionSummary()
                } else { return }
                do { try await Task.sleep(for: .seconds(60)) } catch { return }
            }
        }
    }

    private func updateSuspension() {
        guard running else { return }
        environment.setMeetingPreparationAvailable(ready && !suspended)
        if suspended {
            environment.scheduledBriefing.pause()
            stopAutomaticRefresh()
        }
        else {
            observePreferences()
            environment.scheduledBriefing.resume()
        }
        reconcileUrgentUpdates()
    }

    private func installObservers() {
        let appCenter = NotificationCenter.default
        appObservers.append(appCenter.addObserver(forName: NSApplication.willTerminateNotification,
            object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.stop() } })
        appObservers.append(appCenter.addObserver(forName: AppleContextChanges.calendarAndReminders,
            object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.running, self.ready, !self.suspended else { return }
                self.requestAutomaticRefresh(sources: [.calendar, .reminders])
                self.environment.requestMeetingPreparation()
            }
        })
        appObservers.append(appCenter.addObserver(forName: WhatsAppLocalAccess.selectionChanged,
            object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.requestAutomaticRefresh(sources: [.whatsapp]) }
        })
        appObservers.append(appCenter.addObserver(forName: AppEnvironment.summarySourceFactsChanged,
            object: environment, queue: .main) { [weak self] event in
            let source = event.userInfo?["source"] as? InformationSourceID
            MainActor.assumeIsolated {
                if let source, Self.localRefreshSources.contains(source) {
                    self?.requestAutomaticRefresh(sources: [source])
                } else {
                    self?.requestAutomaticRefresh()
                }
            }
        })
        appObservers.append(appCenter.addObserver(forName: LocalKnowledgeController.savedExcerptsChanged,
            object: environment.localKnowledge, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.requestAutomaticRefresh(sources: [.localKnowledge]) }
        })
        for name in [Notification.Name.NSSystemTimeZoneDidChange, .NSSystemClockDidChange] {
            appObservers.append(appCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.observePreferences() }
            })
        }
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.willSleepNotification, NSWorkspace.didWakeNotification,
                     NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.sessionDidBecomeActiveNotification] {
            workspaceObservers.append(workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, self.running else { return }
                    switch name {
                    case NSWorkspace.willSleepNotification: self.sleeping = true
                    case NSWorkspace.didWakeNotification: self.sleeping = false
                    case NSWorkspace.sessionDidResignActiveNotification: self.sessionActive = false
                    case NSWorkspace.sessionDidBecomeActiveNotification: self.sessionActive = true
                    default: return
                    }
                    self.updateSuspension()
                }
            })
        }
    }

    isolated deinit {
        initialization?.cancel()
        urgentUpdates?.cancel()
        accountScheduleUpdates?.cancel()
        companionSyncUpdates?.cancel()
        whatsappWatcher?.cancel()
        automaticRefresh?.cancel()
        whatsappRefinement?.cancel()
        for observer in appObservers { NotificationCenter.default.removeObserver(observer) }
        for observer in workspaceObservers { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
    }
}
#endif
