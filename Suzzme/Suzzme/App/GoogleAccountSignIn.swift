import Foundation
import FirebaseAuth
import FirebaseCore
import GoogleSignIn
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
import Security
#endif

enum GoogleAccountSignInError: LocalizedError {
    case configuration
    case appIdentityMismatch
    case unsignedPreview
    case presentation
    case missingToken

    var errorDescription: String? {
        switch self {
        case .configuration: "Google sign-in is not configured for this app."
        case .appIdentityMismatch: "This Suzzme build does not match its Google sign-in configuration. Open a signed build and try again."
        case .unsignedPreview: "Google sign-in needs an Apple-signed Suzzme build. This preview cannot save your credentials."
        case .presentation: "Suzzme could not open the Google sign-in window."
        case .missingToken: "Google did not return an identity token. Please try again."
        }
    }
}

enum AccountSignInMessage {
    static func forError(_ error: Error) -> String {
        if let known = error as? GoogleAccountSignInError { return known.localizedDescription }
        if let known = error as? SupabaseAccountStoreError { return known.localizedDescription }
        #if os(iOS)
        if let known = error as? AppleAccountSignInError { return known.localizedDescription }
        #endif
        let nsError = error as NSError
        if nsError.domain == AuthErrors.domain,
           let code = AuthErrorCode(rawValue: nsError.code) {
            switch code {
            case .operationNotAllowed:
                return "This sign-in method is not enabled for Suzzme yet."
            case .accountExistsWithDifferentCredential, .emailAlreadyInUse:
                return "This email already uses another sign-in method. Use that method on both devices."
            case .networkError:
                return "Check your connection and try again."
            default: break
            }
        }
        if nsError.domain == kGIDSignInErrorDomain {
            switch nsError.code {
            case -2: // kGIDSignInErrorCodeKeychain in GoogleSignIn.
                return "Google couldn’t save your sign-in to Keychain. Check the app’s Keychain access and try again."
            case -5: // kGIDSignInErrorCodeCanceled in GoogleSignIn.
                return "Google sign-in was cancelled."
            default: break
            }
        }
        return "Sign-in could not be completed. Check your connection and try again."
    }
}

/// Both app sign-in and an explicit source connection use the same OAuth
/// client. The selected source still controls which additional scopes it asks for.
@MainActor
enum GoogleNativeSignIn {
    static func configuration(clientID: String, bundle: Bundle = .main) -> GIDConfiguration {
        let serverClientID = (bundle.object(forInfoDictionaryKey: "GIDServerClientID") as? String)
            ?? bundle.url(forResource: "GoogleService-Info", withExtension: "plist")
                .flatMap { NSDictionary(contentsOf: $0)?["SERVER_CLIENT_ID"] as? String }
        return GIDConfiguration(clientID: clientID, serverClientID: serverClientID)
    }

    static func hasCallback(for clientID: String, bundle: Bundle = .main) -> Bool {
        let suffix = ".apps.googleusercontent.com"
        guard clientID.hasSuffix(suffix) else { return false }
        let identifier = clientID.dropLast(suffix.count)
        guard !identifier.isEmpty, !identifier.contains("$("), !identifier.contains("YOUR_") else { return false }
        let scheme = "com.googleusercontent.apps.\(identifier)"
        let urlTypes = bundle.object(forInfoDictionaryKey: "CFBundleURLTypes") as? [[String: Any]] ?? []
        return urlTypes.flatMap { $0["CFBundleURLSchemes"] as? [String] ?? [] }
            .contains { $0.caseInsensitiveCompare(scheme) == .orderedSame }
    }
}

@MainActor
enum GoogleAccountSignIn {
    static var isAvailableInCurrentBuild: Bool {
        #if os(macOS)
        var code: SecCode?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code else { return false }
        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess,
              let staticCode else { return false }
        var signingInfo: CFDictionary?
        guard SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &signingInfo) == errSecSuccess,
              let values = signingInfo as? [String: Any],
              let teamID = values[kSecCodeInfoTeamIdentifier as String] as? String,
              !teamID.isEmpty else { return false }
        #endif
        guard let clientID = FirebaseApp.app()?.options.clientID
            ?? (Bundle.main.object(forInfoDictionaryKey: "GIDClientID") as? String),
              !clientID.isEmpty,
              !clientID.contains("YOUR_"),
              !clientID.contains("$(") else {
            return false
        }
        return true
    }

    static func signInAndSave() async throws -> User {
        let user = try await signIn()
        do {
            try await SupabaseAccountStore.save(user)
            return user
        } catch {
            try? Auth.auth().signOut()
            GIDSignIn.sharedInstance.signOut()
            throw error
        }
    }

    static func signIn() async throws -> User {
        guard isAvailableInCurrentBuild else { throw GoogleAccountSignInError.unsignedPreview }
        guard let options = FirebaseApp.app()?.options,
              let clientID = options.clientID else {
            throw GoogleAccountSignInError.configuration
        }
        guard Bundle.main.bundleIdentifier == options.bundleID else {
            throw GoogleAccountSignInError.appIdentityMismatch
        }
        guard GoogleNativeSignIn.hasCallback(for: clientID) else {
            throw GoogleAccountSignInError.configuration
        }
        GIDSignIn.sharedInstance.configuration = GoogleNativeSignIn.configuration(clientID: clientID)

        #if os(iOS)
        guard var presenter = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .filter({ $0.activationState == .foregroundActive })
            .flatMap(\.windows)
            .first(where: \.isKeyWindow)?.rootViewController else {
            throw GoogleAccountSignInError.presentation
        }
        while let presented = presenter.presentedViewController, !presented.isBeingDismissed {
            presenter = presented
        }
        let result = try await GIDSignIn.sharedInstance.signIn(withPresenting: presenter)
        #elseif os(macOS)
        guard let window = NSApplication.shared.keyWindow
            ?? NSApplication.shared.mainWindow
            ?? NSApplication.shared.windows.first(where: { $0.isVisible && $0.canBecomeKey })
            ?? NSApplication.shared.windows.first(where: \.isVisible) else {
            throw GoogleAccountSignInError.presentation
        }
        let result = try await GIDSignIn.sharedInstance.signIn(withPresenting: window)
        #endif

        guard let idToken = result.user.idToken?.tokenString else {
            throw GoogleAccountSignInError.missingToken
        }
        let credential = GoogleAuthProvider.credential(
            withIDToken: idToken,
            accessToken: result.user.accessToken.tokenString
        )
        return try await Auth.auth().signIn(with: credential).user
    }

}
