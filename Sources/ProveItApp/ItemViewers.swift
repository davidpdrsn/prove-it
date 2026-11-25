import ProveItCore
import SwiftUI

struct ItemViewer: View {
    @Environment(InboxModel.self) private var model
    let item: ReviewItem
    let url: URL

    var body: some View {
        switch item.kind {
        case .image:
            ImageViewer(url: url, drawingPlace: .image)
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
/// NSImage also renders SVG as vectors. With a `drawingPlace` the reviewer
/// can draw on it.
struct ImageViewer: View {
    let url: URL
    var drawingPlace: DrawingPlace?
    @State private var image: NSImage?
    @State private var failed = false

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .scaledToFit()
                    .overlay {
                        if let drawingPlace {
                            DrawingCanvas(place: drawingPlace)
                        }
                    }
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
                ImageViewer(url: url, drawingPlace: .image)
            }
        }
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
