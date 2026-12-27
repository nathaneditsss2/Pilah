import Darwin
import Foundation

@main struct CleanupTests {
    static func main() throws {
        let fm = FileManager.default
        guard let directory = realpath(fm.temporaryDirectory.path, nil) else { fatalError() }
        defer { free(directory) }
        let base = URL(fileURLWithPath: String(cString: directory)).appendingPathComponent("Pilah-dummy-\(UUID())")
        let source = base.appendingPathComponent("Source")
        let ref = base.appendingPathComponent("Organized")
        let localBin = base.appendingPathComponent("FakeTrash")
        let sync = base.appendingPathComponent("Dropbox-Company")
        for dir in [source, ref, localBin, sync] {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        let plan = ScanPlan(
            inbox: source, includeFolders: true, references: [ref], additionalInboxes: [sync],
            compareReferences: true)
        func make(_ dir: URL, _ name: String, _ value: String) throws -> URL {
            let url = dir.appendingPathComponent(name)
            try Data(value.utf8).write(to: url, options: .withoutOverwriting)
            return url
        }
        let a = try make(source, "loose A", "First")
        let b = try make(source, "loose B", "First")
        let c = try make(ref, "protected", "First")
        let d = try make(source, "second A", "Second")
        _ = try make(source, "second B", "Second")
        _ = try make(ref, "ref A", "all refs")
        _ = try make(ref, "ref B", "all refs")
        _ = try make(sync, "synced", "First")
        let hard = try make(source, "hard", "First")
        try fm.linkItem(at: hard, to: ref.appendingPathComponent("hard2"))
        let fork = try make(source, "metadata", "First")
        let status = "data".withCString { setxattr(fork.path, "com.apple.ResourceFork", $0, 4, 0, 0) }
        precondition(status == 0)
        let report = try Scanner.scan(plan)
        let rules = Eligibility(report, plan: plan)
        let first = report.groups.first { $0.files.contains { $0.url.path == a.path } }!
        let second = report.groups.first { $0.files.contains { $0.url.path == d.path } }!
        let only = report.groups.first(where: \.onlyReferences)!
        let byName = Dictionary(uniqueKeysWithValues: first.files.map { ($0.name, $0.id) })
        let ids = Set([byName["loose A"]!, byName["loose B"]!])
        precondition(rules.allowed(ids, in: first))
        precondition(!rules.allowed(Set(second.files.map(\.id)), in: second))
        precondition(!rules.allowed([], in: first))
        precondition(!rules.allowed([only.main.id], in: only) && rules.possible[only.id, default: 0] == 0)
        for entry in first.files where !ids.contains(entry.id) {
            precondition(!rules.allowed([entry.id], in: first))
        }
        var overlap = plan
        overlap.references.append(base)
        precondition(!Eligibility(report, plan: overlap).allowed(ids, in: first))
        let pick: Choices = [first.id: ids]
        var partial = report
        partial.issue(ref)
        precondition(CleanupBatch(report: partial, plan: plan, eligibility: rules, choices: pick) == nil)
        precondition(CleanupBatch(report: report, plan: plan, eligibility: rules, choices: ["wrong": ids]) == nil)
        let batch = CleanupBatch(report: report, plan: plan, eligibility: rules, choices: pick)!
        precondition(batch.files.count == 2 && batch.groups[0].keeper.url.path == c.path && batch.size == 10)
        let denied = CleanupEngine.perform(batch, move: { _ in throw CocoaError(.fileWriteNoPermission) })
        precondition(denied.moved.isEmpty && denied.stopped != nil && denied.pendingCount == 2)
        var calls = 0
        let part = CleanupEngine.perform(
            batch,
            move: { path in
                calls += 1
                guard calls == 1 else { throw CocoaError(.fileWriteNoPermission) }
                let dest = localBin.appendingPathComponent(path.lastPathComponent)
                try fm.moveItem(at: path, to: dest)
                return dest
            })
        precondition(part.moved.count == 1 && part.pendingCount == 1 && part.stopped != nil)
        let item = part.moved[0]
        let replacement = try make(source, item.original.name, "replacement")
        do {
            try CleanupEngine.restore(item)
            fatalError("overwrote replacement")
        } catch {}
        let data = try Data(contentsOf: replacement)
        precondition(data == Data("replacement".utf8))
        try fm.moveItem(at: replacement, to: base.appendingPathComponent("new copy"))
        try CleanupEngine.restore(item)
        let restored = try Data(contentsOf: a)
        precondition(restored == Data("First".utf8) && fm.fileExists(atPath: b.path))
        let stale = CleanupEngine.perform(batch, move: { _ in fatalError("changed target") })
        precondition(stale.moved.isEmpty && stale.stopped != nil)
        let refreshed = try Scanner.scan(plan)
        // A stale item in the last group must stop the full batch before the first operation.
        let combined = CleanupBatch(
            report: refreshed, plan: plan, eligibility: Eligibility(refreshed, plan: plan),
            choices: [first.id: ids, second.id: [second.main.id]])!
        let beforeChange = CleanupBatch(
            report: refreshed, plan: plan, eligibility: Eligibility(refreshed, plan: plan), choices: pick)!
        try fm.moveItem(at: c, to: base.appendingPathComponent("old reference"))
        try fm.createSymbolicLink(at: c, withDestinationURL: b)
        precondition(
            CleanupEngine.perform(combined, move: { _ in fatalError("stale batch moved") }).pendingCount == 3)
        let missing = CleanupEngine.perform(beforeChange, move: { _ in fatalError("missing keeper") })
        precondition(missing.moved.isEmpty && missing.stopped != nil)
        let fresh = try Scanner.scan(plan)
        let check = CleanupBatch(
            report: fresh, plan: plan, eligibility: Eligibility(fresh, plan: plan),
            choices: [second.id: [second.main.id]])!
        try Data("CHANGED".utf8).write(to: second.files[1].url)
        precondition(CleanupEngine.perform(check, move: { _ in fatalError("changed survivor") }).moved.isEmpty)
        print(
            "PASS · protected folders, hard links, resource fork, cloud paths, last copy, incomplete scan, failed & partial batch, collision-safe restore, stale selection, keeper changed or replaced"
        )
        if CommandLine.arguments.contains("--native-trash") {
            let dummy = "Pilah-disposable-\(UUID()).txt"
            let content = "Synthetic file for \(dummy)"
            let loose = try make(source, dummy, content)
            let saved = try make(ref, dummy, content)
            let clean = try Scanner.scan(plan)
            let group = clean.groups.first { $0.main.name == dummy }!
            let test = CleanupBatch(
                report: clean, plan: plan, eligibility: Eligibility(clean, plan: plan),
                choices: [group.id: [group.main.id]])!
            precondition(test.files.count == 1 && test.files[0].url.path == loose.path)
            let result = CleanupEngine.perform(test)
            guard let receipt = result.moved.first, let dest = receipt.destination else {
                print("Native Trash blocked:", result.stopped ?? "Trash did not return a URL")
                exit(2)
            }
            let preserved = try Data(contentsOf: saved)
            precondition(!fm.fileExists(atPath: loose.path) && preserved == Data(content.utf8))
            print("PASS · native Trash for one dummy, keeper intact, destination returned", dest.lastPathComponent)
            try CleanupEngine.restore(receipt)
            let original = try Data(contentsOf: loose)
            precondition(original == preserved)
            print("PASS · restored dummy from native Trash")
        }
    }
}
