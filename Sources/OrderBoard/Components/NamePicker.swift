import SwiftUI

struct NameOptions {
    let matches: [String]
    let creation: String?
    let submitted: String?

    init(_ names: [String], query: String) {
        let term = query.trimmed
        let existing = Set(names.map(\.trimmed)).subtracting([""])
        matches = existing.filter { term.isEmpty || $0.localizedCaseInsensitiveContains(term) }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        let exact = matches.first { $0 == term } ?? matches.first {
            $0.localizedCaseInsensitiveCompare(term) == .orderedSame
        }
        creation = term.isEmpty || exact != nil ? nil : term
        submitted = exact ?? creation
    }
}

struct NamePicker: View {
    let label: String
    @Binding var value: String
    let names: [String]

    var body: some View {
        BoardDropdown(width: 320) {
            HStack {
                Text(value.isEmpty ? label + "名称" : value)
                    .foregroundStyle(value.isEmpty ? .tertiary : .primary).lineLimit(1)
                Spacer()
                DisclosureMark()
            }.padding(.horizontal, 8).frame(height: 30)
        } content: { close in
            NameMenu(label: label, value: value, names: names) { value = $0; close() }
        }.accessibilityLabel(label).accessibilityValue(value.isEmpty ? "未选择" : value)
    }
}

private struct NameMenu: View {
    let label: String
    let value: String
    let names: [String]
    let select: (String) -> Void
    @ViewState private var query = ""
    @FocusState private var searching: Bool

    var body: some View {
        let options = NameOptions(names, query: query)
        HStack {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("搜索或新建" + label, text: $query)
                .textFieldStyle(.plain).focused($searching)
                .onSubmit { if let name = options.submitted { select(name) } }
        }.padding(9).background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
            .task { await Task.yield(); searching = true }
        if !options.matches.isEmpty {
            PanelList(count: options.matches.count) {
                ForEach(options.matches, id: \.self) { name in
                    PanelRow(title: name, selected: name == value) { select(name) }
                }
            }
        } else if options.creation == nil {
            Text("输入名称即可新建" + label).foregroundStyle(.secondary).padding(8)
        }
        if let name = options.creation {
            PanelRow(title: "新建「" + name + "」", icon: "plus", tint: .accentColor) { select(name) }
        }
        if !value.isEmpty {
            Divider()
            PanelRow(title: "清除选择", icon: "xmark", tint: .secondary) { select("") }
        }
    }
}
