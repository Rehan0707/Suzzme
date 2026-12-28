#if os(macOS)
import AppKit
import SwiftUI

struct FollowUpDraftTaskView: View {
    @Environment(AppEnvironment.self) private var environment
    @State private var showsEditor = false
    let taskID: UUID

    var body: some View {
        if let task = environment.followUpDrafts.first(where: { $0.id == taskID }) {
            VStack(alignment: .leading, spacing: SuzzmeTheme.Spacing.small) {
                Text(task.subject).font(.headline)
                Label(status(task.result), systemImage: task.result == nil ? "clock" : "envelope")
                    .font(.subheadline)
                    .foregroundStyle(SuzzmeTheme.textSecondary)
                SuzzmeActionControls {
                    if case .ready = task.result {
                        Button { showsEditor = true } label: {
                            Text("Review draft").frame(minHeight: SuzzmeTheme.Layout.touchTarget)
                        }
                    } else if task.result == .unavailable {
                        Button { environment.requestFollowUpPreparation(retryUnavailable: true) } label: {
                            Text("Try again").frame(minHeight: SuzzmeTheme.Layout.touchTarget)
                        }
                    }
                    Button {
                        Task { await environment.removeFollowUpDraft(id: taskID) }
                    } label: {
                        Text(task.result == nil ? "Cancel task" : "Remove task").frame(minHeight: SuzzmeTheme.Layout.touchTarget)
                    }
                }
                .buttonStyle(.bordered)
            }
            .sheet(isPresented: $showsEditor) { FollowUpDraftEditor(taskID: taskID) }
        }
    }

    private func status(_ result: FollowUpDraftTask.Result?) -> String {
        switch result {
        case nil: "Queued on this Mac"
        case .ready: "Gmail draft ready for review"
        case .noMatch: "No recent message with that exact subject in your selected Gmail inbox."
        case .ambiguous: "Several Gmail conversations may match. Use a more specific subject."
        case .changed: "The Gmail conversation changed. Ask for a new draft when you’re ready."
        case .noReadableContent: "This message doesn’t have readable content Suzzme can use."
        case .unavailable: "Gmail couldn’t prepare the draft. Check your inbox access and try again."
        }
    }
}

private struct FollowUpDraftEditor: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.dismiss) private var dismiss
    @State private var source: FollowUpDraftTask.Draft?
    @State private var text = ""
    @State private var status: String?
    @State private var isSaving = false
    let taskID: UUID

    private var task: FollowUpDraftTask? { environment.followUpDrafts.first { $0.id == taskID } }

    var body: some View {
        VStack(alignment: .leading, spacing: SuzzmeTheme.Spacing.medium) {
            Text("Follow-up draft").font(.title2).accessibilityAddTraits(.isHeader)
            if let source {
                Text(source.subject).font(.headline)
                Text("Gmail · \(source.receivedAt, format: .dateTime.month().day().hour().minute())")
                    .font(.caption)
                    .foregroundStyle(SuzzmeTheme.textSecondary)
                TextEditor(text: $text)
                    .font(.body)
                    .accessibilityLabel("Draft text")
                    .frame(minHeight: SuzzmeTheme.Layout.rowMinimum * 3)
                    .padding(SuzzmeTheme.Spacing.xs)
                    .suzzmeContentSurface()
                    .disabled(isSaving)
            } else if status == nil {
                ProgressView("Checking the Gmail conversation…")
            }
            if let status { Text(status).font(.subheadline).foregroundStyle(SuzzmeTheme.textSecondary) }
            SuzzmeActionControls {
                Button("Done") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .disabled(isSaving)
                if let source {
                    Button("Save edits") { finish(source, copy: false) }
                        .disabled(isSaving || text == source.text)
                    Button("Copy draft") { finish(source, copy: true) }
                        .disabled(isSaving)
                }
            }
            .buttonStyle(.bordered)
        }
        .padding(SuzzmeTheme.Spacing.large)
        .frame(minWidth: SuzzmeTheme.Layout.primaryColumnMinimum, idealWidth: SuzzmeTheme.Layout.companionWidth)
        .interactiveDismissDisabled(isSaving)
        .task {
            do {
                let draft = try await environment.reviewFollowUpDraft(id: taskID)
                source = draft
                text = draft.text
            } catch is CancellationError { }
            catch { status = (error as? FollowUpDraftCoordinator.ReviewError)?.errorDescription ?? "The draft couldn’t be opened." }
        }
        .onChange(of: task?.result) { _, result in
            if task == nil { dismiss() }
            else if result == .changed {
                source = nil
                text = ""
                status = "The Gmail conversation changed. Open a new draft from Ask Suzzme."
            }
        }
    }

    private func finish(_ original: FollowUpDraftTask.Draft, copy: Bool) {
        isSaving = true
        status = nil
        let edits = text == original.text ? nil : text
        Task {
            defer { isSaving = false }
            do {
                let verified = try await environment.reviewFollowUpDraft(id: taskID, replacing: original.text, with: edits)
                source = verified
                text = verified.text
                if copy {
                    let clipboard = NSPasteboard.general
                    clipboard.clearContents()
                    status = clipboard.setString(verified.text, forType: .string) ? "Copied draft." : "The clipboard couldn’t be updated."
                } else { status = "Saved edits." }
            } catch is CancellationError { }
            catch FollowUpDraftCoordinator.ReviewError.changed {
                source = nil
                text = ""
                status = FollowUpDraftCoordinator.ReviewError.changed.errorDescription
            }
            catch { status = (error as? FollowUpDraftCoordinator.ReviewError)?.errorDescription ?? "The draft couldn’t be saved." }
        }
    }
}
#endif
