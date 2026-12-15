import SwiftUI

struct CardLinks: View {
    let data: Snapshot
    let sourceID: String
    @Binding var ids: [String]
    let onOpenCard: ((Card) -> Void)?
    @ViewState private var pendingOpen: Card?
    @ViewState private var preview: Card?

    private struct StageInfo {
        let name: String
        let tint: Color
    }

    private var stageMap: [String: StageInfo] {
        var result: [String: StageInfo] = [:]
        let grouped = Dictionary(grouping: data.stages, by: \.boardID)
        for stages in grouped.values {
            let ordered = stages.sorted { $0.order < $1.order }
            for (index, stage) in ordered.enumerated() {
                result[stage.id] = StageInfo(name: stage.name, tint: stage.tint(at: index))
            }
        }
        return result
    }

    var body: some View {
        let boards = Dictionary(uniqueKeysWithValues: data.boards.map { ($0.id, $0.name) })
        let stages = stageMap
        let candidates = data.cards.filter { $0.id != sourceID }
        let linked = Set(ids)
        let linkedCards = candidates.filter { linked.contains($0.id) }

        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 8) {
                Label("关联卡片", systemImage: "link").font(.headline)
                if !linkedCards.isEmpty {
                    Text("\(linkedCards.count)")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.accentColor)
                        .padding(.horizontal, 7).padding(.vertical, 2)
                        .background(Color.accentColor.opacity(0.12), in: Capsule())
                }
                Spacer()
                BoardDropdown(width: 400, alignment: .trailing) {
                    HStack(spacing: 5) {
                        Image(systemName: "plus")
                            .font(.system(size: 11, weight: .semibold))
                        Text("选择卡片")
                            .font(.system(size: 12.5, weight: .medium))
                    }
                    .padding(.horizontal, 10).frame(height: 28)
                    .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                } content: { close in
                    CardPickerMenu(candidates: candidates, boards: boards, stages: stages, ids: $ids, close: close)
                }
                .accessibilityLabel("选择卡片")
            }

            if !linkedCards.isEmpty {
                VStack(spacing: 6) {
                    ForEach(linkedCards) { candidate in
                        LinkedCardRow(
                            card: candidate,
                            boardName: boards[candidate.boardID],
                            stage: stages[candidate.stageID],
                            onPreview: { preview = candidate },
                            onUnlink: { unlink(candidate) }
                        )
                    }
                }
            }
        }
        .sheet(item: $preview, onDismiss: {
            if let pendingOpen {
                self.pendingOpen = nil
                onOpenCard?(pendingOpen)
            }
        }) { card in
            let current = data.cards.first { $0.id == card.id } ?? card
            CardPreview(card: current, stage: stages[current.stageID]?.name,
                          onOpenCard: onOpenCard == nil ? nil : { candidate in
                              pendingOpen = candidate
                              preview = nil
                          })
        }
    }

    private func unlink(_ card: Card) { ids.removeAll { $0 == card.id } }

    nonisolated static func subtitle(_ card: Card, stage: String?) -> String {
        let due = card.due?.formatted(date: .numeric, time: .omitted)
        return [card.client, card.brand, stage ?? "", due ?? ""]
            .map(\.trimmed).filter { !$0.isEmpty }.joined(separator: " · ")
    }

    nonisolated fileprivate static func metaText(_ card: Card, boardName: String?) -> String {
        let due = card.due?.formatted(date: .numeric, time: .omitted)
        return [boardName ?? "", card.client, card.brand, due ?? ""]
            .map(\.trimmed).filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private struct CardPickerMenu: View {
        let candidates: [Card]
        let boards: [String: String]
        let stages: [String: StageInfo]
        @Binding var ids: [String]
        let close: () -> Void

        @ViewState private var query = ""
        @ViewState private var scope: Scope = .all
        @FocusState private var searching: Bool

        private enum Scope: CaseIterable {
            case all, active, archived

            var title: String {
                switch self {
                case .all: "全部"
                case .active: "进行中"
                case .archived: "已归档"
                }
            }
        }

        @ViewState private var boardID = ""
        @ViewState private var boardMenuOpen = false

        private var filtered: [Card] {
            candidates.filter { card in
                switch scope {
                case .all: true
                case .active: !card.archived
                case .archived: card.archived
                }
            }.filter { (boardID.isEmpty || $0.boardID == boardID) && $0.matches(query) }.sorted {
                $0.archived == $1.archived ? $0.updated > $1.updated : !$0.archived
            }
        }

        private func toggle(_ card: Card) {
            if ids.contains(card.id) {
                ids.removeAll { $0 == card.id }
            } else {
                ids.append(card.id)
            }
        }

        private func selectBoard(_ id: String) {
            boardID = id
            withAnimation(.easeOut(duration: 0.14)) {
                boardMenuOpen = false
            }
        }

        var body: some View {
            let matches = filtered
            let linked = Set(ids).intersection(candidates.map(\.id))
            let boardItems = boards.sorted { $0.value.localizedStandardCompare($1.value) == .orderedAscending }
            let selectedBoardName = boardID.isEmpty ? "全部看板" : (boards[boardID] ?? "全部看板")
            let rowHeight: CGFloat = 52
            let maxListHeight: CGFloat = boardMenuOpen ? 160 : 210
            let listHeight = min(maxListHeight, max(112, CGFloat(matches.count) * rowHeight + max(0, CGFloat(matches.count - 1)) * 3))

            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 7) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                    TextField("搜索卡片、客户、品牌或备注（含归档）", text: $query)
                        .textFieldStyle(.plain)
                        .focused($searching)
                    if !query.isEmpty {
                        Button {
                            query = ""
                            searching = true
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .help("清空搜索")
                    }
                }
                .padding(.horizontal, 10).padding(.vertical, 8)
                .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .onChange(of: query) { _, _ in
                    if boardMenuOpen {
                        withAnimation(.easeOut(duration: 0.14)) { boardMenuOpen = false }
                    }
                }
                .task {
                    await Task.yield()
                    searching = true
                }

                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        Text("看板")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.secondary)
                        Button {
                            withAnimation(.easeOut(duration: 0.14)) {
                                boardMenuOpen.toggle()
                            }
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "rectangle.3.group")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(boardID.isEmpty ? Color.secondary : Color.accentColor)
                                Text(selectedBoardName)
                                    .font(.system(size: 12.5, weight: boardID.isEmpty ? .regular : .medium))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                Spacer(minLength: 4)
                                DisclosureMark()
                                    .rotationEffect(.degrees(boardMenuOpen ? 180 : 0))
                            }
                            .padding(.horizontal, 10)
                            .frame(height: 28)
                            .background(
                                boardID.isEmpty
                                    ? Color.secondary.opacity(0.08)
                                    : Color.accentColor.opacity(0.11),
                                in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                            )
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(PanelButton(selected: boardMenuOpen))
                        .accessibilityLabel("看板")
                        .accessibilityValue(selectedBoardName)
                    }

                    if boardMenuOpen {
                        VStack(alignment: .leading, spacing: 2) {
                            PanelList(count: boardItems.count + 1, maxVisible: 5) {
                                PanelRow(title: "全部看板", selected: boardID.isEmpty) {
                                    selectBoard("")
                                }
                                ForEach(boardItems, id: \.key) { board in
                                    PanelRow(title: board.value, selected: boardID == board.key) {
                                        selectBoard(board.key)
                                    }
                                }
                            }
                        }
                        .padding(5)
                        .background(
                            Color(nsColor: .controlBackgroundColor),
                            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(Color.primary.opacity(0.1))
                        )
                    }
                }
                Group {
                    HStack(spacing: 4) {
                        ForEach(Scope.allCases, id: \.self) { item in
                            let selected = scope == item
                            Button {
                                scope = item
                            } label: {
                                Text(item.title)
                                    .font(.system(size: 11.5, weight: selected ? .semibold : .regular))
                                    .foregroundStyle(selected ? Color.accentColor : .secondary)
                                    .padding(.horizontal, 9).padding(.vertical, 4)
                                    .background(selected ? Color.accentColor.opacity(0.12) : Color.secondary.opacity(0.06),
                                                in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                        Spacer()
                        Text("\(matches.count) 项")
                            .font(.system(size: 11))
                            .foregroundStyle(.tertiary)
                    }
                    .padding(.horizontal, 2)
                }

                if matches.isEmpty {
                    VStack(spacing: 6) {
                        Image(systemName: query.trimmed.isEmpty ? "tray" : "magnifyingglass")
                            .font(.system(size: 18))
                            .foregroundStyle(.tertiary)
                        Text(query.trimmed.isEmpty ? "暂无可关联的卡片" : "暂无匹配卡片")
                            .font(.system(size: 12.5))
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 132)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 3) {
                            ForEach(matches) { candidate in
                                CardPickerRow(
                                    card: candidate,
                                    boardName: boards[candidate.boardID],
                                    stage: stages[candidate.stageID],
                                    selected: linked.contains(candidate.id)
                                ) {
                                    toggle(candidate)
                                }
                            }
                        }
                        .padding(.vertical, 1)
                    }
                    .frame(height: listHeight)
                }

                Divider()

                HStack(spacing: 10) {
                    if !linked.isEmpty {
                        Text("已选 \(linked.count) 项")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.secondary)
                        Button("清除选择") {
                            ids.removeAll()
                            searching = true
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                    } else {
                        Text("共 \(candidates.count) 张卡片")
                            .font(.system(size: 12))
                            .foregroundStyle(.tertiary)
                    }
                    Spacer()
                    Button("完成", action: close)
                        .buttonStyle(BoardButton(primary: true, height: 26))
                }
                .padding(.horizontal, 2)
            }
        }
    }

    private struct CardPickerRow: View {
        let card: Card
        let boardName: String?
        let stage: StageInfo?
        let selected: Bool
        let action: () -> Void
        @ViewState private var hover = false

        var body: some View {
            let meta = CardLinks.metaText(card, boardName: boardName)
            Button(action: action) {
                HStack(alignment: .center, spacing: 10) {
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(selected ? Color.accentColor : Color.secondary.opacity(0.55))

                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(card.title).help(card.title)
                                .font(.system(size: 13, weight: selected ? .semibold : .medium))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            Spacer(minLength: 4)
                            if let stage {
                                HStack(spacing: 4) {
                                    Circle().fill(stage.tint).frame(width: 6, height: 6)
                                    Text(stage.name)
                                        .font(.system(size: 11, weight: .medium))
                                        .foregroundStyle(stage.tint)
                                }
                                .padding(.horizontal, 7).padding(.vertical, 2)
                                .background(stage.tint.opacity(0.11), in: Capsule())
                                .fixedSize()
                            }
                            if card.archived {
                                Text("已归档")
                                    .font(.system(size: 10.5, weight: .medium))
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 6).padding(.vertical, 2)
                                    .background(Color.secondary.opacity(0.12), in: Capsule())
                                    .fixedSize()
                            }
                        }

                        if !meta.isEmpty {
                            Text(meta)
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .help(meta)
                        }
                    }
                }
                .padding(.horizontal, 10).padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    selected
                        ? Color.accentColor.opacity(hover ? 0.15 : 0.11)
                        : Color.primary.opacity(hover ? 0.065 : 0),
                    in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(selected ? Color.accentColor.opacity(0.28) : .clear)
                )
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(selected ? .isSelected : [])
            .onHover { hover = $0 }
        }
    }

    private struct LinkedCardRow: View {
        let card: Card
        let boardName: String?
        let stage: StageInfo?
        let onPreview: () -> Void
        let onUnlink: () -> Void
        @ViewState private var hover = false

        var body: some View {
            let meta = CardLinks.subtitle(card, stage: nil)
            HStack(spacing: 10) {
                Button(action: onPreview) {
                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(card.title).help(card.title)
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                if let boardName {
                                    Text(boardName).font(.caption).lineLimit(1).help(boardName)
                                        .padding(.horizontal, 6).padding(.vertical, 2)
                                        .background(Color.accentColor.opacity(0.12), in: Capsule())
                                }
                                if let stage {
                                    HStack(spacing: 4) {
                                        Circle().fill(stage.tint).frame(width: 6, height: 6)
                                        Text(stage.name)
                                            .font(.system(size: 11, weight: .medium))
                                            .foregroundStyle(stage.tint)
                                    }
                                    .padding(.horizontal, 7).padding(.vertical, 2)
                                    .background(stage.tint.opacity(0.11), in: Capsule())
                                    .fixedSize()
                                }
                                if card.archived {
                                    Text("已归档")
                                        .font(.system(size: 10.5, weight: .medium))
                                        .foregroundStyle(.secondary)
                                        .padding(.horizontal, 6).padding(.vertical, 2)
                                        .background(Color.secondary.opacity(0.12), in: Capsule())
                                        .fixedSize()
                                }
                            }
                            if !meta.isEmpty {
                                Text(meta)
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .help(meta)
                            }
                        }
                        Spacer(minLength: 4)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("查看卡片详情")

                Button(action: onUnlink) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                        .background(Color.primary.opacity(hover ? 0.08 : 0), in: Circle())
                }
                .buttonStyle(.plain)
                .opacity(hover ? 1 : 0.6)
                .help("取消关联")
                .accessibilityLabel("取消关联\(card.title)")
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(Color.secondary.opacity(hover ? 0.095 : 0.055),
                        in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .onHover { hover = $0 }
        }
    }
}

private struct CardPreview: View {
    let card: Card
    let stage: String?
    let onOpenCard: ((Card) -> Void)?
    @Environment(\.dismiss) private var dismiss
    @ViewState private var missing = false

    var body: some View {
        VStack {
            HStack {
                Text("卡片详情").font(.headline)
                Spacer()
                if let onOpenCard {
                    Button("前往卡片") { onOpenCard(card) }
                }
                Button("完成") { dismiss() }.keyboardShortcut(.cancelAction)
            }.padding()
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text(card.title).help(card.title).font(.title2.bold())
                    LabeledContent("客户", value: card.client.isEmpty ? "—" : card.client)
                    LabeledContent("品牌", value: card.brand.isEmpty ? "—" : card.brand)
                    LabeledContent("阶段", value: (stage ?? "—") + (card.archived ? " · 已归档" : " · 未归档"))
                    LabeledContent("交付日期", value: card.due?.formatted(date: .numeric, time: .omitted) ?? "—")
                    LabeledContent("优先级", value: card.priority.label)
                    LabeledContent("标签", value: card.tags.isEmpty ? "—" : card.tags.joined(separator: "、"))
                    Divider()
                    Text("备注").font(.headline)
                    Text(card.notes.isEmpty ? "暂无备注" : card.notes)
                    Text("跟进事项").font(.headline)
                    if card.items.isEmpty { Text("暂无跟进事项").foregroundStyle(.secondary) }
                    ForEach(card.items) { item in
                        Label(item.title, systemImage: item.done ? "checkmark.circle.fill" : "circle")
                    }
                    Text("附件与项目文件夹").font(.headline)
                    if card.files.isEmpty { Text("暂无附件").foregroundStyle(.secondary) }
                    ForEach(card.files) { file in
                        Button {
                            do { missing = !NSWorkspace.shared.open(try file.resolve()) }
                            catch { missing = true }
                        } label: {
                            Label((file.project ? "项目文件夹 · " : "") + file.name,
                                  systemImage: file.directory ? "folder" : "doc")
                        }.buttonStyle(.link)
                    }
                }.textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding()
            }
        }
        .frame(width: 500, height: 460)
        .alert("原文件已移动", isPresented: $missing) { Button("好") {} }
    }
}
