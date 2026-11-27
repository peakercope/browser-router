import Foundation

/// Writes a typed configuration back into the raw JSON object it came from, so keys this
/// version doesn't know about survive a save, both top-level and per rule.
public enum ConfigurationMerger {
    /// Starts from `raw` (or `[:]`) and overwrites the six known top-level keys. Each typed rule
    /// takes the raw rule object with the same `id` (case-insensitive), overwrites its four known
    /// keys and keeps the rest. New rules get only the known keys, removed rules are dropped, and
    /// the order follows `config.rules`.
    ///
    /// Raw rules without an `id` are matched by `ConfigurationStore`, which writes the decoded
    /// UUID into them (by position) before calling this.
    public static func merge(_ config: AppConfiguration, into raw: [String: Any]?) -> [String: Any] {
        var result = raw ?? [:]
        result["schemaVersion"] = config.schemaVersion
        result["routingEnabled"] = config.routingEnabled
        result["fallbackBrowserIdentifier"] = config.fallbackBrowserIdentifier
        result["matchAncestorApplications"] = config.matchAncestorApplications
        result["showNotificationsOnRoutingErrors"] = config.showNotificationsOnRoutingErrors

        var rawRulesByID: [UUID: [String: Any]] = [:]
        for case let rule as [String: Any] in (raw?["rules"] as? [Any]) ?? [] {
            guard let text = rule["id"] as? String, let id = UUID(uuidString: text),
                  rawRulesByID[id] == nil else { continue }
            rawRulesByID[id] = rule
        }

        result["rules"] = config.rules.map { rule -> [String: Any] in
            var object = rawRulesByID[rule.id] ?? [:]
            object["id"] = rule.id.uuidString
            object["sourceBundleIdentifier"] = rule.sourceBundleIdentifier
            object["targetBrowserIdentifier"] = rule.targetBrowserIdentifier
            object["isEnabled"] = rule.isEnabled
            return object
        }
        return result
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
