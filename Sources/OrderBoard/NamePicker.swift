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
    @ViewState private var open = false
    @ViewState private var query = ""
    @FocusState private var searching: Bool

    var body: some View {
        Button {
            query = ""
            open = true
        } label: {
            HStack {
                Text(value.isEmpty ? label + "名称" : value)
                    .foregroundStyle(value.isEmpty ? .tertiary : .primary)
                    .lineLimit(1)
                Spacer()
                Image(systemName: "chevron.down").font(.caption).foregroundStyle(.secondary)
            }.frame(height: 28).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityValue(value.isEmpty ? "未选择" : value)
        .popover(isPresented: $open, arrowEdge: .bottom) {
            menu.onAppear { searching = true }
                .onExitCommand { open = false }
        }
    }

    private func select(_ name: String) {
        value = name
        open = false
    }

    private var menu: some View {
        let options = NameOptions(names, query: query)
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("搜索或新建" + label, text: $query)
                    .textFieldStyle(.plain).focused($searching)
                    .onSubmit {
                        if let name = options.submitted { select(name) }
                    }
            }.padding(8)
            Divider()
            if !options.matches.isEmpty {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(options.matches, id: \.self) { name in
                            option(name, icon: name == value ? "checkmark" : nil) { select(name) }
                        }
                    }
                }.frame(height: CGFloat(min(7, options.matches.count)) * 30)
            } else if options.creation == nil {
                Text("输入名称即可新建" + label).foregroundStyle(.secondary).padding(8)
            }
            if let name = options.creation {
                option("新建「" + name + "」", icon: "plus") { select(name) }
                    .foregroundStyle(Color.accentColor)
            }
            if !value.isEmpty {
                Divider()
                option("清除选择", icon: "xmark") { select("") }.foregroundStyle(.secondary)
            }
        }.padding(8).frame(width: 320)
    }

    private func option(_ title: String, icon: String?, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(title).lineLimit(1)
                Spacer()
                if let icon { Image(systemName: icon) }
            }.padding(.horizontal, 8).frame(height: 30).contentShape(Rectangle())
        }.buttonStyle(NameOptionStyle())
    }
}

private struct NameOptionStyle: ButtonStyle {
    @ViewState private var hovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(Color.primary.opacity(configuration.isPressed ? 0.12 : hovered ? 0.07 : 0),
                        in: RoundedRectangle(cornerRadius: 6))
            .onHover { hovered = $0 }
    }
}
