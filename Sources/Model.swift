import AppKit
import SwiftUI

func amount(_ bytes: Int64) -> String {
    bytes == 0 ? "0 bytes" : ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
}
func location(_ url: URL) -> String {
    (url.path as NSString).abbreviatingWithTildeInPath
}
func dateText(_ date: Date) -> String {
    date.formatted(.dateTime.day().month(.abbreviated).year().locale(Locale(identifier: "en_US")))
}

struct Preferences: Codable, Equatable {
    var main = ["Downloads", "Desktop"].map {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent($0, isDirectory: true)
    }
    var folders = ["Documents", "Pictures", "Movies", "Music"].map {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent($0, isDirectory: true)
    }
    var includeFolders = true
    var compareAll = false
    var plan: ScanPlan {
        ScanPlan(
            inbox: main[0], includeFolders: includeFolders, references: folders,
            additionalInboxes: Array(main.dropFirst()), compareReferences: compareAll)
    }
    func save() {
        if let data = try? JSONEncoder().encode(self) {
            UserDefaults.standard.set(data, forKey: "locations-v1")
        }
    }
    static func load() -> Preferences {
        guard let data = UserDefaults.standard.data(forKey: "locations-v1"),
            let prefs = try? JSONDecoder().decode(Preferences.self, from: data), !prefs.main.isEmpty
        else { return Preferences() }
        return prefs
    }
}

enum SectionKind: String, CaseIterable {
    case duplicates = "All duplicates"
    case photoGroups = "Duplicate photos"
    case organized = "In other folders"
    case local = "Loose copies only"
    case references = "References only"
    case checked = "Reviewed"
    case later = "Later"
    case cleanup = "Cleanup"
    case loose = "All loose files"
    case large = "Large files"
    case installers = "Installers"
    case old = "90 days or older"
    case photos = "Photos"
    case videos = "Videos"
    case docs = "Documents"
    case archives = "Archives"
    var icon: String {
        switch self {
        case .duplicates: return "square.on.square"
        case .organized: return "folder.fill"
        case .photoGroups: return "photo.on.rectangle"
        case .local: return "tray.full"
        case .references: return "folder"
        case .later: return "clock"
        case .cleanup: return "checklist"
        case .checked: return "checkmark.circle"
        case .loose: return "tray"
        case .large: return "externaldrive"
        case .installers: return "shippingbox"
        case .old: return "calendar"
        case .photos: return "photo"
        case .videos: return "film"
        case .docs: return "doc.text"
        case .archives: return "doc.zipper"
        }
    }
    var isGroup: Bool {
        [.duplicates, .organized, .photoGroups, .local, .references, .checked, .later, .cleanup].contains(self)
    }
}
enum Order: String, CaseIterable {
    case size = "Largest"
    case name = "Name A–Z"
    case date = "Newest"
    case copies = "Most copies"
}
struct Row: Identifiable {
    let id: String
    let entry: Entry
    let group: MatchGroup?
    var size: Int64 { group?.duplicateBytes ?? entry.size }
    init(group: MatchGroup, match: Entry? = nil) {
        id = group.id
        entry = match ?? group.main
        self.group = group
    }
    init(entry: Entry) {
        self.entry = entry
        id = "single-\(entry.id.device)-\(entry.id.inode)"
        group = nil
    }
    var newest: Date { group?.files.map(\.modified).max() ?? entry.modified }
    func includes(_ query: String) -> Bool {
        if query.isEmpty { return true }
        return group?.files.contains { $0.url.path.localizedCaseInsensitiveContains(query) }
            ?? entry.url.path.localizedCaseInsensitiveContains(query)
    }
}

final class StopFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var stopped = false
    func stop() { lock.withLock { stopped = true } }
    func isStopped() -> Bool { lock.withLock { stopped } }
}

struct Position: Codable {
    var query = ""
    var order = Order.size.rawValue
    var selection: String?
}
enum Decision { case keep, skip, add, reopen }
private struct ReviewUndo {
    let group: MatchGroup
    let section: SectionKind
    let kept: Bool
    let legacy: Bool
    let later: Bool
    let queued: Set<DiskID>?
    let draft: Set<DiskID>?
}

@MainActor
final class ReviewModel: ObservableObject {
    @Published var preferences = Preferences.load()
    @Published private(set) var report: Report?
    @Published var progress: ScanProgress?
    @Published var rows: [Row] = []
    @Published var foldersSheet = false
    @Published var infoSheet = false
    @Published var preview: Entry?
    @Published var message: String?
    @Published var selection: String? { didSet { savePosition() } }
    @Published var section = SectionKind.duplicates {
        didSet {
            guard oldValue != section, !switching else { return }
            switching = true
            let p = positions[section.rawValue] ?? Position()
            query = p.query
            order = Order(rawValue: p.order) ?? .size
            selection = p.selection
            switching = false
            refresh()
        }
    }
    @Published var query = "" { didSet { refresh() } }
    @Published var hideChecked = false {
        didSet {
            defaults.set(hideChecked, forKey: "pending-v2")
            refresh()
        }
    }
    @Published var order = Order.size { didSet { refresh() } }
    @Published private(set) var legacy: Set<String>
    @Published private(set) var kept: Set<String>
    @Published private(set) var later: Set<String>
    @Published private(set) var draft: Choices = [:]
    @Published private(set) var queued: Choices = [:]
    @Published private(set) var back: SectionKind?
    @Published var batch: CleanupBatch?
    @Published var outcome: CleanupOutcome?
    @Published var showOutcome = false
    @Published var moving = false
    @Published var completed = 0
    @Published var moveError: String?
    @Published var discardPrompt = false
    @Published private var last: ReviewUndo?
    private var restoredFiles = Set<DiskID>()
    private var pendingPlan: Preferences?
    private let defaults: UserDefaults
    private var switching = false
    private var positions: [String: Position] = [:]
    private(set) var sections: [SectionKind: [Row]] = [:]
    private(set) var eligibility = Eligibility()
    private var lookup: [DiskID: MatchGroup] = [:]
    private var current: StopFlag?
    private let queue = DispatchQueue(label: "local.pilah.scan", qos: .userInitiated)
    private(set) var summary = ""
    var firstRun = true

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        legacy = Set(defaults.stringArray(forKey: "reviewed-v1") ?? [])
        kept = Set(defaults.stringArray(forKey: "keep-v2") ?? [])
        later = Set(defaults.stringArray(forKey: "later-v2") ?? [])
        if let data = defaults.data(forKey: "positions-v2") {
            positions = (try? JSONDecoder().decode([String: Position].self, from: data)) ?? [:]
        }
        section = SectionKind(rawValue: defaults.string(forKey: "section-v2") ?? "") ?? .duplicates
        if section == .cleanup || (section == .references && !preferences.compareAll) { section = .duplicates }
        let p = positions[section.rawValue] ?? Position()
        query = p.query
        order = Order(rawValue: p.order) ?? .size
        selection = p.selection
        hideChecked = defaults.bool(forKey: "pending-v2")
    }

    var selected: Row? { rows.first(where: { $0.id == selection }) }
    var busy: Bool { progress != nil || moving }
    var canUndo: Bool { last != nil && !busy }
    var hasChoices: Bool { !queued.isEmpty || !draft.isEmpty }
    var reviewed: Set<String> { kept.union(legacy) }
    var reviewedCount: Int { (sections[.checked]?.count ?? 0) + queued.count }
    var queueCount: Int { queued.values.reduce(0) { $0 + $1.count } }
    var queueBytes: Int64 {
        (sections[.cleanup] ?? []).reduce(0) { $0 + Int64(queued[$1.id]?.count ?? 0) * $1.entry.size }
    }
    var canFilter: Bool { section.isGroup && ![.checked, .cleanup, .later].contains(section) }
    var scope: String {
        let names = preferences.main.map(\.lastPathComponent).joined(separator: ", ")
        return
            "\(names) · \(preferences.folders.count) reference \(preferences.folders.count == 1 ? "folder" : "folders")"
            + (preferences.includeFolders ? " + subfolders" : "")
            + (preferences.compareAll ? " · Deep scan" : " · Quick scan")
    }
    func savePosition() {
        guard !switching, report != nil else { return }
        positions[section.rawValue] = Position(query: query, order: order.rawValue, selection: selection)
        defaults.set(section.rawValue, forKey: "section-v2")
        if let data = try? JSONEncoder().encode(positions) { defaults.set(data, forKey: "positions-v2") }
    }
    func apply(_ result: Report, rules: Eligibility? = nil) {
        draft = [:]
        queued = [:]
        batch = nil
        last = nil
        eligibility = rules ?? Eligibility(result, plan: preferences.plan)
        report = result
        let groups = result.groups.map { Row(group: $0) }
        let entries = result.loose.map(Row.init(entry:))
        sections = [
            .duplicates: groups,
            .photoGroups: groups.filter { $0.group!.files.contains { $0.category == .image } },
            .organized: groups.filter { $0.group!.hasReference && !$0.group!.onlyReferences },
            .local: groups.filter { !$0.group!.hasReference },
            .references: groups.filter { $0.group!.onlyReferences },
            .loose: entries, .large: entries.filter { $0.size >= 100_000_000 },
            .old: entries.filter { $0.entry.isOld },
            .installers: entries.filter { $0.entry.category == .package },
            .photos: entries.filter { $0.entry.category == .image },
            .videos: entries.filter { $0.entry.category == .video },
            .docs: entries.filter { $0.entry.category == .document },
            .archives: entries.filter { $0.entry.category == .archive },
        ]
        lookup = [:]
        for group in result.groups { for entry in group.files { lookup[entry.id] = group } }
        updateSections()
        if section == .cleanup || (section == .references && !preferences.compareAll) { section = .duplicates }
        refresh()
    }
    func refresh() {
        guard !switching, report != nil else { return }
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let previous = selection
        let pending = canFilter && hideChecked
        let done = reviewed
        var results = (sections[section] ?? []).compactMap { row -> Row? in
            if pending && (done.contains(row.id) || queued[row.id] != nil || later.contains(row.id)) { return nil }
            if term.isEmpty { return row }
            if let group = row.group {
                guard let match = group.files.first(where: { $0.url.path.localizedCaseInsensitiveContains(term) })
                else { return nil }
                return Row(group: group, match: match)
            }
            return row.includes(term) ? row : nil
        }
        switch order {
        case .size: if section.isGroup { results.sort { $0.size > $1.size } }
        case .date:
            let times = Dictionary(uniqueKeysWithValues: results.map { ($0.id, $0.newest) })
            results.sort { times[$0.id]! > times[$1.id]! }
        case .name: results.sort { $0.entry.name.localizedStandardCompare($1.entry.name) == .orderedAscending }
        case .copies: results.sort { ($0.group?.files.count ?? 0) > ($1.group?.files.count ?? 0) }
        }
        rows = results
        let bytes = results.reduce(Int64(0)) { $0 + $1.size }
        if section.isGroup {
            summary = "\(rows.count) \(rows.count == 1 ? "group" : "groups") · \(amount(bytes)) repeated data"
        } else {
            summary = "\(rows.count) \(rows.count == 1 ? "file" : "files") · \(amount(bytes))"
        }
        if previous == nil || !rows.contains(where: { $0.id == previous }) {
            selection = rows.first?.id
        } else {
            savePosition()
        }
    }
    func group(for file: Entry) -> MatchGroup? { lookup[file.id] }
    private func updateSections() {
        let all = sections[.duplicates] ?? []
        let done = reviewed
        sections[.checked] = all.filter { done.contains($0.id) }
        sections[.later] = all.filter { later.contains($0.id) }
        sections[.cleanup] = all.filter { queued[$0.id] != nil }
    }
    private func persist() {
        defaults.set(Array(kept), forKey: "keep-v2")
        defaults.set(Array(legacy), forKey: "reviewed-v1")
        defaults.set(Array(later), forKey: "later-v2")
        updateSections()
    }
    func label(_ id: String) -> String? {
        if queued[id] != nil { return "In cleanup" }
        if later.contains(id) { return "Later" }
        if kept.contains(id) { return "Keep all" }
        if legacy.contains(id) { return "Previously reviewed" }
        return nil
    }
    func editable(_ group: MatchGroup) -> Bool {
        queued[group.id] == nil && !kept.contains(group.id) && !legacy.contains(group.id)
    }
    func toggle(_ entry: Entry, in group: MatchGroup, on: Bool) {
        guard !busy, editable(group), batch == nil else { return }
        var ids = draft[group.id] ?? []
        if on {
            ids.insert(entry.id)
            guard eligibility.allowed(ids, in: group) else { return }
        } else {
            ids.remove(entry.id)
        }
        draft[group.id] = ids.isEmpty ? nil : ids
    }
    func selectLoose(_ group: MatchGroup) {
        let ids = Set(group.files.filter { eligibility.blocks[$0.id] == nil }.map(\.id))
        guard !busy, editable(group), batch == nil, eligibility.allowed(ids, in: group) else { return }
        draft[group.id] = ids
    }
    func decide(_ action: Decision, _ group: MatchGroup) {
        guard !busy, batch == nil, let index = rows.firstIndex(where: { $0.id == group.id }) else { return }
        if action == .add {
            guard editable(group), let ids = draft[group.id], eligibility.allowed(ids, in: group) else { return }
        }
        if action != .reopen && !group.files.allSatisfy({ $0.current }) {
            message = "A file changed or moved. Scan again before reviewing this group."
            return
        }
        let id = group.id
        let after = rows.dropFirst(index + 1).map(\.id)
        let before = rows.prefix(index).map(\.id)
        last = ReviewUndo(
            group: group, section: section, kept: kept.contains(id), legacy: legacy.contains(id),
            later: later.contains(id), queued: queued[id], draft: draft[id])
        kept.remove(id)
        legacy.remove(id)
        later.remove(id)
        queued[id] = nil
        switch action {
        case .keep:
            kept.insert(id)
            message = "Keeping all \(group.files.count) copies."
        case .skip:
            later.insert(id)
            message = "Saved to Later. All copies stay in place."
        case .add:
            queued[id] = draft[id]
            message = "Added to cleanup. Nothing has moved."
        case .reopen: message = "Ready to review again."
        }
        draft[id] = nil
        persist()
        let next = (after + before).first { label($0) == nil || section == .later }
        refresh()
        if action != .reopen, let next, rows.contains(where: { $0.id == next }) {
            selection = next
        } else if action != .reopen && next == nil {
            message = (message ?? "") + " Review complete for this list."
        }
        announce()
    }
    private func announce() {
        guard let window = NSApp?.mainWindow, let message else { return }
        NSAccessibility.post(
            element: window, notification: .announcementRequested,
            userInfo: [
                .announcement: "\(message) \(reviewedCount) groups reviewed.",
                .priority: NSAccessibilityPriorityLevel.medium.rawValue,
            ])
    }
    func undo() {
        guard canUndo, let old = last, batch == nil else { return }
        let id = old.group.id
        kept.remove(id)
        legacy.remove(id)
        later.remove(id)
        if old.kept { kept.insert(id) }
        if old.legacy { legacy.insert(id) }
        if old.later { later.insert(id) }
        queued[id] = old.queued
        draft[id] = old.draft
        last = nil
        persist()
        section = old.section
        refresh()
        if rows.contains(where: { $0.id == id }) { selection = id }
        message = "Decision undone. No files moved."
        announce()
    }
    func jump(_ group: MatchGroup) {
        back = section
        section = .duplicates
        if !rows.contains(where: { $0.id == group.id }) {
            query = ""
            if !rows.contains(where: { $0.id == group.id }) { hideChecked = false }
        }
        selection = group.id
    }
    func navigate(_ target: SectionKind) {
        back = nil
        section = target
    }
    func showInFinder(_ entry: Entry) {
        guard entry.current else {
            message = "The file has changed or moved. Scan again to see its current location."
            return
        }
        NSWorkspace.shared.activateFileViewerSelecting([entry.url])
    }

    func reviewSelection() {
        guard let report, !busy, !queued.isEmpty else { return }
        batch = CleanupBatch(report: report, plan: preferences.plan, eligibility: eligibility, choices: queued)
        if batch == nil { message = "This selection is unavailable. Scan again." }
    }
    func removeFromQueue(_ file: Entry, group: String) {
        guard !busy else { return }
        queued[group]?.remove(file.id)
        if queued[group]?.isEmpty == true { queued[group] = nil }
        last = nil
        message = nil
        updateSections()
        refresh()
        if queued.isEmpty { batch = nil } else { reviewSelection() }
    }
    func confirm(_ reviewedBatch: CleanupBatch) {
        guard !busy, batch?.id == reviewedBatch.id else { return }
        moving = true
        completed = 0
        last = nil
        message = nil
        queue.async { [weak self] in
            let receipt = CleanupEngine.perform(
                reviewedBatch,
                progress: { count in
                    DispatchQueue.main.async { [weak self] in self?.completed = count }
                })
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.moving = false
                self.outcome = receipt
                self.moveError = nil
                self.showOutcome = true
                self.batch = nil
                self.queued = [:]
                self.draft = [:]
                self.invalidateAndScan()
            }
        }
    }
    func restore(_ item: TrashReceipt) {
        guard !moving, !hasChoices, outcome?.moved.contains(where: { $0.id == item.id }) == true else { return }
        current?.stop()
        current = nil
        progress = nil
        moving = true
        moveError = nil
        queue.async { [weak self] in
            do {
                try CleanupEngine.restore(item)
                DispatchQueue.main.async { [weak self] in
                    self?.moving = false
                    self?.restoredFiles.insert(item.id)
                    self?.outcome?.moved.removeAll { $0.id == item.id }
                    self?.moveError = "Restored \(item.original.name) to its original folder."
                    self?.invalidateAndScan()
                }
            } catch {
                DispatchQueue.main.async { [weak self] in
                    self?.moving = false
                    self?.moveError =
                        "Could not restore this file safely. Check Trash and the original folder in Finder."
                    self?.invalidateAndScan()
                }
            }
        }
    }
    func finishOutcome() {
        guard !moving else { return }
        showOutcome = false
        // Finder can update restored file metadata just after the original move.
        if report?.loose.contains(where: { restoredFiles.contains($0.id) && !$0.current }) == true {
            invalidateAndScan()
        }
        restoredFiles.removeAll()
    }
    private func invalidateAndScan() {
        report = nil
        sections = [:]
        rows = []
        lookup = [:]
        start()
    }
    func stop() {
        guard !moving else { return }
        current?.stop()
        current = nil
        progress = nil
        message =
            report == nil
            ? "Scan stopped. Your files are unchanged." : "Scan stopped. Showing results from the previous scan."
    }
    func discardAndScan() {
        queued = [:]
        draft = [:]
        last = nil
        updateSections()
        refresh()
        start(pendingPlan)
    }
    func start(_ replacement: Preferences? = nil) {
        guard !moving, batch == nil else { return }
        if hasChoices {
            pendingPlan = replacement
            discardPrompt = true
            return
        }
        current?.stop()
        let token = StopFlag()
        current = token
        let prefs = replacement ?? preferences
        let plan = prefs.plan
        progress = .init(stage: "Preparing folders", count: 0)
        message = nil
        queue.async { [weak self] in
            do {
                let result = try Scanner.scan(plan, cancelled: token.isStopped) { update in
                    DispatchQueue.main.async { [weak self] in
                        if self?.current === token { self?.progress = update }
                    }
                }
                DispatchQueue.main.async { [weak self] in
                    if self?.current === token {
                        self?.progress = .init(stage: "Checking protections", count: result.loose.count)
                    }
                }
                let rules = Eligibility(result, plan: plan, cancelled: token.isStopped)
                guard !token.isStopped() else { return }
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.current === token else { return }
                    if prefs != self.preferences {
                        self.preferences = prefs
                        prefs.save()
                    }
                    self.apply(result, rules: rules)
                    self.progress = nil
                    self.current = nil
                }
            } catch {
                DispatchQueue.main.async { [weak self] in
                    if self?.current === token { self?.stop() }
                }
            }
        }
    }
}
