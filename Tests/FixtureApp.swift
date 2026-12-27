import AppKit
// Stand-alone UI testing with an isolated preference store and fresh dummy files.
import SwiftUI

@main struct FixtureApp: App {
    @StateObject var model = ReviewModel(defaults: UserDefaults(suiteName: "pilah-test-\(UUID())")!)
    var body: some Scene {
        Window("PilahCheck · Dummy files only", id: "fixtures") {
            RootView(state: model).environment(\.locale, Locale(identifier: "en_US")).onAppear {
                guard model.firstRun else { return }
                model.firstRun = false
                do {
                    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("Pilah-GUI-\(UUID())")
                    let inbox = dir.appendingPathComponent("Inbox")
                    let saved = dir.appendingPathComponent("Reference")
                    for d in [inbox, saved] {
                        try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
                    }
                    let name = "Pilah-Test-\(UUID().uuidString.prefix(8))"
                    for (i, title) in ["Blue", "Amber", "Violet"].enumerated() {
                        let data = Data(String(repeating: "\(title) \(name) ", count: 100 - i * 25).utf8)
                        try data.write(
                            to: saved.appendingPathComponent("\(title) original.txt"), options: .withoutOverwriting
                        )
                        try data.write(
                            to: inbox.appendingPathComponent("\(name)-\(title).txt"), options: .withoutOverwriting)
                        if i == 0 {
                            try data.write(
                                to: inbox.appendingPathComponent("\(name)-\(title)-extra.txt"),
                                options: .withoutOverwriting)
                        }
                    }
                    model.preferences = Preferences(main: [inbox], folders: [saved])
                    model.start()
                } catch { fatalError("Could not create test fixture") }
            }
        }.defaultSize(width: 1100, height: 720)
    }
}
