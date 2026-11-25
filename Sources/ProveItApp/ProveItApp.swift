import AppKit
import SwiftUI

@main
enum Main {
    @MainActor
    static func main() {
        if CommandLine.arguments.contains("--harness") {
            Harness.run()
        } else {
            ProveItApp.main()
        }
    }
}

struct ProveItApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var model = InboxModel()

    var body: some Scene {
        Window("Prove It", id: "main") {
            ContentView()
                .environment(model)
                .frame(minWidth: 820, minHeight: 520)
        }
        .commands {
            CommandGroup(replacing: .help) {
                Button("Keyboard Shortcuts") { model.showsHelp = true }
            }
            CommandMenu("Inbox") {
                Button("Next Review") { model.selectAdjacent(offset: 1) }
                    .keyboardShortcut(.downArrow, modifiers: [.command, .option])
                Button("Previous Review") { model.selectAdjacent(offset: -1) }
                    .keyboardShortcut(.upArrow, modifiers: [.command, .option])
                Button(model.reviewedExpanded ? "Fold Reviewed" : "Unfold Reviewed") {
                    model.reviewedExpanded.toggle()
                }
                Divider()
                Button("Reveal Inbox in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([model.inbox.inboxDirectory])
                }
            }
            ReviewCommands(model: model)
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_: Notification) {
        // `swift run ProveIt` starts a bare executable without an app bundle.
        // It needs these calls to get a Dock icon and come to the front.
        if Bundle.main.bundleIdentifier == nil {
            NSApp.setActivationPolicy(.regular)
            NSApp.activate()
        }
    }

    // Keep running with no windows so the Dock badge stays current.
    func applicationShouldTerminateAfterLastWindowClosed(_: NSApplication) -> Bool {
        false
    }
}
