import { BoardTooltip } from "../components/BoardTooltip";
import React, { useEffect, useMemo, useRef, useState } from "react";
import { Command } from "cmdk";
import { autoUpdate, flip, FloatingPortal, offset, shift, useDismiss, useFloating, useInteractions } from "@floating-ui/react";
import { AnimatedNumber, AnimatedQty, AnimatedPercent } from "../components/AnimatedNumber";
import {
  AlertTriangle,
  Archive,
  ArrowRight,
  Check,
  CheckCircle2,
  ChevronDown,
  ClipboardList,
  Clock,
  Download,
  Factory,
  FlaskConical,
  Layers,
  LayoutGrid,
  Link2,
  ListChecks,
  MoreHorizontal,
  Package,
  Paperclip,
  Pencil,
  Plus,
  Search,
  Sparkles,
  Star,
  Truck,
  XCircle,
} from "lucide-react";
import type { Board, Card, CheckItem, ProductionOrder, Stage } from "../api/client";
import { useStore } from "../state/store";
import { useOverlayEscape } from "../utils/overlayStack";
import {
  BoardDropdown,
  FloatingContextMenu,
  PanelRow,
} from "../components/BoardDropdown";
import {
  Badge,
  BoardButton,
  BoardCheckbox,
  CardDueLabel,
  DueBadge,
  OrderRing,
} from "../components/Controls";
import {
  formatQty,
  isMacPlatform,
  newEmptyCard,
  orderPercent,
  priorityInfo,
  stageColor,
} from "../utils/format";
import {
  computeHomeData,
  formatActivityTime,
  formatGreeting,
  searchWorkspace,
  type AttentionCardItem,
  type AttentionItem,
  type AttentionOrderItem,
  type BoardOverviewSummary,
  type HomeOrderSummary,
  type PendingChecklistGroup,
  type RecentActivityItem,
} from "../utils/homeMetrics";

type AttentionTab = "all" | "overdue" | "upcoming" | "urgent";
type SourceFilter = "all" | "card" | "order";

export function HomeView({ searchFocusTick, showingDialog }: { searchFocusTick: number; showingDialog: boolean }) {
  const store = useStore();
  const [now, setNow] = useState(() => new Date());
  const [search, setSearch] = useState("");
  const [searchOpen, setSearchOpen] = useState(false);

  const [attentionTab, setAttentionTab] = useState<AttentionTab>("all");
  const [sourceFilter, setSourceFilter] = useState<SourceFilter>("all");
  const [attentionExpanded, setAttentionExpanded] = useState(false);
  const [ordersExpanded, setOrdersExpanded] = useState(false);
  const [activitiesExpanded, setActivitiesExpanded] = useState(false);
  const [checklistsExpanded, setChecklistsExpanded] = useState(false);

  const searchInputRef = useRef<HTMLInputElement>(null);
  const attentionSectionRef = useRef<HTMLElement>(null);
  const boardsSectionRef = useRef<HTMLElement>(null);
  const ordersSectionRef = useRef<HTMLElement>(null);

  // Minute ticker for live due countdowns & greeting
  useEffect(() => {
    const id = window.setInterval(() => setNow(new Date()), 60000);
    return () => window.clearInterval(id);
  }, []);

  // Cmd+F focus global search
  useEffect(() => {
    if (searchFocusTick > 0) {
      searchInputRef.current?.focus();
      setSearchOpen(true);
    }
  }, [searchFocusTick]);

  useEffect(() => {
    if (showingDialog && searchOpen) setSearchOpen(false);
  }, [showingDialog, searchOpen]);

  const { refs, floatingStyles, context } = useFloating({
    open: searchOpen, onOpenChange: setSearchOpen, placement: "bottom-end",
    strategy: "fixed", whileElementsMounted: autoUpdate,
    middleware: [offset(6), flip({ padding: 16 }), shift({ padding: 16 })],
  });
  const { getReferenceProps, getFloatingProps } = useInteractions([
    useDismiss(context, { escapeKey: false }),
  ]);

  useOverlayEscape(searchOpen, () => {
    setSearchOpen(false);
    searchInputRef.current?.blur();
  });


  const upcomingDays = store.preferences.menuBarUpcomingDays || 7;
  const home = useMemo(
    () => computeHomeData(store.data, upcomingDays, now),
    [store.data, upcomingDays, now]
  );

  const searchHits = useMemo(
    () => searchWorkspace(store.data, search),
    [store.data, search]
  );
  const hasSearchQuery = search.trim() !== "";
  const totalSearchHits = searchHits.cards.length + searchHits.orders.length;

  const { greeting, dateLine } = useMemo(() => formatGreeting(now), [now]);

  // Filtered attention items
  const filteredAttention = useMemo(() => {
    return home.attention.filter((item) => {
      if (attentionTab !== "all" && !item.buckets.includes(attentionTab)) return false;
      if (sourceFilter !== "all" && item.kind !== sourceFilter) return false;
      return true;
    });
  }, [home.attention, attentionTab, sourceFilter]);

  const visibleAttention = attentionExpanded
    ? filteredAttention
    : filteredAttention.slice(0, 8);
  const visibleOrders = ordersExpanded ? home.orders : home.orders.slice(0, 6);
  const visibleActivities = activitiesExpanded
    ? home.activities
    : home.activities.slice(0, 7);
  const visibleChecklists = checklistsExpanded
    ? home.checklists
    : home.checklists.slice(0, 5);

  const defaultBoard =
    store.boards.find((b) => b.id === store.data.defaultBoardID) ?? store.boards[0];
  const defaultFirstStage = useMemo(() => {
    if (!defaultBoard) return undefined;
    return store.data.stages
      .filter((s) => s.boardID === defaultBoard.id)
      .sort((a, b) => a.order - b.order)[0];
  }, [defaultBoard, store.data.stages]);

  const primaryShipmentOrder = store.selectedOrder ?? store.activeOrders[0] ?? null;

  const createCardInBoard = (board: Board) => {
    const first = store.data.stages
      .filter((s) => s.boardID === board.id)
      .sort((a, b) => a.order - b.order)[0];
    if (first) {
      store.setEditorCard(newEmptyCard(board.id, first.id));
    }
  };

  const handleToggleChecklist = async (card: Card, item: CheckItem) => {
    const updated: Card = {
      ...card,
      items: card.items.map((it) => (it.id === item.id ? { ...it, done: !it.done } : it)),
    };
    const ok = await store.saveCardDraft(updated, false);
    if (ok) {
      store.showNotice(item.done ? "已取消勾选" : "已勾选");
    }
  };

  const handleMoveCardStage = async (card: Card, targetStage: Stage) => {
    if (card.stageID === targetStage.id) return;
    const ok = await store.moveOrArchiveCard(card, { stageID: targetStage.id });
    if (ok) {
      store.showNotice(
        targetStage.done
          ? `「${card.title}」已移入${targetStage.name}`
          : `已移至「${targetStage.name}」`
      );
    }
  };

  const handleOpenActivity = (act: RecentActivityItem) => {
    if (act.orderID) {
      const ord = store.data.orders.find((o) => o.id === act.orderID);
      if (ord && !ord.archived) {
        store.selectOrder(ord.id);
      } else if (ord) {
        store.setOrderDialog({ kind: "archive" });
      }
      return;
    }
    if (act.cardID) {
      const card = store.data.cards.find((c) => c.id === act.cardID);
      if (card) store.setEditorCard(card);
    }
  };

  const scrollToAttention = (tab: AttentionTab) => {
    setAttentionTab(tab);
    setSourceFilter("all");
    attentionSectionRef.current?.scrollIntoView({ behavior: "smooth", block: "start" });
  };

  const riskCount = home.kpis.overdueCount + home.kpis.dueTodayCount;
  const riskColor =
    home.kpis.overdueCount > 0
      ? "#ef4444"
      : home.kpis.dueTodayCount > 0
      ? "#f97316"
      : "#22c55e";

  const hasBothSourcesInAttention =
    home.attention.some((x) => x.kind === "card") &&
    home.attention.some((x) => x.kind === "order");

  return (
    <div className="flex-1 min-h-0 overflow-y-auto bg-[var(--bg-window)]">
      <div className="max-w-[1280px] mx-auto px-6 pt-2 pb-10 flex flex-col gap-5">
        {/* 1. Header & Global Search / Quick Actions */}
        <header className="flex flex-wrap items-center justify-between gap-4 pt-1">
          <div className="min-w-0 flex flex-col gap-1">
            <div className="flex items-center gap-2.5 flex-wrap">
              <h1 className="text-[22px] font-bold tracking-tight leading-tight">
                {greeting}
              </h1>
              <span className="inline-flex items-center rounded-full bg-[var(--bg-surface-subtle)] border border-[var(--hairline)] px-2.5 py-0.5 text-[11.5px] font-medium text-[var(--text-secondary)] tabular-nums">
                {dateLine}
              </span>
            </div>
            <p className="text-[12.5px] text-[var(--text-secondary)] leading-relaxed tabular-nums">
              {home.kpis.overdueCount > 0 || home.kpis.dueTodayCount > 0 ? (
                <>
                  {home.kpis.overdueCount > 0 && (
                    <span className="font-semibold text-red-500">
                      <AnimatedNumber value={home.kpis.overdueCount} /> 项逾期
                    </span>
                  )}
                  {home.kpis.overdueCount > 0 && home.kpis.dueTodayCount > 0 && (
                    <span className="mx-1.5 text-[var(--text-tertiary)]">·</span>
                  )}
                  {home.kpis.dueTodayCount > 0 && (
                    <span className="font-semibold text-orange-500">
                      <AnimatedNumber value={home.kpis.dueTodayCount} /> 项今日到期
                    </span>
                  )}
                  <span className="mx-1.5 text-[var(--text-tertiary)]">·</span>
                  <span className="font-medium text-[var(--text-primary)]">
                    <AnimatedNumber value={home.kpis.activeIncompleteCards} />
                  </span>{" "}
                  张在途
                  <span className="mx-1.5 text-[var(--text-tertiary)]">·</span>
                  <span className="font-medium text-[var(--text-primary)]">
                    <AnimatedNumber value={home.kpis.activeOrdersCount} />
                  </span>{" "}
                  笔在制订单
                </>
              ) : home.kpis.activeIncompleteCards === 0 && home.kpis.activeOrdersCount === 0 ? (
                "暂无在途卡片 · 新建卡片或导入采购单"
              ) : (
                <>
                  <span className="inline-flex items-center gap-1 text-emerald-600 dark:text-emerald-400 font-medium">
                    <span className="h-1.5 w-1.5 rounded-full bg-emerald-500" />
                    交期受控
                  </span>
                  <span className="mx-1.5 text-[var(--text-tertiary)]">·</span>
                  <span>
                    <AnimatedNumber value={home.kpis.activeIncompleteCards} /> 张在途 · <AnimatedNumber value={home.kpis.activeOrdersCount} /> 笔在制订单
                  </span>
                </>
              )}
            </p>
          </div>

          {/* Right Toolbar: Global Search + Quick Actions */}
          <div className="flex flex-wrap items-center gap-2">
            {/* Global Quick Search */}
            <Command shouldFilter={false} loop label="快速搜索" className="relative">
              <div ref={refs.setReference} {...getReferenceProps()}
                className={`flex items-center gap-1.5 h-[30px] rounded-[8px] bg-[var(--bg-surface)] border transition-all px-2.5 ${
                  searchOpen
                    ? "w-[296px] border-[var(--accent)]/70 shadow-xs"
                    : "w-[248px] border-[var(--hairline)] hover:border-[var(--hairline-strong)]"
                }`}
              >
                <Search className="h-3.5 w-3.5 text-[var(--text-secondary)] shrink-0" />
                <Command.Input
                  ref={searchInputRef}
                  value={search}
                  onClick={() => setSearchOpen(true)}
                  onFocus={() => setSearchOpen(true)}
                  onValueChange={(value) => {
                    setSearch(value);
                    setSearchOpen(true);
                  }}
                  placeholder="搜索卡片、PO、客户或料号"
                  className="w-full bg-transparent text-[12.5px] outline-none placeholder:text-[var(--text-tertiary)]"
                />
                {search ? (
                  <button
                    type="button"
                    aria-label="清除搜索"
                    onKeyDown={(e) => e.stopPropagation()}
                    onClick={() => {
                      setSearch("");
                      searchInputRef.current?.focus();
                    }}
                    className="text-[var(--text-secondary)] hover:text-[var(--text-primary)] cursor-pointer shrink-0"
                  >
                    <XCircle className="h-3.5 w-3.5" />
                  </button>
                ) : (
                  <kbd className="hidden sm:inline-flex items-center rounded-[4px] bg-[var(--bg-surface-subtle)] px-1.5 py-0.5 text-[10px] font-medium text-[var(--text-tertiary)] shrink-0">
                    {isMacPlatform(store.desktopInfo.os) ? "⌘F" : "Ctrl+F"}
                  </kbd>
                )}
              </div>

              {/* Instant Search Results Popover (Viewport-clamped Portal) */}
              {!showingDialog && searchOpen && hasSearchQuery && (
                <FloatingPortal>
                  <Command.List
                    ref={refs.setFloating}
                    {...getFloatingProps()}
                    style={{ ...floatingStyles, width: "min(392px, calc(100vw - 32px))", boxShadow: "var(--shadow-dropdown)" }}
                    className="z-[180] max-h-[min(420px,45vh)] overflow-y-auto rounded-[12px] bg-[var(--bg-panel)] border border-[var(--hairline-strong)] p-2"
                  >
                    {totalSearchHits === 0 ? (
                      <div className="py-8 text-center text-[12.5px] text-[var(--text-secondary)]">
                        未找到「{search.trim()}」相关记录
                      </div>
                    ) : (
                      <>
                        {searchHits.cards.length > 0 && (
                          <div className="flex flex-col gap-0.5">
                            <div className="px-2 py-1 text-[11px] font-medium text-[var(--text-secondary)] flex items-center justify-between">
                              <span>看板卡片</span>
                              <span className="tabular-nums">{searchHits.cards.length}</span>
                            </div>
                            {searchHits.cards.map(({ card, board, stage, stageTint }) => (
                              <Command.Item
                                key={card.id}
                                value={`card-${card.id}`}
                                onSelect={() => {
                                  setSearchOpen(false);
                                  store.setEditorCard(card);
                                }}
                                className="data-[selected=true]:bg-[var(--accent-soft)] flex items-center gap-2.5 rounded-[8px] px-2.5 py-2 text-left hover:bg-[var(--bg-surface-hover)] transition-colors cursor-pointer"
                              >
                                <span
                                  className="h-2 w-2 rounded-full shrink-0"
                                  style={{ background: stageTint }}
                                />
                                <div className="min-w-0 flex-1">
                                  <div className="text-[12.5px] font-medium truncate">
                                    {card.title}
                                  </div>
                                  <div className="text-[11px] text-[var(--text-secondary)] truncate">
                                    {board.name} · {stage.name}
                                    {card.client ? ` · ${card.client}` : ""}
                                    {card.brand ? ` / ${card.brand}` : ""}
                                  </div>
                                </div>
                                {card.due && !stage.done && <CardDueLabel date={card.due} />}
                              </Command.Item>
                            ))}
                          </div>
                        )}

                        {searchHits.cards.length > 0 && searchHits.orders.length > 0 && (
                          <div className="h-[1px] bg-[var(--hairline)] mx-1" />
                        )}

                        {searchHits.orders.length > 0 && (
                          <div className="flex flex-col gap-0.5">
                            <div className="px-2 py-1 text-[11px] font-medium text-[var(--text-secondary)] flex items-center justify-between">
                              <span>量产订单</span>
                              <span className="tabular-nums">{searchHits.orders.length}</span>
                            </div>
                            {searchHits.orders.map(({ order, metrics, matchedItemSnippet }) => (
                              <Command.Item
                                key={order.id}
                                value={`order-${order.id}`}
                                onSelect={() => {
                                  setSearchOpen(false);
                                  store.selectOrder(order.id);
                                }}
                                className="data-[selected=true]:bg-[var(--accent-soft)] flex items-center gap-2.5 rounded-[8px] px-2.5 py-2 text-left hover:bg-[var(--bg-surface-hover)] transition-colors cursor-pointer"
                              >
                                <OrderRing
                                  value={metrics.produced}
                                  total={metrics.total}
                                  color={metrics.overdue ? "#ef4444" : "#3b82f6"}
                                  size={22}
                                  strokeWidth={3}
                                />
                                <div className="min-w-0 flex-1">
                                  <div className="text-[12.5px] font-semibold truncate tabular-nums">
                                    {order.po}
                                  </div>
                                  <div className="text-[11px] text-[var(--text-secondary)] truncate">
                                    {matchedItemSnippet
                                      ? `匹配明细：${matchedItemSnippet}`
                                      : [order.client, order.brand].filter(Boolean).join(" · ") ||
                                        `${order.items.length} 项明细`}
                                  </div>
                                </div>
                                <span className="text-[11px] font-medium tabular-nums text-[var(--text-secondary)] shrink-0">
                                  出货 {orderPercent(metrics.shipped, metrics.total)}
                                </span>
                              </Command.Item>
                            ))}
                          </div>
                        )}
                      </>
                    )}
                  </Command.List>
                </FloatingPortal>
              )}
            </Command>

            {/* Quick Action: AI Assistant */}
            <BoardTooltip content={`AI 快捷报产与建卡 (${isMacPlatform(store.desktopInfo.os) ? "⇧⌘A" : "Ctrl+Shift+A"})`}>
              <BoardButton
                size="sm"
                onClick={() => store.setAIAssistantOpen(true)}
              >
                <Sparkles className="h-3.5 w-3.5 text-[var(--accent)]" />
                <span>AI 助手</span>
              </BoardButton>
            </BoardTooltip>

            {/* Quick Action: Shipment Import */}
            <BoardTooltip content={
                primaryShipmentOrder
                  ? "导入出货明细并自动匹配 PO"
                  : "暂无在制订单"
              }>
              <BoardButton
                size="sm"
                disabled={!primaryShipmentOrder}
                onClick={() => {
                  if (primaryShipmentOrder) {
                    store.setOrderDialog({ kind: "shipmentImport", order: primaryShipmentOrder });
                  }
                }}
              >
                <Truck className="h-3.5 w-3.5" />
                <span>导入出货</span>
              </BoardButton>
            </BoardTooltip>

            {/* Quick Action: Import Production Order */}
            <BoardButton
              size="sm"
              onClick={() => store.setOrderDialog({ kind: "upload" })}
            >
              <Download className="h-3.5 w-3.5" />
              <span>导入订单</span>
            </BoardButton>

            {/* Quick Action: New Card (split dropdown if multiple boards) */}
            <div className="inline-flex items-center">
              <BoardButton
                primary
                size="sm"
                disabled={!defaultFirstStage}
                onClick={() => {
                  if (defaultFirstStage) {
                    store.setEditorCard(newEmptyCard(defaultFirstStage.boardID, defaultFirstStage.id));
                  }
                }}
                className={store.boards.length > 1 ? "rounded-r-none pr-2.5" : ""}
              >
                <Plus className="h-3.5 w-3.5" />
                <span>新建卡片</span>
              </BoardButton>
              {store.boards.length > 1 && (
                <BoardTooltip content="选择目标看板新建卡片">
                  <BoardDropdown
                    ariaLabel="选择目标看板新建卡片"
                    triggerClassName="rounded-l-none! rounded-r-[7px]!"
                    width={186}
                    align="right"
                    trigger={
                      <span className="inline-flex h-[28px] w-[24px] items-center justify-center rounded-r-[7px] bg-[var(--accent)] text-white border-l border-white/20 hover:brightness-105 cursor-pointer">
                        <ChevronDown className="h-3.5 w-3.5" />
                      </span>
                    }
                  >
                    {(close) => (
                      <>
                        <div className="px-2 py-1 text-[11px] text-[var(--text-secondary)]">
                          目标看板
                        </div>
                        {store.boards.map((b) => (
                          <PanelRow
                            key={b.id}
                            title={b.name}
                            icon={<BoardKindIcon kind={b.kind} className="h-3.5 w-3.5" />}
                            selected={b.id === defaultBoard?.id}
                            onClick={() => {
                              close();
                              createCardInBoard(b);
                            }}
                          />
                        ))}
                      </>
                    )}
                  </BoardDropdown>
                </BoardTooltip>
              )}
            </div>
          </div>
        </header>

        {/* 2. Core KPI Cards */}
        <section className="grid grid-cols-1 sm:grid-cols-2 xl:grid-cols-4 gap-3">
          {/* KPI 1: Due Risk */}
          <KpiCard
            onClick={() =>
              scrollToAttention(home.kpis.overdueCount > 0 ? "overdue" : "upcoming")
            }
            label="交期预警"
            icon={
              riskCount > 0 ? (
                <AlertTriangle className="h-4 w-4" />
              ) : (
                <CheckCircle2 className="h-4 w-4" />
              )
            }
            iconTone={
              home.kpis.overdueCount > 0
                ? "red"
                : home.kpis.dueTodayCount > 0
                ? "orange"
                : "green"
            }
            hint="风险监控"
          >
            <div className="flex items-baseline gap-2">
              <span
                className="text-[26px] font-bold tabular-nums leading-none tracking-tight"
                style={{ color: riskColor }}
              >
                <AnimatedNumber value={riskCount} />
              </span>
              <span className="text-[12px] text-[var(--text-secondary)]">
                {riskCount > 0 ? "项待处置" : "交期正常"}
              </span>
            </div>
            <div className="flex items-center gap-1.5 flex-wrap text-[11.5px] tabular-nums">
              <span
                className={`rounded-full px-2 py-0.5 font-medium ${
                  home.kpis.overdueCount > 0
                    ? "bg-red-500/12 text-red-500"
                    : "bg-[var(--bg-surface-subtle)] text-[var(--text-secondary)]"
                }`}
              >
                逾期 <AnimatedNumber value={home.kpis.overdueCount} />
              </span>
              <span
                className={`rounded-full px-2 py-0.5 font-medium ${
                  home.kpis.dueTodayCount > 0
                    ? "bg-orange-500/12 text-orange-500"
                    : "bg-[var(--bg-surface-subtle)] text-[var(--text-secondary)]"
                }`}
              >
                今日 <AnimatedNumber value={home.kpis.dueTodayCount} />
              </span>
              <span className="text-[var(--text-secondary)] pl-0.5">
                {upcomingDays} 天内 <AnimatedNumber value={home.kpis.upcomingCount} />
              </span>
            </div>
          </KpiCard>

          {/* KPI 2: Active Cards */}
          <KpiCard
            onClick={() =>
              boardsSectionRef.current?.scrollIntoView({ behavior: "smooth", block: "start" })
            }
            label="在途卡片"
            icon={<Layers className="h-4 w-4" />}
            iconTone="blue"
            hint={`${store.boards.length} 个看板`}
          >
            <div className="flex items-baseline gap-2">
              <span className="text-[26px] font-bold tabular-nums leading-none tracking-tight">
                <AnimatedNumber value={home.kpis.activeIncompleteCards} />
              </span>
              <span className="text-[12px] text-[var(--text-secondary)]">张</span>
            </div>
            <div className="flex items-center gap-2 text-[11.5px] tabular-nums text-[var(--text-secondary)]">
              <span
                className={
                  home.kpis.urgentOrHighCards > 0
                    ? "text-orange-500 font-medium"
                    : ""
                }
              >
                高优先级 <AnimatedNumber value={home.kpis.urgentOrHighCards} />
              </span>
              <span className="text-[var(--text-tertiary)]">·</span>
              <span className="text-emerald-600 dark:text-emerald-400 font-medium">
                近 7 天完成 <AnimatedNumber value={home.kpis.completedLast7Days} />
              </span>
            </div>
          </KpiCard>

          {/* KPI 3: Production Orders Progress */}
          <KpiCard
            onClick={() => {
              if (home.orders.length > 0) {
                ordersSectionRef.current?.scrollIntoView({ behavior: "smooth", block: "start" });
              } else {
                store.setSection("orders");
              }
            }}
            label="量产履约"
            icon={<ClipboardList className="h-4 w-4" />}
            iconTone="green"
            hint={home.kpis.totalOrdered > 0 ? `总订购 ${formatQty(home.kpis.totalOrdered)}` : "暂无明细"}
          >
            <div className="flex items-center gap-3">
              <div className="relative h-[46px] w-[46px] flex items-center justify-center shrink-0">
                <OrderRing
                  value={home.kpis.totalShipped}
                  total={home.kpis.totalOrdered}
                  stock={home.kpis.totalStock}
                  color="#22c55e"
                  size={46}
                  strokeWidth={5}
                />
                <span className="absolute text-[10.5px] font-bold tabular-nums text-[var(--text-primary)]">
                  <AnimatedPercent value={home.kpis.totalShipped} total={home.kpis.totalOrdered} />
                </span>
              </div>
              <div className="min-w-0 flex-1 flex flex-col gap-1">
                <div className="flex items-baseline gap-1.5">
                  <span className="text-[22px] font-bold tabular-nums leading-none">
                    <AnimatedNumber value={home.kpis.activeOrdersCount} />
                  </span>
                  <span className="text-[12px] text-[var(--text-secondary)]">笔在制</span>
                </div>
                <div className="flex items-center gap-2 text-[11.5px] tabular-nums">
                  <span className="inline-flex items-center gap-1 text-blue-500 font-medium">
                    <span className="h-1.5 w-1.5 rounded-full bg-blue-500" />
                    制作 <AnimatedPercent value={home.kpis.totalProduced} total={home.kpis.totalOrdered} />
                  </span>
                  <span className="inline-flex items-center gap-1 text-emerald-600 dark:text-emerald-400 font-medium">
                    <span className="h-1.5 w-1.5 rounded-full bg-emerald-500" />
                    出货 <AnimatedPercent value={home.kpis.totalShipped} total={home.kpis.totalOrdered} />
                  </span>
                </div>
              </div>
            </div>
          </KpiCard>

          {/* KPI 4: Ready Stock & Pending Production */}
          <KpiCard
            onClick={() =>
              ordersSectionRef.current?.scrollIntoView({ behavior: "smooth", block: "start" })
            }
            label="库存与待产"
            icon={<Package className="h-4 w-4" />}
            iconTone={home.kpis.totalStock > 0 ? "orange" : "neutral"}
            hint={
              home.kpis.ordersWithStockCount > 0
                ? `${home.kpis.ordersWithStockCount} 笔可发`
                : "无待发库存"
            }
          >
            <div className="flex items-baseline gap-2">
              <span
                className={`text-[26px] font-bold tabular-nums leading-none tracking-tight ${
                  home.kpis.totalStock > 0
                    ? "text-orange-500"
                    : "text-[var(--text-primary)]"
                }`}
              >
                <AnimatedQty value={home.kpis.totalStock} />
              </span>
              <span className="text-[12px] text-[var(--text-secondary)]">在库</span>
            </div>
            <div className="flex items-center justify-between text-[11.5px] tabular-nums text-[var(--text-secondary)]">
              <span>待产</span>
              <span className="font-semibold text-[var(--text-primary)]">
                <AnimatedQty value={home.kpis.totalPendingProduction} />
              </span>
            </div>
          </KpiCard>
        </section>

        {/* Actionable Banner: Fully-shipped POs with pending linked board cards */}
        {home.readyToCompleteOrders.length > 0 && (
          <div className="flex flex-col gap-2">
            {home.readyToCompleteOrders.map(({ order, pendingCards }) => (
              <div
                key={order.id}
                className="flex flex-wrap items-center gap-3 rounded-[12px] bg-emerald-500/[0.08] dark:bg-emerald-500/[0.12] border border-emerald-500/25 px-4 py-2.5"
              >
                <CheckCircle2 className="h-4 w-4 text-emerald-500 shrink-0" />
                <div className="min-w-0 flex-1 text-[12.5px]">
                  <span className="font-semibold tabular-nums">{order.po}</span>
                  <span className="text-[var(--text-secondary)]">
                    {" "}
                    已全数出齐，尚有{" "}
                    <strong className="text-[var(--text-primary)]">
                      {pendingCards.length} 张关联卡片
                    </strong>{" "}
                    待完成
                  </span>
                </div>
                <div className="flex items-center gap-2 shrink-0">
                  <BoardButton
                    size="xs"
                    subtle
                    onClick={() => store.selectOrder(order.id)}
                  >
                    查看订单
                  </BoardButton>
                  <BoardButton
                    size="xs"
                    primary
                    onClick={() => void store.completeLinkedCards(order.id)}
                  >
                    <Check className="h-3 w-3" />
                    <span>同步完成</span>
                  </BoardButton>
                </div>
              </div>
            ))}
          </div>
        )}

        {/* 3. Attention & Focus Board */}
        <section
          ref={attentionSectionRef}
          style={{ boxShadow: "var(--shadow-panel)" }}
          className="rounded-[14px] bg-[var(--bg-surface)] border border-[var(--hairline)] overflow-hidden"
        >
          {/* Section Header + Filter Bar */}
          <div className="px-4 py-3 border-b border-[var(--hairline)] flex flex-wrap items-center gap-2.5">
            <div className="flex items-center gap-2 mr-1">
              <span
                className={`h-2 w-2 rounded-full ${
                  home.attentionCounts.overdue > 0
                    ? "bg-red-500"
                    : home.attentionCounts.upcoming > 0
                    ? "bg-orange-500"
                    : "bg-emerald-500"
                }`}
              />
              <h2 className="text-[14.5px] font-semibold">重点关注</h2>
            </div>

            {/* Bucket Filter Pills */}
            <div className="inline-flex items-center gap-1 rounded-[9px] bg-[var(--bg-surface-subtle)] p-[3px] flex-wrap">
              {(
                [
                  { id: "all", label: "全部", count: home.attentionCounts.all, tone: "neutral" },
                  {
                    id: "overdue",
                    label: "已逾期",
                    count: home.attentionCounts.overdue,
                    tone: "red",
                  },
                  {
                    id: "upcoming",
                    label: `${upcomingDays} 天内`,
                    count: home.attentionCounts.upcoming,
                    tone: "orange",
                  },
                  {
                    id: "urgent",
                    label: "高优先级",
                    count: home.attentionCounts.urgent,
                    tone: "neutral",
                  },
                ] as const
              ).map((tab) => {
                const selected = attentionTab === tab.id;
                return (
                  <button
                    key={tab.id}
                    type="button"
                    onClick={() => {
                      setAttentionTab(tab.id);
                      setAttentionExpanded(false);
                    }}
                    className={`inline-flex items-center gap-1.5 rounded-[6.5px] px-2.5 py-1 text-[12px] transition-all cursor-pointer ${
                      selected
                        ? "bg-[var(--bg-surface)] text-[var(--text-primary)] font-semibold shadow-xs"
                        : "text-[var(--text-secondary)] hover:text-[var(--text-primary)] font-medium"
                    }`}
                  >
                    <span>{tab.label}</span>
                    <span
                      className={`text-[10.5px] tabular-nums rounded-full px-1.5 py-[1px] leading-tight ${
                        tab.count > 0 && tab.tone === "red"
                          ? "bg-red-500/15 text-red-500 font-semibold"
                          : tab.count > 0 && tab.tone === "orange"
                          ? "bg-orange-500/15 text-orange-500 font-semibold"
                          : "bg-black/[0.06] dark:bg-white/[0.08] text-[var(--text-secondary)]"
                      }`}
                    >
                      {tab.count}
                    </span>
                  </button>
                );
              })}
            </div>

            <div className="flex-1 min-w-[8px]" />

            {/* Source Type Filter */}
            {hasBothSourcesInAttention && (
              <div className="inline-flex items-center gap-1 text-[11.5px]">
                {(
                  [
                    { id: "all", label: "全部" },
                    { id: "card", label: "看板" },
                    { id: "order", label: "订单" },
                  ] as const
                ).map((s) => (
                  <button
                    key={s.id}
                    type="button"
                    onClick={() => setSourceFilter(s.id)}
                    className={`rounded-full px-2.5 py-1 transition-colors cursor-pointer ${
                      sourceFilter === s.id
                        ? "bg-[var(--accent-soft)] text-[var(--accent)] font-semibold"
                        : "text-[var(--text-secondary)] hover:bg-[var(--bg-surface-hover)] font-medium"
                    }`}
                  >
                    {s.label}
                  </button>
                ))}
              </div>
            )}
          </div>

          {/* Attention Cards Body */}
          <div className="p-3.5">
            {filteredAttention.length === 0 ? (
              <div className="rounded-[11px] bg-emerald-500/[0.045] dark:bg-emerald-500/[0.07] border border-emerald-500/15 py-8 px-4 flex flex-col items-center justify-center text-center gap-1.5">
                <CheckCircle2 className="h-6 w-6 text-emerald-500" />
                <div className="text-[13px] font-semibold">
                  {attentionTab === "all" ? "交期受控" : "暂无匹配项"}
                </div>
                <div className="text-[12px] text-[var(--text-secondary)]">
                  {attentionTab === "all"
                    ? "当前无逾期、临期或高优先级事项"
                    : "切换筛选条件可查看其余关注项"}
                </div>
              </div>
            ) : (
              <>
                <div className="grid grid-cols-1 md:grid-cols-2 gap-2.5">
                  {visibleAttention.map((item) =>
                    item.kind === "card" ? (
                      <AttentionCardTile
                        key={item.id}
                        item={item}
                        onEdit={() => store.setEditorCard(item.card)}
                        onOpenBoard={() => store.selectBoard(item.board)}
                        onMoveStage={(st) => void handleMoveCardStage(item.card, st)}
                        onArchive={() =>
                          void store.moveOrArchiveCard(item.card, { archived: true })
                        }
                      />
                    ) : (
                      <AttentionOrderTile
                        key={item.id}
                        item={item}
                        onOpen={() => store.selectOrder(item.order.id)}
                        onProduce={() =>
                          store.setOrderDialog({ kind: "bulk", order: item.order })
                        }
                        onShip={() =>
                          store.setOrderDialog({ kind: "shipmentImport", order: item.order })
                        }
                      />
                    )
                  )}
                </div>

                {filteredAttention.length > 8 && (
                  <div className="pt-3 flex justify-center">
                    <button
                      type="button"
                      onClick={() => setAttentionExpanded((v) => !v)}
                      className="inline-flex items-center gap-1 rounded-full bg-[var(--bg-surface-subtle)] hover:bg-[var(--bg-surface-hover)] px-3.5 py-1 text-[12px] font-medium text-[var(--text-secondary)] hover:text-[var(--text-primary)] cursor-pointer transition-colors"
                    >
                      <span>
                        {attentionExpanded
                          ? "收起"
                          : `展开全部 ${filteredAttention.length} 项`}
                      </span>
                      <ChevronDown
                        className={`h-3.5 w-3.5 transition-transform ${
                          attentionExpanded ? "rotate-180" : ""
                        }`}
                      />
                    </button>
                  </div>
                )}
              </>
            )}
          </div>
        </section>

        {/* 4. Cross-Board Progress Overview */}
        <section ref={boardsSectionRef} className="flex flex-col gap-3">
          <div className="flex items-center justify-between gap-2">
            <div className="flex items-center gap-2">
              <h2 className="text-[14.5px] font-semibold">看板总览</h2>
              <span className="text-[11.5px] tabular-nums text-[var(--text-secondary)] rounded-full bg-[var(--bg-surface-subtle)] px-2 py-0.5">
                <AnimatedNumber value={home.boards.length} /> 个
              </span>
            </div>
            <BoardButton
              size="xs"
              subtle
              onClick={() => store.setNamingDialog({ kind: "board", board: null })}
            >
              <Plus className="h-3.5 w-3.5" />
              <span>新建看板</span>
            </BoardButton>
          </div>

          <div
            className={`grid grid-cols-1 md:grid-cols-2 ${
              home.boards.length >= 3 ? "xl:grid-cols-3" : ""
            } gap-3`}
          >
            {home.boards.map((summary) => (
              <BoardSummaryCard
                key={summary.board.id}
                summary={summary}
                isDefault={summary.board.id === store.data.defaultBoardID}
                onOpen={() => store.selectBoard(summary.board)}
                onQuickAdd={() => createCardInBoard(summary.board)}
              />
            ))}
          </div>
        </section>

        {/* 5. Active Production Orders Card Wall */}
        <section ref={ordersSectionRef} className="flex flex-col gap-3">
          <div className="flex flex-wrap items-center justify-between gap-2">
            <div className="flex items-center gap-2">
              <h2 className="text-[14.5px] font-semibold">量产订单</h2>
              <span className="text-[11.5px] tabular-nums text-[var(--text-secondary)] rounded-full bg-[var(--bg-surface-subtle)] px-2 py-0.5">
                <AnimatedNumber value={home.orders.length} /> 笔
              </span>
            </div>
            <div className="flex items-center gap-1.5">
              <BoardButton
                size="xs"
                subtle
                onClick={() => store.setOrderDialog({ kind: "header", order: null })}
              >
                <Plus className="h-3.5 w-3.5" />
                <span>手动新建</span>
              </BoardButton>
              <BoardButton
                size="xs"
                subtle
                onClick={() => store.setOrderDialog({ kind: "upload" })}
              >
                <Download className="h-3.5 w-3.5" />
                <span>导入订单</span>
              </BoardButton>
              {home.orders.length > 0 && (
                <BoardButton
                  size="xs"
                  subtle
                  onClick={() => store.setSection("orders")}
                >
                  <span>全部订单</span>
                  <ArrowRight className="h-3 w-3" />
                </BoardButton>
              )}
            </div>
          </div>

          {home.orders.length === 0 ? (
            <div
              style={{ boxShadow: "var(--shadow-panel)" }}
              className="rounded-[14px] bg-[var(--bg-surface)] border border-[var(--hairline)] px-6 py-7 flex flex-wrap items-center justify-between gap-4"
            >
              <div className="flex items-center gap-3.5">
                <div className="h-11 w-11 rounded-[12px] bg-[var(--accent-soft)] text-[var(--accent)] flex items-center justify-center shrink-0">
                  <ClipboardList className="h-5 w-5" />
                </div>
                <div>
                  <div className="text-[13.5px] font-semibold">暂无在制订单</div>
                  <div className="text-[12px] text-[var(--text-secondary)] mt-0.5">
                    支持导入 Excel / CSV 采购单，自动解析明细并追踪制作与出货
                  </div>
                </div>
              </div>
              <div className="flex items-center gap-2">
                <BoardButton
                  size="sm"
                  onClick={() => store.setOrderDialog({ kind: "header", order: null })}
                >
                  手动新建
                </BoardButton>
                <BoardButton
                  primary
                  size="sm"
                  onClick={() => store.setOrderDialog({ kind: "upload" })}
                >
                  <Download className="h-3.5 w-3.5" />
                  <span>导入采购单</span>
                </BoardButton>
              </div>
            </div>
          ) : (
            <>
              <div
                className={`grid grid-cols-1 md:grid-cols-2 ${
                  visibleOrders.length >= 3 ? "xl:grid-cols-3" : ""
                } gap-3`}
              >
                {visibleOrders.map((summary) => (
                  <OrderSummaryCard
                    key={summary.order.id}
                    summary={summary}
                    onOpen={() => store.selectOrder(summary.order.id)}
                    onProduce={() =>
                      store.setOrderDialog({ kind: "bulk", order: summary.order })
                    }
                    onShip={() =>
                      store.setOrderDialog({ kind: "shipmentImport", order: summary.order })
                    }
                    onCompleteLinked={() => void store.completeLinkedCards(summary.order.id)}
                    onArchive={() => void store.archiveOrder(summary.order, false)}
                  />
                ))}
              </div>

              {home.orders.length > 6 && (
                <div className="flex justify-center pt-0.5">
                  <button
                    type="button"
                    onClick={() => setOrdersExpanded((v) => !v)}
                    className="inline-flex items-center gap-1 rounded-full bg-[var(--bg-surface)] border border-[var(--hairline)] hover:border-[var(--hairline-strong)] px-3.5 py-1 text-[12px] font-medium text-[var(--text-secondary)] hover:text-[var(--text-primary)] cursor-pointer transition-colors"
                  >
                    <span>
                      {ordersExpanded
                        ? "收起"
                        : `展开全部 ${home.orders.length} 笔`}
                    </span>
                    <ChevronDown
                      className={`h-3.5 w-3.5 transition-transform ${
                        ordersExpanded ? "rotate-180" : ""
                      }`}
                    />
                  </button>
                </div>
              )}
            </>
          )}
        </section>

        {/* 6. Secondary Split: Recent Activity + Pending Checklists */}
        <section className="grid grid-cols-1 lg:grid-cols-2 gap-4 items-start">
          {/* Recent Activity Feed */}
          <div
            style={{ boxShadow: "var(--shadow-panel)" }}
            className="rounded-[14px] bg-[var(--bg-surface)] border border-[var(--hairline)] flex flex-col overflow-hidden"
          >
            <div className="px-4 py-3 border-b border-[var(--hairline)] flex items-center justify-between gap-2">
              <div className="flex items-center gap-2">
                <Clock className="h-4 w-4 text-[var(--text-secondary)]" />
                <h2 className="text-[14px] font-semibold">近期动态</h2>
              </div>
              <span className="text-[11px] text-[var(--text-tertiary)]">
                制作 · 出货 · 完成
              </span>
            </div>

            <div className="p-2.5 flex-1 flex flex-col">
              {home.activities.length === 0 ? (
                <div className="flex-1 min-h-[168px] flex flex-col items-center justify-center text-center px-4 gap-1.5 text-[var(--text-secondary)]">
                  <Sparkles className="h-5 w-5 text-[var(--text-tertiary)]" />
                  <span className="text-[12.5px] font-medium">暂无动态</span>
                  <span className="text-[11.5px] text-[var(--text-tertiary)]">
                    产量录入、出货批次与完成记录将汇总于此
                  </span>
                </div>
              ) : (
                <div className="flex flex-col gap-0.5">
                  {visibleActivities.map((act) => (
                    <ActivityRow
                      key={act.id}
                      item={act}
                      now={now}
                      onClick={() => handleOpenActivity(act)}
                    />
                  ))}
                  {home.activities.length > 7 && (
                    <button
                      type="button"
                      onClick={() => setActivitiesExpanded((v) => !v)}
                      className="mt-1 py-1.5 text-[11.5px] font-medium text-[var(--text-secondary)] hover:text-[var(--text-primary)] hover:bg-[var(--bg-surface-hover)] rounded-[8px] cursor-pointer transition-colors"
                    >
                      {activitiesExpanded
                        ? "收起"
                        : `展开全部（共 ${home.activities.length} 条）`}
                    </button>
                  )}
                </div>
              )}
            </div>
          </div>

          {/* Pending Checklists Aggregation */}
          <div
            style={{ boxShadow: "var(--shadow-panel)" }}
            className="rounded-[14px] bg-[var(--bg-surface)] border border-[var(--hairline)] flex flex-col overflow-hidden"
          >
            <div className="px-4 py-3 border-b border-[var(--hairline)] flex items-center justify-between gap-2">
              <div className="flex items-center gap-2">
                <ListChecks className="h-4 w-4 text-[var(--text-secondary)]" />
                <h2 className="text-[14px] font-semibold">跟进清单</h2>
              </div>
              <span className="text-[11.5px] tabular-nums text-[var(--text-secondary)]">
                <AnimatedNumber value={home.checklists.reduce((sum, g) => sum + g.unchecked.length, 0)} /> 项未完成
              </span>
            </div>

            <div className="p-3 flex-1 flex flex-col gap-2.5">
              {home.checklists.length === 0 ? (
                <div className="flex-1 min-h-[168px] flex flex-col items-center justify-center text-center px-4 gap-1.5 text-[var(--text-secondary)]">
                  <CheckCircle2 className="h-5 w-5 text-emerald-500/80" />
                  <span className="text-[12.5px] font-medium">清单已清零</span>
                  <span className="text-[11.5px] text-[var(--text-tertiary)]">
                    卡片中未完成的跟进事项将汇总于此
                  </span>
                </div>
              ) : (
                <>
                  {visibleChecklists.map((group) => (
                    <ChecklistGroupCard
                      key={group.card.id}
                      group={group}
                      onOpenCard={() => store.setEditorCard(group.card)}
                      onToggle={(item) => void handleToggleChecklist(group.card, item)}
                    />
                  ))}
                  {home.checklists.length > 5 && (
                    <button
                      type="button"
                      onClick={() => setChecklistsExpanded((v) => !v)}
                      className="py-1.5 text-[11.5px] font-medium text-[var(--text-secondary)] hover:text-[var(--text-primary)] hover:bg-[var(--bg-surface-hover)] rounded-[8px] cursor-pointer transition-colors"
                    >
                      {checklistsExpanded
                        ? "收起"
                        : `展开全部 ${home.checklists.length} 组`}
                    </button>
                  )}
                </>
              )}
            </div>
          </div>
        </section>
      </div>
    </div>
  );
}

/* -------------------------------------------------------------------------- */
/* Sub-components                                                             */
/* -------------------------------------------------------------------------- */

function BoardKindIcon({
  kind,
  className = "h-4 w-4",
}: {
  kind: Board["kind"];
  className?: string;
}) {
  if (kind === "sample") return <FlaskConical className={className} />;
  if (kind === "production") return <Factory className={className} />;
  return <LayoutGrid className={className} />;
}

function boardKindMeta(kind: Board["kind"]) {
  if (kind === "sample") {
    return {
      label: "样品",
      iconCls: "bg-purple-500/12 text-purple-500",
    };
  }
  if (kind === "production") {
    return {
      label: "量产",
      iconCls: "bg-blue-500/12 text-blue-500",
    };
  }
  return {
    label: "自定义",
    iconCls: "bg-slate-500/12 text-slate-500 dark:text-slate-300",
  };
}

function KpiCard({
  label,
  hint,
  icon,
  iconTone,
  onClick,
  children,
}: {
  label: string;
  hint?: string;
  icon: React.ReactNode;
  iconTone: "red" | "orange" | "blue" | "green" | "neutral";
  onClick?: () => void;
  children: React.ReactNode;
}) {
  const toneCls: Record<typeof iconTone, string> = {
    red: "bg-red-500/12 text-red-500",
    orange: "bg-orange-500/12 text-orange-500",
    blue: "bg-blue-500/12 text-blue-500",
    green: "bg-emerald-500/12 text-emerald-600 dark:text-emerald-400",
    neutral: "bg-[var(--bg-surface-subtle)] text-[var(--text-secondary)]",
  };

  return (
    <div
      role={onClick ? "button" : undefined}
      tabIndex={onClick ? 0 : undefined}
      onClick={onClick}
      onKeyDown={(e) => {
        if (onClick && (e.key === "Enter" || e.key === " ")) {
          e.preventDefault();
          onClick();
        }
      }}
      style={{ boxShadow: "var(--shadow-panel)" }}
      className={`min-h-[112px] rounded-[14px] bg-[var(--bg-surface)] border border-[var(--hairline)] p-4 flex flex-col justify-between gap-2.5 transition-all ${
        onClick
          ? "cursor-pointer hover:border-[var(--hairline-strong)] hover:-translate-y-[1px]"
          : ""
      }`}
    >
      <div className="flex items-center justify-between gap-2">
        <div className="flex items-center gap-2 min-w-0">
          <span
            className={`h-7 w-7 rounded-[8px] flex items-center justify-center shrink-0 ${toneCls[iconTone]}`}
          >
            {icon}
          </span>
          <span className="text-[12.5px] font-medium text-[var(--text-secondary)] truncate">
            {label}
          </span>
        </div>
        {hint && (
          <span className="text-[11px] text-[var(--text-tertiary)] truncate shrink-0">
            {hint}
          </span>
        )}
      </div>
      <div className="flex flex-col gap-2">{children}</div>
    </div>
  );
}

function AttentionCardTile({
  item,
  onEdit,
  onOpenBoard,
  onMoveStage,
  onArchive,
}: {
  item: AttentionCardItem;
  onEdit: () => void;
  onOpenBoard: () => void;
  onMoveStage: (stage: Stage) => void;
  onArchive: () => void;
}) {
  const { card, board, stage, stageTint, boardStages, days } = item;
  const [ctxPoint, setCtxPoint] = useState<{ x: number; y: number } | null>(null);

  const prio = priorityInfo(card.priority);
  const doneItems = card.items.filter((i) => i.done).length;
  const totalItems = card.items.length;

  const nextStage = useMemo(() => {
    const idx = boardStages.findIndex((s) => s.id === stage.id);
    if (idx >= 0 && idx + 1 < boardStages.length) return boardStages[idx + 1];
    return boardStages.find((s) => s.done && s.id !== stage.id);
  }, [boardStages, stage.id]);

  const accentStrip =
    days !== null && days < 0
      ? "#ef4444"
      : days !== null && days <= 2
      ? "#ef4444"
      : days !== null && days <= 5
      ? "#f97316"
      : card.priority === "urgent"
      ? "#ef4444"
      : card.priority === "high"
      ? "#f97316"
      : stageTint;

  const renderMenu = (close: () => void) => (
    <>
      <PanelRow
        title="编辑卡片"
        icon={<Pencil className="h-3.5 w-3.5" />}
        onClick={() => {
          close();
          onEdit();
        }}
      />
      <PanelRow
        title={`前往「${board.name}」`}
        icon={<ArrowRight className="h-3.5 w-3.5" />}
        onClick={() => {
          close();
          onOpenBoard();
        }}
      />
      {boardStages.length > 1 && (
        <>
          <div className="h-[1px] bg-[var(--hairline)] my-0.5" />
          <div className="px-2 py-1 text-[10.5px] text-[var(--text-secondary)]">移动到阶段</div>
          {boardStages.map((st, idx) => (
            <PanelRow
              key={st.id}
              title={st.name}
              dot={stageColor(st, idx)}
              selected={st.id === stage.id}
              disabled={st.id === stage.id}
              onClick={() => {
                close();
                onMoveStage(st);
              }}
            />
          ))}
        </>
      )}
      <div className="h-[1px] bg-[var(--hairline)] my-0.5" />
      <PanelRow
        title="归档卡片"
        icon={<Archive className="h-3.5 w-3.5" />}
        tint="#f97316"
        onClick={() => {
          close();
          onArchive();
        }}
      />
    </>
  );

  return (
    <>
      <div
        onClick={onEdit}
        onContextMenu={(e) => {
          e.preventDefault();
          setCtxPoint({ x: e.clientX, y: e.clientY });
        }}
        className="group relative rounded-[11px] bg-[var(--bg-window)]/70 dark:bg-white/[0.028] border border-[var(--hairline)] hover:border-[var(--hairline-strong)] hover:bg-[var(--bg-surface)] pl-3.5 pr-3 py-2.5 flex flex-col gap-2 cursor-pointer transition-all overflow-hidden"
      >
        <span
          className="absolute left-0 top-2 bottom-2 w-[3px] rounded-r-full"
          style={{ background: accentStrip }}
        />

        {/* Top Meta Row */}
        <div className="flex items-center gap-1.5 min-w-0">
          <span className="inline-flex items-center gap-1 rounded-[6px] bg-[var(--bg-surface-subtle)] px-1.5 py-[2px] text-[11px] font-medium text-[var(--text-secondary)] max-w-[170px]">
            <span
              className="h-1.5 w-1.5 rounded-full shrink-0"
              style={{ background: stageTint }}
            />
            <span className="truncate">
              {board.name} · {stage.name}
            </span>
          </span>

          {(card.priority === "urgent" || card.priority === "high") && (
            <span
              className="inline-flex items-center rounded-[5px] px-1.5 py-[2px] text-[10.5px] font-semibold shrink-0"
              style={{
                color: prio.color,
                background: `${prio.color}1c`,
              }}
            >
              {prio.label}
            </span>
          )}

          <div className="flex-1" />

          {card.due && <CardDueLabel date={card.due} />}
        </div>

        {/* Title & Client/Brand */}
        <div className="min-w-0">
          <div className="text-[13.5px] font-semibold truncate leading-snug">
            {card.title}
          </div>
          {(card.client || card.brand || card.tags.length > 0) && (
            <div className="flex items-center gap-1.5 flex-wrap mt-1 text-[11.5px] text-[var(--text-secondary)]">
              {card.client && <span className="truncate max-w-[120px]">{card.client}</span>}
              {card.client && card.brand && (
                <span className="text-[var(--text-tertiary)]">/</span>
              )}
              {card.brand && <span className="truncate max-w-[120px]">{card.brand}</span>}
              {card.tags.slice(0, 2).map((t) => (
                <span
                  key={t}
                  className="rounded-full bg-[var(--bg-surface-subtle)] px-1.5 py-[1px] text-[10.5px] text-[var(--text-secondary)]"
                >
                  #{t}
                </span>
              ))}
            </div>
          )}
        </div>

        {/* Bottom Meta & Quick Actions */}
        <div
          className="mt-auto flex items-center gap-2 pt-1"
          onClick={(e) => e.stopPropagation()}
        >
          {totalItems > 0 && (
            <span className="inline-flex items-center gap-1 text-[11px] tabular-nums text-[var(--text-secondary)]">
              <ListChecks className="h-3 w-3" />
              <span>
                {doneItems}/{totalItems}
              </span>
            </span>
          )}
          {card.files.length > 0 && (
            <span className="inline-flex items-center gap-1 text-[11px] tabular-nums text-[var(--text-secondary)]">
              <Paperclip className="h-3 w-3" />
              <span>{card.files.length}</span>
            </span>
          )}

          <div className="flex-1" />

          {nextStage && (
            <button
              type="button"
              onClick={() => onMoveStage(nextStage)}
              title={`移至「${nextStage.name}」`}
              className={`inline-flex items-center gap-1 rounded-[6px] px-2 py-0.5 text-[11px] font-medium transition-colors cursor-pointer ${
                nextStage.done
                  ? "bg-emerald-500/12 text-emerald-600 dark:text-emerald-400 hover:bg-emerald-500/20"
                  : "bg-[var(--bg-surface-subtle)] text-[var(--text-secondary)] hover:text-[var(--text-primary)] hover:bg-[var(--bg-surface-hover)]"
              }`}
            >
              {nextStage.done ? (
                <Check className="h-3 w-3" />
              ) : (
                <ArrowRight className="h-3 w-3" />
              )}
              <span>{nextStage.done ? "完成" : nextStage.name}</span>
            </button>
          )}

          <BoardDropdown
            ariaLabel="卡片更多操作"
            title="卡片更多操作"
            width={176}
            align="right"
            trigger={
              <span className="h-6 w-6 flex items-center justify-center rounded-[6px] text-[var(--text-secondary)] hover:text-[var(--text-primary)] hover:bg-[var(--bg-surface-hover)]">
                <MoreHorizontal className="h-3.5 w-3.5" />
              </span>
            }
          >
            {renderMenu}
          </BoardDropdown>
        </div>
      </div>

      <FloatingContextMenu point={ctxPoint} width={176} onClose={() => setCtxPoint(null)}>
        {renderMenu}
      </FloatingContextMenu>
    </>
  );
}

function AttentionOrderTile({
  item,
  onOpen,
  onProduce,
  onShip,
}: {
  item: AttentionOrderItem;
  onOpen: () => void;
  onProduce: () => void;
  onShip: () => void;
}) {
  const { order, metrics, effectiveDue, days } = item;
  const prodPct = metrics.total > 0 ? Math.min(100, (metrics.produced / metrics.total) * 100) : 0;
  const shipPct = metrics.total > 0 ? Math.min(100, (metrics.shipped / metrics.total) * 100) : 0;
  const isOverdue = metrics.overdue || (effectiveDue !== null && effectiveDue.days < 0);
  const shipBarColor = isOverdue ? "#ef4444" : "#22c55e";
  const accentStrip = days !== null && days <= 2 ? "#ef4444" : "#f97316";

  return (
    <div
      onClick={onOpen}
      className="group relative rounded-[11px] bg-[var(--bg-window)]/70 dark:bg-white/[0.028] border border-[var(--hairline)] hover:border-[var(--hairline-strong)] hover:bg-[var(--bg-surface)] pl-3.5 pr-3 py-2.5 flex flex-col gap-2 cursor-pointer transition-all overflow-hidden"
    >
      <span
        className="absolute left-0 top-2 bottom-2 w-[3px] rounded-r-full"
        style={{ background: accentStrip }}
      />

      {/* Top Meta Row */}
      <div className="flex items-center gap-1.5 min-w-0">
        <span className="inline-flex items-center gap-1 rounded-[6px] bg-blue-500/10 text-blue-500 px-1.5 py-[2px] text-[11px] font-medium shrink-0">
          <ClipboardList className="h-3 w-3" />
          <span>量产订单</span>
        </span>
        <div className="flex-1" />
        {effectiveDue && <DueBadge date={effectiveDue.due} />}
      </div>

      {/* PO & Client */}
      <div className="flex items-baseline justify-between gap-2 min-w-0">
        <span className="text-[13.5px] font-bold tabular-nums truncate">{order.po}</span>
        {(order.client || order.brand) && (
          <span className="text-[11.5px] text-[var(--text-secondary)] truncate">
            {[order.client, order.brand].filter(Boolean).join(" / ")}
          </span>
        )}
      </div>

      {/* Compact Dual Progress Bars */}
      <div className="grid grid-cols-2 gap-2.5">
        <div className="flex flex-col gap-1">
          <div className="flex items-center justify-between text-[11px] tabular-nums">
            <span className="text-[var(--text-secondary)]">制作</span>
            <span className="font-semibold text-blue-500">
              {orderPercent(metrics.produced, metrics.total)}
            </span>
          </div>
          <div className="h-[5px] rounded-full bg-[var(--bg-surface-subtle)] overflow-hidden">
            <div
              className="h-full rounded-full bg-blue-500 transition-all"
              style={{ width: `${prodPct}%` }}
            />
          </div>
        </div>
        <div className="flex flex-col gap-1">
          <div className="flex items-center justify-between text-[11px] tabular-nums">
            <span className="text-[var(--text-secondary)]">出货</span>
            <span
              className="font-semibold"
              style={{ color: metrics.shipped > 0 ? shipBarColor : "var(--text-secondary)" }}
            >
              {orderPercent(metrics.shipped, metrics.total)}
            </span>
          </div>
          <div className="h-[5px] rounded-full bg-[var(--bg-surface-subtle)] overflow-hidden">
            <div
              className="h-full rounded-full transition-all"
              style={{
                width: `${shipPct}%`,
                background: shipBarColor,
              }}
            />
          </div>
        </div>
      </div>

      {/* Bottom Stock & Quick Actions */}
      <div
        className="mt-auto flex items-center gap-1.5 pt-1"
        onClick={(e) => e.stopPropagation()}
      >
        {metrics.stock > 0 ? (
          <Badge tone="orange">在库 {formatQty(metrics.stock)}</Badge>
        ) : (
          <span className="text-[11px] text-[var(--text-secondary)] tabular-nums">
            {order.items.length} 项明细
          </span>
        )}
        <div className="flex-1" />
        <BoardButton size="xs" onClick={onProduce}>
          录产量
        </BoardButton>
        <BoardButton size="xs" onClick={onShip}>
          出货
        </BoardButton>
      </div>
    </div>
  );
}

function BoardSummaryCard({
  summary,
  isDefault,
  onOpen,
  onQuickAdd,
}: {
  summary: BoardOverviewSummary;
  isDefault: boolean;
  onOpen: () => void;
  onQuickAdd: () => void;
}) {
  const { board, stages, activeIncomplete, totalActive, overdueCount, urgentCount, completedLast7Days } =
    summary;
  const meta = boardKindMeta(board.kind);

  return (
    <div
      onClick={onOpen}
      style={{ boxShadow: "var(--shadow-panel)" }}
      className="group rounded-[14px] bg-[var(--bg-surface)] border border-[var(--hairline)] hover:border-[var(--hairline-strong)] hover:-translate-y-[1px] p-4 flex flex-col gap-3 cursor-pointer transition-all"
    >
      {/* Header */}
      <div className="flex items-start justify-between gap-2">
        <div className="flex items-center gap-2.5 min-w-0">
          <div
            className={`h-8 w-8 rounded-[9px] flex items-center justify-center shrink-0 ${meta.iconCls}`}
          >
            <BoardKindIcon kind={board.kind} className="h-4 w-4" />
          </div>
          <div className="min-w-0">
            <div className="flex items-center gap-1.5">
              <h3 className="text-[14px] font-semibold truncate">{board.name}</h3>
              {isDefault && (
                <Star
                  className="h-3 w-3 text-amber-500 fill-amber-500 shrink-0"
                  aria-label="默认看板"
                />
              )}
            </div>
            <div className="flex items-center gap-1.5 text-[11px] text-[var(--text-secondary)] mt-0.5">
              <span>{meta.label}</span>
              <span>·</span>
              <span className="tabular-nums">{activeIncomplete} 张在途</span>
            </div>
          </div>
        </div>

        <div className="flex items-center gap-1 shrink-0" onClick={(e) => e.stopPropagation()}>
          <BoardTooltip content={`在「${board.name}」新建卡片`}>
            <button
              type="button"
              onClick={onQuickAdd}
              aria-label={`在「${board.name}」新建卡片`}
              className="h-7 w-7 rounded-[7px] flex items-center justify-center text-[var(--text-secondary)] hover:text-[var(--accent)] hover:bg-[var(--accent-soft)] opacity-70 group-hover:opacity-100 cursor-pointer transition-all"
            >
              <Plus className="h-3.5 w-3.5" />
            </button>
          </BoardTooltip>
        </div>
      </div>

      {/* Stage Distribution Bar */}
      <div className="flex flex-col gap-2">
        <div className="h-[7px] w-full rounded-full bg-[var(--bg-surface-subtle)] overflow-hidden flex gap-[2px]">
          {totalActive > 0 ? (
            stages
              .filter((s) => s.count > 0)
              .map((s) => (
                <BoardTooltip key={s.stage.id} content={`${s.stage.name}：${s.count} 张`}>
                  <div
                    className="h-full first:rounded-l-full last:rounded-r-full transition-all duration-300"
                    style={{
                      width: `${(s.count / totalActive) * 100}%`,
                      background: s.color,
                    }}
                  />
                </BoardTooltip>
              ))
          ) : (
            <div className="h-full w-full bg-transparent" />
          )}
        </div>

        {/* Stage Pills */}
        <div className="flex flex-wrap gap-1.5">
          {stages.map((s) => (
            <span
              key={s.stage.id}
              className={`inline-flex items-center gap-1 rounded-[6px] px-2 py-0.5 text-[11px] tabular-nums ${
                s.count > 0
                  ? "bg-[var(--bg-surface-subtle)] text-[var(--text-primary)] font-medium"
                  : "bg-transparent text-[var(--text-tertiary)]"
              }`}
            >
              <span
                className="h-1.5 w-1.5 rounded-full shrink-0"
                style={{ background: s.color, opacity: s.count > 0 ? 1 : 0.45 }}
              />
              <span>{s.stage.name}</span>
              <span className="text-[var(--text-secondary)]">{s.count}</span>
            </span>
          ))}
        </div>
      </div>

      {/* Footer */}
      <div className="mt-auto pt-2.5 border-t border-[var(--hairline)] flex items-center justify-between gap-2 text-[11.5px]">
        <div className="flex items-center gap-2 tabular-nums">
          {overdueCount > 0 ? (
            <span className="text-red-500 font-semibold">逾期 {overdueCount}</span>
          ) : urgentCount > 0 ? (
            <span className="text-orange-500 font-medium">高优先级 {urgentCount}</span>
          ) : (
            <span className="text-[var(--text-secondary)]">无逾期</span>
          )}
          <span className="text-[var(--text-tertiary)]">·</span>
          <span className="text-[var(--text-secondary)]">近 7 天完成 {completedLast7Days}</span>
        </div>

        <span className="inline-flex items-center gap-1 text-[var(--text-secondary)] group-hover:text-[var(--accent)] font-medium transition-colors">
          <span>进入</span>
          <ArrowRight className="h-3 w-3 group-hover:translate-x-0.5 transition-transform" />
        </span>
      </div>
    </div>
  );
}

function OrderSummaryCard({
  summary,
  onOpen,
  onProduce,
  onShip,
  onCompleteLinked,
  onArchive,
}: {
  summary: HomeOrderSummary;
  onOpen: () => void;
  onProduce: () => void;
  onShip: () => void;
  onCompleteLinked: () => void;
  onArchive: () => void;
}) {
  const { order, metrics, effectiveDue, pendingLinkedCount } = summary;
  const prodPct = metrics.total > 0 ? Math.min(100, (metrics.produced / metrics.total) * 100) : 0;
  const shipPct = metrics.total > 0 ? Math.min(100, (metrics.shipped / metrics.total) * 100) : 0;
  const isOverdue = metrics.overdue || (effectiveDue !== null && effectiveDue.days < 0);
  const shipColor = isOverdue ? "#ef4444" : "#22c55e";
  const ringLabelColor =
    metrics.shipped > 0 ? shipColor : isOverdue ? "#ef4444" : "var(--text-secondary)";

  return (
    <div
      style={{ boxShadow: "var(--shadow-panel)" }}
      className="group rounded-[14px] bg-[var(--bg-surface)] border border-[var(--hairline)] hover:border-[var(--hairline-strong)] p-4 flex flex-col gap-3 transition-all"
    >
      {/* Header */}
      <div onClick={onOpen} className="flex items-start justify-between gap-2 cursor-pointer">
        <div className="min-w-0 flex-1">
          <div className="text-[14px] font-bold tabular-nums truncate group-hover:text-[var(--accent)] transition-colors">
            {order.po}
          </div>
          <div className="text-[11.5px] text-[var(--text-secondary)] truncate mt-0.5">
            {[order.client, order.brand].filter(Boolean).join(" · ") || "未指定客户"}
          </div>
        </div>
        <div className="shrink-0">
          {metrics.isFullyShipped ? (
            <Badge tone="green">已出齐</Badge>
          ) : effectiveDue ? (
            <DueBadge date={effectiveDue.due} />
          ) : (
            <Badge tone="secondary">未设交期</Badge>
          )}
        </div>
      </div>

      {/* Ring + Dual Progress */}
      <div onClick={onOpen} className="flex items-center gap-3.5 cursor-pointer">
        <div className="relative h-[52px] w-[52px] flex items-center justify-center shrink-0">
          <OrderRing
            value={metrics.shipped}
            total={metrics.total}
            stock={metrics.stock}
            color={shipColor}
            size={52}
            strokeWidth={5.5}
          />
          <span
            className="absolute text-[11px] font-bold tabular-nums"
            style={{ color: ringLabelColor }}
          >
            {orderPercent(metrics.shipped, metrics.total)}
          </span>
        </div>

        <div className="flex-1 min-w-0 flex flex-col gap-2">
          <div className="flex flex-col gap-1">
            <div className="flex items-center justify-between text-[11.5px] tabular-nums">
              <span className="text-[var(--text-secondary)]">制作</span>
              <span>
                <strong className="text-blue-500">{formatQty(metrics.produced)}</strong>
                <span className="text-[var(--text-tertiary)]">
                  {" "}
                  / {formatQty(metrics.total)}
                </span>
              </span>
            </div>
            <div className="h-[5px] rounded-full bg-[var(--bg-surface-subtle)] overflow-hidden">
              <div
                className="h-full rounded-full bg-blue-500 transition-all"
                style={{ width: `${prodPct}%` }}
              />
            </div>
          </div>

          <div className="flex flex-col gap-1">
            <div className="flex items-center justify-between text-[11.5px] tabular-nums">
              <span className="text-[var(--text-secondary)]">出货</span>
              <span>
                <strong style={{ color: ringLabelColor }}>{formatQty(metrics.shipped)}</strong>
                <span className="text-[var(--text-tertiary)]">
                  {" "}
                  / {formatQty(metrics.total)}
                </span>
              </span>
            </div>
            <div className="h-[5px] rounded-full bg-[var(--bg-surface-subtle)] overflow-hidden">
              <div
                className="h-full rounded-full transition-all"
                style={{ width: `${shipPct}%`, background: shipColor }}
              />
            </div>
          </div>
        </div>
      </div>

      {/* Meta Badges Row */}
      <div className="flex items-center gap-1.5 flex-wrap">
        {metrics.stock > 0 && (
          <Badge tone="orange">在库 {formatQty(metrics.stock)}</Badge>
        )}
        <Badge tone="secondary">{order.items.length} 项明细</Badge>
        {order.links.length > 0 && (
          <span className="inline-flex items-center gap-1 rounded-full bg-[var(--bg-surface-subtle)] px-2 py-[3px] text-[11px] text-[var(--text-secondary)]">
            <Link2 className="h-3 w-3" />
            <span>关联 {order.links.length} 张</span>
          </span>
        )}
      </div>

      {/* Footer Actions */}
      <div className="mt-auto pt-2.5 border-t border-[var(--hairline)] flex items-center gap-1.5">
        {metrics.isFullyShipped && pendingLinkedCount > 0 ? (
          <BoardButton size="xs" primary onClick={onCompleteLinked}>
            <Check className="h-3 w-3" />
            <span>完成关联（{pendingLinkedCount}）</span>
          </BoardButton>
        ) : metrics.isFullyShipped ? (
          <BoardButton size="xs" onClick={onArchive}>
            <Archive className="h-3 w-3" />
            <span>归档本单</span>
          </BoardButton>
        ) : (
          <>
            <BoardButton size="xs" onClick={onProduce}>
              录产量
            </BoardButton>
            <BoardButton size="xs" onClick={onShip}>
              出货
            </BoardButton>
          </>
        )}
        <div className="flex-1" />
        <button
          type="button"
          onClick={onOpen}
          className="inline-flex items-center gap-1 text-[12px] font-medium text-[var(--text-secondary)] hover:text-[var(--accent)] cursor-pointer transition-colors"
        >
          <span>详情</span>
          <ArrowRight className="h-3 w-3" />
        </button>
      </div>
    </div>
  );
}

function ActivityRow({
  item,
  now,
  onClick,
}: {
  item: RecentActivityItem;
  now: Date;
  onClick: () => void;
}) {
  const iconSpec =
    item.kind === "produce"
      ? {
          icon: <Factory className="h-3.5 w-3.5" />,
          cls: "bg-blue-500/12 text-blue-500",
          badgeTone: "blue" as const,
        }
      : item.kind === "ship"
      ? {
          icon: <Truck className="h-3.5 w-3.5" />,
          cls: "bg-emerald-500/12 text-emerald-600 dark:text-emerald-400",
          badgeTone: "green" as const,
        }
      : {
          icon: <CheckCircle2 className="h-3.5 w-3.5" />,
          cls: "bg-emerald-500/12 text-emerald-600 dark:text-emerald-400",
          badgeTone: "green" as const,
        };

  return (
    <button
      type="button"
      onClick={onClick}
      className="flex w-full items-center gap-2.5 rounded-[9px] px-2.5 py-2 text-left hover:bg-[var(--bg-surface-hover)] transition-colors cursor-pointer"
    >
      <span
        className={`h-7 w-7 rounded-[8px] flex items-center justify-center shrink-0 ${iconSpec.cls}`}
      >
        {iconSpec.icon}
      </span>
      <div className="min-w-0 flex-1">
        <div className="text-[12.5px] font-medium truncate">{item.title}</div>
        <div className="text-[11px] text-[var(--text-secondary)] truncate mt-0.5">
          {item.subtitle}
        </div>
      </div>
      <div className="flex flex-col items-end gap-0.5 shrink-0">
        <Badge tone={iconSpec.badgeTone}>{item.badge}</Badge>
        <span className="text-[10.5px] tabular-nums text-[var(--text-tertiary)]">
          {formatActivityTime(item.isoTime, now)}
        </span>
      </div>
    </button>
  );
}

function ChecklistGroupCard({
  group,
  onOpenCard,
  onToggle,
}: {
  group: PendingChecklistGroup;
  onOpenCard: () => void;
  onToggle: (item: CheckItem) => void;
}) {
  const { card, board, stageTint, unchecked, doneCount, totalCount } = group;
  const visibleItems = unchecked.slice(0, 4);
  const moreCount = unchecked.length - visibleItems.length;

  return (
    <div className="rounded-[10px] bg-[var(--bg-window)]/65 dark:bg-white/[0.025] border border-[var(--hairline)] hover:border-[var(--hairline-strong)] transition-colors p-2.5 flex flex-col gap-1.5">
      <button
        type="button"
        onClick={onOpenCard}
        className="flex items-center gap-2 text-left min-w-0 group cursor-pointer"
      >
        <span
          className="h-2 w-2 rounded-full shrink-0"
          style={{ background: stageTint }}
        />
        <span className="text-[12.5px] font-semibold truncate group-hover:text-[var(--accent)] transition-colors">
          {card.title}
        </span>
        <span className="text-[11px] text-[var(--text-tertiary)] truncate shrink-0">
          {board.name}
        </span>
        <div className="flex-1" />
        {card.due && <CardDueLabel date={card.due} />}
        <span className="text-[11px] tabular-nums text-[var(--text-secondary)] shrink-0">
          {doneCount}/{totalCount}
        </span>
      </button>

      <div className="flex flex-col gap-1 pl-1">
        {visibleItems.map((it) => (
          <div
            key={it.id}
            onClick={() => onToggle(it)}
            className="flex items-start gap-2 rounded-[6px] px-1.5 py-1 hover:bg-[var(--bg-surface-hover)] cursor-pointer transition-colors"
          >
            <div className="pt-[1px]">
              <BoardCheckbox checked={it.done} onChange={() => onToggle(it)} label={it.title} />
            </div>
            <span className="text-[12px] text-[var(--text-primary)]/90 leading-snug break-words">
              {it.title}
            </span>
          </div>
        ))}
        {moreCount > 0 && (
          <button
            type="button"
            onClick={onOpenCard}
            className="self-start pl-7 text-[11px] text-[var(--accent)] hover:underline cursor-pointer"
          >
            其余 {moreCount} 项…
          </button>
        )}
      </div>
    </div>
  );
}
