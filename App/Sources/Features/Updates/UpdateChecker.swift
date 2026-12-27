import AppKit
import Observation
import PlayerCore

/// The update notifier (~/Developer/smp-team/update-notifier-brief.md): it asks GitHub Releases for the latest version
/// once a day and from Check for Updates…, and links to the download. Nothing is installed, and nothing runs in between:
/// one delayed task per launch, no timer.
@MainActor
@Observable
final class UpdateChecker {
    var automaticallyChecks: Bool { didSet { defaults.set(automaticallyChecks, forKey: Key.automatic) } }
    var includesPrereleases: Bool { didSet { defaults.set(includesPrereleases, forKey: Key.prereleases) } }
    /// The last check that got an answer from GitHub.
    private(set) var lastCheck: Date?
    private(set) var isChecking = false
    /// The version this build reports (`CFBundleShortVersionString`).
    let currentVersion: String

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let environment: LaunchEnvironment
    @ObservationIgnored private var window: UpdateWindowController?
    @ObservationIgnored private var automaticCheck: Task<Void, Never>?
    /// A manual check arrived while another check was running: that one answers in the window.
    @ObservationIgnored private var wantsAnswer = false

    private enum Key {
        static let automatic = "updates.automaticallyChecks"
        static let prereleases = "updates.includesPrereleases"
        static let lastCheck = "updates.lastCheck"
        static let skippedVersion = "updates.skippedVersion"
        static let backoffUntil = "updates.backoffUntil"
    }

    init(environment: LaunchEnvironment, defaults: UserDefaults) {
        self.environment = environment
        self.defaults = defaults
        defaults.register(defaults: [Key.automatic: true, Key.prereleases: false])
        automaticallyChecks = defaults.bool(forKey: Key.automatic)
        includesPrereleases = defaults.bool(forKey: Key.prereleases)
        lastCheck = defaults.object(forKey: Key.lastCheck) as? Date
        currentVersion = environment.updateCurrentVersion
            ?? Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.0.0"
    }

    /// About 10 s after launch, if automatic checks are on and the last one was a day ago (never in test runs).
    func scheduleAutomaticCheck() {
        guard environment.allowsAutomaticUpdateChecks else { return }
        let forced = environment.forcesAutomaticUpdateCheck
        automaticCheck = Task { [weak self] in
            try? await Task.sleep(for: .seconds(forced ? 1 : UpdatePolicy.launchDelay))
            guard let self, !Task.isCancelled else { return }
            let backoff = defaults.object(forKey: Key.backoffUntil) as? Date
            guard forced || UpdatePolicy.shouldCheckAutomatically(isEnabled: automaticallyChecks, lastSuccess: lastCheck,
                                                                  backoffUntil: backoff, now: .now) else { return }
            await check(isManual: false)
        }
    }

    /// Check for Updates… and Settings › Check Now: always answers, in the update window.
    func checkNow() {
        Task { await check(isManual: true) }
    }

    private func check(isManual: Bool) async {
        if isManual {
            wantsAnswer = true
            showWindow(.checking)
        }
        guard !isChecking else { return }
        isChecking = true
        defer { isChecking = false }
        let url = environment.updateFeedURL ?? (includesPrereleases ? UpdateFeed.listURL : UpdateFeed.latestURL)
        Log.updates.notice("Checking for updates (\(isManual ? "manual" : "automatic", privacy: .public), pre-releases: \(self.includesPrereleases))")
        let outcome: UpdatePolicy.Outcome
        switch await Self.fetchLatest(url, appVersion: currentVersion, includingPrereleases: includesPrereleases) {
        case .success(let latest):
            outcome = AppVersion(currentVersion).map { UpdatePolicy.outcome(current: $0, latest: latest) } ?? .failed(.unexpectedResponse)
            lastCheck = .now
            defaults.set(lastCheck, forKey: Key.lastCheck)
            defaults.removeObject(forKey: Key.backoffUntil)
            Log.updates.notice("Latest release: \(latest?.version.description ?? "none", privacy: .public); this is \(self.currentVersion, privacy: .public)")
        case .failure(let error):
            outcome = .failed(error)
            if error == .rateLimited { defaults.set(Date.now + UpdatePolicy.interval, forKey: Key.backoffUntil) }
            Log.updates.error("Update check failed: \(String(describing: error), privacy: .public)")
        }
        let answers = wantsAnswer
        wantsAnswer = false
        if UpdatePolicy.showsWindow(for: outcome, isManual: answers, skippedVersion: defaults.string(forKey: Key.skippedVersion)) {
            showWindow(.result(outcome))
        }
    }

    // MARK: Window actions

    func download(_ release: ReleaseInfo) {
        Log.updates.notice("Download \(release.version.description, privacy: .public): \(release.downloadURL.absoluteString, privacy: .public)")
        if environment.isUpdateDryRun {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(release.downloadURL.absoluteString, forType: .string)
        } else if release.downloadURL.scheme?.lowercased() == "https" { // the feed only keeps https links; check again before opening
            NSWorkspace.shared.open(release.downloadURL)
        }
        window?.close()
    }

    /// Automatic checks stay quiet about this version; a manual check still shows it.
    func skip(_ release: ReleaseInfo) {
        defaults.set(release.version.description, forKey: Key.skippedVersion)
        Log.updates.notice("Skipping \(release.version.description, privacy: .public)")
        window?.close()
    }

    func closeWindow() {
        window?.close()
    }

    /// Cancel while checking: the answer, when it comes, isn't shown (an update still is, unless it was skipped).
    func cancelManualCheck() {
        wantsAnswer = false
        window?.close()
    }

    private func showWindow(_ state: UpdateView.State) {
        let controller = window ?? UpdateWindowController(checker: self)
        window = controller
        controller.show(state)
    }

    // MARK: Network (off the main thread)

    @concurrent nonisolated private static func fetchLatest(_ url: URL, appVersion: String, includingPrereleases: Bool) async -> Result<ReleaseInfo?, UpdateCheckError> {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 15
        configuration.httpCookieStorage = nil
        configuration.urlCache = nil
        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }
        do {
            let (data, response) = try await session.data(for: UpdateFeed.request(url, appVersion: appVersion))
            if let http = response as? HTTPURLResponse, let error = UpdateFeed.error(forStatus: http.statusCode) { return .failure(error) }
            let releases = try UpdateFeed.releases(from: data)
            return .success(UpdateFeed.latest(in: releases, includingPrereleases: includingPrereleases))
        } catch let error as UpdateCheckError {
            return .failure(error)
        } catch let error as URLError where Self.offlineCodes.contains(error.code) {
            return .failure(.offline)
        } catch {
            return .failure(.unexpectedResponse)
        }
    }

    nonisolated private static let offlineCodes: Set<URLError.Code> = [
        .notConnectedToInternet, .networkConnectionLost, .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed, .timedOut,
        .dataNotAllowed, .internationalRoamingOff,
    ]
}
