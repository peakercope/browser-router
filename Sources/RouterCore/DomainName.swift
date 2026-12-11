import Foundation

/// A DNS name in canonical form: IDNA ASCII (punycode), lowercase, no trailing dot.
///
/// The only place that turns text into a comparable domain: rule domains and incoming hosts both
/// go through it, so the two sides of a comparison can't drift apart. Comparisons always use
/// `canonical`; stored and displayed values stay as the user entered them.
///
/// `nil` for anything that isn't a valid domain name, IP addresses included. Single-label names
/// such as `localhost` are valid.
public struct DomainName: Hashable, Sendable {
    /// The canonical form used for every comparison.
    public let canonical: String

    /// Characters refused before parsing: they change how `URL(string:)` reads a host
    /// (`a/b` parses as host `a`), or they are a wildcard or percent-encoding.
    private static let refused = CharacterSet.whitespacesAndNewlines
        .union(CharacterSet(charactersIn: "/:?#@[]%*"))

    private static let labelCharacters = Set("abcdefghijklmnopqrstuvwxyz0123456789-")

    /// `text` has no percent-encoding: a rule's domain, or an incoming URL's `host(percentEncoded: false)`.
    public init?(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.rangeOfCharacter(from: Self.refused) == nil else { return nil }

        // `URL(string:)` IDNA-encodes non-ASCII characters in the host, as documented for apps
        // linked on or after the macOS 14 SDK ("automatically percent- and IDNA-encode invalid
        // characters"); `host(percentEncoded: false)` returns that host without percent-encoding.
        let host = trimmed.allSatisfy(\.isASCII)
            ? trimmed
            : URL(string: "https://\(trimmed)/")?.host(percentEncoded: false)
        guard var name = host?.lowercased() else { return nil }
        if name.hasSuffix(".") { name.removeLast() }
        guard Self.isValid(name) else { return nil }
        canonical = name
    }

    /// The domain itself and its subdomains, on label boundaries:
    /// `google.com` covers `meet.google.com` but not `notgoogle.com`.
    public func covers(_ host: DomainName) -> Bool {
        host.canonical == canonical || host.canonical.hasSuffix("." + canonical)
    }

    /// 1–253 characters; labels of 1–63 characters from `[a-z0-9-]`, not starting or ending
    /// with `-`; the last label isn't all digits, which excludes IPv4 addresses.
    private static func isValid(_ name: String) -> Bool {
        guard (1 ... 253).contains(name.count) else { return false }
        let labels = name.split(separator: ".", omittingEmptySubsequences: false)
        for label in labels {
            guard (1 ... 63).contains(label.count),
                  label.allSatisfy(labelCharacters.contains),
                  label.first != "-", label.last != "-"
            else { return false }
        }
        guard let last = labels.last, !last.allSatisfy(\.isNumber) else { return false }
        return true
    }
}
