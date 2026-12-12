import RouterCore

/// The configuration as tests built it before rules became one list: the rules without a site
/// first, then the rules with a site, in `routingRules`. Rule positions in warnings follow that order.
extension AppConfiguration {
    init(
        routingEnabled: Bool = true,
        fallbackBrowserIdentifier: String = AppConfiguration.defaultFallbackBrowserIdentifier,
        matchAncestorApplications: Bool = false,
        rules: [Rule],
        domainRules: [Rule] = []
    ) {
        self.init(
            routingEnabled: routingEnabled, fallbackBrowserIdentifier: fallbackBrowserIdentifier,
            matchAncestorApplications: matchAncestorApplications, routingRules: rules + domainRules)
    }

    init(
        routingEnabled: Bool = true,
        fallbackBrowserIdentifier: String = AppConfiguration.defaultFallbackBrowserIdentifier,
        matchAncestorApplications: Bool = false,
        domainRules: [Rule]
    ) {
        self.init(
            routingEnabled: routingEnabled, fallbackBrowserIdentifier: fallbackBrowserIdentifier,
            matchAncestorApplications: matchAncestorApplications, routingRules: domainRules)
    }
}
