import Foundation

/// Keeps the chosen mascot color in step across devices on one account.
/// Local choices stay queued until the account backend accepts them.
@MainActor
final class CompanionAppearanceSync {
    private var isSyncing = false

    func colorChanged(_ rawValue: String) async {
        guard SuzzmeMascotColor(rawValue: rawValue) != nil,
              let uid = CompanionAccountDeliveryStore.currentUID else { return }
        UserDefaults.standard.set(rawValue, forKey: "suzzme.pendingMascotColor.\(uid)")
        await sync()
    }

    func sync() async {
        guard let uid = CompanionAccountDeliveryStore.currentUID else { return }
        guard !isSyncing else { return }
        isSyncing = true
        defer { isSyncing = false }
        let key = "suzzme.pendingMascotColor.\(uid)"
        do {
            if let pending = UserDefaults.standard.string(forKey: key),
               SuzzmeMascotColor(rawValue: pending) != nil {
                try await CompanionAccountDeliveryStore.saveMascotColor(pending, expectedUID: uid)
                guard CompanionAccountDeliveryStore.currentUID == uid else { return }
                if UserDefaults.standard.string(forKey: key) == pending {
                    UserDefaults.standard.removeObject(forKey: key)
                }
                return
            }
            let remote = try await CompanionAccountDeliveryStore.loadMascotColor(expectedUID: uid)
            guard CompanionAccountDeliveryStore.currentUID == uid,
                  UserDefaults.standard.string(forKey: key) == nil else { return }
            if let remote, let color = SuzzmeMascotColor(rawValue: remote) {
                SuzzmeMascotAppearance.shared.select(color)
                UserDefaults.standard.set(remote, forKey: AccountWelcomeProgress.colorKey(for: uid))
            } else if remote == nil {
                // Seed a new account once. A phone joining an existing account
                // reads the saved color before publishing its local default.
                let color = SuzzmeMascotAppearance.shared.color.rawValue
                UserDefaults.standard.set(color, forKey: key)
                try await CompanionAccountDeliveryStore.saveMascotColor(color, expectedUID: uid)
                guard CompanionAccountDeliveryStore.currentUID == uid else { return }
                if UserDefaults.standard.string(forKey: key) == color {
                    UserDefaults.standard.removeObject(forKey: key)
                }
            }
        } catch {
            // Keep local choices queued for the existing foreground/background
            // account refresh, including after network loss or app relaunch.
        }
    }
}
