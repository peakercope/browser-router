import Foundation
import Testing
@testable import BrowserSupport
import RouterCore

private let routerID = "com.peakercope.BrowserRouter"

@Suite("BrowserChoices")
struct BrowserChoicesTests {
    private let safari = Browser(name: "Safari", bundleIdentifier: "com.apple.Safari",
                                 applicationURL: URL(fileURLWithPath: "/Applications/Safari.app"))
    private let edge = Browser(name: "Microsoft Edge", bundleIdentifier: "com.microsoft.edgemac",
                               applicationURL: URL(fileURLWithPath: "/Applications/Microsoft Edge.app"))

    @Test func installedCurrentValueAddsNoExtraRow() {
        let options = BrowserChoices.options(
            browsers: [edge, safari], current: "COM.APPLE.SAFARI", catalog: FakeCatalog(), routerBundleIdentifier: routerID)
        #expect(options.map(\.bundleIdentifier) == ["com.microsoft.edgemac", "com.apple.Safari"])
        #expect(options.map(\.title) == ["Microsoft Edge", "Safari"])
        #expect(options.allSatisfy { $0.warning == nil })
    }

    @Test func notInstalledCurrentValueGetsWarningRow() {
        let options = BrowserChoices.options(
            browsers: [safari], current: "com.example.gone", catalog: FakeCatalog(), routerBundleIdentifier: routerID)
        #expect(options.count == 2)
        #expect(options[1].bundleIdentifier == "com.example.gone")
        #expect(options[1].title == "⚠ com.example.gone (not installed)")
        #expect(options[1].warning != nil)
    }

    @Test func installedNonBrowserCurrentValueShowsItsName() {
        var catalog = FakeCatalog()
        catalog.install("com.example.reader", name: "Reader", at: "/Applications/Reader.app", schemes: [])
        let options = BrowserChoices.options(
            browsers: [safari], current: "com.example.reader", catalog: catalog, routerBundleIdentifier: routerID)
        #expect(options.map(\.title) == ["Safari", "Reader"])
        #expect(options[1].warning == nil)
    }

    @Test func routerIsNeverOfferedAsANormalChoice() {
        let router = Browser(name: "Browser Router", bundleIdentifier: routerID,
                             applicationURL: URL(fileURLWithPath: "/Users/x/Applications/Browser Router.app"))
        let options = BrowserChoices.options(
            browsers: [router, safari], current: "com.apple.Safari", catalog: FakeCatalog(), routerBundleIdentifier: routerID)
        #expect(options.map(\.bundleIdentifier) == ["com.apple.Safari"])
    }

    @Test func routerAsCurrentValueIsShownOnlyAsAWarning() {
        let options = BrowserChoices.options(
            browsers: [safari], current: routerID, catalog: FakeCatalog(), routerBundleIdentifier: routerID)
        #expect(options.count == 2)
        #expect(options[1].warning != nil)
    }

    @Test func emptyCurrentValueAddsNoRow() {
        let options = BrowserChoices.options(
            browsers: [safari], current: "  ", catalog: FakeCatalog(), routerBundleIdentifier: routerID)
        #expect(options.map(\.bundleIdentifier) == ["com.apple.Safari"])
    }
}
