import Foundation
import Testing
@testable import RouterCore

@Suite("IncomingURL — web URLs (GURL)")
struct IncomingWebURLTests {
    @Test func acceptsHTTP() throws {
        let url = try IncomingURL.validateWebURL("http://example.com").get()
        #expect(url.host() == "example.com")
    }

    @Test func acceptsHTTPS() throws {
        let url = try IncomingURL.validateWebURL("https://example.com/path").get()
        #expect(url.scheme == "https")
    }

    @Test func acceptsUppercaseSchemeWithoutRewritingIt() throws {
        let url = try IncomingURL.validateWebURL("HTTPS://Example.com/x").get()
        #expect(url.scheme == "HTTPS")
    }

    @Test func preservesQueryAndFragmentExactly() throws {
        let raw = "https://example.com/p?a=1&b=%20x&a=2#frag/ment?x"
        #expect(try IncomingURL.validateWebURL(raw).get().absoluteString == raw)
    }

    @Test func acceptsUnicodePathAndHost() throws {
        let url = try IncomingURL.validateWebURL("https://bücher.example/straße?q=ü").get()
        #expect(url.host() != nil)
        // URL(string:) percent-encodes non-ASCII; decoding gives the original path back.
        #expect(url.path().removingPercentEncoding == "/straße")
    }

    @Test(arguments: [
        ("", IncomingURLError.empty),
        ("not a url", .unparseable),
        ("file:///etc/passwd", .unsupportedScheme("file")),
        ("javascript:alert(1)", .unsupportedScheme("javascript")),
        ("mailto:a@b.c", .unsupportedScheme("mailto")),
        ("https://", .missingHost),
        ("https:///path-only", .missingHost),
    ])
    func rejectsInvalid(raw: String, expected: IncomingURLError) {
        #expect(IncomingURL.validateWebURL(raw) == .failure(expected))
    }

    @Test func rejectsNil() {
        #expect(IncomingURL.validateWebURL(nil) == .failure(.empty))
    }

    @Test func rejectionReasonRevealsSchemeOnly() {
        let error = IncomingURLError.unsupportedScheme("javascript")
        #expect(error.redactedDescription == "Unsupported scheme: javascript")
        #expect(IncomingURLError.missingHost.redactedDescription == "URL has no host")
    }
}

@Suite("IncomingURL — HTML files (odoc)")
struct IncomingHTMLFileTests {
    private func makeTempFile(named name: String, contents: String = "<html></html>") throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("IncomingHTMLFileTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let file = dir.appendingPathComponent(name)
        try Data(contents.utf8).write(to: file)
        return file
    }

    @Test func acceptsHTMLFile() throws {
        let file = try makeTempFile(named: "page.html")
        #expect(try IncomingURL.validateHTMLFile(file.absoluteString).get() == file)
    }

    @Test func acceptsXHTMLFile() throws {
        let file = try makeTempFile(named: "page.xhtml")
        #expect(throws: Never.self) { try IncomingURL.validateHTMLFile(file.absoluteString).get() }
    }

    @Test func rejectsNonHTMLFile() throws {
        let file = try makeTempFile(named: "notes.txt")
        #expect(IncomingURL.validateHTMLFile(file.absoluteString) == .failure(.notHTML))
    }

    @Test func rejectsNonexistentFile() {
        let missing = URL(fileURLWithPath: "/nonexistent-\(UUID().uuidString)/page.html")
        #expect(IncomingURL.validateHTMLFile(missing.absoluteString) == .failure(.fileNotFound))
    }

    @Test func rejectsDirectoryNamedLikeHTML() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("dir-\(UUID().uuidString).html", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        #expect(IncomingURL.validateHTMLFile(dir.absoluteString) == .failure(.fileNotFound))
    }

    @Test func rejectsWebURLAsFile() {
        #expect(IncomingURL.validateHTMLFile("https://example.com/a.html") == .failure(.unsupportedScheme("https")))
    }
}

@Suite("IncomingURL — redaction")
struct IncomingURLRedactionTests {
    @Test func webURLShowsSchemeAndHostOnly() throws {
        let url = try IncomingURL.validateWebURL(
            "https://user:pw@example.com:8443/secret/path?token=SECRET#access_token=SECRET").get()
        #expect(IncomingURL.redacted(url) == "https://example.com")
    }

    @Test func schemeIsLowercasedInRedaction() throws {
        let url = try IncomingURL.validateWebURL("HTTP://Example.com/x").get()
        #expect(IncomingURL.redacted(url) == "http://example.com")
    }

    @Test func hostOnlyHelper() throws {
        let url = try IncomingURL.validateWebURL("https://github.com/org/repo?x=1").get()
        #expect(IncomingURL.redactedHost(url) == "github.com")
    }

    @Test func fileURLShowsExtensionOnly() {
        let url = URL(fileURLWithPath: "/Users/someone/Private Folder/report.html")
        #expect(IncomingURL.redacted(url) == "file://…/*.html")
        #expect(!IncomingURL.redacted(url).contains("someone"))
        #expect(IncomingURL.redactedHost(url) == "local file (.html)")
    }
}
