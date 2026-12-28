import Foundation
import EventKit
import Contacts

enum SuzzmePermissionState: String, Sendable {
    case notDetermined, authorized, writeOnly, denied, restricted, unavailable
    var displayName: String {
        switch self { case .notDetermined: "Not connected"; case .authorized: "Connected"; case .writeOnly: "Full access needed"; case .denied: "Access off"; case .restricted: "Unavailable"; case .unavailable: "Unavailable" }
    }
}

actor AppleContextPermissions {
    private let eventStore: EKEventStore
    private var contactStore: CNContactStore?

    init(eventStore: EKEventStore = EKEventStore(), contactStore: CNContactStore? = nil) {
        self.eventStore = eventStore; self.contactStore = contactStore
    }

    func status(for kind: SuzzmeContextSourceKind) -> SuzzmePermissionState {
        switch kind {
        case .calendar: Self.eventStatus(EKEventStore.authorizationStatus(for: .event))
        case .reminders: Self.eventStatus(EKEventStore.authorizationStatus(for: .reminder))
        case .contacts: Self.contactStatus(CNContactStore.authorizationStatus(for: .contacts))
        }
    }

    func request(_ kind: SuzzmeContextSourceKind) async throws -> SuzzmePermissionState {
        guard status(for: kind) == .notDetermined || status(for: kind) == .writeOnly else { return status(for: kind) }
        switch kind {
            case .calendar:
                if #available(iOS 17.0, macOS 14.0, *) { _ = try await eventStore.requestFullAccessToEvents() }
            case .reminders:
                if #available(iOS 17.0, macOS 14.0, *) { _ = try await eventStore.requestFullAccessToReminders() }
            case .contacts:
                let store = contactStore ?? CNContactStore()
                contactStore = store
                _ = try await store.requestAccess(for: .contacts)
        }
        return status(for: kind)
    }

    private static func eventStatus(_ status: EKAuthorizationStatus) -> SuzzmePermissionState {
        switch status { case .notDetermined: .notDetermined; case .fullAccess: .authorized; case .writeOnly: .writeOnly; case .denied: .denied; case .restricted: .restricted; @unknown default: .unavailable }
    }
    private static func contactStatus(_ status: CNAuthorizationStatus) -> SuzzmePermissionState {
        switch status { case .notDetermined: .notDetermined; case .authorized, .limited: .authorized; case .denied: .denied; case .restricted: .restricted; @unknown default: .unavailable }
    }
}
