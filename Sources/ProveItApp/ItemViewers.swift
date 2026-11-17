import AVKit
import ProveItCore
import SwiftUI

struct ItemViewer: View {
    let item: ReviewItem
    let url: URL

    var body: some View {
        switch item.kind {
        case .image:
            ImageViewer(url: url)
        case .svg:
            SVGViewer(url: url)
        case .video:
            VideoViewer(url: url)
        case .text, .code:
            TextViewer(url: url)
        }
    }
}

/// Shows an image scaled to fit, never larger than its natural size.
/// NSImage also renders SVG as vectors.
struct ImageViewer: View {
    let url: URL
    @State private var image: NSImage?
    @State private var failed = false

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .frame(maxWidth: image.size.width, maxHeight: image.size.height)
                    .padding()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if failed {
                ContentUnavailableView("Can't load \(url.lastPathComponent)", systemImage: "photo")
            } else {
                ProgressView()
            }
        }
        .background(Color(nsColor: .underPageBackgroundColor))
        .task(id: url) {
            image = NSImage(contentsOf: url)
            failed = image == nil
        }
    }
}

struct SVGViewer: View {
    let url: URL
    @State private var showSource = false

    var body: some View {
        VStack(spacing: 0) {
            Picker("View", selection: $showSource) {
                Text("Rendered").tag(false)
                Text("Source").tag(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .padding(8)
            if showSource {
                TextViewer(url: url)
            } else {
                ImageViewer(url: url)
            }
        }
    }
}

/// AVPlayerView with its frame-step buttons. With the player focused,
/// the left and right arrow keys step one frame.
struct VideoViewer: NSViewRepresentable {
    let url: URL

    func makeNSView(context _: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.controlsStyle = .floating
        view.showsFrameSteppingButtons = true
        view.showsFullScreenToggleButton = true
        view.player = AVPlayer(url: url)
        return view
    }

    func updateNSView(_ view: AVPlayerView, context _: Context) {
        if (view.player?.currentItem?.asset as? AVURLAsset)?.url != url {
            view.player = AVPlayer(url: url)
        }
    }

    static func dismantleNSView(_ view: AVPlayerView, coordinator _: ()) {
        view.player?.pause()
    }
}

/// Plain text with line numbers. Syntax highlighting and line comments come later.
struct TextViewer: View {
    let url: URL
    @State private var lines: [String]?

    var body: some View {
        Group {
            if let lines {
                let width = String(lines.count).count
                ScrollView([.vertical, .horizontal]) {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                            HStack(alignment: .firstTextBaseline, spacing: 16) {
                                Text(String(repeating: " ", count: width - String(index + 1).count) + String(index + 1))
                                    .foregroundStyle(.tertiary)
                                Text(line.isEmpty ? " " : line)
                            }
                        }
                    }
                    .font(.system(.body, design: .monospaced))
                    .textSelection(.enabled)
                    .padding()
                }
            } else {
                ProgressView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color(nsColor: .textBackgroundColor))
        .task(id: url) {
            let data = (try? Data(contentsOf: url)) ?? Data()
            lines = String(decoding: data, as: UTF8.self)
                .replacingOccurrences(of: "\t", with: "    ")
                .split(separator: "\n", omittingEmptySubsequences: false)
                .map { $0.hasSuffix("\r") ? String($0.dropLast()) : String($0) }
        }
    }
}
