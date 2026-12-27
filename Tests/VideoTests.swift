import AVKit
import AppKit
import SwiftUI

@main struct VideoTests {
    @MainActor static func main() throws {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let file = URL(fileURLWithPath: ".build/pilah-fixture.mp4")
        var s = stat()
        guard lstat(file.path, &s) == 0 else { fatalError("Run the test video generator first") }
        let entry = Entry(file, s, reference: false)
        let host = NSHostingView(rootView: ExpandedPreview(file: entry))
        let window = NSWindow(
            contentRect: NSRect(x: -4000, y: -4000, width: 640, height: 500), styleMask: [.borderless],
            backing: .buffered, defer: false)
        window.contentView = host
        window.orderBack(nil)
        func player(_ view: NSView) -> AVPlayer? {
            if let v = view as? AVPlayerView { return v.player }
            for child in view.subviews { if let match = player(child) { return match } }
            return nil
        }
        let deadline = Date().addingTimeInterval(6)
        while Date() < deadline, player(host)?.status != .readyToPlay {
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        }
        guard let video = player(host), video.status == .readyToPlay else { fatalError("Player unavailable") }
        precondition(video.rate == 0)
        video.isMuted = true
        video.play()
        RunLoop.main.run(until: Date().addingTimeInterval(0.7))
        video.pause()
        precondition(video.currentTime().seconds > 0 && entry.current)
        print("PASS · dummy video loads, waits for Play, plays, pauses, file unchanged")
    }
}
