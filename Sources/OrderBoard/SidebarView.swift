import SwiftUI

struct SidebarView: View {
    @Bindable var store: Store
    let onCollapse: () -> Void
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

    private func subtitle(for section: AppSection) -> String {
        switch section {
        case .sample:
            let count = activeCount(for: .sample)
            return count > 0 ? "\(count) 单进行中" : "暂无进行中"
        case .production:
            let count = activeCount(for: .production)
            return count > 0 ? "\(count) 单进行中" : "暂无进行中"
        case .orders:
            return "出货进度"
        }
    }

    private func activeCount(for kind: BoardKind) -> Int {
        let boardIDs = Set(store.boards(of: kind).map(\.id))
        return store.data.cards.filter { boardIDs.contains($0.boardID) && !$0.archived }.count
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

                    ForEach(AppSection.allCases, id: \.self) { section in
                        SidebarItemRow(
                            title: section.title,
                            subtitle: subtitle(for: section),
                            icon: section.icon,
                            selected: !store.showingSettings && store.section == section
                        ) {
                            store.section = section
                        }
                    }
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
                    store.showingSettings = true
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
