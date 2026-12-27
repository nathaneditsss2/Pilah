import AppKit
import QuickLookThumbnailing
import SwiftUI

struct ReadOnlyPreview: View {
    let file: Entry
    let large: Bool
    @State private var image: NSImage?
    @State private var changed = false
    @State private var loading = false
    @State private var iconOnly = false

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 12).fill(ink.opacity(0.045))
            if changed {
                Label("File changed. Scan again.", systemImage: "exclamationmark.triangle")
            } else if loading {
                ProgressView().controlSize(.small)
            } else if let image {
                Image(nsImage: image).resizable().interpolation(.high).scaledToFit()
                    .frame(maxWidth: iconOnly ? 86 : .infinity, maxHeight: iconOnly ? 86 : .infinity)
                    .padding(10).accessibilityLabel(file.name)
            }
            if iconOnly && !loading && !changed {
                VStack {
                    Spacer()
                    Text("No preview available").font(.callout).foregroundStyle(sub).padding(.bottom, 10)
                }
            }
            if !large {
                VStack {
                    Spacer()
                    HStack {
                        Text(file.url.pathExtension.uppercased().prefix(10)).font(.system(size: 10, weight: .bold))
                            .foregroundStyle(sub)
                        Spacer()
                        if !iconOnly && !loading && !changed {
                            Image(systemName: "arrow.up.left.and.arrow.down.right").foregroundStyle(sub)
                        }
                    }.padding(12)
                }
            }
        }
        .task(id: file.url) {
            image = nil
            guard file.current else {
                changed = true
                return
            }
            changed = false
            loading = true
            let side: CGFloat = large ? 1600 : 420
            let request = QLThumbnailGenerator.Request(
                fileAt: file.url, size: CGSize(width: side, height: side), scale: 1,
                representationTypes: .thumbnail)
            let canPreview = [.image, .video, .document].contains(file.category)
            let preview =
                canPreview ? try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request) : nil
            guard !Task.isCancelled else { return }
            iconOnly = preview == nil
            image = preview?.nsImage ?? NSWorkspace.shared.icon(forFile: file.url.path)
            changed = !file.current
            loading = false
        }
    }
}

struct LocationRow: View {
    let file: Entry
    @ObservedObject var state: ReviewModel
    var group: MatchGroup? = nil
    var checked: Bool {
        guard let group else { return false }
        return (state.queued[group.id] ?? state.draft[group.id] ?? []).contains(file.id)
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                if let group, state.eligibility.blocks[file.id] == nil, state.editable(group) {
                    let next = (state.draft[group.id] ?? []).union([file.id])
                    let finalCopy = !checked && !state.eligibility.allowed(next, in: group)
                    Toggle(
                        finalCopy ? "Keep one" : "Select loose copy",
                        isOn: Binding(get: { checked }, set: { state.toggle(file, in: group, on: $0) })
                    )
                    .toggleStyle(.checkbox).disabled(finalCopy)
                    .accessibilityLabel("Select \(file.url.path) for cleanup")
                } else if checked {
                    Label("In cleanup", systemImage: "checklist").foregroundStyle(ink)
                } else {
                    Label(
                        file.isReference ? "Protected reference" : group == nil ? "Loose file" : "Keep",
                        systemImage: file.isReference ? "lock.fill" : "tray.fill"
                    )
                    .fontWeight(.semibold)
                }
                Text("·").foregroundStyle(sub)
                Text(dateText(file.modified)).foregroundStyle(sub).help("Date modified")
                Spacer()
                Button {
                    state.preview = file
                } label: {
                    Image(systemName: "eye")
                }
                .accessibilityLabel("Preview \(file.name)").help("Preview \(file.name)").controlSize(.small)
                Button {
                    state.showInFinder(file)
                } label: {
                    Label("Finder", systemImage: "magnifyingglass")
                }.help("Reveal file in Finder").accessibilityLabel("Reveal \(file.name) in Finder").controlSize(
                    .small)
            }.font(.system(size: 12)).foregroundStyle(file.isReference ? ink : sub)
            Text(file.name).font(.system(size: 14, weight: .semibold)).textSelection(.enabled).lineLimit(3)
                .truncationMode(.middle).help(file.name)
            Text(location(file.url.deletingLastPathComponent())).font(.system(size: 12))
                .foregroundStyle(sub).textSelection(.enabled).fixedSize(horizontal: false, vertical: true).help(
                    file.url.path)
            if !file.isReference, let reason = state.eligibility.blocks[file.id] {
                Label(reason, systemImage: "lock.fill").font(.caption).foregroundStyle(sub)
            } else if file.links > 1 {
                Label("Hard-linked file. Excluded from extra size.", systemImage: "link").font(.caption)
                    .foregroundStyle(sub)
            }
        }.padding(.vertical, 10)
            .background(
                !state.query.isEmpty && file.url.path.localizedCaseInsensitiveContains(state.query)
                    ? ink.opacity(0.08) : Color.clear
            )
            .contextMenu {
                Button("Show in Finder") { state.showInFinder(file) }
                Button("Copy path") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(file.url.path, forType: .string)
                }
            }
    }
}

struct Details: View {
    @ObservedObject var state: ReviewModel
    let row: Row
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    HStack {
                        if let group = row.group {
                            Label("\(group.files.count) identical files", systemImage: "checkmark.seal.fill")
                                .foregroundStyle(good).fontWeight(.semibold)
                        } else {
                            Label(row.entry.category.rawValue, systemImage: row.entry.category.symbol)
                                .foregroundStyle(sub)
                        }
                        Spacer()
                        Text(amount(row.entry.size) + (row.group == nil ? "" : " per file")).foregroundStyle(sub)
                            .monospacedDigit()
                    }.padding(.bottom, 14)
                    Button {
                        state.preview = row.entry
                    } label: {
                        ReadOnlyPreview(file: row.entry, large: false).frame(height: 118).contentShape(Rectangle())
                    }.buttonStyle(.plain).help("Enlarge preview").accessibilityLabel("Preview")
                    if let group = row.group {
                        DisclosureGroup(isExpanded: $expanded) {
                            VStack(alignment: .leading, spacing: 6) {
                                Text(
                                    "The sizes and SHA-256 checksums match. Pilah also compared every byte. Names and dates can differ."
                                )
                                Text(group.digest).font(.system(size: 11, design: .monospaced)).textSelection(
                                    .enabled
                                ).fixedSize(horizontal: false, vertical: true)
                                Text(
                                    "Up to \(amount(state.eligibility.possible[group.id] ?? 0)) eligible for cleanup. Shared storage can reduce actual savings."
                                )
                            }.frame(maxWidth: .infinity, alignment: .leading).font(.callout).foregroundStyle(sub)
                                .padding(.vertical, 6)
                        } label: {
                            Text("\(amount(group.duplicateBytes)) repeated data").font(
                                .system(size: 13, weight: .medium))
                        }.padding(.vertical, 13)
                        Divider()
                        let eligible = group.files.filter { state.eligibility.blocks[$0.id] == nil }
                        if eligible.count > 1 && state.editable(group)
                            && state.eligibility.allowed(Set(eligible.map(\.id)), in: group)
                        {
                            Button("Select \(eligible.count) eligible loose copies") { state.selectLoose(group) }
                                .buttonStyle(.link).padding(.vertical, 6)
                        }
                        LazyVStack(alignment: .leading, spacing: 0) {
                            ForEach(group.files) { file in
                                LocationRow(file: file, state: state, group: group)
                                Divider()
                            }
                        }
                    } else {
                        LocationRow(file: row.entry, state: state)
                        Divider()
                        Grid(alignment: .leading, horizontalSpacing: 20, verticalSpacing: 9) {
                            GridRow {
                                Text("Created").foregroundStyle(sub)
                                Text(dateText(row.entry.created))
                            }
                            GridRow {
                                Text("Modified").foregroundStyle(sub)
                                Text(dateText(row.entry.modified))
                            }
                            GridRow {
                                Text("Size").foregroundStyle(sub)
                                Text(row.entry.size.formatted() + " bytes")
                            }
                        }.padding(.vertical)
                        if !row.entry.current {
                            Label("File changed. Scan again.", systemImage: "exclamationmark.triangle")
                        } else if let group = state.group(for: row.entry) {
                            Button {
                                state.jump(group)
                            } label: {
                                Label("View \(group.files.count) identical files", systemImage: "square.on.square")
                            }
                            .buttonStyle(.borderedProminent).tint(ink)
                        } else {
                            if (state.report?.inaccessible ?? 0) > 0 {
                                Label(
                                    "Comparison incomplete. A copy may exist in a location Pilah could not read.",
                                    systemImage: "exclamationmark.triangle")
                            } else {
                                Text("No exact match in scanned locations.").foregroundStyle(sub)
                            }
                        }
                    }
                }.padding(.horizontal, 22).padding(.vertical, 20).frame(maxWidth: .infinity, alignment: .leading)
            }
            if let group = row.group {
                Divider()
                DecisionBar(state: state, group: group)
            }
        }.frame(minWidth: 410, maxWidth: .infinity)
    }
}

struct DecisionBar: View {
    @ObservedObject var state: ReviewModel
    let group: MatchGroup
    var body: some View {
        let count = state.draft[group.id]?.count ?? 0
        VStack(alignment: .leading, spacing: 9) {
            if let decision = state.label(group.id), decision != "Later" {
                HStack {
                    Label(decision, systemImage: "checkmark.circle.fill").foregroundStyle(good).fontWeight(.medium)
                    Spacer()
                    Button(decision == "In cleanup" ? "Remove from cleanup" : "Review again") {
                        state.decide(.reopen, group)
                    }
                }
            } else {
                Text(
                    count > 0
                        ? "\(count) selected · \(amount(Int64(count) * group.main.size)) · Review before moving"
                        : (state.eligibility.possible[group.id] ?? 0) == 0
                            ? "No copies are eligible for cleanup."
                            : "Select loose copies for cleanup, or keep them all."
                )
                .font(.callout).foregroundStyle(sub)
                HStack(spacing: 8) {
                    Button("Skip") { state.decide(.skip, group) }.help("Save this group for later")
                    Button("Keep all") { state.decide(.keep, group) }.help("Keep every copy and continue")
                    Spacer()
                    Button("Add to cleanup") { state.decide(.add, group) }
                        .buttonStyle(.borderedProminent).disabled(count == 0)
                }.controlSize(.large)
            }
        }.padding(.horizontal, 16).padding(.vertical, 12).frame(maxWidth: .infinity, alignment: .leading)
            .background(rail)
    }
}

struct FolderSheet: View {
    @ObservedObject var state: ReviewModel
    @State var draft: Preferences
    @State private var error = ""
    @Environment(\.dismiss) var dismiss
    func add(_ main: Bool) {
        let picker = NSOpenPanel()
        picker.canChooseDirectories = true
        picker.canChooseFiles = false
        picker.allowsMultipleSelection = true
        picker.prompt = "Add"
        guard picker.runModal() == .OK else { return }
        error = ""
        for url in picker.urls {
            let root = url.standardizedFileURL.resolvingSymlinksInPath()
            guard
                !(draft.main + draft.folders).contains(where: {
                    $0.standardizedFileURL.resolvingSymlinksInPath().path == root.path
                })
            else {
                error = "The folder \(root.lastPathComponent) is already on the list."
                continue
            }
            if main { draft.main.append(root) } else { draft.folders.append(root) }
        }
    }
    @ViewBuilder func list(_ main: Bool) -> some View {
        HStack {
            Text(main ? "Source folders" : "Reference folders").font(.headline)
            Spacer()
            Button {
                add(main)
            } label: {
                Label("Add", systemImage: "plus")
            }
        }
        Text(
            main
                ? "Only files directly inside these folders count as loose files."
                : "Files inside these folders are protected from cleanup."
        ).foregroundStyle(sub)
        VStack(spacing: 3) {
            ForEach(main ? draft.main : draft.folders, id: \.self) { url in
                HStack {
                    Image(systemName: "folder.fill").foregroundStyle(ink)
                    Text(location(url)).lineLimit(1).truncationMode(.middle).help(url.path)
                    Spacer()
                    Button {
                        if main {
                            draft.main.removeAll { $0 == url }
                        } else {
                            draft.folders.removeAll { $0 == url }
                        }
                    } label: {
                        Image(systemName: "minus.circle")
                    }.buttonStyle(.plain).foregroundStyle(sub)
                        .disabled(main && draft.main.count == 1).help("Remove folder from scan list")
                        .accessibilityLabel("Remove \(url.path) from scan list")
                }.padding(.vertical, 3)
            }
        }.padding(8).background(canvas, in: RoundedRectangle(cornerRadius: 8))
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            Text("Scan folders").font(.title2.bold())
            ScrollView {
                VStack(alignment: .leading, spacing: 9) {
                    list(true)
                    Toggle("Include subfolders of source folders as references", isOn: $draft.includeFolders)
                    Divider().padding(.vertical, 5)
                    list(false)
                    Picker("Comparison", selection: $draft.compareAll) {
                        Text("Quick scan").tag(false)
                        Text("Deep scan").tag(true)
                    }.pickerStyle(.segmented)
                    Text(
                        draft.compareAll
                            ? "Also compare protected references with each other. This takes longer."
                            : "Find groups with at least one loose file. References stay protected."
                    ).font(.callout).foregroundStyle(sub)
                    if !error.isEmpty { Text(error).foregroundStyle(.orange) }
                }.padding(.trailing, 6)
            }
            HStack {
                Button("Use defaults") {
                    draft = Preferences()
                    error = ""
                }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save and scan") {
                    dismiss()
                    state.start(draft)
                }.keyboardShortcut(.defaultAction)
            }
        }.padding(23).frame(width: 538, height: 570)
    }
}
