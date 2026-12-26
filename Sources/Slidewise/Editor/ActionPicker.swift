import SlidewiseCore
import SwiftUI

/// Asks what a zone does, beside it.
struct ActionPicker: View {
    let kinds: [Action.Kind]
    let current: Action.Kind
    let choose: (Action.Kind) -> Void
    @State private var query = ""
    @FocusState private var isSearching: Bool

    private var groups: [(title: String, kinds: [Action.Kind])] {
        Action.Kind.groups.compactMap { group in
            let found = group.kinds.filter {
                kinds.contains($0) && (query.isEmpty || $0.title.localizedStandardContains(query))
            }
            return found.isEmpty ? nil : (group.title, found)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("What does it do?").font(.headline)
            TextField("Search Actions", text: $query)
                .textFieldStyle(.roundedBorder)
                .focused($isSearching)
                .onSubmit {
                    if let first = groups.first?.kinds.first { choose(first) }
                }
            ScrollView {
                VStack(alignment: .leading, spacing: 1) {
                    ForEach(groups, id: \.title) { group in
                        Text(verbatim: group.title)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .padding(.top, 8)
                            .padding(.leading, 6)
                        ForEach(group.kinds, id: \.self) { kind in
                            Row(kind: kind, isCurrent: kind == current) { choose(kind) }
                        }
                    }
                    if groups.isEmpty {
                        Text("No matching actions")
                            .foregroundStyle(.secondary)
                            .padding(6)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: 280)
        }
        .padding(12)
        .frame(width: 260)
        .onAppear { isSearching = true }
    }

    private struct Row: View {
        let kind: Action.Kind
        let isCurrent: Bool
        let action: () -> Void
        @State private var isHovered = false

        var body: some View {
            Button(action: action) {
                HStack(spacing: 8) {
                    ActionTile(kind: kind, size: 22)
                    Text(verbatim: kind.title)
                    Spacer(minLength: 4)
                    if isCurrent { Image(systemName: "checkmark").foregroundStyle(.tint) }
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .contentShape(Rectangle())
                .background(
                    .primary.opacity(isHovered ? 0.09 : 0), in: RoundedRectangle(cornerRadius: 6))
            }
            .buttonStyle(.plain)
            .onHover { isHovered = $0 }
            .accessibilityAddTraits(isCurrent ? .isSelected : [])
        }
    }
}
