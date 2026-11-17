import ProveItCore
import SwiftUI

struct ContentView: View {
    @Environment(InboxModel.self) private var model

    var body: some View {
        @Bindable var model = model
        NavigationSplitView {
            List(selection: $model.selection) {
                Section(isExpanded: $model.pendingExpanded) {
                    ForEach(model.pending) { entry in
                        RequestRow(entry: entry)
                    }
                } header: {
                    SectionHeader(title: "Pending", count: model.pending.count)
                }
                if !model.reviewed.isEmpty {
                    Section(isExpanded: $model.reviewedExpanded) {
                        ForEach(model.reviewed) { entry in
                            RequestRow(entry: entry)
                        }
                    } header: {
                        SectionHeader(title: "Reviewed", count: model.reviewed.count)
                            .help("Fold or unfold (z)")
                    }
                }
            }
            .contextMenu(forSelectionType: String.self) { ids in
                Button("Move to Trash", role: .destructive) { model.trash(ids: ids) }
            }
            .overlay {
                if model.isEmpty {
                    ContentUnavailableView(
                        "Inbox empty",
                        systemImage: "tray",
                        description: Text("Agents send reviews with `prove-it send`.")
                    )
                }
            }
            .navigationSplitViewColumnWidth(min: 220, ideal: 270)
        } detail: {
            if let entry = model.entry(id: model.selection) {
                RequestDetailView(entry: entry)
                    .id(entry.id)
            } else if model.pending.isEmpty, !model.reviewed.isEmpty {
                ContentUnavailableView(
                    "All caught up",
                    systemImage: "checkmark.circle",
                    description: Text("No reviews are waiting.")
                )
                // The detail view's title would otherwise stay in the toolbar.
                .navigationTitle("Prove It")
            } else {
                ContentUnavailableView("Nothing selected", systemImage: "tray")
                    .navigationTitle("Prove It")
            }
        }
        .onAppear { model.installKeyMonitor() }
        .sheet(isPresented: $model.showsHelp) {
            KeyboardHelpView()
        }
        .alert(
            "Something went wrong",
            isPresented: Binding(
                get: { model.errorMessage != nil },
                set: { if !$0 { model.errorMessage = nil } }
            ),
            actions: { Button("OK") {} },
            message: { Text(model.errorMessage ?? "") }
        )
    }
}

struct SectionHeader: View {
    let title: String
    let count: Int

    var body: some View {
        HStack(spacing: 6) {
            Text(title)
            if count > 0 {
                Text("\(count)")
                    .foregroundStyle(.tertiary)
            }
        }
    }
}

struct RequestRow: View {
    let entry: InboxEntry

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    if entry.request.mode == .suggestions {
                        Image(systemName: ReviewMode.suggestions.systemImage)
                            .foregroundStyle(.secondary)
                            .help("Suggestions")
                    }
                    Text(entry.request.title)
                        .lineLimit(1)
                        .fontWeight(entry.isPending ? .semibold : .regular)
                }
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            if let status = entry.response?.status {
                StatusIcon(status: status)
            }
        }
        .padding(.vertical, 2)
    }

    private var subtitle: String {
        let count = entry.request.items.count
        let noun = entry.request.mode == .suggestions ? "suggestion" : "item"
        let parts = [
            entry.request.agent,
            entry.request.createdAt.formatted(.relative(presentation: .named)),
            count == 1 ? "1 \(noun)" : "\(count) \(noun)s",
        ]
        return parts.compactMap(\.self).joined(separator: " · ")
    }
}

struct StatusIcon: View {
    let status: ReviewStatus

    var body: some View {
        switch status {
        case .approved:
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).help("Approved")
        case .changesRequested:
            Image(systemName: "arrow.uturn.backward.circle.fill").foregroundStyle(.orange).help("Changes requested")
        case .chosen:
            Image(systemName: "hand.point.up.left.fill").foregroundStyle(.green).help("Chosen")
        case .rejected:
            Image(systemName: "xmark.circle.fill").foregroundStyle(.red).help("Rejected")
        }
    }
}

extension ReviewStatus {
    var label: String {
        switch self {
        case .approved: "Approved"
        case .changesRequested: "Changes requested"
        case .chosen: "Chosen"
        case .rejected: "Rejected"
        }
    }
}

extension ReviewResponse {
    /// Status text for the detail header, for example "Chose option 2".
    func summary(mode: ReviewMode) -> String {
        switch (mode, status) {
        case (_, .chosen): choice.map { "Chose option \($0 + 1)" } ?? status.label
        case (.suggestions, .rejected): "Rejected all"
        default: status.label
        }
    }
}

extension ReviewMode {
    var systemImage: String {
        switch self {
        case .proof: "checkmark.seal"
        case .suggestions: "square.grid.2x2"
        }
    }
}
