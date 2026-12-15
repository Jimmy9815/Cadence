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
    @ViewState private var next = ""
    @ViewState private var problem: String?
    @ViewState private var targeted = false
    private enum Phase { case opening, visible, closing }
    @ViewState private var phase: Phase = .opening
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewState private var isNew: Bool
    let original: Card
    let onOpenCard: ((Card) -> Void)?
    let dismiss: () -> Void

    init(store: Store, card: Card, onOpenCard: ((Card) -> Void)? = nil, dismiss: @escaping () -> Void) {
        self.store = store
        self.original = card
        self.dismiss = dismiss
        self.onOpenCard = onOpenCard
        _isNew = ViewState(initialValue: !store.data.cards.contains { $0.id == card.id })
        _card = ViewState(initialValue: card)
    }

    private var animatesCreation: Bool { original.title.isEmpty }

    private func close() {
        guard phase != .closing else { return }
        guard animatesCreation else { dismiss(); return }
        withAnimation(.easeIn(duration: reduceMotion ? 0.15 : 0.18)) {
            phase = .closing
        } completion: {
            dismiss()
        }
    }

    private var changed: Bool {
        !next.trimmed.isEmpty || card.preparedForSave() != original
    }

    private var canSave: Bool {
        let oldItems = Dictionary(uniqueKeysWithValues: original.items.map { ($0.id, $0.title) })
        let titleOK = !card.title.trimmed.isEmpty && (card.title == original.title || !TextLimit.order.exceeds(card.title))
        let itemsOK = !TextLimit.item.exceeds(next)
            && !card.items.contains { oldItems[$0.id] != $0.title && TextLimit.item.exceeds($0.title) }
        return titleOK && itemsOK
    }

    @FocusState private var titleFocused: Bool

    var body: some View {
        BoardDialog(isPresented: !animatesCreation || phase == .visible, changed: changed, canSave: canSave, save: { save() }, close: close) {
            form
        }
        .dropdownHost()
        .allowsHitTesting(phase != .closing)
        .onAppear {
            store.draftOwnerID = original.id
            store.unsavedDraftGuard = { confirmClose() }
            guard animatesCreation, phase == .opening else { return }
            withAnimation(.easeOut(duration: reduceMotion ? 0.15 : 0.24)) {
                phase = .visible
            }
        }
        .onDisappear {
            if store.draftOwnerID == original.id {
                store.unsavedDraftGuard = nil
                store.draftOwnerID = nil
            }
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
                LimitWarning(limit: .order, text: card.title)
                Button("保存") { save() }.keyboardShortcut("s")
                    .buttonStyle(BoardButton(primary: true)).disabled(!canSave)
            }.padding(20)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 13) {
                    fields
                    Divider()
                    CardLinks(data: store.data, sourceID: card.id, ids: $card.linkedCardIDs,
                              onOpenCard: onOpenCard.map { open in
                                  { target in
                                      if confirmClose(openingLinkedCard: true) { open(target) }
                                  }
                              })
                    checklist
                    attachments
                    VStack(alignment: .leading, spacing: 8) {
                        Label("备注", systemImage: "text.alignleft").font(.headline)
                        NotesEditor(text: $card.notes)
                    }
                }.textFieldStyle(.plain).padding(.horizontal, 24).padding(.vertical, 18)
            }
        }
        .frame(width: 650).frame(maxHeight: 630)
        .task(id: phase) {
            guard animatesCreation, phase == .visible else { return }
            await Task.yield()
            guard !Task.isCancelled, card.title.isEmpty else { return }
            titleFocused = true
        }
    }

    private func row<Content: View>(_ title: String, _ symbol: String,
                                     @ViewBuilder content: () -> Content) -> some View {
        HStack(spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: symbol).frame(width: 17)
                Text(title)
            }.foregroundStyle(.secondary).frame(width: 76, alignment: .leading)
            content()
        }.frame(maxWidth: .infinity, minHeight: 34, alignment: .leading)
    }

    private var fields: some View {
        let directory = ClientBrandDirectory(store.data.cards)
        let client = Binding(get: { card.client }, set: { directory.changeClient($0, on: &card) })
        return VStack(spacing: 5) {
            HStack(spacing: 14) {
                row("客户", "person") {
                    NamePicker(label: "客户", value: client, names: directory.clients,
                               onDelete: deleteClient)
                        .accessibilityIdentifier("order.client")
                }.frame(width: 270)
                row("品牌", "building.2") {
                    NamePicker(label: "品牌", value: $card.brand, names: directory.brands(for: card.client),
                               requiresClient: card.client.trimmed.isEmpty,
                               onDelete: deleteBrand)
                        .accessibilityIdentifier("order.brand")
                }
            }
            HStack(spacing: 14) {
                row("阶段", "square.stack.3d.up") {
                    let index = store.stages.firstIndex { $0.id == card.stageID }
                    let stage = index.map { store.stages[$0] }
                    let tint = stage?.tint(at: index ?? 0) ?? .secondary
                    BoardDropdown {
                        HStack(spacing: 8) {
                            Circle().fill(tint).frame(width: 8, height: 8)
                            Text(stage?.name ?? "选择阶段").lineLimit(1)
                            DisclosureMark()
                        }.padding(.horizontal, 10).frame(height: 29)
                            .background(tint.opacity(0.09), in: RoundedRectangle(cornerRadius: 7))
                    } content: { close in
                        PanelList(count: store.stages.count) {
                            ForEach(Array(store.stages.enumerated()), id: \.element.id) { i, item in
                                PanelRow(title: item.name, dot: item.tint(at: i), selected: item.id == card.stageID) {
                                    card.stageID = item.id
                                    close()
                                }
                            }
                        }
                    }
                }.frame(width: 270)
                row("优先级", "flag") {
                    HStack(spacing: 4) {
                        ForEach(Priority.allCases, id: \.self) { priority in
                            let selected = priority == card.priority
                            Button { card.priority = priority } label: {
                                HStack(spacing: 5) {
                                    Image(systemName: selected ? "checkmark" : "flag.fill")
                                        .font(.caption.weight(.bold)).foregroundStyle(priority.tint)
                                    Text(priority.label).fontWeight(selected ? .semibold : .regular)
                                }.frame(width: 55, height: 27)
                                    .background(selected ? priority.tint.opacity(0.13) : Color.secondary.opacity(0.055), in: Capsule())
                                    .overlay(Capsule().strokeBorder(selected ? priority.tint.opacity(0.45) : .clear))
                                    .contentShape(Capsule())
                            }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
                        }
                    }
                }
            }
            row("交付日期", "calendar") {
                BoardDatePicker(selection: $card.due)
                let stage = store.stages.first { $0.id == card.stageID }
                if let date = card.countdownDate(in: stage) { DueBadge(date: date) }
                if card.due != nil {
                    Button("清除日期", systemImage: "xmark.circle.fill") { card.due = nil }
                        .labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.secondary).help("清除日期")
                }
            }
            row("标签", "tag") {
                TagPicker(selection: $card.tags, names: store.data.cards.flatMap(\.tags), onDelete: deleteTag)
                    .accessibilityIdentifier("order.tags")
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
                    Toggle("完成", isOn: $item.done).labelsHidden().toggleStyle(BoardCheckbox())
                    TextField("事项", text: $item.title).strikethrough(item.done)
                    LimitWarning(limit: .item, text: item.title)
                    let id = item.id
                    Button { card.items.removeAll { $0.id == id } } label: {
                        Image(systemName: "minus.circle")
                    }.buttonStyle(.borderless).help("删除事项")
                }
            }
            HStack {
                Image(systemName: "plus").foregroundStyle(.secondary)
                TextField("新增事项", text: $next).onSubmit(addItem)
                LimitWarning(limit: .item, text: next)
                Button("添加", action: addItem).buttonStyle(.link).disabled(next.trimmed.isEmpty || TextLimit.item.exceeds(next))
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

    private func deleteClient(_ name: String) {
        let alert = NSAlert()
        alert.messageText = "删除客户「\(name)」？"
        alert.informativeText = "所有看板中使用该客户的卡片（含归档）都会清空客户和品牌。其他客户的同名品牌不受影响。此操作无法撤销。"
        alert.addButton(withTitle: "取消")
        alert.addButton(withTitle: "删除").hasDestructiveAction = true
        guard alert.runModal() == .alertSecondButtonReturn else { return }
        if store.change({ try $0.removeClient(name) }) {
            if card.client.trimmed == name.trimmed { card.client = ""; card.brand = "" }
        } else {
            problem = store.error
            store.error = nil
        }
    }

    private func deleteBrand(_ name: String) {
        guard store.confirmRemoval(kind: "品牌", name: name) else { return }
        if store.change({ try $0.removeBrand(name) }) {
            if card.brand.trimmed == name.trimmed { card.brand = "" }
        } else {
            problem = store.error
            store.error = nil
        }
    }

    private func deleteTag(_ name: String) {
        guard store.confirmRemoval(kind: "标签", name: name) else { return }
        if store.change({ try $0.removeTag(name) }) {
            card.tags = card.tags.filter { $0.localizedCaseInsensitiveCompare(name) != .orderedSame }
        } else {
            problem = store.error
            store.error = nil
        }
    }

    private func addItem() {
        guard !next.trimmed.isEmpty, !TextLimit.item.exceeds(next) else { return }
        card.items.append(CheckItem(title: next.trimmed))
        next = ""
    }

    private func confirmClose(openingLinkedCard: Bool = false) -> Bool {
        guard phase != .closing, changed else { return true }
        let alert = NSAlert()
        alert.messageText = "要保存当前订单的更改吗？"
        alert.informativeText = "放弃后，未保存的内容将丢失。"
        alert.addButton(withTitle: "保存")
        alert.addButton(withTitle: "放弃").hasDestructiveAction = true
        alert.addButton(withTitle: "取消").keyEquivalent = "\u{1b}"
        switch alert.runModal() {
        case .alertFirstButtonReturn: return save(closeAfterSave: !openingLinkedCard)
        case .alertSecondButtonReturn: return true
        default: return false
        }
    }

    @discardableResult
    private func save(closeAfterSave: Bool = true) -> Bool {
        guard phase != .closing else { return false }
        guard !card.title.trimmed.isEmpty else {
            titleFocused = true
            problem = "请先填写订单名称。"
            return false
        }
        guard canSave else {
            problem = "请检查订单名称和跟进事项的字数限制。"
            return false
        }
        let draft = card.preparedForSave(pendingItem: next)
        guard store.change({ try $0.applyDraft(draft, isNew: isNew) }) else {
            problem = store.error
            store.error = nil
            return false
        }
        if closeAfterSave { close() }
        return true
    }
}
