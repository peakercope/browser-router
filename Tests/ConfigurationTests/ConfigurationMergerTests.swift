import Foundation
import Testing
@testable import RouterCore

@Suite("ConfigurationMerger")
struct ConfigurationMergerTests {
    private let idA = UUID(uuidString: "6F1C2D4E-1111-4222-8333-944455556666")!
    private let idB = UUID(uuidString: "0A0B0C0D-2222-4333-8444-555566667777")!
    private let idC = UUID(uuidString: "8D3F4C1E-2B7A-4E7B-9C51-1F0A6B2E9D10")!

    private func routingRules(_ merged: [String: Any]) -> [[String: Any]] {
        merged["routingRules"] as? [[String: Any]] ?? []
    }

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
            "matchAncestorApplications": false, "showNotificationsOnRoutingErrors": true,
            "routingRules": [["id": idA.uuidString, "sourceBundleIdentifier": "a", "targetBrowserIdentifier": "t"]],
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
        #expect((merged["routingRules"] as? [Any])?.isEmpty == true)
    }

    @Test func unknownPerRuleKeysAreKeptMatchedById() {
        let raw: [String: Any] = ["routingRules": [
            ["id": idB.uuidString, "domain": "b.com", "targetBrowserIdentifier": "t", "comment": "B"],
            ["id": idA.uuidString.lowercased(), "sourceBundleIdentifier": "a", "targetBrowserIdentifier": "t",
             "comment": "A"],
            ["id": idC.uuidString, "sourceBundleIdentifier": "c", "domain": "c.com", "targetBrowserIdentifier": "t",
             "comment": "C"],
        ]]
        // Typed order differs from raw order: matching is by id, not position.
        let config = AppConfiguration(routingRules: [
            Rule(id: idA, sourceBundleIdentifier: "a2", targetBrowserIdentifier: "t2", isEnabled: false),
            Rule(id: idC, sourceBundleIdentifier: "c", domain: "c2.com", targetBrowserIdentifier: "t"),
            Rule(id: idB, domain: "b.com", targetBrowserIdentifier: "t"),
        ])
        let rules = routingRules(ConfigurationMerger.merge(config, into: raw))

        #expect(rules.count == 3)
        #expect(rules[0]["comment"] as? String == "A")
        #expect(rules[0]["id"] as? String == idA.uuidString)
        #expect(rules[0]["sourceBundleIdentifier"] as? String == "a2")
        #expect(rules[0]["targetBrowserIdentifier"] as? String == "t2")
        #expect(rules[0]["isEnabled"] as? Bool == false)
        #expect(rules[1]["comment"] as? String == "C")
        #expect(rules[1]["domain"] as? String == "c2.com")
        #expect(rules[2]["comment"] as? String == "B")
    }

    /// A condition set to Any is written by removing its key; the rule's other keys stay.
    @Test func aConditionSetToAnyIsWrittenAsARemovedKey() {
        let raw: [String: Any] = ["routingRules": [
            ["id": idA.uuidString, "sourceBundleIdentifier": "a", "domain": "a.com", "targetBrowserIdentifier": "t",
             "comment": "A"],
            ["id": idB.uuidString, "sourceBundleIdentifier": "b", "domain": "b.com", "targetBrowserIdentifier": "t"],
        ]]
        let config = AppConfiguration(routingRules: [
            Rule(id: idA, domain: "a.com", targetBrowserIdentifier: "t"),
            Rule(id: idB, sourceBundleIdentifier: "b", targetBrowserIdentifier: "t"),
        ])
        let rules = routingRules(ConfigurationMerger.merge(config, into: raw))

        #expect(Set(rules[0].keys) == ["id", "domain", "targetBrowserIdentifier", "isEnabled", "comment"])
        #expect(Set(rules[1].keys) == ["id", "sourceBundleIdentifier", "targetBrowserIdentifier", "isEnabled"])
    }

    @Test func anEmptyConditionIsWrittenAsEntered() {
        let config = AppConfiguration(routingRules: [
            Rule(id: idA, sourceBundleIdentifier: "", domain: "", targetBrowserIdentifier: "t"),
        ])
        let rules = routingRules(ConfigurationMerger.merge(config, into: nil))

        #expect(rules[0]["sourceBundleIdentifier"] as? String == "")
        #expect(rules[0]["domain"] as? String == "")
    }

    @Test func removedRuleAndItsKeysAreDropped() {
        let raw: [String: Any] = ["routingRules": [
            ["id": idA.uuidString, "sourceBundleIdentifier": "a", "targetBrowserIdentifier": "t", "comment": "A"],
            ["id": idB.uuidString, "domain": "b.com", "targetBrowserIdentifier": "t", "comment": "B"],
        ]]
        let config = AppConfiguration(routingRules: [Rule(id: idB, domain: "b.com", targetBrowserIdentifier: "t")])
        let rules = routingRules(ConfigurationMerger.merge(config, into: raw))

        #expect(rules.count == 1)
        #expect(rules[0]["comment"] as? String == "B")
    }

    @Test func repeatedIDsAreMatchedInOrderSoNoRuleTakesAnothersKeys() {
        // A repeated id is possible only by hand-editing.
        let raw: [String: Any] = ["routingRules": [
            ["id": idA.uuidString, "sourceBundleIdentifier": "a", "targetBrowserIdentifier": "t", "comment": "app"],
            ["id": idA.uuidString, "domain": "a.com", "targetBrowserIdentifier": "t", "comment": "site"],
        ]]
        let config = AppConfiguration(routingRules: [
            Rule(id: idA, sourceBundleIdentifier: "a", targetBrowserIdentifier: "t"),
            Rule(id: idA, domain: "a.com", targetBrowserIdentifier: "t"),
        ])
        let rules = routingRules(ConfigurationMerger.merge(config, into: raw))

        #expect(rules.map { $0["comment"] as? String } == ["app", "site"])
        #expect(rules[0]["domain"] == nil)
        #expect(rules[1]["sourceBundleIdentifier"] == nil)
    }

    @Test func newRulesHaveOnlyTheirKnownKeys() {
        let config = AppConfiguration(routingRules: [
            Rule(id: idA, sourceBundleIdentifier: "a", targetBrowserIdentifier: "t"),
            Rule(id: idB, domain: "meet.google.com", targetBrowserIdentifier: "com.google.Chrome", isEnabled: false),
            Rule(id: idC, sourceBundleIdentifier: "c", domain: "c.com", targetBrowserIdentifier: "t"),
        ])
        let rules = routingRules(ConfigurationMerger.merge(config, into: ["routingRules": []]))

        #expect(rules.count == 3)
        #expect(Set(rules[0].keys) == ["id", "sourceBundleIdentifier", "targetBrowserIdentifier", "isEnabled"])
        #expect(Set(rules[1].keys) == ["id", "domain", "targetBrowserIdentifier", "isEnabled"])
        #expect(Set(rules[2].keys) == ["id", "sourceBundleIdentifier", "domain", "targetBrowserIdentifier", "isEnabled"])
        #expect(rules[1]["id"] as? String == idB.uuidString)
        #expect(rules[1]["domain"] as? String == "meet.google.com")
        #expect(rules[1]["targetBrowserIdentifier"] as? String == "com.google.Chrome")
        #expect(rules[1]["isEnabled"] as? Bool == false)
    }

    /// `rules` and `domainRules` in a v2 file are unknown keys and stay as they are.
    @Test func oldListsInAV2FileAreKeptAsUnknownKeys() {
        let oldRules: [[String: Any]] = [["sourceBundleIdentifier": "a", "targetBrowserIdentifier": "t"]]
        let oldDomainRules: [[String: Any]] = [["id": idB.uuidString, "domain": "b.com", "targetBrowserIdentifier": "t"]]
        let raw: [String: Any] = ["schemaVersion": 2, "rules": oldRules, "domainRules": oldDomainRules, "routingRules": []]
        let config = AppConfiguration(routingRules: [Rule(id: idA, domain: "a.com", targetBrowserIdentifier: "t")])
        let merged = ConfigurationMerger.merge(config, into: raw)

        #expect((merged["rules"] as? NSArray) == (oldRules as NSArray))
        #expect((merged["domainRules"] as? NSArray) == (oldDomainRules as NSArray))
        #expect(routingRules(merged).count == 1)
    }

    @Test func nilRawProducesOnlyKnownKeys() {
        let merged = ConfigurationMerger.merge(.defaults, into: nil)
        #expect(Set(merged.keys) == [
            "schemaVersion", "routingEnabled", "fallbackBrowserIdentifier", "matchAncestorApplications",
            "showNotificationsOnRoutingErrors", "routingRules",
        ])
    }

    @Test func outputIsByteIdenticalToEncoderWhenThereAreNoUnknownKeys() throws {
        let configs = [
            AppConfiguration.defaults,
            AppConfiguration(
                routingEnabled: false, fallbackBrowserIdentifier: "com.google.Chrome", matchAncestorApplications: true,
                routingRules: [
                    Rule(id: idA, sourceBundleIdentifier: "com.tinyspeck.slackmacgap",
                         targetBrowserIdentifier: "com.microsoft.edgemac"),
                    Rule(id: idB, sourceBundleIdentifier: "a/b", targetBrowserIdentifier: "c.d", isEnabled: false),
                    Rule(id: idA, domain: "bücher.de/x", targetBrowserIdentifier: "com.google.Chrome"),
                    Rule(id: idC, sourceBundleIdentifier: "com.tinyspeck.slackmacgap", domain: "github.com",
                         targetBrowserIdentifier: "com.google.Chrome"),
                    Rule(id: idB, sourceBundleIdentifier: "", domain: "", targetBrowserIdentifier: "c.d", isEnabled: false),
                    Rule(targetBrowserIdentifier: ""),
                ]),
        ]
        for config in configs {
            let merged = try ConfigurationMerger.data(for: config, mergingInto: nil)
            let encoded = try ConfigurationStore.encode(config)
            #expect(String(decoding: merged, as: UTF8.self) == String(decoding: encoded, as: UTF8.self))
        }
    }
}
