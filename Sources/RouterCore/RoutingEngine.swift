import Foundation

/// Decides where a URL should open. Pure: no AppKit, no clocks, no I/O, deterministic.
///
/// One list of rules, checked from the most specific: rules with a site first, because they depend
/// on the link; then rules without a site. A rule that names an app applies only to an identified
/// source: testing showed the Apple Event sender PID identifies the requesting app, but only matches
/// on the app itself or a helper inside its bundle are trustworthy (high confidence). Parent-process
/// matches (medium) are opt-in, and unknown/ambiguous sources get only the rules for any app, then
/// the fallback browser, so a potentially wrong application rule is never applied silently.
public struct RoutingEngine: Sendable {
    public static let safariBundleIdentifier = "com.apple.Safari"

    public let routerBundleIdentifier: String

    public init(routerBundleIdentifier: String) {
        self.routerBundleIdentifier = routerBundleIdentifier
    }

    /// One decision for the whole event. `urls` are the event's validated URLs.
    public func decide(
        resolution: SourceResolution,
        urls: [URL],
        configuration: AppConfiguration,
        availability: some BrowserAvailability
    ) -> RoutingDecision {
        let source = resolution.application
        func fallback(_ reason: RoutingDecision.Reason) -> RoutingDecision {
            decision(target: configuration.fallbackBrowserIdentifier, reason: reason, source: source,
                     configuration: configuration, availability: availability)
        }

        guard configuration.routingEnabled else { return fallback(.routingDisabled) }

        let candidates = Self.candidates(
            in: configuration.routingRules,
            eligibleSource: Self.eligibleSource(of: resolution, configuration: configuration))

        // Rules with a site. An unavailable target gives `browserUnavailable`; it never falls through.
        if let rule = Self.siteRule(for: urls, in: candidates) {
            let reason: RoutingDecision.Reason = rule.sourceBundleIdentifier == nil
                ? .domainRuleMatched(ruleID: rule.id) : .appAndDomainRuleMatched(ruleID: rule.id)
            return decision(target: rule.targetBrowserIdentifier, reason: reason,
                            source: source, configuration: configuration, availability: availability)
        }

        // Rules without a site, with today's fallback reasons.
        switch resolution {
        case let .unknown(reason):
            return fallback(.sourceUnknown(reason))
        case let .ambiguous(reason):
            return fallback(.sourceAmbiguous(reason))
        case let .identified(_, method, confidence):
            if confidence < .medium { return fallback(.lowConfidence) }
            if Self.isViaAncestor(method, confidence) && !configuration.matchAncestorApplications {
                return fallback(.ancestorMatchingDisabled)
            }
            guard let rule = candidates.first(where: { $0.rule.domain == nil }) else {
                return fallback(.noMatchingRule)
            }
            return decision(target: rule.rule.targetBrowserIdentifier, reason: .ruleMatched(ruleID: rule.rule.id),
                            source: source, configuration: configuration, availability: availability)
        }
    }

    /// The source's bundle ID when rules that name an app may apply to it: a high-confidence
    /// match, or a parent-process match when `matchAncestorApplications` is on. Otherwise `nil`.
    static func eligibleSource(of resolution: SourceResolution, configuration: AppConfiguration) -> String? {
        guard case let .identified(application, method, confidence) = resolution, confidence >= .medium else {
            return nil
        }
        if isViaAncestor(method, confidence) && !configuration.matchAncestorApplications { return nil }
        return application.bundleIdentifier
    }

    private static func isViaAncestor(_ method: DetectionMethod, _ confidence: DetectionConfidence) -> Bool {
        method == .senderAncestorApplication || confidence < .high
    }

    /// Enabled rules whose conditions are valid, in file order. A rule that names an app is a
    /// candidate only when it names the eligible source. `name` is the site's canonical form.
    static func candidates(in rules: [Rule], eligibleSource: String?) -> [(rule: Rule, name: DomainName?)] {
        rules.compactMap { rule in
            guard rule.isEnabled, rule.sourceBundleIdentifier != nil || rule.domain != nil else { return nil }
            if rule.sourceBundleIdentifier != nil {
                guard let eligibleSource, rule.matches(sourceBundleIdentifier: eligibleSource) else { return nil }
            }
            guard rule.domain == nil || rule.domainName != nil else { return nil }
            return (rule, rule.domainName)
        }
    }

    /// The rule with a site that wins for every URL, or `nil`. Each URL's winner is the first
    /// candidate whose site covers its host, in this order: longer canonical domain; for the same
    /// domain, a rule with an app before one for any app; then file order. `nil` when there are no
    /// URLs, when any URL isn't `http`/`https` (HTML files never match) or has no valid domain host
    /// (IP addresses included), or when the URLs' winners differ.
    static func siteRule(for urls: [URL], in candidates: [(rule: Rule, name: DomainName?)]) -> Rule? {
        let siteCandidates = candidates.compactMap { candidate in
            candidate.name.map { (rule: candidate.rule, name: $0) }
        }
        guard !urls.isEmpty, !siteCandidates.isEmpty else { return nil }

        func precedes(_ lhs: (rule: Rule, name: DomainName), _ rhs: (rule: Rule, name: DomainName)) -> Bool {
            if lhs.name.canonical.count != rhs.name.canonical.count {
                return lhs.name.canonical.count > rhs.name.canonical.count
            }
            return lhs.rule.sourceBundleIdentifier != nil && rhs.rule.sourceBundleIdentifier == nil
        }

        var winner: Rule?
        for url in urls {
            guard let scheme = url.scheme?.lowercased(), IncomingURL.webSchemes.contains(scheme),
                  let host = url.host(percentEncoded: false).flatMap(DomainName.init) else { return nil }
            var best: (rule: Rule, name: DomainName)?
            for candidate in siteCandidates where candidate.name.covers(host) {
                if best.map({ precedes(candidate, $0) }) ?? true { best = candidate }
            }
            guard let best, winner == nil || winner?.id == best.rule.id else { return nil }
            winner = best.rule
        }
        return winner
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
