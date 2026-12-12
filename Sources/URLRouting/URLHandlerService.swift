import ApplicationDetector
import BrowserSupport
import Foundation
import OSLog
import RouterCore

/// Coordinates one incoming event: validate → resolve source → decide → launch → report.
///
/// `handle(_:)` does everything up to the decision synchronously, because it is called from
/// inside the Apple Event handler and the sender may exit right after.
/// Only launching and prompting happen asynchronously.
@MainActor
public final class URLHandlerService {
    private let resolver: any ApplicationSourceResolver
    private let engine: RoutingEngine
    private let browsers: any BrowserDirectory
    private let launcher: any BrowserOpening
    private let configuration: any ConfigurationProviding
    private let prompter: any FailurePrompting
    private let pasteboard: any LinkCopying
    private let recorder: any RoutingEventRecording
    private let observer: (any DetectionObserving)?
    private let now: @MainActor () -> Date
    private let clock: @MainActor () -> ContinuousClock.Instant
    private let logger = Logger(subsystem: "com.peakercope.BrowserRouter", category: "routing")
    /// One `.debug` line per launched event, integer µs only, no URL data.
    private let performanceLogger = Logger(subsystem: "com.peakercope.BrowserRouter", category: "performance")

    public init(
        resolver: any ApplicationSourceResolver,
        engine: RoutingEngine,
        browsers: any BrowserDirectory,
        launcher: any BrowserOpening,
        configuration: any ConfigurationProviding,
        prompter: any FailurePrompting,
        pasteboard: any LinkCopying,
        recorder: any RoutingEventRecording,
        observer: (any DetectionObserving)? = nil,
        now: @escaping @MainActor () -> Date = Date.init,
        clock: @escaping @MainActor () -> ContinuousClock.Instant = { ContinuousClock.now }
    ) {
        self.resolver = resolver
        self.engine = engine
        self.browsers = browsers
        self.launcher = launcher
        self.configuration = configuration
        self.prompter = prompter
        self.pasteboard = pasteboard
        self.recorder = recorder
        self.observer = observer
        self.now = now
        self.clock = clock
    }

    /// Validates and resolves synchronously, then launches asynchronously.
    /// `startedAt` is stamped on the first line of the Apple Event handler (for timings);
    /// without it, entry into this method is used.
    /// Returns the task doing the async part (tests await it), or `nil` if nothing was valid.
    @discardableResult
    public func handle(_ event: IncomingURLEvent, startedAt: ContinuousClock.Instant? = nil) -> Task<Void, Never>? {
        let start = startedAt ?? clock()
        let inputKind: RoutingInputKind = event.kind == .getURL ? .link : .htmlFile
        let (urls, firstError) = validate(event)
        guard !urls.isEmpty else {
            let reason = firstError?.redactedDescription ?? "No URL in event"
            logger.notice("Rejected \(event.kind.rawValue, privacy: .public) event: \(reason, privacy: .public)")
            observer?.observe(CapturedDetection(
                date: now(), inputKind: inputKind, urlCount: event.rawURLs.count, hosts: [],
                senderPID: event.senderPID, hasAuditToken: event.senderAuditToken != nil, trace: [],
                resolution: nil, matchedRule: nil, reason: "invalid input: \(reason)",
                intendedBrowserIdentifier: nil))
            recorder.record(RoutingEvent(
                date: now(), sourceName: nil, sourceBundleIdentifier: nil, browserIdentifier: nil,
                browserName: nil, reason: "invalid input", hosts: [], outcome: .rejected(reason),
                inputKind: inputKind, urlCount: event.rawURLs.count,
                detection: .notResolved(senderPID: event.senderPID),
                timings: .init(decision: clock() - start, launchRequested: nil)))
            return nil
        }

        let report = resolver.resolveSource(for: event)
        let config = configuration.configuration
        let decision = engine.decide(resolution: report.resolution, urls: urls, configuration: config, availability: browsers)
        let context = EventContext(
            decision: decision, urls: urls, hosts: urls.map(IncomingURL.redactedHost), inputKind: inputKind,
            urlCount: event.rawURLs.count, detection: .init(senderPID: event.senderPID, resolution: report.resolution),
            start: start, decisionTime: clock() - start)
        logDecision(decision, report: report, context: context)
        observer?.observe(CapturedDetection(
            date: now(), inputKind: inputKind, urlCount: context.urlCount, hosts: context.hosts,
            senderPID: event.senderPID, hasAuditToken: event.senderAuditToken != nil, trace: report.trace,
            resolution: report.resolution, matchedRule: Self.matchedRule(of: decision, in: config),
            reason: decision.reason.summary, intendedBrowserIdentifier: decision.intendedBrowserIdentifier))

        return Task { @MainActor [self] in
            await execute(context, configuration: config)
        }
    }

    // MARK: - Steps

    private func validate(_ event: IncomingURLEvent) -> ([URL], IncomingURLError?) {
        var urls: [URL] = []
        var firstError: IncomingURLError?
        for raw in event.rawURLs {
            let result = switch event.kind {
            case .getURL: IncomingURL.validateWebURL(raw)
            case .openDocuments: IncomingURL.validateHTMLFile(raw)
            }
            switch result {
            case let .success(url): urls.append(url)
            case let .failure(error): firstError = firstError ?? error
            }
        }
        return (urls, firstError)
    }

    private func execute(_ context: EventContext, configuration: AppConfiguration) async {
        let decision = context.decision
        switch decision.outcome {
        case let .open(browser):
            do throws(BrowserLaunchError) {
                try await launch(context, in: browser)
                logger.notice("Opened \(context.urls.count, privacy: .public) URL(s) in \(browser, privacy: .public)")
                record(context, browser: browser, outcome: .opened)
            } catch {
                logger.error("Launch failed for \(browser, privacy: .public): \(error.description, privacy: .public)")
                let alternative = engine.alternative(to: browser, configuration: configuration, availability: browsers)
                await resolveFailure(
                    makeFailure(.launchFailed(error.description), intended: browser, alternative: alternative, context: context),
                    context: context)
            }
        case let .browserUnavailable(intended, alternative):
            await resolveFailure(
                makeFailure(.unavailable, intended: intended, alternative: alternative, context: context),
                context: context)
        }
    }

    /// The user decides. The link is never silently rerouted or lost.
    private func resolveFailure(_ failure: RoutingFailure, context: EventContext) async {
        let choice = await prompter.chooseAction(for: failure)
        switch choice {
        case .openAlternative:
            guard let alternative = failure.alternativeBrowserIdentifier else {
                record(context, browser: failure.intendedBrowserIdentifier, outcome: .cancelled)
                return
            }
            do throws(BrowserLaunchError) {
                try await launch(context, in: alternative)
                record(context, browser: alternative, outcome: .openedAlternative)
            } catch {
                logger.error("Alternative launch failed for \(alternative, privacy: .public): \(error.description, privacy: .public)")
                await prompter.showFinalError(for: failure, message: error.description)
                record(context, browser: alternative, outcome: .failed(error.description))
            }
        case .copyLink:
            pasteboard.copy(context.urls)
            record(context, browser: failure.intendedBrowserIdentifier, outcome: .copied)
        case .cancel:
            record(context, browser: failure.intendedBrowserIdentifier, outcome: .cancelled)
        }
    }

    /// Stamps the first launch request of the event and writes the performance line.
    private func launch(_ context: EventContext, in browser: String) async throws(BrowserLaunchError) {
        if context.launchRequested == nil {
            let elapsed = clock() - context.start
            context.launchRequested = elapsed
            performanceLogger.debug("""
                perf kind=\(context.inputKind.rawValue, privacy: .public) \
                decision_us=\(context.decisionTime.wholeMicroseconds, privacy: .public) \
                launch_us=\(elapsed.wholeMicroseconds, privacy: .public)
                """)
        }
        try await launcher.open(context.urls, inBrowser: browser)
    }

    private static func matchedRule(of decision: RoutingDecision, in configuration: AppConfiguration) -> MatchedRule? {
        let ruleID: UUID
        switch decision.reason {
        case let .ruleMatched(id), let .domainRuleMatched(id), let .appAndDomainRuleMatched(id):
            ruleID = id
        default:
            return nil
        }
        guard let index = configuration.routingRules.firstIndex(where: { $0.id == ruleID }) else { return nil }
        let rule = configuration.routingRules[index]
        switch (rule.sourceBundleIdentifier, rule.domain) {
        case let (source?, domain?): return .appAndDomain(position: index + 1, sourceBundleIdentifier: source, domain: domain)
        case let (source?, nil): return .app(position: index + 1, sourceBundleIdentifier: source)
        case let (nil, domain?): return .domain(position: index + 1, domain: domain)
        case (nil, nil): return nil
        }
    }


    // MARK: - Helpers

    private func makeFailure(
        _ kind: RoutingFailure.Kind, intended: String, alternative: String?, context: EventContext
    ) -> RoutingFailure {
        RoutingFailure(
            kind: kind,
            intendedBrowserIdentifier: intended,
            intendedBrowserName: browsers.displayName(forBundleIdentifier: intended) ?? intended,
            alternativeBrowserIdentifier: alternative,
            alternativeBrowserName: alternative.map { browsers.displayName(forBundleIdentifier: $0) ?? $0 },
            sourceName: context.decision.source?.name,
            hosts: context.hosts)
    }

    private func record(_ context: EventContext, browser: String, outcome: RoutingEvent.Outcome) {
        let decision = context.decision
        recorder.record(RoutingEvent(
            date: now(),
            sourceName: decision.source?.name,
            sourceBundleIdentifier: decision.source?.bundleIdentifier,
            browserIdentifier: browser,
            browserName: browsers.displayName(forBundleIdentifier: browser) ?? browser,
            reason: decision.reason.summary,
            hosts: context.hosts,
            outcome: outcome,
            inputKind: context.inputKind,
            urlCount: context.urlCount,
            detection: context.detection,
            timings: .init(decision: context.decisionTime, launchRequested: context.launchRequested)))
    }

    private func logDecision(_ decision: RoutingDecision, report: SourceResolutionReport, context: EventContext) {
        let source = decision.source?.bundleIdentifier ?? "unknown"
        let hostList = context.hosts.joined(separator: ",")
        let method = context.detection.method?.rawValue ?? "none"
        let confidence = context.detection.confidence?.rawValue ?? "none"
        // .notice so decisions are persisted (diagnosable after the fact); hosts stay private.
        logger.notice("""
            Decision: source=\(source, privacy: .public) target=\(decision.intendedBrowserIdentifier, privacy: .public) \
            reason=\(decision.reason.summary, privacy: .public) method=\(method, privacy: .public) \
            confidence=\(confidence, privacy: .public) hosts=\(hostList, privacy: .private)
            """)
        if case let .browserUnavailable(intended, alternative) = decision.outcome {
            logger.notice("""
                browserUnavailable intended=\(intended, privacy: .public) \
                alternative=\(alternative ?? "none", privacy: .public)
                """)
        }
        for step in report.trace {
            logger.debug("Trace pid=\(step.pid, privacy: .public) \(step.note, privacy: .public)")
        }
    }
}

/// Everything about one event that the async part needs. Main-actor only.
@MainActor
private final class EventContext {
    let decision: RoutingDecision
    let urls: [URL]
    let hosts: [String]
    let inputKind: RoutingInputKind
    let urlCount: Int
    let detection: RoutingEvent.Detection
    let start: ContinuousClock.Instant
    let decisionTime: Duration
    var launchRequested: Duration?

    init(
        decision: RoutingDecision, urls: [URL], hosts: [String], inputKind: RoutingInputKind, urlCount: Int,
        detection: RoutingEvent.Detection, start: ContinuousClock.Instant, decisionTime: Duration
    ) {
        self.decision = decision
        self.urls = urls
        self.hosts = hosts
        self.inputKind = inputKind
        self.urlCount = urlCount
        self.detection = detection
        self.start = start
        self.decisionTime = decisionTime
    }
}
