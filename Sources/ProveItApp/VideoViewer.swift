import AVKit
import ProveItCore
import SwiftUI

/// The length and frame rate of a video, loaded from its asset.
struct VideoTiming: Equatable {
    /// Seconds.
    let duration: Double
    /// Frames per second. Nil when the file has no video track.
    let frameRate: Double?
    /// The size the video shows at, after its rotation. Nil when the file has
    /// no video track.
    var size: CGSize?

    static func load(from asset: AVAsset) async -> VideoTiming {
        let duration = (try? await asset.load(.duration))?.seconds ?? 0
        guard let track = try? await asset.loadTracks(withMediaType: .video).first,
              let (frameRate, naturalSize, transform) = try? await track.load(.nominalFrameRate, .naturalSize, .preferredTransform)
        else { return VideoTiming(duration: duration, frameRate: nil) }
        let rotated = naturalSize.applying(transform)
        return VideoTiming(
            duration: duration,
            frameRate: Double(frameRate),
            size: CGSize(width: abs(rotated.width), height: abs(rotated.height))
        )
    }

    var frameCount: Int? {
        frameRate.map { max(Int(($0 * duration).rounded()), 1) }
    }

    /// The frame on screen at `seconds`, counted from 1.
    func frame(at seconds: Double) -> Int? {
        guard let frameRate, let frameCount else { return nil }
        // Stepping lands exactly on a frame's start time. The small offset keeps
        // rounding errors there from counting as the previous frame.
        let index = Int((seconds * frameRate + 0.001).rounded(.down))
        return min(max(index, 0), frameCount - 1) + 1
    }
}

/// A video's player and the playback state its controls show. The keyboard
/// and the on-screen buttons both go through it.
@MainActor
@Observable
final class VideoPlayback {
    let player: AVPlayer
    private(set) var isPlaying = false
    /// Seconds.
    private(set) var currentTime: Double = 0
    private(set) var timing: VideoTiming?

    init(url: URL) {
        player = AVPlayer(url: url)
    }

    /// Loads the timing, then follows the player until the task is cancelled.
    /// Pauses the player when it returns.
    func run() async {
        let (ticks, continuation) = AsyncStream.makeStream(of: Void.self, bufferingPolicy: .bufferingNewest(1))
        // AVPlayer also calls this when playback starts or stops and when the time jumps.
        let observer = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 30), queue: .main) { _ in
            continuation.yield()
        }
        defer {
            player.removeTimeObserver(observer)
            player.pause()
        }
        await loadTiming()
        for await _ in ticks {
            sync()
        }
    }

    func togglePlay() {
        if isPlaying {
            player.pause()
        } else {
            if let timing, currentTime >= timing.duration {
                player.seek(to: .zero)
            }
            player.play()
        }
        sync()
    }

    func pause() {
        player.pause()
        sync()
    }

    func step(by frames: Int) {
        player.pause()
        player.currentItem?.step(byCount: frames)
        sync()
    }

    func seek(to seconds: Double) {
        currentTime = seconds
        player.seek(to: CMTime(seconds: seconds, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
    }

    private func loadTiming() async {
        guard let asset = player.currentItem?.asset else { return }
        timing = await VideoTiming.load(from: asset)
    }

    private func sync() {
        isPlaying = player.rate != 0
        currentTime = player.currentTime().seconds
    }
}

/// The video with its controls in a bar below it, so they never cover a frame.
/// The model gets the playback so space, `,` and `.` control it from anywhere
/// in the window. Dragging on the video pauses it and draws on the frame.
struct VideoViewer: View {
    @Environment(InboxModel.self) private var model
    let url: URL
    @State private var playback: VideoPlayback?

    var body: some View {
        VStack(spacing: 0) {
            if let playback {
                ZStack {
                    Color.black
                    if let size = playback.timing?.size {
                        PlayerSurface(player: playback.player)
                            .aspectRatio(size, contentMode: .fit)
                            .overlay {
                                DrawingCanvas(
                                    place: playback.timing?.frame(at: playback.currentTime).map(DrawingPlace.frame),
                                    showsDrawing: !playback.isPlaying,
                                    onBegin: { playback.pause() }
                                )
                            }
                    } else {
                        PlayerSurface(player: playback.player)
                    }
                }
                Divider()
                VideoControls(playback: playback, drawnFrames: model.drawnFrames)
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task(id: url) {
            let playback = VideoPlayback(url: url)
            self.playback = playback
            model.activePlayback = playback
            await playback.run()
            if model.activePlayback === playback {
                model.activePlayback = nil
            }
        }
    }
}

/// AVPlayerView without its own controls.
private struct PlayerSurface: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context _: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.controlsStyle = .none
        view.player = player
        return view
    }

    func updateNSView(_ view: AVPlayerView, context _: Context) {
        view.player = player
    }
}

private struct VideoControls: View {
    let playback: VideoPlayback
    /// Frames with a drawing, marked on the slider.
    let drawnFrames: [Int]

    var body: some View {
        let duration = playback.timing?.duration ?? 0
        HStack(spacing: 12) {
            Button { playback.step(by: -1) } label: {
                Image(systemName: "backward.frame.fill")
            }
            .help("Previous frame (,)")
            Button { playback.togglePlay() } label: {
                Image(systemName: playback.isPlaying ? "pause.fill" : "play.fill")
                    .frame(width: 16)
            }
            .help("Play or pause (space)")
            Button { playback.step(by: 1) } label: {
                Image(systemName: "forward.frame.fill")
            }
            .help("Next frame (.)")

            Text(Self.format(playback.currentTime))
            Slider(
                value: Binding(get: { playback.currentTime }, set: { playback.seek(to: $0) }),
                in: 0 ... max(duration, 0.001)
            )
            .controlSize(.small)
            .overlay { DrawnFrameMarks(frames: drawnFrames, timing: playback.timing) }
            Text(Self.format(duration))

            if let timing = playback.timing,
               let frame = timing.frame(at: playback.currentTime),
               let frameCount = timing.frameCount
            {
                // Figure spaces pad the frame number so the slider doesn't shift as it grows.
                let padding = String(repeating: "\u{2007}", count: String(frameCount).count - String(frame).count)
                Text("Frame \(padding)\(frame) / \(frameCount)")
                    .help("Current frame / last frame")
            }
        }
        .monospacedDigit()
        .buttonStyle(.borderless)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.bar)
    }

    /// `m:ss.hh`, for example 0:01.53.
    private static func format(_ seconds: Double) -> String {
        let seconds = seconds.isFinite ? max(seconds, 0) : 0
        let minutes = Int(seconds) / 60
        return String(format: "%d:%05.2f", minutes, seconds - Double(minutes * 60))
    }
}

/// Red ticks under the slider at the frames that have a drawing.
private struct DrawnFrameMarks: View {
    let frames: [Int]
    let timing: VideoTiming?

    /// How far the slider's track starts from its edges, half the knob.
    private static let inset = 7.0

    var body: some View {
        GeometryReader { geometry in
            if let timing, let frameRate = timing.frameRate, timing.duration > 0 {
                let track = geometry.size.width - 2 * Self.inset
                ForEach(frames, id: \.self) { frame in
                    let start = Double(frame - 1) / frameRate
                    Capsule()
                        .fill(Color(cgColor: Drawing.color))
                        .frame(width: 3, height: 6)
                        .position(x: Self.inset + track * min(start / timing.duration, 1), y: geometry.size.height + 3)
                }
            }
        }
        .allowsHitTesting(false)
    }
}
