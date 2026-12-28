import Foundation
import Contacts

/// On-device Apple Contacts resolver that maps raw phone numbers and email handles
/// to natural human names using the local address book.
/// Strict zero-server privacy: zero network calls, in-memory LRU-bounded cache.
final class ContactNameResolver: @unchecked Sendable {
    static let shared = ContactNameResolver()

    private var _store: CNContactStore?
    private let lock = NSLock()
    private var cache: [String: String] = [:]
    private var hasCheckedAuthorization = false
    private var isAuthorized = false
    private var storeUnavailableUntil: Date = .distantPast
    private var consecutiveFailures = 0

    private init() {}

    private var store: CNContactStore {
        if let existing = _store { return existing }
        let s = CNContactStore()
        _store = s
        return s
    }

    // MARK: - Public Resolution

    /// Resolves an opaque handle (phone number or email address) to a human contact name.
    func resolve(handle: String) -> String {
        let trimmed = handle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "Contact" }

        lock.lock()
        if let cached = cache[trimmed] {
            lock.unlock()
            return cached
        }
        lock.unlock()

        let resolved = performLookup(for: trimmed)

        lock.lock()
        if cache.count > 500 { cache.removeAll(keepingCapacity: true) }
        cache[trimmed] = resolved
        lock.unlock()

        return resolved
    }

    /// Resolves an email address to a human contact name.
    func resolve(email: String) -> String {
        let clean = extractEmailAddress(from: email)
        guard !clean.isEmpty else { return email }
        return resolve(handle: clean)
    }

    // MARK: - Private Lookup

    private func checkAuthorization() -> Bool {
        if hasCheckedAuthorization { return isAuthorized }
        let status = CNContactStore.authorizationStatus(for: .contacts)
        #if os(iOS)
        if #available(iOS 18.0, *) {
            isAuthorized = (status == .authorized || status == .limited)
        } else {
            isAuthorized = (status == .authorized)
        }
        #else
        isAuthorized = (status == .authorized)
        #endif
        hasCheckedAuthorization = true
        return isAuthorized
    }

    private func recordStoreFailure(_ error: Error) {
        lock.lock()
        defer { lock.unlock() }
        consecutiveFailures += 1
        let nsError = error as NSError
        // 4097 = connection interrupted, 4099 = connection invalidated, 1008 = no stores available
        if (nsError.domain == NSCocoaErrorDomain && (nsError.code == 4097 || nsError.code == 4099)) ||
           (nsError.domain == CNErrorDomain && nsError.code == 1008) ||
           consecutiveFailures >= 3 {
            storeUnavailableUntil = Date().addingTimeInterval(60)
        }
    }

    private func recordStoreSuccess() {
        lock.lock()
        defer { lock.unlock() }
        consecutiveFailures = 0
    }

    private func performLookup(for handle: String) -> String {
        guard checkAuthorization() else {
            return fallbackFormatting(for: handle)
        }

        lock.lock()
        let isDown = Date() < storeUnavailableUntil
        lock.unlock()
        if isDown {
            return fallbackFormatting(for: handle)
        }

        let isEmail = handle.contains("@")
        let keys: [CNKeyDescriptor] = [
            CNContactGivenNameKey as CNKeyDescriptor,
            CNContactFamilyNameKey as CNKeyDescriptor,
            CNContactNicknameKey as CNKeyDescriptor,
            CNContactOrganizationNameKey as CNKeyDescriptor,
            CNContactPhoneNumbersKey as CNKeyDescriptor,
            CNContactEmailAddressesKey as CNKeyDescriptor
        ]

        if isEmail {
            do {
                let predicate = CNContact.predicateForContacts(matchingEmailAddress: handle)
                let contacts = try store.unifiedContacts(matching: predicate, keysToFetch: keys)
                recordStoreSuccess()
                if let first = contacts.first {
                    let fullName = displayName(for: first)
                    if !fullName.isEmpty { return fullName }
                }
            } catch {
                recordStoreFailure(error)
            }
        } else {
            let digitsOnly = handle.filter { $0.isNumber }
            if digitsOnly.count >= 7 {
                do {
                    let phone = CNPhoneNumber(stringValue: handle)
                    let predicate = CNContact.predicateForContacts(matching: phone)
                    let contacts = try store.unifiedContacts(matching: predicate, keysToFetch: keys)
                    recordStoreSuccess()
                    if let first = contacts.first {
                        let fullName = displayName(for: first)
                        if !fullName.isEmpty { return fullName }
                    }
                } catch {
                    recordStoreFailure(error)
                }
            }
        }

        return fallbackFormatting(for: handle)
    }

    private func displayName(for contact: CNContact) -> String {
        let name = [contact.givenName, contact.familyName]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        if !name.isEmpty { return name }
        if !contact.nickname.isEmpty { return contact.nickname }
        return contact.organizationName.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func fallbackFormatting(for handle: String) -> String {
        if handle.contains("@") {
            let parts = handle.split(separator: "@")
            if let user = parts.first {
                let formatted = user.replacingOccurrences(of: ".", with: " ").capitalized
                return formatted
            }
            return handle
        }

        // Clean phone number formatting (e.g. +14155550192 -> +1 (415) 555-0192)
        let digits = handle.filter { $0.isNumber }
        if digits.count == 10 {
            let area = digits.prefix(3)
            let mid = digits.dropFirst(3).prefix(3)
            let last = digits.suffix(4)
            return "(\(area)) \(mid)-\(last)"
        } else if digits.count == 11 && digits.hasPrefix("1") {
            let area = digits.dropFirst(1).prefix(3)
            let mid = digits.dropFirst(4).prefix(3)
            let last = digits.suffix(4)
            return "+1 (\(area)) \(mid)-\(last)"
        }

        return handle
    }

    private func extractEmailAddress(from text: String) -> String {
        if let start = text.firstIndex(of: "<"), let end = text.firstIndex(of: ">"), start < end {
            let inner = String(text[text.index(after: start)..<end])
            return inner.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
