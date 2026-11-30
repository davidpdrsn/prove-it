import AppKit
import AVKit
import ProveItCore
import SwiftUI

/// Drives the real UI from a script, for `just ui-test`.
///
///     PROVE_IT_HOME=<scratch> ProveIt --harness <script> --out <dir>
///
/// The process never becomes the active app and its window is transparent,
/// far off screen and below the desktop wallpaper, so it can't take the
/// keyboard or show anything to the user. Key
/// presses go to the same handler as real ones. Snapshots are rendered from
/// the view hierarchy, not captured from the screen.
///
/// Script lines, `#` starts a comment:
///
///     key l l esc space     press keys, words like `esc` and `space` name keys
///     type some text        type into the focused text field
///     drag 0.2,0.3 0.5,0.6  drag the mouse across the drawing canvas, in
///                           fractions of its width and height from the top left
///     snap 01-name          write <out>/01-name.png
///     wait 0.5              let the UI settle
///     state                 print the selection, focus and folding
///     expect title <text>   the selected review's title
///     expect item <n>       the item on screen, from 1
///     expect editing yes|no whether a text field has the keyboard
///     expect reviewed-expanded yes|no
///     expect help yes|no
///     expect message-expanded yes|no
///     expect playing yes|no
///     expect frame <n> / <count>
///     expect item-comment <text>
///     expect comment <text>
///     expect strokes <n>    strokes on the image or frame on screen
///     expect response <title>: <status> [choice]
///     expect annotations <title>: <n>
///                           the response lists n annotations and their files
///                           exist. Copies them to <out>/annotations.
@MainActor
enum Harness {
    static func run() -> Never {
        guard let scriptPath = argument(after: "--harness"), let outPath = argument(after: "--out") else {
            fail("usage: ProveIt --harness <script> --out <dir>")
        }
        guard let home = ProcessInfo.processInfo.environment["PROVE_IT_HOME"], !home.isEmpty else {
            fail("Set PROVE_IT_HOME to a scratch inbox. The harness never uses the real one.")
        }
        guard let script = try? String(contentsOfFile: scriptPath, encoding: .utf8) else {
            fail("Can't read \(scriptPath)")
        }

        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        app.finishLaunching()

        let model = InboxModel(inbox: Inbox(root: URL(fileURLWithPath: home, isDirectory: true)))
        let window = HarnessWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1400, height: 820),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.contentView = NSHostingView(rootView: ContentView().environment(model))
        // Snapshots draw the sidebar without its glass. Its text is only
        // legible in the light appearance.
        window.appearance = NSAppearance(named: .aqua)
        // Transparent, far off screen and below the desktop wallpaper, so the
        // user never sees it. It has to be ordered in all the same: SwiftUI
        // built with the macOS 26 SDK or newer ignores drags in a window that
        // isn't.
        window.alphaValue = 0
        window.setFrameOrigin(NSPoint(x: -30000, y: -30000))
        window.orderInBelowDesktop()
        // Do what activating the app does: the window becomes key and the
        // first text field that accepts the keyboard gets it.
        window.becomeKey()
        spin(0.5)
        focusFirstTextField(in: window)
        spin(0.5)

        let out = URL(fileURLWithPath: outPath, isDirectory: true)
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        var runner = Runner(model: model, window: window, out: out)
        for (number, rawLine) in script.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") { continue }
            runner.execute(line, lineNumber: number + 1)
        }
        print(runner.failures == 0 ? "ok: \(runner.checks) checks passed" : "FAILED: \(runner.failures) of \(runner.checks) checks")
        exit(runner.failures == 0 ? 0 : 1)
    }

    static func spin(_ seconds: Double) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
        ensureNothingOnScreen()
    }

    private static func argument(after flag: String) -> String? {
        let arguments = CommandLine.arguments
        guard let index = arguments.firstIndex(of: flag), index + 1 < arguments.count else { return nil }
        return arguments[index + 1]
    }

    static func fail(_ message: String) -> Never {
        FileHandle.standardError.write(Data("harness: \(message)\n".utf8))
        exit(2)
    }
}

/// The harness app is never active, so no window is key and SwiftUI won't
/// move focus. This window says it is key anyway.
private final class HarnessWindow: NSWindow {
    override var isKeyWindow: Bool { true }
    override var canBecomeKey: Bool { true }

    // Never let AppKit move the window back onto a screen.
    override func constrainFrameRect(_ frameRect: NSRect, to _: NSScreen?) -> NSRect {
        frameRect
    }

    override func orderFront(_: Any?) {}
    override func makeKeyAndOrderFront(_: Any?) {}
    override func orderFrontRegardless() {}

    /// Orders the window in below the desktop wallpaper, the only place the
    /// harness lets it go.
    func orderInBelowDesktop() {
        level = belowDesktop
        super.orderFrontRegardless()
    }

    // Hold sheets instead of showing them. Snapshots render them separately.
    private var heldSheet: NSWindow?

    override var attachedSheet: NSWindow? { heldSheet }

    override func beginSheet(_ sheet: NSWindow, completionHandler _: ((NSApplication.ModalResponse) -> Void)? = nil) {
        sheet.alphaValue = 0
        heldSheet = sheet
    }

    override func endSheet(_ sheet: NSWindow) {
        if sheet === heldSheet { heldSheet = nil }
    }

    override func endSheet(_ sheet: NSWindow, returnCode _: NSApplication.ModalResponse) {
        endSheet(sheet)
    }
}

/// Gives the keyboard to the first text field that accepts it, the way macOS
/// does when a window becomes key with nothing focused.
@MainActor
private func focusFirstTextField(in window: NSWindow) {
    func first(in view: NSView) -> NSTextField? {
        if let field = view as? NSTextField, field.isEditable, field.acceptsFirstResponder { return field }
        for subview in view.subviews {
            if let field = first(in: subview) { return field }
        }
        return nil
    }
    if let root = window.contentView, let field = first(in: root) {
        window.makeFirstResponder(field)
    }
}

/// The window level just below the desktop wallpaper, which covers anything
/// there.
private let belowDesktop = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)) - 1)

/// Exits if any harness window reached the screen above the desktop
/// wallpaper, so a bug in the harness can't leave a window in front of the
/// user.
@MainActor
private func ensureNothingOnScreen() {
    let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
    let ours = windows.filter {
        ($0[kCGWindowOwnerPID as String] as? Int32) == getpid()
            && ($0[kCGWindowLayer as String] as? Int ?? 0) > belowDesktop.rawValue
    }
    guard ours.isEmpty else {
        NSApp.windows.forEach { $0.orderOut(nil) }
        Harness.fail("a window appeared on screen, stopping")
    }
}

@MainActor
private final class FrameResult {
    var image: CGImage?
}

@MainActor
private struct Runner {
    let model: InboxModel
    let window: NSWindow
    let out: URL
    var checks = 0
    var failures = 0

    mutating func execute(_ line: String, lineNumber: Int) {
        let (command, rest) = split(line)
        switch command {
        case "key":
            for token in rest.split(separator: " ") { press(String(token), lineNumber: lineNumber) }
        case "type":
            guard let textView = window.firstResponder as? NSTextView, textView.isEditable else {
                report(false, lineNumber, "type: no text field has the keyboard")
                return
            }
            textView.insertText(rest, replacementRange: textView.selectedRange())
            Harness.spin(0.2)
        case "drag":
            drag(rest, lineNumber: lineNumber)
        case "snap":
            snap(rest)
        case "state":
            print("state: \(state)")
        case "wait":
            Harness.spin(Double(rest) ?? 0.5)
        case "expect":
            expect(rest, lineNumber: lineNumber)
        default:
            Harness.fail("line \(lineNumber): unknown command \(command)")
        }
    }

    private func split(_ line: String) -> (String, String) {
        guard let space = line.firstIndex(of: " ") else { return (line, "") }
        return (String(line[..<space]), String(line[line.index(after: space)...]).trimmingCharacters(in: .whitespaces))
    }

    private mutating func press(_ token: String, lineNumber: Int) {
        let stroke = switch token {
        case "esc": KeyStroke(characters: "\u{1b}", keyCode: KeyStroke.escapeKeyCode, modifiers: [])
        case "space": KeyStroke(characters: " ", keyCode: 49, modifiers: [])
        case "delete": KeyStroke(characters: "\u{7f}", keyCode: KeyStroke.deleteKeyCode, modifiers: [])
        case "?": KeyStroke(characters: "?", keyCode: 44, modifiers: .shift)
        default: KeyStroke(characters: token, keyCode: 0, modifiers: [])
        }
        if !model.handle(stroke, in: window) {
            // Not a shortcut. A real key press would reach the focused view.
            if let textView = window.firstResponder as? NSTextView, textView.isEditable {
                textView.insertText(stroke.characters, replacementRange: textView.selectedRange())
            } else {
                report(false, lineNumber, "key \(token) did nothing")
            }
        }
        Harness.spin(0.25)
        // Responses render their annotations before they are written.
        let deadline = Date().addingTimeInterval(5)
        while !model.responding.isEmpty, Date() < deadline {
            Harness.spin(0.05)
        }
    }

    /// Sends mouse down, drags and mouse up to the view under the first
    /// point, the way a real drag arrives. `NSWindow.sendEvent` drops mouse
    /// events for a window that was never on screen, so they go to the view.
    private mutating func drag(_ rest: String, lineNumber: Int) {
        guard let canvas = model.canvasFrame, let contentView = window.contentView else {
            report(false, lineNumber, "drag: no drawing canvas on screen")
            return
        }
        let points = rest.split(separator: " ").compactMap { pair -> CGPoint? in
            let parts = pair.split(separator: ",").compactMap { Double($0) }
            guard parts.count == 2 else { return nil }
            // Window coordinates start at the bottom left.
            return CGPoint(
                x: canvas.minX + parts[0] * canvas.width,
                y: contentView.bounds.height - (canvas.minY + parts[1] * canvas.height)
            )
        }
        guard points.count >= 2 else { Harness.fail("line \(lineNumber): drag needs at least two points") }
        // Several small steps per segment, like a real mouse.
        var path = [points[0]]
        for (from, to) in zip(points, points.dropFirst()) {
            for step in 1 ... 8 {
                let t = Double(step) / 8
                path.append(CGPoint(x: from.x + (to.x - from.x) * t, y: from.y + (to.y - from.y) * t))
            }
        }
        for (index, point) in path.enumerated() {
            let type: NSEvent.EventType = index == 0 ? .leftMouseDown : index == path.count - 1 ? .leftMouseUp : .leftMouseDragged
            if let event = NSEvent.mouseEvent(
                with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
                pressure: type == .leftMouseUp ? 0 : 1
            ) {
                window.sendEvent(event)
            }
            Harness.spin(0.01)
        }
        Harness.spin(0.2)
    }

    private func snap(_ name: String) {
        Harness.spin(0.3)
        render(window, to: out.appending(path: "\(name).png"))
        // SwiftUI doesn't present sheets on a window that was never shown, so
        // render the help view by itself.
        if model.showsHelp {
            let help = NSHostingView(rootView: KeyboardHelpView().environment(model))
            help.appearance = NSAppearance(named: .aqua)
            help.frame = NSRect(origin: .zero, size: help.fittingSize)
            help.layoutSubtreeIfNeeded()
            if let rep = help.bitmapImageRepForCachingDisplay(in: help.bounds) {
                help.cacheDisplay(in: help.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: out.appending(path: "\(name)-help.png"))
            }
        }
        print("snap \(name): \(state)")
    }

    /// Renders the window's layer tree. `cacheDisplay` leaves out layer-backed
    /// content such as the sidebar rows.
    private func render(_ window: NSWindow, to url: URL) {
        guard let view = window.contentView?.superview ?? window.contentView else { return }
        view.layoutSubtreeIfNeeded()
        view.displayIfNeeded()
        let scale = 2.0
        let size = view.bounds.size
        guard let layer = view.layer,
              let rep = NSBitmapImageRep(
                  bitmapDataPlanes: nil,
                  pixelsWide: Int(size.width * scale),
                  pixelsHigh: Int(size.height * scale),
                  bitsPerSample: 8,
                  samplesPerPixel: 4,
                  hasAlpha: true,
                  isPlanar: false,
                  colorSpaceName: .deviceRGB,
                  bytesPerRow: 0,
                  bitsPerPixel: 0
              ),
              let context = NSGraphicsContext(bitmapImageRep: rep)
        else { return }
        let cg = context.cgContext
        // Window background first, since the sidebar material is see-through.
        cg.setFillColor(NSColor.windowBackgroundColor.cgColor)
        cg.fill(CGRect(x: 0, y: 0, width: size.width * scale, height: size.height * scale))
        cg.scaleBy(x: scale, y: scale)
        if layer.isGeometryFlipped || view.isFlipped {
            cg.translateBy(x: 0, y: size.height)
            cg.scaleBy(x: 1, y: -1)
        }
        layer.render(in: cg)
        // Rendering layers leaves video black. Draw each player's current frame,
        // and the drawing on that frame over it.
        for playerView in subviews(of: view, ofType: AVPlayerView.self) {
            if let player = playerView.player, let frame = currentFrame(of: player) {
                cg.draw(frame, in: playerView.convert(playerView.videoBounds, to: view))
            }
        }
        if model.selectedItem?.kind == .video, let canvas = model.canvasFrame, let place = model.currentDrawingPlace {
            cg.saveGState()
            // The canvas frame starts at the top left, the context at the bottom left.
            cg.translateBy(x: canvas.minX, y: size.height - canvas.minY)
            cg.scaleBy(x: 1, y: -1)
            cg.setStrokeColor(Drawing.color)
            cg.setLineCap(.round)
            cg.setLineJoin(.round)
            for stroke in model.drawing(at: place).strokes {
                cg.setLineWidth(stroke.width * canvas.width)
                cg.addPath(Drawing.path(of: stroke, in: canvas.size))
                cg.strokePath()
            }
            cg.restoreGState()
        }
        // The window server draws Liquid Glass and what's inside it, such as
        // the sidebar. Draw the sidebar's outline view in place instead.
        if #available(macOS 26, *) {
            for glass in subviews(of: view, ofType: NSGlassEffectView.self) {
                cg.setFillColor(NSColor(white: 0.95, alpha: 1).cgColor)
                cg.fill(glass.convert(glass.bounds, to: view))
                for outline in subviews(of: glass, ofType: NSOutlineView.self) {
                    draw(outline, into: cg, root: view)
                }
            }
        }
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
    }

    /// Draws the visible part of an outline view, with a plain highlight for
    /// the selected rows. The real highlight is a material that only the
    /// window server can draw.
    private func draw(_ outline: NSOutlineView, into cg: CGContext, root: NSView) {
        let visible = outline.visibleRect
        for row in outline.selectedRowIndexes {
            let rect = outline.rect(ofRow: row).intersection(visible).insetBy(dx: 10, dy: 1)
            cg.setFillColor(NSColor.controlAccentColor.withAlphaComponent(0.25).cgColor)
            cg.addPath(CGPath(roundedRect: outline.convert(rect, to: root), cornerWidth: 8, cornerHeight: 8, transform: nil))
            cg.fillPath()
        }
        let style = outline.selectionHighlightStyle
        outline.selectionHighlightStyle = .none
        defer { outline.selectionHighlightStyle = style }
        guard let rep = outline.bitmapImageRepForCachingDisplay(in: visible) else { return }
        outline.cacheDisplay(in: visible, to: rep)
        if let image = rep.cgImage {
            cg.draw(image, in: outline.convert(visible, to: root))
        }
    }

    /// Decodes the frame `player` shows, waiting up to a second.
    private func currentFrame(of player: AVPlayer) -> CGImage? {
        guard let asset = player.currentItem?.asset else { return nil }
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero
        let result = FrameResult()
        generator.generateCGImageAsynchronously(for: player.currentTime()) { image, _, _ in
            DispatchQueue.main.async { result.image = image }
        }
        let deadline = Date().addingTimeInterval(1)
        while result.image == nil, Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
        return result.image
    }

    private func subviews<T: NSView>(of view: NSView, ofType _: T.Type) -> [T] {
        view.subviews.flatMap { subview in
            (subview as? T).map { [$0] } ?? subviews(of: subview, ofType: T.self)
        }
    }

    private var state: String {
        let entry = model.selectedEntry
        let index = entry.map { model.draft(for: $0).itemIndex + 1 }
        return [
            "title=\(entry?.request.title ?? "-")",
            "item=\(index.map(String.init) ?? "-")",
            "editing=\(InboxModel.isEditingText(in: window))",
            "reviewed-expanded=\(model.reviewedExpanded)",
            "help=\(model.showsHelp)",
            "focus=\(String(describing: model.focus))",
            "responder=\(window.firstResponder.map { String(describing: type(of: $0)) } ?? "nil")",
        ].joined(separator: " ")
    }

    private mutating func expect(_ rest: String, lineNumber: Int) {
        let (key, value) = split(rest)
        let entry = model.selectedEntry
        let actual: String
        switch key {
        case "title":
            actual = entry?.request.title ?? "-"
        case "item":
            actual = entry.map { String(model.draft(for: $0).itemIndex + 1) } ?? "-"
        case "editing":
            actual = yesNo(InboxModel.isEditingText(in: window))
        case "reviewed-expanded":
            actual = yesNo(model.reviewedExpanded)
        case "help":
            actual = yesNo(model.showsHelp)
        case "message-expanded":
            actual = entry.map { yesNo(model.draft(for: $0).messageExpanded) } ?? "-"
        case "playing":
            actual = yesNo(model.activePlayback?.isPlaying ?? false)
        case "frame":
            let playback = model.activePlayback
            let timing = playback?.timing
            let frame = playback.flatMap { timing?.frame(at: $0.currentTime) }
            actual = frame.map { "\($0) / \(timing?.frameCount ?? 0)" } ?? "-"
        case "item-comment":
            actual = entry.map { model.draft(for: $0).items[model.draft(for: $0).itemIndex].comment } ?? "-"
        case "comment":
            actual = entry.map { model.draft(for: $0).comment } ?? "-"
        case "strokes":
            actual = model.currentDrawingPlace.map { String(model.drawing(at: $0).strokes.count) } ?? "-"
        case "annotations":
            let parts = value.components(separatedBy: ": ")
            let match = (model.pending + model.reviewed).first { $0.request.title == parts[0] }
            let annotations = match.flatMap { model.inbox.loadResponse(id: $0.id) }?.items.flatMap { $0.annotations ?? [] } ?? []
            let copies = out.appending(path: "annotations", directoryHint: .isDirectory)
            try? FileManager.default.createDirectory(at: copies, withIntermediateDirectories: true)
            var missing = 0
            for annotation in annotations {
                let file = URL(fileURLWithPath: annotation.file)
                let copy = copies.appending(path: file.lastPathComponent)
                try? FileManager.default.removeItem(at: copy)
                if (try? FileManager.default.copyItem(at: file, to: copy)) == nil { missing += 1 }
            }
            actual = missing == 0 ? String(annotations.count) : "\(annotations.count), \(missing) missing"
            report(actual == parts.dropFirst().joined(separator: ": "), lineNumber, "expect annotations \(value), got \(actual)")
            return
        case "response":
            // `response <title>: <status> [choice]`
            let parts = value.components(separatedBy: ": ")
            let title = parts.first ?? ""
            let match = (model.pending + model.reviewed).first { $0.request.title == title }
            let response = match.flatMap { model.inbox.loadResponse(id: $0.id) }
            actual = response.map { r in [r.status.rawValue, r.choice.map(String.init)].compactMap(\.self).joined(separator: " ") } ?? "none"
            report(actual == parts.dropFirst().joined(separator: ": "), lineNumber, "expect response \(value), got \(actual)")
            return
        default:
            Harness.fail("line \(lineNumber): unknown expectation \(key)")
        }
        report(actual == value, lineNumber, "expect \(key) \(value), got \(actual)")
    }

    private func yesNo(_ value: Bool) -> String { value ? "yes" : "no" }

    private mutating func report(_ passed: Bool, _ lineNumber: Int, _ message: String) {
        checks += 1
        if !passed {
            failures += 1
            print("line \(lineNumber): FAIL \(message)")
        }
    }
}
