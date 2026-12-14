import SwiftUI

struct SampleLinks: View {
    let data: Snapshot
    @Binding var ids: [String]
    let hasUnsavedChanges: Bool
    let onOpenSample: ((Card) -> Void)?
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
        let boards = Dictionary(uniqueKeysWithValues: data.boards.filter { $0.kind == .sample }.map { ($0.id, $0.name) })
        let stages = stageMap
        let samples = data.cards.filter { boards[$0.boardID] != nil }
        let linked = Set(ids)
        let linkedSamples = samples.filter { linked.contains($0.id) }

        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 8) {
                Label("关联样品卡", systemImage: "link").font(.headline)
                if !linkedSamples.isEmpty {
                    Text("\(linkedSamples.count)")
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
                        Text("选择样品")
                            .font(.system(size: 12.5, weight: .medium))
                    }
                    .padding(.horizontal, 10).frame(height: 28)
                    .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                } content: { close in
                    SamplePickerMenu(samples: samples, boards: boards, stages: stages, ids: $ids, close: close)
                }
                .accessibilityLabel("选择样品")
            }

            if !linkedSamples.isEmpty {
                VStack(spacing: 6) {
                    ForEach(linkedSamples) { sample in
                        LinkedSampleRow(
                            card: sample,
                            boardName: boards.count > 1 ? boards[sample.boardID] : nil,
                            stage: stages[sample.stageID],
                            onPreview: { preview = sample },
                            onUnlink: { unlink(sample) }
                        )
                    }
                }
            }
        }
        .sheet(item: $preview, onDismiss: {
            if let pendingOpen {
                self.pendingOpen = nil
                onOpenSample?(pendingOpen)
            }
        }) { card in
            let current = data.cards.first { $0.id == card.id } ?? card
            SamplePreview(card: current, stage: stages[current.stageID]?.name,
                          hasUnsavedChanges: hasUnsavedChanges,
                          onOpenSample: onOpenSample == nil ? nil : { sample in
                              pendingOpen = sample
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

    private struct SamplePickerMenu: View {
        let samples: [Card]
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

        private var hasArchived: Bool {
            samples.contains(where: \.archived)
        }

        private var filtered: [Card] {
            samples.filter { card in
                switch scope {
                case .all: true
                case .active: !card.archived
                case .archived: card.archived
                }
            }.filter { $0.matches(query) }.sorted {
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

        var body: some View {
            let matches = filtered
            let linked = Set(ids).intersection(samples.map(\.id))
            let rowHeight: CGFloat = 52
            let listHeight = min(240, max(112, CGFloat(matches.count) * rowHeight + max(0, CGFloat(matches.count - 1)) * 3))

            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 7) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                    TextField("搜索样品、客户、品牌或备注（含归档）", text: $query)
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
                .task {
                    await Task.yield()
                    searching = true
                }

                if hasArchived {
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
                        Text(query.trimmed.isEmpty ? "暂无可关联的样品卡" : "暂无匹配样品")
                            .font(.system(size: 12.5))
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: 132)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 3) {
                            ForEach(matches) { sample in
                                SamplePickerRow(
                                    card: sample,
                                    boardName: boards.count > 1 ? boards[sample.boardID] : nil,
                                    stage: stages[sample.stageID],
                                    selected: linked.contains(sample.id)
                                ) {
                                    toggle(sample)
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
                        Text("共 \(samples.count) 张样品卡")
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

    private struct SamplePickerRow: View {
        let card: Card
        let boardName: String?
        let stage: StageInfo?
        let selected: Bool
        let action: () -> Void
        @ViewState private var hover = false

        var body: some View {
            let meta = SampleLinks.metaText(card, boardName: boardName)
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

    private struct LinkedSampleRow: View {
        let card: Card
        let boardName: String?
        let stage: StageInfo?
        let onPreview: () -> Void
        let onUnlink: () -> Void
        @ViewState private var hover = false

        var body: some View {
            let meta = SampleLinks.metaText(card, boardName: boardName)
            HStack(spacing: 10) {
                Button(action: onPreview) {
                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(card.title).help(card.title)
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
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
                .help("查看样品开发资料")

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

private struct SamplePreview: View {
    let card: Card
    let stage: String?
    let hasUnsavedChanges: Bool
    let onOpenSample: ((Card) -> Void)?
    @Environment(\.dismiss) private var dismiss
    @ViewState private var missing = false

    var body: some View {
        VStack {
            HStack {
                Text("样品开发资料").font(.headline)
                Spacer()
                if let onOpenSample {
                    if card.archived {
                        Text("样品已归档，仅可预览").foregroundStyle(.secondary)
                    } else if hasUnsavedChanges {
                        Text("请先保存当前订单再前往样品卡").foregroundStyle(.secondary)
                    }
                    Button("前往样品卡") { onOpenSample(card) }
                        .disabled(card.archived || hasUnsavedChanges)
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
