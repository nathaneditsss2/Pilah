import Darwin
import Foundation

// A check mark in the UI is never a file operation. A batch is built from the current scan
// only and is reviewed as an immutable list of paths before confirmation.
typealias Choices = [String: Set<DiskID>]

private func canonical(_ url: URL) -> String? {
    guard let path = realpath(url.path, nil) else { return nil }
    defer { free(path) }
    return String(cString: path)
}

struct CleanupPolicy {
    private let sources: Set<String>
    private let references: [String]
    private let volume: dev_t?

    init(_ plan: ScanPlan) {
        func path(_ url: URL) -> String { canonical(url) ?? url.path }
        sources = Set(([plan.inbox] + plan.additionalInboxes).map(path))
        references = plan.references.map(path)
        let user = FileManager.default.homeDirectoryForCurrentUser
        var s = stat()
        volume = lstat(user.path, &s) == 0 ? s.st_dev : nil
    }

    func protection(_ entry: Entry) -> String? {
        guard !entry.isReference else { return "Protected reference" }
        let parent = entry.url.deletingLastPathComponent().path
        guard sources.contains(parent) else { return "Outside source folders" }
        for root in references {
            if parent == root || parent.hasPrefix(root + "/") { return "Inside a protected folder" }
            // Catch case-insensitive and alternative spellings of the same parent.
            var other = stat()
            if lstat(root, &other) == 0, other.st_mode & S_IFMT == S_IFDIR {
                var cursor = entry.url.deletingLastPathComponent()
                while cursor.path != "/" {
                    var current = stat()
                    guard lstat(cursor.path, &current) == 0 else { return "Cannot verify folder" }
                    if DiskID(other) == DiskID(current) { return "Inside a protected folder" }
                    cursor.deleteLastPathComponent()
                }
                if root == "/" { return "Inside a protected folder" }
            } else {
                return "Reference unavailable"
            }
        }
        return unsafe(entry)
    }

    func unsafe(_ entry: Entry) -> String? {
        let url = entry.url
        guard entry.links == 1 else { return "Hard link" }
        guard entry.current, canonical(url) == url.path else { return "File or path changed" }
        guard entry.id.device == volume,
            (try? url.resourceValues(forKeys: [.volumeIsLocalKey]).volumeIsLocal) == true
        else { return "External or unavailable volume" }
        let components = url.pathComponents.map { $0.lowercased() }
        let deceptive = CharacterSet.controlCharacters.union(
            CharacterSet(charactersIn: "\u{202a}\u{202b}\u{202c}\u{202d}\u{202e}\u{2066}\u{2067}\u{2068}\u{2069}"))
        guard url.path.rangeOfCharacter(from: deceptive) == nil else { return "Unusual path characters" }
        let sync = [
            "dropbox", "onedrive", "google drive", "googledrive", "icloud drive", "mobile documents",
            "cloudstorage", "box sync", "syncthing", "nextcloud", "megasync", "pcloud drive",
        ]
        guard !components.contains(where: { name in sync.contains { name.hasPrefix($0) } }),
            !FileManager.default.isUbiquitousItem(at: url),
            let values = try? url.resourceValues(forKeys: [.isUbiquitousItemKey]), values.isUbiquitousItem != true
        else { return "Cloud or synced folder" }
        guard
            !components.contains(where: {
                $0.hasPrefix(".") || $0 == "library" || $0.hasSuffix(".app") || $0.hasSuffix(".photoslibrary")
            })
        else { return "Protected location" }
        var s = stat()
        guard lstat(url.path, &s) == 0, s.st_nlink == 1, s.st_uid == geteuid(),
            s.st_flags & UInt32(UF_IMMUTABLE | SF_IMMUTABLE | UF_APPEND | SF_APPEND | UF_HIDDEN) == 0
        else { return "Locked or restricted file" }
        guard getxattr(url.path, "com.apple.ResourceFork", nil, 0, 0, XATTR_NOFOLLOW) == -1, errno == ENOATTR
        else { return "Resource fork or unreadable metadata" }
        return nil
    }
}

struct Eligibility {
    var blocks: [DiskID: String] = [:]
    var survivors = Set<DiskID>()
    var possible: [String: Int64] = [:]
    init() {}
    init(_ report: Report, plan: ScanPlan, cancelled: () -> Bool = { false }) {
        let policy = CleanupPolicy(plan)
        for group in report.groups {
            for entry in group.files {
                if cancelled() { return }
                if let reason = policy.protection(entry) {
                    blocks[entry.id] = reason
                    if policy.unsafe(entry) == nil { survivors.insert(entry.id) }
                } else {
                    survivors.insert(entry.id)
                }
            }
            let safe = group.files.filter { survivors.contains($0.id) }
            let eligible = safe.filter { blocks[$0.id] == nil }
            if safe.count < 2 || report.inaccessible > 0 {
                for file in eligible {
                    blocks[file.id] = report.inaccessible > 0 ? "Scan incomplete" : "No verified independent copy"
                }
            } else {
                possible[group.id] = Int64(min(eligible.count, safe.count - 1)) * group.main.size
            }
        }
    }
    func allowed(_ ids: Set<DiskID>, in group: MatchGroup) -> Bool {
        let members = Set(group.files.map(\.id))
        return !ids.isEmpty && ids.isSubset(of: members)
            && ids.allSatisfy { blocks[$0] == nil && survivors.contains($0) }
            && !members.intersection(survivors).subtracting(ids).isEmpty
    }
}

struct CleanupBatch: Identifiable {
    struct Group: Identifiable {
        let original: MatchGroup
        let selected: [Entry]
        let kept: [Entry]
        let keeper: Entry
        var id: String { original.id }
    }
    let id = UUID()
    let policy: CleanupPolicy
    let groups: [Group]
    var files: [Entry] { groups.flatMap(\.selected) }
    var size: Int64 { files.reduce(0) { $0 + $1.size } }
    init?(report: Report, plan: ScanPlan, eligibility: Eligibility, choices: Choices) {
        guard report.inaccessible == 0, !report.rootUnavailable, !choices.isEmpty else { return nil }
        policy = CleanupPolicy(plan)
        var seen = Set<DiskID>()
        var result = [Group]()
        for group in report.groups {
            guard let ids = choices[group.id] else { continue }
            guard eligibility.allowed(ids, in: group), group.files.allSatisfy({ seen.insert($0.id).inserted })
            else { return nil }
            let kept = group.files.filter { !ids.contains($0.id) }
            let verified = kept.filter { eligibility.survivors.contains($0.id) }
            guard let keeper = verified.first(where: \.isReference) ?? verified.first else { return nil }
            let selected = group.files.filter { ids.contains($0.id) }
            guard selected.allSatisfy({ !$0.isReference }) else { return nil }
            result.append(Group(original: group, selected: selected, kept: kept, keeper: keeper))
        }
        guard result.count == choices.count else { return nil }
        groups = result
    }
}

struct TrashReceipt: Identifiable {
    let original: Entry
    let destination: URL?
    let parentID: DiskID
    let digest: String
    var id: DiskID { original.id }
}

struct CleanupOutcome {
    var moved: [TrashReceipt] = []
    var stopped: String?
    var pendingCount = 0
    var bytes: Int64 { moved.reduce(0) { $0 + $1.original.size } }
}

enum CleanupEngine {
    enum Failure: LocalizedError {
        case changed, mismatch, unavailable, occupied
        var errorDescription: String? {
            switch self {
            case .changed: return "A file changed, moved or is no longer safe. Scan again."
            case .mismatch: return "The contents no longer match."
            case .unavailable: return "Trash is unavailable or access was denied."
            case .occupied: return "The original location is unavailable or already occupied."
            }
        }
    }

    static func systemTrash(_ url: URL) throws -> URL? {
        var result: NSURL?
        try FileManager.default.trashItem(at: url, resultingItemURL: &result)
        return result as URL?
    }

    // Stop on the first unexpected change, even if that means a partial result.
    static func perform(
        _ batch: CleanupBatch, move: (URL) throws -> URL? = systemTrash,
        progress: (Int) -> Void = { _ in }
    ) -> CleanupOutcome {
        var outcome = CleanupOutcome(pendingCount: batch.files.count)
        // Catch stale selections anywhere in a batch before the first move.
        for group in batch.groups {
            if let changed = group.original.files.first(where: { !$0.current }) {
                outcome.stopped = "\(changed.url.path)\nA file changed or moved. Review a new scan."
                return outcome
            }
        }
        for group in batch.groups {
            let keeper = group.keeper
            for target in group.selected {
                do {
                    let coordinator = NSFileCoordinator(filePresenter: nil)
                    var coordinationError: NSError?
                    var receipt: TrashReceipt?
                    var failure: Error?
                    coordinator.coordinate(
                        readingItemAt: keeper.url, options: .withoutChanges, writingItemAt: target.url,
                        options: .forMoving, error: &coordinationError
                    ) { read, write in
                        do {
                            guard read.path == keeper.url.path, write.path == target.url.path,
                                batch.policy.protection(target) == nil, batch.policy.unsafe(keeper) == nil,
                                target.id != keeper.id, group.kept.allSatisfy({ $0.current })
                            else { throw Failure.changed }
                            guard try target.digest(cancelled: { false }) == group.original.digest,
                                try target.identical(to: keeper, cancelled: { false })
                            else { throw Failure.mismatch }
                            var parent = stat()
                            guard lstat(write.deletingLastPathComponent().path, &parent) == 0, keeper.current,
                                target.current
                            else { throw Failure.changed }
                            let url = try move(write)
                            receipt = TrashReceipt(
                                original: target, destination: url, parentID: DiskID(parent),
                                digest: group.original.digest)
                        } catch { failure = error }
                    }
                    if let receipt {
                        outcome.moved.append(receipt)
                        outcome.pendingCount -= 1
                        progress(outcome.moved.count)
                    } else {
                        throw failure ?? coordinationError ?? Failure.unavailable
                    }
                } catch {
                    let fallback: Failure = target.current && keeper.current ? .unavailable : .changed
                    let reason = ((error as? Failure) ?? fallback).localizedDescription
                    outcome.stopped = "\(target.url.path)\n\(reason)"
                    return outcome
                }
            }
        }
        return outcome
    }

    // Restore only this run's verified Trash item. Exclusive rename cannot overwrite a replacement.
    static func restore(_ item: TrashReceipt) throws {
        guard let url = item.destination else { throw Failure.unavailable }
        let parent = item.original.url.deletingLastPathComponent()
        var s = stat()
        guard canonical(parent) == parent.path, lstat(parent.path, &s) == 0, DiskID(s) == item.parentID,
            lstat(url.path, &s) == 0,
            DiskID(s) == item.id, s.st_nlink == 1, s.st_mode & S_IFMT == S_IFREG
        else { throw Failure.changed }
        let trashed = Entry(url, s, reference: false)
        guard try trashed.digest(cancelled: { false }) == item.digest, trashed.current else {
            throw Failure.changed
        }
        guard renamex_np(url.path, item.original.url.path, UInt32(RENAME_EXCL)) == 0 else {
            throw Failure.occupied
        }
    }
}
