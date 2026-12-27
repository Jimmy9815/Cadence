import { AnimatedNumber, AnimatedPercent } from "../components/AnimatedNumber";
import { BoardTooltip } from "../components/BoardTooltip";
import React, { useMemo, useState } from "react";
import {
  Search,
  Archive,
  ChevronDown,
  ClipboardList,
  Download,
  Home,
  LayoutGrid,
  MoreHorizontal,
  Package,
  PanelLeftClose,
  Pencil,
  Plus,
  Settings,
  SlidersHorizontal,
  Star,
  Trash2,
  Upload,
} from "lucide-react";
import { useStore } from "../state/store";
import type { Board, ProductionOrder } from "../api/client";
import { BoardDropdown, FloatingContextMenu, PanelRow } from "../components/BoardDropdown";
import { OrderRing } from "../components/Controls";
import { daysLeft, isMacPlatform, orderMetrics } from "../utils/format";
import { effectiveOrderDue } from "../utils/homeMetrics";

export function SidebarView({ visible }: { visible: boolean }) {
  const store = useStore();
  const [boardsExpanded, setBoardsExpanded] = useState(true);
  const [ordersExpanded, setOrdersExpanded] = useState(true);

  const { activeCounts, homeAlertCount, hasOverdueAlert } = useMemo(() => {
    const counts = new Map<string, number>();
    const doneStageIDs = new Set(store.data.stages.filter((s) => s.done).map((s) => s.id));
    let alerts = 0;
    let overdue = false;
    for (const c of store.data.cards) {
      if (!c.archived) {
        counts.set(c.boardID, (counts.get(c.boardID) ?? 0) + 1);
        if (!doneStageIDs.has(c.stageID) && c.due) {
          const d = daysLeft(c.due);
          if (d <= 0) {
            alerts++;
            if (d < 0) overdue = true;
          }
        }
      }
    }
    for (const o of store.activeOrders) {
      const eff = effectiveOrderDue(o);
      if (eff && eff.days <= 0) {
        alerts++;
        if (eff.days < 0) overdue = true;
      }
    }
    return { activeCounts: counts, homeAlertCount: alerts, hasOverdueAlert: overdue };
  }, [store.data.cards, store.data.stages, store.activeOrders]);

  return (
    <aside
      inert={!visible}
      aria-hidden={!visible}
      style={{
        width: visible ? 212 : 0,
        opacity: visible ? 1 : 0,
        background: "linear-gradient(180deg, var(--bg-sidebar-top), var(--bg-sidebar-bottom))",
      }}
      className="h-full shrink-0 overflow-hidden transition-all duration-200 border-r border-[var(--hairline)] flex flex-col"
    >
      <div className="w-[212px] h-full flex flex-col">
        {/* Top drag bar (clears macOS traffic lights when desktop) */}
        <div
          className="titlebar-drag flex h-[32px] items-center justify-end pr-2.5 shrink-0"
          style={{ paddingLeft: store.desktopInfo.os === "darwin" ? 76 : 12 }}
        >
          <BoardTooltip content={isMacPlatform(store.desktopInfo.os) ? "收起侧边栏 (⌥⌘S)" : "收起侧边栏 (Ctrl+Alt+S)"}>
            <button
              type="button"
              onClick={store.toggleSidebar}
              aria-label={isMacPlatform(store.desktopInfo.os) ? "收起侧边栏 (⌥⌘S)" : "收起侧边栏 (Ctrl+Alt+S)"}
              className="titlebar-no-drag h-6 w-6 flex items-center justify-center rounded-[6px] text-[var(--text-secondary)] hover:text-[var(--text-primary)] hover:bg-[var(--bg-surface-hover)] cursor-pointer transition-colors"
            >
              <PanelLeftClose className="h-3.5 w-3.5" />
            </button>
          </BoardTooltip>
        </div>

        {/* Scrollable Workspace navigation */}
        <div className="flex-1 overflow-y-auto no-scrollbar px-2.5 pt-2 pb-3 flex flex-col gap-1.5">
          <button
            type="button"
            onClick={() => store.setCommandPaletteOpen(true)}
            className="mb-2 flex h-8 items-center gap-2 rounded-[8px] border border-[var(--hairline)] bg-[var(--bg-surface)] px-2.5 text-[12.5px] text-[var(--text-secondary)] hover:bg-[var(--bg-surface-hover)] cursor-pointer"
          >
            <Search className="h-3.5 w-3.5" />
            <span className="flex-1 text-left truncate">快速跳转…</span>
            <kbd className="text-[11px]">{isMacPlatform(store.desktopInfo.os) ? "⌘K" : "Ctrl+K"}</kbd>
          </button>
          <div className="px-2.5 pb-0.5 text-[11px] font-medium text-[var(--text-secondary)]/85">
            工作区
          </div>

          {/* 工作总览 (Home Overview) */}
          <SidebarNavRow
            icon={<Home className="h-[13.5px] w-[13.5px]" />}
            title="工作总览"
            selected={!store.showingSettings && store.section === "home"}
            onClick={() => store.setSection("home")}
            badge={
              homeAlertCount > 0 ? (
                <span
                  className={`rounded-full px-1.5 py-[1px] text-[10.5px] font-semibold tabular-nums leading-tight ${
                    hasOverdueAlert
                      ? "bg-red-500/15 text-red-500"
                      : "bg-orange-500/15 text-orange-500"
                  }`}
                >
                  <AnimatedNumber value={homeAlertCount} />
                </span>
              ) : undefined
            }
          />

          {/* 产品档案 (Product Library) */}
          <SidebarNavRow
            icon={<Package className="h-[13.5px] w-[13.5px]" />}
            title="产品档案"
            selected={!store.showingSettings && store.section === "products"}
            onClick={() => store.setSection("products")}
            badge={
              store.activeProducts.length > 0 ? (
                <span className="text-[11px] tabular-nums text-[var(--text-secondary)]">
                  <AnimatedNumber value={store.activeProducts.length} />
                </span>
              ) : undefined
            }
          />

          {/* 进度管理 (Boards Group) */}
          <div
            className={`rounded-[12px] p-1.5 flex flex-col gap-1 transition-colors border ${
              boardsExpanded
                ? "bg-black/[0.032] dark:bg-white/[0.04] border-black/[0.05] dark:border-white/[0.06]"
                : "border-transparent"
            }`}
          >
            <div className="flex items-center gap-1 pl-[11px] pr-0">
              <button
                type="button"
                onClick={() => setBoardsExpanded((v) => !v)}
                className="flex flex-1 items-center gap-1 h-[22px] text-left cursor-pointer"
              >
                <span className="inline-flex items-center gap-2">
                  <LayoutGrid className="h-[13.5px] w-[13.5px] text-[var(--text-secondary)] shrink-0" />
                  <span className="text-[12.5px] font-semibold">进度管理</span>
                </span>
                <span className="h-[22px] w-[22px] flex items-center justify-center text-[var(--text-secondary)]">
                  <ChevronDown
                    className={`h-3 w-3 transition-transform ${
                      boardsExpanded ? "" : "-rotate-90"
                    }`}
                  />
                </span>
              </button>
              <BoardTooltip content="新建看板">
                <button
                  type="button"
                  onClick={() => {
                    setBoardsExpanded(true);
                    store.setNamingDialog({ kind: "board", board: null });
                  }}
                  aria-label="新建看板"
                  className="h-[22px] w-[22px] flex items-center justify-center rounded-[6px] text-[var(--text-secondary)] hover:text-[var(--text-primary)] hover:bg-[var(--bg-surface-hover)] cursor-pointer"
                >
                  <Plus className="h-3.5 w-3.5" />
                </button>
              </BoardTooltip>
            </div>

            {boardsExpanded && (
              <div className="flex flex-col gap-1 pl-2">
                {store.boards.map((b) => {
                  const isDefault = b.id === store.data.defaultBoardID;
                  const canDelete =
                    !isDefault && store.boards.length > 1 && !store.isLastProductionBoard(b);
                  return (
                    <BoardTabRow
                      key={b.id}
                      board={b}
                      count={activeCounts.get(b.id) ?? 0}
                      selected={!store.showingSettings && store.section === "boards" && store.selectedBoardID === b.id}
                      isDefault={isDefault}
                      canDelete={canDelete}
                      onSelect={() => store.selectBoard(b)}
                      onRename={() => store.setNamingDialog({ kind: "board", board: b })}
                      onManageStages={() => store.openSettings(b, "boards")}
                      onSetDefault={() => void store.setDefaultBoard(b.id)}
                      onDelete={() => void store.deleteBoard(b)}
                    />
                  );
                })}
                <button
                  type="button"
                  onClick={() => store.setNamingDialog({ kind: "board", board: null })}
                  className="flex items-center gap-1.5 px-2.5 py-1.5 text-[12px] font-medium text-[var(--text-secondary)] hover:text-[var(--text-primary)] rounded-[8px] hover:bg-[var(--bg-surface-hover)] cursor-pointer transition-colors"
                >
                  <Plus className="h-3 w-3" />
                  <span>新建看板</span>
                </button>
              </div>
            )}
          </div>

          {/* 订单管理 (Production Orders Group) */}
          <div
            className={`rounded-[12px] p-1.5 flex flex-col gap-1 transition-colors border ${
              ordersExpanded
                ? "bg-black/[0.032] dark:bg-white/[0.04] border-black/[0.05] dark:border-white/[0.06]"
                : "border-transparent"
            }`}
          >
            <div className="flex items-center gap-1 pl-[11px] pr-0">
              <button
                type="button"
                onClick={() => store.setSection("orders")}
                className="flex items-center gap-2 h-[22px] text-left cursor-pointer"
              >
                <ClipboardList className="h-[13.5px] w-[13.5px] text-[var(--text-secondary)] shrink-0" />
                <span className="text-[12.5px] font-semibold">订单管理</span>
              </button>
              <button
                type="button"
                onClick={() => setOrdersExpanded((v) => !v)}
                className="h-[22px] w-[22px] flex items-center justify-center rounded-[6px] text-[var(--text-secondary)] hover:text-[var(--text-primary)] cursor-pointer"
                aria-label={ordersExpanded ? "折叠订单管理" : "展开订单管理"}
              >
                <ChevronDown
                  className={`h-3 w-3 transition-transform ${ordersExpanded ? "" : "-rotate-90"}`}
                />
              </button>
              <div className="flex-1" />
              {store.activeOrders.length > 0 && (
                <span className="text-[11px] tabular-nums text-[var(--text-secondary)] pr-0.5">
                  <AnimatedNumber value={store.activeOrders.length} />
                </span>
              )}
              <BoardTooltip content="导入订单">
                <button
                  type="button"
                  onClick={() => {
                    setOrdersExpanded(true);
                    store.setSection("orders");
                    store.setOrderDialog({ kind: "upload" });
                  }}
                  aria-label="导入订单"
                  className="h-[22px] w-[22px] flex items-center justify-center rounded-[6px] text-[var(--text-secondary)] hover:text-[var(--text-primary)] hover:bg-[var(--bg-surface-hover)] cursor-pointer"
                >
                  <Plus className="h-3.5 w-3.5" />
                </button>
              </BoardTooltip>
            </div>

            {ordersExpanded && (
              <div className="flex flex-col gap-1 pl-2">
                {store.activeOrders.map((o) => (
                  <OrderTabRow
                    key={o.id}
                    order={o}
                    selected={
                      store.section === "orders" &&
                      !store.showingSettings &&
                      store.selectedOrder?.id === o.id
                    }
                    onSelect={() => store.selectOrder(o.id)}
                    onEdit={() => store.setOrderDialog({ kind: "header", order: o })}
                    onArchive={() => void store.archiveOrder(o, false)}
                  />
                ))}
                <button
                  type="button"
                  onClick={() => {
                    store.setSection("orders");
                    store.setOrderDialog({ kind: "upload" });
                  }}
                  className="flex items-center gap-1.5 px-2.5 py-1.5 text-[12px] font-medium text-[var(--text-secondary)] hover:text-[var(--text-primary)] rounded-[8px] hover:bg-[var(--bg-surface-hover)] cursor-pointer transition-colors"
                >
                  <Plus className="h-3 w-3" />
                  <span>导入订单</span>
                </button>
              </div>
            )}
          </div>
        </div>

        {/* Bottom utilities */}
        <div className="h-[1px] bg-[var(--hairline)]" />
        <div className="p-2.5 flex flex-col gap-0.5">
          <UtilityRow icon={<Upload className="h-3.5 w-3.5" />} title="导出备份" onClick={() => void store.exportBackup()} />
          <UtilityRow icon={<Download className="h-3.5 w-3.5" />} title="恢复备份" onClick={() => void store.importBackup()} />
          <SidebarNavRow
            icon={<Settings className="h-3.5 w-3.5" />}
            title="设置"
            selected={store.showingSettings}
            onClick={() => store.openSettings(null, "general")}
          />
        </div>
      </div>
    </aside>
  );
}

export function SidebarNavRow({
  icon,
  title,
  selected,
  badge,
  onClick,
}: {
  icon: React.ReactNode;
  title: string;
  selected: boolean;
  badge?: React.ReactNode;
  onClick: () => void;
}) {
  return (
    <button
      type="button"
      onClick={onClick}
      className={`flex w-full items-center gap-2 rounded-[8px] pl-1.5 pr-2.5 py-[6.5px] text-left transition-all cursor-pointer border ${
        selected
          ? "bg-[var(--bg-surface)] border-[var(--hairline)] shadow-xs text-[var(--text-primary)] font-semibold"
          : "border-transparent text-[var(--text-primary)]/85 hover:bg-[var(--bg-surface-hover)] font-medium"
      }`}
    >
      <span
        className={`h-[15px] w-[3px] rounded-full ${selected ? "bg-[var(--accent)]" : "bg-transparent"}`}
      />
      <span className={selected ? "text-[var(--text-primary)]" : "text-[var(--text-secondary)]"}>
        {icon}
      </span>
      <span className="text-[12.5px] truncate flex-1">{title}</span>
      {badge}
    </button>
  );
}

function UtilityRow({
  icon,
  title,
  onClick,
}: {
  icon: React.ReactNode;
  title: string;
  onClick: () => void;
}) {
  return (
    <button
      type="button"
      onClick={onClick}
      className="flex w-full items-center gap-2 rounded-[8px] pl-1.5 pr-2.5 py-[6.5px] text-[var(--text-secondary)] hover:text-[var(--text-primary)] hover:bg-[var(--bg-surface-hover)] transition-colors cursor-pointer"
    >
      <span className="h-[15px] w-[3px]" />
      {icon}
      <span className="text-[12.5px] font-medium truncate">{title}</span>
    </button>
  );
}

function BoardTabRow({
  board,
  count,
  selected,
  isDefault,
  canDelete,
  onSelect,
  onRename,
  onManageStages,
  onSetDefault,
  onDelete,
}: {
  board: Board;
  count: number;
  selected: boolean;
  isDefault: boolean;
  canDelete: boolean;
  onSelect: () => void;
  onRename: () => void;
  onManageStages: () => void;
  onSetDefault: () => void;
  onDelete: () => void;
}) {
  const [hover, setHover] = useState(false);
  const [menuOpen, setMenuOpen] = useState(false);
  const [ctxPoint, setCtxPoint] = useState<{ x: number; y: number } | null>(null);
  const active = hover || menuOpen;

  const renderMenu = (close: () => void) => (
    <>
      <PanelRow title="重命名看板" icon={<Pencil className="h-3.5 w-3.5" />} onClick={() => { close(); onRename(); }} />
      <PanelRow title="管理阶段" icon={<SlidersHorizontal className="h-3.5 w-3.5" />} onClick={() => { close(); onManageStages(); }} />
      <PanelRow
        title="设为默认看板"
        icon={<Star className="h-3.5 w-3.5" />}
        disabled={isDefault}
        onClick={() => { close(); onSetDefault(); }}
      />
      <div className="h-[1px] bg-[var(--hairline)] my-0.5" />
      <PanelRow
        title="删除看板"
        icon={<Trash2 className="h-3.5 w-3.5" />}
        danger
        disabled={!canDelete}
        onClick={() => { close(); onDelete(); }}
      />
    </>
  );

  return (
    <>
      <div
        onMouseEnter={() => setHover(true)}
        onMouseLeave={() => setHover(false)}
        onContextMenu={(e) => {
          e.preventDefault();
          setCtxPoint({ x: e.clientX, y: e.clientY });
        }}
        className={`flex items-center gap-1 rounded-[9px] px-2.5 h-[30px] border transition-all ${
          selected
            ? "bg-[var(--bg-surface)] border-[var(--hairline)] shadow-xs"
            : active
            ? "bg-white/70 dark:bg-white/[0.07] border-transparent"
            : "bg-white/45 dark:bg-white/[0.03] border-transparent"
        }`}
      >
        <button
          type="button"
          onClick={onSelect}
          title={board.name}
          className="flex flex-1 min-w-0 items-center gap-2 text-left cursor-pointer"
        >
          <span
            className="h-[6px] w-[6px] rounded-full shrink-0"
            style={{ background: selected ? "var(--accent)" : "var(--text-tertiary)" }}
          />
          <span
            className={`text-[12.5px] truncate ${
              selected ? "font-semibold text-[var(--text-primary)]" : "font-medium text-[var(--text-primary)]/85"
            }`}
          >
            {board.name}
          </span>
        </button>

        <div className="relative w-6 h-5 flex items-center justify-center shrink-0">
          {!active ? (
            <span className="text-[11px] tabular-nums text-[var(--text-secondary)]"><AnimatedNumber value={count} /></span>
          ) : (
            <BoardTooltip content="看板更多操作">
              <BoardDropdown
                ariaLabel="看板更多操作"
                width={176}
                onOpenChange={setMenuOpen}
                trigger={
                  <span className="h-5 w-5 flex items-center justify-center text-[var(--text-secondary)]">
                    <MoreHorizontal className="h-3.5 w-3.5" />
                  </span>
                }
              >
                {renderMenu}
              </BoardDropdown>
            </BoardTooltip>
          )}
        </div>
      </div>

      <FloatingContextMenu point={ctxPoint} width={176} onClose={() => setCtxPoint(null)}>
        {renderMenu}
      </FloatingContextMenu>
    </>
  );
}

function OrderTabRow({
  order,
  selected,
  onSelect,
  onEdit,
  onArchive,
}: {
  order: ProductionOrder;
  selected: boolean;
  onSelect: () => void;
  onEdit: () => void;
  onArchive: () => void;
}) {
  const [hover, setHover] = useState(false);
  const [menuOpen, setMenuOpen] = useState(false);
  const [ctxPoint, setCtxPoint] = useState<{ x: number; y: number } | null>(null);
  const active = hover || menuOpen;
  const metrics = orderMetrics(order);
  const progressColor = metrics.overdue ? "#ef4444" : "#3b82f6";

  const renderMenu = (close: () => void) => (
    <>
      <PanelRow title="编辑订单信息" icon={<Pencil className="h-3.5 w-3.5" />} onClick={() => { close(); onEdit(); }} />
      <PanelRow title="归档订单" icon={<Archive className="h-3.5 w-3.5" />} onClick={() => { close(); onArchive(); }} />
    </>
  );

  return (
    <>
      <div
        onMouseEnter={() => setHover(true)}
        onMouseLeave={() => setHover(false)}
        onContextMenu={(e) => {
          e.preventDefault();
          setCtxPoint({ x: e.clientX, y: e.clientY });
        }}
        className={`flex items-center gap-1 rounded-[9px] px-2 py-1.5 border transition-all ${
          selected
            ? "bg-[var(--bg-surface)] border-[var(--hairline)] shadow-xs"
            : active
            ? "bg-white/70 dark:bg-white/[0.07] border-transparent"
            : "bg-white/45 dark:bg-white/[0.03] border-transparent"
        }`}
      >
        <button
          type="button"
          onClick={onSelect}
          title={order.po}
          className="flex flex-1 min-w-0 items-center gap-2 text-left cursor-pointer"
        >
          <OrderRing value={metrics.produced} total={metrics.total} color={progressColor} size={20} strokeWidth={2.8} />
          <div className="min-w-0 flex-1">
            <div
              className={`text-[12.5px] truncate leading-tight ${
                selected ? "font-semibold text-[var(--text-primary)]" : "font-medium text-[var(--text-primary)]/90"
              }`}
            >
              {order.po}
            </div>
            {order.client.trim() && (
              <div className="text-[10.5px] text-[var(--text-secondary)] truncate leading-tight mt-0.5">
                {order.client.trim()}
              </div>
            )}
          </div>
        </button>

        <div className="relative w-7 h-5 flex items-center justify-end shrink-0">
          {!active ? (
            <span className="text-[10.5px] font-medium tabular-nums" style={{ color: progressColor }}>
              <AnimatedPercent value={metrics.produced} total={metrics.total} />
            </span>
          ) : (
            <BoardTooltip content="订单更多操作">
              <BoardDropdown
                ariaLabel="订单更多操作"
                width={168}
                align="right"
                onOpenChange={setMenuOpen}
                trigger={
                  <span className="h-5 w-5 flex items-center justify-center text-[var(--text-secondary)]">
                    <MoreHorizontal className="h-3.5 w-3.5" />
                  </span>
                }
              >
                {renderMenu}
              </BoardDropdown>
            </BoardTooltip>
          )}
        </div>
      </div>

      <FloatingContextMenu point={ctxPoint} width={168} onClose={() => setCtxPoint(null)}>
        {renderMenu}
      </FloatingContextMenu>
    </>
  );
}
