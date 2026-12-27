import AVKit
import AppKit
import ImageIO
import PDFKit
import Quartz
import QuickLookThumbnailing
import SwiftUI

struct RowThumbnail: View {
    let file: Entry
    @State private var thumbnail: NSImage?
    var body: some View {
        Group {
            if let thumbnail {
                Image(nsImage: thumbnail).resizable().scaledToFill().frame(width: 40, height: 40)
                    .clipShape(RoundedRectangle(cornerRadius: 7)).accessibilityHidden(true)
            } else {
                FileGlyph(file: file)
            }
        }.task(id: file.url) {
            guard file.category == .image, file.current else { return }
            let request = QLThumbnailGenerator.Request(
                fileAt: file.url, size: CGSize(width: 88, height: 88), scale: 1, representationTypes: .thumbnail)
            let rep = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request)
            guard !Task.isCancelled, file.current else { return }
            thumbnail = rep?.nsImage
        }
    }
}

private struct VideoView: NSViewRepresentable {
    let url: URL
    func makeNSView(context: Context) -> AVPlayerView {
        let player = AVPlayerView()
        player.controlsStyle = .inline
        player.player = AVPlayer(url: url)
        return player
    }
    func updateNSView(_ nsView: AVPlayerView, context: Context) {}
    static func dismantleNSView(_ nsView: AVPlayerView, coordinator: ()) {
        nsView.player?.pause()
        nsView.player = nil
    }
}
private struct DocumentView: NSViewRepresentable {
    let pdf: PDFDocument
    func makeNSView(context: Context) -> PDFView {
        let view = PDFView()
        view.document = pdf
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        return view
    }
    func updateNSView(_ nsView: PDFView, context: Context) {}
}
private struct OfficeView: NSViewRepresentable {
    let url: URL
    func makeNSView(context: Context) -> QLPreviewView {
        let view = QLPreviewView(frame: .zero, style: .normal)!
        view.autostarts = false
        view.previewItem = url as NSURL
        return view
    }
    func updateNSView(_ nsView: QLPreviewView, context: Context) {}
    static func dismantleNSView(_ nsView: QLPreviewView, coordinator: ()) { nsView.close() }
}

struct ExpandedPreview: View {
    let file: Entry
    @State private var info = ""
    @State private var playable = false
    @State private var pdf: PDFDocument?
    @State private var ready = false
    var body: some View {
        VStack {
            if !ready {
                ProgressView()
            } else if !file.current {
                Text("File changed. Scan again.")
            } else if let pdf {
                DocumentView(pdf: pdf)
            } else if playable {
                VideoView(url: file.url)
            } else if file.category == .document && file.url.pathExtension.lowercased() != "pdf" {
                OfficeView(url: file.url)
            } else {
                ReadOnlyPreview(file: file, large: true)
            }
            Text([amount(file.size), info].filter { !$0.isEmpty }.joined(separator: " · ")).foregroundStyle(sub)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
            .task(id: file.id) {
                defer { ready = true }
                guard file.current else { return }
                if [.video, .audio].contains(file.category) {
                    let asset = AVURLAsset(url: file.url)
                    playable = (try? await asset.load(.isPlayable)) == true
                    if playable, let seconds = try? await asset.load(.duration).seconds, seconds.isFinite,
                        seconds >= 0
                    {
                        info = Duration.seconds(seconds).formatted(.time(pattern: .minuteSecond))
                    }
                } else if file.url.pathExtension.lowercased() == "pdf" {
                    if let doc = PDFDocument(url: file.url), !doc.isLocked {
                        pdf = doc
                        info = doc.pageCount == 1 ? "1 page" : "\(doc.pageCount) pages"
                    }
                } else if file.category == .image,
                    let source = CGImageSourceCreateWithURL(file.url as CFURL, nil),
                    let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any],
                    let w = properties[kCGImagePropertyPixelWidth as String] as? Int,
                    let h = properties[kCGImagePropertyPixelHeight as String] as? Int
                {
                    info = "\(w) × \(h) px"
                }
            }
    }
}
