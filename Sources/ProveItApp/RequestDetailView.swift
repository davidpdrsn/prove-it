import ProveItCore
import SwiftUI

struct RequestDetailView: View {
    @Environment(InboxModel.self) private var model
    let entry: InboxEntry

    @FocusState private var focusedField: CommentField?

    private var request: ReviewRequest { entry.request }
    private var items: [ReviewItem] { request.items }
    private var isReadOnly: Bool { !entry.isPending }
    private var isSuggestions: Bool { request.mode == .suggestions }
    private var itemIndex: Int { model.draft(for: entry).itemIndex }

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
        // Keep SwiftUI focus and the model in sync, so `i`, `o` and esc work.
        .onChange(of: model.focus, initial: true) { _, field in
            if focusedField != field { focusedField = field }
        }
        .onChange(of: focusedField) { _, field in
            if model.focus != field { model.focus = field }
        }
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
                messageView(message)
            }
            Text(metadata)
                .font(.caption)
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
    }

    /// The full message when expanded. Otherwise its first line, with a
    /// button to expand it when the line doesn't show all of it.
    @ViewBuilder
    private func messageView(_ message: String) -> some View {
        let firstLine = message.prefix { !$0.isNewline }
        if model.draft(for: entry).messageExpanded {
            VStack(alignment: .leading, spacing: 4) {
                Text(message)
                    .textSelection(.enabled)
                messageToggle("Show less")
            }
        } else if firstLine.count < message.count {
            collapsedMessage(String(firstLine))
        } else {
            ViewThatFits(in: .horizontal) {
                Text(message)
                    .textSelection(.enabled)
                    .fixedSize()
                collapsedMessage(message)
            }
        }
    }

    private func collapsedMessage(_ line: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(line)
                .lineLimit(1)
                .truncationMode(.tail)
                .textSelection(.enabled)
            messageToggle("Show more")
                .layoutPriority(1)
        }
    }

    private func messageToggle(_ title: String) -> some View {
        Button(title) { _ = model.toggleMessage() }
            .buttonStyle(.link)
            .font(.callout)
            .help("Show or hide the full message (m)")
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
            Button { model.selectItem(offset: -1) } label: {
                Image(systemName: "chevron.left")
            }
            .keyboardShortcut("[", modifiers: .command)
            .disabled(itemIndex == 0)
            .help("Previous item (h)")

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                        let isChoice = entry.response?.status == .chosen && entry.response?.choice == index
                        let isOnScreen = index == itemIndex
                        Button { model.selectItem(index: index) } label: {
                            Label {
                                Text(isSuggestions ? "Option \(index + 1): \(item.name)" : "\(index + 1). \(item.name)")
                            } icon: {
                                if isChoice {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundStyle(isOnScreen ? .white : .green)
                                } else {
                                    Image(systemName: item.kind.systemImage)
                                }
                            }
                            .lineLimit(1)
                        }
                        .modifier(ItemTabStyle(isOnScreen: isOnScreen, isChoice: isChoice))
                        .modifier(NumberShortcut(index: index))
                        .overlay(alignment: .topTrailing) {
                            if !model.draft(for: entry).itemComments[index].isEmpty {
                                Circle().fill(.orange).frame(width: 6, height: 6).offset(x: 2, y: -2)
                            }
                        }
                    }
                }
                .padding(.vertical, 2)
            }

            Button { model.selectItem(offset: 1) } label: {
                Image(systemName: "chevron.right")
            }
            .keyboardShortcut("]", modifiers: .command)
            .disabled(itemIndex == items.count - 1)
            .help("Next item (l)")
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
    }

    private var itemComment: Binding<String> {
        Binding(
            get: { model.draft(for: entry).itemComments[itemIndex] },
            set: { value in model.updateDraft(for: entry) { $0.itemComments[$0.itemIndex] = value } }
        )
    }

    private var overallComment: Binding<String> {
        Binding(
            get: { model.draft(for: entry).comment },
            set: { value in model.updateDraft(for: entry) { $0.comment = value } }
        )
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 8) {
            if items.indices.contains(itemIndex) {
                commentField(.item, "Comment on \(itemTitle(itemIndex)) (i)", text: itemComment, lines: 1 ... 4)
            }
            commentField(.overall, "Overall comment (o)", text: overallComment, lines: 1 ... 6)

            HStack {
                Text(model.focus == nil ? "Press ? for keyboard shortcuts" : "Press esc to stop typing")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                if !isReadOnly {
                    buttons
                }
            }
        }
        .textFieldStyle(.roundedBorder)
        .padding()
    }

    /// A comment field that is disabled until `i`, `o` or a click starts
    /// editing it. macOS focuses the first enabled text field when a window
    /// becomes key, and then letters would type into it instead of acting as
    /// shortcuts.
    private func commentField(
        _ field: CommentField,
        _ placeholder: String,
        text: Binding<String>,
        lines: ClosedRange<Int>
    ) -> some View {
        let isEditing = model.focus == field
        return TextField(placeholder, text: text, axis: .vertical)
            .lineLimit(lines)
            .focused($focusedField, equals: field)
            .disabled(isReadOnly || !isEditing)
            .overlay {
                if !isReadOnly, !isEditing {
                    Color.clear
                        .contentShape(Rectangle())
                        .onTapGesture { model.focus = field }
                }
            }
    }

    private var buttons: some View {
        ForEach(model.responseActions(for: entry)) { action in
            let button = Button(action.title, role: action.status == .rejected ? .destructive : nil) {
                model.respond(to: entry, status: action.status)
            }
            .help(action.help)
            if action.isPrimary {
                button.buttonStyle(.borderedProminent)
            } else {
                button
            }
        }
    }
}

private struct ItemTabStyle: ViewModifier {
    let isOnScreen: Bool
    let isChoice: Bool

    func body(content: Content) -> some View {
        if isOnScreen {
            content.buttonStyle(.borderedProminent).tint(isChoice ? .green : .accentColor)
        } else {
            content.buttonStyle(.bordered)
        }
    }
}

/// ⌘1 to ⌘9 select the first nine items. 1 to 9 without ⌘ do the same.
private struct NumberShortcut: ViewModifier {
    let index: Int

    func body(content: Content) -> some View {
        if index < 9 {
            content
                .keyboardShortcut(KeyEquivalent(Character(String(index + 1))), modifiers: .command)
                .help("\(index + 1) or ⌘\(index + 1)")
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
