import AppKit
import Observation
import ProveItCore

struct InboxEntry: Identifiable, Hashable {
    var request: ReviewRequest
    var response: ReviewResponse?

    var id: String { request.id }
    var isPending: Bool { response == nil }
}

/// The comment fields in the detail view.
enum CommentField: Hashable {
    case item
    case overall
}

/// What the reviewer has entered for a review but not sent yet. Kept per
/// review so switching reviews doesn't lose comments.
struct ReviewDraft: Equatable {
    var itemIndex: Int
    var itemComments: [String]
    var comment: String
    /// The agent's message shows one line until the reviewer expands it, so
    /// a long message doesn't shrink the item.
    var messageExpanded = false
}

/// Asks the text viewer to scroll by a number of lines.
struct ScrollRequest: Equatable {
    let id = UUID()
    let lines: Int
}

@MainActor
@Observable
final class InboxModel {
    let inbox: Inbox

    /// Pending reviews, oldest first, so the queue reads top to bottom.
    private(set) var pending: [InboxEntry] = []
    /// Reviewed requests, newest first.
    private(set) var reviewed: [InboxEntry] = []
    var selection: String?
    var errorMessage: String?

    var pendingExpanded = true
    /// Reviewed starts folded so the sidebar shows what still needs a review.
    var reviewedExpanded = false

    /// The comment field being edited. Nil while navigating with the keyboard.
    var focus: CommentField?
    var showsSVGSource = false
    var showsHelp = false
    var scrollRequest: ScrollRequest?

    private(set) var drafts: [String: ReviewDraft] = [:]

    /// The video on screen, for keyboard playback control.
    @ObservationIgnored var activePlayback: VideoPlayback?
    @ObservationIgnored var keyMonitor: Any?
    @ObservationIgnored private var watcher: DirectoryWatcher?
    @ObservationIgnored private var knownPending: Set<String> = []
    @ObservationIgnored private var hasLoaded = false

    init(inbox: Inbox = .default) {
        self.inbox = inbox
        do {
            try inbox.ensureDirectories()
        } catch {
            errorMessage = "Couldn't create \(inbox.inboxDirectory.path): \(error.localizedDescription)"
        }
        reload()
        watcher = DirectoryWatcher(url: inbox.inboxDirectory) { [weak self] in
            self?.reload()
        }
        // SwiftUI creates the model before NSApp exists. Reload once the run loop
        // starts so the Dock badge gets set.
        DispatchQueue.main.async { [weak self] in
            self?.reload()
        }
    }

    var isEmpty: Bool { pending.isEmpty && reviewed.isEmpty }

    func entry(id: String?) -> InboxEntry? {
        guard let id else { return nil }
        return pending.first { $0.id == id } ?? reviewed.first { $0.id == id }
    }

    var selectedEntry: InboxEntry? { entry(id: selection) }

    /// The item on screen in the selected review.
    var selectedItem: ReviewItem? {
        guard let entry = selectedEntry else { return nil }
        let items = entry.request.items
        let index = draft(for: entry).itemIndex
        return items.indices.contains(index) ? items[index] : nil
    }

    func reload() {
        let entries = inbox.loadRequests().map {
            InboxEntry(request: $0, response: inbox.loadResponse(id: $0.id))
        }
        pending = entries.filter(\.isPending).sorted { $0.request.createdAt < $1.request.createdAt }
        reviewed = entries.filter { !$0.isPending }

        if entry(id: selection) == nil {
            selection = pending.first?.id
        }
        let ids = Set(entries.map(\.id))
        drafts = drafts.filter { ids.contains($0.key) }

        let pendingIDs = Set(pending.map(\.id))
        let arrived = pendingIDs.subtracting(knownPending)
        let isFirstLoad = !hasLoaded
        knownPending = pendingIDs
        hasLoaded = true

        guard let app = NSApp else { return }
        // A critical request keeps the Dock icon bouncing until the app is
        // activated. An informational one bounces once.
        if !isFirstLoad, !arrived.isEmpty, !app.isActive {
            app.requestUserAttention(.criticalRequest)
        }
        app.dockTile.badgeLabel = pending.isEmpty ? nil : "\(pending.count)"
    }

    // MARK: - Drafts

    func draft(for entry: InboxEntry) -> ReviewDraft {
        if let draft = drafts[entry.id] { return draft }
        // Reviewed requests show what was sent, opened on the chosen suggestion.
        let count = entry.request.items.count
        let saved = entry.response?.items.map { $0.comment ?? "" } ?? []
        return ReviewDraft(
            itemIndex: entry.response?.choice ?? 0,
            itemComments: saved.count == count ? saved : Array(repeating: "", count: count),
            comment: entry.response?.comment ?? ""
        )
    }

    func updateDraft(for entry: InboxEntry, _ change: (inout ReviewDraft) -> Void) {
        var draft = draft(for: entry)
        change(&draft)
        drafts[entry.id] = draft
    }

    // MARK: - Navigation

    /// Reviews in sidebar order, leaving out folded sections.
    var visibleIDs: [String] {
        ((pendingExpanded ? pending : []) + (reviewedExpanded ? reviewed : [])).map(\.id)
    }

    /// Moves the selection through the visible reviews.
    func selectAdjacent(offset: Int) {
        let ids = visibleIDs
        guard !ids.isEmpty else { return }
        guard let current = selection, let index = ids.firstIndex(of: current) else {
            selection = offset >= 0 ? ids.first : ids.last
            return
        }
        selection = ids[min(max(index + offset, 0), ids.count - 1)]
    }

    /// Expands or collapses the selected review's message. Returns false
    /// when the review has no message.
    func toggleMessage() -> Bool {
        guard let entry = selectedEntry, entry.request.message?.isEmpty == false else { return false }
        updateDraft(for: entry) { $0.messageExpanded.toggle() }
        return true
    }

    func selectItem(offset: Int) {
        guard let entry = selectedEntry else { return }
        selectItem(index: draft(for: entry).itemIndex + offset)
    }

    func selectItem(index: Int) {
        guard let entry = selectedEntry else { return }
        let clamped = min(max(index, 0), entry.request.items.count - 1)
        updateDraft(for: entry) { $0.itemIndex = clamped }
    }

    // MARK: - Responding

    /// Writes the response and moves on to the next pending review, or clears
    /// the selection when none are left. `status` comes from one of
    /// `responseActions(for: entry)`. `chosen` chooses the item on screen.
    func respond(to entry: InboxEntry, status: ReviewStatus) {
        guard entry.isPending else { return }
        let draft = draft(for: entry)
        let response = inbox.makeResponse(
            for: entry.request,
            status: status,
            choice: status == .chosen ? draft.itemIndex : nil,
            comment: draft.comment,
            itemComments: draft.itemComments
        )
        do {
            try inbox.writeResponse(response)
        } catch {
            errorMessage = "Couldn't save the response: \(error.localizedDescription)"
            return
        }
        focus = nil
        drafts[entry.id] = nil
        let next = pending.first { $0.id != entry.id }?.id
        reload()
        selection = next
    }

    func trash(ids: Set<String>) {
        for id in ids {
            do {
                try inbox.trash(id: id)
            } catch {
                errorMessage = "Couldn't move \(id) to the Trash: \(error.localizedDescription)"
            }
        }
        reload()
    }
}

/// Calls `onChange` when entries are added to or removed from a directory.
/// It doesn't see changes inside subdirectories.
final class DirectoryWatcher {
    private let source: DispatchSourceFileSystemObject

    init?(url: URL, onChange: @escaping @MainActor () -> Void) {
        let descriptor = open(url.path, O_EVTONLY)
        guard descriptor >= 0 else { return nil }
        source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: descriptor,
            eventMask: [.write, .rename, .delete, .link],
            queue: .main
        )
        source.setEventHandler {
            MainActor.assumeIsolated { onChange() }
        }
        source.setCancelHandler { close(descriptor) }
        source.resume()
    }

    deinit {
        source.cancel()
    }
}
