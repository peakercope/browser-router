import Foundation
@testable import RouterCore

/// A throwaway directory per test. Tests never touch the real Application Support directory.
struct TempConfigDirectory {
    let directory: URL
    var fileURL: URL { directory.appendingPathComponent("config.json") }

    init() {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ConfigurationTests-\(UUID().uuidString)", isDirectory: true)
            .appendingPathComponent("BrowserRouter", isDirectory: true)
    }

    func write(_ json: String) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data(json.utf8).write(to: fileURL)
    }

    func read() throws -> String {
        try String(decoding: Data(contentsOf: fileURL), as: UTF8.self)
    }

    func contents() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: directory.path).sorted()
    }

    func jsonObject() throws -> [String: Any] {
        try JSONSerialization.jsonObject(with: Data(contentsOf: fileURL)) as? [String: Any] ?? [:]
    }
}

let validV1 = """
{
  "schemaVersion": 1,
  "routingEnabled": true,
  "fallbackBrowserIdentifier": "com.apple.Safari",
  "matchAncestorApplications": false,
  "rules": [
    {
      "id": "6F1C2D4E-1111-4222-8333-944455556666",
      "sourceBundleIdentifier": "com.tinyspeck.slackmacgap",
      "targetBrowserIdentifier": "com.microsoft.edgemac",
      "isEnabled": true
    }
  ]
}
"""

/// The current format (1.1.0): `validV1` plus one domain rule.
let validV2 = """
{
  "schemaVersion": 2,
  "routingEnabled": true,
  "fallbackBrowserIdentifier": "com.apple.Safari",
  "matchAncestorApplications": false,
  "rules": [
    {
      "id": "6F1C2D4E-1111-4222-8333-944455556666",
      "sourceBundleIdentifier": "com.tinyspeck.slackmacgap",
      "targetBrowserIdentifier": "com.microsoft.edgemac",
      "isEnabled": true
    }
  ],
  "domainRules": [
    {
      "id": "8D3F4C1E-2B7A-4E7B-9C51-1F0A6B2E9D10",
      "domain": "meet.google.com",
      "targetBrowserIdentifier": "com.google.Chrome",
      "isEnabled": true
    }
  ]
}
"""

/// A pre-1.0 configuration, i.e. schema v0 (no `schemaVersion`).
let agentsV0Example = """
{
  "fallbackBrowserIdentifier": "com.apple.Safari",
  "launchAtLogin": true,
  "rules": [
    {
      "sourceBundleIdentifier": "com.tinyspeck.slackmacgap",
      "targetBrowserIdentifier": "com.microsoft.edgemac",
      "isEnabled": true
    },
    {
      "sourceBundleIdentifier": "com.microsoft.VSCode",
      "targetBrowserIdentifier": "com.microsoft.edgemac",
      "isEnabled": true
    }
  ]
}
"""
