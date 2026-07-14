import Foundation
import Supabase

#if DEBUG
/// DEBUG-only dev credentials sourced from the launch environment (never the
/// bundle — BAK-203: anything in Info.plist ships in plaintext in every build).
/// Set DEV_USER_EMAIL / DEV_USER_PASSWORD on the Pulse scheme's Run action
/// (Edit Scheme… → Run → Arguments → Environment Variables) to auto-sign-in
/// during development.
struct DevCredentials {
    let email: String
    let password: String

    init?(environment: [String: String]) {
        guard let email = environment["DEV_USER_EMAIL"], !email.isEmpty,
              let password = environment["DEV_USER_PASSWORD"], !password.isEmpty
        else { return nil }
        self.email = email
        self.password = password
    }
}
#endif

/// Restores an existing Supabase session at launch so RLS sees `auth.uid()`.
/// In DEBUG builds it can additionally sign in the dev user from launch-
/// environment credentials; in Release it never signs in on its own — with no
/// stored session the app runs signed out until real onboarding lands (BAK-8).
actor AuthGateway {
    private let client: SupabaseClient

    init(client: SupabaseClient) {
        self.client = client
    }

    /// Idempotent. Returns the signed-in user id, or nil when signed out (no
    /// stored session and no DEBUG dev credentials). Callers must tolerate the
    /// signed-out state; repository calls fail with auth errors until sign-in.
    @discardableResult
    func ensureSignedIn() async throws -> UUID? {
        if let session = try? await client.auth.session {
            return session.user.id
        }
        #if DEBUG
        if let dev = DevCredentials(environment: ProcessInfo.processInfo.environment) {
            let session = try await client.auth.signIn(email: dev.email, password: dev.password)
            return session.user.id
        }
        #endif
        return nil
    }
}
