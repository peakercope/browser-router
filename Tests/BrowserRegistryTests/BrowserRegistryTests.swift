import Foundation
import Testing
@testable import BrowserSupport
import RouterCore

/// In-memory LaunchServices: which apps claim which schemes, and where each bundle ID lives.
struct FakeCatalog: ApplicationCatalog {
    var handlers: [String: [URL]] = [:]          // scheme → app URLs
    var preferred: [String: URL] = [:]           // bundle ID → app URL
    var bundles: [URL: ApplicationBundleInfo] = [:]

    func applicationURLs(toOpen url: URL) -> [URL] { handlers[url.scheme ?? ""] ?? [] }
    func preferredApplicationURL(forBundleIdentifier id: String) -> URL? { preferred[id] }
    func bundleInfo(at applicationURL: URL) -> ApplicationBundleInfo? { bundles[applicationURL] }

    mutating func install(_ id: String?, name: String, at path: String, schemes: [String] = ["http", "https"],
                          preferred isPreferred: Bool = true) {
        let url = URL(fileURLWithPath: path)
        bundles[url] = ApplicationBundleInfo(bundleIdentifier: id, name: name)
        for scheme in schemes { handlers[scheme, default: []].append(url) }
        if let id, isPreferred { preferred[id] = url }
    }
}

private let routerID = "com.peakercope.BrowserRouter"

@Suite("BrowserRegistry")
struct BrowserRegistryTests {
    @Test func discoversBrowsersSortedByName() {
        var catalog = FakeCatalog()
        catalog.install("com.microsoft.edgemac", name: "Microsoft Edge", at: "/Applications/Microsoft Edge.app")
        catalog.install("com.apple.Safari", name: "Safari", at: "/Applications/Safari.app")
        catalog.install("com.google.Chrome", name: "Google Chrome", at: "/Applications/Google Chrome.app")

        let browsers = BrowserRegistry(catalog: catalog, ownBundleIdentifier: routerID).discoverBrowsers()
        #expect(browsers.map(\.name) == ["Google Chrome", "Microsoft Edge", "Safari"])
        #expect(browsers.first?.bundleIdentifier == "com.google.Chrome")
        #expect(browsers.first?.applicationURL.path == "/Applications/Google Chrome.app")
    }

    @Test func unionOfHTTPAndHTTPSHandlers() {
        var catalog = FakeCatalog()
        catalog.install("only.http", name: "HTTP Only", at: "/Applications/H.app", schemes: ["http"])
        catalog.install("only.https", name: "HTTPS Only", at: "/Applications/S.app", schemes: ["https"])
        let ids = BrowserRegistry(catalog: catalog, ownBundleIdentifier: routerID).discoverBrowsers().map(\.bundleIdentifier)
        #expect(Set(ids) == ["only.http", "only.https"])
    }

    @Test func duplicateBundleIDsAreDedupedPreferringLaunchServicesChoice() {
        var catalog = FakeCatalog()
        catalog.install("com.google.Chrome", name: "Google Chrome", at: "/Users/x/Downloads/Google Chrome.app", preferred: false)
        catalog.install("com.google.Chrome", name: "Google Chrome", at: "/Applications/Google Chrome.app")

        let browsers = BrowserRegistry(catalog: catalog, ownBundleIdentifier: routerID).discoverBrowsers()
        #expect(browsers.count == 1)
        #expect(browsers[0].applicationURL.path == "/Applications/Google Chrome.app")
    }

    @Test func duplicatesWithoutPreferredURLKeepFirstSeen() {
        var catalog = FakeCatalog()
        catalog.install("x.y", name: "X", at: "/A/X.app", preferred: false)
        catalog.install("x.y", name: "X", at: "/B/X.app", preferred: false)
        let browsers = BrowserRegistry(catalog: catalog, ownBundleIdentifier: routerID).discoverBrowsers()
        #expect(browsers.map(\.applicationURL.path) == ["/A/X.app"])
    }

    @Test func ownBundleIsExcluded() {
        var catalog = FakeCatalog()
        catalog.install(routerID, name: "Browser Router", at: "/Users/x/Applications/Browser Router.app")
        catalog.install("com.apple.Safari", name: "Safari", at: "/Applications/Safari.app")
        let ids = BrowserRegistry(catalog: catalog, ownBundleIdentifier: routerID).discoverBrowsers().map(\.bundleIdentifier)
        #expect(ids == ["com.apple.Safari"])
    }

    @Test func bundleWithoutIdentifierIsIgnored() {
        var catalog = FakeCatalog()
        catalog.install(nil, name: "Mystery", at: "/Applications/Mystery.app")
        catalog.install("com.apple.Safari", name: "Safari", at: "/Applications/Safari.app")
        #expect(BrowserRegistry(catalog: catalog, ownBundleIdentifier: routerID).discoverBrowsers().map(\.name) == ["Safari"])
    }

    @Test func unreadableBundleIsIgnored() {
        var catalog = FakeCatalog()
        catalog.handlers["https"] = [URL(fileURLWithPath: "/Applications/Gone.app")]
        #expect(BrowserRegistry(catalog: catalog, ownBundleIdentifier: routerID).discoverBrowsers().isEmpty)
    }

    @Test func installedApplicationIsAvailable() {
        var catalog = FakeCatalog()
        catalog.install("com.microsoft.edgemac", name: "Microsoft Edge", at: "/Applications/Microsoft Edge.app")
        #expect(BrowserRegistry(catalog: catalog, ownBundleIdentifier: routerID).isInstalled(bundleIdentifier: "com.microsoft.edgemac"))
    }

    @Test func missingApplicationIsNotInstalled() {
        let registry = BrowserRegistry(catalog: FakeCatalog(), ownBundleIdentifier: routerID)
        #expect(!registry.isInstalled(bundleIdentifier: "com.microsoft.edgemac"))
    }

    @Test(arguments: ["", "   ", "\n"])
    func invalidIdentifierIsNotInstalled(identifier: String) {
        var catalog = FakeCatalog()
        catalog.preferred[identifier] = URL(fileURLWithPath: "/Applications/Weird.app")
        #expect(!BrowserRegistry(catalog: catalog, ownBundleIdentifier: routerID).isInstalled(bundleIdentifier: identifier))
    }

    @Test func anyInstalledAppCountsNotOnlyDiscoveredBrowsers() {
        // A rule target can be any installed app by bundle ID.
        var catalog = FakeCatalog()
        catalog.install("com.example.CustomBrowser", name: "Custom", at: "/Applications/Custom.app", schemes: [])
        #expect(BrowserRegistry(catalog: catalog, ownBundleIdentifier: routerID).isInstalled(bundleIdentifier: "com.example.CustomBrowser"))
    }

    @Test func displayNameComesFromBundleOrIsNil() {
        var catalog = FakeCatalog()
        catalog.install("com.microsoft.edgemac", name: "Microsoft Edge", at: "/Applications/Microsoft Edge.app")
        let registry = BrowserRegistry(catalog: catalog, ownBundleIdentifier: routerID)
        #expect(registry.displayName(forBundleIdentifier: "com.microsoft.edgemac") == "Microsoft Edge")
        #expect(registry.displayName(forBundleIdentifier: "com.example.missing") == nil)
    }
}

@Suite("LiveApplicationCatalog — bundle names")
struct LiveApplicationCatalogTests {
    private func makeBundle(plist: [String: String]) throws -> URL {
        let app = FileManager.default.temporaryDirectory
            .appendingPathComponent("CatalogTest-\(UUID().uuidString)/Fake Browser.app", isDirectory: true)
        let contents = app.appendingPathComponent("Contents", isDirectory: true)
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try data.write(to: contents.appendingPathComponent("Info.plist"))
        return app
    }

    @Test func prefersDisplayName() throws {
        let app = try makeBundle(plist: ["CFBundleIdentifier": "t.a", "CFBundleDisplayName": "Display", "CFBundleName": "Name"])
        #expect(LiveApplicationCatalog().bundleInfo(at: app) == ApplicationBundleInfo(bundleIdentifier: "t.a", name: "Display"))
    }

    @Test func fallsBackToBundleName() throws {
        let app = try makeBundle(plist: ["CFBundleIdentifier": "t.b", "CFBundleName": "Name"])
        #expect(LiveApplicationCatalog().bundleInfo(at: app)?.name == "Name")
    }

    @Test func fallsBackToFileName() throws {
        let app = try makeBundle(plist: ["CFBundleIdentifier": "t.c"])
        #expect(LiveApplicationCatalog().bundleInfo(at: app)?.name == "Fake Browser")
    }

    @Test func missingIdentifierIsReportedAsNil() throws {
        let app = try makeBundle(plist: ["CFBundleName": "No ID"])
        #expect(LiveApplicationCatalog().bundleInfo(at: app)?.bundleIdentifier == nil)
    }
}

@Suite("BrowserLauncher refusals")
@MainActor
struct BrowserLauncherTests {
    @Test func refusesOwnBundleIdentifier() async {
        var catalog = FakeCatalog()
        catalog.install(routerID, name: "Browser Router", at: "/Users/x/Applications/Browser Router.app")
        let launcher = BrowserLauncher(catalog: catalog, ownBundleIdentifier: routerID)
        await #expect(throws: BrowserLaunchError.wouldLoop) {
            try await launcher.open([URL(string: "https://example.com")!], inBrowser: routerID)
        }
    }

    @Test func refusesOwnBundleIdentifierCaseInsensitively() async {
        let launcher = BrowserLauncher(catalog: FakeCatalog(), ownBundleIdentifier: routerID)
        await #expect(throws: BrowserLaunchError.wouldLoop) {
            try await launcher.open([URL(string: "https://example.com")!], inBrowser: routerID.uppercased())
        }
    }

    @Test func missingBrowserIsNotInstalledError() async {
        let launcher = BrowserLauncher(catalog: FakeCatalog(), ownBundleIdentifier: routerID)
        await #expect(throws: BrowserLaunchError.browserNotInstalled(bundleIdentifier: "com.example.not-installed")) {
            try await launcher.open([URL(string: "https://example.com")!], inBrowser: "com.example.not-installed")
        }
    }
}
