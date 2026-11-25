import AppKit
import AVFoundation
import ProveItCore
import SwiftUI

extension DrawingPlace {
    /// Sorts the image first, then frames in order.
    var order: Int {
        switch self {
        case .image: 0
        case .frame(let frame): frame
        }
    }
}

/// Lies exactly over an image or a video and lets the reviewer draw on it
/// with the mouse. Strokes are stored relative to the canvas size, so they
/// line up with the media at any window size and in the exported PNG.
struct DrawingCanvas: View {
    @Environment(InboxModel.self) private var model
    /// Where new strokes go. Nil shows nothing and draws nothing, for example
    /// while a video has no frame rate.
    let place: DrawingPlace?
    /// False hides the saved strokes, for example while a video plays.
    var showsDrawing = true
    /// Runs when a stroke starts, before it is stored at `place`.
    var onBegin: () -> Void = {}

    @State private var current: Stroke?

    /// On-screen line width in points.
    private static let lineWidth = 4.0

    private var isEditable: Bool { model.selectedEntry?.isPending == true && place != nil }

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            Canvas { context, size in
                let saved = showsDrawing ? place.map { model.drawing(at: $0).strokes } ?? [] : []
                for stroke in saved + [current].compactMap(\.self) {
                    context.stroke(
                        Path(Drawing.path(of: stroke, in: size)),
                        with: .color(Color(cgColor: Drawing.color)),
                        style: StrokeStyle(lineWidth: stroke.width * size.width, lineCap: .round, lineJoin: .round)
                    )
                }
            }
            .contentShape(Rectangle())
            .gesture(drag(in: size), including: isEditable ? .all : .none)
            .onHover { inside in
                guard isEditable else { return }
                if inside { NSCursor.crosshair.push() } else { NSCursor.pop() }
            }
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
                model.canvasFrame = frame
            }
        }
        .overlay(alignment: .topTrailing) {
            if isEditable, showsDrawing, let place, !model.drawing(at: place).isEmpty {
                DrawingToolbar(place: place)
            }
        }
        .help(isEditable ? "Drag to draw" : "")
    }

    private func drag(in size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .local)
            .onChanged { value in
                let point = CGPoint(
                    x: min(max(value.location.x / size.width, 0), 1),
                    y: min(max(value.location.y / size.height, 0), 1)
                )
                if current == nil {
                    onBegin()
                    current = Stroke(points: [], width: Self.lineWidth / max(size.width, 1))
                }
                current?.points.append(point)
            }
            .onEnded { _ in
                if let stroke = current, let place {
                    model.addStroke(stroke, at: place)
                }
                current = nil
            }
    }
}

private struct DrawingToolbar: View {
    @Environment(InboxModel.self) private var model
    let place: DrawingPlace

    var body: some View {
        HStack(spacing: 4) {
            Button { _ = model.removeLastStroke() } label: {
                Label("Undo", systemImage: "arrow.uturn.backward")
            }
            .help("Remove the last line (delete)")
            Button { model.clearDrawing(at: place) } label: {
                Label("Clear", systemImage: "trash")
            }
            .help("Remove every line on this \(place == .image ? "image" : "frame")")
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.borderless)
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(.regularMaterial, in: Capsule())
        .padding(8)
    }
}

/// Loads the pixels the reviewer drew on, for the exported PNG.
enum MediaImage {
    /// The image, or the SVG rendered at twice its size.
    static func load(_ url: URL, kind: ItemKind) -> CGImage? {
        guard kind == .svg else { return PNG.loadImage(at: url) }
        guard let svg = NSImage(contentsOf: url) else { return nil }
        var rect = CGRect(origin: .zero, size: CGSize(width: svg.size.width * 2, height: svg.size.height * 2))
        return svg.cgImage(forProposedRect: &rect, context: nil, hints: nil)
    }

    /// Video frame `frame`, counted from 1, and the second it starts at.
    static func loadFrame(_ frame: Int, of url: URL) async throws -> (CGImage, Double) {
        let asset = AVURLAsset(url: url)
        guard let frameRate = await VideoTiming.load(from: asset).frameRate else {
            throw InboxError.cantRenderDrawing(url.lastPathComponent)
        }
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        // The middle of the frame, so rounding can't land on its neighbor.
        let middle = CMTime(seconds: (Double(frame) - 0.5) / frameRate, preferredTimescale: 60000)
        let image = try await generator.image(at: middle).image
        let start = Double(frame - 1) / frameRate
        return (image, (start * 1000).rounded() / 1000)
    }
}
