import AppKit
import PDFKit
import SwiftUI

@main struct WindowTests {
    @MainActor static func main() throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let f = FileManager.default
        let fixture = f.temporaryDirectory.appendingPathComponent("Pilah-UI-" + UUID().uuidString)
        let inbox = fixture.appendingPathComponent("Downloads")
        let ref = fixture.appendingPathComponent("Projects")
        for dir in [inbox, ref] { try f.createDirectory(at: dir, withIntermediateDirectories: true) }
        let names = [
            "Proposal Desember 2026.pdf", "Photo 0128.jpg", "Dokumen 14.pages",
            "Report-2024-Draft-Final-v2 (2).xlsx", "Workshop.mp4", "Creative Assets.zip", "Catatan.rtf",
            "Design webinar 26.png", "Notes.txt", "Slide.pptx", "Arsip.pdf", "Proposal (2).pages",
        ]
        for (index, name) in names.enumerated() {
            var bytes = Data(repeating: UInt8(index + 1), count: (names.count - index) * 8192)
            if index == 0 || index == 7 {
                let image = NSImage(size: NSSize(width: 640, height: 360))
                image.lockFocus()
                NSColor.systemTeal.setFill()
                NSRect(x: 0, y: 0, width: 640, height: 360).fill()
                NSColor.systemYellow.setFill()
                NSBezierPath(ovalIn: NSRect(x: 230, y: 130, width: 160, height: 160)).fill()
                image.unlockFocus()
                if index == 0 {
                    let pdf = PDFDocument()
                    pdf.insert(PDFPage(image: image)!, at: 0)
                    pdf.insert(PDFPage(image: image)!, at: 1)
                    bytes = pdf.dataRepresentation()!
                } else {
                    bytes = NSBitmapImageRep(data: image.tiffRepresentation!)!.representation(
                        using: .png, properties: [:])!
                }
            }
            try bytes.write(to: inbox.appendingPathComponent(name))
            try bytes.write(to: (index % 2 == 0 ? ref : inbox).appendingPathComponent("Salinan " + name))
        }
        let defaults = UserDefaults(suiteName: "local.pilah.test." + UUID().uuidString)!
        let model = ReviewModel(defaults: defaults)
        model.preferences = Preferences(main: [inbox], folders: [ref])
        let report = try Scanner.scan(ScanPlan(inbox: inbox, includeFolders: true, references: [ref]))
        model.apply(report)
        precondition(model.rows.count == names.count && model.selected != nil)
        model.section = .organized
        precondition(model.rows.count == 6)
        model.query = "salinan"
        precondition(model.rows.count == 6)
        model.query = "zzxxyy"
        precondition(model.rows.isEmpty)
        model.section = .loose
        precondition(model.rows.count == 18)
        model.jump(report.groups[0])
        precondition(model.selected?.id == report.groups[0].id)
        model.navigate(.organized)
        precondition(model.query == "zzxxyy" && model.rows.isEmpty)
        model.query = "salinan"
        precondition(model.rows.allSatisfy { $0.entry.name.hasPrefix("Salinan") })
        model.navigate(.duplicates)
        model.hideChecked = true
        let selected = model.rows[1].group!
        let next = model.rows[2].id
        model.selection = selected.id
        model.decide(.keep, selected)
        precondition(model.rows.count == 11 && model.selection == next && model.reviewedCount == 1)
        let restart = ReviewModel(defaults: defaults)
        restart.preferences = model.preferences
        restart.apply(report)
        precondition(restart.selection == next && restart.hideChecked && restart.kept.contains(selected.id))
        restart.section = .organized
        precondition(restart.query == "salinan")
        model.undo()
        precondition(model.rows.count == 12 && model.selection == selected.id && model.reviewedCount == 0)
        model.hideChecked = false
        model.decide(.skip, selected)
        precondition(model.selection == next && model.later.contains(selected.id) && model.reviewedCount == 0)
        model.undo()
        model.decide(.keep, selected)
        precondition(model.selection == next && model.rows.count == 12)
        model.undo()
        model.section = .photoGroups
        precondition(model.rows.count == 2)
        model.section = .duplicates
        let locals = report.groups.filter { !$0.hasReference }
        let mixed = report.groups.first { $0.hasReference }!
        let group = locals[0]
        model.toggle(group.files[0], in: group, on: true)
        model.toggle(group.files[1], in: group, on: true)
        precondition(model.draft[group.id]?.count == 1)
        model.toggle(mixed.files[1], in: mixed, on: true)
        precondition(model.draft[mixed.id] == nil)
        model.decide(.add, group)
        model.toggle(mixed.main, in: mixed, on: true)
        model.decide(.add, mixed)
        precondition(
            model.queueCount == 2 && model.reviewedCount == 2
                && model.queueBytes == mixed.main.size + group.main.size)
        model.reviewSelection()
        let snapshot = model.batch!
        precondition(snapshot.files.count == 2 && snapshot.groups.flatMap(\.kept).count == 2)
        model.removeFromQueue(mixed.main, group: mixed.id)
        model.confirm(snapshot)
        precondition(model.queueCount == 1 && !model.moving && model.batch!.files.count == 1)
        model.batch = nil
        model.start()
        precondition(model.discardPrompt && !model.busy && model.queueCount == 1)
        model.discardPrompt = false
        model.apply(report)
        precondition(!model.hasChoices && model.batch == nil && model.reviewedCount == 0)
        defaults.set([group.id], forKey: "reviewed-v1")
        let legacy = ReviewModel(defaults: defaults)
        legacy.preferences = model.preferences
        legacy.apply(report)
        precondition(legacy.label(group.id) == "Previously reviewed" && !legacy.hasChoices)
        model.selection = model.rows[0].id
        precondition(report.loose.allSatisfy { $0.current })
        print(
            "PASS · keep, skip, stable next with and without filter, undo, progress, restart, legacy marks, last-copy guard, queue edits, stale confirmation, rescan, no changes"
        )
        let hosting = NSHostingView(rootView: RootView(state: model))
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1120, height: 720), styleMask: [.borderless],
            backing: .buffered, defer: false)
        window.contentView = hosting
        window.setFrameOrigin(NSPoint(x: -5000, y: -5000))
        window.orderBack(nil)
        for dark in [false, true] {
            window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            window.setContentSize(dark ? NSSize(width: 945, height: 615) : NSSize(width: 1120, height: 720))
            RunLoop.main.run(until: Date().addingTimeInterval(0.6))
            hosting.layoutSubtreeIfNeeded()
            guard let bitmap = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else { fatalError() }
            hosting.cacheDisplay(in: hosting.bounds, to: bitmap)
            try bitmap.representation(using: .png, properties: [:])!.write(
                to: URL(fileURLWithPath: dark ? ".build/dark.png" : ".build/light.png"))
        }
        func capture<V: View>(_ view: V, _ filename: String, _ size: NSSize) throws {
            let host = NSHostingView(rootView: view)
            window.contentView = host
            window.setContentSize(size)
            RunLoop.main.run(until: Date().addingTimeInterval(0.7))
            host.layoutSubtreeIfNeeded()
            let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
            host.cacheDisplay(in: host.bounds, to: bitmap)
            try bitmap.representation(using: .png, properties: [:])!.write(
                to: URL(fileURLWithPath: ".build/" + filename + ".png"))
        }
        window.appearance = NSAppearance(named: .aqua)
        try capture(ReviewSheet(state: model, batch: snapshot), "review", NSSize(width: 650, height: 530))
        let pdf = report.loose.first { $0.name == names[0] }!
        try capture(ExpandedPreview(file: pdf), "pdf", NSSize(width: 700, height: 500))
        model.section = .photoGroups
        let picture = model.rows.first { $0.entry.name.hasSuffix("png") }!
        model.selection = picture.id
        model.toggle(picture.entry, in: picture.group!, on: true)
        try capture(RootView(state: model), "photos", NSSize(width: 1100, height: 700))
        precondition(report.loose.allSatisfy { $0.current })
        print("PASS - review list, search by reference, navigation, filters, light and dark rendering")
    }
}
