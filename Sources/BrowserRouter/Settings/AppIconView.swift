import AppKit
import SwiftUI

/// An app's Finder icon, loaded lazily per visible row and cached by path.
struct AppIconView: View {
    let url: URL?
    var size: CGFloat = 16

    var body: some View {
        Group {
            if let url {
                Image(nsImage: AppIconCache.icon(for: url))
                    .resizable()
            } else {
                Image(systemName: "app.dashed")
                    .resizable()
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

@MainActor
private enum AppIconCache {
    private static let cache = NSCache<NSString, NSImage>()

    static func icon(for url: URL) -> NSImage {
        let key = url.path as NSString
        if let cached = cache.object(forKey: key) { return cached }
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        cache.setObject(icon, forKey: key)
        return icon
    }
}
