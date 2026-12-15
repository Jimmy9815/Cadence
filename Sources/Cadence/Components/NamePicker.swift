import SwiftUI

struct NameOptions {
    let matches: [String]
    let creation: String?
    let submitted: String?
    let byteCount: Int
    let overLimit: Bool

    init(_ names: [String], query: String, allows: (String) -> Bool = OrderNameLimit.allows) {
        let term = query.trimmed
        byteCount = term.utf8.count
        overLimit = !allows(term)
        guard !overLimit else {
            matches = []
            creation = nil
            submitted = nil
            return
        }
        let existing = Set(names.map(\.trimmed).filter(allows)).subtracting([""])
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
    var requiresClient = false
    var onDelete: ((String) -> Void)? = nil

    var body: some View {
        if requiresClient {
            HStack {
                Text(value.isEmpty ? "请先选择客户" : value).lineLimit(1)
                Spacer()
                if !value.isEmpty {
                    Button("清除品牌", systemImage: "xmark.circle") { value = "" }
                        .labelStyle(.iconOnly).buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 8).frame(height: 30)
            .foregroundStyle(value.isEmpty ? Color.secondary : Color.primary)
            .disabled(value.isEmpty)
        } else {
            picker
        }
    }

    private var picker: some View {
        BoardDropdown(width: nil) {
            HStack(spacing: 8) {
                Text(value.isEmpty ? label + "名称" : value)
                    .foregroundStyle(value.isEmpty ? .tertiary : .primary).lineLimit(1)
                Spacer(minLength: 0)
                DisclosureMark().fixedSize()
            }.padding(.horizontal, 8).frame(height: 30)
        } content: { close in
            NameMenu(label: label, value: value, names: names, onDelete: onDelete) { value = $0; close() }
        }.accessibilityLabel(label).accessibilityValue(value.isEmpty ? "未选择" : value)
    }
}

private struct NameMenu: View {
    let label: String
    let value: String
    let names: [String]
    var onDelete: ((String) -> Void)? = nil
    let select: (String) -> Void
    @ViewState private var query = ""
    @FocusState private var searching: Bool

    private func deleteAction(for name: String) -> (() -> Void)? {
        guard let onDelete else { return nil }
        return { onDelete(name) }
    }

    var body: some View {
        let options = NameOptions(names, query: query)
        VStack(alignment: .leading, spacing: 3) {
            PickerSearch(label: label, query: $query, searching: $searching) {
                if let name = options.submitted { select(name) }
            }
            if options.overLimit {
                Text("已用 \(options.byteCount) 字节，最多 \(OrderNameLimit.bytes) 字节")
                    .font(.caption).foregroundStyle(.red).padding(.horizontal, 8)
            }
            if !options.matches.isEmpty {
                PanelList(count: options.matches.count) {
                    ForEach(options.matches, id: \.self) { name in
                        PanelRow(title: name, selected: name == value, onDelete: deleteAction(for: name)) {
                            select(name)
                        }
                    }
                }
            } else if options.creation == nil && !options.overLimit {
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
        .frame(width: menuWidth(options))
    }

    private func menuWidth(_ options: NameOptions) -> CGFloat {
        if options.overLimit { return 226 }
        let font = NSFont.systemFont(ofSize: 13)
        let labels = options.matches + [options.creation.map { "新建「" + $0 + "」" } ?? query]
        let widest = labels.map { ($0 as NSString).size(withAttributes: [.font: font]).width }.max() ?? 0
        return min(280, max(176, ceil(widest) + 54))
    }
}

struct PickerSearch: View {
    let label: String
    @Binding var query: String
    var searching: FocusState<Bool>.Binding
    let submit: () -> Void

    var body: some View {
        HStack {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("搜索或新建" + label, text: $query)
                .textFieldStyle(.plain).focused(searching)
                .onSubmit(submit)
        }.padding(9).background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
            .task { await Task.yield(); searching.wrappedValue = true }
    }
}
