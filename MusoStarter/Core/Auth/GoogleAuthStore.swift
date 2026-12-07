import Foundation
import Combine
import UIKit
import GoogleSignIn

@MainActor
final class GoogleAuthStore: ObservableObject {
    @Published private(set) var userID: String?
    @Published private(set) var displayName = ""
    @Published private(set) var hasWriteScope = false
    @Published private(set) var isBusy = false
    @Published var errorMessage: String?
    var isSignedIn: Bool { userID != nil }
    private let writeScope = "https://www.googleapis.com/auth/youtube"
    private let readScope = "https://www.googleapis.com/auth/youtube.readonly"
    private var generation = UUID()

    func restore() async {
        guard configure(), GIDSignIn.sharedInstance.hasPreviousSignIn() else { return }
        let request = generation
        isBusy = true
        defer { isBusy = false }
        do {
            let user = try await GIDSignIn.sharedInstance.restorePreviousSignIn()
            guard generation == request else { return }
            accept(user)
        } catch { /* Expired/revoked sessions remain signed out. */ }
    }

    func signIn() async {
        guard !isBusy else { return }
        guard configure() else {
            errorMessage = "Google sign-in is not configured in this build yet. Add your OAuth client ID in Config/Google.local.xcconfig (see GOOGLE_SETUP.md)."
            return
        }
        guard let presenter = activePresenter() else {
            errorMessage = "Could not open Google sign-in window right now. Please try again."
            return
        }
        isBusy = true
        errorMessage = nil
        defer { isBusy = false }
        do {
            let result = try await GIDSignIn.sharedInstance.signIn(withPresenting: presenter, hint: nil, additionalScopes: [readScope])
            guard hasAnyYouTubeScope(result.user) else {
                errorMessage = "Allow YouTube access to connect your liked music and playlists."
                GIDSignIn.sharedInstance.signOut()
                return
            }
            accept(result.user)
        } catch {
            if (error as NSError).code != GIDSignInError.canceled.rawValue { errorMessage = error.localizedDescription }
        }
    }

    /// Requests full YouTube write permission for users who signed in previously with read-only scope.
    func requestWriteAccess() async -> Bool {
        guard !isBusy, isSignedIn, let user = GIDSignIn.sharedInstance.currentUser else { return hasWriteScope }
        if user.grantedScopes?.contains(writeScope) == true {
            hasWriteScope = true
            return true
        }
        guard let presenter = activePresenter() else {
            errorMessage = "Could not open Google permissions window right now. Please try again."
            return false
        }
        isBusy = true
        errorMessage = nil
        defer { isBusy = false }
        do {
            let result = try await user.addScopes([writeScope], presenting: presenter)
            accept(result.user)
            return hasWriteScope
        } catch {
            if (error as NSError).code != GIDSignInError.canceled.rawValue {
                errorMessage = error.localizedDescription
            }
            return false
        }
    }

    func accessToken() async throws -> String? {
        guard isSignedIn else { return nil }
        let request = generation
        guard let user = GIDSignIn.sharedInstance.currentUser else { throw AuthError.expired }
        do {
            let refreshed = try await user.refreshTokensIfNeeded()
            guard generation == request, refreshed.userID == userID else { throw CancellationError() }
            guard hasAnyYouTubeScope(refreshed) else { throw AuthError.expired }
            hasWriteScope = refreshed.grantedScopes?.contains(writeScope) == true
            return refreshed.accessToken.tokenString
        } catch is CancellationError { throw CancellationError() }
        catch { throw AuthError.expired }
    }

    func signOut() {
        generation = UUID()
        GIDSignIn.sharedInstance.signOut()
        userID = nil
        displayName = ""
        hasWriteScope = false
        errorMessage = nil
    }

    func disconnect() async {
        guard !isBusy else { return }
        isBusy = true
        defer { isBusy = false }
        do { try await GIDSignIn.sharedInstance.disconnect(); signOut() }
        catch { errorMessage = "Could not disconnect Google. Please try again." }
    }

    private func activePresenter() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let orderedScenes = scenes.sorted { lhs, rhs in
            let lhsRank = lhs.activationState == .foregroundActive ? 0 : (lhs.activationState == .foregroundInactive ? 1 : 2)
            let rhsRank = rhs.activationState == .foregroundActive ? 0 : (rhs.activationState == .foregroundInactive ? 1 : 2)
            return lhsRank < rhsRank
        }
        for scene in orderedScenes {
            let window = scene.windows.first(where: \.isKeyWindow)
                ?? scene.windows.first(where: { !$0.isHidden && $0.rootViewController != nil })
                ?? scene.windows.first(where: { $0.rootViewController != nil })
            if var presenter = window?.rootViewController {
                while let presented = presenter.presentedViewController { presenter = presented }
                return presenter
            }
        }
        return nil
    }

    private func hasAnyYouTubeScope(_ user: GIDGoogleUser) -> Bool {
        let scopes = user.grantedScopes ?? []
        return scopes.contains(writeScope) || scopes.contains(readScope)
    }

    private func configure() -> Bool {
        guard let clientID = GoogleConfiguration.clientID else { return false }
        let expectedScheme = clientID.split(separator: ".").reversed().joined(separator: ".")
        let types = Bundle.main.object(forInfoDictionaryKey: "CFBundleURLTypes") as? [[String: Any]] ?? []
        guard types.contains(where: { ($0["CFBundleURLSchemes"] as? [String])?.contains(expectedScheme) == true }) else { return false }
        GIDSignIn.sharedInstance.configuration = GIDConfiguration(clientID: clientID)
        return true
    }

    private func accept(_ user: GIDGoogleUser) {
        guard hasAnyYouTubeScope(user) else { return }
        userID = user.userID
        displayName = user.profile?.givenName ?? "Listener"
        hasWriteScope = user.grantedScopes?.contains(writeScope) == true
    }

    enum AuthError: LocalizedError {
        case expired
        var errorDescription: String? { "Your Google session needs attention. Sign out and sign in again." }
    }
}
