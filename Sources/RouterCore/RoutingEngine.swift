import Foundation

/// Decides where a URL should open. Pure: no AppKit, no clocks, no I/O, deterministic.
///
/// Testing showed the Apple Event sender PID identifies the requesting app, but only matches on
/// the app itself or a helper inside its bundle are trustworthy (high confidence). Parent-process
/// matches (medium) are opt-in, and unknown/ambiguous sources always use the fallback browser,
/// so a potentially wrong application rule is never applied silently.
public struct RoutingEngine: Sendable {
    public static let safariBundleIdentifier = "com.apple.Safari"

    public let routerBundleIdentifier: String

    public init(routerBundleIdentifier: String) {
        self.routerBundleIdentifier = routerBundleIdentifier
    }

    public func decide(
        resolution: SourceResolution,
        configuration: AppConfiguration,
        availability: some BrowserAvailability
    ) -> RoutingDecision {
        let source = resolution.application
        func fallback(_ reason: RoutingDecision.Reason) -> RoutingDecision {
            decision(target: configuration.fallbackBrowserIdentifier, reason: reason, source: source,
                     configuration: configuration, availability: availability)
        }

        guard configuration.routingEnabled else { return fallback(.routingDisabled) }

        switch resolution {
        case let .unknown(reason):
            return fallback(.sourceUnknown(reason))
        case let .ambiguous(reason):
            return fallback(.sourceAmbiguous(reason))
        case let .identified(application, method, confidence):
            if confidence < .medium { return fallback(.lowConfidence) }
            let viaAncestor = method == .senderAncestorApplication || confidence < .high
            if viaAncestor && !configuration.matchAncestorApplications {
                return fallback(.ancestorMatchingDisabled)
            }
            guard let rule = configuration.rules.first(where: {
                $0.isEnabled && $0.matches(sourceBundleIdentifier: application.bundleIdentifier)
            }) else {
                return fallback(.noMatchingRule)
            }
            return decision(target: rule.targetBrowserIdentifier, reason: .ruleMatched(ruleID: rule.id),
                            source: source, configuration: configuration, availability: availability)
        }
    }

    /// What to offer when `intended` can't be used: the fallback browser if usable and different,
    /// otherwise Safari if usable and different, otherwise nothing. Never this app.
    public func alternative(
        to intended: String,
        configuration: AppConfiguration,
        availability: some BrowserAvailability
    ) -> String? {
        [configuration.fallbackBrowserIdentifier, Self.safariBundleIdentifier].first {
            !$0.isEmpty && $0 != intended && isUsable($0, availability)
        }
    }

    private func decision(
        target: String,
        reason: RoutingDecision.Reason,
        source: SourceApplication?,
        configuration: AppConfiguration,
        availability: some BrowserAvailability
    ) -> RoutingDecision {
        let outcome: RoutingDecision.Outcome = isUsable(target, availability)
            ? .open(browserIdentifier: target)
            : .browserUnavailable(
                intended: target,
                alternative: alternative(to: target, configuration: configuration, availability: availability))
        return RoutingDecision(outcome: outcome, reason: reason, source: source)
    }

    private func isUsable(_ identifier: String, _ availability: some BrowserAvailability) -> Bool {
        !identifier.isEmpty
            && identifier.caseInsensitiveCompare(routerBundleIdentifier) != .orderedSame
            && availability.isInstalled(bundleIdentifier: identifier)
    }
}
