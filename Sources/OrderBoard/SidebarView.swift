import SwiftUI

struct SidebarView: View {
    @Bindable var store: Store
    let onCollapse: () -> Void
    let onExport: () -> Void
    let onName: (Board?) -> Void
    let onSettings: (Board?) -> Void
    @ViewState private var expanded = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @Environment(\.colorScheme) private var colorScheme
    @ViewState private var collapseHovering = false

    private var hairline: Color {
        colorScheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.08)
    }

    private var sidebarBackground: LinearGradient {
        if colorScheme == .dark {
            LinearGradient(
                colors: [
                    Color(red: 0.118, green: 0.121, blue: 0.156),
                    Color(red: 0.098, green: 0.100, blue: 0.130)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        } else {
            LinearGradient(
                colors: [
                    Color(red: 0.958, green: 0.962, blue: 0.976),
                    Color(red: 0.938, green: 0.944, blue: 0.962)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        }
    }

    private var boardGroup: some View {
        let counts = store.data.cards.reduce(into: [String: Int]()) { totals, card in
            if !card.archived { totals[card.boardID, default: 0] += 1 }
        }
        return VStack(spacing: 4) {
            HStack(spacing: 4) {
                Button {
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) { expanded.toggle() }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "rectangle.3.group")
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(.secondary)
                            .frame(width: 16)
                        Text("看板")
                            .font(.system(size: 12.5, weight: .semibold))
                        Image(systemName: "chevron.down")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .rotationEffect(.degrees(expanded ? 0 : -90))
                        Spacer(minLength: 4)
                    }.contentShape(Rectangle())
                }
                Button {
                    expanded = true
                    onName(nil)
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 22, height: 22)
                        .contentShape(Rectangle())
                }.help("新建看板")
            }.padding(.leading, 6).padding(.trailing, 2)

            if expanded {
                ForEach(store.boards) { board in
                    let isDefault = board.id == store.data.defaultBoardID
                    let canDelete = !isDefault && store.boards.count > 1 && !store.isLastProductionBoard(board)
                    BoardTab(board: board, count: counts[board.id] ?? 0,
                             selected: !store.showingSettings && store.section == .boards && store.selected == board.id,
                             isDefault: isDefault, canDelete: canDelete,
                             select: { store.selectBoard(board) },
                             onRename: { onName(board) },
                             onManageStages: { onSettings(board) },
                             onSetDefault: { store.change { try $0.setDefault(board) } },
                             onDelete: { store.delete(board) })
                        .padding(.leading, 8)
                }
                Button { onName(nil) } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "plus")
                            .font(.system(size: 11, weight: .medium))
                        Text("新建看板")
                            .font(.system(size: 12, weight: .medium))
                    }
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 9).padding(.vertical, 6)
                    .contentShape(Rectangle())
                }.padding(.leading, 8)
            }
        }
        .buttonStyle(.plain)
        .padding(6)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(expanded ? (colorScheme == .dark ? Color.white.opacity(0.04) : Color.black.opacity(0.035)) : .clear)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(expanded ? (colorScheme == .dark ? Color.white.opacity(0.06) : Color.black.opacity(0.05)) : .clear, lineWidth: 0.5)
        )
    }

    var body: some View {
        VStack(spacing: 0) {
            brandHeader

            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("工作区")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary.opacity(0.85))
                        .padding(.horizontal, 10)
                        .padding(.bottom, 3)

                    boardGroup
                    OrderGroup(store: store)
                }
                .padding(.horizontal, 10)
                .padding(.top, 10)
                .padding(.bottom, 14)
            }
            .scrollIndicators(.hidden)

            hairline.frame(height: 1)

            VStack(spacing: 2) {
                SidebarUtilityRow(
                    title: "导出备份",
                    icon: "square.and.arrow.up",
                    action: onExport
                )
                SidebarUtilityRow(
                    title: "恢复备份",
                    icon: "square.and.arrow.down",
                    action: store.importBackup
                )
                SidebarItemRow(title: "设置", subtitle: nil, icon: "gearshape", selected: store.showingSettings) {
                    onSettings(nil)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 10)
        }
        .frame(width: 212)
        .background(sidebarBackground)
        .overlay(alignment: .trailing) {
            hairline.frame(width: 1)
        }
    }

    private var brandHeader: some View {
        HStack(spacing: 7) {
            Spacer(minLength: 4)
            Button(action: onCollapse) {
                Image(systemName: "sidebar.left")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(collapseHovering ? Color.primary : Color.secondary)
                    .frame(width: 24, height: 24)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(collapseHovering ? Color.primary.opacity(0.07) : .clear)
                    )
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { collapseHovering = $0 }
            .help("收起侧边栏 (⌥⌘S)")
            .accessibilityLabel("收起侧边栏")
        }
        .padding(.leading, 76)
        .padding(.trailing, 10)
        .frame(height: 29)
    }
}

struct SidebarItemRow: View {
    let title: String
    let subtitle: String?
    let icon: String
    let selected: Bool
    let action: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @ViewState private var hovering = false

    private var backgroundFill: Color {
        if selected {
            colorScheme == .dark ? Color.white.opacity(0.085) : Color.white
        } else if hovering {
            colorScheme == .dark ? Color.white.opacity(0.045) : Color.black.opacity(0.04)
        } else {
            .clear
        }
    }

    private var strokeColor: Color {
        guard selected else { return .clear }
        return colorScheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.07)
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Capsule()
                    .fill(selected ? Color.accentColor : .clear)
                    .frame(width: 3, height: subtitle == nil ? 15 : 18)
                Image(systemName: icon)
                    .font(.system(size: 12.5, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? Color.primary : Color.secondary)
                    .frame(width: 16)
                VStack(alignment: .leading, spacing: 1.5) {
                    Text(title)
                        .font(.system(size: 12.5, weight: selected ? .semibold : .medium))
                        .foregroundStyle(selected ? Color.primary : Color.primary.opacity(0.85))
                        .lineLimit(1)
                    if let subtitle {
                        Text(subtitle)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 4)
            }
            .padding(.leading, 5)
            .padding(.trailing, 9)
            .padding(.vertical, subtitle == nil ? 6.5 : 7)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(backgroundFill)
                    .shadow(color: selected && colorScheme == .light ? Color.black.opacity(0.04) : .clear, radius: 2, y: 1)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(strokeColor, lineWidth: 0.5)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

private struct SidebarUtilityRow: View {
    let title: String
    let icon: String
    let action: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @ViewState private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Color.clear
                    .frame(width: 3, height: 15)
                Image(systemName: icon)
                    .font(.system(size: 12.5))
                    .frame(width: 16)
                Text(title)
                    .font(.system(size: 12.5, weight: .medium))
                    .lineLimit(1)
                Spacer(minLength: 4)
            }
            .foregroundStyle(hovering ? Color.primary : Color.secondary)
            .padding(.leading, 5)
            .padding(.trailing, 9)
            .padding(.vertical, 6.5)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(hovering ? (colorScheme == .dark ? Color.white.opacity(0.045) : Color.black.opacity(0.04)) : .clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

private struct BoardTab: View {
    let board: Board
    let count: Int
    let selected: Bool
    let isDefault: Bool
    let canDelete: Bool
    let select: () -> Void
    let onRename: () -> Void
    let onManageStages: () -> Void
    let onSetDefault: () -> Void
    let onDelete: () -> Void
    @ViewState private var hovering = false
    @ViewState private var menuOpen = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let active = hovering || menuOpen
        let selectedFill = scheme == .dark ? Color.white.opacity(0.10) : Color.white
        let idleFill = scheme == .dark
            ? Color.white.opacity(active ? 0.065 : 0.03)
            : Color.white.opacity(active ? 0.72 : 0.45)
        let stroke = selected
            ? (scheme == .dark ? Color.white.opacity(0.10) : Color.black.opacity(0.07))
            : .clear

        HStack(spacing: 4) {
            Button(action: select) {
                HStack(spacing: 7) {
                    Circle()
                        .fill(selected ? Color.accentColor : Color.secondary.opacity(0.55))
                        .frame(width: 6, height: 6)
                    Text(board.name)
                        .font(.system(size: 12.5, weight: selected ? .semibold : .medium))
                        .foregroundStyle(selected ? Color.primary : Color.primary.opacity(0.85))
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }.frame(height: 30).contentShape(Rectangle())
            }.help(board.name)
            ZStack {
                Text(String(count))
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .opacity(active ? 0 : 1)
                BoardDropdown(width: 176, onOpenChange: { menuOpen = $0 }) {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 20, height: 20)
                } content: { close in
                    actionRows(close)
                }
                .accessibilityLabel("更多操作")
                .opacity(active ? 1 : 0)
            }
            .frame(width: 30)
        }
        .padding(.horizontal, 9)
        .background {
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(selected ? selectedFill : idleFill)
                .shadow(color: selected && scheme == .light ? Color.black.opacity(0.05) : .clear, radius: 2, y: 1)
        }
        .overlay {
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(stroke, lineWidth: 0.5)
        }
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .boardContextMenu(width: 176, content: actionRows)
    }

    @ViewBuilder
    private func actionRows(_ close: @escaping () -> Void) -> some View {
        PanelRow(title: "重命名看板", icon: "pencil") {
            close()
            onRename()
        }
        PanelRow(title: "管理阶段", icon: "slider.horizontal.3") {
            close()
            onManageStages()
        }
        PanelRow(title: "设为默认看板", icon: "star") {
            close()
            onSetDefault()
        }
        .disabled(isDefault)
        Divider().padding(.vertical, 2)
        PanelRow(title: "删除看板", icon: "trash", tint: .red) {
            close()
            onDelete()
        }
        .disabled(!canDelete)
    }
}

private struct OrderGroup: View {
    let store: Store
    @ViewState private var expanded = true
    @ViewState private var addHovering = false
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private func startImport() {
        expanded = true
        store.section = .orders
        store.showingSettings = false
        store.orderDialog = .upload
    }

    var body: some View {
        VStack(spacing: 4) {
            HStack(spacing: 4) {
                Button {
                    store.section = .orders
                    store.showingSettings = false
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "list.clipboard")
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(.secondary)
                            .frame(width: 16)
                        Text("订单")
                            .font(.system(size: 12.5, weight: .semibold))
                    }
                    .frame(height: 22)
                    .contentShape(Rectangle())
                }
                Button {
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) { expanded.toggle() }
                } label: {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(expanded ? 0 : -90))
                        .frame(width: 22, height: 22)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(expanded ? "折叠订单" : "展开订单")
                Spacer(minLength: 4)
                if !store.activeOrders.isEmpty {
                    Text("\(store.activeOrders.count)")
                        .font(.system(size: 11).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .padding(.trailing, 2)
                }
                Button(action: startImport) {
                    Image(systemName: "plus")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(addHovering ? Color.primary : Color.secondary)
                        .frame(width: 22, height: 22)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(addHovering ? Color.primary.opacity(0.07) : .clear)
                        )
                        .contentShape(Rectangle())
                }
                .onHover { addHovering = $0 }
                .help("导入新订单")
            }
            .padding(.leading, 6)
            .padding(.trailing, 2)

            if expanded {
                ForEach(store.activeOrders) { order in
                    OrderTab(store: store, order: order)
                        .padding(.leading, 8)
                }
                Button(action: startImport) {
                    HStack(spacing: 6) {
                        Image(systemName: "plus")
                            .font(.system(size: 11, weight: .medium))
                        Text("导入新订单")
                            .font(.system(size: 12, weight: .medium))
                    }
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 6)
                    .contentShape(Rectangle())
                }
                .padding(.leading, 8)
            }
        }
        .buttonStyle(.plain)
        .padding(6)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(expanded ? (colorScheme == .dark ? Color.white.opacity(0.04) : Color.black.opacity(0.035)) : .clear)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(expanded ? (colorScheme == .dark ? Color.white.opacity(0.06) : Color.black.opacity(0.05)) : .clear, lineWidth: 0.5)
        )
        .onChange(of: store.selectedOrderID) { expanded = true }
    }
}

private struct OrderTab: View {
    let store: Store
    let order: ProductionOrder
    @ViewState private var hover = false
    @ViewState private var open = false
    @Environment(\.colorScheme) private var scheme

    private var subtitle: String {
        let made = "制作 " + orderPercent(order.produced, order.total)
        let client = order.client.trimmed
        return client.isEmpty ? made : "\(client) · \(made)"
    }

    var body: some View {
        let active = hover || open
        let selected = store.section == .orders && !store.showingSettings && store.selectedOrder?.id == order.id
        let selectedFill = scheme == .dark ? Color.white.opacity(0.10) : Color.white
        let idleFill = scheme == .dark
            ? Color.white.opacity(active ? 0.065 : 0.03)
            : Color.white.opacity(active ? 0.72 : 0.45)
        let stroke = selected
            ? (scheme == .dark ? Color.white.opacity(0.10) : Color.black.opacity(0.07))
            : .clear

        HStack(spacing: 4) {
            Button { store.selectOrder(order.id) } label: {
                HStack(spacing: 7) {
                    OrderRing(value: order.shipped, total: order.total, color: order.overdue ? .red : .green, width: 2.8)
                        .frame(width: 20, height: 20)
                    VStack(alignment: .leading, spacing: 1.5) {
                        Text(order.po)
                            .font(.system(size: 12.5, weight: selected ? .semibold : .medium))
                            .foregroundStyle(selected ? Color.primary : Color.primary.opacity(0.88))
                            .lineLimit(1)
                        Text(subtitle)
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.vertical, 5)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(order.po)

            ZStack {
                Text(orderPercent(order.shipped, order.total))
                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                    .foregroundStyle(order.overdue ? Color.red : .green)
                    .opacity(active ? 0 : 1)
                BoardDropdown(width: 168, alignment: .trailing, onOpenChange: { open = $0 }) {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 20, height: 20)
                } content: { close in
                    actionRows(close)
                }
                .opacity(active ? 1 : 0)
            }
            .frame(width: 30)
        }
        .padding(.horizontal, 9)
        .background {
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(selected ? selectedFill : idleFill)
                .shadow(color: selected && scheme == .light ? Color.black.opacity(0.05) : .clear, radius: 2, y: 1)
        }
        .overlay {
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(stroke, lineWidth: 0.5)
        }
        .contentShape(Rectangle())
        .onHover { hover = $0 }
        .boardContextMenu(width: 168, content: actionRows)
    }

    @ViewBuilder
    private func actionRows(_ close: @escaping () -> Void) -> some View {
        PanelRow(title: "编辑订单信息", icon: "pencil") {
            close()
            store.orderDialog = .header(order)
        }
        PanelRow(title: "归档订单", icon: "archivebox") {
            close()
            store.archiveOrder(order)
        }
    }
}
