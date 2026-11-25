import AppKit
import ProveItCore
import SwiftUI

/// Single-key, vim-style shortcuts. They work everywhere in the main window
/// except while typing in a comment field, where Esc goes back to navigating.
enum KeyBindings {
    static let all: [(keys: String, action: String)] = [
        ("j  k", "Next and previous review"),
        ("h  l", "Previous and next item in the review"),
        ("1 – 9", "Jump to an item"),
        ("a", "Approve, or choose the suggestion on screen"),
        ("r", "Request changes"),
        ("x", "Reject, or reject all suggestions"),
        ("i", "Comment on the item on screen"),
        ("o", "Write the overall comment"),
        ("esc", "Stop typing"),
        ("m", "Show or hide the full message"),
        ("z", "Fold or unfold Reviewed"),
        ("space", "Play or pause a video"),
        (",  .", "Step a video one frame back or forward"),
        ("s", "Show an SVG's source or rendering"),
        ("drag", "Draw on an image, an SVG or a video frame"),
        ("delete", "Remove the last line drawn on the image or frame"),
        ("d  u", "Scroll text and code down or up"),
        ("?", "Show these shortcuts"),
    ]
}

/// The parts of a key event the handler needs. NSEvent isn't Sendable.
struct KeyStroke: Sendable {
    var characters: String
    var keyCode: UInt16
    var modifiers: NSEvent.ModifierFlags

    static let escapeKeyCode: UInt16 = 53
    static let deleteKeyCode: UInt16 = 51

    var isEscape: Bool { keyCode == Self.escapeKeyCode }
    var isDelete: Bool { keyCode == Self.deleteKeyCode }
}

extension InboxModel {
    /// Sees key presses before any view does, so letters never reach the
    /// sidebar's type-to-select.
    func installKeyMonitor() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let stroke = KeyStroke(
                characters: event.charactersIgnoringModifiers ?? "",
                keyCode: event.keyCode,
                modifiers: event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            )
            let window = event.window
            let handled = MainActor.assumeIsolated { self?.handle(stroke, in: window) ?? false }
            return handled ? nil : event
        }
    }

    /// Returns true when the key press was a shortcut. `window` is the window
    /// the key press went to.
    func handle(_ key: KeyStroke, in window: NSWindow?) -> Bool {
        if showsHelp {
            guard key.isEscape || key.characters == "?" else { return false }
            showsHelp = false
            return true
        }
        if let window, Self.isEditingText(in: window) {
            guard key.isEscape else { return false }
            stopEditing(in: window)
            return true
        }
        // Leave alerts, sheets and menu shortcuts alone.
        guard let window, window.attachedSheet == nil, !(window is NSPanel) else {
            return false
        }
        guard key.modifiers.isDisjoint(with: [.command, .control, .option]) else { return false }

        if let entry = selectedEntry,
           let action = responseActions(for: entry).first(where: { $0.key == key.characters })
        {
            respond(to: entry, status: action.status)
            return true
        }

        if key.isDelete {
            return removeLastStroke()
        }

        switch key.characters {
        case "j": selectAdjacent(offset: 1)
        case "k": selectAdjacent(offset: -1)
        case "h": selectItem(offset: -1)
        case "l": selectItem(offset: 1)
        case "i": startEditing(.item)
        case "o": startEditing(.overall)
        case "m": return toggleMessage()
        case "z": reviewedExpanded.toggle()
        case " ": return togglePlayback()
        case ",": return stepVideo(by: -1)
        case ".": return stepVideo(by: 1)
        case "s": return toggleSVGSource()
        case "d": scrollRequest = ScrollRequest(lines: 20)
        case "u": scrollRequest = ScrollRequest(lines: -20)
        case "?": showsHelp = true
        case let digit where digit.count == 1 && ("1" ... "9").contains(digit):
            selectItem(index: Int(digit)! - 1)
        default:
            return false
        }
        return true
    }

    /// True while a text field in `window` has the keyboard.
    static func isEditingText(in window: NSWindow) -> Bool {
        (window.firstResponder as? NSTextView)?.isEditable == true
    }

    private func startEditing(_ field: CommentField) {
        guard selectedEntry?.isPending == true else { return }
        focus = field
    }

    func stopEditing(in window: NSWindow) {
        focus = nil
        window.makeFirstResponder(nil)
    }

    private func togglePlayback() -> Bool {
        guard selectedItem?.kind == .video, let playback = activePlayback else { return false }
        playback.togglePlay()
        return true
    }

    private func stepVideo(by frames: Int) -> Bool {
        guard selectedItem?.kind == .video, let playback = activePlayback else { return false }
        playback.step(by: frames)
        return true
    }

    private func toggleSVGSource() -> Bool {
        guard selectedItem?.kind == .svg else { return false }
        showsSVGSource.toggle()
        return true
    }
}

struct KeyboardHelpView: View {
    @Environment(InboxModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Keyboard shortcuts")
                .font(.title2.weight(.semibold))
            Grid(alignment: .leading, horizontalSpacing: 20, verticalSpacing: 8) {
                ForEach(KeyBindings.all, id: \.keys) { binding in
                    GridRow {
                        Text(binding.keys)
                            .font(.system(.body, design: .monospaced).weight(.semibold))
                            .gridColumnAlignment(.trailing)
                        Text(binding.action)
                    }
                }
            }
            HStack {
                Text("Press ? or esc to close.")
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Done") { model.showsHelp = false }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(minWidth: 420)
    }
}
