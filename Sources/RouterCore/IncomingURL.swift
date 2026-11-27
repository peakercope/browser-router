import Foundation
import UniformTypeIdentifiers

/// Why an incoming URL was rejected. Rendered with `redactedDescription`, which never contains the URL.
public enum IncomingURLError: Error, Equatable, Hashable, Sendable {
    case empty
    case unparseable
    case unsupportedScheme(String)
    case missingHost
    case fileNotFound
    case notHTML

    /// Safe for logs and UI: reveals at most the scheme.
    public var redactedDescription: String {
        switch self {
        case .empty: "Empty URL"
        case .unparseable: "Unparseable URL"
        case let .unsupportedScheme(scheme): "Unsupported scheme: \(scheme)"
        case .missingHost: "URL has no host"
        case .fileNotFound: "File does not exist or is not a regular file"
        case .notHTML: "File is not an HTML document"
        }
    }
}

/// Validation and privacy-safe rendering of incoming URLs.
///
/// Validation never rewrites the URL: query parameters and fragments are preserved as received.
/// `URL(string:)` may percent-encode non-ASCII characters, which is accepted as equivalent.
public enum IncomingURL {
    public static let webSchemes: Set<String> = ["http", "https"]
    private static let htmlTypes: [UTType] = [.html, UTType("public.xhtml")].compactMap { $0 }

    /// Validates the direct object of a GURL event. Only `http`/`https` URLs with a host pass;
    /// `file:` is rejected here because local files only arrive through `odoc`.
    public static func validateWebURL(_ raw: String?) -> Result<URL, IncomingURLError> {
        guard let raw, !raw.isEmpty else { return .failure(.empty) }
        guard let url = URL(string: raw), let scheme = url.scheme?.lowercased() else {
            return .failure(.unparseable)
        }
        guard webSchemes.contains(scheme) else { return .failure(.unsupportedScheme(scheme)) }
        guard let host = url.host(percentEncoded: true), !host.isEmpty else { return .failure(.missingHost) }
        return .success(url)
    }

    /// Validates one file from an `odoc` event: an existing regular file whose content type
    /// conforms to `public.html` or `public.xhtml`. Every other file type is rejected.
    public static func validateHTMLFile(_ raw: String?) -> Result<URL, IncomingURLError> {
        guard let raw, !raw.isEmpty else { return .failure(.empty) }
        guard let url = URL(string: raw), let scheme = url.scheme?.lowercased() else {
            return .failure(.unparseable)
        }
        guard scheme == "file", url.isFileURL else { return .failure(.unsupportedScheme(scheme)) }

        let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .contentTypeKey])
        guard values?.isRegularFile == true else { return .failure(.fileNotFound) }
        let type = values?.contentType ?? UTType(filenameExtension: url.pathExtension)
        guard let type, htmlTypes.contains(where: { type.conforms(to: $0) }) else {
            return .failure(.notHTML)
        }
        return .success(url)
    }

    /// `scheme://host` for web URLs; `file://…/*.<ext>` for files. Never includes user info,
    /// port, path, query or fragment, which can carry tokens.
    public static func redacted(_ url: URL) -> String {
        if url.isFileURL {
            let ext = url.pathExtension.lowercased()
            return ext.isEmpty ? "file://…" : "file://…/*.\(ext)"
        }
        let scheme = url.scheme?.lowercased() ?? "?"
        return "\(scheme)://\(url.host(percentEncoded: false)?.lowercased() ?? "?")"
    }

    /// The host alone, for the menu's recent-events list and the failure prompt.
    public static func redactedHost(_ url: URL) -> String {
        if url.isFileURL {
            let ext = url.pathExtension.lowercased()
            return ext.isEmpty ? "local file" : "local file (.\(ext))"
        }
        return url.host(percentEncoded: false)?.lowercased() ?? "?"
    }
}
