#if os(macOS)
import AppKit
import CoreGraphics
import Observation
import SwiftUI

/// A system-adjacent surface must respond to the first click even when the
/// main Suzzme window is inactive. The panel remains app-owned and uses only
/// public AppKit behavior.
private final class MacAssistantHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    // Only a deliberate click gives this nonactivating surface keyboard focus.
    // Confirmation and Escape remain usable with Input Monitoring disabled.
    override var needsPanelToBecomeKey: Bool { true }
}

enum MacGitHubConnectionDecision: Sendable { case decline, later, connect }

struct MacBrowserConnectionRequest: Equatable, Sendable {
    let service: IntegrationID
    let repository: String?
    var id = UUID()
    var alreadyAllowed = false
    var isConnected = false
    var serviceName: String { IntegrationDescriptor.catalog.first(where: { $0.id == service })?.displayName ?? service.rawValue.capitalized }
}

typealias MacGitHubConnectionRequest = MacBrowserConnectionRequest

/// A connection invitation is metadata-only. The setup screen owns OAuth and consent.
struct MacBrowserConnectionCard: View {
    let request: MacBrowserConnectionRequest
    var onDecision: ((MacGitHubConnectionDecision) -> Void)?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var hints: [String] {
        switch request.service {
        case .gmail, .outlook: ["Summarize recent inbox previews", "Include in Daily Summary"]
        case .github: ["Read a selected issue", "Choose summary resources"]
        case .notion: ["Understand a selected page", "Choose summary resources"]
        case .slack: ["Read a selected message", "Choose summary resources"]
        case .whatsapp: ["Choose local chats", "Summarize on this Mac"]
        case .linkedin: ["Read your own basic profile", "Use explicitly shared content"]
        default: ["Review read-only access", "Choose what to connect"]
        }
    }
    private var detail: String {
        if request.isConnected { return "Account verified through Composio. Choose sources separately for your Daily Summary." }
        if request.alreadyAllowed { return "This repository is already allowed by your recently verified connection." }
        if request.service == .whatsapp { return "Open local chat setup. Personal WhatsApp uses local sharing rather than Composio Business." }
        if request.service == .linkedin { return "Connect your own basic profile through Composio. Feed, inbox and posting are unavailable." }
        if ![IntegrationID.github, .gmail, .outlook, .notion, .slack, .googleCalendar].contains(request.service) {
            return "Detected an active browser tab. Review this app’s supported setup and read permissions."
        }
        return "Detected an active browser tab. Review Composio sign-in before granting access."
    }
    var body: some View {
        VStack(alignment: .leading, spacing: SuzzmeTheme.Spacing.small) {
            HStack(alignment: .center, spacing: SuzzmeTheme.Spacing.small) {
                Image("Integration-" + request.service.rawValue.replacingOccurrences(of: "([a-z])([A-Z])", with: "$1-$2", options: .regularExpression).lowercased())
                    .resizable().scaledToFit()
                    .frame(width: SuzzmeTheme.Spacing.extraLarge, height: SuzzmeTheme.Spacing.extraLarge)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: SuzzmeTheme.Spacing.xxs) {
                    Text(request.isConnected ? "\(request.serviceName) connected" : request.alreadyAllowed ? "Repository already allowed" : "Connect \(request.serviceName) to Suzzme?")
                        .font(.headline).foregroundStyle(.white).fixedSize(horizontal: false, vertical: true)
                    Text(detail).font(.caption).foregroundStyle(.white.opacity(0.72))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if !dynamicTypeSize.isAccessibilitySize {
                HStack(spacing: SuzzmeTheme.Spacing.xs) {
                    ForEach(hints, id: \.self) { hint in
                        Text(hint).font(.caption).foregroundStyle(.white.opacity(0.85))
                            .padding(.horizontal, SuzzmeTheme.Spacing.small)
                            .padding(.vertical, SuzzmeTheme.Spacing.xxs)
                            .background(.white.opacity(0.08), in: Capsule())
                    }
                }.accessibilityHidden(true)
            }
            HStack(spacing: SuzzmeTheme.Spacing.xs) {
                if request.isConnected || request.alreadyAllowed {
                    Button("Dismiss", systemImage: "xmark") { onDecision?(.later) }
                        .accessibilityIdentifier("suzzme-github-request-already-allowed")
                        .keyboardShortcut(.cancelAction)
                } else {
                    Button("No", systemImage: "xmark") { onDecision?(.decline) }
                        .accessibilityIdentifier("suzzme-github-request-no")
                    Button("Not now", systemImage: "clock") { onDecision?(.later) }
                        .accessibilityIdentifier("suzzme-github-request-later")
                        .keyboardShortcut(.cancelAction)
                    Spacer(minLength: 0)
                    Button("Connect", systemImage: "link") { onDecision?(.connect) }
                        .buttonStyle(.borderedProminent)
                        .tint(SuzzmeTheme.controlAccent)
                        .accessibilityIdentifier("suzzme-github-request-yes")
                        .keyboardShortcut(.defaultAction)
                }
            }
            .buttonStyle(.bordered).tint(.white)
            .controlSize(.large)
            .frame(minHeight: SuzzmeTheme.Layout.touchTarget)
        }
    }
}

private final class MacAssistantPanel: NSPanel {
    var onEscape: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func cancelOperation(_ sender: Any?) { onEscape?() }
}

@MainActor
final class MacAssistantPanelController {
    private let observesPointer: Bool
    private var panel: MacAssistantPanel?
    private var autoHideTask: Task<Void, Never>?
    private var collapseTask: Task<Void, Never>?
    private var resizing: (id: UUID, target: NSRect)?
    private var mouseMonitors: [Any] = []
    private var notchEntryRect: NSRect = .null
    private var pointerWasInNotch = false
    private var pointerHovering = false
    private var editingQuestion = false
    private var currentAsk: ((String) -> Bool)?
    private var hiddenAnswer: (id: UUID?, text: String)?
    private var canOpenLauncher: Bool {
        currentState == .idle && currentReview == nil && currentConnectionRequest == nil
            && visibleFocusActivity == nil
            && (currentResponse == nil || (hiddenAnswer?.id == currentInteractionID && hiddenAnswer?.text == currentResponse))
            && (visibleBackgroundActivity == nil || suppressedBackgroundActivity == visibleBackgroundActivity)
    }
    private var isFocusExpanded = false
    private struct PresentationIdentity: Equatable {
        let state: SuzzmeAssistantState
        let theme: SuzzmePresenceTheme
        let animation: SuzzmePresenceAnimation
        let signal: SuzzmeProactivePresenceSignal
        let hasNotch: Bool
        let notchWidth: CGFloat
        let notchHeight: CGFloat
        let review: SuzzmePresenceReview?
        let connectionRequest: MacGitHubConnectionRequest?
        let response: String?
        let contextLabels: [String]
        let interactionID: UUID?
        let backgroundActivity: ScheduledBriefingActivity?
        let focusActivity: MacFocusActivity?
        let primaryObjective: DailyFocusObjective?
        let isHovered: Bool
    }
    private var renderedIdentity: PresentationIdentity?
    private var suppressedIdentity: PresentationIdentity?
    // Keep this dismissal across a foreground conversation. Returning to idle
    // must not announce the unchanged background run a second time.
    private var suppressedBackgroundActivity: ScheduledBriefingActivity?
    private var currentState: SuzzmeAssistantState = .idle
    private var currentTheme: SuzzmePresenceTheme = .suzzmePurple
    private var currentAnimation: SuzzmePresenceAnimation = .gentle
    private var currentSignal: SuzzmeProactivePresenceSignal = .none
    private var currentCancel: (() -> Void)?
    private var currentInvoke: (() -> Void)?
    private var currentPushToTalkPress: (() -> Void)?
    private var currentPushToTalkRelease: (() -> Void)?
    private var currentResponse: String?
    private var currentContextLabels: [String] = []
    private var currentTranscript = ""
    private var renderedTranscript = ""
    private var currentAudioLevel: Double = 0
    private var renderedAudioLevel: Double = 0
    private var currentPushToTalk = false
    private var renderedPushToTalk = false
    private var currentSpeechProgress: Double = 0
    private var renderedSpeechProgress: Double = 0
    private var currentInteractionID: UUID?
    private var displayOwnership = MacPresenceDisplayOwnership()
    private var currentReview: SuzzmePresenceReview?
    private var currentConnectionRequest: MacGitHubConnectionRequest?
    private var currentConnectionDecision: ((MacGitHubConnectionDecision) -> Void)?
    private var currentConfirmation: ((Bool) -> Void)?
    private var currentBackgroundActivity: ScheduledBriefingActivity?
    private var currentBackgroundStop: ((UUID) -> Void)?
    private var currentOpenBackgroundTasks: (() -> Void)?
    private var currentOpenDailySummary: (() -> Void)?
    private var currentFocusActivity: MacFocusActivity?
    private var currentFocusStop: (() -> Void)?
    private var currentFocusExtend: (() -> Void)?
    private var currentOpenFocusPlan: (() -> Void)?
    private var currentPrimaryObjective: DailyFocusObjective?
    private var currentStartFocusObjective: ((DailyFocusObjective) -> Void)?
    private var currentPlayBriefing: (() -> Void)?
    private var currentFocusTogglePause: (() -> Void)?

    init(observesPointer: Bool = true) {
        self.observesPointer = observesPointer
    }

    func update(state: SuzzmeAssistantState, theme: SuzzmePresenceTheme, animation: SuzzmePresenceAnimation, signal: SuzzmeProactivePresenceSignal = .none, review: SuzzmePresenceReview? = nil, connectionRequest: MacGitHubConnectionRequest? = nil, response: String? = nil, audioLevel: Double = 0, transcript: String = "", speechProgress: Double = 0, isPushToTalk: Bool = false, interactionID: UUID? = nil, contextLabels: [String] = [], backgroundActivity: ScheduledBriefingActivity? = nil, focusActivity: MacFocusActivity? = nil, primaryObjective: DailyFocusObjective? = nil, onConfirmation: ((Bool) -> Void)? = nil, onConnectionDecision: ((MacGitHubConnectionDecision) -> Void)? = nil, onBackgroundStop: ((UUID) -> Void)? = nil, onOpenBackgroundTasks: (() -> Void)? = nil, onOpenDailySummary: (() -> Void)? = nil, onFocusExtend: (() -> Void)? = nil, onFocusStop: (() -> Void)? = nil, onOpenFocusPlan: (() -> Void)? = nil, onStartFocusObjective: ((DailyFocusObjective) -> Void)? = nil, onPlayBriefing: (() -> Void)? = nil, onFocusTogglePause: (() -> Void)? = nil, onAsk: ((String) -> Bool)? = nil, onCancel: @escaping () -> Void, onInvoke: @escaping () -> Void, onPushToTalkPress: (() -> Void)? = nil, onPushToTalkRelease: (() -> Void)? = nil) {
        // Completion can return the core to idle before the UI reading deadline.
        // Keep only the current environment-owned answer through that deadline.
        currentResponse = [.idle, .understanding, .speaking, .success, .error].contains(state) ? response : nil
        currentTranscript = state == .listening ? String(transcript.suffix(500)) : ""
        currentAudioLevel = state == .listening && audioLevel.isFinite ? min(max(audioLevel, 0), 1) : 0
        currentSpeechProgress = state == .speaking && speechProgress.isFinite ? min(max(speechProgress, 0), 1) : 0
        currentPushToTalk = isPushToTalk && (state == .listening || state == .understanding)
        currentInteractionID = interactionID
        currentContextLabels = Array(contextLabels.prefix(2)).map { String($0.prefix(40)) }
        currentState = state
        currentTheme = theme
        currentAnimation = animation
        currentSignal = signal
        currentCancel = onCancel
        currentInvoke = onInvoke
        currentAsk = onAsk
        if currentResponse == nil || hiddenAnswer?.id != interactionID { hiddenAnswer = nil }
        currentPushToTalkPress = onPushToTalkPress
        currentPushToTalkRelease = onPushToTalkRelease
        currentReview = state == .awaitingConfirmation ? review : nil
        currentConnectionRequest = connectionRequest
        currentConnectionDecision = connectionRequest == nil ? nil : onConnectionDecision
        currentConfirmation = onConfirmation
        currentBackgroundActivity = backgroundActivity
        currentBackgroundStop = onBackgroundStop
        currentOpenBackgroundTasks = onOpenBackgroundTasks
        currentOpenDailySummary = onOpenDailySummary
        currentFocusActivity = focusActivity
        currentFocusStop = onFocusStop
        currentFocusExtend = onFocusExtend
        currentOpenFocusPlan = onOpenFocusPlan
        currentPrimaryObjective = primaryObjective
        currentStartFocusObjective = onStartFocusObjective
        currentPlayBriefing = onPlayBriefing
        currentFocusTogglePause = onFocusTogglePause
        if !canOpenLauncher {
            editingQuestion = false
            if visibleFocusActivity == nil { pointerHovering = false }
        }
        if focusActivity == nil {
            isFocusExpanded = false
        }
        refreshPresentation()
    }

    func dismiss() {
        collapseTask?.cancel()
        collapseTask = nil
        resizing = nil
        removeMouseMonitors()
        autoHideTask?.cancel()
        autoHideTask = nil
        panel?.orderOut(nil)
        panel?.contentView = nil
        panel?.onEscape = nil
        renderedIdentity = nil
        suppressedIdentity = nil
        suppressedBackgroundActivity = nil
        currentCancel = nil
        currentInvoke = nil
        currentAsk = nil
        editingQuestion = false
        hiddenAnswer = nil
        currentPushToTalkPress = nil
        currentPushToTalkRelease = nil
        currentReview = nil
        currentConnectionRequest = nil
        currentConnectionDecision = nil
        currentResponse = nil
        currentConfirmation = nil
        currentBackgroundActivity = nil
        currentBackgroundStop = nil
        currentOpenBackgroundTasks = nil
        currentOpenDailySummary = nil
        currentPrimaryObjective = nil
        currentStartFocusObjective = nil
        currentPlayBriefing = nil
        currentFocusTogglePause = nil
        displayOwnership.reset()
    }

    private func escapeCurrentPresentation() {
        if isFocusExpanded {
            isFocusExpanded = false
            refreshPresentation()
            return
        }
        // Cancel through the captured owner, never by manufacturing an action
        // or confirming whatever happens to be current after an actor hop.
        if currentConnectionRequest != nil {
            currentConnectionDecision?(.later)
        } else if currentReview != nil {
            currentConfirmation?(false)
        } else if [.idle, .success, .error].contains(currentState) {
            hideCurrentPresentation()
        } else {
            currentCancel?()
        }
    }

    /// Suppresses only the presentation the user pressed. A subsequent state,
    /// signal, response, or confirmation is allowed to become visible again.
    func hideCurrentPresentation() {
        if currentConnectionRequest != nil {
            currentConnectionDecision?(.later)
            return
        }
        autoHideTask?.cancel()
        autoHideTask = nil
        guard let renderedIdentity else { return }
        editingQuestion = false
        if let answer = renderedIdentity.response {
            hiddenAnswer = (renderedIdentity.interactionID, answer)
        }
        suppressedIdentity = renderedIdentity
        if let activity = renderedIdentity.backgroundActivity {
            suppressedBackgroundActivity = activity
        }
        guard collapseTask == nil, let panel else { return }
        resizing = nil
        panel.ignoresMouseEvents = true
        guard panel.isVisible, currentAnimation != .minimal,
              !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            panel.orderOut(nil)
            panel.contentView = nil
            return
        }
        let frame = panel.frame
        let collapsed = NSRect(x: frame.minX, y: frame.maxY - 1, width: frame.width, height: 1)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = SuzzmeTheme.Motion.presenceExpansion
            context.timingFunction = CAMediaTimingFunction(name: .easeIn)
            panel.animator().setFrame(collapsed, display: true)
            panel.animator().alphaValue = 0
        }
        collapseTask = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .seconds(SuzzmeTheme.Motion.presenceExpansion)) }
            catch { return }
            guard let self, self.suppressedIdentity == renderedIdentity else { return }
            self.panel?.orderOut(nil)
            self.panel?.contentView = nil
            self.collapseTask = nil
        }
    }

    isolated deinit {
        autoHideTask?.cancel()
        collapseTask?.cancel()
        for monitor in mouseMonitors { NSEvent.removeMonitor(monitor) }
        panel?.contentView = nil
        panel?.close()
    }

    /// Event-driven reveal: no idle polling, keyboard capture, or permission prompt.
    /// Re-entry is required after a hold-to-hide so the same pointer cannot undo it.
    func pointerMoved(to point: NSPoint) {
        updatePointerCapture(to: point)
        let isInside = MacPresencePointerRegion.contains(point, in: notchEntryRect)
        let isInsidePanel = panel.map {
            MacPresencePointerRegion.contains(point, in: $0.frame.insetBy(dx: -4, dy: -4))
        } == true
        let shouldHover: Bool
        if visibleFocusActivity != nil {
            shouldHover = (!notchEntryRect.isNull && isInside) || isInsidePanel
        } else if canOpenLauncher && !notchEntryRect.isNull {
            let overControl = isInsidePanel && (pointerHovering ||
                (panel?.isVisible == true && suppressedIdentity == nil && renderedIdentity?.signal == SuzzmeProactivePresenceSignal.none))
            shouldHover = editingQuestion || isInside || overControl
        } else {
            shouldHover = false
        }
        if shouldHover != pointerHovering {
            pointerHovering = shouldHover
            if shouldHover {
                NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
            }
            refreshPresentation()
        }
        defer { pointerWasInNotch = isInside }
        guard isInside, !pointerWasInNotch,
              Self.autoHideDelay(for: currentState, signal: currentSignal, backgroundActivity: visibleBackgroundActivity, focusActivity: visibleFocusActivity) != nil,
              suppressedIdentity != nil || (visibleBackgroundActivity != nil && suppressedBackgroundActivity == visibleBackgroundActivity) else { return }
        suppressedIdentity = nil
        // Reopening the launcher must not revive a hidden receipt.
        if !canOpenLauncher { suppressedBackgroundActivity = nil }
        renderedIdentity = nil
        refreshPresentation()
    }

    func setHovered(_ hovered: Bool) {
        guard pointerHovering != hovered else { return }
        pointerHovering = hovered
        if hovered {
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        }
        refreshPresentation()
    }

    func toggleFocusExpansion() {
        isFocusExpanded.toggle()
        if isFocusExpanded {
            NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        }
        refreshPresentation()
    }

    private func installMouseMonitors() {
        guard observesPointer else { return }
        guard mouseMonitors.isEmpty else { return }
        if let monitor = NSEvent.addGlobalMonitorForEvents(matching: .mouseMoved, handler: { [weak self] _ in
            Task { @MainActor [weak self] in self?.pointerMoved(to: NSEvent.mouseLocation) }
        }) { mouseMonitors.append(monitor) }
        if let monitor = NSEvent.addLocalMonitorForEvents(matching: .mouseMoved, handler: { [weak self] event in
            MainActor.assumeIsolated { self?.pointerMoved(to: NSEvent.mouseLocation) }
            return event
        }) { mouseMonitors.append(monitor) }
    }

    private func removeMouseMonitors() {
        for monitor in mouseMonitors { NSEvent.removeMonitor(monitor) }
        mouseMonitors.removeAll()
        notchEntryRect = .null
        pointerWasInNotch = false
        pointerHovering = false
    }

    private func refreshPresentation() {
        let presentation = SuzzmeAssistantPresentation.make(for: currentState)
        // Reveal controls without replaying a dismissed answer or receipt.
        let launcher = canOpenLauncher && pointerHovering
        let backgroundActivity = launcher ? nil : visibleBackgroundActivity
        let currentResponse = launcher ? nil : self.currentResponse
        let currentSignal: SuzzmeProactivePresenceSignal = launcher ? .none : self.currentSignal
        let focusActivity = visibleFocusActivity
        guard currentCancel != nil, currentInvoke != nil else {
            dismiss()
            return
        }
        let screens = NSScreen.screens
        let notchScreen = screens.first(where: Self.hasNotch)
        // The built-in notch remains an invocation affordance when an external
        // monitor is primary. Its entry listener is independent of an answer's
        // owned display, which must remain stable throughout the interaction.
        notchEntryRect = notchScreen.map(Self.notchEntryRect(for:)) ?? .null
        let hasInteraction = currentState != .idle || currentResponse != nil || currentReview != nil || currentConnectionRequest != nil || currentSignal != .none || backgroundActivity != nil || focusActivity != nil
        let preferredNotch = hasInteraction ? nil : notchScreen
        guard let preferred = preferredNotch ?? screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSApp.keyWindow?.screen ?? NSApp.mainWindow?.screen ?? NSScreen.main ?? screens.first else { return }
        let displayID = displayOwnership.resolve(
            interactionID: backgroundActivity?.id ?? focusActivity?.id ?? currentInteractionID,
            retainsInteraction: currentState != .idle || currentResponse != nil || currentReview != nil || currentConnectionRequest != nil || backgroundActivity != nil || focusActivity != nil,
            preferredID: Self.displayID(for: preferred),
            availableIDs: Set(screens.map(Self.displayID(for:)))
        )
        let screen = screens.first(where: { Self.displayID(for: $0) == displayID }) ?? preferred
        let hasNotch = Self.hasNotch(screen)
        // A physical notch is Suzzme's persistent invocation affordance. The
        // top-center fallback appears only while there is real assistant or
        // proactive activity, avoiding a permanent floating control on Macs
        // without a notch.
        guard hasNotch || presentation.isVisible || currentSignal != .none || currentResponse != nil || currentConnectionRequest != nil || backgroundActivity != nil || focusActivity != nil else {
            dismiss()
            return
        }
        let notchWidth: CGFloat
        if hasNotch, let right = screen.auxiliaryTopRightArea, let left = screen.auxiliaryTopLeftArea {
            notchWidth = max(0, right.minX - left.maxX)
        } else {
            notchWidth = 0
        }
        // Mouse movement is event-driven, including on non-notched displays.
        // Never install a cursor polling loop or another keyboard monitor.
        installMouseMonitors()
        let notchHeight = hasNotch ? screen.safeAreaInsets.top : 0
        let isHovered = (focusActivity != nil && isFocusExpanded) || ((hasNotch || focusActivity != nil) && pointerHovering && currentState == .idle
            && currentSignal == .none && currentResponse == nil
            && currentReview == nil && currentConnectionRequest == nil
            && (backgroundActivity == nil || focusActivity != nil))
        let primaryObjective = backgroundActivity == nil && focusActivity == nil ? currentPrimaryObjective : nil
        let size = MacAssistantSurfaceMetrics.size(
            state: currentState,
            signal: currentSignal,
            notchWidth: notchWidth,
            review: currentReview,
            response: currentResponse,
            connectionRequest: currentConnectionRequest,
            notchHeight: notchHeight,
            contextLabels: backgroundActivity == nil && focusActivity == nil ? currentContextLabels : [],
            backgroundActivity: backgroundActivity,
            focusActivity: focusActivity,
            isHovered: isHovered,
            primaryObjective: primaryObjective
        )
        let panel = panel ?? makePanel()
        self.panel = panel
        panel.onEscape = { [weak self] in self?.escapeCurrentPresentation() }
        panel.setAccessibilityLabel(
            launcher ? "Ask Suzzme" : focusActivity.map { "Suzzme Focus Session. \($0.title). \($0.remainingDescription)" }
            ?? backgroundActivity.map { "Suzzme. Daily Summary. \($0.title)" }
            ?? (currentPushToTalk && currentState == .understanding
                ? "Suzzme. Getting ready to listen…" : "Suzzme. \(presentation.title)")
        )
        panel.level = hasNotch ? .statusBar : .floating
        // A click in the launcher may start editing. Hovering only orders
        // the nonactivating panel forward and never requests key status.
        panel.becomesKeyOnlyIfNeeded = !launcher
        let identity = PresentationIdentity(state: currentState, theme: currentTheme, animation: currentAnimation, signal: currentSignal, hasNotch: hasNotch, notchWidth: notchWidth, notchHeight: notchHeight, review: currentReview, connectionRequest: currentConnectionRequest, response: currentResponse, contextLabels: backgroundActivity == nil && focusActivity == nil ? currentContextLabels : [], interactionID: currentInteractionID, backgroundActivity: backgroundActivity, focusActivity: focusActivity, primaryObjective: primaryObjective, isHovered: isHovered)
        let retainsDismissedAnswer = currentState == .idle && currentResponse != nil
            && suppressedIdentity?.response == currentResponse
            && suppressedIdentity?.signal == currentSignal
            && (currentInteractionID == nil || suppressedIdentity?.interactionID == currentInteractionID)
        let retainsDismissedBackground = backgroundActivity != nil && suppressedBackgroundActivity == backgroundActivity
        let hiddenIdleAnswer = currentState == .idle && currentResponse != nil && canOpenLauncher
        if suppressedIdentity == identity || retainsDismissedAnswer || retainsDismissedBackground || hiddenIdleAnswer {
            // Returning to idle is the end of the same interaction, not new
            // activity. Never resurrect an answer the user already dismissed.
            if collapseTask == nil {
                panel.orderOut(nil)
                panel.contentView = nil
            }
            return
        }
        let interruptedCollapse = collapseTask != nil
        collapseTask?.cancel()
        collapseTask = nil
        suppressedIdentity = nil
        let identityChanged = renderedIdentity != identity
        if panel.contentView == nil || identityChanged || renderedAudioLevel != currentAudioLevel || renderedSpeechProgress != currentSpeechProgress || renderedPushToTalk != currentPushToTalk || renderedTranscript != currentTranscript {
            if identityChanged {
                autoHideTask?.cancel()
                autoHideTask = nil
            }
            let surface = MacAssistantNotchSurface(
                state: currentState, theme: currentTheme, animation: currentAnimation,
                signal: currentSignal, hasNotch: hasNotch, notchWidth: notchWidth, notchHeight: notchHeight, isHovered: isHovered, review: currentReview, connectionRequest: currentConnectionRequest, response: currentResponse, audioLevel: currentAudioLevel, transcript: currentTranscript, speechProgress: currentSpeechProgress, isPushToTalk: currentPushToTalk, contextLabels: identity.contextLabels,
                backgroundActivity: backgroundActivity,
                focusActivity: focusActivity,
                primaryObjective: identity.primaryObjective,
                onConfirmation: currentConfirmation,
                onConnectionDecision: currentConnectionDecision,
                onBackgroundStop: { [weak self] id in
                    guard let self, self.acceptsBackgroundAction(for: identity),
                          identity.backgroundActivity?.id == id else { return }
                    self.currentBackgroundStop?(id)
                },
                onOpenBackgroundTasks: { [weak self] in
                    guard let self, self.acceptsBackgroundAction(for: identity) else { return }
                    self.currentOpenBackgroundTasks?()
                },
                onOpenDailySummary: { [weak self] in
                    guard let self, self.acceptsBackgroundAction(for: identity) || self.acceptsLauncherAction(for: identity) else { return }
                    self.currentOpenDailySummary?()
                },
                onFocusExtend: { [weak self] in self?.currentFocusExtend?() },
                onFocusStop: { [weak self] in self?.currentFocusStop?() },
                onOpenFocusPlan: { [weak self] in self?.currentOpenFocusPlan?() },
                onToggleExpand: { [weak self] in self?.toggleFocusExpansion() },
                onHoverChanged: { [weak self] in self?.setHovered($0) },
                onStartFocusObjective: { [weak self] obj in self?.currentStartFocusObjective?(obj) },
                onPlayBriefing: { [weak self] in self?.currentPlayBriefing?() },
                onFocusTogglePause: { [weak self] in self?.currentFocusTogglePause?() },
                onAsk: { [weak self] question in
                    guard let self, self.acceptsLauncherAction(for: identity) else { return false }
                    return self.currentAsk?(question) == true
                },
                onEditing: { [weak self] editing in
                    guard let self, self.acceptsLauncherAction(for: identity) else { return }
                    self.editingQuestion = editing
                    if editing {
                        self.panel?.makeKey()
                    } else if self.observesPointer {
                        self.pointerMoved(to: NSEvent.mouseLocation)
                    }
                },
                onCancel: { [weak self] in self?.currentCancel?() },
                onInvoke: { [weak self] in self?.currentInvoke?() },
                onPushToTalkPress: currentPushToTalkPress,
                onPushToTalkRelease: currentPushToTalkRelease,
                onDismiss: { [weak self] in
                    guard let self, self.renderedIdentity == identity else { return }
                    self.hideCurrentPresentation()
                }
            )
            if let host = panel.contentView as? MacAssistantHostingView<MacAssistantNotchSurface> {
                host.rootView = surface
            } else {
                let host = MacAssistantHostingView(rootView: surface)
                // Panel placement owns the window size. An outgoing SwiftUI
                // transition must not impose constraints from the previous view.
                host.sizingOptions = []
                panel.contentView = host
            }
            renderedIdentity = identity
            renderedTranscript = currentTranscript
            renderedAudioLevel = currentAudioLevel
            renderedSpeechProgress = currentSpeechProgress
            renderedPushToTalk = currentPushToTalk
            if identityChanged, currentConnectionRequest == nil,
               let delay = Self.autoHideDelay(for: currentState == .idle && currentResponse != nil ? .success : currentState, signal: currentSignal, backgroundActivity: backgroundActivity, focusActivity: focusActivity, isHovered: isHovered) {
                autoHideTask = Task { @MainActor [weak self] in
                    do { try await Task.sleep(for: .seconds(delay)) }
                    catch { return }
                    guard let self, self.renderedIdentity == identity else { return }
                    self.hideCurrentPresentation()
                }
            }
        }
        let visible = screen.visibleFrame
        let frame = MacAssistantPanelPlacement.frame(
            size: size,
            screenFrame: screen.frame,
            visibleFrame: visible,
            hasNotch: hasNotch,
            notchCenterX: hasNotch ? Self.notchEntryRect(for: screen).midX : screen.frame.midX
        )
        let wasVisible = panel.isVisible
        let shouldAnimate = wasVisible && !interruptedCollapse && currentAnimation != .minimal
            && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if shouldAnimate, resizing?.target != frame, resizing != nil || panel.frame != frame {
            let id = UUID()
            resizing = (id, frame)
            NSAnimationContext.runAnimationGroup { context in
                context.duration = SuzzmeTheme.Motion.presenceExpansion
                context.timingFunction = CAMediaTimingFunction(controlPoints: 0.16, 1, 0.3, 1)
                // Retarget the AppKit animation from its current on-screen position.
                panel.animator().setFrame(frame, display: true)
            } completionHandler: { [weak self] in
                Task { @MainActor [weak self] in
                    guard let self, self.resizing?.id == id else { return }
                    self.resizing = nil
                    if panel.frame != frame { panel.setFrame(frame, display: true) }
                    self.updatePointerCapture(to: NSEvent.mouseLocation)
                }
            }
        } else if !shouldAnimate, !wasVisible || interruptedCollapse || resizing != nil || panel.frame != frame {
            resizing = nil
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0
                panel.animator().setFrame(frame, display: true)
                panel.animator().alphaValue = 1
            }
        }
        // Public window behavior can be reset when macOS reorders a panel.
        if panel.collectionBehavior != Self.collectionBehavior {
            panel.collectionBehavior = Self.collectionBehavior
        }
        if !wasVisible || interruptedCollapse {
            panel.orderFrontRegardless()
        }
        updatePointerCapture(to: NSEvent.mouseLocation)
    }

    private func updatePointerCapture(to point: NSPoint) {
        guard let panel else { return }
        guard panel.isVisible, collapseTask == nil, let identity = renderedIdentity else {
            panel.ignoresMouseEvents = true
            return
        }
        let radii = MacAssistantSurfaceMetrics.cornerRadii(state: identity.state, signal: identity.signal,
                                                         hasDetail: identity.review != nil || identity.connectionRequest != nil || identity.response != nil || identity.backgroundActivity != nil,
                                                         hasFocus: identity.focusActivity != nil,
                                                         isHovered: identity.isHovered)
        let shape = SuzzmeNotchSurfaceShape(attached: identity.hasNotch, neckWidth: identity.notchWidth,
                                           topCornerRadius: radii.top, bottomCornerRadius: radii.bottom)
        if identity.focusActivity != nil {
            panel.ignoresMouseEvents = false
        } else {
            panel.ignoresMouseEvents = !MacPresencePointerRegion.contains(point, in: panel.frame, shape: shape)
        }
    }

    private func acceptsLauncherAction(for identity: PresentationIdentity) -> Bool {
        canOpenLauncher && identity.isHovered && identity.hasNotch && renderedIdentity == identity
            && suppressedIdentity == nil && collapseTask == nil
    }

    private func acceptsBackgroundAction(for identity: PresentationIdentity) -> Bool {
        identity.backgroundActivity != nil && renderedIdentity == identity
            && suppressedIdentity == nil && collapseTask == nil
    }

    private static func hasNotch(_ screen: NSScreen) -> Bool {
        screen.safeAreaInsets.top > 0 && screen.auxiliaryTopLeftArea != nil && screen.auxiliaryTopRightArea != nil
    }

    private static func notchEntryRect(for screen: NSScreen) -> NSRect {
        guard hasNotch(screen), let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea else { return .null }
        return NSRect(x: left.maxX, y: screen.frame.maxY - screen.safeAreaInsets.top,
                      width: max(0, right.minX - left.maxX), height: screen.safeAreaInsets.top)
    }

    private static let collectionBehavior: NSWindow.CollectionBehavior =
        [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]

    static func autoHideDelay(for state: SuzzmeAssistantState, signal: SuzzmeProactivePresenceSignal, backgroundActivity: ScheduledBriefingActivity? = nil, focusActivity: MacFocusActivity? = nil, isHovered: Bool = false) -> Double? {
        if focusActivity != nil { return nil }
        if isHovered && state == .idle && signal == .none && backgroundActivity == nil { return nil }
        if state == .idle, backgroundActivity != nil { return 8 }
        return switch state {
        case .idle: signal == .none ? 3 : 8
        case .success: 5
        case .error: 8
        default: nil
        }
    }

    private var visibleBackgroundActivity: ScheduledBriefingActivity? {
        guard currentState == .idle, currentResponse == nil, currentReview == nil,
              currentConnectionRequest == nil, currentInteractionID == nil else { return nil }
        return currentBackgroundActivity
    }

    private var visibleFocusActivity: MacFocusActivity? {
        guard currentState == .idle, currentResponse == nil, currentReview == nil,
              currentConnectionRequest == nil, currentInteractionID == nil,
              visibleBackgroundActivity == nil else { return nil }
        return currentFocusActivity
    }

    private static func displayID(for screen: NSScreen) -> UInt32 {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
    }

    private func makePanel() -> MacAssistantPanel {
        let panel = MacAssistantPanel(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        // The SwiftUI shape owns its shadow. An NSPanel shadow follows the
        // rectangular window frame and makes the surface look detached.
        panel.hasShadow = false
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = Self.collectionBehavior
        panel.becomesKeyOnlyIfNeeded = true
        panel.acceptsMouseMovedEvents = true
        panel.isMovable = false
        return panel
    }
}

/// Shared geometry for bezel entry and native window click-through.
enum MacPresencePointerRegion {
    /// NSRect.contains excludes the maximum edge. A cursor at the physical
    /// bezel reports exactly maxY, which must remain an accessible target.
    static func contains(_ point: NSPoint, in rect: NSRect) -> Bool {
        guard !rect.isNull, !rect.isInfinite, rect.size.width > 0, rect.size.height > 0,
              rect.origin.x.isFinite, rect.origin.y.isFinite, rect.size.width.isFinite, rect.size.height.isFinite,
              point.x.isFinite, point.y.isFinite else { return false }
        return point.x >= rect.minX && point.x <= rect.maxX && point.y >= rect.minY && point.y <= rect.maxY
    }

    /// Test the shared visual silhouette in top-origin SwiftUI coordinates.
    /// Transparent corners and the edge bloom belong to the app underneath.
    static func contains(_ point: NSPoint, in frame: NSRect, shape: SuzzmeNotchSurfaceShape) -> Bool {
        guard contains(point, in: frame) else { return false }
        let local = CGPoint(x: point.x - frame.minX,
                            y: min(max(frame.maxY - point.y, 0.5), max(0.5, frame.height - 0.5)))
        return shape.path(in: CGRect(origin: .zero, size: frame.size)).contains(local)
    }
}

/// Pins one interaction to its display. Cursor movement and audio updates are
/// presentation inputs, never reasons to migrate an ongoing answer or review.
struct MacPresenceDisplayOwnership {
    private(set) var displayID: UInt32?
    private var ownerID: UUID?

    mutating func resolve(interactionID: UUID?, retainsInteraction: Bool,
                          preferredID: UInt32, availableIDs: Set<UInt32>) -> UInt32 {
        guard retainsInteraction else { reset(); return preferredID }
        if let displayID, availableIDs.contains(displayID),
           interactionID == nil || interactionID == ownerID {
            return displayID
        }
        ownerID = interactionID
        displayID = preferredID
        return preferredID
    }

    mutating func reset() { displayID = nil; ownerID = nil }
}

enum MacAssistantPanelPlacement {
    static func frame(
        size: CGSize,
        screenFrame: NSRect,
        visibleFrame: NSRect,
        hasNotch: Bool,
        notchCenterX: CGFloat
    ) -> NSRect {
        let width = min(size.width, visibleFrame.width)
        let topEdge = hasNotch ? screenFrame.maxY : max(visibleFrame.minY, visibleFrame.maxY - 8)
        let height = min(size.height, topEdge - visibleFrame.minY)
        let centerX = hasNotch ? notchCenterX : visibleFrame.midX
        let x = min(max(visibleFrame.minX, centerX - width / 2), visibleFrame.maxX - width)
        return NSRect(x: x, y: topEdge - height, width: width, height: height)
    }
}

struct MacAssistantNotchSurface: View {
    let state: SuzzmeAssistantState
    let theme: SuzzmePresenceTheme
    let animation: SuzzmePresenceAnimation
    let signal: SuzzmeProactivePresenceSignal
    let hasNotch: Bool
    var notchWidth: CGFloat = 180
    var notchHeight: CGFloat = 0
    var isHovered = false
    var edgeGlow = SuzzmeTheme.Motion.presenceGlow
    var review: SuzzmePresenceReview?
    var connectionRequest: MacGitHubConnectionRequest?
    var response: String?
    var audioLevel: Double = 0
    var transcript = ""
    var speechProgress: Double = 0
    var isPushToTalk = false
    private var isPreparingHeldVoice: Bool { isPushToTalk && state == .understanding }
    var contextLabels: [String] = []
    var backgroundActivity: ScheduledBriefingActivity?
    var focusActivity: MacFocusActivity?
    var primaryObjective: DailyFocusObjective? = nil
    var onConfirmation: ((Bool) -> Void)?
    var onConnectionDecision: ((MacGitHubConnectionDecision) -> Void)?
    var onBackgroundStop: ((UUID) -> Void)?
    var onOpenBackgroundTasks: (() -> Void)?
    var onOpenDailySummary: (() -> Void)?
    var onFocusExtend: (() -> Void)?
    var onFocusStop: (() -> Void)?
    var onOpenFocusPlan: (() -> Void)?
    var onToggleExpand: (() -> Void)?
    var onHoverChanged: ((Bool) -> Void)?
    var onStartFocusObjective: ((DailyFocusObjective) -> Void)? = nil
    var onPlayBriefing: (() -> Void)? = nil
    var onFocusTogglePause: (() -> Void)? = nil
    var onAsk: ((String) -> Bool)?
    var onEditing: ((Bool) -> Void)?
    let onCancel: () -> Void
    let onInvoke: () -> Void
    var onPushToTalkPress: (() -> Void)?
    var onPushToTalkRelease: (() -> Void)?
    var onDismiss: () -> Void = {}
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.scenePhase) private var scenePhase

    private var presentation: SuzzmeAssistantPresentation { .make(for: state) }

    private var visibleFocusActivity: MacFocusActivity? {
        guard state == .idle, review == nil, connectionRequest == nil, response == nil,
              visibleBackgroundActivity == nil else { return nil }
        return focusActivity
    }

    var body: some View {
        let colors = SuzzmePresenceColors.mascot(for: .dark)
        let hasFocus = visibleFocusActivity != nil
        let radii = MacAssistantSurfaceMetrics.cornerRadii(
            state: state, signal: signal,
            hasDetail: review != nil || connectionRequest != nil || response != nil || visibleBackgroundActivity != nil,
            hasFocus: hasFocus,
            isHovered: isHovered
        )
        let shape = SuzzmeNotchSurfaceShape(
            attached: hasNotch, neckWidth: notchWidth,
            topCornerRadius: radii.top, bottomCornerRadius: radii.bottom
        )
        // The quiet notch is a native control. A button gives the mascot,
        // label, microphone cue, keyboard activation and VoiceOver one action.
        // Active panels keep their own buttons and gestures independent.
        if isQuietIdle && hasNotch && isHovered {
            surface(colors: colors, shape: shape)
                .contextMenu { Button("Hide Suzzme", action: onDismiss) }
                .accessibilityAction(named: "Hide Suzzme", onDismiss)
        } else if surfaceTapInvokes {
            Button(action: onInvoke) {
                surface(colors: colors, shape: shape)
                    .contentShape(Rectangle().inset(by: -0.5))
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.defaultAction)
            .accessibilityIdentifier("suzzme-notch-wake")
            .accessibilityLabel("Talk to Suzzme")
            .accessibilityHint("Starts a voice conversation. Right-click for Hide Suzzme.")
            .accessibilityAction(named: "Hide Suzzme", onDismiss)
            .contextMenu { Button("Hide Suzzme", action: onDismiss) }
        } else {
            surface(colors: colors, shape: shape)
                .contentShape(Rectangle().inset(by: -0.5))
                .simultaneousGesture(
                    LongPressGesture(minimumDuration: 0.7).onEnded { _ in onDismiss() }
                )
                .accessibilityAction(named: "Hide Suzzme", onDismiss)
                .contextMenu { Button("Hide Suzzme", action: onDismiss) }
                .accessibilityHint("Press and hold to hide Suzzme")
        }
    }

    private func surface(colors: SuzzmePresenceColors, shape: SuzzmeNotchSurfaceShape) -> some View {
        VStack(spacing: 8) {
            if let focus = visibleFocusActivity {
                MacNotchFocusView(
                    activity: focus,
                    isHovered: isHovered,
                    hasNotch: hasNotch,
                    notchWidth: notchWidth,
                    notchHeight: notchHeight,
                    onToggleExpand: { onToggleExpand?() },
                    onHoverChanged: { onHoverChanged?($0) },
                    onTogglePause: { onFocusTogglePause?() },
                    onExtend: { onFocusExtend?() },
                    onStop: { onFocusStop?() },
                    onOpenPlan: { onOpenFocusPlan?() }
                )
            } else if isQuietIdle && hasNotch {
                if isHovered {
                    hoverControls.transition(.opacity)
                }
            } else if let activity = visibleBackgroundActivity {
                ScrollView {
                    MacBackgroundPreparationView(
                        activity: activity,
                        systemSurface: true,
                        onStop: { onBackgroundStop?($0) },
                        onOpenTasks: { onOpenBackgroundTasks?() },
                        onOpenSummary: { onOpenDailySummary?() }
                    )
                    .padding(.horizontal, SuzzmeTheme.Spacing.medium)
                    .padding(.vertical, SuzzmeTheme.Spacing.small)
                }
                .scrollBounceBehavior(.basedOnSize)
            } else {
                SuzzmeAssistantPresenceView(
                    state: state,
                    theme: theme,
                    animation: animation,
                    proactiveSignal: signal,
                    showsCancel: state != .speaking,
                    systemSurface: true,
                    audioLevel: audioLevel,
                    speechProgress: speechProgress,
                    contextTitle: isPreparingHeldVoice ? "Getting ready to listen…" :
                        !contextLabels.isEmpty && [.understanding, .gatheringContext, .reasoning].contains(state) ? "Looking at this…" : nil,
                    onCancel: onCancel
                )
                if state == .listening {
                    Text(transcript.isEmpty ? "Speak naturally. I’m listening…" : transcript)
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(transcript.isEmpty ? 0.7 : 1))
                        .lineLimit(2)
                        .truncationMode(.head)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, SuzzmeTheme.Spacing.medium)
                        .accessibilityLabel(transcript.isEmpty ? "Waiting for speech" : "Recognized speech: \(transcript)")
                        .accessibilityIdentifier("suzzme-notch-voice-transcript")
                    Text(isPushToTalk ? "Release to send" : "Pause to send automatically")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.8))
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, SuzzmeTheme.Spacing.medium)
                        .padding(.bottom, SuzzmeTheme.Spacing.small)
                } else if state == .speaking {
                    HStack {
                        Text("Reading the answer aloud")
                            .font(.caption).foregroundStyle(.white.opacity(0.8))
                        Spacer(minLength: 0)
                        Button("Stop speaking", action: onCancel)
                            .buttonStyle(.bordered)
                            .accessibilityIdentifier("suzzme-notch-voice-stop")
                            .keyboardShortcut(.cancelAction)
                    }
                    .frame(minHeight: SuzzmeTheme.Layout.touchTarget)
                    .padding(.horizontal, SuzzmeTheme.Spacing.medium)
                    .padding(.bottom, SuzzmeTheme.Spacing.small)
                }
                if !contextLabels.isEmpty {
                    HStack(spacing: 6) { contextChips }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, SuzzmeTheme.Spacing.medium)
                }
                if isPreparingHeldVoice, let response {
                    Text(response)
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.8))
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, SuzzmeTheme.Spacing.medium)
                } else if !isPreparingHeldVoice, let response {
                    ScrollView {
                        SuzzmeAnswerCard(text: response, systemSurface: true)
                    }
                    .frame(maxHeight: 150)
                    .scrollBounceBehavior(.basedOnSize)
                    .padding(.horizontal, SuzzmeTheme.Spacing.medium)
                    HStack(spacing: SuzzmeTheme.Spacing.small) {
                        ShareLink(item: response) {
                            Label("Share", systemImage: "square.and.arrow.up")
                                .frame(minHeight: SuzzmeTheme.Layout.touchTarget)
                        }
                        .help("Share this answer")
                        Spacer()
                        Button("Reply", action: onInvoke)
                            .frame(minHeight: SuzzmeTheme.Layout.touchTarget)
                            .keyboardShortcut(.defaultAction)
                            .help("Ask a follow-up without closing the answer")
                    }
                    .buttonStyle(.bordered)
                    .tint(.white)
                    .padding(.horizontal, SuzzmeTheme.Spacing.medium)
                    .padding(.bottom, SuzzmeTheme.Spacing.small)
                }
                if let review {
                    ScrollView {
                        Text(review.title)
                            .font(.headline)
                            .foregroundStyle(.white)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    .padding(.horizontal, SuzzmeTheme.Spacing.medium)
                    let layout = dynamicTypeSize.isAccessibilitySize
                        ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                        : AnyLayout(HStackLayout(spacing: 8))
                    layout {
                        Button("Cancel", role: .cancel) { onConfirmation?(false) }
                            .frame(minHeight: 44)
                            .keyboardShortcut(.cancelAction)
                        if !dynamicTypeSize.isAccessibilitySize { Spacer() }
                        Button(review.confirmationLabel, role: review.isDestructive ? .destructive : nil) { onConfirmation?(true) }
                            .frame(minHeight: 44)
                            .keyboardShortcut(.defaultAction)
                            .tint(review.isDestructive ? .red : .accentColor)
                            .foregroundStyle(review.isDestructive ? Color.red : Color.primary)
                    }
                    .buttonStyle(.bordered)
                    .padding(.horizontal, 18)
                    .padding(.bottom, 14)
                }
                if let connectionRequest {
                    MacBrowserConnectionCard(request: connectionRequest, onDecision: onConnectionDecision)
                        .padding(.horizontal, SuzzmeTheme.Spacing.medium)
                        .padding(.bottom, SuzzmeTheme.Spacing.small)
                }
            }
        }
        .padding(.top, hasNotch ? notchHeight : 0)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .overlay(alignment: .top) {
            if isQuietIdle && hasNotch && notchHeight >= 20 {
                HStack {
                    SuzzmeMascot(state: .idle, size: min(24, notchHeight - 2), animation: .minimal)
                        .shadow(color: colors.primary.opacity(0.48), radius: 6)
                    Spacer()
                    Image(systemName: "waveform")
                        .font(.body.bold()).foregroundStyle(colors.highlight)
                        .frame(width: 24)
                }
                .padding(.horizontal, 18)
                .frame(height: notchHeight)
                .accessibilityHidden(true)
                .allowsHitTesting(false)
            }
        }
        .background(.black, in: shape)
        .clipShape(shape)
        .overlay {
            SuzzmeNotchEdgeTrace(
                shape: shape,
                glow: edgeGlow,
                primary: statusAccent ?? colors.primary,
                secondary: statusAccent ?? colors.secondary,
                highlight: statusAccent ?? colors.highlight,
                state: state,
                isActive: presentation.emphasis != .ambient || visibleFocusActivity != nil,
                animation: animation
            )
        }
        .animation(surfaceTransition, value: state)
        .animation(surfaceTransition, value: review?.id)
        .animation(surfaceTransition, value: response != nil)
        .animation(surfaceTransition, value: signal)
        .animation(surfaceTransition, value: visibleBackgroundActivity)
        .animation(surfaceTransition, value: visibleFocusActivity?.id)
        .animation(surfaceTransition, value: isHovered)
        .animation(surfaceTransition, value: visibleFocusActivity?.isPaused)
        .environment(\.colorScheme, .dark)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(
            visibleFocusActivity.map { "Suzzme Focus Session. \($0.title). \($0.remainingDescription)" }
            ?? (isQuietIdle && hasNotch ? (isHovered ? "Ask Suzzme and quick actions" : "Talk to Suzzme") : (visibleBackgroundActivity.map { "Suzzme. Daily Summary. \($0.title)" } ?? presentation.systemStatus))
        )
    }

    private var hoverControls: some View {
        VStack(spacing: 8) {
            MacNotchQuestionField(onAsk: onAsk, onEditing: onEditing, dismiss: onDismiss)
            HStack(spacing: 6) {
                notchAction("Talk", "mic.fill", .cyan, "talk", onInvoke)
                if let onOpenDailySummary {
                    notchAction("Summary", "sun.max.fill", .orange, "briefing", onOpenDailySummary)
                }
                if let onPlayBriefing {
                    notchAction("Briefing", "play.fill", .mint, "play-briefing", onPlayBriefing)
                }
                if let onPushToTalkPress, let onPushToTalkRelease {
                    MacNotchHoldToTalkControl(onPress: onPushToTalkPress,
                        onRelease: onPushToTalkRelease, onAccessibleActivate: onInvoke)
                }
            }

            if let objective = primaryObjective {
                HStack(spacing: 6) {
                    Image(systemName: "star.fill")
                        .font(.caption2)
                        .foregroundStyle(.yellow)
                        .accessibilityHidden(true)

                    VStack(alignment: .leading, spacing: 0) {
                        HStack(spacing: 4) {
                            Text("THE ONE THING")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(SuzzmeTheme.intelligencePrimary)
                            Text("· \(objective.source)")
                                .font(.caption2)
                                .foregroundStyle(.white.opacity(0.60))
                        }
                        Text(objective.title)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                    }

                    Spacer(minLength: 4)

                    if let onStartFocusObjective {
                        Button {
                            onStartFocusObjective(objective)
                        } label: {
                            HStack(spacing: 3) {
                                Image(systemName: "sparkles")
                                    .font(.caption2)
                                Text("Focus 25m")
                                    .font(.caption2.weight(.bold))
                            }
                            .foregroundStyle(.white)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(SuzzmeTheme.intelligencePrimary, in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("suzzme-notch-start-focus")
                        .accessibilityLabel("Start 25-minute focus on \(objective.title)")
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 8)
    }

    private func notchAction(_ title: String, _ symbol: String, _ tint: Color,
                             _ id: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: symbol).foregroundStyle(tint)
                Text(title).foregroundStyle(.white)
            }
            .font(.subheadline.weight(.semibold))
            .fixedSize()
            .frame(maxWidth: .infinity, minHeight: SuzzmeTheme.Layout.touchTarget)
            .background(tint.opacity(reduceTransparency ? 0.22 : 0.14), in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("suzzme-notch-\(id)")
        .accessibilityLabel(id == "talk" ? "Talk to Suzzme" : id == "briefing" ? "Open Daily Summary" : "Play briefing")
    }

    private var contextChips: some View {
        ForEach(contextLabels, id: \.self) { label in
            Text(label)
                .font(.caption2.weight(.medium))
                .lineLimit(1)
                .accessibilityLabel(label)
                .foregroundStyle(.white.opacity(0.82))
                .padding(.horizontal, SuzzmeTheme.Spacing.xs)
                .padding(.vertical, SuzzmeTheme.Spacing.xxs)
                .background(.white.opacity(reduceTransparency ? 0.18 : 0.09), in: Capsule())
        }
    }

    private var surfaceTapInvokes: Bool {
        guard review == nil, connectionRequest == nil, response == nil, visibleBackgroundActivity == nil, visibleFocusActivity == nil else { return false }
        return switch state {
        case .idle, .success, .error: true
        default: false
        }
    }

    private var isQuietIdle: Bool {
        state == .idle && signal == .none && review == nil
            && connectionRequest == nil && response == nil && visibleBackgroundActivity == nil && visibleFocusActivity == nil
    }

    private var visibleBackgroundActivity: ScheduledBriefingActivity? {
        guard state == .idle, response == nil, review == nil, connectionRequest == nil else { return nil }
        return backgroundActivity
    }

    private var statusAccent: Color? {
        if visibleFocusActivity?.isPaused == true { return SuzzmeTheme.warning }
        return switch presentation.emphasis {
        case .success: SuzzmeTheme.success
        case .error: SuzzmeTheme.warning
        case .ambient, .active, .confirmation: nil
        }
    }

    private var surfaceTransition: Animation? {
        guard !reduceMotion, animation != .minimal, scenePhase == .active,
              state != .awaitingConfirmation, state != .error,
              review == nil, connectionRequest == nil else { return nil }
        return .spring(duration: SuzzmeTheme.Motion.presenceExpansion, bounce: animation == .pulse ? 0.08 : 0)
    }
}

private struct MacNotchQuestionField: View {
    let onAsk: ((String) -> Bool)?
    let onEditing: ((Bool) -> Void)?
    let dismiss: () -> Void
    @State private var draft = ""
    @FocusState private var focused: Bool
    @Environment(\.colorSchemeContrast) private var contrast

    private var question: String { draft.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        HStack(spacing: 8) {
            TextField("Ask Suzzme anything…", text: $draft)
                .textFieldStyle(.plain)
                .font(.body)
                .foregroundStyle(.white)
                .focused($focused)
                .onChange(of: focused) { onEditing?($1) }
                .onSubmit(submit)
                .onExitCommand(perform: dismiss)
                .accessibilityIdentifier("suzzme-notch-question")
                .padding(.leading, 15)
            Button(action: submit) {
                Image(systemName: "arrow.up.circle.fill")
                    .font(.title)
                    .foregroundStyle(question.isEmpty ? Color.gray : .white)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(question.isEmpty || onAsk == nil)
            .accessibilityLabel("Send question")
            .accessibilityIdentifier("suzzme-notch-send")
        }
        .background(Color(white: 0.105), in: RoundedRectangle(cornerRadius: 14))
        .overlay {
            RoundedRectangle(cornerRadius: 14)
                .strokeBorder(contrast == .increased ? .white : .white.opacity(focused ? 0.55 : 0.13))
                .allowsHitTesting(false)
        }
    }

    private func submit() {
        guard !question.isEmpty, onAsk?(question) == true else { return }
        draft = ""
        focused = false
    }
}

private struct MacNotchHoldToTalkControl: View {
    let onPress: () -> Void
    let onRelease: () -> Void
    let onAccessibleActivate: () -> Void
    @State private var isPressed = false

    var body: some View {
        Label("Hold", systemImage: "mic.fill")
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.white)
            .frame(minHeight: SuzzmeTheme.Layout.touchTarget)
            .padding(.horizontal, SuzzmeTheme.Spacing.medium)
            .background(SuzzmeTheme.intelligencePrimary.opacity(0.72), in: Capsule())
            .contentShape(Capsule())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in
                        guard !isPressed else { return }
                        isPressed = true
                        onPress()
                    }
                    .onEnded { _ in
                        guard isPressed else { return }
                        isPressed = false
                        onRelease()
                    }
            )
            .accessibilityElement()
            .accessibilityAddTraits(.isButton)
            .accessibilityIdentifier("suzzme-notch-hold")
            .accessibilityLabel("Hold to talk")
            .accessibilityHint("Press and hold, then release to send. VoiceOver activation starts tap-to-talk.")
            .accessibilityAction { onAccessibleActivate() }
            .help("Hold to talk; release to send")
    }
}

/// The entire silhouette attaches to the display's top edge. The measured
/// cutout controls minimum width; its height is a content inset, never a gap
/// in the black surface. The fill and glow share one path.
struct SuzzmeNotchSurfaceShape: Shape {
    var attached: Bool
    var neckWidth: CGFloat
    var topCornerRadius: CGFloat = 8
    var bottomCornerRadius: CGFloat = 18

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { .init(topCornerRadius, bottomCornerRadius) }
        set {
            topCornerRadius = newValue.first
            bottomCornerRadius = newValue.second
        }
    }

    func path(in rect: CGRect) -> Path {
        guard isValid(rect) else { return Path() }
        guard attached else { return RoundedRectangle(cornerRadius: 24, style: .continuous).path(in: rect) }
        var path = skirtPath(in: rect)
        path.closeSubpath()
        return path
    }

    /// Open skirt: concave top corners, sides and rounded bottom. Its endpoints
    /// touch the display edge; the flat bezel line remains deliberately dark.
    func skirtPath(in rect: CGRect) -> Path {
        guard isValid(rect) else { return Path() }
        guard attached else { return RoundedRectangle(cornerRadius: 24, style: .continuous).path(in: rect) }
        let neck = min(nonnegative(neckWidth), rect.width)
        let top = min(nonnegative(topCornerRadius), rect.height, (rect.width - neck) / 2)
        let bottom = min(nonnegative(bottomCornerRadius), rect.width / 2 - top, rect.height - top)
        let bodyTop = rect.minY
        let left = rect.minX + top
        let right = rect.maxX - top
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: bodyTop))
        path.addQuadCurve(to: CGPoint(x: left, y: bodyTop + top), control: CGPoint(x: left, y: bodyTop))
        path.addLine(to: CGPoint(x: left, y: rect.maxY - bottom))
        path.addQuadCurve(to: CGPoint(x: left + bottom, y: rect.maxY), control: CGPoint(x: left, y: rect.maxY))
        path.addLine(to: CGPoint(x: right - bottom, y: rect.maxY))
        path.addQuadCurve(to: CGPoint(x: right, y: rect.maxY - bottom), control: CGPoint(x: right, y: rect.maxY))
        path.addLine(to: CGPoint(x: right, y: bodyTop + top))
        path.addQuadCurve(to: CGPoint(x: rect.maxX, y: bodyTop), control: CGPoint(x: right, y: bodyTop))
        return path
    }

    private func nonnegative(_ value: CGFloat) -> CGFloat { value.isFinite ? max(0, value) : 0 }

    private func isValid(_ rect: CGRect) -> Bool {
        !rect.isNull && !rect.isInfinite
            && rect.origin.x.isFinite && rect.origin.y.isFinite
            && rect.size.width.isFinite && rect.size.height.isFinite
            && rect.maxX.isFinite && rect.maxY.isFinite
            && rect.size.width > 0 && rect.size.height > 0
    }
}

/// Animates exactly the same radii as the fill without closing the bezel edge.
private struct SuzzmeNotchRimShape: Shape {
    var surface: SuzzmeNotchSurfaceShape

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { surface.animatableData }
        set { surface.animatableData = newValue }
    }

    func path(in rect: CGRect) -> Path { surface.skirtPath(in: rect) }
}

private struct SuzzmeNotchEdgeTrace: View {
    let shape: SuzzmeNotchSurfaceShape
    let glow: Double
    let primary: Color
    let secondary: Color
    let highlight: Color
    let state: SuzzmeAssistantState
    let isActive: Bool
    let animation: SuzzmePresenceAnimation

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.scenePhase) private var scenePhase
    @State private var phase: CGFloat = 0
    @State private var sweep: CGFloat = 0
    private var motion: SuzzmePresenceMotion { .make(for: state) }

    var body: some View {
        SuzzmeNotchRimShape(surface: shape)
            .stroke(
                LinearGradient(
                    colors: isActive ? [primary, secondary, highlight, primary] : [.white.opacity(0.18), .white.opacity(0.3)],
                    startPoint: UnitPoint(x: phase * motion.travel, y: 0),
                    endPoint: UnitPoint(x: 1 - phase * motion.travel, y: 1)
                ),
                style: StrokeStyle(
                    lineWidth: contrast == .increased ? 2 : isActive ? 1.6 : 0.7,
                    lineCap: .round,
                    lineJoin: .round
                )
            )
            .background {
                if isActive && !reduceTransparency && contrast != .increased {
                    SuzzmeNotchRimShape(surface: shape)
                        .stroke(primary.opacity(0.18 + Double(phase) * 0.12), lineWidth: 5)
                        .blur(radius: 3)
                }
            }
            .overlay {
                // One finite pass follows the same open rim as the black fill.
                // It never crosses the physical cutout or loops while waiting.
                SuzzmeNotchRimShape(surface: shape)
                    .trim(from: max(0, sweep - 0.22), to: sweep)
                    .stroke(highlight, style: StrokeStyle(lineWidth: contrast == .increased ? 2.5 : 2,
                                                         lineCap: .round, lineJoin: .round))
                    .opacity(isActive ? Double(phase) * 0.9 : 0)
            }
            .shadow(
                color: reduceTransparency || contrast == .increased || !isActive ? .clear : primary.opacity(glow + Double(phase) * 0.1),
                radius: isActive ? 2 + phase * 3 : 0
            )
            .opacity(isActive ? 0.78 + Double(phase) * 0.22 : 0.36)
            .allowsHitTesting(false)
            .task(id: "\(state.rawValue)-\(animation.rawValue)-\(reduceMotion)-\(scenePhase == .active)") {
                var reset = Transaction()
                reset.disablesAnimations = true
                withTransaction(reset) { phase = 0; sweep = 0 }
                guard isActive, SuzzmePresenceMotion.allowsMotion(state: state, animation: animation,
                                                                  reduceMotion: reduceMotion, isActive: scenePhase == .active) else { return }
                let duration = motion.entryDuration(for: animation)
                withAnimation(.smooth(duration: duration)) { phase = 1 }
                withAnimation(.easeInOut(duration: min(1.2, duration + 0.45))) { sweep = 1 }
                do { try await Task.sleep(for: .seconds(duration)) }
                catch { return }
                guard !Task.isCancelled else { return }
                withAnimation(.easeOut(duration: SuzzmeTheme.Motion.calm)) { phase = 0 }
            }
            .accessibilityHidden(true)
    }
}

enum MacAssistantSurfaceMetrics {
    static func cornerRadii(state: SuzzmeAssistantState, signal: SuzzmeProactivePresenceSignal, hasDetail: Bool, hasFocus: Bool = false, isHovered: Bool = false) -> (top: CGFloat, bottom: CGFloat) {
        if hasDetail { return (12, 22) }
        if hasFocus { return (10, 18) }
        if state == .idle && signal == .none {
            return isHovered ? (10, 18) : (6, 12)
        }
        return (8, 18)
    }

    static func size(
        state: SuzzmeAssistantState,
        signal: SuzzmeProactivePresenceSignal,
        notchWidth: CGFloat,
        review: SuzzmePresenceReview? = nil,
        response: String? = nil,
        connectionRequest: MacGitHubConnectionRequest? = nil,
        notchHeight: CGFloat = 0,
        contextLabels: [String] = [],
        backgroundActivity: ScheduledBriefingActivity? = nil,
        focusActivity: MacFocusActivity? = nil,
        isHovered: Bool = false,
        primaryObjective: DailyFocusObjective? = nil
    ) -> CGSize {
        let showsFocus = state == .idle && review == nil && response == nil && connectionRequest == nil && backgroundActivity == nil && focusActivity != nil
        let showsBackground = state == .idle && review == nil && response == nil && connectionRequest == nil && backgroundActivity != nil && !showsFocus
        let hasDetail = review != nil || response != nil || connectionRequest != nil || showsBackground
        let compactIdle = state == .idle && signal == .none && !hasDetail && !showsFocus
        let width: CGFloat
        let height: CGFloat

        // Never make the attachment narrower than the measured physical cutout.
        let cutoutWidth = notchWidth.isFinite ? max(0, notchWidth) : 0
        let activeWidth = max(cutoutWidth + SuzzmeTheme.Spacing.large,
                              min(max(328, cutoutWidth + 148), 380.0))
        if showsFocus {
            width = isHovered ? max(380, cutoutWidth + 180) : max(320, cutoutWidth + 140)
            height = isHovered ? 224 : 38
        } else if hasDetail {
            width = connectionRequest == nil ? activeWidth : max(activeWidth, 560)
            if showsBackground, let activity = backgroundActivity {
                // Short receipts fit their content; longer recovery text remains
                // bounded by the existing scroll surface. Include native button
                // chrome and the same outer padding used by the rendered view.
                let textWidth = max(1, activeWidth - 2 * SuzzmeTheme.Spacing.medium)
                func measuredHeight(_ text: String, style: NSFont.TextStyle) -> CGFloat {
                    ceil((text as NSString).boundingRect(
                        with: CGSize(width: textWidth, height: 1_000),
                        options: [.usesLineFragmentOrigin, .usesFontLeading],
                        attributes: [.font: NSFont.preferredFont(forTextStyle: style)]
                    ).height)
                }
                let headerHeight = max(44, measuredHeight(activity.title, style: .headline) + 20)
                let messageHeight = measuredHeight(activity.message, style: .subheadline)
                let retryHeight: CGFloat = activity.retryAt == nil ? 0 : 24
                height = min(296, ceil(headerHeight + messageHeight + retryHeight + 88))
            } else if connectionRequest != nil {
                height = 210
            } else if review != nil {
                height = 248
            } else {
                let measured = (response ?? "") as NSString
                let textHeight = measured.boundingRect(
                    with: CGSize(width: activeWidth - 32, height: 1_000),
                    options: [.usesLineFragmentOrigin, .usesFontLeading],
                    attributes: [.font: NSFont.preferredFont(forTextStyle: .body)]
                ).height
                height = min(344, max(200, ceil(textHeight) + 172))
            }
        } else if compactIdle {
            if isHovered {
                width = max(464, cutoutWidth + 120)
                height = primaryObjective == nil ? 120 : 180
            } else {
                width = max(196, cutoutWidth + 96)
                height = 8
            }
        } else if state == .idle {
            width = activeWidth
            height = 78
        } else {
            width = activeWidth
            height = state == .listening ? 150 : state == .speaking ? 146 : 78
        }
        return CGSize(width: width, height: height + max(0, notchHeight) + (showsBackground || contextLabels.isEmpty ? 0 : 32))
    }
}

/// One listen-only event tap sees both foreground and background keyboard edges.
/// Its source runs on the main run loop; no event is swallowed or rewritten.
@MainActor @Observable
final class MacInvocationShortcutMonitor {
    nonisolated(unsafe) static var onMagicReplyTrigger: (@MainActor () -> Void)?

    private(set) var status: MacGlobalShortcutStatus = .disabled
    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var reducer = SuzzmePushToTalkEdgeReducer()
    private var shortcut: SuzzmeKeyboardShortcut = .disabled
    private var invoke: (() -> Void)?
    private var release: (() -> Void)?
    private var cancel: (() -> Void)?
    private var isInvocationActive: (() -> Bool)?
    private var availabilityChanged: ((Bool) -> Void)?

    var isPressed: Bool { reducer.isPressed }

    func start(
        shortcut: SuzzmeKeyboardShortcut,
        enabled: Bool = true,
        isInvocationActive: @escaping () -> Bool,
        invoke: @escaping () -> Void,
        release: @escaping () -> Void = {},
        cancel: @escaping () -> Void,
        availabilityChanged: @escaping (Bool) -> Void = { _ in }
    ) {
        let shouldMonitor = enabled && shortcut.isEnabled
        let hasPermission = shouldMonitor && CGPreflightListenEventAccess()
        // Permission refreshes must not interrupt a held chord or replace its
        // owner callbacks. Reuse only a genuinely healthy tap, not stale status.
        if shouldMonitor, self.shortcut == shortcut, status == .ready, hasPermission,
           let eventTap, CFMachPortIsValid(eventTap), CGEvent.tapIsEnabled(tap: eventTap),
           let runLoopSource, CFRunLoopSourceIsValid(runLoopSource) {
            return
        }
        stop()
        self.shortcut = shortcut
        self.isInvocationActive = isInvocationActive
        self.invoke = invoke
        self.release = release
        self.cancel = cancel
        self.availabilityChanged = availabilityChanged
        guard shouldMonitor else { setStatus(.disabled); return }
        // Launch never requests permission. Only an explicit Settings action may.
        guard hasPermission else { setStatus(.needsPermission); return }
        // Reconfiguration or recovery cannot turn an already-held chord into
        // a new voice request. Wait for its release before accepting another.
        resetPressedState()
        let eventMask = [CGEventType.flagsChanged, .keyDown, .keyUp].reduce(CGEventMask(0)) {
            $0 | (CGEventMask(1) << $1.rawValue)
        }
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .listenOnly,
            eventsOfInterest: eventMask,
            callback: Self.eventTapCallback,
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else { setStatus(.unavailable); return }
        guard let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0) else {
            CFMachPortInvalidate(tap)
            setStatus(.unavailable)
            return
        }
        eventTap = tap
        runLoopSource = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        if CGEvent.tapIsEnabled(tap: tap) {
            setStatus(.ready)
        } else {
            removeEventTap()
            setStatus(.unavailable)
        }
    }

    func stop() {
        if reducer.isPressed { cancel?() }
        reducer = SuzzmePushToTalkEdgeReducer()
        removeEventTap()
        invoke = nil
        release = nil
        cancel = nil
        isInvocationActive = nil
        availabilityChanged = nil
        status = .disabled
    }

    private func removeEventTap() {
        if let runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), runLoopSource, .commonModes)
            self.runLoopSource = nil
        }
        if let eventTap {
            CFMachPortInvalidate(eventTap)
            self.eventTap = nil
        }
    }

    func resetPressedState() {
        _ = reducer.handle(.init(kind: .reset, modifiers: Self.modifiers(CGEventSource.flagsState(.combinedSessionState))), shortcut: shortcut)
    }

    isolated deinit { stop() }

    private func setStatus(_ status: MacGlobalShortcutStatus) {
        self.status = status
        availabilityChanged?(status == .ready)
    }

    private func handle(eventTypeRawValue: UInt32, keyCode: UInt16, modifiers: SuzzmeShortcutModifiers, isRepeat: Bool) {
        guard eventTap != nil, let eventType = CGEventType(rawValue: eventTypeRawValue) else { return }
        if eventType == .tapDisabledByTimeout || eventType == .tapDisabledByUserInput {
            let wasPressed = reducer.isPressed
            resetPressedState()
            // A lost key-up retires this held capture. An unrelated text or
            // already-released voice response does not belong to the tap.
            if wasPressed { cancel?() }
            guard let eventTap, CGPreflightListenEventAccess() else {
                removeEventTap()
                setStatus(.needsPermission)
                return
            }
            CGEvent.tapEnable(tap: eventTap, enable: true)
            if CGEvent.tapIsEnabled(tap: eventTap) {
                setStatus(.ready)
            } else {
                removeEventTap()
                setStatus(.unavailable)
            }
            return
        }
        guard status == .ready else { return }
        if eventType == .keyDown, keyCode == 15, modifiers == [.command, .shift], !isRepeat {
            Task { @MainActor in
                Self.onMagicReplyTrigger?()
            }
            return
        }
        if eventType == .keyDown, keyCode == 53, !isRepeat,
           isInvocationActive?() == true {
            _ = reducer.handle(.init(kind: .reset, modifiers: modifiers), shortcut: shortcut)
            cancel?()
            return
        }
        let kind: SuzzmePushToTalkKeyEvent.Kind
        switch eventType {
        case .flagsChanged: kind = .flagsChanged
        case .keyDown: kind = .keyDown
        case .keyUp: kind = .keyUp
        default: return
        }
        switch reducer.handle(.init(kind: kind, keyCode: keyCode, modifiers: modifiers,
                                  isRepeat: isRepeat), shortcut: shortcut) {
        case .none: break
        case .pressed: invoke?()
        case .released: release?()
        case .cancelled: cancel?()
        }
    }

    nonisolated private static func modifiers(_ flags: CGEventFlags) -> SuzzmeShortcutModifiers {
        var modifiers: SuzzmeShortcutModifiers = []
        if flags.contains(.maskControl) { modifiers.insert(.control) }
        if flags.contains(.maskAlternate) { modifiers.insert(.option) }
        if flags.contains(.maskCommand) { modifiers.insert(.command) }
        if flags.contains(.maskShift) { modifiers.insert(.shift) }
        return modifiers
    }

    nonisolated private static let eventTapCallback: CGEventTapCallBack = { _, type, event, userInfo in
        if let userInfo {
            let address = UInt(bitPattern: userInfo)
            let eventTypeRawValue = type.rawValue
            let keyCode = UInt16(truncatingIfNeeded: event.getIntegerValueField(.keyboardEventKeycode))
            let modifiers = MacInvocationShortcutMonitor.modifiers(event.flags)
            let isRepeat = event.getIntegerValueField(.keyboardEventAutorepeat) != 0
            MainActor.assumeIsolated {
                guard let pointer = UnsafeMutableRawPointer(bitPattern: address) else { return }
                let monitor = Unmanaged<MacInvocationShortcutMonitor>.fromOpaque(pointer).takeUnretainedValue()
                monitor.handle(eventTypeRawValue: eventTypeRawValue, keyCode: keyCode, modifiers: modifiers, isRepeat: isRepeat)
            }
        }
        return Unmanaged.passUnretained(event)
    }
}

#endif
