import SwiftUI
#if os(macOS)
import AppKit
import PDFKit
import ImageIO
#endif

struct BriefingView: View {
    @Environment(AppEnvironment.self) private var environment
    #if os(macOS)
    @AppStorage("suzzme.dailySummary.autoRefresh") private var autoRefresh = true
    #endif

    var body: some View {
        SuzzmePage {
            header
            #if os(macOS)
            if environment.sharesSummaryWithIPhone { deliveryStatus }
            #endif
            if !environment.proactivePreferences.dailyBriefingEnabled {
                SuzzmeEmptyState(
                    symbol: "moon.zzz",
                    title: "Daily Summary is off",
                    message: "Turn it on when you want Suzzme to arrange the useful parts of your day."
                )
                NavigationLink("Open Daily Summary Settings") { ProactiveIntelligenceSettingsView() }
                    .buttonStyle(.borderedProminent)
                    .suzzmeProminentContrast()
            } else if let briefing = environment.proactiveSnapshot?.briefing {
                if environment.isPreparingBriefing {
                    Label("Checking for newer updates…", systemImage: "arrow.clockwise")
                        .font(.caption)
                        .foregroundStyle(SuzzmeTheme.textSecondary)
                } else if let error = environment.proactiveError {
                    Label(error, systemImage: "exclamationmark.circle")
                        .font(.caption)
                        .foregroundStyle(SuzzmeTheme.textSecondary)
                }
                if let edition = briefing.edition, !edition.retrySources.isEmpty {
                    Label("Refresh to retry sources that missed the scheduled check.", systemImage: "arrow.clockwise")
                        .font(.subheadline).foregroundStyle(SuzzmeTheme.textSecondary)
                }
                briefingContent(briefing)
                if let edition = briefing.edition, !edition.updates.isEmpty {
                    SuzzmeCard {
                        SuzzmeSectionHeader(title: "Since \(editionTime(briefing.informationCutoff, edition))")
                        ForEach(edition.updates) { item in
                            BriefingItemView(item: item)
                            if item.id != edition.updates.last?.id { Divider() }
                        }
                    }
                    .accessibilityIdentifier("suzzme-summary-newer-activity")
                }
            } else if environment.isPreparingBriefing {
                HStack(spacing: SuzzmeTheme.Spacing.medium) {
                    SuzzmeMascot(
                        state: environment.presenceState,
                        size: SuzzmeTheme.Layout.touchTarget,
                        animation: environment.invocation.presenceAnimation,
                        audioLevel: environment.voice.isListening ? environment.voice.audioLevel : 0,
                        speechProgress: environment.voice.isSpeaking ? environment.voice.speechProgress : 0
                    )
                    .accessibilityHidden(true)
                    Text("Checking what changed…")
                        .font(.subheadline.weight(.medium))
                }
                .padding(.vertical, SuzzmeTheme.Spacing.large)
                .accessibilityElement(children: .combine)
            } else if let error = environment.proactiveError {
                SuzzmeEmptyState(symbol: "exclamationmark.circle", title: "Your Daily Summary is unavailable", message: error)
                Button("Try Again") { Task { await environment.prepareProactiveBriefing(showActivity: true) } }
                    .buttonStyle(.borderedProminent)
                    .suzzmeProminentContrast()
            } else {
                SuzzmeEmptyState(
                    symbol: "checkmark.circle",
                    title: emptyTitle,
                    message: emptyMessage
                )
                Button("Check Again") { Task { await environment.prepareProactiveBriefing(showActivity: true) } }
                    .buttonStyle(.bordered)
            }

            #if os(macOS)
            if environment.proactivePreferences.dailyBriefingEnabled, !environment.isPreparingBriefing {
                sourceChecks
            }
            #endif
        }
        #if os(macOS)
        .task(id: autoRefresh) {
            await environment.loadProactiveState()
            guard autoRefresh, environment.proactivePreferences.dailyBriefingEnabled,
                  !Task.isCancelled else { return }
            await environment.prepareProactiveBriefing(refresh: true)
        }
        #else
        .task { await environment.loadProactiveState() }
        #endif
        .refreshable { await environment.prepareProactiveBriefing(showActivity: true) }
        #if os(macOS)
        .toolbar {
            ToolbarItem(placement: .automatic) {
                Button {
                    Task { await environment.prepareProactiveBriefing(showActivity: true) }
                } label: {
                    Label("Refresh Daily Summary", systemImage: "arrow.clockwise")
                }
                .help("Check new activity and retry missed sources")
            }
            ToolbarItem(placement: .automatic) {
                NavigationLink { BackgroundTasksView() } label: {
                    Label("Background Tasks", systemImage: "clock.arrow.circlepath")
                }
            }
        }
        #endif
    }

    #if os(macOS)
    @ViewBuilder private var sourceChecks: some View {
        let sources = environment.informationHealth.filter {
            $0.enabled && InformationSourceID.dailySummarySources.contains($0.source)
        }
        if !sources.isEmpty {
            SuzzmeCard {
                DisclosureGroup("Source checks") {
                    ForEach(sources) { source in
                        LabeledContent(source.source == .calendar ? "Apple Calendar" : source.source.title) {
                            if source.state != .healthy || source.limited {
                                Label(source.state == .healthy ? "Partially checked" : source.state.label,
                                      systemImage: "exclamationmark.triangle")
                            } else if let checkedAt = source.lastSuccess {
                                Label {
                                    Text(checkedAt, format: .dateTime.month().day().hour().minute())
                                } icon: {
                                    Image(systemName: "checkmark.circle")
                                }
                                .accessibilityLabel("Checked \(checkedAt.formatted(date: .abbreviated, time: .shortened))")
                            } else {
                                Text("Waiting for first check")
                            }
                        }
                        if source.source == .connectedApps, let selection = environment.googleCalendarSelection, selection.enabled {
                            let state = environment.googleCalendarSummaryState
                            LabeledContent("Google Calendar") {
                                if state == .healthy, let checked = selection.lastSuccess {
                                    let result = selection.recordCount == 0 ? "No events found" : "Checked"
                                    Label("\(result) · \(checked.formatted(date: .abbreviated, time: .shortened))",
                                          systemImage: "checkmark.circle")
                                } else {
                                    Label(state.label, systemImage: "exclamationmark.triangle")
                                }
                            }
                            .padding(.leading, SuzzmeTheme.Spacing.medium)
                            .accessibilityIdentifier("suzzme-summary-googleCalendar")
                        }
                    }
                    if sources.contains(where: { $0.state != .healthy || $0.limited }) {
                        Text("Review access for the sources marked above, then refresh your summary.")
                            .font(.subheadline).foregroundStyle(SuzzmeTheme.textSecondary)
                        NavigationLink("Review Sources") { SourcesView() }
                            .frame(minHeight: SuzzmeTheme.Layout.touchTarget)
                    }
                }
            }
        }
    }
    #endif

    private var emptyTitle: String {
        if environment.proactiveSnapshot?.dailyContext?.sourceLimitations.isEmpty == false { return "Daily Summary may be incomplete" }
        return environment.proactiveSnapshot?.dailyContext == nil ? "Your Daily Summary is not prepared yet" : "Nothing new needs your attention"
    }

    private var emptyMessage: String {
        if let limitation = environment.proactiveSnapshot?.dailyContext?.sourceLimitations.first { return limitation }
        return environment.proactiveSnapshot?.dailyContext == nil
            ? "Ask Suzzme to check the sources you’ve allowed when you’re ready."
            : "Suzzme checked the information currently available on this device."
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: SuzzmeTheme.Spacing.small) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: SuzzmeTheme.Spacing.large) {
                    heading
                    Spacer(minLength: SuzzmeTheme.Spacing.medium)
                    refreshControl
                }
                VStack(alignment: .leading, spacing: SuzzmeTheme.Spacing.medium) {
                    heading
                    refreshControl
                }
            }
            Text(summaryWindow)
                .font(.subheadline)
                .foregroundStyle(SuzzmeTheme.textSecondary)
        }
    }

    private func editionTime(_ date: Date, _ edition: ScheduledSummaryEdition) -> String {
        var style = Date.FormatStyle(date: .omitted, time: .shortened)
        style.timeZone = TimeZone(identifier: edition.timeZoneIdentifier) ?? .current
        return date.formatted(style)
    }

    private var summaryWindow: String {
        guard let briefing = environment.proactiveSnapshot?.briefing, let edition = briefing.edition,
              let start = briefing.lookbackStart else { return "The important updates from the past 12 hours." }
        return "Scheduled summary · \(editionTime(start, edition)) – \(editionTime(briefing.informationCutoff, edition))"
    }

    private var heading: some View {
        Text("Your Daily Summary")
            .font(SuzzmeTheme.Typography.display)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder private var refreshControl: some View {
        #if os(macOS)
        if environment.proactivePreferences.dailyBriefingEnabled {
            Toggle("Auto Refresh", isOn: $autoRefresh)
                .toggleStyle(.switch)
                .controlSize(.small)
                .font(.subheadline)
                .fixedSize()
                .accessibilityIdentifier("suzzme-daily-summary-auto-refresh")
                .accessibilityHint("Checks allowed sources when you open Daily Summary.")
                .help("Check allowed sources when you open Daily Summary")
        }
        #endif
    }

    #if os(macOS)
    private var deliveryStatus: some View {
        VStack(alignment: .leading, spacing: SuzzmeTheme.Spacing.xxs) {
            Label(environment.companionUploadPending ? "Waiting to sync to iPhone"
                : environment.companionAwaitingIPhone ? "Waiting for iPhone receipt" : "iPhone sharing",
                systemImage: environment.companionUploadPending ? "arrow.triangle.2.circlepath" : "iphone")
                .font(.subheadline.weight(.medium))
            if let received = environment.lastCompanionReceiptAt {
                Text("Last received: " + received.formatted(date: .abbreviated, time: .shortened))
                    .font(.caption).foregroundStyle(SuzzmeTheme.textSecondary)
            }
            if environment.companionUploadPending {
                Text("Saved on this Mac. Upload will retry automatically when connected.")
                    .font(.caption).foregroundStyle(SuzzmeTheme.textSecondary)
            }
        }
        .foregroundStyle(SuzzmeTheme.textSecondary)
        .accessibilityElement(children: .combine)
    }
    #endif

    @ViewBuilder
    private func briefingContent(_ briefing: ProactiveBriefing) -> some View {
        if briefing.deliveryState == .stale {
            SuzzmeCard {
                SuzzmeStateLabel(title: "This Daily Summary needs a refresh", symbol: "arrow.clockwise")
                Text("Some context may have changed since it was prepared.")
                    .foregroundStyle(SuzzmeTheme.textSecondary)
                Button("Refresh Daily Summary") { Task { await environment.prepareProactiveBriefing(showActivity: true) } }
            }
        } else {
            SuzzmeCard {
                SuzzmeSummaryFreshnessLabel(
                    briefing,
                    date: briefing.createdAt,
                    label: briefing.createdAt.formatted(.dateTime.weekday(.wide).month().day().hour().minute()),
                    animation: environment.invocation.presenceAnimation,
                    contentChanged: Self.briefingContentChanged
                )
                .font(.subheadline)
                .foregroundStyle(SuzzmeTheme.textSecondary)
                if briefing.sections.allSatisfy({ $0.items.isEmpty }) {
                    narrationText(briefing.narration)
                }
                SuzzmeActionControls {
                    Button {
                        Task { await environment.speakCurrentBriefing() }
                    } label: {
                        if environment.isRefreshingSummaryForPlayback {
                            Label("Refreshing summary…", systemImage: "arrow.clockwise")
                        } else if environment.voice.isPreparingSpeech {
                            Label("Preparing voice…", systemImage: "waveform")
                        } else if environment.voice.isSpeaking {
                            Label("Stop reading", systemImage: "stop.fill")
                        } else {
                            Label("Listen", systemImage: "speaker.wave.2.fill")
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(environment.voice.isSpeaking ? SuzzmeTheme.warning : SuzzmeTheme.intelligencePrimary)
                    .suzzmeProminentContrast()
                    .accessibilityLabel(environment.voice.isSpeaking ? "Stop reading Daily Summary" : "Listen to Daily Summary")
                    .accessibilityHint("Reads your Daily Summary aloud")
                    .disabled(!environment.voice.speaksResponses || (!environment.voice.canStartSpeech && !environment.voice.isSpeaking && !environment.voice.isPreparingSpeech))
                    Button {
                        Task { _ = await environment.invokeSuzzme() }
                    } label: {
                        Label("Ask about your day", systemImage: "mic")
                    }
                    .buttonStyle(.bordered)

                    NavigationLink {
                        AskSuzzmeView(
                            initialText: "Plan my day and suggest focus time for today",
                            focusInput: false,
                            submitOnAppear: true,
                            showsDismissButton: true
                        )
                    } label: {
                        Label("Plan My Day", systemImage: "calendar.badge.clock")
                    }
                    .buttonStyle(.bordered)
                }
                if !environment.voice.speaksResponses {
                    Text("Spoken responses are off. Turn them on in Voice Settings to listen.")
                        .font(.subheadline).foregroundStyle(SuzzmeTheme.textSecondary)
                    NavigationLink("Open Voice Settings") { VoiceSettingsView() }
                } else if environment.voice.isSpeaking {
                    HStack(spacing: SuzzmeTheme.Spacing.xs) {
                        Image(systemName: "waveform")
                        Text("Reading your Daily Summary aloud.")
                    }
                    .font(.subheadline).foregroundStyle(SuzzmeTheme.intelligencePrimary)
                } else if environment.voice.isPreparingSpeech {
                    HStack(spacing: SuzzmeTheme.Spacing.xs) {
                        ProgressView()
                            .scaleEffect(0.7)
                        Text("Preparing your Daily Summary audio…")
                    }
                    .font(.subheadline).foregroundStyle(SuzzmeTheme.textSecondary)
                } else if !environment.voice.canStartSpeech {
                    Text("Finish the current voice interaction before listening to your summary.")
                        .font(.subheadline).foregroundStyle(SuzzmeTheme.textSecondary)
                }
            }

            PreparedDayOverview(entries: briefing.items.map { item in
                PreparedDayEntry(source: SummaryFeedPresentation.sourceName(item.summarySource),
                                 title: InformationSummaryPresentation.conciseSummary(item.summary),
                                 date: item.effectiveTime, allDay: item.isAllDay == true)
            })
            ForEach(briefing.sections) { section in
                VStack(alignment: .leading, spacing: SuzzmeTheme.Spacing.small) {
                    SuzzmeSectionHeader(title: section.kind.title)
                    ForEach(section.items) { item in
                        BriefingItemView(item: item)
                        if item.id != section.items.last?.id { Divider() }
                    }
                }
            }
            if briefing.sections.contains(where: { !$0.items.isEmpty }) {
                DisclosureGroup("Read the full briefing") {
                    narrationText(briefing.narration)
                }
            }

            if !briefing.sourceEvidence.isEmpty {
                VStack(alignment: .leading, spacing: SuzzmeTheme.Spacing.small) {
                    SuzzmeSectionHeader(title: "Sources in this summary")
                    Text(sourceNames(for: briefing).joined(separator: " · "))
                        .font(.subheadline)
                        .foregroundStyle(SuzzmeTheme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    NavigationLink("Manage Knowledge Sources") { SourcesView() }
                        .buttonStyle(.bordered)
                }
                .accessibilityElement(children: .contain)
            }

            if !briefing.healthLimitations.isEmpty {
                VStack(alignment: .leading, spacing: SuzzmeTheme.Spacing.small) {
                    SuzzmeStateLabel(title: "Daily Summary may be incomplete", symbol: "exclamationmark.triangle")
                    ForEach(Array(Set(briefing.healthLimitations)).sorted(), id: \.self) { limitation in
                        Text(limitation)
                            .font(.subheadline)
                            .foregroundStyle(SuzzmeTheme.textSecondary)
                    }
                }
            }
        }
    }

    private func narrationText(_ narration: String) -> some View {
        Text(narration)
            .font(.body)
            .lineSpacing(SuzzmeTheme.Spacing.xs)
            .fixedSize(horizontal: false, vertical: true)
            .textSelection(.enabled)
    }

    private static func briefingContentChanged(_ previous: ProactiveBriefing, _ current: ProactiveBriefing) -> Bool {
        if previous.narration != current.narration
            || previous.sourceEvidence != current.sourceEvidence
            || previous.healthLimitations != current.healthLimitations
            || previous.sections.map(\.kind) != current.sections.map(\.kind) {
            return true
        }
        return zip(previous.sections, current.sections).contains { oldSection, newSection in
            !oldSection.items.elementsEqual(newSection.items) { oldItem, newItem in
                oldItem.summary == newItem.summary
                    && oldItem.whyRelevant == newItem.whyRelevant
                    && oldItem.effectiveTime == newItem.effectiveTime
                    && oldItem.isAllDay == newItem.isAllDay
                    && oldItem.sourceEvidence == newItem.sourceEvidence
            }
        }
    }

    private func sourceNames(for briefing: ProactiveBriefing) -> [String] {
        var sources = briefing.sourceEvidence
        if briefing.items.contains(where: { $0.summarySource == "googleCalendar" }) {
            if !briefing.items.contains(where: { $0.summarySource == "connectedApps" }) {
                sources.removeAll { $0 == "connectedApps" }
            }
            sources.append("googleCalendar")
        }
        return sources.map(SummaryFeedPresentation.sourceName)
    }
}

private extension ProactiveBriefingItem {
    var summarySource: String {
        if sourceEvidence.first == "connectedApps", relatedEntities.contains("googleCalendar") { return "googleCalendar" }
        return sourceEvidence.first ?? "Update"
    }
}

private struct BriefingItemView: View {
    let item: ProactiveBriefingItem

    var body: some View {
        HStack(alignment: .top, spacing: SuzzmeTheme.Spacing.small) {
            SummaryFeedRow(title: item.summary, source: item.summarySource,
                           symbol: symbol, date: item.effectiveTime, isAllDay: item.isAllDay == true,
                           badge: item.summary.localizedCaseInsensitiveContains("needs review") ? "Needs review" : (item.relatedEntities.contains("email-subject-only") ? "Subject only" : nil),
                           orderDate: item.sourceEvidence.contains(where: ProactiveIntelligenceEngine.isEmailSource)
                               ? MailOrderDate.fromEntities(item.relatedEntities) : nil) {
                expandedDetails
            }
        #if os(macOS)
            if item.relatedEntities.contains("has-attachment"), let reference = item.sourceReference {
                MacWhatsAppAttachmentPreview(reference: reference)
            }
        #endif
        }
    }

    private var expandedDetails: some View {
        VStack(alignment: .leading, spacing: SuzzmeTheme.Spacing.xs) {
            HStack(alignment: .top, spacing: SuzzmeTheme.Spacing.small) {
                Image(systemName: symbol)
                    .foregroundStyle(SuzzmeTheme.textSecondary)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: SuzzmeTheme.Spacing.xxs) {
                    if let time = item.effectiveTime {
                        Text(ProactiveDatePresentation.label(time, isAllDay: item.isAllDay == true))
                            .font(.subheadline.weight(.medium))
                    }
                    Text(ComposioGitHubDailyActivity.displayTitle(item.summary)).font(.headline)
                        .fixedSize(horizontal: false, vertical: true)
                    if let sourceLink = ComposioGitHubDailyActivity.linkURL(in: item.summary) {
                        Link(destination: sourceLink) {
                            Label("Open on GitHub", systemImage: "arrow.up.right.square")
                                .font(.footnote)
                        }
                    }
                    #if os(macOS)
                    if item.relatedEntities.contains("announcement"), item.sourceEvidence.contains("whatsapp"),
                       let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "net.whatsapp.WhatsApp") {
                        Button {
                            NSWorkspace.shared.openApplication(at: app, configuration: .init())
                        } label: {
                            Label("Find in WhatsApp", systemImage: "arrow.up.right.square")
                                .font(.footnote)
                        }
                        .buttonStyle(.link)
                    }
                    #endif
                    if item.relatedEntities.contains("email-subject-only") {
                        Label("Email subject only", systemImage: "envelope")
                            .font(.caption).foregroundStyle(SuzzmeTheme.textSecondary)
                    } else if item.relatedEntities.contains("email-body-summary") {
                        Text("Email content summarized on your Mac")
                            .font(.caption).foregroundStyle(SuzzmeTheme.textSecondary)
                    }
                    if item.summary.localizedCaseInsensitiveContains("needs review") {
                        Label("Check uncertain details in the original source", systemImage: "exclamationmark.triangle")
                            .font(.caption).foregroundStyle(SuzzmeTheme.textSecondary)
                    }
                    if let nextStep = ProactiveIntelligenceEngine.suggestedNextStep(
                        kind: item.kind, summary: item.summary, entities: item.relatedEntities) {
                        Text("Next step: " + nextStep)
                            .font(.subheadline)
                            .fixedSize(horizontal: false, vertical: true)
                        NavigationLink {
                            AskSuzzmeView(initialText: "Help me review this update: \(item.summary). \(nextStep) Do not submit or change anything yet.",
                                showsDismissButton: false, usesParentNavigationStack: true)
                        } label: {
                            Label("Review next step", systemImage: "arrow.right")
                                .frame(minHeight: SuzzmeTheme.Layout.touchTarget)
                        }
                    }
                    if let reason = SummaryFeedPresentation.meaningfulReason(item.whyRelevant) {
                        Text("Why it matters: " + reason)
                            .font(.subheadline)
                            .foregroundStyle(SuzzmeTheme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.vertical, SuzzmeTheme.Spacing.xs)
        .accessibilityElement(children: .contain)
    }

    private var symbol: String {
        switch item.kind {
        case .schedule, .scheduleChange: "calendar"
        case .cancellation: "calendar.badge.minus"
        case .reminder, .deadline, .commitment: "checklist"
        case .information: "info.circle"
        }
    }
}

#Preview("Briefing") {
    NavigationStack { BriefingView() }
        .environment(AppEnvironment.preview)
}


/// Shared compact presentation for local Mac updates and received iPhone summaries.
/// Disclosure preserves full facts and actions without crowding the overview.
/// Keep the refresh transaction local to the timestamp so the feed retains
/// its identity, disclosure state, and scroll position.
struct SuzzmeSummaryFreshnessLabel<Content: Equatable>: View {
    struct Update: Equatable {
        let content: Content
        let date: Date
        let label: String

        func shouldFade(after previous: Self, motionAllowed: Bool, contentChanged: (Content, Content) -> Bool) -> Bool {
            motionAllowed && label != previous.label && date > previous.date && contentChanged(previous.content, content)
        }
    }

    private let update: Update
    private let animation: SuzzmePresenceAnimation
    private let contentChanged: (Content, Content) -> Bool
    @State private var displayedLabel: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    init(_ content: Content, date: Date, label: String, animation: SuzzmePresenceAnimation,
         contentChanged: @escaping (Content, Content) -> Bool) {
        update = Update(content: content, date: date, label: label)
        self.animation = animation
        self.contentChanged = contentChanged
        _displayedLabel = State(initialValue: label)
    }

    var body: some View {
        Text(displayedLabel)
            .contentTransition(.opacity)
            .onChange(of: update) { previous, current in
                guard displayedLabel != current.label else { return }
                let shouldFade = current.shouldFade(after: previous,
                    motionAllowed: !reduceMotion && animation != .minimal && scenePhase == .active,
                    contentChanged: contentChanged)
                withAnimation(shouldFade ? .easeOut(duration: SuzzmeTheme.Motion.quick) : nil) {
                    displayedLabel = current.label
                }
            }
    }
}

struct SummaryFeedRow<Details: View>: View {
    let title: String
    let source: String
    let symbol: String
    let date: Date?
    var isAllDay = false
    var badge: String? = nil
    var orderDate: MailOrderDate? = nil
    @ViewBuilder var details: () -> Details
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        DisclosureGroup {
            details()
                .padding(.top, SuzzmeTheme.Spacing.small)
        } label: {
            HStack(alignment: .top, spacing: SuzzmeTheme.Spacing.small) {
                Image(systemName: symbol)
                    .font(.body.weight(.medium))
                    .foregroundStyle(SuzzmeTheme.textSecondary)
                    .frame(width: SuzzmeTheme.Layout.touchTarget, height: SuzzmeTheme.Layout.touchTarget)
                    .background(SuzzmeTheme.backgroundSecondary, in: Circle())
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: SuzzmeTheme.Spacing.xxs) {
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .firstTextBaseline) {
                            sourceText
                            Spacer(minLength: SuzzmeTheme.Spacing.small)
                            timestamp
                        }
                        VStack(alignment: .leading, spacing: SuzzmeTheme.Spacing.xxs) {
                            sourceText
                            timestamp
                        }
                    }
                    Text(SummaryFeedPresentation.headline(title))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(SuzzmeTheme.textPrimary)
                        .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    if dynamicTypeSize.isAccessibilitySize, let orderDate {
                        orderDateTile(orderDate)
                    }
                    if let badge {
                        Text(badge)
                            .font(.caption2)
                            .foregroundStyle(SuzzmeTheme.textSecondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if !dynamicTypeSize.isAccessibilitySize, let orderDate {
                    orderDateTile(orderDate)
                }
            }
            .padding(.vertical, SuzzmeTheme.Spacing.small)
            .contentShape(Rectangle())
        }
        .tint(SuzzmeTheme.textSecondary)
    }

    private func orderDateTile(_ value: MailOrderDate) -> some View {
        let style = Date.FormatStyle(timeZone: MailOrderDate.timeZone)
            .weekday(.abbreviated).month(.abbreviated).day()
        let label: LocalizedStringKey = switch value.kind {
        case .ships: "Ships"
        case .delivery: "Delivery"
        case .estimate: "Est. delivery"
        }
        return VStack(spacing: SuzzmeTheme.Spacing.xxs) {
            Text(value.day, format: style)
                .font(.subheadline.weight(.semibold))
            Text(label)
                .font(.caption2)
                .foregroundStyle(SuzzmeTheme.textSecondary)
        }
        .padding(SuzzmeTheme.Spacing.xs)
        .background(SuzzmeTheme.backgroundSecondary,
                    in: RoundedRectangle(cornerRadius: SuzzmeTheme.Radius.control))
        .multilineTextAlignment(.center)
        .accessibilityElement(children: .combine)
    }

    private var sourceText: some View {
        Text(SummaryFeedPresentation.sourceName(source))
            .font(.caption.weight(.medium))
            .foregroundStyle(SuzzmeTheme.textSecondary)
    }

    @ViewBuilder private var timestamp: some View {
        if let date {
            Text(ProactiveDatePresentation.label(date, isAllDay: isAllDay))
                .font(.caption)
                .foregroundStyle(SuzzmeTheme.textSecondary)
                .fixedSize(horizontal: true, vertical: false)
        }
    }
}

enum SummaryFeedPresentation {
    static func headline(_ text: String) -> String {
        var result = text.trimmingCharacters(in: .whitespacesAndNewlines)
        for prefix in ["Important unread email · ", "Important email · ", "Unread email · ", "Unread · ", "Email · "] {
            if result.hasPrefix(prefix) {
                result.removeFirst(prefix.count)
                break
            }
        }
        return result
    }

    static func meaningfulReason(_ text: String?) -> String? {
        guard let text else { return nil }
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return nil }
        let generic = ["It comes from a source Suzzme could check.",
                       "You selected this source for Daily Summary.",
                       "You explicitly selected this resource for Daily Summary."]
        var remaining = value
        for sentence in generic { remaining = remaining.replacingOccurrences(of: sentence, with: "") }
        let useful = remaining.trimmingCharacters(in: .whitespacesAndNewlines)
        return useful.isEmpty ? nil : useful
    }

    static func sourceName(_ source: String) -> String {
        switch source.lowercased() {
        case "gmail": "Gmail"
        case "mail": "Apple Mail"
        case "whatsapp": "WhatsApp"
        case "messages": "Messages"
        case "calendar": "Apple Calendar"
        case "googlecalendar": "Google Calendar"
        case "reminders": "Reminders"
        case "notes": "Notes"
        case "connectedapps": "Connected apps"
        case "watchedweb": "Watched pages"
        default: source
        }
    }
}

#if os(macOS)
/// Resolves each preview through current selected-chat authority; no path is
/// embedded in the summary, and original attachment bytes remain on this Mac.
struct MacWhatsAppAttachmentPreview: View {
    let reference: String
    @State private var attachment: WhatsAppLocalAccess.Attachment?
    @State private var thumbnail: NSImage?
    @State private var showingPreview = false
    @State private var isLoading = true
    @State private var revision = UUID()

    var body: some View {
        Group {
            if let thumbnail {
                Button { showingPreview = true } label: {
                    Image(nsImage: thumbnail)
                        .resizable().scaledToFit()
                        .frame(width: 64, height: 64)
                        .clipShape(RoundedRectangle(cornerRadius: SuzzmeTheme.Radius.control))
                        .overlay {
                            RoundedRectangle(cornerRadius: SuzzmeTheme.Radius.control)
                                .strokeBorder(SuzzmeTheme.separator, lineWidth: SuzzmeTheme.hairline)
                        }
                        .overlay(alignment: .bottomTrailing) {
                            if attachment?.isPDF == true {
                                Image(systemName: "doc.richtext")
                                    .padding(4).background(.regularMaterial, in: Circle())
                            }
                        }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(attachment?.isPDF == true ? "Preview WhatsApp PDF" : "Preview WhatsApp image")
                .padding(.vertical, SuzzmeTheme.Spacing.small)
            } else if isLoading {
                ProgressView()
                    .controlSize(.small)
                    .frame(width: 64, height: 64)
                    .accessibilityLabel("Loading attachment preview")
            } else {
                Label("Unavailable", systemImage: "doc")
                    .font(.caption2).foregroundStyle(SuzzmeTheme.textSecondary)
                    .frame(width: 64)
                    .accessibilityLabel("Attachment preview unavailable. Review the original in WhatsApp.")
            }
        }
        .task(id: revision) {
            isLoading = true
            defer { isLoading = false }
            attachment = nil; thumbnail = nil
            guard let value = try? await WhatsAppLocalAccess.shared.attachment(reference: reference),
                  !Task.isCancelled, let image = Self.thumbnail(value) else { return }
            attachment = value; thumbnail = image
        }
        .onReceive(NotificationCenter.default.publisher(for: WhatsAppLocalAccess.selectionChanged)) { _ in
            attachment = nil; thumbnail = nil; showingPreview = false; revision = UUID()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            revision = UUID()
        }
        .sheet(isPresented: $showingPreview) {
            VStack(spacing: SuzzmeTheme.Spacing.small) {
                HStack {
                    Text(attachment?.isPDF == true ? "WhatsApp PDF" : "WhatsApp image").font(.headline)
                    Spacer()
                    Button("Done") { showingPreview = false }.keyboardShortcut(.cancelAction)
                }
                if let attachment, attachment.isPDF {
                    WhatsAppPDFPreview(data: attachment.data)
                } else if let thumbnail {
                    Image(nsImage: thumbnail).resizable().scaledToFit()
                        .accessibilityLabel("Image attached to the selected WhatsApp message")
                } else {
                    ContentUnavailableView("Attachment unavailable", systemImage: "doc", description: Text("Check access to the selected chat in Sources."))
                }
                Text("From a selected WhatsApp chat. Check the original message before acting on unclear details.")
                    .font(.caption).foregroundStyle(SuzzmeTheme.textSecondary)
            }
            .padding(SuzzmeTheme.Spacing.large)
            .frame(minWidth: 480, idealWidth: 680, minHeight: 400, idealHeight: 640)
        }
    }

    static func thumbnail(_ attachment: WhatsAppLocalAccess.Attachment, maxPixels: Int = 1200) -> NSImage? {
        if attachment.isPDF {
            guard let document = PDFDocument(data: attachment.data), !document.isLocked,
                  (1...8).contains(document.pageCount), let page = document.page(at: 0) else { return nil }
            return page.thumbnail(of: NSSize(width: maxPixels, height: maxPixels), for: .cropBox)
        }
        guard let source = CGImageSourceCreateWithData(attachment.data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0, width <= 20_000, height <= 20_000,
              width * height <= 40_000_000,
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixels
              ] as CFDictionary) else { return nil }
        return NSImage(cgImage: image, size: .zero)
    }
}

private struct WhatsAppPDFPreview: NSViewRepresentable {
    let data: Data
    func makeNSView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        view.document = PDFDocument(data: data)
        return view
    }
    func updateNSView(_ view: PDFView, context: Context) {}
}
#endif

/// Only consumes the prepared projection. No additional source reads or persistence.
struct PreparedDayOverview: View {
    let entries: [PreparedDayEntry]

    var body: some View {
        let ordered = entries.sorted { ($0.date ?? .distantFuture) < ($1.date ?? .distantFuture) }
        let timed = ordered.filter { $0.date != nil }
        let groups = PreparedDayEntry.groups(ordered)
        if !groups.isEmpty || timed.count > 1 {
            SuzzmeCard {
                ForEach(groups, id: \.name) { group in
                    DisclosureGroup {
                        rows(group.items)
                    } label: {
                        Label("Possibly related · \(group.name)", systemImage: "link")
                            .font(.headline)
                            .frame(minHeight: SuzzmeTheme.Layout.touchTarget)
                    }
                }
                if timed.count > 1 {
                    DisclosureGroup {
                        rows(timed)
                    } label: {
                        Label("Timeline · \(timed.count) updates", systemImage: "clock")
                            .font(.headline)
                            .frame(minHeight: SuzzmeTheme.Layout.touchTarget)
                    }
                }
            }
        }
    }

    private func rows(_ values: [PreparedDayEntry]) -> some View {
        ForEach(values.indices, id: \.self) { index in
            let entry = values[index]
            VStack(alignment: .leading, spacing: SuzzmeTheme.Spacing.xs) {
                if let date = entry.date {
                    Text("\(entry.source) · \(ProactiveDatePresentation.label(date, isAllDay: entry.allDay))")
                } else {
                    Text(entry.source)
                }
                Text(entry.title).font(.body).foregroundStyle(SuzzmeTheme.textPrimary)
            }
            .font(.subheadline)
            .foregroundStyle(SuzzmeTheme.textSecondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, SuzzmeTheme.Spacing.small)
            .accessibilityElement(children: .combine)
        }
    }
}
