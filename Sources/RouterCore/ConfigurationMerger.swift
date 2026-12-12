import Foundation

/// Writes a typed configuration back into the raw JSON object it came from, so keys this
/// version doesn't know about survive a save, both top-level and per rule.
public enum ConfigurationMerger {
    /// Starts from `raw` (or `[:]`) and overwrites the known top-level keys. Each typed rule takes
    /// the raw `routingRules` object with the same `id` (case-insensitive; a repeated `id` matches in
    /// order of appearance), overwrites its known keys and keeps the rest. A condition set to Any is
    /// written by removing its key. New rules get only their known keys, removed rules are dropped,
    /// and the order follows `config.routingRules`. Other top-level keys stay as they are, `rules`
    /// and `domainRules` included.
    ///
    /// Raw rules without an `id` are matched by `ConfigurationStore`, which writes the decoded UUID
    /// into them (by position) before calling this.
    public static func merge(_ config: AppConfiguration, into raw: [String: Any]?) -> [String: Any] {
        var result = raw ?? [:]
        result["schemaVersion"] = config.schemaVersion
        result["routingEnabled"] = config.routingEnabled
        result["fallbackBrowserIdentifier"] = config.fallbackBrowserIdentifier
        result["matchAncestorApplications"] = config.matchAncestorApplications
        result["showNotificationsOnRoutingErrors"] = config.showNotificationsOnRoutingErrors

        var rawRulesByID = rawObjectsByID(raw?["routingRules"])
        result["routingRules"] = config.routingRules.map { rule -> [String: Any] in
            var object = rawRulesByID[rule.id]?.first ?? [:]
            if rawRulesByID[rule.id]?.isEmpty == false { rawRulesByID[rule.id]?.removeFirst() }
            object["id"] = rule.id.uuidString
            setOrRemove(&object, "sourceBundleIdentifier", rule.sourceBundleIdentifier)
            setOrRemove(&object, "domain", rule.domain)
            object["targetBrowserIdentifier"] = rule.targetBrowserIdentifier
            object["isEnabled"] = rule.isEnabled
            return object
        }
        return result
    }

    /// A condition set to Any (`nil`) is written by removing its key.
    private static func setOrRemove(_ object: inout [String: Any], _ key: String, _ value: String?) {
        if let value { object[key] = value } else { object.removeValue(forKey: key) }
    }

    /// The raw rule objects of a list by their `id` (parsed, so case-insensitive), each id's objects
    /// in order of appearance. Objects without a valid `id` are skipped.
    private static func rawObjectsByID(_ list: Any?) -> [UUID: [[String: Any]]] {
        var byID: [UUID: [[String: Any]]] = [:]
        for case let object as [String: Any] in (list as? [Any]) ?? [] {
            guard let text = object["id"] as? String, let id = UUID(uuidString: text) else { continue }
            byID[id, default: []].append(object)
        }
        return byID
    }

    /// The bytes written to `config.json`: the merged object, formatted like the `JSONEncoder`
    /// output (pretty-printed, sorted keys, unescaped slashes, trailing newline).
    public static func data(for config: AppConfiguration, mergingInto raw: [String: Any]?) throws -> Data {
        try serialize(merge(config, into: raw))
    }

    static func serialize(_ object: [String: Any]) throws -> Data {
        var data = try JSONSerialization.data(
            withJSONObject: object, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        data.append(0x0A)
        return data
    }
}
