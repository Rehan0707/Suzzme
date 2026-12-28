import Foundation

actor FollowUpDraftCoordinator {
    enum ReviewError: LocalizedError {
        case changed, unavailable, invalidText

        var errorDescription: String? {
            switch self {
            case .changed: "The conversation or draft changed. Reopen the task for its current status."
            case .unavailable: "Gmail couldn’t verify the draft. Try again when the inbox is available."
            case .invalidText: "Enter up to 2,000 characters of message text without credentials or sensitive identifiers."
            }
        }
    }

    private let store: ProactiveIntelligenceStore
    private let source: GmailInformationSource
    private let makeDraft: @Sendable (_ subject: String, _ message: String) async throws -> String?

    init(store: ProactiveIntelligenceStore, source: GmailInformationSource,
         makeDraft: @escaping @Sendable (String, String) async throws -> String?) {
        self.store = store
        self.source = source
        self.makeDraft = makeDraft
    }

    func enqueue(id: UUID, subject: String, scope: String, now: Date = .now) async throws -> [FollowUpDraftTask] {
        try await store.enqueueFollowUpDraft(.init(id: id, subject: subject, scope: scope, createdAt: now))
    }

    func tasks(scope: String, now: Date = .now) async throws -> [FollowUpDraftTask] {
        try await store.followUpDrafts(scope: scope, now: now)
    }

    func remove(id: UUID, scope: String) async throws -> [FollowUpDraftTask] {
        try await store.removeFollowUpDraft(id: id, scope: scope, now: .now)
    }

    func prepare(scope: String, retryUnavailable: Bool = false, verifyReady: Bool = false) async throws -> [FollowUpDraftTask] {
        let current = try await tasks(scope: scope)
        for task in current {
            try Task.checkCancellation()
            if task.result == nil || (retryUnavailable && task.result == .unavailable) {
                let result = try await prepare(task)
                try Task.checkCancellation()
                _ = try await store.updateFollowUpDraft(task, result: result, now: .now)
            } else if verifyReady, case let .ready(draft) = task.result {
                do {
                    try await validate(draft, scope: scope)
                } catch GmailDraftReadError.changed {
                    _ = try await store.updateFollowUpDraft(task, result: .changed, now: .now)
                } catch is CancellationError { throw CancellationError() }
                catch { /* Interactive review will require a fresh verified read. */ }
            }
        }
        return try await tasks(scope: scope)
    }

    private func prepare(_ task: FollowUpDraftTask) async throws -> FollowUpDraftTask.Result {
        do {
            let (evidence, message) = try await source.readDraftEvidence(subject: task.subject, scope: task.scope)
            let text: String?
            do { text = try await makeDraft(evidence.subject, message) }
            catch is CancellationError { throw CancellationError() }
            catch { text = nil }
            let fallback = "Hi, I wanted to follow up on your message. Is there anything you need from me at this point?\n\nThanks!"
            let draft = FollowUpDraftTask.Draft(threadID: evidence.threadID, messageID: evidence.messageID, revision: evidence.revision,
                subject: evidence.subject, receivedAt: evidence.receivedAt, text: text.flatMap(FollowUpDraftTask.checkedText) ?? fallback)
            try await validate(draft, scope: task.scope)
            return .ready(draft)
        } catch is CancellationError { throw CancellationError() }
        catch GmailDraftReadError.noMatch { return .noMatch }
        catch GmailDraftReadError.ambiguous { return .ambiguous }
        catch GmailDraftReadError.changed { return .changed }
        catch GmailDraftReadError.noReadableContent { return .noReadableContent }
        catch { return .unavailable }
    }

    /// Always check Gmail at the point where a person opens, saves, or copies
    /// a draft. No clipboard text comes from a stale or replaced task.
    func review(id: UUID, scope: String, replacing previousText: String? = nil,
                with editedText: String? = nil) async throws -> FollowUpDraftTask.Draft {
        guard let task = try await tasks(scope: scope).first(where: { $0.id == id }),
              case var .ready(draft) = task.result, previousText == nil || draft.text == previousText else {
            throw ReviewError.changed
        }
        do {
            try await validate(draft, scope: scope)
        } catch is CancellationError { throw CancellationError() }
        catch GmailDraftReadError.changed {
            _ = try await store.updateFollowUpDraft(task, result: .changed, now: .now)
            throw ReviewError.changed
        } catch {
            throw ReviewError.unavailable
        }
        try Task.checkCancellation()
        if let editedText {
            guard let text = FollowUpDraftTask.checkedText(editedText) else { throw ReviewError.invalidText }
            draft.text = text
            let updated = try await store.updateFollowUpDraft(task, result: .ready(draft), now: .now)
            guard updated.first(where: { $0.id == id })?.result == .ready(draft) else { throw ReviewError.changed }
        } else {
            guard try await tasks(scope: scope).contains(task) else { throw ReviewError.changed }
        }
        return draft
    }

    private func validate(_ draft: FollowUpDraftTask.Draft, scope: String) async throws {
        try await source.validateDraftEvidence(threadID: draft.threadID, messageID: draft.messageID,
                                               revision: draft.revision, scope: scope)
    }
}
