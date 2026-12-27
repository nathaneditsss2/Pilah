import AppKit
import SwiftUI

struct SummarySheet: View {
    let report: Report
    let possible: Int64
    let selected: Int64
    let retry: () -> Void
    @Environment(\.dismiss) var dismiss
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Scan details").font(.title2.bold())
            ScrollView {
                VStack(alignment: .leading, spacing: 15) {
                    Text(
                        report.time.formatted(
                            .dateTime.month(.wide).day().year().hour().minute().locale(Locale(identifier: "en_US"))
                        )
                    ).foregroundStyle(sub)
                    Grid(alignment: .leading, horizontalSpacing: 32, verticalSpacing: 8) {
                        GridRow {
                            Text("Loose files")
                            Text(report.loose.count.formatted())
                        }
                        GridRow {
                            Text("Reference files")
                            Text(report.compared.formatted())
                        }
                        GridRow {
                            Text("Duplicate groups")
                            Text(report.groups.count.formatted())
                        }
                        GridRow {
                            Text("Repeated data")
                            Text(amount(report.groups.reduce(0) { $0 + $1.duplicateBytes }))
                        }
                        GridRow {
                            Text("Eligible size estimate")
                            Text(amount(possible))
                        }
                        GridRow {
                            Text("Queued for cleanup")
                            Text(amount(selected))
                        }
                        GridRow {
                            Text("Skipped items")
                            Text(report.ignored.formatted())
                        }
                        GridRow {
                            Text("Read issues")
                            Text(report.inaccessible.formatted())
                        }
                    }.monospacedDigit()
                    Text(
                        "Repeated data counts all identical copies beyond one. Eligible size excludes protected files and reserves a survivor. Neither figure guarantees free space. Trash still occupies storage and APFS copies may share space."
                    )
                    Text(
                        "The scanner skips hidden files, empty files, links, selected system and development folders, Photos libraries and online-only cloud files."
                    ).foregroundStyle(sub)
                    if report.inaccessible > 0 {
                        Divider()
                        Text("Locations to check").font(.headline)
                        Text(
                            "Some items changed or could not be read. Check Pilah in System Settings → Privacy & Security → Files and Folders, then scan again. Up to 20 locations are shown."
                        ).foregroundStyle(sub)
                        ForEach(Array(report.issues.enumerated()), id: \.offset) { _, issue in
                            VStack(alignment: .leading) {
                                Text(issue.reason).font(.headline)
                                Text(location(issue.url)).font(.callout).textSelection(.enabled)
                            }
                        }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(.trailing, 10)
            }
            HStack {
                if report.inaccessible > 0 {
                    Button("Retry scan") {
                        dismiss()
                        retry()
                    }
                }
                Spacer()
                Button("Close") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }.padding(22).frame(width: 510, height: 485)
    }
}

struct RootView: View {
    @ObservedObject var state: ReviewModel
    var hint: String? {
        switch state.section {
        case .cleanup: return "Review selection shows every path before anything moves. The queue clears on quit."
        case .later: return "Skipped groups stay here until you make a decision."
        case .checked: return "Kept and previously reviewed groups. None of these files will move."
        case .old: return "Created and last modified at least 90 days ago. You may still use these files."
        case .large: return "Loose files of at least 100 MB."
        case .photoGroups: return "Only exact copies are shown. Edited or visually similar photos are excluded."
        case .organized: return "Each group has a loose file and an identical copy in a reference folder."
        case .references: return "All copies are in reference folders."
        case .local: return "All copies are loose files in your source folders."
        default: return nil
        }
    }
    var body: some View {
        HStack(spacing: 0) {
            SideRail(state: state).disabled(state.busy)
            Divider()
            VStack(spacing: 0) {
                Top(state: state)
                Divider()
                if !state.busy {
                    HStack {
                        if let back = state.back { Button("Back to \(back.rawValue)") { state.navigate(back) } }
                        Text(state.scope).foregroundStyle(sub).lineLimit(1).truncationMode(.middle).help(
                            state.scope)
                        Button("Edit") { state.foldersSheet = true }.buttonStyle(.link)
                        Spacer()
                        if state.outcome != nil { Button("Last cleanup") { state.showOutcome = true } }
                        if state.canUndo { Button("Undo decision") { state.undo() } }
                    }.font(.callout).padding(.horizontal, 18).frame(height: 34).background(rail)
                }
                if let progress = state.progress {
                    Waiting(progress: progress)
                } else {
                    if let message = state.message {
                        HStack {
                            Text(message)
                            Spacer()
                            Button("Close") { state.message = nil }
                        }
                        .padding(10).background(ink.opacity(0.08))
                    }
                    if let r = state.report {
                        if r.inaccessible > 0 {
                            Button {
                                state.infoSheet = true
                            } label: {
                                HStack {
                                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                                    Text("Incomplete scan · \(r.inaccessible) unreadable · Cleanup paused")
                                    Spacer()
                                    Text("View details").foregroundStyle(ink)
                                    Image(systemName: "chevron.right").foregroundStyle(ink)
                                }.padding(.vertical, 9).padding(.horizontal, 18).background(
                                    Color.orange.opacity(0.1)
                                ).contentShape(Rectangle())
                            }.buttonStyle(.plain)
                        }
                        if let hint {
                            Text(hint).font(.callout).foregroundStyle(sub).frame(
                                maxWidth: .infinity, alignment: .leading
                            ).padding(.horizontal, 16).padding(.vertical, 8).background(rail)
                        }
                        HSplitView {
                            ResultList(state: state)
                            if let row = state.selected {
                                Details(state: state, row: row).id(row.id)
                            } else {
                                ContentUnavailableView {
                                    Label(
                                        state.canFilter && state.hideChecked && state.rows.isEmpty
                                            ? "No pending groups here"
                                            : state.rows.isEmpty ? "No files to show" : "Select a file",
                                        systemImage: "doc.text.magnifyingglass")
                                } description: {
                                    if state.canFilter && state.hideChecked && state.query.isEmpty {
                                        Text("Check Later for skipped groups or review your cleanup selection.")
                                    } else {
                                        Text(
                                            "Try another category, change your search or check your scan folders.")
                                    }
                                } actions: {
                                    if state.canFilter && state.hideChecked {
                                        Button("Show all") { state.hideChecked = false }
                                    } else {
                                        Button("Scan folders") { state.foldersSheet = true }
                                    }
                                }.frame(maxWidth: .infinity, maxHeight: .infinity)
                            }
                        }
                    } else {
                        ContentUnavailableView(
                            "Ready to check for duplicates", systemImage: "square.on.square",
                            description: Text("Choose Scan folders or start a scan."))
                    }
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity).background(canvas)
        }
        .frame(minWidth: 935, minHeight: 590)
        .tint(ink)
        .sheet(isPresented: $state.foldersSheet) { FolderSheet(state: state, draft: state.preferences) }
        .sheet(isPresented: $state.infoSheet) {
            if let r = state.report {
                SummarySheet(
                    report: r, possible: state.eligibility.possible.values.reduce(0, +),
                    selected: state.queueBytes, retry: { state.start() })
            }
        }
        .alert("Clear selections and scan again?", isPresented: $state.discardPrompt) {
            Button("Cancel", role: .cancel) {}
            Button("Clear and scan") { state.discardAndScan() }
        } message: {
            Text("This clears the cleanup queue and checked files. Your files stay where they are.")
        }
        .sheet(
            isPresented: Binding(
                get: { state.batch != nil || state.showOutcome },
                set: { show in
                    if !show && !state.moving {
                        state.batch = nil
                        state.showOutcome = false
                    }
                })
        ) {
            if let batch = state.batch {
                ReviewSheet(state: state, batch: batch)
            } else if let result = state.outcome {
                OutcomeSheet(state: state, result: result)
            }
        }
        .sheet(item: $state.preview) { file in
            VStack(spacing: 12) {
                HStack {
                    Text(file.name).lineLimit(1).truncationMode(.middle).font(.headline)
                    Spacer()
                    Button("Close") { state.preview = nil }.keyboardShortcut(.cancelAction)
                }
                if file.current {
                    ExpandedPreview(file: file)
                } else {
                    ContentUnavailableView {
                        Label("File changed", systemImage: "exclamationmark.triangle")
                    } description: {
                        Text("Scan again to check the latest copy.")
                    } actions: {
                        Button("Scan again") {
                            state.preview = nil
                            state.start()
                        }
                    }
                }
                Text(location(file.url)).textSelection(.enabled).lineLimit(2).foregroundStyle(sub)
            }.padding(18).frame(width: 720, height: 515)
        }
    }
}

#if !PILAH_TEST
    @main
    struct PilahApp: App {
        @StateObject private var model = ReviewModel()
        var body: some Scene {
            Window("Pilah", id: "main") {
                RootView(state: model)
                    .environment(\.locale, Locale(identifier: "en_US"))
                    .onAppear {
                        if model.firstRun {
                            model.firstRun = false
                            model.start()
                        }
                    }
            }
            .windowResizability(.contentMinSize)
            .defaultSize(width: 1130, height: 740)
            .commands {
                CommandGroup(replacing: .newItem) {}
                CommandMenu("Review") {
                    Button("Undo decision") { model.undo() }.disabled(!model.canUndo).keyboardShortcut(
                        "z", modifiers: [.command, .shift])
                    Button("Keep all") { if let g = model.selected?.group { model.decide(.keep, g) } }
                        .disabled(
                            (model.selected?.group.map { !model.editable($0) } ?? true) || model.busy
                                || model.batch != nil
                        ).keyboardShortcut("k")
                    Button("Skip for later") { if let g = model.selected?.group { model.decide(.skip, g) } }
                        .disabled(
                            (model.selected?.group.map { !model.editable($0) } ?? true) || model.busy
                                || model.batch != nil
                        ).keyboardShortcut("l")
                    Button("Review selection") { model.reviewSelection() }.disabled(
                        model.busy || model.queued.isEmpty
                    ).keyboardShortcut("j")
                    Divider()
                    Button("Scan folders") { model.foldersSheet = true }.disabled(model.busy).keyboardShortcut(
                        ",", modifiers: .command)
                    Button("Scan details") { model.infoSheet = true }.disabled(model.report == nil || model.busy)
                        .keyboardShortcut("i")
                }
            }
        }
    }
#endif
