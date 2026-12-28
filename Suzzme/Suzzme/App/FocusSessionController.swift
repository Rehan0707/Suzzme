import Foundation
import Observation

/// Owns the one running focus session. It never touches Calendar or sources.
@MainActor @Observable
final class FocusSessionController {
    private(set) var activity: MacFocusActivity?

    func start(for block: ProposedFocusBlock) {
        let now = Date.now
        let duration = TimeInterval(block.durationMinutes * 60)
        let end = now.addingTimeInterval(duration)
        activity = MacFocusActivity(
            id: block.id,
            title: block.title,
            targetTasks: block.suggestedTasks,
            startDate: now,
            endDate: end,
            isPaused: false
        )
    }

    func start(for objective: DailyFocusObjective, durationMinutes: Int = 25) {
        let now = Date.now
        let duration = TimeInterval(durationMinutes * 60)
        let end = now.addingTimeInterval(duration)
        activity = MacFocusActivity(
            id: UUID(),
            title: objective.title,
            targetTasks: [objective.reason],
            startDate: now,
            endDate: end,
            isPaused: false
        )
    }

    func stop() {
        activity = nil
    }

    func extend(minutes: Int = 5) {
        guard let current = activity else { return }
        let baseEnd = current.isPaused ? (current.pausedRemainingSeconds.map { Date.now.addingTimeInterval($0) } ?? current.endDate) : current.endDate
        activity = MacFocusActivity(
            id: current.id,
            title: current.title,
            targetTasks: current.targetTasks,
            startDate: current.startDate,
            endDate: baseEnd.addingTimeInterval(TimeInterval(minutes * 60)),
            isPaused: current.isPaused,
            pausedRemainingSeconds: current.isPaused ? (current.remainingSeconds + TimeInterval(minutes * 60)) : nil
        )
    }

    func togglePause() {
        guard let current = activity else { return }
        if current.isPaused {
            activity = current.resumed()
        } else {
            activity = current.paused()
        }
    }
}
