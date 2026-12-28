import Foundation
import UserNotifications

actor ReminderCenter: ProactiveNotificationCenter {
    var authorized = true
    var pending: [String: PublicProactiveNotification] = [:]
    var additions = 0
    func requestAuthorization() async throws -> Bool { authorized }
    func isAuthorized() async -> Bool { authorized }
    func pendingIdentifiers() async -> [String] { Array(pending.keys) }
    func add(_ notification: PublicProactiveNotification) async throws { pending[notification.identifier] = notification; additions += 1 }
    func remove(_ identifiers: [String]) async { for id in identifiers { pending.removeValue(forKey: id) } }
    func value() -> PublicProactiveNotification? { pending[ProactiveNotificationDelivery.summaryIdentifier] }
    func count() -> Int { additions }
    func deny() { authorized = false }
}

@main struct DailyReminderChecks {
    static func main() async throws {
        let center = ReminderCenter()
        let delivery = ProactiveNotificationDelivery(center: center)
        var prefs = ProactivePreferences()
        prefs.timeZoneIdentifier = "Asia/Kolkata"
        let zone = TimeZone(identifier: prefs.timeZoneIdentifier)!
        let body = "Open Suzzme for your Daily Summary. No new summary? Turn on your MacBook for your latest summary."
        try await delivery.reconcileSummary(prefs, timeZone: zone, followsLocalTime: false, body: body)
        let first = await center.value()
        precondition(first?.summaryTime?.hour == 8 && first?.summaryTime?.minute == 0)
        precondition(first?.summaryTime?.timeZone == zone)
        precondition(first?.body == body)
        let trigger = UNCalendarNotificationTrigger(dateMatching: first!.summaryTime!, repeats: true)
        precondition(trigger.repeats && trigger.nextTriggerDate() != nil)
        try await delivery.reconcileSummary(prefs, timeZone: zone, followsLocalTime: false, body: body)
        let additions = await center.count()
        precondition(additions == 1)
        prefs.briefingHour = 7; prefs.briefingMinute = 25
        try await delivery.reconcileSummary(prefs, timeZone: zone, followsLocalTime: false, body: body)
        let changed = await center.value()
        precondition(changed?.summaryTime?.hour == 7 && changed?.summaryTime?.minute == 25)
        let identifiers = await center.pendingIdentifiers()
        precondition(identifiers.count == 1)
        let restarted = ProactiveNotificationDelivery(center: center)
        try await restarted.reconcileSummary(prefs, timeZone: zone, followsLocalTime: false, body: body)
        let afterRestart = await center.pendingIdentifiers()
        precondition(afterRestart.count == 1)
        prefs.dailyBriefingEnabled = false
        try await restarted.reconcileSummary(prefs)
        let disabled = await center.pendingIdentifiers()
        precondition(disabled.isEmpty)
        prefs.dailyBriefingEnabled = true
        await center.deny()
        try await restarted.reconcileSummary(prefs)
        let denied = await center.pendingIdentifiers()
        precondition(denied.isEmpty)
        print("Daily reminder checks: 10 passed / 0 failed")
    }
}
