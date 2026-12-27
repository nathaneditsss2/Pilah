import Foundation

@main struct ScaleTests {
    @MainActor static func main() throws {
        for count in [10000, 100000] {
            var value = stat()
            value.st_size = 1000
            let defaults = UserDefaults(suiteName: "local.pilah.test.\(UUID())")!
            let model = ReviewModel(defaults: defaults)
            var report = Report()
            for i in 1...count {
                value.st_ino = ino_t(i)
                report.loose.append(Entry(URL(fileURLWithPath: "/dummy/Photo-\(i).png"), value, reference: false))
            }
            let start = Date()
            model.apply(report)
            model.section = .loose
            precondition(model.rows.count == count)
            let before = Date()
            model.query = "Photo-1"
            model.query = "Photo-\(count).png"
            let elapsed = Date().timeIntervalSince(before)
            precondition(model.rows.count == 1 && model.selected?.entry.name == "Photo-\(count).png")
            print(
                "PASS · \(count) synthetic files · apply \(before.timeIntervalSince(start))s, two searches \(elapsed)s"
            )
        }
    }
}
