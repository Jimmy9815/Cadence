import SwiftUI

struct SampleLinks: View {
    let data: Snapshot
    @Binding var ids: [String]
    @ViewState private var picking = false
    @ViewState private var query = ""
    @ViewState private var preview: Card?

    var body: some View {
        let boards = Set(data.boards.filter { $0.kind == .sample }.map(\.id))
        let stages = Dictionary(uniqueKeysWithValues: data.stages.map { ($0.id, $0.name) })
        let samples = data.cards.filter { boards.contains($0.boardID) }
        let linked = Set(ids)
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("关联样品卡", systemImage: "link").font(.headline)
                Spacer()
                Button("选择样品", systemImage: "plus") {
                    query = ""
                    picking = true
                }
                .popover(isPresented: $picking) {
                    VStack {
                        TextField("搜索样品、客户、品牌或备注（含归档）", text: $query)
                            .textFieldStyle(.roundedBorder)
                        let matches = samples.filter { $0.matches(query) }
                        List(matches) { sample in
                            Button {
                                if linked.contains(sample.id) { unlink(sample) }
                                else { ids.append(sample.id) }
                            } label: {
                                HStack {
                                    Image(systemName: linked.contains(sample.id) ? "checkmark.circle.fill" : "circle")
                                        .foregroundStyle(Color.accentColor)
                                    summary(sample, stage: stages[sample.stageID])
                                }.contentShape(Rectangle())
                            }.buttonStyle(.plain)
                        }
                        .overlay { if matches.isEmpty { Text("暂无匹配样品").foregroundStyle(.secondary) } }
                        Button("完成") { picking = false }.frame(maxWidth: .infinity, alignment: .trailing)
                    }.padding().frame(width: 410, height: 350)
                }
            }
            ForEach(samples.filter { linked.contains($0.id) }) { sample in
                HStack {
                    Button { preview = sample } label: {
                        summary(sample, stage: stages[sample.stageID])
                    }.buttonStyle(.plain).help("查看样品开发资料")
                    Button("取消关联", systemImage: "xmark.circle") { unlink(sample) }
                        .labelStyle(.iconOnly).buttonStyle(.borderless).help("取消关联")
                }
            }
        }
        .sheet(item: $preview) { card in
            SamplePreview(card: card, stage: data.stages.first { $0.id == card.stageID }?.name)
        }
    }

    private func unlink(_ card: Card) { ids.removeAll { $0 == card.id } }

    nonisolated static func subtitle(_ card: Card, stage: String?) -> String {
        let due = card.due?.formatted(date: .numeric, time: .omitted)
        return [card.client, card.brand, stage ?? "", due ?? ""]
            .map(\.trimmed).filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private func summary(_ card: Card, stage: String?) -> some View {
        HStack {
            VStack(alignment: .leading) {
                Text(card.title).lineLimit(1)
                let detail = Self.subtitle(card, stage: stage)
                if !detail.isEmpty {
                    Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1).help(detail)
                }
            }
            Spacer()
            if card.archived {
                Text("已归档").font(.caption).padding(.horizontal, 6).padding(.vertical, 2)
                    .background(.secondary.opacity(0.12), in: Capsule())
            }
        }.contentShape(Rectangle())
    }
}

private struct SamplePreview: View {
    let card: Card
    let stage: String?
    @Environment(\.dismiss) private var dismiss
    @ViewState private var missing = false

    var body: some View {
        VStack {
            HStack {
                Text("样品开发资料").font(.headline)
                Spacer()
                Button("完成") { dismiss() }.keyboardShortcut(.cancelAction)
            }.padding()
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text(card.title).font(.title2.bold())
                    LabeledContent("客户", value: card.client.isEmpty ? "—" : card.client)
                    LabeledContent("品牌", value: card.brand.isEmpty ? "—" : card.brand)
                    LabeledContent("阶段", value: (stage ?? "—") + (card.archived ? " · 已归档" : " · 未归档"))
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
