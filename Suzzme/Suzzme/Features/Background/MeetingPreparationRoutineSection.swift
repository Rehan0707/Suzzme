#if os(macOS)
import SwiftUI

struct MeetingPreparationRoutineSection: View {
    @Environment(AppEnvironment.self) private var environment
    @State private var showingEditor = false

    var body: some View {
        Section("Meeting preparation") {
            if environment.meetingRoutine.enabled {
                LabeledContent("Schedule", value: environment.meetingRoutine.frequency.title)
                if CalendarContextSource.status != .authorized {
                    Text("Waiting for Calendar access")
                        .font(.subheadline)
                        .foregroundStyle(SuzzmeTheme.textSecondary)
                } else if let next = environment.nextMeetingRoutineRun {
                    LabeledContent(next <= .now ? "Status" : "Next preparation") {
                        if next <= .now { Text("Preparation pending") }
                        else { Text(next, format: .dateTime.weekday().month().day().hour().minute()) }
                    }
                }
            }
            Button {
                showingEditor = true
            } label: {
                Text(environment.meetingRoutine.enabled ? "Edit meeting schedule" : "Set meeting schedule")
                    .frame(minHeight: SuzzmeTheme.Layout.touchTarget)
            }
        }
        .sheet(isPresented: $showingEditor) {
            MeetingPreparationRoutineEditor(routine: environment.meetingRoutine)
        }
    }
}

private struct MeetingPreparationRoutineEditor: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    @State private var routine: MeetingPreparationRoutine
    @State private var time: Date
    @State private var isSaving = false
    @State private var error: String?

    init(routine: MeetingPreparationRoutine) {
        _routine = State(initialValue: routine)
        let time = Calendar.current.date(from: DateComponents(year: 2001, month: 1, day: 15, hour: routine.hour, minute: routine.minute))
        _time = State(initialValue: time ?? .now)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: SuzzmeTheme.Spacing.medium) {
            SuzzmeSectionHeader(title: "Meeting schedule")
            Form {
                Toggle("Prepare a meeting brief automatically", isOn: $routine.enabled)
                if routine.enabled {
                    Picker("Repeat", selection: $routine.frequency) {
                        ForEach(MeetingPreparationRoutine.Frequency.allCases) { frequency in
                            Text(frequency.title).tag(frequency)
                        }
                    }
                    DatePicker("Preparation time", selection: $time, displayedComponents: .hourAndMinute)
                    TextField("Meeting title (optional)", text: $routine.meetingTitle, prompt: Text("Next meeting"))
                        .accessibilityHint("Leave blank to prepare for the next meeting on Calendar.")
                    Text("Runs in this Mac’s time zone while Suzzme is running. A missed run can catch up later that day.")
                        .font(.caption)
                        .foregroundStyle(SuzzmeTheme.textSecondary)
                }
            }
            .disabled(isSaving)
            if let error {
                Label(error, systemImage: "exclamationmark.circle")
                    .font(.subheadline)
                    .foregroundStyle(SuzzmeTheme.textSecondary)
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .disabled(isSaving)
                Button("Save schedule") { save() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(isSaving)
            }
        }
        .padding(SuzzmeTheme.Spacing.large)
        .frame(minWidth: SuzzmeTheme.Layout.primaryColumnMinimum)
        .interactiveDismissDisabled(isSaving)
    }

    private func save() {
        let components = Calendar.current.dateComponents([.hour, .minute], from: time)
        routine.hour = components.hour ?? 8
        routine.minute = components.minute ?? 0
        routine.meetingTitle = routine.meetingTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard routine.isValid else {
            error = "Enter a shorter meeting title without credentials or sensitive identifiers."
            return
        }
        isSaving = true
        Task {
            do {
                try await environment.saveMeetingRoutine(routine)
                dismiss()
            } catch {
                self.error = "The meeting schedule couldn’t be saved. Try again."
                isSaving = false
            }
        }
    }
}
#endif
