#if os(macOS)
import SwiftUI

struct CalendarPreparationView: View {
    @Environment(AppEnvironment.self) private var environment
    @State private var selectedMove: MoveSelection?
    @State private var movedTitle: String?

    let preparation: CalendarPreparation

    private struct MoveSelection: Identifiable {
        var id: Date { option.start }
        let move: CalendarPreparation.Move
        let option: DateInterval
    }

    var body: some View {
        VStack(alignment: .leading, spacing: SuzzmeTheme.Spacing.medium) {
            if let movedTitle {
                Label("Moved \(movedTitle) in Calendar", systemImage: "checkmark.circle")
                    .foregroundStyle(SuzzmeTheme.textSecondary)
            }
            if let conflict = preparation.conflict {
                SuzzmeCard { conflictDetails(conflict) }
            }
            ForEach(preparation.briefs) { event in
                SuzzmeCard {
                    DisclosureGroup {
                        PreparedMeetingDetails(event: event)
                            .padding(.top, SuzzmeTheme.Spacing.small)
                    } label: {
                        VStack(alignment: .leading, spacing: SuzzmeTheme.Spacing.xxs) {
                            Text(event.title).font(.headline)
                            Text(event.interval.start, format: .dateTime.hour().minute())
                                .font(.subheadline)
                                .foregroundStyle(SuzzmeTheme.textSecondary)
                        }
                        .frame(minHeight: SuzzmeTheme.Layout.touchTarget, alignment: .leading)
                    }
                    .accessibilityHint("Shows the event time, Calendar source, and available meeting details")
                }
            }
            Label {
                Text("Calendar checked at \(preparation.checkedAt, format: .dateTime.hour().minute())")
            } icon: {
                Image(systemName: "clock").accessibilityHidden(true)
            }
            .font(.caption)
            .foregroundStyle(SuzzmeTheme.textSecondary)
            if !preparation.complete {
                Text("Calendar coverage was partial. Refresh Today to check again.")
                    .font(.caption)
                    .foregroundStyle(SuzzmeTheme.textSecondary)
            }
        }
        .sheet(item: $selectedMove) { selection in
            CalendarMoveReview(move: selection.move, option: selection.option) {
                movedTitle = selection.move.event.title
            }
        }
        .environment(\.timeZone, TimeZone(identifier: preparation.timeZoneIdentifier) ?? .current)
    }

    private func conflictDetails(_ conflict: CalendarPreparation.Conflict) -> some View {
        VStack(alignment: .leading, spacing: SuzzmeTheme.Spacing.small) {
            Label("Schedule overlap", systemImage: "calendar.badge.exclamationmark")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            ForEach(conflict.events) { event in
                VStack(alignment: .leading, spacing: SuzzmeTheme.Spacing.xxs) {
                    Text(event.title).font(.subheadline.weight(.semibold))
                    CalendarTimeRange(interval: event.interval)
                        .font(.caption)
                        .foregroundStyle(SuzzmeTheme.textSecondary)
                    if !event.calendarName.isEmpty {
                        Text(event.calendarName).font(.caption).foregroundStyle(SuzzmeTheme.textSecondary)
                    }
                }
            }
            if let move = conflict.move, move.event.interval.start > .now {
                let upcoming = move.options.filter { $0.start > .now }
                if !upcoming.isEmpty {
                    Text("Open times for \(move.event.title)")
                        .font(.subheadline)
                    ForEach(upcoming, id: \.start) { option in
                        Button { selectedMove = .init(move: move, option: option) } label: {
                            CalendarTimeRange(interval: option)
                                .frame(minHeight: SuzzmeTheme.Layout.touchTarget)
                        }
                        .buttonStyle(.bordered)
                        .accessibilityHint("Review this time before moving the event")
                    }
                }
            }
        }
    }

}

struct PreparedMeetingDetails: View {
    let event: CalendarPreparation.Event

    var body: some View {
        VStack(alignment: .leading, spacing: SuzzmeTheme.Spacing.xs) {
            Label {
                CalendarTimeRange(interval: event.interval)
            } icon: {
                Image(systemName: "clock")
            }
            Label(event.calendarName.isEmpty ? "Calendar" : event.calendarName, systemImage: "calendar")
            if let location = event.location {
                Label(location, systemImage: "location")
            }
            if !event.attendees.isEmpty {
                Label(event.attendees.formatted(.list(type: .and)), systemImage: "person.2")
            }
            if let agenda = event.agenda {
                ForEach(Array(agenda.enumerated()), id: \.offset) { _, point in
                    Label(point, systemImage: "list.bullet")
                }
            }
        }
        .font(.subheadline)
        .foregroundStyle(SuzzmeTheme.textSecondary)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct MeetingPreparationTaskView: View {
    @Environment(AppEnvironment.self) private var environment
    let taskID: UUID

    var body: some View {
        if let task = environment.meetingTasks.first(where: { $0.id == taskID && $0.expiresAt > .now }) {
            VStack(alignment: .leading, spacing: SuzzmeTheme.Spacing.small) {
                Text(taskTitle(task)).font(.headline)
                if task.routineDay != nil {
                    Label("Scheduled brief", systemImage: "clock")
                        .font(.caption)
                        .foregroundStyle(SuzzmeTheme.textSecondary)
                }
                if CalendarContextSource.status != .authorized {
                    Text("Waiting for Calendar access.")
                        .foregroundStyle(SuzzmeTheme.textSecondary)
                } else {
                    taskResult(task)
                }
                Button(task.result == nil ? "Cancel task" : "Remove task") {
                    Task { await environment.cancelMeetingTask(task.id) }
                }
                .buttonStyle(.plain)
                .foregroundStyle(SuzzmeTheme.textSecondary)
                .frame(minHeight: SuzzmeTheme.Layout.touchTarget)
            }
            .font(.subheadline)
        }
    }

    private func taskTitle(_ task: MeetingPreparationTask) -> String {
        if CalendarContextSource.status == .authorized, case let .ready(event) = task.result,
           event.interval.start > .now { return event.title }
        return task.label
    }

    @ViewBuilder private func taskResult(_ task: MeetingPreparationTask) -> some View {
        switch task.result {
        case let .ready(event) where event.interval.start > .now:
            Label("Brief ready", systemImage: "doc.text")
            PreparedMeetingDetails(event: event)
            if let checkedAt = task.checkedAt {
                Text("Calendar checked at \(checkedAt, format: .dateTime.hour().minute())")
                    .font(.caption)
                    .foregroundStyle(SuzzmeTheme.textSecondary)
            }
        case .ready, .noMatch:
            Text("No upcoming match. Try the event’s exact title or start time.")
        case .ambiguous:
            Text("More than one meeting matches. Try its exact title or start time.")
        case .incompleteCalendar:
            Text("Calendar returned a partial day. Refresh the task to try again.")
            Button("Refresh") { environment.requestMeetingPreparation() }
                .frame(minHeight: SuzzmeTheme.Layout.touchTarget)
        case nil:
            Label("Queued on this Mac", systemImage: "clock")
        }
    }
}

private struct CalendarTimeRange: View {
    @Environment(\.timeZone) private var timeZone
    @Environment(\.locale) private var locale
    let interval: DateInterval

    var body: some View {
        let formatter = DateIntervalFormatter()
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        formatter.locale = locale
        formatter.timeZone = timeZone
        formatter.calendar = calendar
        formatter.dateTemplate = calendar.isDate(interval.start, inSameDayAs: interval.end) ? "jm" : "MMMdjm"
        return Text(formatter.string(from: interval.start, to: interval.end))
    }
}

private struct CalendarMoveReview: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    @State private var plan: SuzzmeActionPlan?
    @State private var error: String?
    @State private var isSaving = false

    let move: CalendarPreparation.Move
    let option: DateInterval
    let onMoved: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: SuzzmeTheme.Spacing.medium) {
            Text("Move \(move.event.title)?")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            LabeledContent("Current time") { CalendarTimeRange(interval: move.event.interval) }
            if let plan, case let .calendar(action) = plan.payload,
               let start = action.startDate, let end = action.endDate, start < end {
                LabeledContent("New time") { CalendarTimeRange(interval: .init(start: start, end: end)) }
            }
            if let error {
                Label(error, systemImage: "exclamationmark.circle").font(.subheadline)
            } else if plan == nil {
                ProgressView("Checking Calendar…").controlSize(.small)
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .disabled(isSaving)
                Button(isSaving ? "Moving…" : "Move event") { if let plan { confirm(plan) } }
                    .disabled(plan == nil || isSaving)
            }
        }
        .padding(SuzzmeTheme.Spacing.extraLarge)
        .frame(idealWidth: SuzzmeTheme.Layout.readingWidth)
        .interactiveDismissDisabled(isSaving)
        .task {
            do {
                let resolved = try await environment.reviewCalendarMove(move, to: option)
                if Task.isCancelled { await environment.cancelCalendarMove(resolved) }
                else { plan = resolved }
            } catch {
                guard !Task.isCancelled else { return }
                self.error = (error as? SuzzmeCapabilityError)?.errorDescription ?? "Calendar couldn’t prepare this change. Refresh Today and try again."
            }
        }
        .onDisappear {
            guard let plan else { return }
            Task { await environment.cancelCalendarMove(plan) }
        }
    }

    private func confirm(_ plan: SuzzmeActionPlan) {
        isSaving = true
        Task {
            do {
                try await environment.confirmCalendarMove(plan)
                self.plan = nil
                onMoved()
                dismiss()
            } catch {
                self.plan = nil
                self.error = (error as? SuzzmeCapabilityError)?.errorDescription
                    ?? "Calendar couldn’t verify this change. Check the event before trying again."
                isSaving = false
            }
        }
    }
}
#endif
