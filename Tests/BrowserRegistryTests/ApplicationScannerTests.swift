import Foundation
import Testing
@testable import BrowserSupport
import RouterCore

private let routerID = "com.peakercope.BrowserRouter"

/// Builds a scanner over an in-memory file system and process list.
private struct ScannerFixture {
    var catalog = FakeCatalog()
    var listing: [String: [String]] = [:]       // directory path → entry names
    var running: [InstalledApplication] = []
    var directories = ["/Applications", "/Applications/Utilities", "/Users/x/Applications"]

    mutating func app(_ id: String?, _ name: String, in directory: String, file: String? = nil) {
        let fileName = file ?? "\(name).app"
        listing[directory, default: []].append(fileName)
        catalog.install(id, name: name, at: "\(directory)/\(fileName)", schemes: [])
    }

    func scanner() -> ApplicationScanner {
        let listing = listing
        let running = running
        return ApplicationScanner(
            catalog: catalog,
            directories: directories.map { URL(fileURLWithPath: $0, isDirectory: true) },
            fileLister: { directory in
                (listing[directory.path] ?? []).map { directory.appendingPathComponent($0) }
            },
            runningApplications: { running },
            ownBundleIdentifier: routerID)
    }
}

@Suite("ApplicationScanner")
struct ApplicationScannerTests {
    @Test func listsAppsFromAllDirectoriesSortedByName() async {
        var fixture = ScannerFixture()
        fixture.app("com.tinyspeck.slackmacgap", "Slack", in: "/Applications")
        fixture.app("com.apple.Terminal", "Terminal", in: "/Applications/Utilities")
        fixture.app("com.microsoft.VSCode", "Visual Studio Code", in: "/Users/x/Applications")
        fixture.app("ru.keepcoder.Telegram", "telegram", in: "/Applications")

        let apps = await fixture.scanner().scan()
        #expect(apps.map(\.name) == ["Slack", "telegram", "Terminal", "Visual Studio Code"])
        #expect(apps.first?.url.path == "/Applications/Slack.app")
        #expect(apps.allSatisfy { !$0.isRunning })
    }

    @Test func onlyAppBundlesAreConsidered() async {
        var fixture = ScannerFixture()
        fixture.app("com.example.app", "Example", in: "/Applications")
        fixture.listing["/Applications", default: []] += ["README.txt", "Folder"]
        let apps = await fixture.scanner().scan()
        #expect(apps.map(\.bundleIdentifier) == ["com.example.app"])
    }

    @Test func duplicatesAcrossDirectoriesAreDedupedFirstDirectoryWins() async {
        var fixture = ScannerFixture()
        fixture.app("com.example.App", "Example", in: "/Applications")
        fixture.app("COM.EXAMPLE.APP", "Example Copy", in: "/Users/x/Applications")
        let apps = await fixture.scanner().scan()
        #expect(apps.count == 1)
        #expect(apps[0].url.path == "/Applications/Example.app")
    }

    @Test func routerIsExcluded() async {
        var fixture = ScannerFixture()
        fixture.app(routerID, "Browser Router", in: "/Users/x/Applications")
        fixture.app("com.example.app", "Example", in: "/Applications")
        fixture.running = [InstalledApplication(
            bundleIdentifier: routerID, name: "Browser Router",
            url: URL(fileURLWithPath: "/Users/x/Applications/Browser Router.app"), isRunning: true)]
        let apps = await fixture.scanner().scan()
        #expect(apps.map(\.bundleIdentifier) == ["com.example.app"])
    }

    @Test func bundlesWithoutIdentifierOrUnreadableAreSkipped() async {
        var fixture = ScannerFixture()
        fixture.app(nil, "No ID", in: "/Applications")
        fixture.listing["/Applications", default: []].append("Broken.app")  // no Info.plist
        fixture.app("com.example.app", "Example", in: "/Applications")
        let apps = await fixture.scanner().scan()
        #expect(apps.map(\.bundleIdentifier) == ["com.example.app"])
    }

    @Test func runningAppsAreFlaggedAndRunningOnlyAppsAdded() async {
        var fixture = ScannerFixture()
        fixture.app("com.tinyspeck.slackmacgap", "Slack", in: "/Applications")
        fixture.app("com.example.idle", "Idle", in: "/Applications")
        fixture.running = [
            InstalledApplication(bundleIdentifier: "COM.TINYSPECK.SLACKMACGAP", name: "Slack",
                                 url: URL(fileURLWithPath: "/Applications/Slack.app"), isRunning: true),
            InstalledApplication(bundleIdentifier: "com.example.downloaded", name: "Downloaded",
                                 url: URL(fileURLWithPath: "/Users/x/Downloads/Downloaded.app"), isRunning: true),
        ]
        let apps = await fixture.scanner().scan()

        #expect(apps.map(\.name) == ["Downloaded", "Idle", "Slack"])
        #expect(apps.map(\.isRunning) == [true, false, true])
        #expect(apps[2].bundleIdentifier == "com.tinyspeck.slackmacgap")  // installed copy's ID kept
        #expect(apps[0].url.path == "/Users/x/Downloads/Downloaded.app")
    }

    @Test func emptyOrMissingDirectoriesYieldNothing() async {
        let fixture = ScannerFixture()
        #expect(await fixture.scanner().scan().isEmpty)
    }

    @Test func identifierIsCaseInsensitive() {
        let app = InstalledApplication(bundleIdentifier: "Com.Example", name: "E", url: URL(fileURLWithPath: "/E.app"),
                                       isRunning: false)
        #expect(app.id == "com.example")
    }

    @Test func defaultDirectoriesFollowE4Order() {
        let paths = ApplicationScanner.defaultDirectories(home: URL(fileURLWithPath: "/Users/x")).map(\.path)
        #expect(paths == [
            "/Applications", "/Applications/Utilities", "/Users/x/Applications",
            "/System/Applications", "/System/Applications/Utilities",
        ])
    }
}
