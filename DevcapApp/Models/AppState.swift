import SwiftUI
import Combine
import OSLog

@MainActor
final class AppState: ObservableObject {
    @Published var projects: [ProjectLog] = [] {
        didSet { recomputeTotals() }
    }
    @Published var isLoading = false
    @Published var lastRefresh: Date?
    @Published var allExpanded = true
    @Published var expansionID = UUID()
    @Published private(set) var activity: [DayActivity] = []
    @Published private(set) var freshProjectIDs: Set<String> = []
    @Published private(set) var hasUnseenChanges = false
    @Published private(set) var scanError: String?

    @AppStorage("scanPath") var scanPath = ""
    @AppStorage("period") var period = "today"
    @AppStorage("refreshInterval") var refreshInterval: TimeInterval = 900 // 15 min
    @AppStorage("menubarBadge") var menubarBadge = "none"
    @AppStorage("coloredCommitTypes") var coloredCommitTypes = true
    @AppStorage("showOriginIcons") var showOriginIcons = true
    @AppStorage("showDiffStats") var showDiffStats = true
    @AppStorage("sortOrder") var sortOrder = "time"
    @AppStorage("exportEnabled") var exportEnabled = false
    @AppStorage("exportInterval") var exportInterval: TimeInterval = 900 // 15 min

    /// Bridged from @Environment(\.openSettings) via the menubar label,
    /// because the AppDelegate has no access to SwiftUI scene environments.
    var openSettingsAction: (() -> Void)?

    let scanPulse = ScanPulse()
    private var freshness = FreshnessTracker()
    private var refreshGeneration = 0
    /// The popover's window, read on demand instead of mirroring its visibility in a flag.
    weak var popoverWindow: NSWindow?
    var isPopoverOnScreen: Bool { popoverWindow?.isVisible ?? false }
    private var timer: AnyCancellable?
    private var exportTimer: AnyCancellable?
    private var exportTask: Task<Void, Never>?

    /// Cached aggregates, recomputed only when `projects` changes — avoids
    /// re-deduping commit hashes on every header/badge redraw (e.g. during the
    /// refresh animation).
    private(set) var totalCommits = 0
    private(set) var totalBranches = 0

    private func recomputeTotals() {
        totalCommits = projects.reduce(0) { $0 + $1.totalCommits }
        totalBranches = projects.reduce(0) { $0 + $1.branches.count }
    }

    var badgeCount: Int? {
        switch menubarBadge {
        case "projects": return projects.isEmpty ? nil : projects.count
        case "branches": return totalBranches == 0 ? nil : totalBranches
        case "commits": return totalCommits == 0 ? nil : totalCommits
        default: return nil
        }
    }

    var menubarIconState: MenubarIconState {
        .resolve(isLoading: isLoading, hasProjects: !projects.isEmpty, hasUnseenChanges: hasUnseenChanges)
    }

    func popoverDidAppear() {
        hasUnseenChanges = false
        if RefreshPolicy.shouldRefreshOnOpen(lastRefresh: lastRefresh, isLoading: isLoading, now: Date()) {
            refresh()
        }
    }

    func toggleExpansion() {
        allExpanded.toggle()
        expansionID = UUID()
    }

    init() {
        if scanPath.isEmpty {
            scanPath = FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent("Sites")
                .path
        }
        Task { [weak self] in
            self?.refresh()
            self?.startAutoRefresh()
            if self?.exportEnabled == true {
                self?.enableExport()
            }
        }
    }

    func refresh() {
        guard !scanPath.isEmpty else { return }
        refreshGeneration += 1
        let generation = refreshGeneration
        isLoading = true
        scanPulse.start()
        let scanKey = "\(scanPath)|\(period)"
        let now = Date()
        Task.detached { [scanPath, period] in
            let outcome = Self.measuredScan(path: scanPath, period: period, source: "refresh")
                .map { ActivityMetrics.trimmedToPeriod($0, period: period, now: now, calendar: .current) }
            await MainActor.run { [weak self] in
                // A newer refresh started meanwhile, its result is the one to keep.
                guard let self, generation == self.refreshGeneration else { return }
                switch outcome {
                case .success(let results):
                    self.apply(results, period: period, scanKey: scanKey, now: now)
                    self.lastRefresh = Date()
                case .failure(let failure):
                    self.apply(failure)
                }
                self.isLoading = false
                self.scanPulse.stop()
            }
        }
    }

    /// One log line per scan, to learn from real setups whether the scan design needs work.
    nonisolated private static func measuredScan(
        path: String, period: String, source: String
    ) -> Result<[ProjectLog], ScanFailure> {
        let clock = ContinuousClock()
        let start = clock.now
        let outcome = DevcapBridge.scan(path: path, period: period, author: nil)
        let milliseconds = Int(start.duration(to: clock.now) / .milliseconds(1))
        let result: String
        switch outcome {
        case .success(let projects): result = "\(projects.count) projects"
        case .failure: result = "failed"
        }
        // `notice` is persisted, `info` is not, and the numbers are collected over days.
        scanLogger.notice(
            "Scan \(source, privacy: .public): \(milliseconds) ms, period \(period, privacy: .public), \(result, privacy: .public)"
        )
        return outcome
    }

    private func apply(_ results: [ProjectLog], period: String, scanKey: String, now: Date) {
        scanError = nil
        freshProjectIDs = freshness.fresh(in: results, key: scanKey)
        if !freshProjectIDs.isEmpty && !isPopoverOnScreen {
            hasUnseenChanges = true
        }
        activity = zip(
            ActivityMetrics.bucketDays(period: period, now: now, calendar: .current),
            ActivityMetrics.dailyCounts(results, period: period, now: now, calendar: .current)
        ).map(DayActivity.init)
        projects = sorted(results)
    }

    /// A failed scan is not an empty baseline: the freshness tracker keeps its last real scan.
    private func apply(_ failure: ScanFailure) {
        Self.scanLogger.error("Scan failed: \(failure.message)")
        scanError = failure.message
        freshProjectIDs = []
        activity = []
        projects = []
    }

    func applySort() {
        projects = sorted(projects)
    }

    private func sorted(_ items: [ProjectLog]) -> [ProjectLog] {
        ProjectSorting.sorted(items, order: sortOrder)
    }

    func startAutoRefresh() {
        stopAutoRefresh()
        guard refreshInterval > 0 else { return }
        timer = Timer.publish(every: refreshInterval, on: .main, in: .common)
            .autoconnect()
            .sink { [weak self] _ in
                self?.refresh()
            }
    }

    func stopAutoRefresh() {
        timer?.cancel()
        timer = nil
    }

    func startExportTimer() {
        stopExportTimer()
        guard exportInterval > 0 else { return }
        exportTimer = Timer.publish(every: exportInterval, on: .main, in: .common)
            .autoconnect()
            .sink { [weak self] _ in
                self?.performExport()
            }
    }

    func stopExportTimer() {
        exportTimer?.cancel()
        exportTimer = nil
    }

    func performExport() {
        guard !scanPath.isEmpty else { return }
        let interval = exportInterval
        exportTask?.cancel()
        exportTask = Task.detached { [scanPath] in
            var failure: ScanFailure?
            let payload = ExportService.buildPayload(ttlSeconds: Int(interval) + 60) { period in
                switch Self.measuredScan(path: scanPath, period: period, source: "export") {
                case .success(let projects): return projects
                case .failure(let error):
                    failure = error
                    return []
                }
            }
            // An empty payload would replace the last good export with data that looks real.
            if let failure {
                Self.exportLogger.error("Export skipped, scan failed: \(failure.message)")
                return
            }
            guard !Task.isCancelled else { return }
            do {
                let dir = try ExportService.applicationSupportURL()
                try ExportService.write(payload, to: dir)
            } catch {
                Self.exportLogger.error("Export write failed: \(error)")
            }
        }
    }

    func enableExport() {
        performExport()
        startExportTimer()
    }

    func disableExport() {
        stopExportTimer()
        exportTask?.cancel()
        do {
            let dir = try ExportService.applicationSupportURL()
            try ExportService.delete(from: dir)
        } catch {
            Self.exportLogger.error("Export delete failed: \(error)")
        }
    }

    nonisolated(unsafe) private static let scanLogger = Logger(subsystem: "com.konradmichalik.devcap", category: "scan")
    nonisolated(unsafe) private static let exportLogger = Logger(subsystem: "com.konradmichalik.devcap", category: "export")
}
