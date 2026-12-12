import SwiftUI

struct TagOptions {
    let matches: [String]
    let additions: [String]
    let invalid: String?

    init(names: [String], selected: [String], query: String) {
        let terms = Card.parseTags(query)
        invalid = terms.first(where: TextLimit.tag.exceeds)
        guard invalid == nil else {
            matches = []
            additions = []
            return
        }
        let existing = names + selected
        if terms.count <= 1 {
            let options = NameOptions(existing, query: terms.first ?? "") { !TextLimit.tag.exceeds($0) }
            matches = options.matches
            additions = [options.submitted].compactMap { $0 }.filter { !Self.contains($0, in: selected) }
            return
        }

        matches = []
        var pending: [String] = []
        var seen = Set(selected.map { $0.lowercased() })
        let known = Dictionary(existing.map { ($0.lowercased(), $0) }, uniquingKeysWith: { first, _ in first })
        for term in terms where seen.insert(term.lowercased()).inserted {
            pending.append(known[term.lowercased()] ?? term)
        }
        additions = pending
    }

    static func contains(_ name: String, in tags: [String]) -> Bool {
        tags.contains { $0.localizedCaseInsensitiveCompare(name) == .orderedSame }
    }

    static func toggling(_ name: String, in tags: [String]) -> [String] {
        contains(name, in: tags)
            ? tags.filter { $0.localizedCaseInsensitiveCompare(name) != .orderedSame }
            : tags + [name]
    }
}

struct TagPicker: View {
    @Binding var selection: [String]
    let names: [String]

    var body: some View {
        BoardDropdown(width: 236) {
            HStack(spacing: 6) {
                if selection.isEmpty {
                    Text("添加标签").foregroundStyle(.tertiary)
                }
                ForEach(Array(selection.prefix(2).enumerated()), id: \.offset) { _, tag in
                    Text(tag).lineLimit(1).foregroundStyle(Color.accentColor)
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(Color.accentColor.opacity(0.1), in: Capsule())
                }
                if selection.count > 2 { Text("+\(selection.count - 2)").foregroundStyle(.secondary) }
                DisclosureMark()
            }.padding(.horizontal, 8).frame(height: 30)
        } content: { close in
            TagMenu(selection: $selection, names: names, close: close)
        }.accessibilityLabel("标签").accessibilityValue(selection.joined(separator: "，"))
    }
}

private struct TagMenu: View {
    @Binding var selection: [String]
    let names: [String]
    let close: () -> Void
    @ViewState private var query = ""
    @FocusState private var searching: Bool

    private func resetSearch() {
        query = ""
        searching = true
    }

    var body: some View {
        let options = TagOptions(names: names, selected: selection, query: query)
        let add = {
            guard !options.additions.isEmpty else { return }
            selection += options.additions
            resetSearch()
        }
        VStack(alignment: .leading, spacing: 3) {
            PickerSearch(label: "标签", query: $query, searching: $searching, submit: add)
            if let invalid = options.invalid {
                LimitWarning(limit: .tag, text: invalid).padding(8)
            } else if !options.matches.isEmpty {
                PanelList(count: options.matches.count) {
                    ForEach(options.matches, id: \.self) { name in
                        PanelRow(title: name, selected: TagOptions.contains(name, in: selection)) {
                            selection = TagOptions.toggling(name, in: selection)
                            searching = true
                        }
                    }
                }
            } else if options.additions.isEmpty {
                Text(query.trimmed.isEmpty ? "输入名称即可新建标签" : "没有可添加的标签")
                    .foregroundStyle(.secondary).padding(8)
            }
            if let first = options.additions.first, !options.matches.contains(first) {
                let title = options.additions.count > 1 ? "添加 \(options.additions.count) 个标签" :
                    names.contains(first) ? "添加「\(first)」" : "新建「\(first)」"
                PanelRow(title: title, icon: "plus", tint: .accentColor, action: add)
            }
            Divider()
            HStack {
                if !selection.isEmpty {
                    Button("清除选择") { selection = []; resetSearch() }.foregroundStyle(.secondary)
                }
                Spacer()
                Button("完成", action: close).foregroundStyle(Color.accentColor)
            }.buttonStyle(.plain).padding(.horizontal, 9).frame(height: 28)
        }
    }
}
