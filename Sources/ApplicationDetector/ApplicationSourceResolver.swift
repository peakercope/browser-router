import RouterCore

/// Works out which application sent a URL event.
///
/// Synchronous by design: testing
/// showed short-lived senders (e.g. `/usr/bin/open`) exit, and their PIDs can be recycled,
/// moments after sending. Resolution must therefore finish inside the Apple Event handler.
public protocol ApplicationSourceResolver: Sendable {
    /// Must be called synchronously inside the Apple Event handler: the sender may exit right after.
    func resolveSource(for event: IncomingURLEvent) -> SourceResolutionReport
}
