import AppKit
import SwiftUI

private struct ReviewPath: View {
    let file: Entry
    let keeper: Entry
    let selected: Bool
    let remove: () -> Void
    @State private var caution = ""
    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: selected ? "trash" : "lock.fill").foregroundStyle(selected ? Color.red : good)
            VStack(alignment: .leading, spacing: 3) {
                Text(
                    selected
                        ? "Move to Trash · \(amount(file.size))"
                        : file.id == keeper.id ? "Keep · verified copy" : "Keep"
                )
                .font(.system(size: 12, weight: .semibold))
                Text(verbatim: file.url.path).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                if !caution.isEmpty {
                    Label(caution, systemImage: "exclamationmark.triangle").font(.callout).foregroundStyle(sub)
                }
            }
            Spacer()
            if selected {
                Button("Remove", action: remove).accessibilityLabel("Remove \(file.url.path) from cleanup")
            }
        }.padding(.vertical, 6)
            .task(id: keeper.id) {
                guard selected else { return }
                caution = await Task.detached(priority: .utility) {
                    let keys: Set<URLResourceKey> = [.tagNamesKey, .localizedLabelKey]
                    guard let left = try? file.url.resourceValues(forKeys: keys),
                        let right = try? keeper.url.resourceValues(forKeys: keys),
                        let a = try? FileManager.default.attributesOfItem(atPath: file.url.path),
                        let b = try? FileManager.default.attributesOfItem(atPath: keeper.url.path)
                    else { return "Metadata could not be compared." }
                    var differences: [String] = []
                    if left.tagNames != right.tagNames || left.localizedLabel != right.localizedLabel {
                        differences.append("Finder tags")
                    }
                    if a[.posixPermissions] as? NSNumber != b[.posixPermissions] as? NSNumber {
                        differences.append("permissions")
                    }
                    if file.modified != keeper.modified || file.created != keeper.created {
                        differences.append("dates")
                    }
                    return differences.isEmpty ? "" : "Differences in " + differences.joined(separator: ", ")
                }.value
            }
    }
}

struct ReviewSheet: View {
    @ObservedObject var state: ReviewModel
    let batch: CleanupBatch
    @State private var confirmation: CleanupBatch?
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Review selection").font(.title.bold())
            Text(
                "\(batch.files.count) selected · \(amount(batch.size)) · \(batch.groups.count) \(batch.groups.count == 1 ? "group" : "groups")"
            )
            .font(.headline).monospacedDigit()
            Text(
                "Check every path. Matching contents can have different tags, permissions or other metadata. Nothing moves until you confirm."
            ).foregroundStyle(sub)
            Divider()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    ForEach(batch.groups) { group in
                        ForEach(group.selected) { file in
                            ReviewPath(file: file, keeper: group.keeper, selected: true) {
                                state.removeFromQueue(file, group: group.id)
                            }
                        }
                        ForEach(group.kept) { file in
                            ReviewPath(file: file, keeper: group.keeper, selected: false) {}
                        }
                        Divider()
                    }
                }.padding(.trailing, 8)
            }
            Text(
                "Trash still uses disk space. APFS clones and compression may reduce savings. Pilah never empties Trash."
            ).font(.callout).foregroundStyle(sub)
            if state.moving {
                ProgressView(
                    "Checking and moving files · \(state.completed) of \(batch.files.count)",
                    value: Double(state.completed), total: Double(batch.files.count))
            } else {
                HStack {
                    Button("Back to review") { state.batch = nil }.keyboardShortcut(.cancelAction)
                    Spacer()
                    Button("Move to Trash…", role: .destructive) { confirmation = batch }
                }.controlSize(.large)
            }
        }.padding(22).frame(width: 650, height: 530).background(rail)
            .interactiveDismissDisabled(state.moving)
            .alert(
                "Move selected files to Trash?",
                isPresented: Binding(get: { confirmation != nil }, set: { if !$0 { confirmation = nil } }),
                presenting: confirmation
            ) { frozen in
                Button("Cancel", role: .cancel) {}.keyboardShortcut(.defaultAction)
                Button("Move to Trash", role: .destructive) { state.confirm(frozen) }
            } message: { frozen in
                Text(
                    "Move \(frozen.files.count) selected \(frozen.files.count == 1 ? "file" : "files") (\(amount(frozen.size))) to Trash? Pilah will recheck the copies and stop if a check fails. Unqueued selections will clear."
                )
            }
    }
}

struct OutcomeSheet: View {
    @ObservedObject var state: ReviewModel
    let result: CleanupOutcome
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(result.stopped == nil ? "Cleanup results" : "Cleanup stopped").font(.title2.bold())
            Text("\(result.moved.count) in Trash · \(amount(result.bytes)) · \(result.pendingCount) not moved")
                .font(.headline)
            if let stop = result.stopped { Text(verbatim: stop).textSelection(.enabled) }
            if let error = state.moveError { Text(error).foregroundStyle(sub) }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    ForEach(result.moved) { receipt in
                        Text(verbatim: receipt.original.url.path).textSelection(.enabled).fixedSize(
                            horizontal: false, vertical: true)
                        if let url = receipt.destination {
                            HStack {
                                Button("Show in Trash") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                                Button("Put back") { state.restore(receipt) }.disabled(
                                    state.moving || state.hasChoices)
                            }
                        } else {
                            Text("Open Trash in Finder to recover this file.")
                        }
                        Divider()
                    }
                }
            }
            if state.hasChoices { Text("Clear your new selections before putting files back.") }
            if state.moving { ProgressView().controlSize(.small) }
            Text(
                "These results are available until the next cleanup or quit. You can also recover items in Finder while they remain in Trash."
            ).foregroundStyle(sub)
            HStack {
                Spacer()
                Button("Done") { state.finishOutcome() }.disabled(state.moving).keyboardShortcut(.cancelAction)
            }
        }.padding(22).frame(width: 600, height: 460).background(rail).interactiveDismissDisabled(state.moving)
    }
}
