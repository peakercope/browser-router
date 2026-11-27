import Foundation
import ServiceManagement
import Testing
@testable import SettingsSupport

@Suite("LoginItemController")
struct LoginItemControllerTests {
    private let home = URL(fileURLWithPath: "/Users/x")

    @Test(arguments: [
        ("/Users/x/Applications/Browser Router.app", true),
        ("/Applications/Browser Router.app", true),
        ("/Users/x/Projects/browser-router/build/Browser Router.app", false),
        ("/Users/x/ApplicationsBackup/Browser Router.app", false),
        ("/Users/x/Downloads/Browser Router.app", false),
    ])
    func installedLocationCheck(path: String, expected: Bool) {
        #expect(LoginItemController.isInstalledLocation(URL(fileURLWithPath: path), home: home) == expected)
    }

    @Test func statusMapping() {
        #expect(LoginItemController.map(.enabled) == .enabled)
        #expect(LoginItemController.map(.notRegistered) == .disabled)
        #expect(LoginItemController.map(.requiresApproval) == .requiresApproval)
    }

    /// macOS reports `.notFound` for an app it has never registered. The toggle must stay
    /// usable, because `register()` is the only way out of that state.
    @Test func neverRegisteredAppIsOffAndCanBeTurnedOn() {
        #expect(LoginItemController.map(.notFound) == .disabled)
    }

    @Test func notInstalledCopyIsUnavailableAndNeverRegisters() {
        let controller = LoginItemController(
            bundleURL: URL(fileURLWithPath: "/Users/x/Projects/browser-router/build/Browser Router.app"), home: home)
        #expect(controller.status() == .unavailable("Install with scripts/install.sh to enable"))
        #expect(throws: LoginItemError.self) { try controller.setEnabled(true) }
    }
}
