import Foundation

struct DiffStat: Codable {
    let filesChanged: Int
    let insertions: Int
    let deletions: Int

    enum CodingKeys: String, CodingKey {
        case filesChanged = "files_changed"
        case insertions, deletions
    }
}

struct Commit: Codable, Identifiable {
    let hash: String
    let message: String
    let commitType: String?
    /// Author date: when the work was written. Drives every display value.
    let timestamp: String
    /// Committer date: when the commit entered history. This is what the scan's
    /// period filter selects on, so it is the only field that can narrow a
    /// result set the same way a dedicated scan would.
    let committerTimestamp: String
    let relativeTime: String
    let url: String?
    let diffStat: DiffStat?

    var id: String { hash }

    var displayMessage: String {
        // devcap-core also assigns a type to messages like `fix (typo) see: x`,
        // so strip only a real `type(scope):` prefix.
        guard let commitType, message.hasPrefix(commitType) else { return message }
        var rest = message.dropFirst(commitType.count)
        if rest.hasPrefix("("), let close = rest.firstIndex(of: ")") {
            rest = rest[close...].dropFirst()
        }
        guard rest.hasPrefix(":") else { return message }
        let text = rest.dropFirst().trimmingCharacters(in: .whitespaces)
        return text.isEmpty ? message : text
    }

    enum CodingKeys: String, CodingKey {
        case hash, message, timestamp, url
        case commitType = "commit_type"
        case committerTimestamp = "committer_timestamp"
        case relativeTime = "relative_time"
        case diffStat = "diff_stat"
    }
}

struct BranchLog: Codable, Identifiable {
    let name: String
    let url: String?
    let commits: [Commit]
    let diffStat: DiffStat?

    var id: String { name }

    var latestActivity: String? {
        commits.first?.relativeTime
    }

    enum CodingKeys: String, CodingKey {
        case name, url, commits
        case diffStat = "diff_stat"
    }
}

struct ProjectLog: Codable, Identifiable {
    let project: String
    let path: String
    let origin: String?
    let remoteUrl: String?
    let branches: [BranchLog]
    let diffStat: DiffStat?

    enum CodingKeys: String, CodingKey {
        case project, path, origin, branches
        case remoteUrl = "remote_url"
        case diffStat = "diff_stat"
    }

    var id: String { path }

    var totalCommits: Int {
        var seen = Set<String>()
        return branches
            .flatMap(\.commits)
            .filter { seen.insert($0.hash).inserted }
            .count
    }

    var latestActivity: String? {
        branches
            .flatMap(\.commits)
            .max { $0.timestamp < $1.timestamp }?
            .relativeTime
    }

    var latestTimestamp: String? {
        branches
            .flatMap(\.commits)
            .map(\.timestamp)
            .max()
    }
}
