import Foundation
import Testing
@testable import RouterCore

@Suite("DomainName — canonical form")
struct DomainNameCanonicalFormTests {
    @Test func keepsLowercaseASCIIAsIs() {
        #expect(DomainName("example.com")?.canonical == "example.com")
    }

    @Test func lowercasesUpperCase() {
        #expect(DomainName("Meet.Google.COM")?.canonical == "meet.google.com")
    }

    @Test func trimsSurroundingWhitespace() {
        #expect(DomainName("  example.com \n")?.canonical == "example.com")
    }

    @Test func removesOneTrailingDot() {
        #expect(DomainName("example.com.")?.canonical == "example.com")
    }

    @Test func encodesUnicodeAsPunycode() {
        #expect(DomainName("bücher.de")?.canonical == "xn--bcher-kva.de")
    }

    @Test func keepsPunycodeAsIs() {
        #expect(DomainName("xn--bcher-kva.de")?.canonical == "xn--bcher-kva.de")
    }

    @Test func encodesUpperCaseUnicodeToTheSameName() {
        #expect(DomainName("BÜCHER.DE")?.canonical == "xn--bcher-kva.de")
    }

    @Test func encodesUnicodeWithTrailingDot() {
        #expect(DomainName("bücher.de.")?.canonical == "xn--bcher-kva.de")
    }

    @Test func mapsFullwidthLettersToASCII() {
        #expect(DomainName("ｅｘａｍｐｌｅ.com")?.canonical == "example.com")
    }

    @Test func encodesSharpSAsPunycodeWithoutMappingToSS() {
        #expect(DomainName("straße.de")?.canonical == "xn--strae-oqa.de")
    }

    @Test func percentEncodedHostDecodedByURLGivesTheSameName() throws {
        // An incoming URL's host keeps the form it was written in; `host(percentEncoded: false)`
        // removes the percent-encoding but doesn't IDNA-encode it.
        let url = try #require(URL(string: "https://B%C3%BCcher.DE/path"))
        let host = try #require(url.host(percentEncoded: false))
        #expect(DomainName(host)?.canonical == "xn--bcher-kva.de")
    }

    @Test func unicodeURLHostGivesTheSameName() throws {
        let url = try #require(URL(string: "https://bücher.de/path"))
        let host = try #require(url.host(percentEncoded: false))
        #expect(DomainName(host)?.canonical == "xn--bcher-kva.de")
    }
}

@Suite("DomainName — validity")
struct DomainNameValidityTests {
    @Test(arguments: [
        "",
        "   ",
        ".",
        "..",
        "a..b",
        ".example.com",
        "example.com..",
        "*",
        "*.google.com",
        "exa mple.com",
        "example.com/path",
        "example.com:8080",
        "user@example.com",
        "example.com?q",
        "example.com#f",
        "b%C3%BCcher.de",
        "192.168.0.1",
        "10.0.0.1.",
        "::1",
        "[::1]",
        "-example.com",
        "example-.com",
        "example.-com",
        "under_score.com",
    ])
    func refuses(text: String) {
        #expect(DomainName(text) == nil)
    }

    @Test func refusesALabelLongerThan63() {
        #expect(DomainName(String(repeating: "a", count: 64) + ".com") == nil)
    }

    @Test func acceptsALabelOf63() {
        #expect(DomainName(String(repeating: "a", count: 63) + ".com") != nil)
    }

    @Test func refusesANameLongerThan253() {
        // 4 labels of 63 + 3 dots = 255
        let name = Array(repeating: String(repeating: "a", count: 63), count: 4).joined(separator: ".")
        #expect(DomainName(name) == nil)
    }

    @Test func acceptsANameOf253() {
        // 3 labels of 63 + 1 label of 61 + 3 dots = 253
        let labels = Array(repeating: String(repeating: "a", count: 63), count: 3) + [String(repeating: "a", count: 61)]
        #expect(DomainName(labels.joined(separator: "."))?.canonical.count == 253)
    }

    @Test func acceptsANameOf253WithATrailingDot() {
        let labels = Array(repeating: String(repeating: "a", count: 63), count: 3) + [String(repeating: "a", count: 61)]
        #expect(DomainName(labels.joined(separator: ".") + ".") != nil)
    }

    @Test(arguments: ["localhost", "com", "intranet"])
    func acceptsSingleLabelNames(text: String) {
        #expect(DomainName(text)?.canonical == text)
    }

    @Test(arguments: ["a.b", "a-b.example", "x1.example", "123.example", "example.c0m", "xn--wgv71a.jp"])
    func acceptsValidNames(text: String) {
        #expect(DomainName(text)?.canonical == text)
    }
}

@Suite("DomainName — covers")
struct DomainNameCoversTests {
    private func covers(_ rule: String, _ host: String) throws -> Bool {
        let rule = try #require(DomainName(rule))
        let host = try #require(DomainName(host))
        return rule.covers(host)
    }

    @Test func coversTheSameName() throws {
        #expect(try covers("google.com", "google.com"))
    }

    @Test func coversASubdomain() throws {
        #expect(try covers("google.com", "meet.google.com"))
    }

    @Test func coversADeepSubdomain() throws {
        #expect(try covers("google.com", "a.b.meet.google.com"))
    }

    @Test func doesNotCoverANameEndingWithTheSameTextOffALabelBoundary() throws {
        #expect(try !covers("google.com", "notgoogle.com"))
    }

    @Test func doesNotCoverTheParent() throws {
        #expect(try !covers("meet.google.com", "google.com"))
    }

    @Test func doesNotCoverASibling() throws {
        #expect(try !covers("meet.google.com", "docs.google.com"))
    }

    @Test func comparesCanonicalForms() throws {
        #expect(try covers("Bücher.DE.", "shop.xn--bcher-kva.de"))
    }

    @Test func singleLabelRuleCoversItsSubdomains() throws {
        #expect(try covers("localhost", "app.localhost"))
    }
}
