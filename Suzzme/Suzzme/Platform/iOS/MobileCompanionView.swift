#if os(iOS)
import SwiftUI
import UIKit
import ImageIO
import FirebaseAuth

private struct MobileSummaryPlaybackLabel: View {
    let title: LocalizedStringKey
    @Environment(AppEnvironment.self) private var environment

    var body: some View {
        Group {
            if environment.isRefreshingSummaryForPlayback {
                Label("Refreshing summary…", systemImage: "arrow.clockwise")
            } else if environment.voice.isSpeaking {
                Label("Stop reading", systemImage: "stop.fill")
            } else if environment.voice.hasPendingOrPlayingSpeech {
                Label("Preparing voice…", systemImage: "waveform")
                    .accessibilityLabel("Cancel voice preparation")
            } else {
                Label(title, systemImage: "speaker.wave.2.fill")
            }
        }
        .frame(minHeight: SuzzmeTheme.Layout.touchTarget)
    }
}

/// The summary adapts to the available width and the user's text size.
struct MobileCompanionTodayView: View {
    let onOpenSummary: () -> Void
    let preparedReviewRevision: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(AppEnvironment.self) private var environment
    @State private var selectedDate = Date.now
    @State private var showsCalendar = false

    private var dayLabel: String {
        if Calendar.current.isDateInToday(selectedDate) { return "Today" }
        if Calendar.current.isDateInYesterday(selectedDate) { return "Yesterday" }
        return selectedDate.formatted(.dateTime.month(.abbreviated).day().year())
    }

    private var selectedSummary: CompanionSummary? {
        guard let uid = CompanionSummaryStore.currentUser?.uid else { return nil }
        let values = [environment.companionSummary].compactMap { $0 } + CompanionSummaryStore.cachedDays(for: uid)
        return values.first { summary in
            var calendar = Calendar.current
            calendar.timeZone = TimeZone(identifier: summary.timeZoneIdentifier) ?? .current
            return calendar.isDate(summary.localDay, inSameDayAs: selectedDate)
        }
    }

    var body: some View {
        Group {
            if CompanionSummaryStore.currentUser == nil {
                ContentUnavailableView {
                    Label("Your day comes from your Mac", systemImage: "desktopcomputer")
                } description: {
                    Text("Sign in with the same account to receive and listen to your prepared Daily Summary.")
                } actions: {
                    NavigationLink {
                        ProfileSettingsView()
                    } label: {
                        Text("Sign in")
                            .frame(minHeight: SuzzmeTheme.Layout.touchTarget)
                    }
                    .buttonStyle(.borderedProminent)
                    .suzzmeProminentContrast()
                    .accessibilityIdentifier("suzzme-companion-sign-in")
                }
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: SuzzmeTheme.Spacing.extraLarge) {
                        SuzzmeMascot(state: environment.presenceState, size: SuzzmeTheme.Layout.companionFace,
                            animation: environment.invocation.presenceAnimation)
                            .accessibilityHidden(true)
                            .frame(maxWidth: .infinity)
                        Group {
                            if let summary = selectedSummary, Calendar.current.isDateInToday(selectedDate) {
                                MobileCompanionDayContent(summary: summary, onOpenSummary: onOpenSummary)
                            } else if let summary = selectedSummary {
                                MobileSavedSummaryContent(summary: summary, accountUID: CompanionSummaryStore.currentUser?.uid ?? "")
                            } else {
                                waitingContent
                            }
                        }
                        .id(dayLabel)
                        .transition(SuzzmeTheme.Motion.reveal(reduceMotion: reduceMotion))
                    }
                    .padding(.horizontal, SuzzmeTheme.Layout.compactInset)
                    .padding(.vertical, SuzzmeTheme.Spacing.large)
                    .frame(maxWidth: SuzzmeTheme.Layout.readingWidth)
                    .frame(maxWidth: .infinity)
                }
                .scrollBounceBehavior(.basedOnSize)
                .refreshable { await environment.loadCompanionSummary() }
                .animation(SuzzmeTheme.Motion.transition(reduceMotion: reduceMotion), value: dayLabel)
                .simultaneousGesture(DragGesture(minimumDistance: 60).onEnded { value in
                    guard value.startLocation.x > SuzzmeTheme.Layout.compactInset,
                          abs(value.translation.width) > abs(value.translation.height),
                          let next = Calendar.current.date(byAdding: .day, value: value.translation.width < 0 ? -1 : 1, to: selectedDate),
                          Calendar.current.startOfDay(for: next) <= Calendar.current.startOfDay(for: .now) else { return }
                    selectedDate = next
                })
            }
        }
        .background {
            SuzzmePresenceBackdrop(active: environment.presenceState != .idle,
                                     animation: environment.invocation.presenceAnimation)
        }
        .navigationTitle(dayLabel)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.automatic, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                if CompanionSummaryStore.currentUser != nil {
                    Button { showsCalendar = true } label: {
                        Label("Choose a summary date", systemImage: "calendar")
                            .labelStyle(.iconOnly)
                            .frame(minWidth: SuzzmeTheme.Layout.touchTarget, minHeight: SuzzmeTheme.Layout.touchTarget)
                    }
                    .accessibilityValue(dayLabel)
                }
            }
        }
        .sheet(isPresented: $showsCalendar) {
            NavigationStack {
                DatePicker("Summary date", selection: $selectedDate, in: ...Date.now, displayedComponents: .date)
                    .datePickerStyle(.graphical).padding()
                    .navigationTitle("Choose a day")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("Today") { selectedDate = .now; showsCalendar = false } }
                        ToolbarItem(placement: .confirmationAction) { Button("Done") { showsCalendar = false } }
                    }
            }.presentationDetents([.medium, .large])
        }
        .task { await environment.loadCompanionSummary() }
        .onChange(of: preparedReviewRevision) { _, _ in
            selectedDate = .now
            showsCalendar = false
        }
    }

    private var waitingContent: some View {
        VStack(spacing: SuzzmeTheme.Spacing.medium) {
            Text("Your Daily Summary")
                .font(SuzzmeTheme.Typography.display)
                .multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader)
            Text(environment.isLoadingCompanionSummary ? "Checking for your Mac summary…" :
                    environment.companionError != nil ? "Your summary couldn’t be checked right now." :
                    Calendar.current.isDateInToday(selectedDate) ? "Your Mac has not shared a Daily Summary yet." :
                    "No summary for this day was saved on this iPhone.")
                .foregroundStyle(SuzzmeTheme.textSecondary)
                .multilineTextAlignment(.center)
            if environment.isLoadingCompanionSummary { ProgressView() }
            if let error = environment.companionError {
                Label(error, systemImage: "exclamationmark.circle")
                    .font(.subheadline).foregroundStyle(SuzzmeTheme.textSecondary)
                    .multilineTextAlignment(.center)
            }
            NavigationLink {
                MobileMacSetupView()
            } label: {
                Text("Set up your Mac").frame(minHeight: SuzzmeTheme.Layout.touchTarget)
            }
            .buttonStyle(.borderedProminent)
            .tint(SuzzmeTheme.intelligencePrimary)
            Text("Signed in as \(environment.companionAccountEmail ?? "your Suzzme account")")
                .font(.caption).foregroundStyle(SuzzmeTheme.textSecondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: 460)
        .frame(maxWidth: .infinity)
        .padding(.top, SuzzmeTheme.Spacing.large)
    }
}

private struct MobileSavedSummaryContent: View {
    let summary: CompanionSummary
    let accountUID: String
    @Environment(AppEnvironment.self) private var environment
    var body: some View {
        VStack(alignment: .leading, spacing: SuzzmeTheme.Spacing.large) {
            Text("Your day, from your Mac").font(.largeTitle.weight(.semibold))
                .multilineTextAlignment(.center).frame(maxWidth: .infinity).accessibilityAddTraits(.isHeader)
            Text(summary.localDay, format: .dateTime.weekday(.wide).month().day())
                .foregroundStyle(SuzzmeTheme.textSecondary).frame(maxWidth: .infinity)
            Text(ProactiveIntelligenceEngine.cleanNarrationForDisplay(summary.narration, limitations: summary.limitations))
                .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            Button {
                if environment.voice.hasPendingOrPlayingSpeech {
                    environment.voice.stopSpeech()
                    return
                }
                guard CompanionSummaryStore.currentUser?.uid == accountUID,
                      CompanionSummaryStore.cachedDays(for: accountUID).contains(summary) else { return }
                let spoken = ProactiveIntelligenceEngine.cleanNarrationForDisplay(summary.narration, limitations: summary.limitations)
                environment.voice.speakBriefing(spoken)
            } label: {
                MobileSummaryPlaybackLabel(title: "Listen to summary")
            }
            .disabled(!environment.voice.speaksResponses || !environment.voice.canStartSpeech)
            ForEach(summary.items) { item in
                MobileCompanionItemCard(item: item, summaryDay: summary.localDay)
            }
            if summary.isPartial {
                SuzzmeCard {
                    VStack(alignment: .leading, spacing: SuzzmeTheme.Spacing.xs) {
                        Label("Some sources could not be checked", systemImage: "exclamationmark.triangle.fill")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(SuzzmeTheme.warning)
                        ForEach(summary.limitations, id: \.self) { limitation in
                            Text(limitation)
                                .font(.caption)
                                .foregroundStyle(SuzzmeTheme.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct MobileCompanionDayContent: View {
    let summary: CompanionSummary
    let onOpenSummary: () -> Void
    @Environment(AppEnvironment.self) private var environment

    private var isToday: Bool {
        var calendar = Calendar.current
        calendar.timeZone = TimeZone(identifier: summary.timeZoneIdentifier) ?? .current
        return calendar.isDateInToday(summary.localDay)
    }
    private var isFresh: Bool {
        isToday && Date.now.timeIntervalSince(summary.generatedAt) < ProactiveLimits.briefingFreshness
    }

    var body: some View {
        VStack(alignment: .leading, spacing: SuzzmeTheme.Spacing.extraLarge) {
            CompanionPreparedReviewsView(summary: summary, showsCachedNotice: environment.companionError != nil || !environment.hasCheckedCompanionSummary)
            introduction
            summaryColumn
        }
    }

    private var introduction: some View {
        VStack(alignment: .center, spacing: SuzzmeTheme.Spacing.medium) {
            Text(summary.isCloudAgenda ? "Your cloud agenda" : "Your Daily Summary")
                .font(.title2.weight(.semibold))
                .multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader)
            Text(summary.localDay, format: .dateTime.weekday(.wide).month().day())
                .font(.subheadline).foregroundStyle(SuzzmeTheme.textSecondary)
                .multilineTextAlignment(.center)
            Button { Task { await environment.speakCurrentBriefing() } } label: {
                MobileSummaryPlaybackLabel(title: "Read my day")
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)
            .tint(SuzzmeTheme.intelligencePrimary)
            .suzzmeProminentContrast()
            .accessibilityIdentifier("suzzme-mobile-ask-day")
            .disabled(!environment.voice.speaksResponses || !environment.voice.canStartSpeech)
        }
        .frame(maxWidth: .infinity, alignment: .center)
    }

    private var briefingText: some View {
        let paragraphs = ProactiveIntelligenceEngine.cleanNarrationForDisplay(
            summary.narration, limitations: summary.limitations
        ).components(separatedBy: "\n\n").filter { !$0.isEmpty }
        return VStack(alignment: .leading, spacing: SuzzmeTheme.Spacing.medium) {
            ForEach(Array(paragraphs.enumerated()), id: \.offset) { _, paragraph in
                Text(paragraph)
                    .font(.body)
                    .foregroundStyle(SuzzmeTheme.textPrimary)
                    .lineSpacing(SuzzmeTheme.Spacing.xxs)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
        }
    }

    private var summaryOrigin: some View {
        Label(summary.isCloudAgenda ? "Cloud agenda" : "From your Mac", systemImage: summary.isCloudAgenda ? "cloud" : "desktopcomputer")
            .font(.caption.weight(.semibold))
            .foregroundStyle(SuzzmeTheme.textSecondary)
    }

    private var summaryUpdateTime: some View {
        MobileSummaryFreshnessLabel(summary: summary, label: isFresh ? "Updated \(summary.generatedAt.formatted(date: .omitted, time: .shortened))" :
                "Last shared \(summary.generatedAt.formatted(date: .abbreviated, time: .shortened)) · May be out of date")
            .font(.caption).foregroundStyle(SuzzmeTheme.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var summaryColumn: some View {
        VStack(alignment: .leading, spacing: SuzzmeTheme.Spacing.medium) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: SuzzmeTheme.Spacing.small) {
                    summaryOrigin
                    Spacer(minLength: SuzzmeTheme.Spacing.xs)
                    summaryUpdateTime
                }
                VStack(alignment: .leading, spacing: SuzzmeTheme.Spacing.xxs) {
                    summaryOrigin
                    summaryUpdateTime
                }
            }
            if let start = summary.coverageStart, let end = summary.coverageEnd {
                Text("Updates from \(start.formatted(date: .abbreviated, time: .shortened)) to \(end.formatted(date: .omitted, time: .shortened))")
                    .font(.caption).foregroundStyle(SuzzmeTheme.textSecondary)
            }
            MobileSummarySourcesLink(summary: summary)
            if let error = environment.companionError {
                Label("Could not check for a newer summary. Showing the last one saved on this device.",
                      systemImage: "wifi.exclamationmark")
                    .font(.caption).foregroundStyle(SuzzmeTheme.textSecondary)
                    .accessibilityHint(error)
            }
            if summary.items.isEmpty {
                briefingText
            } else {
                ForEach(ProactiveBriefingSectionKind.summaryOrder, id: \.self) { section in
                    let items = summary.items.filter { $0.section(at: .now) == section }
                    if !items.isEmpty {
                        VStack(alignment: .leading, spacing: SuzzmeTheme.Spacing.small) {
                            SuzzmeSectionHeader(title: section.title)
                            ForEach(items) { item in
                                MobileCompanionItemCard(item: item, summaryDay: summary.localDay)
                            }
                        }
                    }
                }
                DisclosureGroup("Full spoken briefing") {
                    briefingText.padding(.top, SuzzmeTheme.Spacing.small)
                }
                .font(.subheadline.weight(.medium))
            }
            if summary.isPartial {
                DisclosureGroup("Source notes") {
                    ForEach(summary.limitations, id: \.self) { limitation in
                        Text(limitation)
                            .font(.caption)
                            .foregroundStyle(SuzzmeTheme.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .font(.subheadline)
            }
            Button(action: onOpenSummary) {
                Label("Read Daily Summary", systemImage: "arrow.right")
                    .frame(minHeight: SuzzmeTheme.Layout.touchTarget)
            }
            .font(.subheadline.weight(.semibold))
            if let first = summary.items.filter({
                [.schedule, .deadline, .reminder, .commitment].contains($0.kind)
                    && ($0.effectiveAt.map { $0 >= Date.now } ?? false)
            }).min(by: { ($0.effectiveAt ?? .distantFuture) < ($1.effectiveAt ?? .distantFuture) }) {
                Divider()
                Text("Up next").font(.headline).accessibilityAddTraits(.isHeader)
                Text(first.title).font(.body.weight(.medium))
                if let date = first.effectiveAt {
                    Text(date, format: .dateTime.hour().minute())
                        .font(.caption).foregroundStyle(SuzzmeTheme.textSecondary)
                }
            }
            if !summary.sources.isEmpty {
                Text("From \(summary.sources.joined(separator: ", "))")
                    .font(.caption).foregroundStyle(SuzzmeTheme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let zoomBrief = environment.activeZoomBrief {
                Divider()
                ZoomMeetingCard(brief: zoomBrief)
            }
            if !environment.plannedNextSteps.isEmpty || !environment.learnedInsights.isEmpty {
                Divider()
                LearningBuddyCard(
                    insights: environment.learnedInsights,
                    plans: environment.plannedNextSteps
                )
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct MobileSummaryFreshnessLabel: View {
    let summary: CompanionSummary
    let label: String
    @Environment(AppEnvironment.self) private var environment

    var body: some View {
        SuzzmeSummaryFreshnessLabel(summary, date: summary.generatedAt, label: label,
                                    animation: environment.invocation.presenceAnimation) { previous, current in
            previous.localDay == current.localDay
                && !previous.hasSameVisibleContent(as: current, includePreviews: true)
        }
    }
}

private struct MobileSummarySourcesLink: View {
    let summary: CompanionSummary

    var body: some View {
        let needsAttention = summary.isPartial || summary.sourceChecks?.contains(where: \.needsAttention) == true
        let checkedCount = summary.checkedSources?.count ?? 0
        NavigationLink { MobileMacSourcesView() } label: {
            Label {
                if needsAttention {
                    Text("Sources need attention")
                } else if checkedCount > 0 {
                    Text("\(checkedCount) sources checked")
                } else {
                    Text("Sources in this summary")
                }
            } icon: {
                Image(systemName: needsAttention ? "exclamationmark.triangle" : "checkmark.shield")
            }
            .font(.subheadline.weight(.medium))
            .frame(minHeight: SuzzmeTheme.Layout.touchTarget, alignment: .leading)
        }
    }
}

struct MobileCompanionItemCard: View {
    @State private var showingAttachment = false
    let item: CompanionSummaryItem
    var summaryDay: Date? = nil

    private var isImportant: Bool {
        item.title.hasPrefix("Important email · ") || item.title.hasPrefix("Important unread email · ")
    }

    private var displayTitle: String {
        var t = item.title
        for prefix in ["Important unread email · ", "Important email · ", "Unread email · ", "Email · ", "Schedule updated: ", "Reminder updated: "] {
            if t.hasPrefix(prefix) {
                t = String(t.dropFirst(prefix.count))
                break
            }
        }
        return t.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var displayDetail: String? {
        var trimmed = item.detail.trimmingCharacters(in: .whitespacesAndNewlines)
        for prefix in ["Important unread email · ", "Important email · ", "Unread email · ", "Email · ", "Schedule updated: ", "Reminder updated: "] {
            if trimmed.hasPrefix(prefix) {
                trimmed = String(trimmed.dropFirst(prefix.count))
                break
            }
        }
        trimmed = trimmed.trimmingCharacters(in: .whitespacesAndNewlines)
        let titleLower = displayTitle.lowercased()
        let detailLower = trimmed.lowercased()
        if trimmed.isEmpty
            || trimmed == item.title
            || trimmed == displayTitle
            || detailLower == titleLower
            || titleLower.hasPrefix(detailLower) {
            return nil
        }
        return trimmed
    }

    private var sourceIcon: String {
        switch item.source.lowercased() {
        case "gmail", "mail": "envelope.fill"
        case "calendar": "calendar"
        case "reminders": "checklist"
        case "shared messages", "messages", "whatsapp": "bubble.left.and.bubble.right.fill"
        case "notes": "note.text"
        case "watched pages", "watchedweb": "globe"
        case "connected apps", "connectedapps": "app.badge.fill"
        default: "sparkle"
        }
    }

    private var sourceLabel: some View {
        HStack(spacing: SuzzmeTheme.Spacing.xs) {
            Label(item.source, systemImage: sourceIcon)
                .font(.caption.weight(.medium))
                .foregroundStyle(SuzzmeTheme.intelligencePrimary)
            if isImportant {
                Text("Important")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(SuzzmeTheme.warning)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var timestamp: some View {
        if let date = item.effectiveAt {
            Text(date.formatted(date: .abbreviated, time: .shortened))
                .font(.caption)
                .foregroundStyle(SuzzmeTheme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: SuzzmeTheme.Spacing.small) {
            SummaryFeedRow(title: displayTitle, source: item.source, symbol: sourceIcon,
                           date: item.effectiveAt, badge: item.reviewNote?.isEmpty == false ? "Needs review" : (item.readingScope == "Email subject only" ? "Subject only" : nil),
                           orderDate: item.orderDate) {
                expandedDetails
            }
            if let image = attachmentImage {
                Button { showingAttachment = true } label: {
                    Image(uiImage: image).resizable().scaledToFit()
                        .frame(width: 64, height: 64)
                        .clipShape(RoundedRectangle(cornerRadius: SuzzmeTheme.Radius.control))
                        .overlay {
                            RoundedRectangle(cornerRadius: SuzzmeTheme.Radius.control)
                                .strokeBorder(SuzzmeTheme.separator, lineWidth: SuzzmeTheme.hairline)
                        }
                }
                .buttonStyle(.plain)
                .padding(.vertical, SuzzmeTheme.Spacing.small)
                .accessibilityLabel(item.attachmentPreview?.isPDF == true ? "Preview PDF first page" : "Preview WhatsApp image")
            }
        }
        .sheet(isPresented: $showingAttachment) {
            NavigationStack {
                ScrollView {
                    if let image = attachmentImage {
                        Image(uiImage: image).resizable().scaledToFit()
                            .accessibilityLabel("Shared WhatsApp attachment preview")
                    }
                    Text(item.attachmentPreview?.isPDF == true
                         ? "First-page preview. Open the original PDF on your Mac for the complete document."
                         : "Small shared preview. The original image remains on your Mac.")
                        .font(.caption).foregroundStyle(SuzzmeTheme.textSecondary)
                        .padding()
                }
                .navigationTitle("Attachment preview")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { showingAttachment = false }
                } }
            }
        }
    }

    private var attachmentImage: UIImage? {
        guard item.source == "WhatsApp", let preview = item.attachmentPreview, preview.isValid,
              let data = Data(base64Encoded: preview.jpegBase64),
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0, width <= 256, height <= 256 else { return nil }
        return UIImage(data: data)
    }

    private var expandedDetails: some View {
        Group {
            VStack(alignment: .leading, spacing: SuzzmeTheme.Spacing.small) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: SuzzmeTheme.Spacing.xs) {
                        sourceLabel
                        Spacer(minLength: SuzzmeTheme.Spacing.xs)
                        timestamp
                    }
                    VStack(alignment: .leading, spacing: SuzzmeTheme.Spacing.xxs) {
                        sourceLabel
                        timestamp
                    }
                }

                Text(displayTitle)
                    .font(.headline)
                    .foregroundStyle(SuzzmeTheme.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)

                if let displayDetail {
                    Text(displayDetail)
                        .font(.subheadline)
                        .foregroundStyle(SuzzmeTheme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let reason = SummaryFeedPresentation.meaningfulReason(item.whyItMatters) {
                    Text("Why it matters: " + reason)
                        .font(.subheadline).foregroundStyle(SuzzmeTheme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let nextStep = item.suggestedNextStep {
                    Label(nextStep, systemImage: "checklist")
                        .font(.subheadline).foregroundStyle(SuzzmeTheme.textPrimary)
                        .fixedSize(horizontal: false, vertical: true)
                    NavigationLink {
                        AskSuzzmeView(initialText: "Help me review this saved update: \(item.title). \(item.detail) \(summaryDay.map { "Saved summary date: " + $0.formatted(date: .abbreviated, time: .omitted) + "." } ?? "") \(nextStep) Do not submit or change anything yet.",
                            showsDismissButton: false, usesParentNavigationStack: true)
                    } label: {
                        Label("Review next step", systemImage: "arrow.right")
                            .font(.subheadline.weight(.medium))
                            .frame(minHeight: SuzzmeTheme.Layout.touchTarget)
                    }
                }
                Text(item.readingScope ?? "Reading details unavailable for this saved summary")
                    .font(.caption)
                    .foregroundStyle(SuzzmeTheme.textSecondary)
                if let note = item.reviewNote {
                    Label(note, systemImage: "exclamationmark.triangle")
                        .font(.caption)
                        .foregroundStyle(SuzzmeTheme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

struct MobileCompanionSummaryView: View {
    @Environment(AppEnvironment.self) private var environment

    var body: some View {
        Group {
            if CompanionSummaryStore.currentUser == nil {
                ContentUnavailableView("Sign in to receive your summary", systemImage: "person.crop.circle",
                    description: Text("Your Mac prepares it and shares it with the same account on this iPhone."))
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: SuzzmeTheme.Spacing.large) {
                        if let summary = environment.companionSummary {
                            Label(summary.isCloudAgenda ? "Cloud agenda" : "From your Mac",
                                  systemImage: summary.isCloudAgenda ? "cloud" : "desktopcomputer")
                                .font(SuzzmeTheme.Typography.metadata)
                                .foregroundStyle(SuzzmeTheme.textSecondary)
                            MobileSummaryFreshnessLabel(summary: summary,
                                label: "Updated \(summary.generatedAt.formatted(date: .abbreviated, time: .shortened))")
                                .font(.caption).foregroundStyle(SuzzmeTheme.textSecondary)
                            if environment.companionError != nil {
                                Label("Showing your last saved summary", systemImage: "wifi.exclamationmark")
                                    .font(.caption).foregroundStyle(SuzzmeTheme.textSecondary)
                            }
                            if let start = summary.coverageStart, let end = summary.coverageEnd {
                                Text("Updates from \(start.formatted(date: .abbreviated, time: .shortened)) to \(end.formatted(date: .abbreviated, time: .shortened))")
                                    .font(.caption).foregroundStyle(SuzzmeTheme.textSecondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            MobileSummarySourcesLink(summary: summary)
                            if summary.items.isEmpty {
                                SuzzmeCard {
                                    Text(ProactiveIntelligenceEngine.cleanNarrationForDisplay(summary.narration, limitations: summary.limitations))
                                        .font(.body)
                                        .foregroundStyle(SuzzmeTheme.textPrimary)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                            Button { Task { await environment.speakCurrentBriefing() } } label: {
                                MobileSummaryPlaybackLabel(title: "Read Daily Summary")
                            }
                            .buttonStyle(.borderedProminent)
                            .buttonBorderShape(.capsule)
                            .tint(SuzzmeTheme.intelligencePrimary)
                            .suzzmeProminentContrast()
                            .frame(maxWidth: .infinity, alignment: .center)
                            .disabled(!environment.voice.speaksResponses || !environment.voice.canStartSpeech)

                            if !summary.items.isEmpty {
                                PreparedDayOverview(entries: summary.items.map {
                                    PreparedDayEntry(source: $0.source, title: $0.title, date: $0.effectiveAt, allDay: $0.allDay == true)
                                })
                                ForEach(ProactiveBriefingSectionKind.summaryOrder, id: \.self) { section in
                                    let items = summary.items.filter { $0.section(at: .now) == section }
                                    if !items.isEmpty {
                                        SuzzmeSectionHeader(title: section.title)
                                        VStack(spacing: SuzzmeTheme.Spacing.small) {
                                            ForEach(items) { item in
                                                MobileCompanionItemCard(item: item, summaryDay: summary.localDay)
                                            }
                                        }
                                    }
                                }
                            }

                            if !environment.plannedNextSteps.isEmpty || !environment.learnedInsights.isEmpty {
                                LearningBuddyCard(
                                    insights: environment.learnedInsights,
                                    plans: environment.plannedNextSteps
                                )
                            }

                            if !summary.items.isEmpty {
                                SuzzmeCard {
                                    DisclosureGroup {
                                        Text(ProactiveIntelligenceEngine.cleanNarrationForDisplay(summary.narration, limitations: summary.limitations))
                                            .font(.body)
                                            .foregroundStyle(SuzzmeTheme.textPrimary)
                                            .fixedSize(horizontal: false, vertical: true)
                                            .textSelection(.enabled)
                                            .padding(.top, SuzzmeTheme.Spacing.xs)
                                    } label: {
                                        Label("Read the full briefing", systemImage: "text.quote")
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(SuzzmeTheme.textPrimary)
                                    }
                                }
                            }

                            if summary.isPartial {
                                SuzzmeCard {
                                    VStack(alignment: .leading, spacing: SuzzmeTheme.Spacing.xs) {
                                        Label("Some sources could not be checked", systemImage: "exclamationmark.triangle.fill")
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(SuzzmeTheme.warning)
                                        ForEach(summary.limitations, id: \.self) { limitation in
                                            Text(limitation)
                                                .font(.caption)
                                                .foregroundStyle(SuzzmeTheme.textSecondary)
                                                .fixedSize(horizontal: false, vertical: true)
                                        }
                                    }
                                }
                            }

                        } else {
                            ContentUnavailableView("No Mac summary yet", systemImage: "desktopcomputer",
                                description: Text("Set up sharing in Suzzme on your Mac, then check again."))
                            if let error = environment.companionError {
                                Label(error, systemImage: "wifi.exclamationmark")
                                    .font(.subheadline).foregroundStyle(SuzzmeTheme.textSecondary)
                            }
                            NavigationLink("Set up your Mac") { MobileMacSetupView() }
                        }
                    }
                    .padding(SuzzmeTheme.Layout.compactInset)
                    .padding(.bottom, SuzzmeTheme.Spacing.hero)
                    .frame(maxWidth: SuzzmeTheme.Layout.readingWidth)
                    .frame(maxWidth: .infinity)
                }
                .scrollBounceBehavior(.basedOnSize)
                .refreshable { await environment.loadCompanionSummary() }
            }
        }
        .background(SuzzmeTheme.pageBackground)
        .navigationTitle("Daily Summary")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            if !environment.hasCheckedCompanionSummary { await environment.loadCompanionSummary() }
        }
    }
}

struct MobileMacSourcesView: View {
    @Environment(AppEnvironment.self) private var environment

    var body: some View {
        List {
            if let summary = environment.companionSummary {
                if let checks = summary.sourceChecks, !checks.isEmpty {
                    Section("Source checks") {
                        ForEach(checks, id: \.source) { check in
                            VStack(alignment: .leading, spacing: SuzzmeTheme.Spacing.xxs) {
                                Label(check.source, systemImage: check.needsAttention ? "exclamationmark.triangle" : "checkmark.circle")
                                Text(check.status).font(.subheadline).foregroundStyle(SuzzmeTheme.textSecondary)
                                if let date = check.checkedAt {
                                    Text("Last checked: " + date.formatted(date: .abbreviated, time: .shortened))
                                        .font(.caption).foregroundStyle(SuzzmeTheme.textSecondary)
                                }
                                if check.needsAttention {
                                    Text("Review this source’s access and refresh it in Sources on your Mac.")
                                        .font(.caption).foregroundStyle(SuzzmeTheme.textSecondary)
                                }
                            }
                        }
                        if checks.contains(where: \.needsAttention), !summary.isCloudAgenda {
                            NavigationLink("How to review access on your Mac") { MobileMacSetupView() }
                        }
                    }
                } else if let checked = summary.checkedSources, !checked.isEmpty {
                    Section(summary.isCloudAgenda ? "Checked in the cloud" : "Checked by Mac") {
                        ForEach(checked, id: \.self) { source in
                            Label(source, systemImage: "checkmark.circle")
                        }
                    }
                }
                Section("Included in latest summary") {
                    ForEach(summary.sources, id: \.self) { source in
                        Label(source, systemImage: "checkmark.circle")
                    }
                    if summary.sources.isEmpty { Text("No source contributed to the latest summary.") }
                }
                if summary.isPartial {
                    Section("Source notes") {
                        ForEach(summary.limitations, id: \.self) { limitation in Text(limitation) }
                    }
                }
                Section {
                    if summary.isCloudAgenda {
                        Text("Cloud Agenda was prepared at \(summary.generatedAt.formatted(date: .abbreviated, time: .shortened)).")
                    } else {
                        Text("Your Mac prepared this summary at \(summary.generatedAt.formatted(date: .abbreviated, time: .shortened)). Change source access and iPhone sharing in Suzzme on your Mac.")
                    }
                }
            } else {
                Section {
                    Text("Your Mac has not shared a summary yet.")
                    NavigationLink("Set up Mac sources") { MobileMacSetupView() }
                }
            }
        }
        .suzzmeReadableList()
        .navigationTitle("Mac Sources")
        .refreshable { await environment.loadCompanionSummary() }
        .task {
            if !environment.hasCheckedCompanionSummary { await environment.loadCompanionSummary() }
        }
    }
}

struct MobileMacSetupView: View {
    @Environment(AppEnvironment.self) private var environment

    var body: some View {
        List {
            Section {
                Text("Use the same Suzzme account on your Mac and this iPhone.")
                    .font(.headline)
                if let email = environment.companionAccountEmail {
                    LabeledContent("This iPhone", value: email)
                } else {
                    NavigationLink("Sign in to your Suzzme account") { ProfileSettingsView() }
                }
            }
            Section("On your Mac") {
                Label("Open Suzzme and sign in with this account", systemImage: "1.circle")
                Label("Open Sources and choose what Daily Summary can read", systemImage: "2.circle")
                Label("In Daily Summary settings, turn on Share with iPhone", systemImage: "3.circle")
                Label("Prepare a Daily Summary", systemImage: "4.circle")
            }
            Section {
                Text("Connect Gmail in Sources. Manage Google Calendar and other connected apps in Settings → Advanced Integrations.")
            }
            Section {
                Button("Check for summary") { Task { await environment.loadCompanionSummary() } }
                    .disabled(environment.isLoadingCompanionSummary)
                if let error = environment.companionError {
                    Text(error).foregroundStyle(SuzzmeTheme.textSecondary)
                }
            }
        }
        .suzzmeReadableList()
        .navigationTitle("Connect your Mac")
    }
}

struct MobileCompanionDeliverySettingsView: View {
    @Environment(AppEnvironment.self) private var environment
    @State private var routine = true
    @State private var urgent = true
    @State private var dailyEnabled = true
    @State private var urgentEnabled = false
    @State private var time = Date.now
    @State private var timeZoneIdentifier = TimeZone.current.identifier
    @State private var saved = false

    private var uid: String? { CompanionSummaryStore.currentUser?.uid }
    private var zone: TimeZone { TimeZone(identifier: timeZoneIdentifier) ?? .current }

    var body: some View {
        Form {
            Section("Shared summary schedule") {
                Toggle("Daily summary", isOn: $dailyEnabled)
                DatePicker("Summary time", selection: $time, displayedComponents: .hourAndMinute)
                    .environment(\.timeZone, zone)
                    .disabled(!dailyEnabled)
                LabeledContent("Time zone", value: timeZoneIdentifier)
                Toggle("Important updates at any time", isOn: $urgentEnabled)
                Button("Save schedule for both devices") {
                    Task {
                        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = zone
                        var value = ProactivePreferences()
                        value.dailyBriefingEnabled = dailyEnabled; value.timeCriticalEnabled = urgentEnabled
                        value.briefingHour = calendar.component(.hour, from: time)
                        value.briefingMinute = calendar.component(.minute, from: time)
                        value.timeZoneIdentifier = timeZoneIdentifier
                        await environment.saveCompanionSchedule(from: value)
                        saved = environment.companionDeliveryError == nil
                        if saved { await CompanionPushRegistration.shared.enable() }
                    }
                }
                .disabled(environment.isSavingCompanionSchedule || uid == nil)
                if environment.isSavingCompanionSchedule { ProgressView("Saving schedule…") }
                if saved { Label("Schedule shared with your Mac", systemImage: "checkmark.circle") }
                if let error = environment.companionDeliveryError { Text(error).foregroundStyle(SuzzmeTheme.destructive) }
                Text("Your Mac picks up this schedule while Suzzme is running. It prepares the summary using your allowed sources and shares it with this account. Your Mac must be awake; missed summaries catch up when it returns.")
                    .foregroundStyle(SuzzmeTheme.textSecondary)
            }
            .disabled(uid == nil)
            Section("Notifications & Dynamic Island") {
                Button("Enable notifications") { Task { await CompanionPushRegistration.shared.enable() } }
                    .disabled(uid == nil)
                Button("Test Lock Screen reminder") { Task { await CompanionPushRegistration.shared.testDailyReminder() } }
                    .disabled(uid == nil)
                Text(CompanionPushRegistration.shared.status).foregroundStyle(SuzzmeTheme.textSecondary)
                if let settings = URL(string: UIApplication.openSettingsURLString) {
                    Link("Open iPhone notification settings", destination: settings)
                }
                Text("A daily notification is scheduled on this iPhone at your chosen time, even while Suzzme is closed. Tap it to check and listen. If no new summary has arrived, turn on your MacBook. Allow Lock Screen alerts and sounds in Settings; Focus or notification settings can silence or delay alerts.")
                    .foregroundStyle(SuzzmeTheme.textSecondary)
            }
            Section {
                Toggle("Read routine summaries aloud", isOn: $routine)
                Toggle("Speak urgent updates", isOn: $urgent)
            } header: { Text("Readouts on this iPhone") } footer: {
                Text("Automatic speech plays while Suzzme is open. When it is closed, iOS can deliver an alert or Live Activity; open Suzzme to hear the full update.")
                    .fixedSize(horizontal: false, vertical: true)
            }
            .disabled(uid == nil)
            Section {
                NavigationLink("Voice and speaking pace") { VoiceSettingsView() }
                Button("Check for updates") {
                    Task { await environment.refreshCompanionSchedule(); await environment.loadCompanionSummary(); loadSchedule() }
                }
                .disabled(environment.isLoadingCompanionSummary || uid == nil)
                if uid == nil { Text("Sign in with the same account as your Mac to receive summaries.") }
            }
        }
        .suzzmeSettingsForm()
        .navigationTitle("Summary & urgent updates")
        .task {
            guard let uid else { return }
            routine = CompanionPlaybackPreferences.routineEnabled(for: uid)
            urgent = CompanionPlaybackPreferences.urgentEnabled(for: uid)
            await environment.refreshCompanionSchedule()
            loadSchedule()
        }
        .onChange(of: routine) { _, value in
            if let uid {
                CompanionPlaybackPreferences.setRoutine(value, for: uid)
                Task { await CompanionPushRegistration.shared.synchronize() }
            }
        }
        .onChange(of: urgent) { _, value in
            if let uid {
                CompanionPlaybackPreferences.setUrgent(value, for: uid)
                Task { await CompanionPushRegistration.shared.synchronize() }
            }
        }
    }

    private func loadSchedule() {
        let preferences = environment.companionDeliveryPreferences
        let schedule = environment.companionSummary?.delivery?.schedule
        dailyEnabled = preferences?.daily_enabled ?? schedule?.enabled ?? true
        urgentEnabled = preferences?.urgent_enabled ?? false
        timeZoneIdentifier = preferences?.time_zone ?? schedule?.timeZoneIdentifier ?? TimeZone.current.identifier
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = zone
        time = calendar.date(bySettingHour: preferences?.hour ?? schedule?.hour ?? 8,
            minute: preferences?.minute ?? schedule?.minute ?? 0, second: 0, of: .now) ?? .now
        saved = false
    }
}

#if DEBUG
private extension CompanionSummary {
    static let foldablePreview = CompanionSummary(
        version: 1, generatedAt: .now, localDay: .now,
        timeZoneIdentifier: TimeZone.current.identifier,
        narration: "You have a calm start. Your design review is at 11, and your project notes are ready when you need them.",
        items: [CompanionSummaryItem(id: 0, title: "Design review", detail: "At 11:00 AM with your team",
            source: "Calendar", kind: .schedule, effectiveAt: .now.addingTimeInterval(3600))],
        sources: ["Calendar", "Gmail"], limitations: [])
}

#Preview("Duo · outer screen") {
    NavigationStack { MobileCompanionDayContent(summary: .foldablePreview, onOpenSummary: {}) }
        .environment(AppEnvironment.preview)
        .frame(width: 360, height: 760)
}
#Preview("Duo · narrow outer screen") {
    NavigationStack { MobileCompanionDayContent(summary: .foldablePreview, onOpenSummary: {}) }
        .environment(AppEnvironment.preview)
        .frame(width: 320, height: 700)
}
#Preview("Duo · inner screen") {
    NavigationStack { MobileCompanionDayContent(summary: .foldablePreview, onOpenSummary: {}) }
        .environment(AppEnvironment.preview)
        .frame(width: 720, height: 760)
}
#Preview("Duo · inner screen · large text") {
    NavigationStack { MobileCompanionDayContent(summary: .foldablePreview, onOpenSummary: {}) }
        .environment(AppEnvironment.preview)
        .environment(\.dynamicTypeSize, .accessibility3)
        .frame(width: 720, height: 760)
}
#endif
#endif
