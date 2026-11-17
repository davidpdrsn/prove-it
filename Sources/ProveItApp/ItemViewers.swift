import AVKit
import ProveItCore
import SwiftUI

struct ItemViewer: View {
    @Environment(InboxModel.self) private var model
    let item: ReviewItem
    let url: URL

    var body: some View {
        switch item.kind {
        case .image:
            ImageViewer(url: url)
        case .svg:
            SVGViewer(url: url)
        case .video:
            VideoViewer(url: url, model: model)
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
    @Environment(InboxModel.self) private var model
    let url: URL

    var body: some View {
        @Bindable var model = model
        VStack(spacing: 0) {
            Picker("View", selection: $model.showsSVGSource) {
                Text("Rendered").tag(false)
                Text("Source").tag(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .padding(8)
            .help("s")
            if model.showsSVGSource {
                TextViewer(url: url)
            } else {
                ImageViewer(url: url)
            }
        }
    }
}

/// AVPlayerView with its frame-step buttons. The model gets the player so
/// space, `,` and `.` control it from anywhere in the window.
struct VideoViewer: NSViewRepresentable {
    let url: URL
    let model: InboxModel

    @MainActor
    final class Coordinator {
        var player: AVPlayer?
        weak var model: InboxModel?

        func attach(_ player: AVPlayer, to view: AVPlayerView, model: InboxModel) {
            view.player = player
            self.player = player
            self.model = model
            model.activePlayer = player
        }

        func detach() {
            player?.pause()
            if let model, model.activePlayer === player {
                model.activePlayer = nil
            }
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.controlsStyle = .floating
        view.showsFrameSteppingButtons = true
        view.showsFullScreenToggleButton = true
        context.coordinator.attach(AVPlayer(url: url), to: view, model: model)
        return view
    }

    func updateNSView(_ view: AVPlayerView, context: Context) {
        if (view.player?.currentItem?.asset as? AVURLAsset)?.url != url {
            context.coordinator.detach()
            context.coordinator.attach(AVPlayer(url: url), to: view, model: model)
        }
    }

    static func dismantleNSView(_: AVPlayerView, coordinator: Coordinator) {
        coordinator.detach()
    }
}

/// Plain text with line numbers. Syntax highlighting and line comments come later.
struct TextViewer: View {
    @Environment(InboxModel.self) private var model
    let url: URL
    @State private var lines: [String]?
    /// The line at the top of the view. Tracks scrolling and drives `d` and `u`.
    @State private var topLine: Int?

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
                            // Long lines scroll sideways instead of wrapping.
                            .fixedSize(horizontal: true, vertical: false)
                            .id(index)
                        }
                    }
                    .scrollTargetLayout()
                    .font(.system(.body, design: .monospaced))
                    .textSelection(.enabled)
                    .padding()
                }
                .scrollPosition(id: $topLine, anchor: .top)
                // Short files start at the top left instead of the middle.
                .defaultScrollAnchor(.topLeading)
                .onChange(of: model.scrollRequest) { _, request in
                    guard let request else { return }
                    let target = min(max((topLine ?? 0) + request.lines, 0), max(lines.count - 1, 0))
                    withAnimation(.easeOut(duration: 0.15)) { topLine = target }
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
