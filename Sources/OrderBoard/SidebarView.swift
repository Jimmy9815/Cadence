import SwiftUI

struct SidebarView: View {
    @Bindable var store: Store
    let archivedCount: Int
    let canExport: Bool
    let onCollapse: () -> Void
    let onCreateBoard: (BoardKind) -> Void
    let onRenameBoard: (Board) -> Void
    let onOpenArchive: () -> Void
    let onExport: () -> Void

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

    var body: some View {
        VStack(spacing: 0) {
            brandHeader

            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 18) {
                    boardSection(kind: .sample, title: "样品看板", icon: "square.stack.3d.up", addTitle: "新建样品看板")
                    boardSection(kind: .production, title: "量产看板", icon: "shippingbox", addTitle: "新建量产看板")

                    VStack(alignment: .leading, spacing: 4) {
                        sectionHeader("业务")
                        SidebarItemRow(
                            title: "订单",
                            subtitle: "出货进度",
                            icon: "list.clipboard",
                            selected: store.section == .orders,
                            isDefault: false
                        ) {
                            store.section = .orders
                        }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.top, 8)
                .padding(.bottom, 14)
            }
            .scrollIndicators(.hidden)

            hairline.frame(height: 1)

            VStack(spacing: 2) {
                SidebarUtilityRow(
                    title: "归档库",
                    icon: "archivebox",
                    badge: store.section != .orders && archivedCount > 0 ? "\(archivedCount)" : nil,
                    disabled: store.section == .orders,
                    action: onOpenArchive
                )
                SidebarUtilityRow(
                    title: "导出备份",
                    icon: "square.and.arrow.up",
                    badge: nil,
                    disabled: !canExport || store.section == .orders,
                    action: onExport
                )
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 10)
        }
        .frame(width: 216)
        .background(sidebarBackground)
        .overlay(alignment: .trailing) {
            hairline.frame(width: 1)
        }
    }

    private var brandHeader: some View {
        HStack(spacing: 7) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .interpolation(.high)
                .frame(width: 18, height: 18)
                .clipShape(RoundedRectangle(cornerRadius: 4.5, style: .continuous))
            Text("业务看板")
                .font(.system(size: 13, weight: .semibold))
                .lineLimit(1)
            Spacer(minLength: 4)
            Button(action: onCollapse) {
                Image(systemName: "sidebar.left")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(collapseHovering ? .primary : .secondary)
                    .frame(width: 24, height: 24)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(collapseHovering ? Color.primary.opacity(0.07) : .clear)
                    )
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { collapseHovering = $0 }
            .help("收起侧边栏 (⌘\\)")
            .accessibilityLabel("收起侧边栏")
        }
        .padding(.leading, 78)
        .padding(.trailing, 10)
        .frame(height: 46)
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(.secondary.opacity(0.85))
            .padding(.horizontal, 10)
            .padding(.bottom, 2)
    }

    private func boardSection(kind: BoardKind, title: String, icon: String, addTitle: String) -> some View {
        let items = store.boards(of: kind)
        let targetSection: AppSection = kind == .production ? .production : .sample
        return VStack(alignment: .leading, spacing: 4) {
            sectionHeader(title)
            ForEach(items) { item in
                let count = store.activeCardCount(for: item.id)
                let isSelected = store.section == targetSection && store.selected == item.id
                let isDefault = item.id == store.data.defaultBoardID
                SidebarItemRow(
                    title: item.name,
                    subtitle: count > 0 ? "\(count) 单进行中" : "暂无进行中",
                    icon: icon,
                    selected: isSelected,
                    isDefault: isDefault
                ) {
                    store.selectBoard(item)
                }
                .contextMenu {
                    Button("重命名看板") { onRenameBoard(item) }
                    if isDefault {
                        Button("当前为默认看板") {}.disabled(true)
                    } else {
                        Button("设为默认看板") {
                            store.change { try $0.setDefault(item) }
                        }
                        Divider()
                        Button("删除看板", role: .destructive) {
                            store.delete(item)
                        }
                    }
                }
            }
            SidebarAddRow(title: addTitle) {
                onCreateBoard(kind)
            }
        }
    }
}

private struct SidebarItemRow: View {
    let title: String
    let subtitle: String
    let icon: String
    let selected: Bool
    let isDefault: Bool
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
                    .frame(width: 3, height: 18)
                Image(systemName: icon)
                    .font(.system(size: 12.5, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? .primary : .secondary)
                    .frame(width: 16)
                VStack(alignment: .leading, spacing: 1.5) {
                    Text(title)
                        .font(.system(size: 12.5, weight: selected ? .semibold : .medium))
                        .foregroundStyle(selected ? Color.primary : Color.primary.opacity(0.85))
                        .lineLimit(1)
                    Text(subtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                if isDefault {
                    Image(systemName: "star.fill")
                        .font(.system(size: 9))
                        .foregroundStyle(.secondary.opacity(0.6))
                        .help("默认看板")
                }
            }
            .padding(.leading, 5)
            .padding(.trailing, 9)
            .padding(.vertical, 7)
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

private struct SidebarAddRow: View {
    let title: String
    let action: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @ViewState private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: "plus")
                    .font(.system(size: 11.5, weight: .medium))
                    .frame(width: 16)
                Text(title)
                    .font(.system(size: 12))
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .foregroundStyle(hovering ? .primary : .secondary)
            .padding(.leading, 16)
            .padding(.trailing, 10)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(hovering ? (colorScheme == .dark ? Color.white.opacity(0.045) : Color.black.opacity(0.04)) : .clear)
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
    let badge: String?
    let disabled: Bool
    let action: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @ViewState private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 12.5))
                    .frame(width: 16)
                Text(title)
                    .font(.system(size: 12.5, weight: .medium))
                    .lineLimit(1)
                Spacer(minLength: 4)
                if let badge {
                    Text(badge)
                        .font(.system(size: 11).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(
                            Capsule()
                                .fill(colorScheme == .dark ? Color.white.opacity(0.07) : Color.black.opacity(0.06))
                        )
                }
            }
            .foregroundStyle(disabled ? Color.secondary.opacity(0.45) : (hovering ? Color.primary : Color.secondary))
            .padding(.horizontal, 10)
            .padding(.vertical, 6.5)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(!disabled && hovering ? (colorScheme == .dark ? Color.white.opacity(0.05) : Color.black.opacity(0.045)) : .clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .onHover { hovering = $0 }
    }
}
