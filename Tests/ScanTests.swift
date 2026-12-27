import Foundation
@main struct ScanTests {
    static func main() throws {
        let fm = FileManager.default
        if CommandLine.arguments.contains("--measure") {
            let base = fm.homeDirectoryForCurrentUser
            let paths = CommandLine.arguments.dropFirst(2).filter { !$0.hasPrefix("--") }.map { base.appendingPathComponent($0) }
            let report = try Scanner.scan(ScanPlan(inbox:base.appendingPathComponent("Downloads"), includeFolders:true, references:paths,additionalInboxes:CommandLine.arguments.contains("--desktop") ? [base.appendingPathComponent("Desktop")] : []))
            print("Loose",report.loose.count,"reference files",report.compared,"skipped",report.ignored,"inaccessible",report.inaccessible)
            for subset in [report.groups,report.groups.filter(\.hasReference)] {
                print("Groups",subset.count,"extra files",subset.reduce(0) { $0 + $1.extraCount }, "extra bytes",subset.reduce(0) { $0 + $1.extraBytes })
            }
            print("Images",report.groups.filter{$0.main.category == .image}.count)
            return
        }
        let base = fm.temporaryDirectory.appendingPathComponent("Pilah-Fixture-"+UUID().uuidString)
        let inbox = base.appendingPathComponent("Inbox")
        let ref = base.appendingPathComponent("Reference")
        for dir in ["Inbox/Sub","Reference/Sub","Reference/node_modules","Reference/Skip.app"] {
            try fm.createDirectory(at: base.appendingPathComponent(dir), withIntermediateDirectories:true)
        }
        func make(_ path:String, _ text:String) throws {
            try Data(text.utf8).write(to:base.appendingPathComponent(path),options:.withoutOverwriting)
        }
        try make("Inbox/Alpha.txt","abcdef")
        try make("Inbox/Other.txt","abcdeF")
        try make("Inbox/Empty","")
        try make("Inbox/Empty two","")
        try make("Inbox/.hidden","abcdef")
        try make("Inbox/Unfinished.part","abcdef")
        try make("Inbox/Sub/My file","abcdef")
        try make("Reference/Sub/Copy.txt","abcdef")
        try make("Reference/Sub/No.1","abcxef")
        try make("Reference/Sub/No.2","abcxef")
        try make("Reference/node_modules/no","abcdef")
        try make("Reference/Skip.app/no","abcdef")
        try make("Inbox/One","same!")
        try make("Inbox/Two","same!")
        try make("Inbox/Three","same!")
        try fm.linkItem(at: inbox.appendingPathComponent("One"),to:inbox.appendingPathComponent("Linked"))
        try fm.createSymbolicLink(at: inbox.appendingPathComponent("Link"),withDestinationURL:inbox.appendingPathComponent("One"))
        try fm.createSymbolicLink(at: ref.appendingPathComponent("Loop"),withDestinationURL:ref)
        let flat = ScanPlan(inbox:inbox,includeFolders:false,references:[])
        let plan = ScanPlan(inbox:inbox,includeFolders:true,references:[ref,ref,ref.appendingPathComponent("Sub")])
        let simple = try Scanner.scan(flat)
        precondition(simple.groups.count == 1 && simple.groups[0].files.count == 3 && simple.groups[0].extraCount == 2)
        let result = try Scanner.scan(plan)
        precondition(result.loose.count == 5 && result.groups.count == 2)
        precondition(result.groups[0].extraBytes == 10 && result.groups[1].extraBytes == 6)
        precondition(result.groups[1].hasReference && result.groups[1].files.count == 3)
        precondition(result.groups[1].digest == "bef57ec7f53a6d40beb640a780a639c83bc29ac8a9816f1fc6c5c6dcd93c4721")
        var full = plan
        full.compareReferences = true
        let all = try Scanner.scan(full)
        precondition(all.groups.count == 3 && all.groups.filter(\.onlyReferences).count == 1)
        try make("Extra","separate")
        let desktop = base.appendingPathComponent("Desktop")
        try fm.createDirectory(at:desktop,withIntermediateDirectories:false)
        try make("Desktop/Other","abcdeF")
        let two = try Scanner.scan(ScanPlan(inbox:inbox,includeFolders:false,references:[],additionalInboxes:[desktop]))
        precondition(two.groups.count == 2 && two.loose.count == 6)
        let check = try Scanner.scan(plan)
        precondition(result.groups.map(\.id) == check.groups.map(\.id))
        let a = result.groups[1].main
        let b = result.loose.first { $0.name == "Other.txt" }!
        let different = try a.identical(to:b,cancelled:{false})
        precondition(!different)
        do { _ = try Scanner.scan(plan, cancelled:{true}); fatalError("cancellation") } catch is CancellationError {}
        let missing = try Scanner.scan(ScanPlan(inbox:base.appendingPathComponent("missing"),includeFolders:true,references:[]))
        precondition(missing.rootUnavailable)
        try make("Inbox/Added","abcdef")
        let more = try Scanner.scan(plan)
        precondition(more.groups.first(where: { $0.hasReference })!.id != result.groups[1].id)
        let changed = inbox.appendingPathComponent("Alpha.txt")
        let h = try FileHandle(forWritingTo:changed)
        try h.seekToEnd()
        try h.write(contentsOf:Data("!".utf8))
        try h.close()
        precondition(!a.current)
        do { _ = try a.digest(cancelled:{false}); fatalError("stale") } catch is CancellationError { fatalError() } catch {}
        let block = String(repeating:"z",count:600000)
        try make("Inbox/Big",block+"b"+block)
        try make("Reference/NotBig",block+"a"+block)
        try make("Reference/BigCopy",block+"b"+block)
        let big = try Scanner.scan(plan)
        precondition(big.groups[0].files.count == 2 && big.groups[0].extraBytes == 1200001)
        print("PASS — exact matches, filenames, hidden/zero/temporary files, symlink loop, hardlink, reference-only, nested & overlapping roots, digest, review identity, bytes, stale data, unavailable roots and cancellation")
    }
}
