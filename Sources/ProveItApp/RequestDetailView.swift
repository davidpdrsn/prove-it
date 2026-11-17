import ProveItCore
import SwiftUI

struct RequestDetailView: View {
    @Environment(InboxModel.self) private var model
    let entry: InboxEntry

    @State private var itemIndex: Int
    @State private var itemComments: [String]
    @State private var comment: String

    init(entry: InboxEntry) {
        self.entry = entry
        // Open decided suggestions on the chosen one.
        _itemIndex = State(initialValue: entry.response?.choice ?? 0)
        let count = entry.request.items.count
        let saved = entry.response?.items.map { $0.comment ?? "" } ?? []
        _itemComments = State(initialValue: saved.count == count ? saved : Array(repeating: "", count: count))
        _comment = State(initialValue: entry.response?.comment ?? "")
    }

    private var request: ReviewRequest { entry.request }
    private var items: [ReviewItem] { request.items }
    private var isReadOnly: Bool { !entry.isPending }
    private var isSuggestions: Bool { request.mode == .suggestions }

    /// "Option 2" for suggestions, the file name for proof.
    private func itemTitle(_ index: Int) -> String {
        isSuggestions ? "Option \(index + 1)" : items[index].name
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if items.count > 1 {
                itemTabs
                Divider()
            }
            if items.indices.contains(itemIndex) {
                let item = items[itemIndex]
                ItemViewer(item: item, url: model.inbox.fileURL(for: item, requestID: request.id))
                    .id(itemIndex)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ContentUnavailableView("No items", systemImage: "doc")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            Divider()
            footer
        }
        .navigationTitle(request.title)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(request.title)
                    .font(.title2.weight(.semibold))
                    .textSelection(.enabled)
                Spacer()
                if let response = entry.response {
                    Label {
                        Text("\(response.summary(mode: request.mode)), \(response.respondedAt.formatted(.relative(presentation: .named)))")
                    } icon: {
                        StatusIcon(status: response.status)
                    }
                    .font(.callout)
                }
            }
            if let message = request.message, !message.isEmpty {
                Text(message)
                    .textSelection(.enabled)
            }
            Text(metadata)
                .font(.caption)
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
    }

    private var metadata: String {
        [
            request.agent,
            request.cwd,
            request.createdAt.formatted(date: .abbreviated, time: .shortened),
            request.id,
        ]
        .compactMap(\.self)
        .joined(separator: " · ")
    }

    private var itemTabs: some View {
        HStack(spacing: 8) {
            Button { itemIndex = max(itemIndex - 1, 0) } label: {
                Image(systemName: "chevron.left")
            }
            .keyboardShortcut("[", modifiers: .command)
            .disabled(itemIndex == 0)
            .help("Previous item (⌘[)")

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                        let isChoice = entry.response?.status == .chosen && entry.response?.choice == index
                        Button { itemIndex = index } label: {
                            Label(
                                isSuggestions ? "Option \(index + 1): \(item.name)" : "\(index + 1). \(item.name)",
                                systemImage: isChoice ? "checkmark.circle.fill" : item.kind.systemImage
                            )
                            .lineLimit(1)
                        }
                        .buttonStyle(.bordered)
                        .tint(index == itemIndex ? .accentColor : (isChoice ? .green : nil))
                        .modifier(NumberShortcut(index: index))
                        .overlay(alignment: .topTrailing) {
                            if !itemComments[index].isEmpty {
                                Circle().fill(.orange).frame(width: 6, height: 6).offset(x: 2, y: -2)
                            }
                        }
                    }
                }
                .padding(.vertical, 2)
            }

            Button { itemIndex = min(itemIndex + 1, items.count - 1) } label: {
                Image(systemName: "chevron.right")
            }
            .keyboardShortcut("]", modifiers: .command)
            .disabled(itemIndex == items.count - 1)
            .help("Next item (⌘])")
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 8) {
            if items.indices.contains(itemIndex) {
                TextField(
                    "Comment on \(itemTitle(itemIndex))",
                    text: $itemComments[itemIndex],
                    axis: .vertical
                )
                .lineLimit(1 ... 4)
            }
            TextField("Overall comment", text: $comment, axis: .vertical)
                .lineLimit(1 ... 6)

            if !isReadOnly, isSuggestions {
                HStack {
                    Spacer()
                    Button("Reject All", role: .destructive) { respond(.rejected) }
                        .keyboardShortcut(.delete, modifiers: [.command, .shift])
                        .help("⇧⌘⌫")
                    Button("Choose Option \(itemIndex + 1)") { respond(.chosen, choice: itemIndex) }
                        .keyboardShortcut(.return, modifiers: .command)
                        .buttonStyle(.borderedProminent)
                        .help("⌘↩ chooses the option you're looking at")
                }
            } else if !isReadOnly {
                HStack {
                    Spacer()
                    Button("Reject", role: .destructive) { respond(.rejected) }
                        .keyboardShortcut(.delete, modifiers: [.command, .shift])
                        .help("⇧⌘⌫")
                    Button("Request Changes") { respond(.changesRequested) }
                        .keyboardShortcut(.return, modifiers: [.command, .shift])
                        .help("⇧⌘↩")
                    Button("Approve") { respond(.approved) }
                        .keyboardShortcut(.return, modifiers: .command)
                        .buttonStyle(.borderedProminent)
                        .help("⌘↩")
                }
            }
        }
        .textFieldStyle(.roundedBorder)
        .disabled(isReadOnly)
        .padding()
    }

    private func respond(_ status: ReviewStatus, choice: Int? = nil) {
        model.respond(to: entry, status: status, choice: choice, comment: comment, itemComments: itemComments)
    }
}

/// ⌘1 to ⌘9 select the first nine items.
private struct NumberShortcut: ViewModifier {
    let index: Int

    func body(content: Content) -> some View {
        if index < 9 {
            content
                .keyboardShortcut(KeyEquivalent(Character(String(index + 1))), modifiers: .command)
                .help("⌘\(index + 1)")
        } else {
            content
        }
    }
}

extension ItemKind {
    var systemImage: String {
        switch self {
        case .image: "photo"
        case .video: "film"
        case .svg: "square.on.circle"
        case .text: "doc.text"
        case .code: "chevron.left.forwardslash.chevron.right"
        }
    }
}
