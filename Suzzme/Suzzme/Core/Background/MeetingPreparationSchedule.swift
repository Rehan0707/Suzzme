import Foundation

struct MeetingPreparationSchedule {
    let routine: MeetingPreparationRoutine
    let schedule: ScheduledBriefingSchedule

    init(routine: MeetingPreparationRoutine, timeZoneIdentifier: String) {
        self.routine = routine
        schedule = .init(hour: routine.hour, minute: routine.minute, timeZoneIdentifier: timeZoneIdentifier)
    }

    func dayKey(_ slot: ScheduledBriefingSlot) -> String {
        let date = schedule.calendar.dateComponents([.year, .month, .day], from: slot.localDay)
        return String(format: "%04d-%02d-%02d", date.year ?? 0, date.month ?? 0, date.day ?? 0)
    }

    func nextSlot(at now: Date, queuedDays: Set<String>) -> ScheduledBriefingSlot? {
        guard routine.enabled else { return nil }
        let calendar = schedule.calendar
        var candidate = schedule.slot(on: now)
        // A bounded, fourteen-day ledger plus weekend exclusions cannot fill
        // this window. Include an unprocessed slot earlier today for catch-up.
        for _ in 0..<24 {
            let weekday = calendar.component(.weekday, from: candidate.localDay)
            if (routine.frequency == .daily || (2...6).contains(weekday)),
               !queuedDays.contains(dayKey(candidate)) { return candidate }
            candidate = schedule.nextSlot(after: candidate.localDay)
        }
        return nil
    }
}
