import CryptoKit
import Darwin
import Foundation

struct ScanPlan {
    var inbox: URL
    var includeFolders: Bool
    var references: [URL]
    var additionalInboxes: [URL] = []
    var compareReferences = false
}

enum Category: String, CaseIterable {
    case image = "Photos"
    case video = "Video"
    case package = "Installer"
    case archive = "Archives"
    case document = "Documents"
    case audio = "Audio"
    case other = "Other"

    init(_ url: URL) {
        switch url.pathExtension.lowercased() {
        case "jpg", "jpeg", "png", "heic", "heif", "tif", "tiff", "webp", "bmp", "avif", "gif", "dng":
            self = .image
        case "mp4", "mov", "m4v", "webm", "avi", "mkv", "mpeg", "mpg", "3gp": self = .video
        case "dmg", "pkg", "iso", "exe", "msi": self = .package
        case "zip", "rar", "7z", "gz", "tar", "bz2", "xz", "tgz": self = .archive
        case "mp3", "aac", "flac", "aiff", "m4a", "ogg", "wav": self = .audio
        case "pdf", "xls", "xlsx", "doc", "docx", "numbers", "pages", "csv", "ppt", "pptx", "txt", "md", "key",
            "rtf":
            self = .document
        default: self = .other
        }
    }
}

struct DiskID: Hashable {
    let device: dev_t
    let inode: ino_t
    init(_ s: stat) {
        device = s.st_dev
        inode = s.st_ino
    }
}

struct Entry: Identifiable {
    let url: URL
    let id: DiskID
    let size: Int64
    let modified: Date
    let created: Date
    let isReference: Bool
    let category: Category
    let links: Int
    private let stamp: [Int]
    var name: String { url.lastPathComponent }
    var isOld: Bool { max(created, modified).timeIntervalSinceNow <= -90 * 86400 }

    static func stamp(_ s: stat) -> [Int] {
        [s.st_mtimespec.tv_sec, s.st_mtimespec.tv_nsec, s.st_ctimespec.tv_sec, s.st_ctimespec.tv_nsec]
    }
    init(_ url: URL, _ s: stat, reference: Bool) {
        self.url = url
        id = DiskID(s)
        size = s.st_size
        modified = Date(timeIntervalSince1970: Double(s.st_mtimespec.tv_sec))
        created = Date(timeIntervalSince1970: Double(s.st_birthtimespec.tv_sec))
        isReference = reference
        category = Category(url)
        links = Int(s.st_nlink)
        stamp = Self.stamp(s)
    }

    private func matches(_ s: stat) -> Bool {
        DiskID(s) == id && s.st_size == size && stamp == Self.stamp(s)
            && (s.st_mode & S_IFMT) == S_IFREG && (s.st_flags & UInt32(SF_DATALESS)) == 0
    }
    var current: Bool {
        var s = stat()
        return lstat(url.path, &s) == 0 && matches(s)
    }

    func reading<T>(_ block: (FileHandle) throws -> T) throws -> T {
        guard current else { throw ReadIssue.stale }
        let fd = Darwin.open(url.path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW_ANY | O_NONBLOCK)
        guard fd >= 0 else { throw ReadIssue.unreadable }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        var s = stat()
        guard fstat(fd, &s) == 0, matches(s) else { throw ReadIssue.stale }
        let result = try block(handle)
        guard fstat(fd, &s) == 0, matches(s), current else { throw ReadIssue.stale }
        return result
    }

    func digest(cancelled: () -> Bool) throws -> String {
        try reading { file in
            var hash = SHA256()
            var left = size
            while left > 0 {
                try checkStop(cancelled)
                let chunk = try autoreleasepool { try file.read(upToCount: Int(min(left, 1024 * 1024))) }
                guard let chunk, !chunk.isEmpty else { throw ReadIssue.stale }
                left -= Int64(chunk.count)
                hash.update(data: chunk)
            }
            return hex(hash.finalize())
        }
    }

    func identical(to other: Entry, cancelled: () -> Bool) throws -> Bool {
        guard id != other.id, size == other.size else { return false }
        return try reading { lhs in
            try other.reading { rhs in
                var left = size
                while left > 0 {
                    try checkStop(cancelled)
                    let count = Int(min(left, 1024 * 1024))
                    let equal: Bool = try autoreleasepool {
                        let a = try lhs.read(upToCount: count)
                        let b = try rhs.read(upToCount: count)
                        guard a?.count == count, b?.count == count else { throw ReadIssue.stale }
                        return a == b
                    }
                    if !equal { return false }
                    left -= Int64(count)
                }
                return true
            }
        }
    }
}

private enum ReadIssue: Error { case stale, unreadable }
private func checkStop(_ cancelled: () -> Bool) throws {
    if cancelled() { throw CancellationError() }
}
func hex<D: Sequence>(_ digest: D) -> String where D.Element == UInt8 {
    digest.map { String(format: "%02x", $0) }.joined()
}

struct MatchGroup: Identifiable {
    let digest: String
    let files: [Entry]
    let id: String
    var hasReference: Bool { files.contains(where: { $0.isReference }) }
    var onlyReferences: Bool { files.allSatisfy(\.isReference) }
    var main: Entry { files[0] }
    var duplicateBytes: Int64 { Int64(files.count - 1) * main.size }
    var extraCount: Int {
        let refsOnly = onlyReferences
        let singles = files.filter { (!$0.isReference || refsOnly) && $0.links == 1 }.count
        return min(files.count - 1, singles)
    }
    var extraBytes: Int64 { Int64(extraCount) * main.size }
    init(digest: String, files: [Entry]) {
        self.digest = digest
        self.files = files.sorted {
            if $0.isReference != $1.isReference { return !$0.isReference }
            return $0.url.path < $1.url.path
        }
        var key = SHA256()
        key.update(data: Data(digest.utf8))
        for file in self.files {
            key.update(data: Data([file.isReference ? 1 : 0]))
            key.update(data: Data(file.url.path.utf8))
            key.update(data: Data([0]))
        }
        id = hex(key.finalize())
    }
}

struct Report {
    var loose: [Entry] = []
    var groups: [MatchGroup] = []
    var compared = 0
    var ignored = 0
    var inaccessible = 0
    struct Issue {
        let url: URL
        let reason: String
    }
    var issues: [Issue] = []
    var time = Date()
    var rootUnavailable = false
    mutating func issue(_ url: URL, _ reason: String = "File changed or could not be read") {
        inaccessible += 1
        if issues.count < 20 { issues.append(Issue(url: url, reason: reason)) }
    }
}
struct ScanProgress {
    var stage: String
    var count: Int
    var total: Int = 0
}

enum Scanner {
    private static let excluded = Set([
        "node_modules", "DerivedData", "Pods", "__pycache__", "venv", "Carthage", "vendor", "Library", "Caches",
        "Trash", "build", "dist", "target",
    ])
    private static let skippedExtensions = Set([
        "app", "bundle", "framework", "plugin", "photoslibrary", "photolibrary", "musiclibrary", "imovielibrary",
        "fcpbundle", "sparsebundle", "xcodeproj", "xcworkspace", "playground", "rtfd", "download", "part",
        "crdownload", "tmp", "icloud", "alias", "keychain", "keychain-db", "pem", "p12", "pfx", "kdbx", "keychain",
        "mobileprovision",
    ])
    static func scan(
        _ plan: ScanPlan, cancelled: () -> Bool = { false }, progress: (ScanProgress) -> Void = { _ in }
    ) throws -> Report {
        var report = Report()
        let fm = FileManager.default
        let sources = ([plan.inbox] + plan.additionalInboxes).map {
            $0.standardizedFileURL.resolvingSymlinksInPath()
        }
        let sourcePaths = Set(sources.map(\.path))
        var seenFiles = Set<DiskID>()
        var sizes = Set<Int64>()
        var candidates = [Int64: [Entry]]()
        var folders = Set<DiskID>()
        var filesVisited = 0
        var lastUpdate = Date.distantPast
        func notify(_ stage: String, _ count: Int, _ total: Int = 0, force: Bool = false) {
            if force || Date().timeIntervalSince(lastUpdate) > 0.12 {
                lastUpdate = Date()
                progress(.init(stage: stage, count: count, total: total))
            }
        }
        func visit(_ root: URL, direct: Bool, recursive: Bool) throws {
            try checkStop(cancelled)
            var rs = stat()
            guard lstat(root.path, &rs) == 0, rs.st_mode & S_IFMT == S_IFDIR,
                rs.st_flags & UInt32(SF_DATALESS) == 0
            else {
                report.issue(root, direct ? "Source folder unavailable" : "Reference folder unavailable")
                if direct { report.rootUnavailable = true }
                return
            }
            if !direct
                && (skippedExtensions.contains(root.pathExtension.lowercased())
                    || (try? root.resourceValues(forKeys: [.isPackageKey]).isPackage) == true)
            {
                report.ignored += 1
                return
            }
            let rootID = DiskID(rs)
            if !direct, !folders.insert(rootID).inserted { return }
            let options: FileManager.DirectoryEnumerationOptions =
                direct
                ? [.skipsHiddenFiles, .skipsPackageDescendants, .skipsSubdirectoryDescendants]
                : [.skipsHiddenFiles, .skipsPackageDescendants]
            var failed = [(URL, String)]()
            guard
                let walker = fm.enumerator(
                    at: root,
                    includingPropertiesForKeys: [
                        .isDirectoryKey, .isPackageKey, .isSymbolicLinkKey, .isAliasFileKey,
                    ], options: options,
                    errorHandler: { url, error in
                        let code = (error as NSError).code
                        failed.append(
                            (
                                url,
                                code == NSFileReadNoPermissionError
                                    ? "Permission denied" : "Could not list folder contents"
                            ))
                        return true
                    })
            else {
                report.issue(root, "Cannot open folder")
                if direct { report.rootUnavailable = true }
                return
            }
            while let url = walker.nextObject() as? URL {
                try checkStop(cancelled)
                autoreleasepool {
                    var s = stat()
                    guard lstat(url.path, &s) == 0 else {
                        walker.skipDescendants()
                        report.issue(url)
                        return
                    }
                    let mode = s.st_mode & S_IFMT
                    if mode == S_IFLNK || s.st_flags & UInt32(SF_DATALESS | UF_HIDDEN) != 0
                        || s.st_dev != rs.st_dev
                    {
                        if mode == S_IFDIR || mode == S_IFLNK { walker.skipDescendants() }
                        report.ignored += 1
                        return
                    }
                    if mode == S_IFDIR {
                        if direct || !recursive || (!plan.includeFolders && sourcePaths.contains(url.path))
                            || excluded.contains(url.lastPathComponent)
                            || skippedExtensions.contains(url.pathExtension.lowercased())
                            || (try? url.resourceValues(forKeys: [.isPackageKey]).isPackage) == true
                            || !folders.insert(DiskID(s)).inserted
                        {
                            walker.skipDescendants()
                        }
                        return
                    }
                    if !direct && sourcePaths.contains(url.deletingLastPathComponent().path) { return }
                    guard mode == S_IFREG, s.st_size > 0,
                        !skippedExtensions.contains(url.pathExtension.lowercased()),
                        (try? url.resourceValues(forKeys: [.isAliasFileKey]).isAliasFile) != true
                    else {
                        report.ignored += 1
                        return
                    }
                    filesVisited += 1
                    notify("Counting files", filesVisited)
                    if !direct {
                        report.compared += 1
                        guard plan.compareReferences || sizes.contains(s.st_size) else { return }
                    }
                    guard seenFiles.insert(DiskID(s)).inserted else { return }
                    let file = Entry(url, s, reference: !direct)
                    if direct {
                        report.loose.append(file)
                        sizes.insert(file.size)
                    }
                    candidates[file.size, default: []].append(file)
                }
            }
            for (path, reason) in failed {
                report.issue(path, reason)
                if direct && path.standardizedFileURL.path == root.path { report.rootUnavailable = true }
            }
        }
        notify("Counting files", 0, force: true)
        for root in sources { try visit(root, direct: true, recursive: false) }
        if report.loose.isEmpty && !plan.compareReferences { return report }
        if plan.includeFolders {
            for root in sources { try visit(root, direct: false, recursive: true) }
        }
        for ref in plan.references {
            let url = ref.standardizedFileURL.resolvingSymlinksInPath()
            if !sourcePaths.contains(url.path) { try visit(url, direct: false, recursive: true) }
        }
        let buckets = candidates.filter { $0.value.count > 1 }.sorted { $0.key < $1.key }
        candidates.removeAll()
        let total = buckets.reduce(0) { $0 + $1.value.count }
        var count = 0
        notify("Checking file contents", 0, total, force: true)
        for (_, bucket) in buckets {
            var byHash: [String: [Entry]] = [:]
            var pending = bucket
            if bucket[0].size > 512 * 1024 {
                var samples = [Data: [Entry]]()
                for file in bucket {
                    try checkStop(cancelled)
                    do {
                        let sample = try file.reading { handle -> Data in
                            let a = try handle.read(upToCount: 16384) ?? Data()
                            try handle.seek(toOffset: UInt64(file.size - 16384))
                            let b = try handle.read(upToCount: 16384) ?? Data()
                            guard a.count == 16384 && b.count == 16384 else { throw ReadIssue.stale }
                            return Data(SHA256.hash(data: a + b))
                        }
                        samples[sample, default: []].append(file)
                    } catch { report.issue(file.url) }
                }
                pending = samples.values.filter {
                    $0.count > 1 && (plan.compareReferences || $0.contains { !$0.isReference })
                }.flatMap { $0 }
                count += bucket.count - pending.count
            }
            for file in pending {
                try checkStop(cancelled)
                do {
                    let digest = try file.digest(cancelled: cancelled)
                    byHash[digest, default: []].append(file)
                } catch is CancellationError { throw CancellationError() } catch { report.issue(file.url) }
                count += 1
                notify("Checking file contents", count, total)
            }
            for (digest, matches) in byHash where matches.count > 1 {
                guard
                    let first = matches.first(where: { !$0.isReference && $0.current })
                        ?? (plan.compareReferences ? matches.first(where: { $0.current }) : nil)
                else {
                    for file in matches where !file.current {
                        report.issue(file.url, "File changed during comparison")
                    }
                    continue
                }
                var confirmed = [first]
                for file in matches where file.id != first.id {
                    try checkStop(cancelled)
                    notify("Comparing files byte by byte", count, total)
                    do {
                        if try first.identical(to: file, cancelled: cancelled) {
                            confirmed.append(file)
                        } else {
                            report.issue(file.url)
                        }
                    } catch is CancellationError { throw CancellationError() } catch { report.issue(file.url) }
                }
                if confirmed.count > 1 { report.groups.append(MatchGroup(digest: digest, files: confirmed)) }
            }
        }
        try checkStop(cancelled)
        report.groups = report.groups.filter { group in
            guard let stale = group.files.first(where: { !$0.current }) else { return true }
            report.issue(stale.url, "File changed during comparison")
            return false
        }.sorted { $0.extraBytes == $1.extraBytes ? $0.id < $1.id : $0.extraBytes > $1.extraBytes }
        report.loose.sort { $0.size == $1.size ? $0.name < $1.name : $0.size > $1.size }
        report.time = Date()
        return report
    }
}
