import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// One freehand line the reviewer drew on an image or a video frame.
public struct Stroke: Hashable, Sendable {
    /// Points from 0 to 1 across the media, with the origin at the top left,
    /// so a stroke lines up at any size.
    public var points: [CGPoint]
    /// Line width as a fraction of the media's width.
    public var width: Double

    public init(points: [CGPoint], width: Double) {
        self.points = points
        self.width = width
    }
}

/// The strokes on one image or one video frame.
public struct Drawing: Hashable, Sendable {
    public var strokes: [Stroke] = []

    public init(strokes: [Stroke] = []) {
        self.strokes = strokes
    }

    public var isEmpty: Bool { strokes.isEmpty }

    /// Every stroke is this color, on screen and in the exported PNG.
    public static let color = CGColor(srgbRed: 1, green: 0.18, blue: 0.15, alpha: 1)

    /// The path of `stroke` in a rect of `size` with the origin at the top
    /// left. A single point becomes a dot.
    public static func path(of stroke: Stroke, in size: CGSize) -> CGPath {
        let path = CGMutablePath()
        let points = stroke.points.map { CGPoint(x: $0.x * size.width, y: $0.y * size.height) }
        guard let first = points.first else { return path }
        path.move(to: first)
        if points.count == 1 {
            path.addLine(to: first)
        } else {
            path.addLines(between: points)
        }
        return path
    }

    /// The thinnest line in an exported PNG, in pixels. A small video shown
    /// large would otherwise get hairlines.
    public static let minimumExportWidth = 3.0

    /// `image` with the strokes drawn on top, at the image's pixel size.
    public func render(onto image: CGImage) -> CGImage? {
        let size = CGSize(width: image.width, height: image.height)
        guard let context = CGContext(
            data: nil,
            width: image.width,
            height: image.height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.draw(image, in: CGRect(origin: .zero, size: size))
        // Strokes use a top-left origin. Core Graphics starts at the bottom left.
        context.translateBy(x: 0, y: size.height)
        context.scaleBy(x: 1, y: -1)
        context.setStrokeColor(Self.color)
        context.setLineCap(.round)
        context.setLineJoin(.round)
        for stroke in strokes {
            context.setLineWidth(max(stroke.width * size.width, Self.minimumExportWidth))
            context.addPath(Self.path(of: stroke, in: size))
            context.strokePath()
        }
        return context.makeImage()
    }
}

/// A PNG of an item with the reviewer's drawing on it. Listed in the response.
public struct Annotation: Codable, Sendable, Hashable {
    /// Absolute path to the PNG.
    public var file: String
    /// For videos, the frame drawn on, counted from 1.
    public var frame: Int?
    /// For videos, seconds from the start of the video to that frame.
    public var time: Double?

    public init(file: String, frame: Int? = nil, time: Double? = nil) {
        self.file = file
        self.frame = frame
        self.time = time
    }
}

public enum PNG {
    /// The first image in a file of any format ImageIO reads.
    public static func loadImage(at url: URL) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    public static func data(of image: CGImage) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(destination, image, nil)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }
}
