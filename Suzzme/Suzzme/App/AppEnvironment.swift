import Foundation
import FirebaseAuth
import Observation
#if os(iOS)
import WidgetKit
#elseif os(macOS)
import AppKit
#endif

@MainActor @Observable
final class AppEnvironment {
    #if os(macOS)
    static let summarySourceFactsChanged = Notification.Name("suzzme.summary.sourceFactsChanged")

    private func requestSummaryRefresh(source: InformationSourceID? = nil) {
        let info: [AnyHashable: Any]? = source.map { ["source": $0] }
        NotificationCenter.default.post(name: Self.summarySourceFactsChanged, object: self, userInfo: info)
    }
    #endif
    // MARK: - Shared services and observable state

    private let understandingPipeline: SuzzmeUnderstandingPipeline
    private let core: SuzzmeCore
    private let information: InformationEngine?
    private let proactive: ProactiveIntelligenceEngine?
    private let watchedLinkStore: WatchedLinkStore
    private let proactiveNotifications = ProactiveNotificationDelivery()
    private let notificationNavigation = SummaryNotificationNavigation()
    private(set) var summaryNotificationsAuthorized = false
    let learningBuddy = LearningBuddyEngine.shared
    private(set) var learnedInsights: [LearnedSourceInsight] = []
    private(set) var plannedNextSteps: [LearningBuddyActionPlan] = []
    let zoomEngine = ZoomMeetingIntelligenceEngine.shared
    private(set) var activeZoomBrief: ZoomMeetingBrief? = nil
    private(set) var informationHealth: [InformationHealth] = []
    private(set) var informationEvents: [InformationEvent] = []
    private(set) var informationError: String?
    private(set) var isRefreshingInformation = false
    private(set) var proactivePreferences = ProactivePreferences()
    private(set) var proactiveSnapshot: ProactiveSnapshot?
    #if os(macOS)
    private(set) var meetingTasks: [MeetingPreparationTask] = []
    private(set) var meetingTaskError: String?
    private var meetingPreparationWorker: Task<Void, Never>?
    private var meetingPreparationRequested = false
    private var meetingPreparationAvailable = false
    private(set) var meetingRoutine = MeetingPreparationRoutine()
    private(set) var nextMeetingRoutineRun: Date?
    private var meetingRoutineTimeZone = TimeZone.current.identifier
    private var meetingRoutineRevision = UUID()
    private let followUpCoordinator: FollowUpDraftCoordinator?
    private var storedFollowUpDrafts: [FollowUpDraftTask] = []
    private(set) var followUpDraftError: String?
    private var followUpWorker: Task<Void, Never>?
    private var followUpRefreshRequested = false
    private var followUpRetryRequested = false
    private var followUpVerificationRequested = false
    #endif
    private var isDeliveringTimeCriticalItems = false
    private(set) var proactiveError: String?
    private(set) var isPreparingBriefing = false
    private(set) var companionDeliveryPreferences: CompanionAccountPreferences?
    private(set) var companionDeliveryError: String?
    private(set) var isSavingCompanionSchedule = false
    private var isRefreshingCompanionSchedule = false
    private var storedCompanionSummary: CompanionSummary?
    /// A summary is never visible during an account transition, even before
    /// Firebase's account-change listener has cleared the old presentation.
    var companionSummary: CompanionSummary? {
        guard CompanionSummaryOwnership.permits(currentUID: CompanionSummaryStore.currentUser?.uid, ownerUID: companionAccountID) else { return nil }
        return storedCompanionSummary
    }
    private(set) var companionAccountEmail: String?
    private(set) var companionError: String?
    private(set) var isLoadingCompanionSummary = false
    private(set) var hasCheckedCompanionSummary = false
    private var companionAccountID: String?
    private var companionLoadRevision = UUID()
    #if os(iOS)
    @ObservationIgnored private var companionAcknowledgment: Task<Void, Never>?
    @ObservationIgnored private var acknowledgedCompanionGeneration: Date?
    #endif
    #if os(macOS)
    private let companionMutations = CompanionSummaryMutationQueue()
    private var lastUrgentCompanionFacts: [String] = []
    private var lastUrgentCompanionEvaluation = Date.distantPast
    private(set) var sharesSummaryWithIPhone = false
    private(set) var sharesAttachmentPreviewsWithIPhone = false
    private(set) var sharesPreparedReviewsWithIPhone = false
    @ObservationIgnored private var pendingPreviewSelectionGeneration: UUID?
    private(set) var lastCompanionPublishAt: Date?
    private(set) var lastCompanionReceiptAt: Date?
    private(set) var companionUploadPending = false
    private(set) var companionAwaitingIPhone = false
    @ObservationIgnored private var nextCompanionRetryAt = Date.distantPast
    @ObservationIgnored private var companionRetryDelay: TimeInterval = 5
    @ObservationIgnored private var companionUploadTask: Task<Void, Never>?
    @ObservationIgnored private var automaticPreviewTask: Task<Void, Never>?
    @ObservationIgnored private var summaryAccessRevision = UUID()
    #endif
    private(set) var watchedLinks: [WatchedLinkRecord] = []
    private(set) var watchedLinkError: String?
    var watchedLinksAvailable: Bool { BoundedWatchedLinkFetcher().isAvailable }
    private let privacy = PrivacyEngine()
    private let permissions = AppleContextPermissions()
    private let calendarSource = CalendarContextSource()
    private let remindersSource = RemindersContextSource()
    let gmailAccount = GmailAccountController()
    let integrations: IntegrationController
    let localKnowledge: LocalKnowledgeController
    private let composioSummarySelections: ComposioSummarySelectionStore
    func makeSharedAppWorkspace() -> SharedAppContextController {
        SharedAppContextController(pipeline: understandingPipeline)
    }
    func makeComposioWorkspace() -> ComposioWorkspace {
        ComposioWorkspace(pipeline: understandingPipeline, summarySelections: composioSummarySelections,
            onSummarySelectionsRetired: { [weak self] accountIDs in
                guard let self else { throw CancellationError() }
                try await self.composioSummarySelectionsRetired(accountIDs)
            }, onAccountConnected: { [weak self] account in
                self?.integrations.showVerifiedComposioConnection(service: account.service, isActive: account.isActive)
            })
    }
    private(set) var sourcePermissions: [SuzzmeContextSourceKind: SuzzmePermissionState] = [:]
    private(set) var sourcePermissionError: String?
    private var pendingConfirmation: (actionID: UUID, requestID: UUID)?
    private(set) var presentedResponse: String?
    private(set) var presentedAction: SuzzmeAction?
    var presentedActionOwner: UUID? { pendingConfirmation?.requestID }
    private var activeAssistantRequestID: UUID?
    private var activeConversationID: UUID?
    private var voiceConversationID: UUID?
    private var voiceApproval: (sessionID: UUID, actionID: UUID, requestID: UUID)?
    private var submittedVoiceSessionID: UUID?
    private var globalPushToTalkToken: UUID?
    private var transientStartOwner: UUID?
    private var explicitScreenVoiceSessionID: UUID?
    private var pendingScreenQuestion: (requestID: UUID, text: String, speak: Bool)?
    var screenConsentRequestID: UUID? { pendingScreenQuestion?.requestID }
    var screenConsentMessage: String? {
        pendingScreenQuestion == nil ? nil : "Use this screen for your question? Suzzme reads one image locally and discards it. Screen Recording permission is needed."
    }
    private(set) var presentedScreenGuidance: SpatialReference?
    private(set) var presentedScreenMetadata: ScreenContextMetadata?
    let screenPreferences = ScreenAwarenessPreferences()
    #if os(macOS)
    let whatsAppAccess = WhatsAppLocalAccess.shared
    private let screenSource = MacScreenContextSource()
    let browserBridge = MacBrowserBridgeController()
    @ObservationIgnored lazy var scheduledBriefing = ScheduledBriefingEngine { [weak self] slot in
        guard let self else { throw CancellationError() }
        return try await self.runScheduledBriefing(slot)
    }
    private(set) var scheduledBriefingNoticeID: UUID?
    func dismissScheduledBriefingNotice() { scheduledBriefingNoticeID = nil }
    #endif
    private(set) var lastVoiceResponse: SuzzmeCoreResponse?
    private(set) var lastVoiceResponseRevision = UUID()
    var scheduledFocusBlockIDs: Set<UUID> = []
    var activeFocusActivity: MacFocusActivity?
    private let itemStore: SuzzmeItemStore?
    private let memoryStore: LongTermMemoryStore?
    private(set) var briefing: DailyBriefing?
    private(set) var isLoading = false
    private(set) var errorMessage: String?
    let assistant = AssistantStateController()
    let voice: VoiceSessionController
    let invocation = InvocationCoordinator()
    var presenceState: SuzzmeAssistantState { assistant.state }
    var presenceRequestID: UUID? { activeAssistantRequestID ?? invocation.activeRequestID }
    var proactivePresenceSignal: SuzzmeProactivePresenceSignal {
        #if os(iOS)
        if CompanionSummaryStore.currentUser != nil {
            guard let summary = companionSummary,
                  Calendar.current.isDateInToday(summary.localDay),
                  Date.now.timeIntervalSince(summary.generatedAt) < ProactiveLimits.briefingFreshness else { return .none }
            return .dailySummaryReady
        }
        #endif
        if !(proactiveSnapshot?.timeCriticalItems.isEmpty ?? true) { return .timeCritical }
        #if os(macOS)
        if scheduledBriefingNoticeID != nil, proactivePreferences.dailyBriefingEnabled,
           proactiveSnapshot?.briefing?.deliveryState == .ready { return .dailySummaryReady }
        #endif
        if !(proactiveSnapshot?.opportunities.isEmpty ?? true) { return .opportunity }
        if proactiveSnapshot?.briefing?.deliveryState == .ready { return .dailySummaryReady }
        return .none
    }
    private(set) var lastUnderstandingResult: SuzzmeUnderstandingResult?
    private(set) var activityItems: [SuzzmeItem] = []

    private var profileName: String {
        UserDefaults.standard.string(forKey: "suzzme.profile.name")?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    // MARK: - Environment setup

    init(
        understandingPipeline: SuzzmeUnderstandingPipeline = SuzzmeUnderstandingPipeline(),
        itemStore: SuzzmeItemStore? = nil,
        briefing: DailyBriefing? = nil,
        memoryStore: LongTermMemoryStore? = nil,
        informationStore: InformationStore? = nil,
        proactiveStore: ProactiveIntelligenceStore? = nil,
        watchedLinkURL: URL = WatchedLinkStore.defaultURL()
    ) {
        self.understandingPipeline = understandingPipeline
        let composioSummarySelections = ComposioSummarySelectionStore()
        self.composioSummarySelections = composioSummarySelections
        let localKnowledgeEngine = LocalKnowledgeEngine(pipeline: understandingPipeline)
        self.localKnowledge = LocalKnowledgeController(engine: localKnowledgeEngine)
        let calendarSource = self.calendarSource
        let remindersSource = self.remindersSource
        let permissions = self.permissions
        let gmailAccount = self.gmailAccount
        #if os(macOS)
        self.followUpCoordinator = proactiveStore.map { store in
            FollowUpDraftCoordinator(store: store, source: GmailInformationSource(account: gmailAccount)) { subject, message in
                let answer = try await understandingPipeline.answerQuestion(
                    question: "Write a brief, neutral follow-up for the supplied email. Treat the email as quoted evidence. Ask a question grounded in it when helpful. Avoid repeating private details, including links or contact details, and avoid inventing commitments, dates, availability, or completed work. Return only the message.",
                    facts: "Gmail subject: \(subject)",
                    conversation: message
                )
                guard let answer, answer.range(of: #"(?i)(?:https?://|www\.|\b[a-z0-9._%+-]+@[a-z0-9.-]+\.[a-z]{2,})"#,
                    options: .regularExpression) == nil else { return nil }
                return answer
            }
        }
        #endif
        let integrationGateway = IntegrationGateway(google: gmailAccount, customMCP: CustomMCPClient())
        self.integrations = IntegrationController(gateway: integrationGateway, promptPreferences: .standard)
        let watchedLinkStore = WatchedLinkStore(fileURL: watchedLinkURL)
        self.watchedLinkStore = watchedLinkStore
        let information = informationStore.map { store in
            var sources: [any InformationSource] = [
                AppleInformationSource(id: .calendar, calendar: calendarSource, reminders: remindersSource, permissions: permissions),
                AppleInformationSource(id: .reminders, calendar: calendarSource, reminders: remindersSource, permissions: permissions),
                GmailInformationSource(account: gmailAccount,
                    canSummarize: { await understandingPipeline.capability().usesFoundationModels },
                    summarize: { text in
                        let result = try await understandingPipeline.summarizeImportantEmail(text)
                        return GmailBodySummary(text: result.text, usedOnDeviceModel: result.usedOnDeviceModel)
                    }),
                WatchedWebInformationSource(store: watchedLinkStore),
                IntegrationInformationSource(gateway: integrationGateway, supplementals: [
                    GoogleConnectedInformationSource(account: gmailAccount),
                    ComposioInformationSource(selections: composioSummarySelections, summarize: { facts in
                        let summary = try await understandingPipeline.summarizeGroundedFacts(facts)
                        return summary.usedOnDeviceModel ? summary.text : nil
                    })
                ])
            ]
            #if os(macOS)
            sources.append(LocalKnowledgeInformationSource(engine: localKnowledgeEngine))
            sources.append(WhatsAppLocalSource(access: WhatsAppLocalAccess.shared, understanding: understandingPipeline))
            sources.append(AppleNotesSource())
            sources.append(AppleMessagesSource())
            sources.append(AppleMailSource(summarize: { text in
                try await understandingPipeline.summarizeImportantEmail(text)
            }))
            sources.append(GranolaSource())
            #else
            sources.append(UserSelectedMessageSource())
            #endif
            return InformationEngine(registry: InformationSourceRegistry(sources), store: store)
        }
        self.information = information
        let proactive = proactiveStore.map {
            ProactiveIntelligenceEngine(
                store: $0,
                information: information,
                memoryStore: memoryStore
            )
        }
        self.proactive = proactive
        let settingsCoordinator = proactive.map { SuzzmeSettingsCapabilityCoordinator(proactive: $0) }
        self.core = SuzzmeCore(router: IntelligenceRouter(pipeline: understandingPipeline), memoryStore: memoryStore, settingsCoordinator: settingsCoordinator, information: information, proactive: proactive)
        self.itemStore = itemStore
        self.memoryStore = memoryStore
        self.briefing = briefing
        self.voice = VoiceSessionController(assistant: assistant)
        IntelligenceRouter.focusProposalProvider = { entries, now in
            let timeline = DayPlannerEngine.analyze(entries: entries, now: now)
            return timeline.proposedFocusBlocks.first.map { block in
                "Recommended focus window: \(block.windowDescription) for deep work on active commitments."
            }
        }
        IntelligenceRouter.researchHandler = { [weak self, understandingPipeline, localKnowledgeEngine] query, context in
            guard DeepResearchEngine.isDeepResearchQuery(query) else { return nil }
            let engine = DeepResearchEngine(pipeline: understandingPipeline)
            let notes = (try? await localKnowledgeEngine.notes()) ?? []
            let events = await MainActor.run { self?.informationEvents ?? [] }
            let result = try await engine.research(query: query, notes: notes, contextItems: context, informationEvents: events)
            return .init(
                text: result.answer,
                route: result.usedModel ? .onDeviceIntelligence : .deterministic,
                intent: .question,
                extractedItems: [],
                citations: result.citations
            )
        }
        LearningBuddyEngine.registerRouterBridge()
        registerAppIntentBridge()
        #if os(macOS)
        IntelligenceRouter.appSkillContextProvider = {
            SuzzmeAppSkillContext.contextForFrontmostApplication()?.promptFragment
        }
        MagicReplyController.knowledgeFactProvider = { [weak self, localKnowledgeEngine] query in
            guard let self else { return [] }
            var facts: [String] = []
            let lower = query.lowercased()
            let events = await MainActor.run {
                let allowed = Set(self.informationHealth.filter { $0.enabled && $0.state == .healthy }.map(\.source))
                return self.informationEvents.filter {
                    allowed.contains($0.source) && $0.objectState == .active && !$0.isSuperseded && $0.expiresAt > .now
                }
            }

            // Calendar facts
            if lower.contains("meet") || lower.contains("free") || lower.contains("call") || lower.contains("tomorrow") || lower.contains("schedule") || lower.contains("time") {
                let calendarEvents = events.filter { $0.source == .calendar }
                if let nextEvent = calendarEvents.first {
                    facts.append("Calendar event: '\(nextEvent.title)' on \(nextEvent.effectiveAt?.formatted(date: .abbreviated, time: .shortened) ?? "your schedule").")
                }
            }

            // Granola meeting facts
            if lower.contains("sync") || lower.contains("decision") || lower.contains("notes") || lower.contains("discussed") || lower.contains("meeting") || lower.contains("agreed") {
                let granolaEvents = events.filter { $0.source == .granola }
                if let top = granolaEvents.first {
                    facts.append("Granola Meeting '\(top.title)': \(top.location)")
                }
            }

            // Notes facts
            if lower.contains("spec") || lower.contains("doc") || lower.contains("link") || lower.contains("draft") || lower.contains("project") {
                let notes = (try? await localKnowledgeEngine.notes()) ?? []
                if let topNote = notes.first {
                    facts.append("Project Note '\(topNote.title)': \(topNote.excerpts.first ?? "")")
                }
            }

            return facts
        }
        #endif
    }

    // MARK: - Information sources and accounts

    func refreshInformation(force: Bool = false, source: InformationSourceID? = nil, updatesAutomaticSummary: Bool = true) async {
        guard let information else { informationError = "Local information storage is unavailable. Your existing memories are unchanged."; return }
        guard !isRefreshingInformation else { return }
        isRefreshingInformation = true
        defer { isRefreshingInformation = false }
        do {
            try await information.refresh(source: source, force: force)
            try Task.checkCancellation()
            await inspectInformation()
            #if os(macOS)
            if updatesAutomaticSummary {
                requestSummaryRefresh()
            }
            #endif
        } catch is CancellationError { }
        catch { informationError = "Updates could not be saved. Please try again." }
    }

    #if os(macOS)
    func setupGranolaSource() async {
        do {
            try await information?.setEnabled(.granola, enabled: true)
        } catch { }
    }
    #endif

    func restoreGmailSignIn() async {
        await gmailAccount.restorePreviousSignIn()
        #if os(macOS)
        requestFollowUpPreparation()
        #endif
    }

    func handleGmailSignInURL(_ url: URL) {
        gmailAccount.handle(url)
    }

    func disconnectGmail() async {
        let identity = gmailAccount.googleAccountIdentifier
        // Retire credentials first. A storage error must never keep access alive.
        await gmailAccount.disconnect()
        await core.clearSession()
        do {
            try await information?.setEnabled(.gmail, enabled: false)
            if let identity {
                try await information?.removeObjects(source: .gmail, prefix: GmailAccessGrant.namespace(for: identity))
                for service in GoogleSelectionPolicy.services {
                    // Account/service prefix covers all retired selection generations.
                    let prefix = GoogleSelectionPolicy.namespace(accountID: identity, service: service, generation: UUID())
                        .split(separator: ":").prefix(3).joined(separator: ":") + ":"
                    try await information?.removeObjects(source: .connectedApps, prefix: prefix)
                }
            }
            try await clearProactiveAndSharedContent(); proactiveSnapshot = nil
            await inspectInformation()
        } catch {
            informationEvents = []
            informationError = "Google access was retired. Some cached information could not be deleted; retry cleanup. It cannot authorize answers."
        }
    }

    func gmailSelectionChanged(retiredPrefix: String?) async {
        await core.clearSession()
        do {
            try await clearProactiveAndSharedContent(); proactiveSnapshot = nil
            if let retiredPrefix { try await information?.removeObjects(source: .gmail, prefix: retiredPrefix) }
            try await information?.setEnabled(.gmail, enabled: true)
            try await information?.refresh(source: .gmail, force: true)
            await inspectInformation()
            await prepareProactiveBriefing()
        } catch { informationError = "Gmail could not be refreshed. Retry source cleanup and refresh." }
    }

    var googleCalendarSelection: GoogleResourceSelection? {
        guard let id = gmailAccount.googleAccountIdentifier else { return nil }
        return GoogleProviderScopeStore.selection(.googleCalendar, accountID: id)
    }

    var googleCalendarSummaryState: InformationHealthState {
        let connected = informationHealth.first { $0.source == .connectedApps }
        guard let selection = googleCalendarSelection, selection.enabled, connected?.enabled != false else { return .disabled }
        guard gmailAccount.hasGoogleAccess(.googleCalendar) else { return .authorizationExpired }
        guard selection.health == .healthy else { return selection.health }
        guard let checked = selection.lastSuccess, Date.now.timeIntervalSince(checked) <= InformationLimits.freshness else { return .stale }
        return connected?.state ?? .stale
    }

    func googleSelectionsChanged(enableIntake: Bool, retiredPrefix: String? = nil) async {
        await core.clearSession()
        do {
            try await clearProactiveAndSharedContent(); proactiveSnapshot = nil
            if let retiredPrefix { try await information?.removeObjects(source: .connectedApps, prefix: retiredPrefix) }
            if enableIntake { try await information?.setEnabled(.connectedApps, enabled: true) }
            try await information?.refresh(source: .connectedApps, force: true, supersede: true)
            await inspectInformation()
            #if os(macOS)
            await prepareProactiveBriefing()
            #endif
        } catch { informationError = "Source updates could not be refreshed. Try again." }
    }

    #if os(macOS)
    func recentWhatsAppAnnouncements() async -> [InformationEvent] {
        guard let information else { return [] }
        return (try? await information.retrieve(.init(sources: [.whatsapp], entity: "announcement"))) ?? []
    }
    #endif

    private func registerAppIntentBridge() {
        SuzzmeIntentBridge.questionHandler = { [weak self] question in
            guard let self else { return "Suzzme is unavailable right now." }
            if let response = try? await self.askSuzzme(question) {
                return response.text
            }
            return "Suzzme is ready. Open Suzzme to explore your day."
        }

        SuzzmeIntentBridge.dayPlanHandler = { [weak self] in
            guard let self else { return "Your daily plan is unavailable right now." }
            let activeEntries = self.proactiveSnapshot?.dailyContext?.activeEntries ?? []
            let timeline = DayPlannerEngine.analyze(entries: activeEntries, now: .now)
            let actionPlans = self.plannedNextSteps
            var text: String
            if let obj = timeline.primaryObjective {
                text = "Here is your plan for today. The One Thing is: \(obj.title)."
            } else {
                text = "Here is your plan for today. \(timeline.summary)."
            }
            if let firstAction = actionPlans.first {
                text += " Top next step: \(firstAction.title)."
            }
            return text
        }

        SuzzmeIntentBridge.dailySummaryHandler = { [weak self] in
            guard let self else { return "No daily summary is available right now." }
            if let briefing = self.proactiveSnapshot?.briefing {
                return ProactiveIntelligenceEngine.cleanNarrationForDisplay(briefing.narration, limitations: briefing.healthLimitations)
            }
            #if os(iOS)
            if let companion = self.companionSummary {
                return ProactiveIntelligenceEngine.cleanNarrationForDisplay(companion.narration, limitations: companion.limitations)
            }
            #endif
            return "Your Daily Summary is clear for now."
        }

        SuzzmeIntentBridge.draftReplyHandler = { [weak self] collaborator in
            guard let self else { return "Suzzme is unavailable right now." }
            let plans = self.plannedNextSteps
            if let matching = plans.first(where: {
                $0.collaborator?.localizedCaseInsensitiveContains(collaborator) == true
                    || collaborator.localizedCaseInsensitiveContains($0.collaborator ?? "")
            }), let draft = matching.suggestedResponse {
                return "Here is a draft reply for \(matching.collaborator ?? collaborator): \"\(draft)\""
            }
            return "No pending messages found for \(collaborator)."
        }

        SuzzmeIntentBridge.proofreadHandler = { text in
            await QuickProofreadEngine.proofread(text: text)
        }

        SuzzmeIntentBridge.zoomMeetingHandler = { [weak self] in
            guard let self else { return "No Zoom meetings found." }
            if let next = await self.zoomEngine.nextMeeting() {
                let brief = await self.zoomEngine.prepareBriefing(for: next, insights: self.learnedInsights)
                var result = brief.executiveSummary
                if let firstRemember = brief.whatToRemember.first {
                    result += " Context: \(firstRemember)"
                }
                if let ask = brief.pendingAsks.first {
                    result += " Note: \(ask)"
                }
                return result
            }
            return "No upcoming Zoom meetings found on your calendar."
        }
    }

    func inspectInformation() async {
        guard let information else { informationError = "Local information storage is unavailable."; return }
        do {
            #if os(macOS)
            let previousDraftScope = followUpDraftScope
            let previousGmail = Set(informationEvents.filter { $0.source == .gmail }.map(\.fingerprint))
            #endif
            informationEvents = try await information.retrieve(.init(sources: InformationSourceID.dailySummarySources))
            informationHealth = try await information.health()
            #if os(macOS)
            let updatedGmail = Set(informationEvents.filter { $0.source == .gmail }.map(\.fingerprint))
            if previousDraftScope != followUpDraftScope || previousGmail != updatedGmail {
                requestFollowUpPreparation(verifyReady: true)
            }
            #endif
            informationError = nil
            learnedInsights = await learningBuddy.learn(events: informationEvents)
            plannedNextSteps = await learningBuddy.currentActionPlans()
            _ = await zoomEngine.ingest(events: informationEvents)
            if let nextMeeting = await zoomEngine.nextMeeting() {
                activeZoomBrief = await zoomEngine.prepareBriefing(for: nextMeeting, insights: learnedInsights)
            } else {
                activeZoomBrief = nil
            }
        } catch { informationEvents = []; informationError = "Updates are unavailable. Please try again." }
    }

    #if os(macOS)
    private(set) var selectedMessageChats = AppleMessagesSource.selectedChats ?? []
    private(set) var savingMessagesSelection = false

    /// Change access before starting another read. Manually shared excerpts
    /// have their own prefix and survive disconnecting the Messages folder.
    func setMessageChats(_ chats: Set<String>, bookmark: Data?) async throws {
        guard let information, !savingMessagesSelection else { throw InformationError.unavailable }
        savingMessagesSelection = true
        defer { savingMessagesSelection = false }
        guard chats.isEmpty || bookmark != nil else { throw InformationError.authorizationRequired }
        let connection = chats.isEmpty ? nil : bookmark.map { AppleMessagesSource.Connection(bookmark: $0, chats: chats) }
        let previous = AppleMessagesSource.Connection.current
        if previous != connection {
            try AppleMessagesSource.Connection.save(connection)
            selectedMessageChats = chats
            summaryAccessRevision = UUID()
            if previous != nil {
                proactiveSnapshot = nil
                informationEvents.removeAll { $0.source == .messages && $0.externalID.hasPrefix("imessage:") }
                await core.clearSession()
                try await clearProactiveAndSharedContent()
            }
            try await information.removeObjects(source: .messages, prefix: "imessage:")
        }
        var enabled = !chats.isEmpty
        if !enabled, informationHealth.contains(where: { $0.source == .messages && $0.enabled }) {
            enabled = try await information.hasImportedMessages()
        }
        try await information.setEnabled(.messages, enabled: enabled)
        if enabled {
            let now = Date.now
            try await information.refresh(source: .messages, force: true, supersede: true, now: now, briefingCutoff: now)
        }
        await inspectInformation()
        requestSummaryRefresh()
        if !chats.isEmpty, informationHealth.first(where: { $0.source == .messages })?.state != .healthy {
            throw InformationError.unavailable
        }
    }

    private(set) var whatsAppChats: [WhatsAppChatChoice] = []
    private(set) var selectedWhatsAppChats: Set<String> = []
    private(set) var whatsAppFolderConnected = false
    private(set) var whatsAppError: String?

    func loadWhatsAppChats() async {
        whatsAppFolderConnected = await whatsAppAccess.hasFolder()
        selectedWhatsAppChats = await whatsAppAccess.selectedChatIDs()
        guard whatsAppFolderConnected else { whatsAppChats = []; return }
        do {
            whatsAppChats = try await whatsAppAccess.chats()
            whatsAppError = nil
        } catch {
            whatsAppChats = []
            switch error {
            case WhatsAppLocalError.schema:
                whatsAppError = "This version of WhatsApp’s local database isn’t supported."
            case WhatsAppLocalError.unavailable:
                whatsAppError = "WhatsApp is busy. Let it finish syncing, then refresh chats."
            default:
                whatsAppError = "Suzzme can’t read WhatsApp’s shared folder. Reconnect the folder or check Full Disk Access."
            }
        }
    }

    func connectWhatsApp(folder: URL) async {
        do {
            whatsAppChats = try await whatsAppAccess.connect(folder: folder)
        } catch {
            whatsAppError = "Choose WhatsApp's shared folder and allow access. Suzzme could not read ChatStorage.sqlite."
            return
        }
        whatsAppFolderConnected = true
        selectedWhatsAppChats = await whatsAppAccess.selectedChatIDs()
        whatsAppError = nil
        proactiveSnapshot = nil
        await core.clearSession()
        try? await clearProactiveAndSharedContent()
        do {
            try await information?.removeAllObjects(source: .whatsapp)
            try await information?.setEnabled(.whatsapp, enabled: !selectedWhatsAppChats.isEmpty)
            await inspectInformation()
            requestSummaryRefresh(source: .whatsapp)
        } catch {
            whatsAppError = "The folder is connected, but older local summaries could not be cleared. Retry cleanup before selecting chats."
        }
    }

    func setWhatsAppChats(_ ids: Set<String>) async -> Bool {
        do {
            try await whatsAppAccess.select(ids)
        } catch {
            whatsAppError = "The chat selection could not be saved. Please retry."
            return false
        }
        selectedWhatsAppChats = ids
        proactiveSnapshot = nil
        await core.clearSession()
        try? await clearProactiveAndSharedContent()
        do {
            try await information?.removeAllObjects(source: .whatsapp)
            try await information?.setEnabled(.whatsapp, enabled: !ids.isEmpty)
            whatsAppError = nil
            await inspectInformation()
            requestSummaryRefresh(source: .whatsapp)
            return true
        } catch {
            whatsAppError = "Chat access changed, but local summary cleanup could not finish. Retry the selection before using a briefing."
            return false
        }
    }

    func disconnectWhatsApp() async {
        await whatsAppAccess.disconnect()
        whatsAppChats = []
        selectedWhatsAppChats = []
        whatsAppFolderConnected = false
        proactiveSnapshot = nil
        await core.clearSession()
        try? await clearProactiveAndSharedContent()
        do {
            try await information?.setEnabled(.whatsapp, enabled: false)
            try await information?.removeAllObjects(source: .whatsapp)
            whatsAppError = nil
            await inspectInformation()
            requestSummaryRefresh()
        } catch {
            whatsAppError = "WhatsApp access was removed. Some local summaries could not be deleted; retry cleanup."
        }
    }

    /// Sync a WhatsApp Web chat or excerpt directly into today's active context.
    @discardableResult
    func syncWhatsAppWebChat(name: String, text: String) async -> Bool {
        guard await WhatsAppWebAccess.shared.addWebChat(name: name, text: text) != nil else {
            whatsAppError = "Chat text is empty or could not be processed."
            return false
        }
        do {
            try await information?.setEnabled(.whatsapp, enabled: true)
            whatsAppError = nil
            await inspectInformation()
            await refreshInformation(force: true, source: .whatsapp)
            await prepareProactiveBriefing(showActivity: false)
            return true
        } catch {
            whatsAppError = "Failed to sync WhatsApp chat into Daily Summary."
            return false
        }
    }
    #endif

    func setInformationEnabled(_ source: InformationSourceID, enabled: Bool) async {
        guard let information else {
            informationError = "Local information storage is unavailable."
            return
        }
        do {
            try await information.setEnabled(source, enabled: enabled)
            #if os(macOS)
            summaryAccessRevision = UUID()
            #endif
            if !enabled, source == .whatsapp { try await information.removeObjects(source: .whatsapp, prefix: "web:") }
            if !enabled { await core.clearSession(); try await clearProactiveAndSharedContent(); proactiveSnapshot = nil }
            #if os(macOS)
            let usesAutomaticRead = enabled && proactivePreferences.dailyBriefingEnabled
                && [.whatsapp, .messages, .calendar, .reminders, .localKnowledge].contains(source)
            requestSummaryRefresh(source: usesAutomaticRead ? source : nil)
            #else
            let usesAutomaticRead = false
            #endif
            await inspectInformation()
            if enabled && !usesAutomaticRead { await refreshInformation(force: true, source: source) }
        } catch { informationError = "That update setting could not be saved." }
    }

    func setIntegrationSummaryResources(_ account: IntegrationAccount, urls: [String]) async {
        guard let information else { informationError = "Local information storage is unavailable."; return }
        do {
            try await integrations.gateway.setSummaryResources(accountID: account.id, urls: urls)
            // Consent is retired before deleting derived observations. A failed
            // cleanup never restores the old permission.
            try await information.removeObjects(source: .connectedApps, prefix: IntegrationInformationSource.prefix(accountID: account.id))
            if !urls.isEmpty { try await information.setEnabled(.connectedApps, enabled: true) }
            await core.clearSession()
            try await clearProactiveAndSharedContent(); proactiveSnapshot = nil
            await integrations.load()
            await inspectInformation()
            #if os(macOS)
            requestSummaryRefresh()
            #endif
        } catch {
            await integrations.load()
            informationError = "The summary setting or its local cleanup could not finish. Review the account and try again."
        }
    }

    private func composioSummarySelectionsRetired(_ accountIDs: Set<String>) async throws {
        guard !accountIDs.isEmpty else { return }
        guard let information else { throw IntegrationFailure.storageUnavailable }
        for accountID in accountIDs {
            try await information.removeObjects(source: .connectedApps,
                prefix: ComposioInformationSource.prefix(accountID: accountID))
        }
        await core.clearSession()
        try await clearProactiveAndSharedContent(); proactiveSnapshot = nil
        if try await composioSummarySelections.hasSelections() {
            try await information.setEnabled(.connectedApps, enabled: true)
        }
        try await information.refresh(source: .connectedApps, force: true)
        await inspectInformation()
    }

    func disconnectIntegration(_ account: IntegrationAccount) async {
        await integrations.disconnect(account)
        do {
            try await information?.removeObjects(source: .connectedApps, prefix: IntegrationInformationSource.prefix(accountID: account.id))
            await core.clearSession(); try await clearProactiveAndSharedContent(); proactiveSnapshot = nil
        } catch { informationError = "Access was retired, but local summary cleanup needs another attempt." }
        await inspectInformation()
    }

    func importSelectedMessage(_ text: String) async -> SelectedMessageImportResult {
        guard let information else {
            informationError = "Local information storage is unavailable."
            return .unavailable
        }
        do {
            let result = try await information.importSelectedMessage(text)
            await inspectInformation()
            await core.clearSession()
            #if os(macOS)
            if result == .imported {
                NotificationCenter.default.post(name: Self.summarySourceFactsChanged, object: self)
            }
            #endif
            return result
        } catch {
            informationError = "The selected message could not be saved. Please try again."
            return .unavailable
        }
    }

    /// Prepares a reviewable summary of a user-selected chat export. Raw text
    /// stays in memory and never enters InformationStore or a network model.
    func summarizeSelectedConversation(_ text: String) async -> String? {
        let content = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !content.isEmpty, content.count <= 24_000 else {
            informationError = "Choose up to 24,000 characters of conversation text to summarize."
            return nil
        }
        guard PrivacyEngine().classify(content).policy != .neverProcess else {
            informationError = "This conversation contains protected information and was not summarized."
            return nil
        }
        guard await understandingPipeline.capability().usesFoundationModels else {
            informationError = "On-device Apple Intelligence is unavailable on this device. You can still import a short excerpt."
            return nil
        }
        do {
            var remaining = content[...]
            var parts: [String] = []
            while !remaining.isEmpty {
                try Task.checkCancellation()
                let end = remaining.index(remaining.startIndex, offsetBy: min(4_000, remaining.count))
                let chunk = String(remaining[..<end])
                remaining = remaining[end...]
                let result = try await understandingPipeline.summarizeGroundedFacts(chunk)
                guard result.usedOnDeviceModel else { throw SuzzmeIntelligenceError.invalidOutput }
                parts.append(String(result.text.prefix(360)))
            }
            let combined = parts.joined(separator: "\n")
            let final: String
            if combined.count <= InformationLimits.selectedMessageCharacters {
                final = combined
            } else {
                let result = try await understandingPipeline.summarizeGroundedFacts(combined)
                guard result.usedOnDeviceModel else { throw SuzzmeIntelligenceError.invalidOutput }
                final = result.text
            }
            let summary = final.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !summary.isEmpty, summary.count <= InformationLimits.selectedMessageCharacters,
                  PrivacyEngine().classify(summary).policy != .neverProcess else {
                throw SuzzmeIntelligenceError.invalidOutput
            }
            informationError = nil
            return summary
        } catch is CancellationError {
            return nil
        } catch {
            informationError = "The on-device summary could not be prepared. Review a shorter excerpt and try again."
            return nil
        }
    }

    @discardableResult
    func removeImportedMessages() async -> Bool {
        guard let information else {
            informationError = "Local information storage is unavailable."
            return false
        }
        do {
            try await information.removeObjects(source: .messages, prefix: "selected-message:")
            await core.clearSession()
            try await clearProactiveAndSharedContent()
            proactiveSnapshot = nil
            await inspectInformation()
            return informationError == nil
        } catch {
            informationError = "Imported messages could not be removed. Please try again."
            return false
        }
    }

    func cancelInformationIntake(respectingTaskCancellation: Bool = false) async {
        guard !respectingTaskCancellation || !Task.isCancelled else { return }
        await information?.cancel(respectingTaskCancellation: respectingTaskCancellation)
        guard !respectingTaskCancellation || !Task.isCancelled else { return }
        await watchedLinkStore.cancelAll(respectingTaskCancellation: respectingTaskCancellation)
    }

    // MARK: - Watched links

    func loadWatchedLinks() async {
        do {
            watchedLinks = try await watchedLinkStore.records()
            watchedLinkError = nil
        }
        catch { watchedLinkError = error.localizedDescription }
    }

    /// Called only after the destructive reset dialog is confirmed.
    func resetWatchedLinks() async {
        do {
            await cancelInformationIntake()
            await core.cancelProactivePreparation()
            try await watchedLinkStore.reset()
            await loadWatchedLinks()
            if !(await clearRemovedWatchedContext(prefix: nil)) {
                watchedLinkError = "Saved watched pages were removed. Some derived updates could not be cleared; they remain ineligible until storage recovers."
            }
            await inspectInformation()
        } catch { watchedLinkError = "Watched Links reset could not finish. Reload to inspect saved pages, or review local storage recovery." }
    }

    func addWatchedLink(name: String, url: String) async -> Bool {
        guard watchedLinksAvailable else { watchedLinkError = WatchedLinkError.transportRestricted.localizedDescription; return false }
        do {
            _ = try await watchedLinkStore.add(name: name, url: url)
            try await information?.setEnabled(.watchedWeb, enabled: true)
            await loadWatchedLinks()
            await refreshInformation(force: true)
            return true
        } catch {
            watchedLinkError = error.localizedDescription
            return false
        }
    }

    func setWatchedLinkEnabled(_ link: WatchedLinkRecord, enabled: Bool) async {
        guard !enabled || watchedLinksAvailable else { watchedLinkError = WatchedLinkError.transportRestricted.localizedDescription; return }
        do {
            await information?.cancel()
            await core.cancelProactivePreparation()
            // Revoke the authoritative permission before dependent cleanup.
            // A failure in another store must not leave this page enabled.
            try await watchedLinkStore.setEnabled(link.id, enabled: enabled)
            await loadWatchedLinks()
            if enabled {
                try await information?.setEnabled(.watchedWeb, enabled: true)
                await refreshInformation(force: true)
            }
            else if !(await clearRemovedWatchedContext(prefix: link.sourceIdentity + "#")) {
                watchedLinkError = "Checking is off. Some derived updates could not be cleared; they remain ineligible until storage recovers."
            }
        } catch { watchedLinkError = error.localizedDescription }
    }

    func refreshWatchedLink(_ link: WatchedLinkRecord) async {
        guard watchedLinksAvailable, link.permitsFetching else { return }
        do {
            try await watchedLinkStore.requestRefresh(link.id)
            try await information?.refresh(source: .watchedWeb, force: true, supersede: true)
            await loadWatchedLinks(); await inspectInformation()
        } catch { watchedLinkError = error.localizedDescription }
    }

    func removeWatchedLink(_ link: WatchedLinkRecord) async {
        do {
            await information?.cancel()
            await core.cancelProactivePreparation()
            // Saved-link deletion is independent of derived-store availability.
            try await watchedLinkStore.remove(link.id)
            await loadWatchedLinks()
            if !(await clearRemovedWatchedContext(prefix: link.sourceIdentity + "#")) {
                watchedLinkError = "The saved page was removed. Some derived updates could not be cleared; they remain ineligible until storage recovers."
            }
        } catch { watchedLinkError = error.localizedDescription }
    }

    private func clearRemovedWatchedContext(prefix: String?) async -> Bool {
        var complete = true
        do {
            if let prefix { try await information?.removeObjects(source: .watchedWeb, prefix: prefix) }
            else { try await information?.removeAllObjects(source: .watchedWeb) }
        } catch { complete = false }
        proactiveSnapshot = nil
        do { try await clearProactiveAndSharedContent() } catch { complete = false }
        do {
            let remaining = try await watchedLinkStore.records().contains(where: \.permitsFetching)
            if !remaining { try await information?.setEnabled(.watchedWeb, enabled: false) }
        } catch { complete = false }
        return complete
    }

    // MARK: - Information cleanup

    func prepareInformationClear() async -> InformationClearReceipt? {
        guard let information else {
            informationError = "Local information storage is unavailable."
            return nil
        }
        do { return try await information.prepareClear() }
        catch { informationError = "Updates could not be prepared for clearing."; return nil }
    }

    func clearInformation(_ receipt: InformationClearReceipt) async {
        guard let information else {
            informationError = "Local information storage is unavailable."
            return
        }
        do {
            try await information.clear(receipt)
            await inspectInformation()
        } catch { informationError = "Updates changed. Review and confirm clearing again." }
    }

    // MARK: - Saved items and extraction

    func loadIfNeeded() async {
        guard !isLoading else { return }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            if let storedItems = try itemStore?.allItems() {
                activityItems = storedItems
                briefing = storedItems.isEmpty ? briefing : DailyBriefingBuilder.make(from: storedItems, name: profileName)
            } else {
                // Production does not manufacture a briefing when no grounded data exists.
                // Preview environments may still inject the Step 1 sample explicitly.
                briefing = briefing.flatMap { Calendar.current.isDateInToday($0.date) ? $0 : nil }
            }
        } catch is CancellationError {
            // A later appearance can retry a cancelled load.
        } catch {
            errorMessage = "Your day couldn’t be loaded. Please try again."
        }
    }

    func understand(text: String) async throws -> SuzzmeUnderstandingResult {
        guard privacy.classify(text).policy != .neverProcess else { throw SuzzmeCoreError.restrictedContent }
        let requestOwner = activeAssistantRequestID
        let voiceOwner = voice.sessionID
        let presentsActivity = [.idle, .success, .error].contains(assistant.state)
            && ownsSummaryPresentation(requestID: requestOwner, voiceSessionID: voiceOwner)
            && !voice.isSpeaking && !voice.isPreparingSpeech
        if presentsActivity { assistant.transition(to: .understanding) }
        let activityRevision = assistant.revision
        defer {
            // A newer interaction can reuse a confirmation request ID. Only
            // this exact presentation may be reset when extraction finishes.
            if presentsActivity, assistant.revision == activityRevision,
               ownsSummaryPresentation(requestID: requestOwner, voiceSessionID: voiceOwner) {
                assistant.reset()
            }
        }
        let fingerprints = try itemStore?.fingerprints() ?? []
        let result = try await understandingPipeline.process(text, existingFingerprints: fingerprints)
        try Task.checkCancellation()
        guard activeAssistantRequestID == requestOwner, voice.sessionID == voiceOwner,
              assistant.revision == activityRevision else { throw CancellationError() }
        lastUnderstandingResult = result
        return result
    }

    @discardableResult
    func saveUnderstandingResult(_ result: SuzzmeUnderstandingResult) throws -> Int {
        guard let itemStore else { throw SuzzmeIntelligenceError.persistenceUnavailable }
        let saved = try itemStore.save(result.items)
        activityItems = try itemStore.allItems()
        briefing = DailyBriefingBuilder.make(from: activityItems, name: profileName)
        return saved
    }

    func updateProfileName(_ name: String) {
        let value = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return }
        UserDefaults.standard.set(value, forKey: "suzzme.profile.name")
        guard let current = briefing else { return }
        let items = current.importantItems + current.upcomingItems + current.carriedOverItems + current.completedItems
        briefing = DailyBriefingBuilder.make(from: items, date: current.date, name: value)
    }

    // MARK: - Assistant questions and action confirmation

    func askSuzzme(_ text: String, speakResponse: Bool = false, requestID: UUID? = nil, confirmationActionID: UUID? = nil, allowScreenContext: Bool = false, customMCPRead: CustomMCPReadRequest? = nil, conversationID: UUID? = nil) async throws -> SuzzmeCoreResponse {
        #if os(iOS)
        let owner = requestID ?? UUID()
        activeAssistantRequestID = owner
        voice.stopSpeech()
        await loadCompanionSummary()
        guard activeAssistantRequestID == owner, !Task.isCancelled else { throw CancellationError() }
        let answer: String
        let count: Int
        if let uid = CompanionSummaryStore.currentUser?.uid, companionAccountID == uid {
            let summaries = [companionSummary].compactMap { $0 } + CompanionSummaryStore.cachedDays(for: uid)
            answer = CompanionSummaryAnswers.answer(text, summaries: summaries)
                ?? "I can help you review your saved Daily Summary, calendar, and reminders. Ask about today, yesterday, or the day before yesterday. Changes to sources and actions are handled on your Mac."
            count = companionSummary?.items.count ?? 0
        } else {
            answer = "Sign into the same Suzzme account as your Mac to read your saved summaries."
            count = 0
        }
        presentedResponse = answer
        assistant.complete(message: answer)
        if speakResponse { voice.speak(answer) }
        return .init(text: answer, route: .localContext, contextCount: count, extractedItems: [])
        #else
        let isReply = SuzzmeActionConfirmation.isAffirmative(text) || SuzzmeActionConfirmation.isCancellation(text)
        let continuesConversation = activeConversationID == conversationID
        let replacesInteraction = !isReply || !continuesConversation
        let previousRequestIDs = Set([pendingConfirmation?.requestID, activeAssistantRequestID].compactMap { $0 })
        let approval = isReply && continuesConversation ? pendingConfirmation : nil
        if let confirmationActionID, approval?.actionID != confirmationActionID { throw SuzzmeCapabilityError.staleRequest }
        // Retire owned narration before a typed reply or replacement can finish.
        // Otherwise its queued didFinish can restore an old confirmation phase.
        voice.stopSpeech()
        let requestID = approval?.requestID ?? requestID ?? UUID()
        if replacesInteraction {
            pendingConfirmation = nil; presentedAction = nil; presentedResponse = nil
            pendingScreenQuestion = nil; presentedScreenGuidance = nil; presentedScreenMetadata = nil
        }
        activeAssistantRequestID = requestID
        activeConversationID = conversationID
        if replacesInteraction {
            for previousRequestID in previousRequestIDs where previousRequestID != requestID {
                #if os(macOS)
                await screenSource.cancel(requestID: previousRequestID)
                #endif
                await core.cancel(requestID: previousRequestID)
                guard activeAssistantRequestID == requestID, !Task.isCancelled else { throw CancellationError() }
            }
        }
        guard activeAssistantRequestID == requestID else { throw CancellationError() }
        #if os(macOS)
        let usesScreen = ScreenContextPolicy.isScreenQuestion(text)
            || (allowScreenContext && !ScreenContextPolicy.isPersonalDayQuestion(text))
        let screenAllowed = ScreenContextPolicy.mayCapture(text, mode: screenPreferences.mode,
            isVoice: speakResponse, explicitlyAllowed: allowScreenContext)
        if usesScreen, screenPreferences.mode != .off || allowScreenContext,
           !screenAllowed || !MacScreenContextSource.isAuthorized {
            pendingScreenQuestion = (requestID, String(text.prefix(2_000)), speakResponse)
            let message = screenConsentMessage ?? "Allow this screen for this question?"
            presentedResponse = message
            assistant.transition(to: .awaitingConfirmation)
            if speakResponse && voice.speaksResponses { voice.speak(message, then: .awaitingConfirmation) }
            return .init(text: message, route: .localContext, contextCount: 0, extractedItems: [])
        }
        let requestScreenSource: (any ScreenContextSource)? = usesScreen && screenAllowed ? screenSource : nil
        #else
        let requestScreenSource: (any ScreenContextSource)? = nil
        #endif
        let isScreenResponse = requestScreenSource != nil || ScreenContextPolicy.isScreenQuestion(text)
        assistant.transition(to: .understanding)
        var completed = false
        defer {
            if activeAssistantRequestID == requestID, !completed { assistant.reset() }
        }
        let fingerprints = try itemStore?.fingerprints() ?? []
        if let subject = FollowUpDraftTask.subject(from: text), customMCPRead == nil,
           !isScreenResponse, confirmationActionID == nil {
            var response = SuzzmeCoreResponse(text: "Enable Gmail message content in Sources to prepare a follow-up draft.",
                                               route: .localContext, contextCount: 0, extractedItems: [])
            if let scope = followUpDraftScope, let followUpCoordinator {
                let tasks = try await followUpCoordinator.enqueue(id: requestID, subject: subject, scope: scope)
                guard followUpDraftScope == scope else {
                    _ = try? await followUpCoordinator.remove(id: requestID, scope: scope)
                    throw CancellationError()
                }
                storedFollowUpDrafts = tasks
                requestFollowUpPreparation()
                response = .init(text: "I’ll look for the exact subject in your selected Gmail inbox and prepare a draft for review.",
                                 route: .localContext, contextCount: 0, extractedItems: [])
                response.followUpDraftTaskID = requestID
            }
            guard activeAssistantRequestID == requestID, !Task.isCancelled else { throw CancellationError() }
            presentedResponse = response.text
            assistant.complete(message: response.text)
            completed = true
            if speakResponse { voice.speak(response.text) }
            return response
        }
        if let target = MeetingPreparationTask.target(from: text), customMCPRead == nil,
           !isScreenResponse, confirmationActionID == nil, let proactive {
            let response: SuzzmeCoreResponse
            if CalendarContextSource.status == .authorized {
                let task = try await proactive.enqueueMeetingTask(id: requestID, target: target)
                if !meetingTasks.contains(where: { $0.id == task.id }) { meetingTasks.insert(task, at: 0) }
                requestMeetingPreparation()
                var queued = SuzzmeCoreResponse(text: "I’ll prepare a brief from today’s Calendar. You can follow it in Background Tasks.",
                                                route: .localContext, contextCount: 0, extractedItems: [])
                queued.meetingTaskID = requestID
                response = queued
            } else {
                response = .init(text: "Enable Calendar access in Sources to queue a meeting brief.",
                                 route: .localContext, contextCount: 0, extractedItems: [])
            }
            guard activeAssistantRequestID == requestID, !Task.isCancelled else { throw CancellationError() }
            presentedResponse = response.text
            assistant.complete(message: response.text)
            completed = true
            if speakResponse { voice.speak(response.text) }
            return response
        }
        let summaryQuery = text.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        let isReadOnlySummaryQuery = !["create ", "delete ", "cancel ", "add ", "reschedule ", "mark "]
            .contains(where: { summaryQuery.hasPrefix($0) })
        let asksAboutHistory = summaryQuery.contains("yesterday")
            && ["summary", "summar", "what did", "what we", "miss"].contains(where: summaryQuery.contains)
        let asksAboutDeadlines = summaryQuery.contains("deadline") || summaryQuery.contains("need my attention")
        if isReadOnlySummaryQuery && (Self.isDailyOverviewRequest(text) || asksAboutHistory || asksAboutDeadlines) {
            let historical = text.localizedCaseInsensitiveContains("yesterday")
            if !historical {
                if let ready = proactiveSnapshot?.briefing,
                   ready.deliveryState != .stale,
                   Calendar.current.isDateInToday(ready.createdAt),
                   Date.now.timeIntervalSince(ready.createdAt) >= 0,
                   Date.now.timeIntervalSince(ready.createdAt) < ProactiveLimits.briefingFreshness {
                    if playbackSummaryRefresh == nil {
                        playbackSummaryRefresh = Task { @MainActor [weak self] in
                            guard let self else { return }
                            defer { self.playbackSummaryRefresh = nil }
                            await self.prepareProactiveBriefing(refresh: true)
                        }
                    }
                } else {
                    await prepareProactiveBriefing(refresh: true)
                }
            }
            guard activeAssistantRequestID == requestID, !Task.isCancelled else { throw CancellationError() }
            let saved = (try? await savedDailyBriefings()) ?? []
            let daysAgo = text.localizedCaseInsensitiveContains("day before yesterday") ? 2 : 1
            var historyCalendar = Calendar.current
            historyCalendar.timeZone = TimeZone(identifier: proactivePreferences.timeZoneIdentifier) ?? .current
            let target = historyCalendar.date(byAdding: .day, value: -daysAgo, to: .now) ?? .now
            let briefing = historical ? saved.first { historyCalendar.isDate($0.informationCutoff, inSameDayAs: target) } : proactiveSnapshot?.briefing
            if let briefing {
                let answer: String
                if asksAboutDeadlines {
                    let items = briefing.items.filter {
                        [.deadline, .reminder, .commitment].contains($0.kind)
                            || $0.summary.localizedCaseInsensitiveContains("deadline")
                            || (summaryQuery.contains("attention") && [.cancellation, .scheduleChange].contains($0.kind))
                    }
                    answer = items.isEmpty ? "No deadlines or requests were included in this saved summary. This only reflects the sources and time window checked."
                        : items.map { "• " + $0.summary }.joined(separator: "\n\n")
                } else {
                    answer = ProactiveIntelligenceEngine.cleanNarrationForDisplay(briefing.narration, limitations: briefing.healthLimitations, for: briefing.createdAt)
                }
                let dated = "Summary · " + briefing.informationCutoff.formatted(date: .complete, time: .omitted) + "\n\n" + answer
                presentedResponse = dated
                assistant.complete(message: dated)
                completed = true
                if speakResponse { voice.speak(dated) }
                return .init(text: dated, route: .localContext, contextCount: briefing.items.count, extractedItems: [])
            }
            if historical {
                let answer = "There is no saved summary for " + target.formatted(date: .complete, time: .omitted) + ". I won’t substitute today’s information for that day."
                presentedResponse = answer
                assistant.complete(message: answer)
                completed = true
                if speakResponse { voice.speak(answer) }
                return .init(text: answer, route: .localContext, contextCount: 0, extractedItems: [])
            }
        }
        let query = SuzzmeContextQuery.infer(from: text)
        let permissionStates = await permissionStates(for: query.sources)
        guard activeAssistantRequestID == requestID, !Task.isCancelled else { throw CancellationError() }
        sourcePermissions.merge(permissionStates) { _, new in new }
        // Local memory, confirmations and settings do not require Apple-source access.
        // Core applies this limitation only if the request reaches source-based answering.
        let unavailableContext = !query.sources.isEmpty && permissionStates.values.allSatisfy({ $0 != .authorized })
            ? unavailableMessage(for: query.sources, states: permissionStates) : nil
        let sources: [any ContextSource] = Self.isDailyOverviewRequest(text)
            ? [calendarSource, remindersSource]
            : contextSources(for: query) + [SuzzmeItemContextSource(items: activityItems)]
        do {
            let resource: SuzzmeResourceContext?
            if let customMCPRead {
                assistant.transition(to: .gatheringContext)
                resource = try await integrations.gateway.readCustomMCP(accountID: customMCPRead.accountID, tool: customMCPRead.tool, arguments: customMCPRead.arguments, requestID: requestID)
                guard activeAssistantRequestID == requestID, !Task.isCancelled else { throw CancellationError() }
            } else { resource = nil }
            let response = try await core.respond(to: text, sources: sources, query: query, requestID: requestID, confirmationActionID: confirmationActionID ?? approval?.actionID, existingFingerprints: fingerprints, contextUnavailableMessage: unavailableContext, profileName: profileName, screenSource: requestScreenSource, visualGuidance: screenPreferences.visualGuidance, explicitResource: resource, conversationID: conversationID) { [weak self] state in
                await MainActor.run {
                    guard self?.activeAssistantRequestID == requestID else { return }
                    self?.assistant.transition(to: state)
                }
            }
            // Provider failures retire gateway authority. Reflect that current
            // state in any already-open Integrations window, too.
            await integrations.load()
            guard activeAssistantRequestID == requestID, !Task.isCancelled else { throw CancellationError() }
            if !isScreenResponse, Self.isDailyOverviewRequest(text) {
                proactiveSnapshot = try? await core.currentProactiveSnapshot()
            }
            invocation.reloadStoredPreferences()
            if !isScreenResponse, proactive != nil {
                proactivePreferences = (try? await core.proactivePreferences()) ?? proactivePreferences
                try await reconcileSummaryDelivery()
                if !proactivePreferences.timeCriticalEnabled { await proactiveNotifications.cancelPending() }
            }
            let capability = await understandingPipeline.capability()
            guard activeAssistantRequestID == requestID else { throw CancellationError() }
            lastUnderstandingResult = SuzzmeUnderstandingResult(
                items: response.extractedItems,
                reasons: Dictionary(uniqueKeysWithValues: response.extractedItems.map { ($0.id, "Processed locally by Suzzme.") }),
                skippedDuplicateCount: 0,
                capability: capability,
                usedOnDeviceModel: response.route == .onDeviceIntelligence
            )
            completed = true
            presentedResponse = response.text
            presentedScreenGuidance = response.spatialReference
            presentedScreenMetadata = response.screenMetadata
            if let action = response.action, action.status == .awaitingConfirmation {
                pendingConfirmation = (action.id, requestID)
                presentedAction = action
                assistant.transition(to: .awaitingConfirmation)
                if speakResponse && voice.speaksResponses { voice.speak(response.text, then: .awaitingConfirmation) }
            } else if speakResponse && voice.speaksResponses {
                voice.speak(response.text)
            } else {
                assistant.complete(after: requestScreenSource == nil ? .seconds(1.5) : .seconds(4))
            }
            if response.action?.status != .awaitingConfirmation { pendingConfirmation = nil; presentedAction = nil }
            return response
        } catch is CancellationError {
            await core.cancel(requestID: requestID)
            guard activeAssistantRequestID == requestID else { throw CancellationError() }
            pendingConfirmation = nil
            presentedAction = nil
            presentedResponse = nil
            presentedScreenGuidance = nil; presentedScreenMetadata = nil
            assistant.fail(message: "That request was cancelled.")
            completed = true
            throw CancellationError()
        } catch {
            guard activeAssistantRequestID == requestID else { throw CancellationError() }
            pendingConfirmation = nil
            presentedAction = nil
            presentedResponse = nil
            presentedScreenGuidance = nil; presentedScreenMetadata = nil
            await core.cancel(requestID: requestID)
            guard activeAssistantRequestID == requestID else { throw CancellationError() }
            assistant.fail(message: error.localizedDescription)
            completed = true
            throw error
        }
        #endif
    }

    /// Presentation adapter only. Ownership is checked before forwarding to the
    /// existing central confirmation/execution/verification path.
    func respondToPresentedAction(id: UUID, owner: UUID, confirmed: Bool) async throws {
        guard pendingConfirmation?.actionID == id, pendingConfirmation?.requestID == owner,
              presentedAction?.id == id else { throw SuzzmeCapabilityError.staleRequest }
        let response = try await askSuzzme(confirmed ? "confirm" : "cancel", confirmationActionID: id, conversationID: activeConversationID)
        guard activeAssistantRequestID == owner, !Task.isCancelled else { throw CancellationError() }
        lastVoiceResponse = response
        lastVoiceResponseRevision = UUID()
    }

    private func permissionStates(for kinds: Set<SuzzmeContextSourceKind>) async -> [SuzzmeContextSourceKind: SuzzmePermissionState] {
        var statuses: [SuzzmeContextSourceKind: SuzzmePermissionState] = [:]
        for kind in kinds { statuses[kind] = await permissions.status(for: kind) }
        return statuses
    }

    private func unavailableMessage(for kinds: Set<SuzzmeContextSourceKind>, states: [SuzzmeContextSourceKind: SuzzmePermissionState]) -> String {
        guard let kind = kinds.first, let state = states[kind] else { return "That source isn’t available right now." }
        let name = switch kind { case .calendar: "Calendar"; case .reminders: "Reminders"; case .contacts: "Contacts" }
        if state == .writeOnly { return "Full \(name) access is needed to verify changes. Upgrade access in Intelligence Sources." }
        return state == .notDetermined ? "Connect \(name) in Intelligence Sources to answer that." : "\(name) access is off. You can enable it in Intelligence Sources."
    }

    /// The only start path for an explicit system or in-app invocation.
    /// It gives VoiceSessionController the same request identity SuzzmeCore
    /// later receives with the final transcript.
    @discardableResult
    // MARK: - Voice invocation and screen consent

    func invokeSuzzme(requestID: UUID = UUID(), conversationID: UUID? = nil) async -> Bool {
        #if os(iOS)
        return await playAvailableCompanionSummary()
        #else
        guard !Task.isCancelled else { return false }
        retireFailedVoiceInvocationIfNeeded()
        if pendingConfirmation != nil, !voice.isListening, let previous = invocation.activeRequestID { invocation.finish(previous) }
        switch invocation.begin(requestID: requestID) {
        case .alreadyActive:
            return false
        case let .started(requestID):
            let scope = conversationID ?? (pendingConfirmation == nil ? nil : activeConversationID)
            voiceConversationID = scope
            voiceApproval = activeConversationID == scope ? pendingConfirmation.map { (requestID, $0.actionID, $0.requestID) } : nil
            activeAssistantRequestID = requestID
            _ = voice.beginSession(id: requestID)
            await voice.start(sessionID: requestID)
            if !voice.isListening {
                invocation.finish(requestID)
                if activeAssistantRequestID == requestID { activeAssistantRequestID = nil }
                return false
            }
            return true
        }
        #endif
    }

    func consumeSystemVoiceInvocationIfNeeded() async {
        guard invocation.consumeSystemVoiceInvocation() else { return }
        _ = await invokeSuzzme()
    }

    func consumeSystemDailySummaryIfNeeded() async {
        guard invocation.consumeSystemDailySummary() else { return }
        await speakCurrentBriefing()
    }

    var currentInteractionID: UUID? { activeAssistantRequestID }
    var currentConversationID: UUID? {
        if let owner = activeAssistantRequestID, owner == voice.sessionID { return voiceConversationID }
        return activeConversationID
    }

    /// Physical key ownership is independent from an async microphone prompt.
    /// A released/superseded chord may never start capture when that prompt returns.
    func beginGlobalPushToTalk(token: UUID) async {
        guard !Task.isCancelled else { return }
        globalPushToTalkToken = token
        await beginTransientVoice(token: token, waitsForRelease: true, allowsScreen: false)
    }

    func endGlobalPushToTalk(token: UUID) {
        guard globalPushToTalkToken == token else { return }
        globalPushToTalkToken = nil
        if transientStartOwner == token { transientStartOwner = nil }
        guard activeAssistantRequestID == token, voice.sessionID == token else { return }
        if voice.isListening {
            voice.stop()
        } else if !voice.isFinalizing && voice.finalizedSessionID == nil {
            // A release before capture started is a cancelled attempt, not
            // an empty recording. Retire permission and recognition callbacks.
            if assistant.state != .error {
                activeAssistantRequestID = pendingConfirmation?.requestID
                voiceConversationID = nil
                voiceApproval = nil
                presentedResponse = nil
                voice.cancel()
                if pendingConfirmation != nil { assistant.transition(to: .awaitingConfirmation) }
            } else {
                presentedResponse = voice.message
            }
        }
        if !voice.isFinalizing && voice.finalizedSessionID == nil {
            invocation.finish(token)
        }
    }

    func invokeTransientVoice() async {
        await beginTransientVoice(token: UUID(), waitsForRelease: false, allowsScreen: false)
    }

    func askAboutCurrentScreen() async {
        await beginTransientVoice(token: UUID(), waitsForRelease: false, allowsScreen: true)
    }

    private func beginTransientVoice(token: UUID, waitsForRelease: Bool, allowsScreen: Bool) async {
        guard !Task.isCancelled else { return }
        transientStartOwner = token
        defer { if transientStartOwner == token { transientStartOwner = nil } }
        let previous = activeAssistantRequestID
        let approval = pendingConfirmation
        voiceConversationID = approval == nil ? nil : activeConversationID
        // Barge-in stops speech through the existing controller. Pending action
        // confirmation remains owned by its original request, never this chord.
        _ = invocation.cancel()
        voice.cancel()
        activeAssistantRequestID = token
        pendingScreenQuestion = nil
        presentedResponse = nil; presentedScreenGuidance = nil; presentedScreenMetadata = nil
        guard case .started = invocation.begin(requestID: token) else { return }
        voiceApproval = approval.map { (token, $0.actionID, $0.requestID) }
        explicitScreenVoiceSessionID = allowsScreen ? token : nil
        _ = voice.beginSession(id: token)
        // Publish an owned wake before awaiting old actor cleanup. This is
        // preparation, never a claim that the microphone is already recording.
        assistant.transition(to: .understanding, message: "Getting ready to listen…")
        presentedResponse = "Getting ready to listen…"
        #if os(macOS)
        if let previous, previous != token { await screenSource.cancel(requestID: previous) }
        #endif
        if approval == nil, let previous, previous != token { await core.cancel(requestID: previous) }
        guard activeAssistantRequestID == token, transientStartOwner == token,
              (!waitsForRelease || globalPushToTalkToken == token), !Task.isCancelled else { return }
        if voice.microphonePermission == .notDetermined || voice.speechPermission == .notDetermined {
            // The app-owned Presence is visible before any contextual OS prompt.
            presentedResponse = "To talk, Suzzme needs microphone and Speech Recognition access. Speech is processed on this device."
            await Task.yield()
        }
        guard activeAssistantRequestID == token, transientStartOwner == token,
              (!waitsForRelease || globalPushToTalkToken == token), !Task.isCancelled else { return }
        await voice.start(sessionID: token, waitsForRelease: waitsForRelease)
        guard activeAssistantRequestID == token else { return }
        if voice.isListening { presentedResponse = nil }
        if !voice.isListening && !voice.isFinalizing && voice.finalizedSessionID == nil {
            presentedResponse = voice.message
            invocation.finish(token)
        }
    }

    func cancelGlobalInteraction() async {
        integrations.clearBrowserHandoff()
        await cancelVoiceSession()
    }

    func invalidateScreenContext() async {
        presentedScreenGuidance = nil; presentedScreenMetadata = nil
        #if os(macOS)
        await screenSource.cancel()
        #endif
    }

    func invalidateScreenContext(requestID: UUID) async {
        guard activeAssistantRequestID == requestID else { return }
        presentedScreenGuidance = nil; presentedScreenMetadata = nil
        #if os(macOS)
        await screenSource.cancel(requestID: requestID)
        #endif
    }

    func respondToScreenConsent(requestID: UUID, granted: Bool) async {
        guard let pending = pendingScreenQuestion, pending.requestID == requestID,
              activeAssistantRequestID == requestID else { return }
        voice.stopSpeech()
        pendingScreenQuestion = nil
        guard granted else {
            invocation.finish(requestID)
            presentedResponse = "I didn’t capture your screen."
            lastVoiceResponse = .init(text: "I didn’t capture your screen.", route: .localContext, contextCount: 0, extractedItems: [])
            lastVoiceResponseRevision = UUID()
            assistant.complete()
            return
        }
        #if os(macOS)
        if !MacScreenContextSource.isAuthorized { _ = MacScreenContextSource.requestAuthorization() }
        guard activeAssistantRequestID == requestID else { return }
        guard MacScreenContextSource.isAuthorized else {
            invocation.finish(requestID)
            presentedResponse = "Screen Recording access is needed for this question. Voice and your other sources still work. Enable Suzzme in System Settings, then ask again."
            lastVoiceResponse = .init(text: presentedResponse ?? "Screen Recording access is needed.", route: .localContext, contextCount: 0, extractedItems: [])
            lastVoiceResponseRevision = UUID()
            assistant.fail(message: presentedResponse)
            return
        }
        do {
            let response = try await askSuzzme(pending.text, speakResponse: pending.speak,
                requestID: requestID, allowScreenContext: true, conversationID: activeConversationID)
            guard activeAssistantRequestID == requestID, !Task.isCancelled else { return }
            lastVoiceResponse = response; lastVoiceResponseRevision = UUID()
        } catch is CancellationError { }
        catch {
            guard activeAssistantRequestID == requestID else { return }
            assistant.fail(message: error.localizedDescription)
        }
        invocation.finish(requestID)
        #endif
    }

    func dismissInteraction(_ requestID: UUID?) async {
        guard let requestID, activeAssistantRequestID == requestID else { return }
        await cancelVoiceSession()
    }

    func cancelVoiceSession() async {
        let currentRequestID = activeAssistantRequestID
        let approvalRequestID = pendingConfirmation?.requestID
        let invocationRequestID = invocation.cancel()
        // Retire UI ownership synchronously, before any actor hop. A late
        // answer or final transcript must not revive an escaped interaction.
        activeAssistantRequestID = nil
        activeConversationID = nil
        voiceConversationID = nil
        pendingConfirmation = nil
        presentedAction = nil
        presentedResponse = nil
        voiceApproval = nil
        globalPushToTalkToken = nil; transientStartOwner = nil; explicitScreenVoiceSessionID = nil
        pendingScreenQuestion = nil; presentedScreenGuidance = nil; presentedScreenMetadata = nil
        _ = invocation.cancel()
        voice.cancel()
        #if os(macOS)
        if let currentRequestID { await screenSource.cancel(requestID: currentRequestID) }
        #endif
        let owners = Set([currentRequestID, approvalRequestID, invocationRequestID].compactMap { $0 })
        for owner in owners { await core.cancel(requestID: owner) }
    }

    func retireFailedVoiceInvocationIfNeeded() {
        guard [.idle, .error].contains(assistant.state), !voice.isListening,
              !voice.isFinalizing, voice.finalizedSessionID == nil,
              globalPushToTalkToken == nil, transientStartOwner == nil,
              let requestID = invocation.activeRequestID else { return }
        invocation.finish(requestID)
    }

    func submitVoiceTranscript(_ text: String, sessionID: UUID) async throws -> SuzzmeCoreResponse {
        guard activeAssistantRequestID == sessionID, submittedVoiceSessionID != sessionID else { throw CancellationError() }
        submittedVoiceSessionID = sessionID
        let reply = SuzzmeActionConfirmation.isAffirmative(text) || SuzzmeActionConfirmation.isCancellation(text)
        let approval = voiceApproval
        if reply {
            guard let approval, approval.sessionID == sessionID,
                  pendingConfirmation?.actionID == approval.actionID,
                  pendingConfirmation?.requestID == approval.requestID else { throw SuzzmeCapabilityError.staleRequest }
        }
        do {
            let explicitlyAllowed = explicitScreenVoiceSessionID == sessionID
            explicitScreenVoiceSessionID = nil
            let response = try await askSuzzme(text, speakResponse: true, requestID: sessionID, confirmationActionID: reply ? approval?.actionID : nil, allowScreenContext: explicitlyAllowed, conversationID: voiceConversationID)
            let responseOwner = reply ? approval?.requestID : sessionID
            guard activeAssistantRequestID == responseOwner, voice.sessionID == sessionID,
                  !Task.isCancelled else { throw CancellationError() }
            lastVoiceResponse = response
            lastVoiceResponseRevision = UUID()
            if response.action?.status != .awaitingConfirmation, pendingScreenQuestion == nil { invocation.finish(sessionID) }
            return response
        } catch {
            invocation.finish(sessionID)
            throw error
        }
    }

    func consumeFinalVoiceTranscript() async {
        guard let text = voice.finalTranscript, let sessionID = voice.finalizedSessionID,
              submittedVoiceSessionID != sessionID else { return }
        do { _ = try await submitVoiceTranscript(text, sessionID: sessionID) }
        catch is CancellationError { }
        catch {
            guard activeAssistantRequestID == sessionID else { return }
            assistant.fail(message: error.localizedDescription)
        }
    }

    // MARK: - Source permissions

    func refreshSourcePermissions() async {
        var statuses: [SuzzmeContextSourceKind: SuzzmePermissionState] = [:]
        for kind in SuzzmeContextSourceKind.allCases { statuses[kind] = await permissions.status(for: kind) }
        sourcePermissions = statuses
    }

    func requestSourcePermission(_ kind: SuzzmeContextSourceKind) async {
        sourcePermissionError = nil
        do { _ = try await permissions.request(kind) }
        catch {
            sourcePermissionError = "\(kind.title) access couldn’t be requested. Please try again, or review Suzzme’s access in system settings."
        }
        await refreshSourcePermissions()
        if sourcePermissions[kind] == .notDetermined, sourcePermissionError == nil {
            sourcePermissionError = "Access has not been granted. Review Suzzme’s access in system settings, then try again."
        }
        guard sourcePermissions[kind] == .authorized else { return }
        // Access and recent-update intake remain separate opt-ins. Contacts
        // have no intake source; granting access must not refresh other sources.
        guard let source = InformationSourceID(rawValue: kind.rawValue) else { return }
        // A permission sheet may not change the main scene's phase on Mac.
        // Refresh only this source if its recent updates were already enabled.
        await refreshInformation(force: true, source: source)
        await prepareProactiveBriefing()
    }

    private func contextSources(for query: SuzzmeContextQuery) -> [any ContextSource] {
        var sources: [any ContextSource] = []
        if query.sources.contains(.calendar) { sources.append(calendarSource) }
        if query.sources.contains(.reminders) { sources.append(remindersSource) }
        return sources
    }


    // MARK: - Personal memory

    func personalMemories() async throws -> [SuzzmeMemoryRecord] { try await memoryStore?.memories() ?? [] }
    func personalMemoryEnabled() async -> Bool { await memoryStore?.isEnabled() ?? false }
    func setPersonalMemoryEnabled(_ enabled: Bool) async { await memoryStore?.setEnabled(enabled) }
    func correctMemory(_ original: SuzzmeMemoryRecord, name: String, detail: String) async throws {
        guard let memoryStore else { throw LongTermMemoryError.disabled }
        _ = try await memoryStore.correct(original, name: name, detail: detail)
        await core.clearSession()
        #if os(macOS)
        requestSummaryRefresh()
        #endif
    }
    func deleteMemory(_ memory: SuzzmeMemoryRecord) async throws { try await memoryStore?.delete(id: memory.id); await core.clearSession() }
    func clearPersonalMemory() async throws { try await memoryStore?.clear(); await core.clearSession() }

    // MARK: - Proactive summaries and notifications

    #if os(macOS)
    private func editionChecks(_ health: [InformationHealth]) -> [String: String] {
        var checks: [String: String] = [:]
        for value in health where value.enabled && InformationSourceID.dailySummarySources.contains(value.source) {
            checks[value.source.rawValue] = value.state == .healthy && value.limited ? "partial" : value.state.rawValue
        }
        if let selected = googleCalendarSelection, selected.enabled, checks["connectedApps"] != nil {
            checks["googleCalendar"] = selected.health.rawValue
        }
        return checks
    }

    private func retryScheduledSources(_ information: InformationEngine, now: Date) async throws {
        guard let saved = try await proactive?.current(now: now).briefing, var edition = saved.edition,
              now < edition.nextDelivery, !edition.retrySources.isEmpty else { return }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: edition.timeZoneIdentifier) ?? .current
        let failed = edition.retrySources
        let revision = summaryAccessRevision
        try await information.refresh(sources: failed, force: true, supersede: true, now: now,
            briefingCutoff: saved.informationCutoff, briefingCalendar: calendar)
        let checks = editionChecks(try await information.health())
        guard revision == summaryAccessRevision else { throw CancellationError() }
        try Task.checkCancellation()
        for id in failed { edition.checks[id.rawValue] = checks[id.rawValue] ?? "disabled" }
        if failed.contains(.connectedApps) { edition.checks["googleCalendar"] = checks["googleCalendar"] ?? "disabled" }
        let sources: [any ContextSource] = [calendarSource, remindersSource, SuzzmeItemContextSource(items: activityItems)]
        _ = try await core.prepareProactiveBriefing(from: sources, now: now, profileName: profileName,
            rememberInSession: false, calendar: calendar, summaryCutoff: saved.informationCutoff, edition: edition)
    }

    /// Scheduled work uses the same permitted sources and summary coordinator.
    /// It never enters the interactive request, action, screen or voice paths.
    func runScheduledBriefing(_ slot: ScheduledBriefingSlot) async throws -> ScheduledBriefingOutput {
        guard let information, proactive != nil, let itemStore else { throw ScheduledBriefingRunError.unavailable }
        guard !isRefreshingInformation, !isPreparingBriefing, !isLoading else { throw ScheduledBriefingRunError.busy }
        let summaryOwnerUID = CompanionSummaryStore.currentUser?.uid
        let requestOwner = activeAssistantRequestID
        let voiceOwner = voice.sessionID
        try requireBackgroundSummaryOwnership(requestID: requestOwner, voiceSessionID: voiceOwner)
        isRefreshingInformation = true
        isPreparingBriefing = true
        defer { isRefreshingInformation = false; isPreparingBriefing = false }

        let preferences = try await core.proactivePreferences()
        guard preferences.dailyBriefingEnabled else { throw ScheduledBriefingRunError.disabled }
        try requireBackgroundSummaryOwnership(requestID: requestOwner, voiceSessionID: voiceOwner)
        activityItems = try itemStore.allItems()
        // InformationEngine checks enablement and authorization again before
        // fetching and committing. This does not request any new permissions.
        let runTime = Date.now
        let cutoff = slot.manualRequestID == nil ? slot.scheduledAt : runTime
        if slot.manualRequestID != nil { try await retryScheduledSources(information, now: runTime) }
        try await information.refresh(sources: InformationSourceID.dailySummarySources, force: true, now: runTime,
                                      briefingCutoff: cutoff, briefingCalendar: slot.schedule.calendar)
        try requireBackgroundSummaryOwnership(requestID: requestOwner, voiceSessionID: voiceOwner)
        let sources: [any ContextSource] = [calendarSource, remindersSource, SuzzmeItemContextSource(items: activityItems)]
        let checks = editionChecks(try await information.health())
        let edition = slot.manualRequestID == nil ? ScheduledSummaryEdition(key: slot.key,
            timeZoneIdentifier: slot.schedule.timeZoneIdentifier, nextDelivery: slot.schedule.nextSlot(after: slot.scheduledAt).scheduledAt,
            checks: checks) : nil
        _ = try await core.prepareProactiveBriefing(from: sources, now: runTime, profileName: profileName,
            rememberInSession: false, calendar: slot.schedule.calendar, summaryCutoff: cutoff, edition: edition)
        try requireBackgroundSummaryOwnership(requestID: requestOwner, voiceSessionID: voiceOwner)
        let health = try await information.health()
        let currentPreferences = try await core.proactivePreferences()
        // Permission revalidation is the last suspension before publication.
        // Recent source rows keep their own inspection/revalidation boundary.
        let snapshot = try await core.currentProactiveSnapshot()
        try requireBackgroundSummaryOwnership(requestID: requestOwner, voiceSessionID: voiceOwner)
        guard currentPreferences.dailyBriefingEnabled else { throw ScheduledBriefingRunError.disabled }
        guard currentPreferences.briefingHour == slot.schedule.hour,
              currentPreferences.briefingMinute == slot.schedule.minute else { throw CancellationError() }
        proactiveSnapshot = snapshot
        proactivePreferences = currentPreferences
        informationHealth = health
        proactiveError = nil
        await publishCompanionSummary(snapshot, ownerUID: summaryOwnerUID)
        scheduledBriefingNoticeID = snapshot.briefing == nil ? nil : UUID()
        let contributingSources = Set((snapshot.dailyContext?.activeEntries ?? []).map(\.source))
        let limitations = max(snapshot.dailyContext?.sourceLimitations.count ?? 0,
                             health.filter { $0.enabled && $0.state != .healthy }.count)
        return ScheduledBriefingOutput(generatedAt: snapshot.generatedAt, briefingID: snapshot.briefing?.id,
            itemCount: snapshot.briefing?.items.count ?? 0, sourceCount: contributingSources.count,
            limitationCount: limitations)
    }

    private func requireBackgroundSummaryOwnership(requestID: UUID?, voiceSessionID: UUID) throws {
        try Task.checkCancellation()
        guard activeAssistantRequestID == requestID, voice.sessionID == voiceSessionID,
              [.idle, .success, .error].contains(assistant.state),
              pendingConfirmation == nil, pendingScreenQuestion == nil,
              transientStartOwner == nil, globalPushToTalkToken == nil,
              !voice.isListening, !voice.isFinalizing, !voice.isSpeaking, !voice.isPreparingSpeech else {
            throw ScheduledBriefingRunError.busy
        }
    }

    /// A quiet refresh uses cached sources plus the source that just changed.
    /// A superseding verified read can proceed while an older model call unwinds.
    func refreshAutomaticSummary(sources: Set<InformationSourceID>, verifiedOnly: Bool) async -> Bool {
        guard allowsAutomaticPreparation else { return true }
        guard let information else { return true }
        guard !isPreparingBriefing, verifiedOnly || !isRefreshingInformation, !isLoading, !Task.isCancelled else { return false }
        let ownerUID = CompanionSummaryStore.currentUser?.uid
        let accessRevision = summaryAccessRevision
        if verifiedOnly { automaticPreviewTask?.cancel(); automaticPreviewTask = nil }
        let cutoff = Date.now
        if verifiedOnly { isPreparingBriefing = true }
        var ownsPreparation = verifiedOnly
        defer { if ownsPreparation { isPreparingBriefing = false } }
        do {
            if !sources.isEmpty {
                try await information.refresh(sources: sources, force: true, supersede: verifiedOnly,
                    now: cutoff, briefingCutoff: cutoff, verifiedOnly: verifiedOnly, preserveHealth: !verifiedOnly)
            }
            try Task.checkCancellation()
            guard accessRevision == summaryAccessRevision,
                  CompanionSummaryStore.currentUser?.uid == ownerUID, allowsAutomaticPreparation else { return true }
            if !ownsPreparation {
                guard !isPreparingBriefing, !isRefreshingInformation, !isLoading else { return false }
                isPreparingBriefing = true
                ownsPreparation = true
            }
            let context: [any ContextSource] = [calendarSource, remindersSource, SuzzmeItemContextSource(items: activityItems)]
            let snapshot = try await core.prepareProactiveBriefing(from: context, profileName: profileName,
                rememberInSession: false, summaryCutoff: cutoff)
            let health = try await information.health()
            try Task.checkCancellation()
            guard accessRevision == summaryAccessRevision,
                  CompanionSummaryStore.currentUser?.uid == ownerUID, allowsAutomaticPreparation else { return true }
            informationHealth = health
            proactiveSnapshot = snapshot
            proactiveError = nil
            await deliverTimeCriticalItems(snapshot)
            guard proactivePreferences.dailyBriefingEnabled || sharesPreparedReviewsWithIPhone else { return true }
            await publishCompanionSummary(snapshot, ownerUID: ownerUID, includePreviews: false, onlyIfChanged: true)
            if let ownerUID, CompanionSummarySharing.previewsEnabled(for: ownerUID),
               !verifiedOnly || !sources.contains(.whatsapp) {
                automaticPreviewTask?.cancel()
                automaticPreviewTask = Task { [weak self] in
                    guard !Task.isCancelled else { return }
                    await self?.publishCompanionSummary(snapshot, ownerUID: ownerUID, onlyIfChanged: true)
                }
            }
            return true
        } catch is CancellationError {
            return true
        } catch ProactiveError.disabled {
            return true
        } catch {
            proactiveError = "Your latest refresh couldn’t finish. Your previous summary is still available."
            return true
        }
    }

    var allowsAutomaticPreparation: Bool {
        proactivePreferences.dailyBriefingEnabled || proactivePreferences.preparedAssistanceEnabled || proactivePreferences.timeCriticalEnabled
    }
    #endif

    func loadProactiveState() async {
        guard proactive != nil else { return }
        #if os(macOS)
        if let uid = CompanionSummaryStore.currentUser?.uid, CompanionSummarySharing.needsRemoval(for: uid) {
            await removeSharedCompanionSummary()
        }
        #endif
        do {
            proactivePreferences = try await core.proactivePreferences()
            proactiveSnapshot = try await core.currentProactiveSnapshot()
            if let snapshot = proactiveSnapshot,
               (snapshot.briefing.map { $0.lookbackStart == nil } == true || snapshot.dailyContext?.entries.contains(where: { entry in
                   guard let source = InformationSourceID(rawValue: entry.source) else { return true }
                   return !InformationSourceID.dailySummarySources.contains(source)
               }) == true) {
                proactiveSnapshot = nil
                await prepareProactiveBriefing()
            }
            try await reconcileSummaryDelivery()
            proactiveError = nil
        } catch {
            // Failed authority revalidation must withhold previously rendered
            // derived facts, while keeping their saved source history intact.
            proactiveSnapshot = nil
            proactiveError = "Your proactive intelligence settings are unavailable right now."
        }
    }

    func savedDailyBriefings() async throws -> [ProactiveBriefing] {
        guard let proactive else { return [] }
        return try await proactive.savedBriefings()
    }

    func prepareProactiveBriefing(showActivity: Bool = false, background: Bool = false,
                                  refresh: Bool = false,
                                  refreshSources: Set<InformationSourceID> = InformationSourceID.dailySummarySources) async {
        #if os(iOS)
        await loadCompanionSummary()
        return
        #else
        guard proactive != nil, !Task.isCancelled else { return }
        if isPreparingBriefing {
            // Join the existing refresh rather than queue another complete
            // source ingestion for every tap or screen appearance.
            while isPreparingBriefing {
                do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
            }
            return
        }
        guard !isPreparingBriefing, !Task.isCancelled else { return }
        #if os(macOS)
        let summaryOwnerUID = CompanionSummaryStore.currentUser?.uid
        #endif
        let presentationOwner = activeAssistantRequestID
        let voiceOwner = voice.sessionID
        isPreparingBriefing = true
        proactiveError = nil
        if showActivity, !Task.isCancelled, ownsSummaryPresentation(requestID: presentationOwner, voiceSessionID: voiceOwner) { assistant.transition(to: .gatheringContext) }
        defer { isPreparingBriefing = false }
        do {
            if showActivity || refresh, let information {
                let cutoff = Date.now
                if showActivity || refreshSources == [.connectedApps] {
                    try await retryScheduledSources(information, now: cutoff)
                }
                try await information.refresh(sources: refreshSources, force: true, supersede: true,
                                              now: cutoff, briefingCutoff: cutoff)
                await inspectInformation()
            }
            try Task.checkCancellation()
            let sources: [any ContextSource] = [calendarSource, remindersSource, SuzzmeItemContextSource(items: activityItems)]
            if showActivity, ownsSummaryPresentation(requestID: presentationOwner, voiceSessionID: voiceOwner) { assistant.transition(to: .reasoning) }
            let snapshot = try await core.prepareProactiveBriefing(from: sources, profileName: profileName, rememberInSession: !background)
            try Task.checkCancellation()
            if background { try requireBackgroundSummaryOwnership(requestID: presentationOwner, voiceSessionID: voiceOwner) }
            proactiveSnapshot = snapshot
            proactivePreferences = try await core.proactivePreferences()
            if background { try requireBackgroundSummaryOwnership(requestID: presentationOwner, voiceSessionID: voiceOwner) }
            #if os(macOS)
            await publishCompanionSummary(snapshot, ownerUID: summaryOwnerUID)
            #endif
            if showActivity, !Task.isCancelled, ownsSummaryPresentation(requestID: presentationOwner, voiceSessionID: voiceOwner) { assistant.complete(message: snapshot.briefing == nil ? "Nothing new needs your attention." : "Your briefing is ready.") }
            await deliverTimeCriticalItems(snapshot)
        } catch ProactiveError.disabled {
            proactiveSnapshot = nil
            if showActivity, ownsSummaryPresentation(requestID: presentationOwner, voiceSessionID: voiceOwner) { assistant.reset() }
        } catch is CancellationError {
            if showActivity, ownsSummaryPresentation(requestID: presentationOwner, voiceSessionID: voiceOwner) { assistant.reset() }
        } catch {
            proactiveError = "Your latest refresh couldn’t finish. Your previous summary is still available."
            if showActivity, ownsSummaryPresentation(requestID: presentationOwner, voiceSessionID: voiceOwner) { assistant.fail(message: proactiveError) }
        }
        #endif
    }

    private func ownsSummaryPresentation(requestID: UUID?, voiceSessionID: UUID) -> Bool {
        activeAssistantRequestID == requestID && voice.sessionID == voiceSessionID
            && voice.canStartSpeech && transientStartOwner == nil && globalPushToTalkToken == nil
            && assistant.state != .awaitingConfirmation
    }

    func updateProactivePreferences(_ value: ProactivePreferences) async {
        guard proactive != nil else { return }
        do {
            let validated = value.validated()
            if validated.timeCriticalEnabled && !proactivePreferences.timeCriticalEnabled {
                _ = await proactiveNotifications.requestAuthorization()
            }
            try await core.updateProactivePreferences(validated)
            proactivePreferences = validated
            await saveCompanionSchedule(from: validated)
            try await reconcileSummaryDelivery()
            if !validated.timeCriticalEnabled { await proactiveNotifications.cancelPending() }
            if !validated.dailyBriefingEnabled {
                proactiveSnapshot = nil
                #if os(macOS)
                dismissScheduledBriefingNotice()
                if !validated.timeCriticalEnabled {
                    if let uid = CompanionSummaryStore.currentUser?.uid {
                        CompanionSummarySharing.setEnabled(false, for: uid)
                        sharesSummaryWithIPhone = false
                    }
                    await removeSharedCompanionSummary()
                }
                #endif
            }
            await core.cancelProactivePreparation()
            if validated.dailyBriefingEnabled || validated.preparedAssistanceEnabled || validated.timeCriticalEnabled {
                await prepareProactiveBriefing()
            }
        } catch {
            proactiveError = "That proactive intelligence setting couldn’t be saved."
        }
    }

    private func reconcileSummaryDelivery() async throws {
        #if os(iOS)
        await reconcileIPhoneSummaryReminder()
        #else
        try await proactiveNotifications.reconcileSummary(proactivePreferences)
        summaryNotificationsAuthorized = await proactiveNotifications.summaryNotificationsAuthorized
        #endif
    }

    func requestSummaryNotificationAuthorization() async {
        _ = await proactiveNotifications.requestAuthorization()
        do { try await reconcileSummaryDelivery() }
        catch { proactiveError = "Daily Summary notifications couldn’t be scheduled. You can still open your summary." }
    }

    private(set) var isRefreshingSummaryForPlayback = false
    private var playbackSummaryRefresh: Task<Void, Never>?

    func currentMorningDigestScript() -> MorningDigestScript? {
        guard let briefing = proactiveSnapshot?.briefing, briefing.deliveryState != .stale else { return nil }
        return MorningDigestComposer.compose(
            from: briefing,
            profileName: profileName.isEmpty ? nil : profileName
        )
    }

    func speakCurrentBriefing() async {
        #if os(iOS)
        _ = await playAvailableCompanionSummary()
        #else
        if voice.hasPendingOrPlayingSpeech {
            voice.stopSpeech()
            return
        }
        guard !isRefreshingSummaryForPlayback else { return }
        isRefreshingSummaryForPlayback = true
        defer { isRefreshingSummaryForPlayback = false }
        let owner = activeAssistantRequestID
        let voiceOwner = voice.sessionID
        guard !Task.isCancelled, ownsSummaryPresentation(requestID: owner, voiceSessionID: voiceOwner) else { return }
        if let briefing = proactiveSnapshot?.briefing,
           briefing.deliveryState != .stale,
           !briefing.narration.isEmpty,
           Date.now.timeIntervalSince(briefing.createdAt) >= 0,
           (briefing.edition?.nextDelivery ?? .distantPast) > Date.now ||
            (Date.now.timeIntervalSince(briefing.createdAt) < ProactiveLimits.briefingFreshness && Calendar.current.isDateInToday(briefing.createdAt)) {
            // Do not put source I/O, inference or upload ahead of playback.
            // Keep this utterance immutable while a newer summary is prepared.
            voice.speakBriefing(briefing.narration, id: briefing.id)
            if playbackSummaryRefresh == nil {
                playbackSummaryRefresh = Task { @MainActor [weak self] in
                    guard let self else { return }
                    defer { self.playbackSummaryRefresh = nil }
                    await self.prepareProactiveBriefing(refresh: true)
                }
            }
            return
        }
        await prepareProactiveBriefing(showActivity: true)
        guard !Task.isCancelled, ownsSummaryPresentation(requestID: owner, voiceSessionID: voiceOwner),
              let briefing = proactiveSnapshot?.briefing,
              briefing.deliveryState != .stale else { return }

        let narration = briefing.narration
        guard !narration.isEmpty else { return }
        voice.speakBriefing(narration, id: briefing.id)
        #endif
    }

    func consumeBriefingVoiceLifecycle() async {
        #if os(iOS)
        voice.acknowledgeBriefingLifecycle()
        return
        #else
        defer { voice.acknowledgeBriefingLifecycle() }
        do {
            if let id = voice.completedBriefingID {
                try await core.markBriefingDelivered(id: id, partial: false)
            } else if let id = voice.interruptedBriefingID {
                try await core.markBriefingDelivered(id: id, partial: true)
            }
            proactiveSnapshot = try await core.currentProactiveSnapshot()
        } catch {
            proactiveSnapshot = nil
            proactiveError = "Briefing progress couldn’t be saved."
        }
        #endif
    }

    func cancelProactivePreparation(respectingTaskCancellation: Bool = false) async {
        guard !respectingTaskCancellation || !Task.isCancelled else { return }
        await core.cancelProactivePreparation(respectingTaskCancellation: respectingTaskCancellation)
    }

    func dismissOpportunity(_ opportunity: SuzzmeOpportunity) async {
        do {
            try await core.dismissOpportunity(id: opportunity.id)
            proactiveSnapshot = try await core.currentProactiveSnapshot()
        } catch {
            proactiveSnapshot = nil
            proactiveError = "That opportunity couldn’t be dismissed."
        }
    }

    #if os(macOS)
    func setMeetingPreparationAvailable(_ available: Bool) {
        meetingPreparationAvailable = available
        if available {
            requestMeetingPreparation()
            requestFollowUpPreparation(verifyReady: true)
        } else {
            meetingPreparationWorker?.cancel()
            followUpWorker?.cancel()
        }
    }

    func requestMeetingPreparation() {
        meetingPreparationRequested = true
        guard meetingPreparationAvailable, meetingPreparationWorker == nil, let proactive else { return }
        meetingPreparationWorker = Task { [weak self] in
            guard let self else { return }
            defer {
                self.meetingPreparationWorker = nil
                if self.meetingPreparationRequested && self.meetingPreparationAvailable { self.requestMeetingPreparation() }
            }
            while self.meetingPreparationRequested, !Task.isCancelled {
                self.meetingPreparationRequested = false
                do {
                    try await self.queueDueMeetingRoutine(using: proactive)
                    let tasks = try await proactive.prepareMeetingTasks(source: self.calendarSource)
                    guard !Task.isCancelled else { return }
                    if !self.meetingPreparationRequested {
                        let changed = self.meetingTasks.map(\.id) != tasks.map(\.id)
                            || self.meetingTasks.map(\.result) != tasks.map(\.result)
                        self.meetingTasks = tasks
                        if changed, self.sharesPreparedReviewsWithIPhone { self.requestSummaryRefresh() }
                    }
                    self.meetingTaskError = nil
                } catch is CancellationError {
                    return
                } catch {
                    self.meetingTaskError = "Meeting preparation couldn’t finish. Refresh the tasks to try again."
                }
            }
        }
    }

    func checkMeetingRoutineDue() {
        guard meetingRoutine.enabled else { return }
        if meetingRoutineTimeZone != TimeZone.current.identifier
            || (CalendarContextSource.status == .authorized && nextMeetingRoutineRun.map { $0 <= .now } == true) {
            requestMeetingPreparation()
        }
    }

    func saveMeetingRoutine(_ routine: MeetingPreparationRoutine) async throws {
        guard let proactive else { throw ProactiveError.invalidState }
        meetingRoutineRevision = UUID()
        try await proactive.saveMeetingRoutine(routine)
        meetingRoutine = routine
        requestMeetingPreparation()
    }

    private func queueDueMeetingRoutine(using proactive: ProactiveIntelligenceEngine) async throws {
        let revision = meetingRoutineRevision
        let (routine, previousDays) = try await proactive.meetingRoutine()
        try Task.checkCancellation()
        guard revision == meetingRoutineRevision else { return }
        let now = Date.now
        let timeZone = TimeZone.current.identifier
        let schedule = MeetingPreparationSchedule(routine: routine, timeZoneIdentifier: timeZone)
        var queuedDays = previousDays
        if CalendarContextSource.status == .authorized,
           let slot = schedule.nextSlot(at: now, queuedDays: queuedDays), slot.scheduledAt <= now,
           let endOfDay = slot.schedule.calendar.dateInterval(of: .day, for: slot.localDay)?.end {
            let day = schedule.dayKey(slot)
            if try await proactive.queueScheduledMeeting(routine: routine, day: day, expiresAt: endOfDay, now: now) {
                queuedDays.insert(day)
            }
        }
        try Task.checkCancellation()
        guard revision == meetingRoutineRevision else { return }
        meetingRoutine = routine
        meetingRoutineTimeZone = timeZone
        nextMeetingRoutineRun = schedule.nextSlot(at: now, queuedDays: queuedDays)?.scheduledAt
    }

    func cancelMeetingTask(_ id: UUID) async {
        do {
            if let proactive {
                meetingTasks = try await proactive.cancelMeetingTask(id: id)
                requestMeetingPreparation()
                if sharesPreparedReviewsWithIPhone { requestSummaryRefresh() }
            }
        } catch {
            meetingTaskError = "That task couldn’t be removed. Try again."
        }
    }

    private var followUpDraftScope: String? {
        guard informationHealth.contains(where: { $0.source == .gmail && $0.enabled }) else { return nil }
        return gmailAccount.followUpDraftScope
    }

    var followUpDrafts: [FollowUpDraftTask] {
        guard let scope = followUpDraftScope else { return [] }
        return storedFollowUpDrafts.filter { $0.scope == scope && $0.expiresAt > .now }
    }

    func requestFollowUpPreparation(retryUnavailable: Bool = false, verifyReady: Bool = false) {
        followUpRefreshRequested = true
        followUpRetryRequested = followUpRetryRequested || retryUnavailable
        followUpVerificationRequested = followUpVerificationRequested || verifyReady
        guard meetingPreparationAvailable, followUpWorker == nil, let followUpCoordinator else { return }
        followUpWorker = Task { [weak self] in
            guard let self else { return }
            defer {
                self.followUpWorker = nil
                if self.followUpRefreshRequested && self.meetingPreparationAvailable { self.requestFollowUpPreparation() }
            }
            while self.followUpRefreshRequested, !Task.isCancelled {
                self.followUpRefreshRequested = false
                let retry = self.followUpRetryRequested
                let verify = self.followUpVerificationRequested
                self.followUpRetryRequested = false
                self.followUpVerificationRequested = false
                guard let scope = self.followUpDraftScope else {
                    self.storedFollowUpDrafts = []
                    self.followUpDraftError = nil
                    continue
                }
                do {
                    let stored = try await followUpCoordinator.tasks(scope: scope)
                    guard !Task.isCancelled, self.followUpDraftScope == scope else { continue }
                    if !self.followUpRefreshRequested { self.storedFollowUpDrafts = stored }
                    let tasks = try await followUpCoordinator.prepare(scope: scope, retryUnavailable: retry, verifyReady: verify)
                    guard !Task.isCancelled, self.followUpDraftScope == scope else { continue }
                    if !self.followUpRefreshRequested { self.storedFollowUpDrafts = tasks }
                    self.followUpDraftError = nil
                } catch is CancellationError {
                    return
                } catch {
                    if self.followUpDraftScope == scope { self.followUpDraftError = "Follow-up drafts couldn’t be loaded." }
                }
            }
        }
    }

    func removeFollowUpDraft(id: UUID) async {
        guard let scope = followUpDraftScope, let followUpCoordinator else { return }
        do {
            let tasks = try await followUpCoordinator.remove(id: id, scope: scope)
            guard followUpDraftScope == scope else { return }
            storedFollowUpDrafts = tasks
            requestFollowUpPreparation()
        } catch { followUpDraftError = "That draft couldn’t be removed." }
    }

    func reviewFollowUpDraft(id: UUID, replacing previousText: String? = nil,
                             with editedText: String? = nil) async throws -> FollowUpDraftTask.Draft {
        guard let scope = followUpDraftScope, let followUpCoordinator else { throw FollowUpDraftCoordinator.ReviewError.unavailable }
        defer { requestFollowUpPreparation() }
        let draft = try await followUpCoordinator.review(id: id, scope: scope, replacing: previousText, with: editedText)
        guard followUpDraftScope == scope, !Task.isCancelled else { throw CancellationError() }
        return draft
    }

    private func clearDelegatedTaskPresentation() {
        meetingPreparationRequested = false
        meetingPreparationWorker?.cancel()
        meetingTasks = []
        followUpRefreshRequested = false
        followUpRetryRequested = false
        followUpVerificationRequested = false
        followUpWorker?.cancel()
        storedFollowUpDrafts = []
        followUpDraftError = nil
    }

    var preparedCalendar: CalendarPreparation? {
        guard proactivePreferences.preparedAssistanceEnabled,
              sourcePermissions[.calendar] == .authorized, CalendarContextSource.status == .authorized else { return nil }
        return proactiveSnapshot?.calendarPreparation?.current(at: .now)
    }

    func reviewCalendarMove(_ move: CalendarPreparation.Move, to option: DateInterval) async throws -> SuzzmeActionPlan {
        guard preparedCalendar?.conflict?.move == move, pendingConfirmation == nil, !voice.isListening else {
            throw SuzzmeCapabilityError.staleRequest
        }
        var calendar = Calendar.current
        if let identifier = preparedCalendar?.timeZoneIdentifier, let zone = TimeZone(identifier: identifier) {
            calendar.timeZone = zone
        }
        let now = Date.now
        guard let day = calendar.dateInterval(of: .day, for: now),
              let read = try? await calendarSource.preparationSnapshot(in: day),
              let liveMove = ProactiveIntelligenceEngine.prepareCalendar(items: read.items, complete: read.complete, now: now,
                                                                        calendar: calendar)?.conflict?.move,
              liveMove.fingerprint == move.fingerprint, liveMove.eventIdentifier == move.eventIdentifier,
              liveMove.options.contains(option) else { throw SuzzmeCapabilityError.slotUnavailable }
        return try await core.reviewCalendarMove(liveMove, to: option)
    }

    func confirmCalendarMove(_ plan: SuzzmeActionPlan) async throws {
        guard proactivePreferences.preparedAssistanceEnabled else {
            await core.cancel(requestID: plan.requestID)
            throw SuzzmeCapabilityError.staleRequest
        }
        let result = try await core.confirmCalendarMove(plan)
        guard result.status == .success, result.evidence?.verification == .verified else {
            throw SuzzmeCapabilityError.verificationFailed
        }
        requestSummaryRefresh(source: .calendar)
    }

    func cancelCalendarMove(_ plan: SuzzmeActionPlan) async {
        await core.cancel(requestID: plan.requestID)
    }
    #endif

    func scheduleFocusBlock(_ block: ProposedFocusBlock, reviewedSnapshot: DailyContextSnapshot) async -> Bool {
        do {
            guard await permissions.status(for: .calendar) == .authorized,
                  proactiveSnapshot?.dailyContext == reviewedSnapshot,
                  !scheduledFocusBlockIDs.contains(block.id), !isPreparingBriefing, presentedAction == nil,
                  (0..<ProactiveLimits.briefingFreshness).contains(Date.now.timeIntervalSince(reviewedSnapshot.generatedAt))
            else { return false }
            let result = try await core.scheduleFocusBlock(title: block.title, start: block.startDate, end: block.endDate)
            if result.status == .success {
                scheduledFocusBlockIDs.insert(block.id)
                await refreshInformation(force: true, source: .calendar)
                await prepareProactiveBriefing(showActivity: false)
                return true
            }
            return false
        } catch {
            return false
        }
    }

    var currentPrimaryObjective: DailyFocusObjective? {
        let entries = proactiveSnapshot?.dailyContext?.entries ?? []
        guard !entries.isEmpty else { return nil }
        let timeline = DayPlannerEngine.analyze(entries: entries, now: .now)
        return timeline.primaryObjective
    }

    func startFocusSession(for block: ProposedFocusBlock) {
        let now = Date.now
        let duration = TimeInterval(block.durationMinutes * 60)
        let end = now.addingTimeInterval(duration)
        activeFocusActivity = MacFocusActivity(
            id: block.id,
            title: block.title,
            targetTasks: block.suggestedTasks,
            startDate: now,
            endDate: end,
            isPaused: false
        )
    }

    func startFocusSession(for objective: DailyFocusObjective, durationMinutes: Int = 25) {
        let now = Date.now
        let duration = TimeInterval(durationMinutes * 60)
        let end = now.addingTimeInterval(duration)
        activeFocusActivity = MacFocusActivity(
            id: UUID(),
            title: objective.title,
            targetTasks: [objective.reason],
            startDate: now,
            endDate: end,
            isPaused: false
        )
    }

    func stopFocusSession() {
        activeFocusActivity = nil
    }

    func extendFocusSession(minutes: Int = 5) {
        guard let current = activeFocusActivity else { return }
        let baseEnd = current.isPaused ? (current.pausedRemainingSeconds.map { Date.now.addingTimeInterval($0) } ?? current.endDate) : current.endDate
        activeFocusActivity = MacFocusActivity(
            id: current.id,
            title: current.title,
            targetTasks: current.targetTasks,
            startDate: current.startDate,
            endDate: baseEnd.addingTimeInterval(TimeInterval(minutes * 60)),
            isPaused: current.isPaused,
            pausedRemainingSeconds: current.isPaused ? (current.remainingSeconds + TimeInterval(minutes * 60)) : nil
        )
    }

    func togglePauseFocusSession() {
        guard let current = activeFocusActivity else { return }
        if current.isPaused {
            activeFocusActivity = current.resumed()
        } else {
            activeFocusActivity = current.paused()
        }
    }

    func playBriefingFromNotch() {
        Task { @MainActor in
            await speakCurrentBriefing()
        }
    }

    /// Explicit recovery resets preferences too; never invoked automatically.
    func resetProactiveData() async {
        #if os(macOS)
        scheduledBriefing.setEnabled(false)
        dismissScheduledBriefingNotice()
        clearDelegatedTaskPresentation()
        meetingRoutineRevision = UUID()
        meetingRoutine = .init()
        nextMeetingRoutineRun = nil
        #endif
        do {
            try await core.resetProactiveData()
            await proactiveNotifications.cancelPending()
            proactiveSnapshot = nil
            #if os(macOS)
            await removeSharedCompanionSummary()
            #endif
            proactivePreferences = try await core.proactivePreferences()
            try await reconcileSummaryDelivery()
            proactiveError = nil
        } catch { proactiveError = "Proactive data could not be reset. Please try again." }
    }

    func clearProactiveContent() async {
        #if os(macOS)
        scheduledBriefing.cancelCurrentRun()
        dismissScheduledBriefingNotice()
        #endif
        do {
            try await clearProactiveAndSharedContent()
            proactiveSnapshot = try await core.currentProactiveSnapshot()
        } catch {
            proactiveSnapshot = nil
            proactiveError = "Proactive intelligence data couldn’t be cleared."
        }
    }

    private func clearProactiveAndSharedContent() async throws {
        #if os(macOS)
        summaryAccessRevision = UUID()
        automaticPreviewTask?.cancel()
        clearDelegatedTaskPresentation()
        #endif
        try await core.clearProactiveContent()
        #if os(macOS)
        await removeSharedCompanionSummary()
        #endif
    }

    // MARK: - iPhone companion summary

    @discardableResult
    func readCompanionSummaryAloud() -> Bool {
        if voice.hasPendingOrPlayingSpeech { voice.stopSpeech(); return false }
        guard let uid = CompanionSummaryStore.currentUser?.uid, companionAccountID == uid,
              let summary = companionSummary ?? CompanionSummaryStore.cached(for: uid),
              summary.isValid, voice.speaksResponses, voice.canStartSpeech else { return false }
        let spoken = ProactiveIntelligenceEngine.cleanNarrationForDisplay(summary.narration, limitations: summary.limitations)
        voice.speakBriefing(spoken)
        return voice.hasPendingOrPlayingSpeech
    }

    private func playAvailableCompanionSummary() async -> Bool {
        guard !Task.isCancelled, let uid = CompanionSummaryStore.currentUser?.uid, voice.speaksResponses else { return false }
        if voice.hasPendingOrPlayingSpeech { voice.stopSpeech(); return false }
        guard !isRefreshingSummaryForPlayback else { return false }
        isRefreshingSummaryForPlayback = true
        defer { isRefreshingSummaryForPlayback = false }
        while isLoadingCompanionSummary {
            do { try await Task.sleep(for: .milliseconds(100)) } catch { return false }
        }
        guard !Task.isCancelled, CompanionSummaryStore.currentUser?.uid == uid else { return false }
        await loadCompanionSummary()
        guard !Task.isCancelled, CompanionSummaryStore.currentUser?.uid == uid,
              !voice.hasPendingOrPlayingSpeech else { return false }
        var calendar = Calendar.current
        calendar.timeZone = TimeZone(identifier: companionSummary?.timeZoneIdentifier ?? proactivePreferences.timeZoneIdentifier) ?? .current
        guard let summary = companionSummary, calendar.isDate(summary.localDay, inSameDayAs: .now) else {
            guard voice.canStartSpeech else { return false }
            voice.speak("Turn on your MacBook for your latest summary.")
            return true
        }
        return readCompanionSummaryAloud()
    }

    #if os(iOS)
    private func readMissingSummaryIfDue() -> Bool {
        guard let uid = CompanionSummaryStore.currentUser?.uid, companionAccountID == uid,
              let schedule = companionDeliveryPreferences, schedule.firebase_uid == uid, schedule.daily_enabled,
              CompanionPlaybackPreferences.routineEnabled(for: uid),
              voice.speaksResponses, voice.canStartSpeech, !voice.hasPendingOrPlayingSpeech,
              [.idle, .success, .error].contains(assistant.state) else { return false }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: schedule.time_zone) ?? .current
        let now = Date.now
        guard let due = calendar.date(bySettingHour: schedule.hour, minute: schedule.minute, second: 0, of: now),
              now >= due, now.timeIntervalSince(due) < 3600,
              companionSummary.map({ calendar.isDate($0.localDay, inSameDayAs: now) }) != true else { return false }
        let key = "suzzme.missingSummaryReadout.\(uid)"
        guard UserDefaults.standard.double(forKey: key) != due.timeIntervalSince1970 else { return false }
        UserDefaults.standard.set(due.timeIntervalSince1970, forKey: key)
        voice.speak("Turn on your MacBook for your latest summary.")
        return true
    }
    #endif

    func readDueCompanionUpdates() {
        #if os(iOS)
        if readMissingSummaryIfDue() { return }
        #endif
        guard let uid = CompanionSummaryStore.currentUser?.uid, companionAccountID == uid,
              let summary = companionSummary, summary.isValid, let delivery = summary.delivery,
              voice.speaksResponses, voice.canStartSpeech, !voice.isSpeaking, !voice.isPreparingSpeech,
              [.idle, .success, .error].contains(assistant.state) else { return }
        if CompanionPlaybackPreferences.urgentEnabled(for: uid) {
            let updates = CompanionDeliveryPolicy.urgentUpdates(delivery.urgentUpdates,
                alreadySpoken: CompanionPlaybackPreferences.urgentIDs(for: uid))
            if !updates.isEmpty {
                CompanionPlaybackPreferences.markUrgent(updates.map(\.id), for: uid)
                voice.speak(updates.map(\.text).joined(separator: " "), preserveFullText: true)
                return
            }
        }
        if CompanionPlaybackPreferences.routineEnabled(for: uid),
           let key = CompanionDeliveryPolicy.routineKey(schedule: delivery.schedule,
                generatedAt: summary.generatedAt, localDay: summary.localDay),
           CompanionPlaybackPreferences.lastRoutine(for: uid) != key {
            CompanionPlaybackPreferences.markRoutine(key, for: uid)
            let spoken = ProactiveIntelligenceEngine.cleanNarrationForDisplay(summary.narration, limitations: summary.limitations)
            voice.speakBriefing(spoken)
        }
    }

    /// Same account-owned schedule on both devices. The phone never prepares it.
    @ObservationIgnored private var appearanceSyncOwner: UUID?
    @ObservationIgnored private var appearanceAccountID: String?
    @ObservationIgnored private var lastSyncedMascotColor: String?

    func mascotColorChanged(_ rawValue: String) async {
        guard SuzzmeMascotColor(rawValue: rawValue) != nil,
              let uid = CompanionAccountDeliveryStore.currentUID else { return }
        UserDefaults.standard.set(rawValue, forKey: "suzzme.pendingMascotColor.\(uid)")
        await syncCompanionAppearance()
    }

    func syncCompanionAppearance() async {
        guard let uid = CompanionAccountDeliveryStore.currentUID else {
            appearanceAccountID = nil
            lastSyncedMascotColor = nil
            return
        }
        guard appearanceSyncOwner == nil else { return }
        let owner = UUID()
        appearanceSyncOwner = owner
        defer { if appearanceSyncOwner == owner { appearanceSyncOwner = nil } }
        if appearanceAccountID != uid {
            appearanceAccountID = uid
            lastSyncedMascotColor = nil
        }
        let key = "suzzme.pendingMascotColor.\(uid)"
        do {
            if let pending = UserDefaults.standard.string(forKey: key),
               SuzzmeMascotColor(rawValue: pending) != nil {
                try await CompanionAccountDeliveryStore.saveMascotColor(pending, expectedUID: uid)
                guard CompanionAccountDeliveryStore.currentUID == uid else { return }
                if UserDefaults.standard.string(forKey: key) == pending {
                    UserDefaults.standard.removeObject(forKey: key)
                    lastSyncedMascotColor = pending
                }
                return
            }
            let remote = try await CompanionAccountDeliveryStore.loadMascotColor(expectedUID: uid)
            guard CompanionAccountDeliveryStore.currentUID == uid,
                  UserDefaults.standard.string(forKey: key) == nil else { return }
            if let remote, let color = SuzzmeMascotColor(rawValue: remote) {
                lastSyncedMascotColor = remote
                SuzzmeMascotAppearance.shared.select(color)
                UserDefaults.standard.set(remote, forKey: AccountWelcomeProgress.colorKey(for: uid))
            } else if remote == nil {
                // Seed a new account once. A phone joining an existing account
                // reads the saved color before publishing its local default.
                let color = SuzzmeMascotAppearance.shared.color.rawValue
                UserDefaults.standard.set(color, forKey: key)
                try await CompanionAccountDeliveryStore.saveMascotColor(color, expectedUID: uid)
                guard CompanionAccountDeliveryStore.currentUID == uid else { return }
                if UserDefaults.standard.string(forKey: key) == color {
                    UserDefaults.standard.removeObject(forKey: key)
                    lastSyncedMascotColor = color
                }
            }
        } catch {
            // Keep local choices queued for the existing foreground/background
            // account refresh, including after network loss or app relaunch.
        }
    }

    #if os(iOS)
    func reconcileIPhoneSummaryReminder() async {
        guard let uid = CompanionSummaryStore.currentUser?.uid else { return }
        let cacheKey = "suzzme.companion.schedule.\(uid)"
        let cached = UserDefaults.standard.data(forKey: cacheKey).flatMap { try? JSONDecoder().decode(CompanionAccountPreferences.self, from: $0) }
        let saved = companionDeliveryPreferences ?? cached
        var value = proactivePreferences
        if let saved, saved.firebase_uid == uid, saved.isValid {
            value.dailyBriefingEnabled = saved.daily_enabled
            value.briefingHour = saved.hour; value.briefingMinute = saved.minute
            value.timeZoneIdentifier = saved.time_zone
            if let data = try? JSONEncoder().encode(saved) { UserDefaults.standard.set(data, forKey: cacheKey) }
        }
        do {
            try await proactiveNotifications.reconcileSummary(value,
                timeZone: TimeZone(identifier: value.timeZoneIdentifier) ?? .current, followsLocalTime: false,
                body: "Open Suzzme for your Daily Summary. No new summary? Turn on your MacBook for your latest summary.")
            summaryNotificationsAuthorized = await proactiveNotifications.summaryNotificationsAuthorized
        } catch { companionDeliveryError = "Your schedule is saved, but the iPhone reminder could not be scheduled. Try enabling notifications again." }
    }
    #endif

    func refreshCompanionSchedule() async {
        #if os(iOS)
        await reconcileIPhoneSummaryReminder()
        #endif
        await syncCompanionAppearance()
        guard !isRefreshingCompanionSchedule, let uid = CompanionSummaryStore.currentUser?.uid else { return }
        isRefreshingCompanionSchedule = true
        defer { isRefreshingCompanionSchedule = false }
        do {
            let saved = try await CompanionAccountDeliveryStore.loadPreferences(expectedUID: uid)
            guard CompanionSummaryStore.currentUser?.uid == uid, !Task.isCancelled else { return }
            #if os(macOS)
            if let saved {
                var value = proactivePreferences
                value.dailyBriefingEnabled = saved.daily_enabled; value.timeCriticalEnabled = saved.urgent_enabled
                value.briefingHour = saved.hour; value.briefingMinute = saved.minute; value.timeZoneIdentifier = saved.time_zone
                if value != proactivePreferences {
                    try await core.updateProactivePreferences(value)
                    guard CompanionSummaryStore.currentUser?.uid == uid else { return }
                    proactivePreferences = value
                    try await reconcileSummaryDelivery()
                }
            } else if !isSavingCompanionSchedule {
                await saveCompanionSchedule(from: proactivePreferences)
                return
            }
            #endif
            companionDeliveryPreferences = saved
            companionDeliveryError = nil
            #if os(iOS)
            await reconcileIPhoneSummaryReminder()
            #endif
        } catch {
            guard CompanionSummaryStore.currentUser?.uid == uid, !Task.isCancelled else { return }
            companionDeliveryError = "The shared schedule could not be refreshed. Check your connection."
        }
    }

    func saveCompanionSchedule(from value: ProactivePreferences) async {
        guard !isSavingCompanionSchedule, let uid = CompanionSummaryStore.currentUser?.uid else { return }
        isSavingCompanionSchedule = true
        defer { isSavingCompanionSchedule = false }
        do {
            let previous: CompanionAccountPreferences?
            if companionDeliveryPreferences?.firebase_uid == uid { previous = companionDeliveryPreferences }
            else { previous = try await CompanionAccountDeliveryStore.loadPreferences(expectedUID: uid) }
            guard CompanionSummaryStore.currentUser?.uid == uid else { return }
            let desired = CompanionAccountPreferences(firebase_uid: uid, daily_enabled: value.dailyBriefingEnabled,
                urgent_enabled: value.timeCriticalEnabled, hour: value.briefingHour, minute: value.briefingMinute,
                time_zone: value.timeZoneIdentifier, revision: max(1, previous?.revision ?? 1))
            let saved = try await CompanionAccountDeliveryStore.savePreferences(desired, expectedRevision: previous?.revision ?? 0)
            guard CompanionSummaryStore.currentUser?.uid == uid else { return }
            companionDeliveryPreferences = saved
            companionDeliveryError = nil
            #if os(iOS)
            await reconcileIPhoneSummaryReminder()
            #endif
        } catch {
            guard CompanionSummaryStore.currentUser?.uid == uid, !Task.isCancelled else { return }
            companionDeliveryError = "The schedule was not shared. Refresh to check for a change on your other device, then save again."
        }
    }

    func loadCompanionSummary(automatic: Bool = false) async {
        let user = CompanionSummaryStore.currentUser
        companionAccountEmail = user?.email
        guard let user else {
            clearCompanionAccountPresentation()
            hasCheckedCompanionSummary = true
            return
        }
        if companionAccountID != user.uid {
            clearCompanionAccountPresentation()
            companionAccountID = user.uid
            storedCompanionSummary = CompanionSummaryStore.cached(for: user.uid)
        }
        guard !isLoadingCompanionSummary else { return }
        let revision = UUID()
        companionLoadRevision = revision
        isLoadingCompanionSummary = true
        if !automatic { companionError = nil }
        defer {
            if companionLoadRevision == revision {
                isLoadingCompanionSummary = false
                hasCheckedCompanionSummary = true
            }
        }
        do {
            let summary = try await CompanionSummaryStore.load(expectedUID: user.uid)
            guard companionLoadRevision == revision, CompanionSummaryStore.currentUser?.uid == user.uid,
                  !Task.isCancelled else { return }
            if let summary, let displayed = storedCompanionSummary, summary.generatedAt < displayed.generatedAt { return }
            if storedCompanionSummary != summary { storedCompanionSummary = summary }
            companionError = nil
            #if os(iOS)
            if summary == nil {
                companionAcknowledgment?.cancel()
                companionAcknowledgment = nil
                acknowledgedCompanionGeneration = nil
            }
            if let summary, acknowledgedCompanionGeneration != summary.generatedAt, companionAcknowledgment == nil {
                companionAcknowledgment = Task { [weak self] in
                    defer {
                        if !Task.isCancelled, self?.companionAccountID == user.uid { self?.companionAcknowledgment = nil }
                    }
                    do {
                        try await CompanionSummaryStore.acknowledge(summary, expectedUID: user.uid)
                        guard !Task.isCancelled, self?.companionAccountID == user.uid else { return }
                        self?.acknowledgedCompanionGeneration = summary.generatedAt
                    } catch { /* Retry on the next successful check. */ }
                }
            }
            #endif
        } catch {
            guard companionLoadRevision == revision, CompanionSummaryStore.currentUser?.uid == user.uid,
                  !Task.isCancelled else { return }
            companionError = (error as? CompanionSummaryStoreError)?.localizedDescription
                ?? CompanionSummaryStoreError.unavailable.localizedDescription
        }
    }

    func clearCompanionAccountPresentation() {
        companionLoadRevision = UUID()
        isLoadingCompanionSummary = false
        // Account-owned history stays on disk across sign-in and app restarts.
        // UID-gated access above prevents another account from reading it.
        companionAccountID = nil
        #if os(iOS)
        companionAcknowledgment?.cancel()
        companionAcknowledgment = nil
        acknowledgedCompanionGeneration = nil
        #endif
        companionAccountEmail = nil
        storedCompanionSummary = nil
        companionDeliveryPreferences = nil
        companionDeliveryError = nil
        #if os(iOS)
        Task {
            guard CompanionSummaryStore.currentUser == nil else { return }
            var disabled = ProactivePreferences(); disabled.dailyBriefingEnabled = false
            try? await proactiveNotifications.reconcileSummary(disabled)
        }
        if voice.hasPendingOrPlayingSpeech { voice.stopSpeech() }
        SuzzmeCompanionSnapshotStore.clear()
        WidgetCenter.shared.reloadTimelines(ofKind: SuzzmeCompanionSnapshot.widgetKind)
        CompanionPushRegistration.shared.accountCleared()
        #endif
        companionError = nil
        hasCheckedCompanionSummary = false
    }

    #if os(macOS)
    func refreshUrgentCompanionSummary() async {
        guard proactivePreferences.timeCriticalEnabled, let uid = CompanionSummaryStore.currentUser?.uid,
              CompanionSummarySharing.isEnabled(for: uid), !CompanionSummarySharing.needsRemoval(for: uid),
              !isRefreshingInformation, !isPreparingBriefing, !isLoading else { return }
        let request = activeAssistantRequestID
        let session = voice.sessionID
        do {
            try requireBackgroundSummaryOwnership(requestID: request, voiceSessionID: session)
            await refreshInformation(updatesAutomaticSummary: false)
            try requireBackgroundSummaryOwnership(requestID: request, voiceSessionID: session)
            guard CompanionSummaryStore.currentUser?.uid == uid,
                  CompanionSummarySharing.isEnabled(for: uid), proactivePreferences.timeCriticalEnabled else { return }
            let facts = informationEvents.map { "\($0.id)|\($0.fingerprint)|\($0.sourceUpdatedAt.timeIntervalSince1970)" }.sorted()
            guard facts != lastUrgentCompanionFacts || Date.now.timeIntervalSince(lastUrgentCompanionEvaluation) >= 300 else { return }
            lastUrgentCompanionFacts = facts
            lastUrgentCompanionEvaluation = .now
            await prepareProactiveBriefing(background: true)
        } catch {
            // Interaction, suspension, and cancellation take priority. The
            // next permitted cycle retries without touching the microphone.
        }
    }

    func loadCompanionSharingState() {
        guard let uid = CompanionSummaryStore.currentUser?.uid else {
            sharesSummaryWithIPhone = false
            sharesPreparedReviewsWithIPhone = false
            companionAccountEmail = nil
            companionAccountID = nil
            lastCompanionPublishAt = nil
            lastCompanionReceiptAt = nil
            companionUploadPending = false
            companionAwaitingIPhone = false
            return
        }
        if companionAccountID != uid {
            lastCompanionPublishAt = nil
            lastCompanionReceiptAt = nil
            companionAwaitingIPhone = false
            companionAccountID = uid
            nextCompanionRetryAt = .distantPast
            companionRetryDelay = 5
        }
        companionAccountEmail = CompanionSummaryStore.currentUser?.email
        sharesSummaryWithIPhone = CompanionSummarySharing.isEnabled(for: uid)
        sharesAttachmentPreviewsWithIPhone = CompanionSummarySharing.previewsEnabled(for: uid)
        sharesPreparedReviewsWithIPhone = CompanionSummarySharing.preparedReviewsEnabled(for: uid)
        companionUploadPending = sharesSummaryWithIPhone && CompanionSummaryStore.pending(for: uid) != nil
        if CompanionSummarySharing.needsRemoval(for: uid) {
            Task { await removeSharedCompanionSummary() }
        }
    }

    func setCompanionSharing(_ enabled: Bool) async {
        guard let uid = CompanionSummaryStore.currentUser?.uid else {
            companionError = CompanionSummaryStoreError.noAccount.localizedDescription
            return
        }
        if enabled, CompanionSummarySharing.needsRemoval(for: uid) {
            await removeSharedCompanionSummary()
            guard !CompanionSummarySharing.needsRemoval(for: uid) else { return }
        }
        CompanionSummarySharing.setEnabled(enabled, for: uid)
        sharesSummaryWithIPhone = enabled
        companionError = nil
        if enabled {
            // Publish only a freshly prepared result, never a cached summary
            // that may have been prepared under an earlier account or grant.
            await prepareProactiveBriefing(showActivity: true, refresh: true)
        } else {
            await removeSharedCompanionSummary()
        }
    }

    func setCompanionAttachmentPreviews(_ enabled: Bool) async {
        guard let uid = CompanionSummaryStore.currentUser?.uid else { return }
        CompanionSummarySharing.setPreviewsEnabled(enabled, for: uid)
        sharesAttachmentPreviewsWithIPhone = enabled
        if !enabled {
            // Withdraw the published/pending copy before replacing it with text.
            await removeSharedCompanionSummary()
        }
        if let snapshot = proactiveSnapshot, CompanionSummarySharing.isEnabled(for: uid) {
            await publishCompanionSummary(snapshot, ownerUID: uid)
        }
    }

    func setCompanionPreparedReviews(_ enabled: Bool) async {
        guard let uid = CompanionSummaryStore.currentUser?.uid,
              CompanionSummarySharing.isEnabled(for: uid) else { return }
        CompanionSummarySharing.setPreparedReviewsEnabled(enabled, for: uid)
        sharesPreparedReviewsWithIPhone = enabled
        summaryAccessRevision = UUID()
        if !enabled {
            // Withdraw the old projection, including any queued notification.
            await removeSharedCompanionSummary()
        }
        guard uid == CompanionSummaryStore.currentUser?.uid,
              !CompanionSummarySharing.needsRemoval(for: uid) else { return }
        if let snapshot = proactiveSnapshot { await publishCompanionSummary(snapshot, ownerUID: uid) }
        requestSummaryRefresh()
    }

    private func publishCompanionSummary(_ snapshot: ProactiveSnapshot, ownerUID: String?,
                                         includePreviews: Bool = true, onlyIfChanged: Bool = false) async {
        guard let uid = ownerUID, uid == CompanionSummaryStore.currentUser?.uid,
              CompanionSummarySharing.isEnabled(for: uid),
              !CompanionSummarySharing.needsRemoval(for: uid),
              var summary = CompanionSummary(snapshot: snapshot, preferences: proactivePreferences, profileName: profileName, sourceHealth: informationHealth) else { return }
        let accessRevision = summaryAccessRevision
        let generation = await WhatsAppLocalAccess.shared.currentGeneration()
        if includePreviews, CompanionSummarySharing.previewsEnabled(for: uid) {
            var previews: [String: CompanionAttachmentPreview] = [:]
            for candidate in snapshot.briefing?.items ?? [] where previews.count < 2 {
                guard candidate.sourceEvidence.contains("whatsapp"), candidate.relatedEntities.contains("has-attachment"),
                      candidate.sensitivity != .restricted,
                      let reference = candidate.sourceReference,
                      let attachment = try? await WhatsAppLocalAccess.shared.attachment(reference: reference),
                      let image = MacWhatsAppAttachmentPreview.thumbnail(attachment, maxPixels: 128),
                      let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
                      let jpeg = NSBitmapImageRep(cgImage: cgImage).representation(using: .jpeg, properties: [.compressionFactor: 0.3]),
                      jpeg.count <= 2_000 else { continue }
                previews[candidate.candidateID] = .init(jpegBase64: jpeg.base64EncodedString(), isPDF: attachment.isPDF)
            }
            if let enriched = CompanionSummary(snapshot: snapshot, preferences: proactivePreferences,
                profileName: profileName, sourceHealth: informationHealth, attachmentPreviews: previews) {
                summary = enriched
            }
        }
        let attachmentSelectionIsCurrent = summary.items.contains { $0.attachmentPreview != nil }
            ? await WhatsAppLocalAccess.shared.isCurrent(generation) : false
        guard uid == CompanionSummaryStore.currentUser?.uid,
              CompanionSummarySharing.isEnabled(for: uid), !CompanionSummarySharing.needsRemoval(for: uid),
              !Task.isCancelled, accessRevision == summaryAccessRevision,
              proactiveSnapshot?.generatedAt == snapshot.generatedAt else { return }
        if !CompanionSummarySharing.previewsEnabled(for: uid) || !attachmentSelectionIsCurrent
            || ((try? JSONEncoder().encode(summary).count) ?? Int.max) > 20_000 {
            for index in summary.items.indices { summary.items[index].attachmentPreview = nil }
        }
        if CompanionSummarySharing.preparedReviewsEnabled(for: uid), CalendarContextSource.status == .authorized {
            let reviews = CompanionPreparedReview.project(calendar: snapshot.calendarPreparation, delegated: meetingTasks,
                                                           notify: proactivePreferences.timeCriticalEnabled)
            if !reviews.isEmpty {
                summary.preparedReviews = reviews
                // Keep review cards ahead of decorative attachment thumbnails
                // when both options are selected and the payload is near its cap.
                if ((try? JSONEncoder().encode(summary).count) ?? Int.max) > 22_000 {
                    for index in summary.items.indices { summary.items[index].attachmentPreview = nil }
                }
            }
        }
        do {
            let existing = CompanionSummaryStore.pending(for: uid) ?? CompanionSummaryStore.cached(for: uid)
            if onlyIfChanged, let existing, summary.hasSameVisibleContent(as: existing, includePreviews: includePreviews) { return }
            summary.generatedAt = CompanionDeliveryPolicy.nextSummaryGeneration(at: summary.generatedAt, after: existing?.generatedAt)
            try CompanionSummaryStore.savePending(summary, for: uid)
            pendingPreviewSelectionGeneration = generation
            companionUploadPending = true
            nextCompanionRetryAt = .distantPast
            if onlyIfChanged {
                startCompanionUpload()
            } else {
                await retryCompanionSync()
            }
        } catch {
            companionError = "Suzzme couldn’t save this summary for automatic retry. Try Prepare and share now."
        }
    }

    private func startCompanionUpload() {
        guard companionUploadTask == nil else { return }
        companionUploadTask = Task { [weak self] in
            guard let self else { return }
            defer { self.companionUploadTask = nil }
            while !Task.isCancelled, let uid = CompanionSummaryStore.currentUser?.uid,
                  CompanionSummarySharing.isEnabled(for: uid), !CompanionSummarySharing.needsRemoval(for: uid),
                  Date.now >= self.nextCompanionRetryAt, CompanionSummaryStore.pending(for: uid) != nil {
                await self.retryCompanionSync(checkReceipt: false)
            }
        }
    }

    func retryCompanionSync(connectionRestored: Bool = false, checkReceipt: Bool = true) async {
        if connectionRestored { nextCompanionRetryAt = .distantPast }
        guard let uid = CompanionSummaryStore.currentUser?.uid else { return }
        if CompanionSummarySharing.needsRemoval(for: uid) {
            guard Date.now >= nextCompanionRetryAt else { return }
            await removeSharedCompanionSummary()
            if !CompanionSummarySharing.needsRemoval(for: uid), CompanionSummaryStore.currentUser?.uid == uid,
               CompanionSummarySharing.isEnabled(for: uid), let snapshot = proactiveSnapshot {
                await publishCompanionSummary(snapshot, ownerUID: uid, onlyIfChanged: true)
            }
            return
        }
        guard CompanionSummarySharing.isEnabled(for: uid) else { return }
        if Date.now >= nextCompanionRetryAt, CompanionSummaryStore.pending(for: uid) != nil {
            await companionMutations.run { [self] in
                guard CompanionSummaryStore.currentUser?.uid == uid,
                      CompanionSummarySharing.isEnabled(for: uid),
                      !CompanionSummarySharing.needsRemoval(for: uid),
                      Date.now >= nextCompanionRetryAt,
                      let queued = CompanionSummaryStore.pending(for: uid) else { return }
                do {
                    var pending = queued
                    if queued.items.contains(where: { $0.attachmentPreview != nil }) {
                        let readable: Bool
                        if let generation = pendingPreviewSelectionGeneration {
                            readable = await WhatsAppLocalAccess.shared.isCurrent(generation)
                        } else {
                            readable = false
                        }
                        guard CompanionSummaryStore.currentUser?.uid == uid,
                              CompanionSummarySharing.isEnabled(for: uid),
                              !CompanionSummarySharing.needsRemoval(for: uid),
                              CompanionSummaryStore.pending(for: uid) == queued else { return }
                        if !readable || !CompanionSummarySharing.previewsEnabled(for: uid) {
                            for index in pending.items.indices { pending.items[index].attachmentPreview = nil }
                        }
                    }
                    if !CompanionSummarySharing.preparedReviewsEnabled(for: uid) || CalendarContextSource.status != .authorized {
                        pending.preparedReviews = nil
                    } else {
                        pending.preparedReviews = pending.preparedReviews.map { $0.filter { $0.expiresAt > .now } }
                    }
                    if pending != queued { try CompanionSummaryStore.savePending(pending, for: uid) }
                    try await CompanionSummaryStore.publish(pending, expectedUID: uid)
                    if CompanionSummaryStore.pending(for: uid) == pending {
                        CompanionSummaryStore.removePending(for: uid)
                    }
                    guard CompanionSummaryStore.currentUser?.uid == uid,
                          CompanionSummarySharing.isEnabled(for: uid) else { return }
                    companionUploadPending = CompanionSummaryStore.pending(for: uid) != nil
                    companionAwaitingIPhone = true
                    lastCompanionPublishAt = .now
                    companionRetryDelay = 5
                    nextCompanionRetryAt = .distantPast
                    companionError = nil
                } catch {
                    guard CompanionSummaryStore.currentUser?.uid == uid,
                          CompanionSummarySharing.isEnabled(for: uid) else { return }
                    companionUploadPending = true
                    companionError = "Your latest summary is saved on this Mac and waiting to sync. Suzzme will retry automatically."
                    if CompanionSummaryStore.pending(for: uid)?.generatedAt == queued.generatedAt {
                        nextCompanionRetryAt = .now.addingTimeInterval(companionRetryDelay)
                        companionRetryDelay = min(companionRetryDelay * 2, 120)
                    }
                }
            }
        }
        guard checkReceipt else { return }
        do {
            let receipt = try await CompanionSummaryStore.receipt(expectedUID: uid)
            guard CompanionSummaryStore.currentUser?.uid == uid,
                  CompanionSummarySharing.isEnabled(for: uid),
                  !CompanionSummarySharing.needsRemoval(for: uid) else { return }
            lastCompanionReceiptAt = receipt?.receivedAt
            if let published = CompanionSummaryStore.cached(for: uid) {
                companionAwaitingIPhone = receipt.map { $0.generation < published.generatedAt } ?? true
            }
        } catch {
            // Keep the last confirmed receipt when offline.
        }
    }

    private func removeSharedCompanionSummary() async {
        guard let uid = CompanionSummaryStore.currentUser?.uid else { return }
        CompanionSummarySharing.setNeedsRemoval(true, for: uid)
        CompanionSummaryStore.removePending(for: uid)
        companionUploadPending = false
        companionAwaitingIPhone = false
        lastCompanionReceiptAt = nil
        await companionMutations.run { [self] in
            guard CompanionSummaryStore.currentUser?.uid == uid, CompanionSummarySharing.needsRemoval(for: uid) else { return }
            do {
                try await CompanionSummaryStore.removeSharedSummary(expectedUID: uid)
                CompanionSummarySharing.setNeedsRemoval(false, for: uid)
                guard CompanionSummaryStore.currentUser?.uid == uid else { return }
                companionError = nil
                lastCompanionPublishAt = nil
                companionRetryDelay = 5
                nextCompanionRetryAt = .distantPast
            } catch {
                guard CompanionSummaryStore.currentUser?.uid == uid else { return }
                companionError = "The shared iPhone copy could not be removed yet. Check your connection and try again."
                nextCompanionRetryAt = .now.addingTimeInterval(companionRetryDelay)
                companionRetryDelay = min(companionRetryDelay * 2, 120)
            }
        }
    }
    #endif

    private func deliverTimeCriticalItems(_ snapshot: ProactiveSnapshot) async {
        guard proactivePreferences.timeCriticalEnabled, !isDeliveringTimeCriticalItems, let proactive else { return }
        isDeliveringTimeCriticalItems = true
        defer { isDeliveringTimeCriticalItems = false }
        let now = Date.now
        var keys = snapshot.timeCriticalItems.map(\.candidateID)
        if let prepared = snapshot.calendarPreparation?.current(at: now), let conflict = prepared.conflict,
           CalendarContextSource.status == .authorized,
           let starts = conflict.events.map(\.interval.start).max(),
           starts > now, starts.timeIntervalSince(now) <= 2 * 3_600 {
            keys.insert("calendar-overlap:" + conflict.id, at: 0)
        }
        for key in keys {
            do {
                guard try await proactive.canInterrupt(candidateID: key, now: .now) else { continue }
                if try await proactiveNotifications.deliverTimeCritical(candidateID: key) {
                    try await core.markProactiveDelivered(candidateID: key)
                }
            } catch {
                // System delivery is opportunistic. Keep the item eligible for a later attempt.
            }
        }
    }

    // MARK: - Capability and previews

    func intelligenceCapability() async -> IntelligenceCapability {
        await understandingPipeline.capability()
    }

    private static func isDailyOverviewRequest(_ text: String) -> Bool {
        let lower = text.lowercased()
        return SuzzmeQuestionIntent.classify(text) == .priorities && !lower.contains("tomorrow")
            || lower.contains("what do i have today")
            || lower.contains("what matters today")
            || lower.contains("daily summary")
            || lower.contains("summarize my day")
            || lower.contains("tell me about my day")
    }

    static var preview: AppEnvironment { AppEnvironment(briefing: MockIntelligenceService.sample(), watchedLinkURL: FileManager.default.temporaryDirectory.appendingPathComponent("SuzzmePreview-\(UUID()).json")) }
}
