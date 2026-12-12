import SwiftUI
import Quartz

@MainActor
private final class Preview: NSObject, @MainActor QLPreviewPanelDataSource {
    static let shared = Preview()
    private var url: NSURL?

    func show(_ file: URL) {
        guard let panel = QLPreviewPanel.shared() else { return }
        url = file as NSURL
        panel.dataSource = self
        panel.reloadData()
        panel.makeKeyAndOrderFront(nil)
    }

    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int { url == nil ? 0 : 1 }
    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> (any QLPreviewItem)! { url }
}

struct CardEditor: View {
    let store: Store
    @ViewState var card: Card
    @ViewState private var tags = ""
    @ViewState private var next = ""
    @ViewState private var problem: String?
    @ViewState private var targeted = false
    let original: Card
    let dismiss: () -> Void

    init(store: Store, card: Card, dismiss: @escaping () -> Void) {
        self.store = store
        self.original = card
        self.dismiss = dismiss
        _card = ViewState(initialValue: card)
        _tags = ViewState(initialValue: card.tags.joined(separator: "，"))
    }

    private var changed: Bool {
        !next.trimmed.isEmpty || card.preparedForSave(tagsText: tags) != original
    }

    private func requestClose() {
        if calendarOpen { calendarOpen = false }
        else { dismiss() }
    }
    @FocusState private var titleFocused: Bool

    @ViewState private var calendarOpen = false

    var body: some View {
        BoardDialog(changed: changed && !calendarOpen, save: save, close: requestClose) {
            form
        }
        .alert("操作失败", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
            Button("好") {}
        } message: { Text(problem ?? "") }
    }

    private var form: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "rectangle.stack").font(.title2).foregroundStyle(Color.accentColor)
                TextField("订单名称", text: $card.title).accessibilityIdentifier("order.title")
                    .font(.system(size: 21, weight: .semibold)).textFieldStyle(.plain).focused($titleFocused)
                Button("保存", action: save).keyboardShortcut("s")
                    .buttonStyle(BoardButton(primary: true)).disabled(card.title.trimmed.isEmpty)
            }.padding(20)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 17) {
                    fields
                    Divider()
                    checklist
                    attachments
                    VStack(alignment: .leading, spacing: 8) {
                        Label("备注", systemImage: "text.alignleft").font(.headline)
                        TextEditor(text: $card.notes).accessibilityLabel("备注").accessibilityIdentifier("order.notes")
                            .scrollContentBackground(.hidden).frame(minHeight: 66).padding(9)
                            .background(Color.secondary.opacity(0.055), in: RoundedRectangle(cornerRadius: 10))
                            .overlay(alignment: .topLeading) {
                                if card.notes.isEmpty {
                                    Text("补充订单细节…").foregroundStyle(.tertiary)
                                        .padding(.leading, 14).padding(.top, 9).allowsHitTesting(false)
                                }
                            }
                    }
                }.textFieldStyle(.plain).padding(.horizontal, 24).padding(.vertical, 18)
            }
        }
        .frame(width: 650).frame(maxHeight: 630)
        .onAppear { titleFocused = card.title.isEmpty }
    }

    private func row<Content: View>(_ title: String, _ symbol: String,
                                     @ViewBuilder content: () -> Content) -> some View {
        HStack(spacing: 12) {
            HStack(spacing: 9) {
                Image(systemName: symbol).frame(width: 17)
                Text(title)
            }.foregroundStyle(.secondary).frame(width: 103, alignment: .leading)
            content()
            Spacer(minLength: 0)
        }.frame(minHeight: 34)
    }

    private var fields: some View {
        VStack(spacing: 5) {
            row("客户", "person") {
                NamePicker(label: "客户", value: $card.client, names: store.data.cards.map(\.client))
                    .accessibilityIdentifier("order.client")
            }
            row("品牌", "building.2") {
                NamePicker(label: "品牌", value: $card.brand, names: store.data.cards.map(\.brand))
                    .accessibilityIdentifier("order.brand")
            }
            row("阶段", "square.stack.3d.up") {
                let index = store.stages.firstIndex { $0.id == card.stageID }
                let stage = index.map { store.stages[$0] }
                let tint = stage?.tint(at: index ?? 0) ?? .secondary
                Menu {
                    Picker("阶段", selection: $card.stageID) {
                        ForEach(store.stages) { Text($0.name).tag($0.id) }
                    }.pickerStyle(.inline)
                } label: {
                    Text(stage?.name ?? "选择阶段").lineLimit(1)
                }.menuStyle(.borderlessButton).menuIndicator(.visible)
                    .frame(width: 112, alignment: .leading)
                    .padding(.leading, 21).padding(.trailing, 9).frame(height: 27)
                    .overlay(alignment: .leading) {
                        Circle().fill(tint).frame(width: 8, height: 8).padding(.leading, 9).allowsHitTesting(false)
                    }
                    .background(tint.opacity(0.09), in: Capsule())
            }
            row("优先级", "flag") {
                HStack(spacing: 7) {
                    ForEach(Priority.allCases, id: \.self) { priority in
                        let selected = priority == card.priority
                        Button { card.priority = priority } label: {
                            HStack(spacing: 5) {
                                Image(systemName: selected ? "checkmark" : "flag.fill")
                                    .font(.caption.weight(.bold)).foregroundStyle(priority.tint)
                                Text(priority.label).fontWeight(selected ? .semibold : .regular)
                            }.frame(width: 70, height: 27)
                                .background(selected ? priority.tint.opacity(0.13) : Color.secondary.opacity(0.055), in: Capsule())
                                .overlay(Capsule().strokeBorder(selected ? priority.tint.opacity(0.45) : .clear))
                                .contentShape(Capsule())
                        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }
            }
            row("交付日期", "calendar") {
                Button { calendarOpen = true } label: {
                    Text(card.due?.formatted(.dateTime.year().month().day()) ?? "选择日期")
                        .foregroundStyle(card.due == nil ? Color.secondary : Color.primary)
                        .padding(.horizontal, 10).frame(height: 27)
                        .background(Color.secondary.opacity(0.08), in: Capsule())
                }.buttonStyle(.plain).popover(isPresented: $calendarOpen) {
                    VStack {
                        DatePicker("交付日期", selection: Binding(get: { card.due ?? .now },
                            set: { card.due = $0; calendarOpen = false }), displayedComponents: .date)
                            .datePickerStyle(.graphical).labelsHidden()
                        HStack {
                            Button("今天") { card.due = .now; calendarOpen = false }
                            Button("明天") {
                                card.due = Calendar.current.date(byAdding: .day, value: 1, to: .now)
                                calendarOpen = false
                            }
                        }.buttonStyle(BoardButton())
                    }.padding()
                }
                if let date = card.due {
                    DueBadge(date: date)
                    Button("清除日期", systemImage: "xmark.circle.fill") { card.due = nil }
                        .labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.secondary).help("清除日期")
                }
            }
            row("标签", "tag") {
                TextField("添加标签，用逗号分隔", text: $tags)
            }
        }
    }

    private var checklist: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Label("跟进清单", systemImage: "checklist").font(.headline)
                if !card.items.isEmpty {
                    Text("\(card.items.filter(\.done).count)/\(card.items.count)").badge(.blue)
                }
            }
            ForEach($card.items) { $item in
                HStack {
                    Toggle("完成", isOn: $item.done).labelsHidden().toggleStyle(.checkbox)
                    TextField("事项", text: $item.title).strikethrough(item.done)
                    let id = item.id
                    Button { card.items.removeAll { $0.id == id } } label: {
                        Image(systemName: "minus.circle")
                    }.buttonStyle(.borderless).help("删除事项")
                }
            }
            HStack {
                Image(systemName: "plus").foregroundStyle(.secondary)
                TextField("新增事项", text: $next).onSubmit(addItem)
                Button("添加", action: addItem).buttonStyle(.link).disabled(next.trimmed.isEmpty)
            }.padding(.horizontal, 12).frame(height: 36)
                .background(Color.secondary.opacity(0.055), in: RoundedRectangle(cornerRadius: 9))
        }
    }

    private var attachments: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Label("本地文件", systemImage: "paperclip").font(.headline)
                Text("仅保存链接").font(.caption).foregroundStyle(.secondary)
            }
            HStack {
                Label("拖入文件或文件夹", systemImage: "folder")
                    .foregroundStyle(targeted ? Color.accentColor : Color.secondary)
                Spacer()
                Button("浏览…") {
                    let panel = NSOpenPanel()
                    panel.canChooseDirectories = true
                    panel.canChooseFiles = true
                    panel.allowsMultipleSelection = true
                    if panel.runModal() == .OK { link(panel.urls) }
                }.buttonStyle(.link)
            }.padding(.horizontal, 12).frame(height: 44).contentShape(Rectangle())
                .background(Color.accentColor.opacity(targeted ? 0.10 : 0), in: RoundedRectangle(cornerRadius: 9))
                .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(
                    targeted ? Color.accentColor : Color.secondary.opacity(0.35),
                    style: StrokeStyle(lineWidth: 1, dash: [5, 4])).allowsHitTesting(false))
                .dropDestination(for: URL.self) { urls, _ in
                    link(urls)
                    return true
                } isTargeted: { targeted = $0 }
            ForEach(card.files) { file in
                HStack {
                    Label(file.name, systemImage: file.directory ? "folder" : "doc")
                        .lineLimit(1).truncationMode(.middle).help(file.path)
                    Spacer()
                    if file.directory {
                        Button(file.project ? "✓ 项目文件夹" : "设为项目文件夹") {
                            for i in card.files.indices {
                                card.files[i].project = card.files[i].id == file.id && !file.project
                            }
                        }
                    }
                    Button("预览", systemImage: "eye") { access(file) { Preview.shared.show($0) } }
                        .labelStyle(.iconOnly).help("快速查看")
                    Button("在访达中显示", systemImage: "magnifyingglass") {
                        access(file) { NSWorkspace.shared.activateFileViewerSelecting([$0]) }
                    }.labelStyle(.iconOnly).help("在访达中显示")
                    Button("打开") { access(file) { NSWorkspace.shared.open($0) } }
                    Button("移除", systemImage: "xmark.circle") {
                        card.files.removeAll { $0.id == file.id }
                    }.labelStyle(.iconOnly).help("移除链接")
                }.buttonStyle(.borderless)
            }
        }
    }

    private func access(_ file: Attachment, action: (URL) -> Void) {
        do { action(try file.resolve()) } catch { problem = error.localizedDescription }
    }

    private func link(_ urls: [URL]) {
        for url in urls where url.isFileURL && !card.files.contains(where: { $0.path == url.path }) {
            do { card.files.append(try Attachment(url: url)) } catch { problem = error.localizedDescription }
        }
    }

    private func addItem() {
        guard !next.trimmed.isEmpty else { return }
        card.items.append(CheckItem(title: next.trimmed))
        next = ""
    }

    private func save() {
        guard !card.title.trimmed.isEmpty else {
            titleFocused = true
            problem = "请先填写订单名称。"
            return
        }
        let draft = card.preparedForSave(tagsText: tags, pendingItem: next)
        if store.change({ try $0.applyDraft(draft) }) { dismiss() }
        else { problem = store.error; store.error = nil }
    }
}
