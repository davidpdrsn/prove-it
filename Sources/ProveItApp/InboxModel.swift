import AppKit
import Observation
import ProveItCore

struct InboxEntry: Identifiable, Hashable {
    var request: ReviewRequest
    var response: ReviewResponse?

    var id: String { request.id }
    var isPending: Bool { response == nil }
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

    func reload() {
        let entries = inbox.loadRequests().map {
            InboxEntry(request: $0, response: inbox.loadResponse(id: $0.id))
        }
        pending = entries.filter(\.isPending).sorted { $0.request.createdAt < $1.request.createdAt }
        reviewed = entries.filter { !$0.isPending }

        if entry(id: selection) == nil {
            selection = pending.first?.id
        }

        let pendingIDs = Set(pending.map(\.id))
        let arrived = pendingIDs.subtracting(knownPending)
        let isFirstLoad = !hasLoaded
        knownPending = pendingIDs
        hasLoaded = true

        guard let app = NSApp else { return }
        if !isFirstLoad, !arrived.isEmpty, !app.isActive {
            app.requestUserAttention(.informationalRequest)
        }
        app.dockTile.badgeLabel = pending.isEmpty ? nil : "\(pending.count)"
    }

    /// Writes the response and moves on to the next pending review.
    func respond(
        to entry: InboxEntry,
        status: ReviewStatus,
        choice: Int? = nil,
        comment: String,
        itemComments: [String]
    ) {
        let response = inbox.makeResponse(
            for: entry.request,
            status: status,
            choice: choice,
            comment: comment,
            itemComments: itemComments
        )
        do {
            try inbox.writeResponse(response)
        } catch {
            errorMessage = "Couldn't save the response: \(error.localizedDescription)"
            return
        }
        let next = pending.first { $0.id != entry.id }?.id
        reload()
        selection = next ?? entry.id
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

    /// Moves the selection through the sidebar order: pending, then reviewed.
    func selectAdjacent(offset: Int) {
        let ids = (pending + reviewed).map(\.id)
        guard !ids.isEmpty else { return }
        guard let current = selection, let index = ids.firstIndex(of: current) else {
            selection = ids.first
            return
        }
        selection = ids[min(max(index + offset, 0), ids.count - 1)]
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
