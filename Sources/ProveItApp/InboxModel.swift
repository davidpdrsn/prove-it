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

/// Where a drawing sits: on an image or SVG, or on one frame of a video.
enum DrawingPlace: Hashable {
    case image
    /// Counted from 1, like the frame counter under the video.
    case frame(Int)
}

/// The reviewer's feedback on one item, not sent yet.
struct ItemDraft: Equatable {
    var comment = ""
    var drawings: [DrawingPlace: Drawing] = [:]

    var hasFeedback: Bool {
        !comment.isEmpty || drawings.values.contains { !$0.isEmpty }
    }
}

/// What the reviewer has entered for a review but not sent yet. Kept per
/// review so switching reviews doesn't lose comments or drawings.
struct ReviewDraft: Equatable {
    var itemIndex: Int
    /// Lines up with the request's items.
    var items: [ItemDraft]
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
    /// Where the drawing canvas is in the window, with the origin at the top
    /// left. The UI test harness drags across it.
    @ObservationIgnored var canvasFrame: CGRect?
    /// Reviews whose response is being written. Their annotations take a
    /// moment to render.
    @ObservationIgnored private(set) var responding: Set<String> = []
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
        let saved = entry.response?.items.map { ItemDraft(comment: $0.comment ?? "") } ?? []
        return ReviewDraft(
            itemIndex: entry.response?.choice ?? 0,
            items: saved.count == count ? saved : Array(repeating: ItemDraft(), count: count),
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

    // MARK: - Drawing

    /// Where a stroke drawn now would go: the image or SVG on screen, or the
    /// paused frame of the video on screen. Nil for reviewed requests.
    var currentDrawingPlace: DrawingPlace? {
        guard selectedEntry?.isPending == true, let item = selectedItem else { return nil }
        switch item.kind {
        case .image: return .image
        case .svg: return showsSVGSource ? nil : .image
        case .video:
            guard let playback = activePlayback, !playback.isPlaying,
                  let frame = playback.timing?.frame(at: playback.currentTime) else { return nil }
            return .frame(frame)
        case .text, .code: return nil
        }
    }

    /// The drawing at `place` on the item on screen.
    func drawing(at place: DrawingPlace) -> Drawing {
        guard let entry = selectedEntry else { return Drawing() }
        let draft = draft(for: entry)
        return draft.items[draft.itemIndex].drawings[place] ?? Drawing()
    }

    /// Frames of the video on screen that have a drawing, in order.
    var drawnFrames: [Int] {
        guard let entry = selectedEntry else { return [] }
        let draft = draft(for: entry)
        return draft.items[draft.itemIndex].drawings.compactMap { place, drawing in
            if case .frame(let frame) = place, !drawing.isEmpty { frame } else { nil }
        }
        .sorted()
    }

    func addStroke(_ stroke: Stroke, at place: DrawingPlace) {
        changeDrawing(at: place) { $0.strokes.append(stroke) }
    }

    func clearDrawing(at place: DrawingPlace) {
        changeDrawing(at: place) { $0.strokes.removeAll() }
    }

    /// Removes the last stroke on the image or frame on screen. Returns false
    /// when there is nothing to remove.
    func removeLastStroke() -> Bool {
        guard let place = currentDrawingPlace, !drawing(at: place).isEmpty else { return false }
        changeDrawing(at: place) { _ = $0.strokes.popLast() }
        return true
    }

    private func changeDrawing(at place: DrawingPlace, _ change: (inout Drawing) -> Void) {
        guard let entry = selectedEntry, entry.isPending else { return }
        updateDraft(for: entry) { draft in
            var drawing = draft.items[draft.itemIndex].drawings[place] ?? Drawing()
            change(&drawing)
            draft.items[draft.itemIndex].drawings[place] = drawing.isEmpty ? nil : drawing
        }
    }

    // MARK: - Responding

    /// Writes the drawings and the response, then moves on to the next pending
    /// review, or clears the selection when none are left. `status` comes from
    /// one of `responseActions(for: entry)`. `chosen` chooses the item on screen.
    func respond(to entry: InboxEntry, status: ReviewStatus) {
        guard entry.isPending, !responding.contains(entry.id) else { return }
        responding.insert(entry.id)
        let draft = draft(for: entry)
        Task {
            defer { responding.remove(entry.id) }
            do {
                let annotations = try await writeAnnotations(for: entry.request, draft: draft)
                let response = inbox.makeResponse(
                    for: entry.request,
                    status: status,
                    choice: status == .chosen ? draft.itemIndex : nil,
                    comment: draft.comment,
                    itemComments: draft.items.map(\.comment),
                    itemAnnotations: annotations
                )
                try inbox.writeResponse(response)
            } catch {
                errorMessage = "Couldn't save the response: \(error.localizedDescription)"
                return
            }
            focus = nil
            drafts[entry.id] = nil
            let next = pending.first { $0.id != entry.id }?.id
            reload()
            if selection == entry.id {
                selection = next
            }
        }
    }

    /// Writes a PNG for every drawing in `draft`, lined up with the items.
    private func writeAnnotations(for request: ReviewRequest, draft: ReviewDraft) async throws -> [[Annotation]] {
        var result: [[Annotation]] = []
        for (index, item) in request.items.enumerated() {
            let url = inbox.fileURL(for: item, requestID: request.id)
            var annotations: [Annotation] = []
            for (place, drawing) in draft.items[index].drawings.sorted(by: { $0.key.order < $1.key.order }) {
                switch place {
                case .image:
                    guard let image = MediaImage.load(url, kind: item.kind) else {
                        throw InboxError.cantRenderDrawing(item.name)
                    }
                    annotations.append(try inbox.writeAnnotation(
                        drawing, onto: image, item: item, index: index, requestID: request.id
                    ))
                case .frame(let frame):
                    let (image, time) = try await MediaImage.loadFrame(frame, of: url)
                    annotations.append(try inbox.writeAnnotation(
                        drawing, onto: image, item: item, index: index, frame: frame, time: time, requestID: request.id
                    ))
                }
            }
            result.append(annotations)
        }
        return result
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
