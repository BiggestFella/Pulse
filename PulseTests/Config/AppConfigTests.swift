import XCTest
@testable import Pulse

final class AppConfigTests: XCTestCase {
    func testParsesValuesFromDictionary() throws {
        let cfg = try AppConfig(info: [
            "SUPABASE_URL": "https://x.supabase.co",
            "SUPABASE_ANON_KEY": "anon",
        ])
        XCTAssertEqual(cfg.supabaseURL.absoluteString, "https://x.supabase.co")
        XCTAssertEqual(cfg.anonKey, "anon")
    }

    func testThrowsOnMissingKey() {
        XCTAssertThrowsError(try AppConfig(info: ["SUPABASE_URL": "https://x.supabase.co"]))
    }

    // BAK-203: dev credentials must never be required from the bundle — their
    // presence in Info.plist shipped them in plaintext in every build. Parsing
    // must succeed with only the Supabase keys present.
    func testParsesWithoutDevCredentialKeys() {
        XCTAssertNoThrow(try AppConfig(info: [
            "SUPABASE_URL": "https://x.supabase.co",
            "SUPABASE_ANON_KEY": "anon",
        ]))
    }
}

#if DEBUG
// BAK-203: DEBUG auto-sign-in sources credentials from the launch environment
// (per-scheme env vars), never the bundle. `DevCredentials` only exists in
// DEBUG builds, so these tests are gated with it.
final class DevCredentialsTests: XCTestCase {
    func testParsesFromEnvironment() throws {
        let creds = DevCredentials(environment: [
            "DEV_USER_EMAIL": "dev@pulse.app",
            "DEV_USER_PASSWORD": "pw",
        ])
        XCTAssertEqual(creds?.email, "dev@pulse.app")
        XCTAssertEqual(creds?.password, "pw")
    }

    func testNilWhenEitherValueMissingOrEmpty() {
        XCTAssertNil(DevCredentials(environment: [:]))
        XCTAssertNil(DevCredentials(environment: ["DEV_USER_EMAIL": "dev@pulse.app"]))
        XCTAssertNil(DevCredentials(environment: ["DEV_USER_PASSWORD": "pw"]))
        XCTAssertNil(DevCredentials(environment: [
            "DEV_USER_EMAIL": "", "DEV_USER_PASSWORD": "pw",
        ]))
        XCTAssertNil(DevCredentials(environment: [
            "DEV_USER_EMAIL": "dev@pulse.app", "DEV_USER_PASSWORD": "",
        ]))
    }
}
#endif
