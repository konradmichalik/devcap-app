import Foundation

enum RefreshPolicy {
    /// Relative times, the "Updated … ago" line and the day boundary all go stale
    /// between scans, so opening the popover refreshes data older than this.
    static let staleAfter: TimeInterval = 120

    static func shouldRefreshOnOpen(lastRefresh: Date?, isLoading: Bool, now: Date) -> Bool {
        guard !isLoading else { return false }
        guard let lastRefresh else { return true }
        let age = now.timeIntervalSince(lastRefresh)
        return age < 0 || age >= staleAfter
    }
}
