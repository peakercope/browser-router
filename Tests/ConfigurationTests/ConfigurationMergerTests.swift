import Foundation
import Testing
@testable import RouterCore

@Suite("ConfigurationMerger")
struct ConfigurationMergerTests {
    private let idA = UUID(uuidString: "6F1C2D4E-1111-4222-8333-944455556666")!
    private let idB = UUID(uuidString: "0A0B0C0D-2222-4333-8444-555566667777")!

    @Test func unknownTopLevelKeysAreKept() {
        let raw: [String: Any] = ["schemaVersion": 1, "note": "keep me", "futureFlag": ["x": 1]]
        let merged = ConfigurationMerger.merge(AppConfiguration(routingEnabled: false), into: raw)

        #expect(merged["note"] as? String == "keep me")
        #expect((merged["futureFlag"] as? [String: Any])?["x"] as? Int == 1)
        #expect(merged["routingEnabled"] as? Bool == false)
    }

    @Test func knownTopLevelKeysAreOverwrittenFromTypedConfiguration() {
        let raw: [String: Any] = [
            "schemaVersion": 1, "routingEnabled": true, "fallbackBrowserIdentifier": "old",
            "matchAncestorApplications": false, "showNotificationsOnRoutingErrors": true, "rules": [],
        ]
        let config = AppConfiguration(
            routingEnabled: false, fallbackBrowserIdentifier: "com.google.Chrome", matchAncestorApplications: true,
            showNotificationsOnRoutingErrors: false)
        let merged = ConfigurationMerger.merge(config, into: raw)

        #expect(merged["schemaVersion"] as? Int == 2)  // the typed configuration's, over the raw 1
        #expect(merged["routingEnabled"] as? Bool == false)
        #expect(merged["fallbackBrowserIdentifier"] as? String == "com.google.Chrome")
        #expect(merged["matchAncestorApplications"] as? Bool == true)
        #expect(merged["showNotificationsOnRoutingErrors"] as? Bool == false)
        #expect((merged["rules"] as? [Any])?.isEmpty == true)
    }

    @Test func unknownPerRuleKeysAreKeptMatchedById() {
        let raw: [String: Any] = ["rules": [
            ["id": idB.uuidString, "sourceBundleIdentifier": "b", "targetBrowserIdentifier": "t", "comment": "B"],
            ["id": idA.uuidString.lowercased(), "sourceBundleIdentifier": "a", "targetBrowserIdentifier": "t",
             "comment": "A"],
        ]]
        // Typed order differs from raw order: matching is by id, not position.
        let config = AppConfiguration(rules: [
            RoutingRule(id: idA, sourceBundleIdentifier: "a2", targetBrowserIdentifier: "t2", isEnabled: false),
            RoutingRule(id: idB, sourceBundleIdentifier: "b", targetBrowserIdentifier: "t"),
        ])
        let rules = ConfigurationMerger.merge(config, into: raw)["rules"] as? [[String: Any]] ?? []

        #expect(rules.count == 2)
        #expect(rules[0]["comment"] as? String == "A")
        #expect(rules[0]["id"] as? String == idA.uuidString)
        #expect(rules[0]["sourceBundleIdentifier"] as? String == "a2")
        #expect(rules[0]["targetBrowserIdentifier"] as? String == "t2")
        #expect(rules[0]["isEnabled"] as? Bool == false)
        #expect(rules[1]["comment"] as? String == "B")
    }

    @Test func unknownPerDomainRuleKeysAreKeptMatchedById() {
        let raw: [String: Any] = ["domainRules": [
            ["id": idB.uuidString, "domain": "b.com", "targetBrowserIdentifier": "t", "comment": "B"],
            ["id": idA.uuidString.lowercased(), "domain": "a.com", "targetBrowserIdentifier": "t", "comment": "A"],
        ]]
        // Typed order differs from raw order: matching is by id, not position.
        let config = AppConfiguration(domainRules: [
            DomainRule(id: idA, domain: "a2.com", targetBrowserIdentifier: "t2", isEnabled: false),
            DomainRule(id: idB, domain: "b.com", targetBrowserIdentifier: "t"),
        ])
        let domainRules = ConfigurationMerger.merge(config, into: raw)["domainRules"] as? [[String: Any]] ?? []

        #expect(domainRules.count == 2)
        #expect(domainRules[0]["comment"] as? String == "A")
        #expect(domainRules[0]["id"] as? String == idA.uuidString)
        #expect(domainRules[0]["domain"] as? String == "a2.com")
        #expect(domainRules[0]["targetBrowserIdentifier"] as? String == "t2")
        #expect(domainRules[0]["isEnabled"] as? Bool == false)
        #expect(domainRules[1]["comment"] as? String == "B")
    }

    @Test func removedDomainRuleAndItsKeysAreDropped() {
        let raw: [String: Any] = ["domainRules": [
            ["id": idA.uuidString, "domain": "a.com", "targetBrowserIdentifier": "t", "comment": "A"],
            ["id": idB.uuidString, "domain": "b.com", "targetBrowserIdentifier": "t", "comment": "B"],
        ]]
        let config = AppConfiguration(domainRules: [DomainRule(id: idB, domain: "b.com", targetBrowserIdentifier: "t")])
        let domainRules = ConfigurationMerger.merge(config, into: raw)["domainRules"] as? [[String: Any]] ?? []

        #expect(domainRules.count == 1)
        #expect(domainRules[0]["comment"] as? String == "B")
    }

    @Test func appRulesAndDomainRulesAreMatchedSeparately() {
        // Same id in both lists (possible only by hand-editing): neither takes the other's keys.
        let raw: [String: Any] = [
            "rules": [["id": idA.uuidString, "sourceBundleIdentifier": "a", "targetBrowserIdentifier": "t",
                       "comment": "app"]],
            "domainRules": [["id": idA.uuidString, "domain": "a.com", "targetBrowserIdentifier": "t",
                             "comment": "domain"]],
        ]
        let config = AppConfiguration(
            rules: [RoutingRule(id: idA, sourceBundleIdentifier: "a", targetBrowserIdentifier: "t")],
            domainRules: [DomainRule(id: idA, domain: "a.com", targetBrowserIdentifier: "t")])
        let merged = ConfigurationMerger.merge(config, into: raw)
        let rule = (merged["rules"] as? [[String: Any]])?.first
        let domainRule = (merged["domainRules"] as? [[String: Any]])?.first

        #expect(rule?["comment"] as? String == "app")
        #expect(rule?["domain"] == nil)
        #expect(domainRule?["comment"] as? String == "domain")
        #expect(domainRule?["sourceBundleIdentifier"] == nil)
    }

    @Test func removedRuleAndItsKeysAreDropped() {
        let raw: [String: Any] = ["rules": [
            ["id": idA.uuidString, "sourceBundleIdentifier": "a", "targetBrowserIdentifier": "t", "comment": "A"],
            ["id": idB.uuidString, "sourceBundleIdentifier": "b", "targetBrowserIdentifier": "t", "comment": "B"],
        ]]
        let config = AppConfiguration(rules: [RoutingRule(id: idB, sourceBundleIdentifier: "b", targetBrowserIdentifier: "t")])
        let rules = ConfigurationMerger.merge(config, into: raw)["rules"] as? [[String: Any]] ?? []

        #expect(rules.count == 1)
        #expect(rules[0]["comment"] as? String == "B")
    }

    @Test func newRuleHasOnlyKnownKeys() {
        let config = AppConfiguration(rules: [RoutingRule(id: idA, sourceBundleIdentifier: "a", targetBrowserIdentifier: "t")])
        let rules = ConfigurationMerger.merge(config, into: ["rules": []])["rules"] as? [[String: Any]] ?? []

        #expect(Set(rules[0].keys) == ["id", "sourceBundleIdentifier", "targetBrowserIdentifier", "isEnabled"])
    }

    @Test func nilRawProducesOnlyKnownKeys() {
        let merged = ConfigurationMerger.merge(.defaults, into: nil)
        #expect(Set(merged.keys) == [
            "schemaVersion", "routingEnabled", "fallbackBrowserIdentifier", "matchAncestorApplications",
            "showNotificationsOnRoutingErrors", "rules", "domainRules",
        ])
    }

    @Test func domainRulesAreWrittenFromTheTypedConfigurationWithTheirKnownKeys() {
        let config = AppConfiguration(domainRules: [
            DomainRule(id: idA, domain: "meet.google.com", targetBrowserIdentifier: "com.google.Chrome"),
            DomainRule(id: idB, domain: "example.com", targetBrowserIdentifier: "t", isEnabled: false),
        ])
        let domainRules = ConfigurationMerger.merge(config, into: ["domainRules": []])["domainRules"]
            as? [[String: Any]] ?? []

        #expect(domainRules.count == 2)
        #expect(Set(domainRules[0].keys) == ["id", "domain", "targetBrowserIdentifier", "isEnabled"])
        #expect(domainRules[0]["id"] as? String == idA.uuidString)
        #expect(domainRules[0]["domain"] as? String == "meet.google.com")
        #expect(domainRules[0]["targetBrowserIdentifier"] as? String == "com.google.Chrome")
        #expect(domainRules[0]["isEnabled"] as? Bool == true)
        #expect(domainRules[1]["domain"] as? String == "example.com")
        #expect(domainRules[1]["isEnabled"] as? Bool == false)
    }

    @Test func outputIsByteIdenticalToEncoderWhenThereAreNoUnknownKeys() throws {
        let configs = [
            AppConfiguration.defaults,
            AppConfiguration(
                routingEnabled: false, fallbackBrowserIdentifier: "com.google.Chrome", matchAncestorApplications: true,
                rules: [
                    RoutingRule(id: idA, sourceBundleIdentifier: "com.tinyspeck.slackmacgap",
                                targetBrowserIdentifier: "com.microsoft.edgemac"),
                    RoutingRule(id: idB, sourceBundleIdentifier: "a/b", targetBrowserIdentifier: "c.d", isEnabled: false),
                ],
                domainRules: [
                    DomainRule(id: idA, domain: "bücher.de/x", targetBrowserIdentifier: "com.google.Chrome"),
                    DomainRule(id: idB, domain: "", targetBrowserIdentifier: "c.d", isEnabled: false),
                ]),
        ]
        for config in configs {
            let merged = try ConfigurationMerger.data(for: config, mergingInto: nil)
            let encoded = try ConfigurationStore.encode(config)
            #expect(String(decoding: merged, as: UTF8.self) == String(decoding: encoded, as: UTF8.self))
        }
    }
}
