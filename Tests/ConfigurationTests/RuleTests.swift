import Foundation
import Testing
@testable import RouterCore

private func decodeRules(_ json: String) throws -> [Rule] {
    try JSONDecoder().decode([Rule].self, from: Data(json.utf8))
}

private func encodedKeys(_ rule: Rule) throws -> Set<String> {
    let data = try JSONEncoder().encode(rule)
    let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    return Set(object.keys)
}

private let slack = "com.tinyspeck.slackmacgap"
private let chrome = "com.google.Chrome"

@Suite("Rule — lenient decoding")
struct RuleDecodingTests {
    @Test func decodesEveryField() throws {
        let rules = try decodeRules(#"""
        [{"id": "8D3F4C1E-2B7A-4E7B-9C51-1F0A6B2E9D10", "sourceBundleIdentifier": "com.tinyspeck.slackmacgap",
          "domain": "github.com", "targetBrowserIdentifier": "com.google.Chrome", "isEnabled": false}]
        """#)
        #expect(rules == [Rule(
            id: UUID(uuidString: "8D3F4C1E-2B7A-4E7B-9C51-1F0A6B2E9D10")!, sourceBundleIdentifier: slack,
            domain: "github.com", targetBrowserIdentifier: chrome, isEnabled: false)])
    }

    @Test func missingIDGetsAFreshUUID() throws {
        let rules = try decodeRules(#"[{"domain": "a.com", "targetBrowserIdentifier": "b"}, {"domain": "c.com", "targetBrowserIdentifier": "d"}]"#)
        #expect(rules.count == 2)
        #expect(rules[0].id != rules[1].id)
    }

    @Test func missingIsEnabledDefaultsToTrue() throws {
        let rules = try decodeRules(#"[{"domain": "a.com", "targetBrowserIdentifier": "b"}]"#)
        #expect(rules[0].isEnabled)
    }

    @Test func missingTargetDecodesAsEmpty() throws {
        let rules = try decodeRules(#"[{"domain": "a.com"}]"#)
        #expect(rules[0].targetBrowserIdentifier.isEmpty)
    }

    @Test func missingConditionsMeanAny() throws {
        let rules = try decodeRules(#"""
        [{"domain": "a.com", "targetBrowserIdentifier": "b"},
         {"sourceBundleIdentifier": "c", "targetBrowserIdentifier": "d"},
         {"targetBrowserIdentifier": "e"}]
        """#)
        #expect(rules[0].sourceBundleIdentifier == nil)
        #expect(rules[0].domain == "a.com")
        #expect(rules[1].sourceBundleIdentifier == "c")
        #expect(rules[1].domain == nil)
        #expect(rules[2].sourceBundleIdentifier == nil)
        #expect(rules[2].domain == nil)
    }

    /// A present but empty condition is kept as entered, so it can be reported and never widens to Any.
    @Test func presentEmptyConditionsAreKeptAsEmpty() throws {
        let rules = try decodeRules(#"[{"sourceBundleIdentifier": "", "domain": "", "targetBrowserIdentifier": "b"}]"#)
        #expect(rules[0].sourceBundleIdentifier == "")
        #expect(rules[0].domain == "")
    }

    /// Not covered by the spec: `null` reads like a missing key, as `decodeIfPresent` does for every optional.
    @Test func nullConditionsMeanAny() throws {
        let rules = try decodeRules(#"[{"sourceBundleIdentifier": null, "domain": null, "targetBrowserIdentifier": "b"}]"#)
        #expect(rules[0].sourceBundleIdentifier == nil)
        #expect(rules[0].domain == nil)
    }

    @Test func conditionsAreKeptAsEntered() throws {
        let rules = try decodeRules(#"[{"sourceBundleIdentifier": "Com.TinySpeck.SlackMacGap", "domain": "Bücher.DE.", "targetBrowserIdentifier": "b"}]"#)
        #expect(rules[0].sourceBundleIdentifier == "Com.TinySpeck.SlackMacGap")
        #expect(rules[0].domain == "Bücher.DE.")
    }

    @Test func wrongTypeIsAnError() {
        #expect(throws: DecodingError.self) { try decodeRules(#"[{"domain": 5, "targetBrowserIdentifier": "b"}]"#) }
        #expect(throws: DecodingError.self) { try decodeRules(#"[{"sourceBundleIdentifier": true, "targetBrowserIdentifier": "b"}]"#) }
    }
}

@Suite("Rule — encoding")
struct RuleEncodingTests {
    @Test func anyConditionsAreLeftOut() throws {
        #expect(try encodedKeys(Rule(domain: "a.com", targetBrowserIdentifier: chrome))
            == ["id", "domain", "targetBrowserIdentifier", "isEnabled"])
        #expect(try encodedKeys(Rule(sourceBundleIdentifier: slack, targetBrowserIdentifier: chrome))
            == ["id", "sourceBundleIdentifier", "targetBrowserIdentifier", "isEnabled"])
        #expect(try encodedKeys(Rule(sourceBundleIdentifier: slack, domain: "a.com", targetBrowserIdentifier: chrome))
            == ["id", "sourceBundleIdentifier", "domain", "targetBrowserIdentifier", "isEnabled"])
    }

    @Test func emptyConditionsAreWritten() throws {
        #expect(try encodedKeys(Rule(sourceBundleIdentifier: "", domain: "", targetBrowserIdentifier: chrome))
            == ["id", "sourceBundleIdentifier", "domain", "targetBrowserIdentifier", "isEnabled"])
    }

    @Test(arguments: [
        Rule(sourceBundleIdentifier: slack, domain: "github.com", targetBrowserIdentifier: chrome, isEnabled: false),
        Rule(domain: "Bücher.DE.", targetBrowserIdentifier: chrome),
        Rule(sourceBundleIdentifier: slack, targetBrowserIdentifier: chrome),
        Rule(sourceBundleIdentifier: "", domain: "", targetBrowserIdentifier: ""),
    ])
    func roundTrips(rule: Rule) throws {
        let decoded = try JSONDecoder().decode(Rule.self, from: JSONEncoder().encode(rule))
        #expect(decoded == rule)
    }
}

@Suite("Rule — conditions")
struct RuleConditionTests {
    @Test func appMatchIsCaseInsensitive() {
        let rule = Rule(sourceBundleIdentifier: "Com.TinySpeck.SlackMacGap", targetBrowserIdentifier: chrome)
        #expect(rule.matches(sourceBundleIdentifier: slack))
        #expect(rule.matches(sourceBundleIdentifier: "COM.TINYSPECK.SLACKMACGAP"))
        #expect(!rule.matches(sourceBundleIdentifier: "com.apple.mail"))
    }

    /// The helper answers "does this rule name that app?". Any app and an empty app name none.
    @Test func anyOrEmptyAppNamesNoApp() {
        #expect(!Rule(domain: "a.com", targetBrowserIdentifier: chrome).matches(sourceBundleIdentifier: slack))
        #expect(!Rule(sourceBundleIdentifier: "", targetBrowserIdentifier: chrome).matches(sourceBundleIdentifier: ""))
    }

    @Test func siteIsComparedInCanonicalForm() {
        let rule = Rule(domain: " Bücher.DE. ", targetBrowserIdentifier: chrome)
        #expect(rule.domainName == DomainName("xn--bcher-kva.de"))
        #expect(rule.domainName?.canonical == "xn--bcher-kva.de")
    }

    @Test(arguments: [nil, "", "   ", "a/b.com", "192.168.0.1", "*.example.com"] as [String?])
    func anyOrInvalidSiteHasNoDomainName(domain: String?) {
        #expect(Rule(domain: domain, targetBrowserIdentifier: chrome).domainName == nil)
    }
}
