import AppKit
import QuickLookThumbnailing
import SwiftUI

let ink = Color.indigo
let sub = Color(
    nsColor: NSColor(name: nil) {
        $0.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 0.73, green: 0.74, blue: 0.78, alpha: 1)
            : NSColor(srgbRed: 0.34, green: 0.36, blue: 0.41, alpha: 1)
    })
let canvas = Color(nsColor: .textBackgroundColor)
let rail = Color(nsColor: .windowBackgroundColor)
let line = Color(nsColor: .separatorColor)
let good = Color(
    nsColor: NSColor(name: nil) {
        $0.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? .systemMint : NSColor(srgbRed: 0.01, green: 0.42, blue: 0.32, alpha: 1)
    })

extension Category {
    var symbol: String {
        switch self {
        case .image: return "photo.fill"
        case .video: return "play.rectangle.fill"
        case .document: return "doc.text.fill"
        case .archive: return "doc.zipper"
        case .package: return "shippingbox.fill"
        case .audio: return "waveform"
        case .other: return "doc.fill"
        }
    }
    var color: Color {
        switch self {
        case .image: return .teal
        case .video: return .purple
        case .audio: return .pink
        case .document: return .blue
        case .archive, .package: return .orange
        case .other: return .gray
        }
    }
}

struct PilahMark: View {
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 10).fill(ink)
            RoundedRectangle(cornerRadius: 3).fill(.white.opacity(0.57)).frame(width: 14, height: 18)
                .rotationEffect(.degrees(-14)).offset(x: -4, y: -2)
            RoundedRectangle(cornerRadius: 3).fill(.white).frame(width: 15, height: 19).rotationEffect(.degrees(7))
                .offset(x: 3, y: 2)
            Image(systemName: "checkmark").font(.system(size: 10, weight: .heavy)).foregroundStyle(ink).offset(
                x: 3, y: 2)
        }.frame(width: 36, height: 36).accessibilityHidden(true)
    }
}

struct SideRail: View {
    @ObservedObject var state: ReviewModel
    @ViewBuilder func section(_ title: String, _ items: [SectionKind]) -> some View {
        Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(sub).padding(.leading, 10).padding(
            .top, 15
        ).padding(.bottom, 4)
        ForEach(items, id: \.self) { item in
            if item != .references || state.preferences.compareAll {
                let selected = state.section == item
                Button {
                    state.navigate(item)
                } label: {
                    HStack(spacing: 9) {
                        Image(systemName: item.icon).font(.system(size: 14, weight: .medium)).frame(width: 18)
                            .foregroundStyle(selected ? Color.white : ink)
                        Text(item.rawValue).font(.system(size: 13, weight: selected ? .semibold : .regular))
                            .lineLimit(1)
                        Spacer(minLength: 2)
                        if let rows = state.sections[item] {
                            Text(rows.count.formatted()).font(.system(size: 11, weight: .medium)).monospacedDigit()
                                .foregroundStyle(selected ? Color.white : sub)
                        }
                    }.padding(.horizontal, 10).frame(height: 32).foregroundStyle(selected ? Color.white : .primary)
                        .background(selected ? ink : Color.clear, in: RoundedRectangle(cornerRadius: 8))
                        .contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                PilahMark()
                VStack(alignment: .leading, spacing: 2) {
                    Text("Pilah").font(.system(size: 21, weight: .bold, design: .rounded))
                    Label("Local on this Mac", systemImage: "lock.shield.fill").font(
                        .system(size: 11, weight: .medium)
                    ).foregroundStyle(good)
                }
            }.padding(.leading, 19).padding(.top, 20).padding(.bottom, 6)
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    section("Duplicates", [.duplicates, .organized, .photoGroups, .local, .references])
                    section("Your decisions", [.later, .checked, .cleanup])
                    section(
                        "Loose files", [.loose, .large, .old, .installers, .photos, .videos, .docs, .archives])
                }.padding(.horizontal, 10).padding(.bottom, 12)
            }
            if let r = state.report, !r.groups.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("\(state.reviewedCount) of \(r.groups.count) reviewed").font(.callout.weight(.medium))
                        .monospacedDigit()
                    ProgressView(value: Double(state.reviewedCount), total: Double(r.groups.count))
                }.padding(.horizontal, 20).padding(.vertical, 10)
            }
            Divider()
            Button {
                state.foldersSheet = true
            } label: {
                HStack {
                    Image(systemName: "folder.badge.gearshape").foregroundStyle(ink)
                    Text("Scan folders").fontWeight(.medium)
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(sub)
                }.contentShape(Rectangle()).padding(.horizontal, 20).padding(.vertical, 16)
            }.buttonStyle(.plain).disabled(state.busy)
        }.frame(width: 207).background(ink.opacity(0.045)).background(rail)
    }
}

struct Top: View {
    @ObservedObject var state: ReviewModel
    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(state.section.rawValue).font(.system(size: 23, weight: .bold))
                if let report = state.report, !state.busy {
                    HStack(spacing: 6) {
                        Text(state.summary).monospacedDigit()
                        Button {
                            state.infoSheet = true
                        } label: {
                            Image(systemName: "info.circle").foregroundStyle(ink)
                        }.buttonStyle(.plain).help("Scan details").accessibilityLabel("Scan details")
                    }.foregroundStyle(sub)
                        .help(
                            state.section.isGroup
                                ? "Repeated data includes protected files. See Scan details for cleanup estimates."
                                : "Combined size of these loose files."
                        )
                        .accessibilityValue(report.time.formatted())
                } else {
                    Text("Local scan on this Mac").foregroundStyle(sub)
                }
            }
            Spacer()
            if state.busy {
                if !state.moving { Button("Stop") { state.stop() }.controlSize(.large) }
            } else {
                if state.queueCount > 0 {
                    Button {
                        state.reviewSelection()
                    } label: {
                        Label(
                            "Review selection (\(state.queueCount)) · \(amount(state.queueBytes))",
                            systemImage: "checklist")
                    }.controlSize(.large).buttonStyle(.borderedProminent)
                } else if let r = state.report {
                    Button {
                        state.infoSheet = true
                    } label: {
                        Label(r.time.formatted(date: .omitted, time: .shortened), systemImage: "clock")
                            .font(.callout).foregroundStyle(sub)
                    }.buttonStyle(.plain).help("Last scan")
                }
                Button {
                    state.start()
                } label: {
                    Label(state.report == nil ? "Scan" : "Scan again", systemImage: "arrow.clockwise").fontWeight(
                        .semibold)
                }.keyboardShortcut("r").controlSize(.large)
            }
        }.padding(.horizontal, 22).frame(height: 82)
    }
}

struct Waiting: View {
    let progress: ScanProgress
    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "doc.text.magnifyingglass").font(.system(size: 44)).foregroundStyle(ink)
            Text(progress.stage).font(.title2.bold())
            if progress.total > 0 {
                ProgressView(value: Double(progress.count), total: Double(progress.total)).frame(width: 270)
                Text("\(progress.count.formatted()) of \(progress.total.formatted()) files").monospacedDigit()
            } else {
                ProgressView().controlSize(.small)
                Text("\(progress.count.formatted()) files found").monospacedDigit()
            }
            Text("Your files stay in place. Nothing is deleted.").foregroundStyle(sub)
        }.padding().frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct FileGlyph: View {
    let file: Entry
    var body: some View {
        Image(systemName: file.category.symbol)
            .font(.system(size: 18, weight: .medium)).foregroundStyle(file.category.color)
            .frame(width: 36, height: 40).background(
                file.category.color.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
    }
}

struct ResultRow: View {
    let row: Row
    let decision: String?
    let query: String
    let selected: Bool
    var body: some View {
        HStack(spacing: 11) {
            RowThumbnail(file: row.entry).id(row.entry.id)
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 4) {
                    Text(row.entry.name).font(.system(size: 13, weight: .semibold)).lineLimit(1).truncationMode(
                        .middle)
                    Spacer(minLength: 0)
                    if let decision {
                        Image(
                            systemName: decision == "Later"
                                ? "clock" : decision == "In cleanup" ? "checklist" : "checkmark.circle.fill"
                        )
                        .foregroundStyle(good).accessibilityLabel(decision).help(decision)
                    }
                }
                HStack(spacing: 5) {
                    if let group = row.group {
                        if group.hasReference {
                            Image(systemName: "folder.fill").foregroundStyle(ink).help(
                                "Copy found in a reference folder")
                        }
                        Text("\(group.files.count) identical files").lineLimit(1)
                    } else {
                        Text(dateText(row.entry.modified))
                    }
                    Spacer(minLength: 1)
                    Text(amount(row.size)).monospacedDigit()
                }.font(.system(size: 12)).foregroundStyle(sub)
                if !query.isEmpty {
                    Text(location(row.entry.url)).font(.caption).lineLimit(1).truncationMode(.middle)
                        .foregroundStyle(ink).help(row.entry.url.path)
                }
            }
        }.padding(.horizontal, 11).frame(height: query.isEmpty ? 66 : 82)
            .background(selected ? ink.opacity(0.13) : Color.clear, in: RoundedRectangle(cornerRadius: 10))
            .overlay(
                RoundedRectangle(cornerRadius: 10).stroke(selected ? ink.opacity(0.45) : .clear, lineWidth: 1)
            )
            .contentShape(Rectangle()).help(row.entry.name)
    }
}

struct ResultList: View {
    @ObservedObject var state: ReviewModel
    @FocusState private var focusList: Bool
    @FocusState private var searching: Bool
    func move(_ delta: Int) {
        guard !state.rows.isEmpty else { return }
        let index = state.rows.firstIndex { $0.id == state.selection } ?? 0
        state.selection = state.rows[max(0, min(index + delta, state.rows.count - 1))].id
    }
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(sub)
                TextField("Search names or paths", text: $state.query).textFieldStyle(.plain).focused($searching)
                    .onSubmit { focusList = true }
                if !state.query.isEmpty {
                    Button {
                        state.query = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(sub)
                    }.buttonStyle(.plain).accessibilityLabel("Clear search")
                }
            }.padding(.horizontal, 10).frame(height: 32).background(rail, in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(line.opacity(0.5))).padding(.horizontal, 14)
                .padding(.top, 14)
            HStack {
                Menu {
                    Picker("Sort by", selection: $state.order) {
                        ForEach(Order.allCases, id: \.self) { item in
                            if item != .copies || state.section.isGroup { Text(item.rawValue).tag(item) }
                        }
                    }
                } label: {
                    Label(state.order.rawValue, systemImage: "arrow.up.arrow.down")
                }.menuStyle(.borderlessButton).fixedSize()
                Spacer()
                if state.canFilter {
                    Toggle("Pending only", isOn: $state.hideChecked).toggleStyle(.checkbox)
                }
            }.font(.system(size: 12)).padding(.horizontal, 16).frame(height: 40)
            Divider()
            if state.rows.isEmpty {
                Spacer()
                Text(state.canFilter && state.hideChecked ? "No pending groups" : "No results").fontWeight(.medium)
                    .foregroundStyle(sub)
                if !state.query.isEmpty || (state.canFilter && state.hideChecked) {
                    Button("Reset filters") {
                        state.query = ""
                        state.hideChecked = false
                    }.padding(.top, 10)
                }
                Spacer()
            } else {
                ScrollViewReader { reader in
                    ScrollView {
                        LazyVStack(spacing: 4) {
                            ForEach(state.rows) { row in
                                Button {
                                    state.selection = row.id
                                    focusList = true
                                } label: {
                                    ResultRow(
                                        row: row, decision: state.label(row.id), query: state.query,
                                        selected: state.selection == row.id)
                                }.buttonStyle(.plain).accessibilityAddTraits(
                                    state.selection == row.id ? .isSelected : []
                                ).id(row.id)
                            }
                        }.padding(8)
                    }
                    .focusable()
                    .focusEffectDisabled()
                    .focused($focusList)
                    .onAppear { if !searching { focusList = true } }
                    .onChange(of: state.preview?.id) { _, next in if next == nil { focusList = true } }
                    .onKeyPress(.upArrow) {
                        move(-1)
                        return .handled
                    }
                    .onKeyPress(.downArrow) {
                        move(1)
                        return .handled
                    }
                    .onKeyPress(.space) {
                        guard let row = state.selected else { return .ignored }
                        state.preview = row.entry
                        return .handled
                    }
                    .onChange(of: state.selection) { _, id in if let id { reader.scrollTo(id) } }
                    .onAppear { if let id = state.selection { reader.scrollTo(id) } }
                }
            }
        }.frame(minWidth: 277, idealWidth: 310, maxWidth: 460)
    }
}
