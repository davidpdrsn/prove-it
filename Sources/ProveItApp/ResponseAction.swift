import ProveItCore
import SwiftUI

/// A way to answer a review. The footer shows these as buttons and the Review
/// menu as commands with the ⌘ shortcuts.
///
/// The shortcuts live on the menu, not on the buttons. AppKit draws every
/// button whose key equivalent is return as the blue default button, even
/// with modifiers, so a ⇧⌘↩ button would look like Approve.
struct ResponseAction: Identifiable {
    let title: String
    let status: ReviewStatus
    /// The single-key shortcut. `InboxModel.handle(_:in:)` handles it.
    let key: String
    let shortcut: KeyboardShortcut
    let shortcutLabel: String
    /// The blue button. Only one action per mode has it.
    var isPrimary = false

    var id: ReviewStatus { status }
    var help: String { "\(key) or \(shortcutLabel)" }

    /// In footer order, the primary action last.
    static func all(for mode: ReviewMode, itemIndex: Int) -> [ResponseAction] {
        let reject = KeyboardShortcut(.delete, modifiers: [.command, .shift])
        switch mode {
        case .proof:
            return [
                ResponseAction(title: "Reject", status: .rejected, key: "x", shortcut: reject, shortcutLabel: "⇧⌘⌫"),
                ResponseAction(
                    title: "Request Changes",
                    status: .changesRequested,
                    key: "r",
                    shortcut: KeyboardShortcut(.return, modifiers: [.command, .shift]),
                    shortcutLabel: "⇧⌘↩"
                ),
                ResponseAction(
                    title: "Approve",
                    status: .approved,
                    key: "a",
                    shortcut: KeyboardShortcut(.return, modifiers: .command),
                    shortcutLabel: "⌘↩",
                    isPrimary: true
                ),
            ]
        case .suggestions:
            return [
                ResponseAction(title: "Reject All", status: .rejected, key: "x", shortcut: reject, shortcutLabel: "⇧⌘⌫"),
                ResponseAction(
                    title: "Choose Option \(itemIndex + 1)",
                    status: .chosen,
                    key: "a",
                    shortcut: KeyboardShortcut(.return, modifiers: .command),
                    shortcutLabel: "⌘↩",
                    isPrimary: true
                ),
            ]
        }
    }
}

extension InboxModel {
    /// The ways to answer `entry`. None once it has a response.
    func responseActions(for entry: InboxEntry) -> [ResponseAction] {
        guard entry.isPending else { return [] }
        return ResponseAction.all(for: entry.request.mode, itemIndex: draft(for: entry).itemIndex)
    }
}

/// The Review menu. It answers the selected review and holds the ⌘ shortcuts
/// for the footer buttons.
struct ReviewCommands: Commands {
    let model: InboxModel

    var body: some Commands {
        CommandMenu("Review") {
            if let entry = model.selectedEntry, entry.isPending {
                ForEach(model.responseActions(for: entry).reversed()) { action in
                    Button(action.title) { model.respond(to: entry, status: action.status) }
                        .keyboardShortcut(action.shortcut)
                }
            } else {
                Button("Nothing to Review") {}
                    .disabled(true)
            }
        }
    }
}
