import { BoardTooltip } from "../components/BoardTooltip";
import React, { useEffect, useMemo, useRef, useState } from "react";
import {
  DndContext, DragOverlay, KeyboardSensor, PointerSensor, closestCorners, pointerWithin,
  useDraggable, useDroppable, useSensor, useSensors, type CollisionDetection, type DragEndEvent,
} from "@dnd-kit/core";
import { AnimatedNumber } from "../components/AnimatedNumber";
import {
  Archive,
  ArrowRightSquare,
  ArrowUpDown,
  Building2,
  CheckCircle2,
  ChevronDown,
  ChevronRight,
  ChevronUp,
  Clock,
  Folder,
  FolderOpen,
  Link2,
  ListChecks,
  MoreHorizontal,
  Paperclip,
  Pencil,
  Plus,
  Search,
  Tag,
  Trash2,
  User,
  XCircle,
} from "lucide-react";
import { desktopAPI, type Card, type ProductionOrder, type Stage } from "../api/client";
import { useStore, type ArchiveFilters } from "../state/store";
import {
  BoardDropdown,
  DisclosureMark,
  FloatingContextMenu,
  PanelList,
  PanelRow,
} from "../components/BoardDropdown";
import { BoardDialog } from "../components/BoardDialog";
import { BoardButton, CardDueLabel, DialogInput } from "../components/Controls";
import { GoldenWillow } from "../components/GoldenWillow";
import { ProductThumbnail } from "../components/ProductComponents";
import { getCardLinkedProducts, getProductCoverImage, getVariantCoverImage } from "../utils/productHelpers";
import { useOverlayEscape } from "../utils/overlayStack";
import {
  ARCHIVE_PERIODS,
  CARD_SORTS,
  cardMatchesFilter,
  cardMatchesQuery,
  ClientBrandDirectory,
  formatCompletedDay,
  formatShortDate,
  isEarlierCompleted,
  newEmptyCard,
  orderMetrics,
  orderPercent,
  priorityInfo,
  sortCards,
  stageColor,
  UNCATEGORIZED,
  type CardSortKey,
} from "../utils/format";

const EMPTY_ORDERS: ProductionOrder[] = [];

const laneCollision: CollisionDetection = (args) => {
  const hits = pointerWithin(args);
  return hits.length ? hits : closestCorners(args);
};

export function BoardView({ searchFocusTick }: { searchFocusTick: number }) {
  const store = useStore();
  const [search, setSearch] = useState("");
  const [client, setClient] = useState("");
  const [brand, setBrand] = useState("");
  const [tag, setTag] = useState("");
  const [containerWidth, setContainerWidth] = useState(1100);
  const [drag, setDrag] = useState<{ card: Card; stage: Stage } | null>(null);
  const [now, setNow] = useState(() => new Date());

  const searchRef = useRef<HTMLInputElement>(null);
  const boardContainerRef = useRef<HTMLDivElement>(null);
  const suppressClickRef = useRef(false);
  const suppressTimerRef = useRef<number | null>(null);
  useOverlayEscape(Boolean(drag), null);
  useEffect(() => () => {
    if (suppressTimerRef.current !== null) window.clearTimeout(suppressTimerRef.current);
  }, []);
  const clearSuppressSoon = () => {
    if (suppressTimerRef.current !== null) window.clearTimeout(suppressTimerRef.current);
    suppressTimerRef.current = window.setTimeout(() => {
      suppressClickRef.current = false;
      suppressTimerRef.current = null;
    }, 150);
  };
  const shouldIgnoreCardClick = () => {
    if (!suppressClickRef.current) return false;
    suppressClickRef.current = false;
    return true;
  };
  const sensors = useSensors(
    useSensor(PointerSensor, { activationConstraint: { distance: 6 } }),
    useSensor(KeyboardSensor, {
      coordinateGetter: (event, { currentCoordinates, context }) => {
        const direction = event.code === "ArrowRight" ? 1 : event.code === "ArrowLeft" ? -1 : 0;
        if (!direction) return;
        const lanes = [...context.droppableRects.entries()].sort((a, b) => a[1].left - b[1].left);
        const index = lanes.findIndex(([id]) => id === context.over?.id);
        const from = lanes[index]?.[1];
        const to = lanes[index + direction]?.[1];
        if (from && to) return { ...currentCoordinates, x: currentCoordinates.x + to.left - from.left };
      },
    }),
  );

  // Periodic minute refresh for due countdowns
  useEffect(() => {
    const id = window.setInterval(() => setNow(new Date()), 60000);
    return () => window.clearInterval(id);
  }, []);

  // Reset filters when switching board
  useEffect(() => {
    setSearch("");
    setClient("");
    setBrand("");
    setTag("");
  }, [store.selectedBoardID]);

  // Focus search on Cmd+F
  useEffect(() => {
    if (searchFocusTick > 0) searchRef.current?.focus();
  }, [searchFocusTick]);

  // Observe container width for exact BoardLaneLayout sizing
  useEffect(() => {
    const el = boardContainerRef.current;
    if (!el) return;
    const ro = new ResizeObserver((entries) => {
      const w = entries[0]?.contentRect.width;
      if (w) setContainerWidth(w);
    });
    ro.observe(el);
    return () => ro.disconnect();
  }, []);

  const directory = useMemo(() => new ClientBrandDirectory(store.data.cards), [store.data.cards]);
  const validBrand = directory.validFilter(brand, client);
  useEffect(() => {
    if (brand !== validBrand) setBrand(validBrand);
  }, [brand, validBrand]);

  const filtered = useMemo(
    () =>
      store.activeCards.filter(
        (c) => cardMatchesFilter(c, client, validBrand, tag) && cardMatchesQuery(c, search)
      ),
    [store.activeCards, client, validBrand, tag, search]
  );

  const archivedFiltered = useMemo(
    () =>
      store.archivedCards.filter(
        (c) => cardMatchesFilter(c, client, validBrand, tag) && cardMatchesQuery(c, search)
      ),
    [store.archivedCards, client, validBrand, tag, search]
  );

  const cardsByStage = useMemo(() => {
    const m = new Map<string, Card[]>();
    for (const c of filtered) {
      const arr = m.get(c.stageID) ?? [];
      arr.push(c);
      m.set(c.stageID, arr);
    }
    return m;
  }, [filtered]);

  const historyCountByStage = useMemo(() => {
    const m = new Map<string, number>();
    for (const c of archivedFiltered) {
      m.set(c.stageID, (m.get(c.stageID) ?? 0) + 1);
    }
    return m;
  }, [archivedFiltered]);

  const linkedOrdersByCardID = useMemo(() => {
    const m = new Map<string, ProductionOrder[]>();
    for (const o of store.data.orders) {
      for (const l of o.links) {
        let arr = m.get(l.cardID);
        if (!arr) {
          arr = [];
          m.set(l.cardID, arr);
        }
        arr.push(o);
      }
    }
    return m;
  }, [store.data.orders]);

  const boardKind = store.board?.kind ?? "sample";

  const laneWidth = useMemo(() => {
    const divisor = Math.max(store.stages.length, 3);
    const gaps = 14 * (divisor - 1);
    const avail = containerWidth - 40 - gaps;
    const ideal = Math.floor(avail / divisor);
    return Math.min(420, Math.max(244, ideal));
  }, [containerWidth, store.stages.length]);

  const compact = containerWidth < 950;

  const finishDrag = ({ over }: DragEndEvent) => {
    setDrag(null);
    clearSuppressSoon();
    if (!drag || !over || over.id === drag.stage.id) return;
    const dest = store.stages.find((stage) => stage.id === over.id);
    if (!dest) return;
    const destID = dest.id;
    void store.moveOrArchiveCard(drag.card, { stageID: destID }).then((ok) => {
      if (ok && !drag.stage.done && dest.done) store.triggerFirework(destID);
    });
  };

  const openFilteredArchive = (stageID?: string) => {
    store.setArchiveDialog({ stageID, query: search, client, brand: validBrand, tag });
  };

  const activeTags = useMemo(
    () => store.activeCards.flatMap((c) => c.tags),
    [store.activeCards]
  );

  return (
    <div ref={boardContainerRef} className="flex-1 flex flex-col min-h-0 min-w-0 bg-[var(--bg-window)]">
      {/* Toolbar */}
      <div
        className={`h-[40px] shrink-0 flex items-center gap-2 ${compact ? "px-2.5" : "px-5"}`}
      >
        <FilterDropdown
          compact={compact}
          title="客户"
          icon={<User className="h-3 w-3" />}
          values={directory.clients}
          value={client}
          onChange={setClient}
        />
        <FilterDropdown
          compact={compact}
          title="品牌"
          icon={<Building2 className="h-3 w-3" />}
          values={directory.brands(client)}
          value={validBrand}
          onChange={setBrand}
        />
        <FilterDropdown
          compact={compact}
          title="标签"
          icon={<Tag className="h-3 w-3" />}
          values={activeTags}
          value={tag}
          onChange={setTag}
        />

        {search.trim() !== "" && archivedFiltered.length > 0 && (
          <button
            type="button"
            onClick={() => openFilteredArchive()}
            className="text-[12.5px] text-[var(--accent)] hover:underline whitespace-nowrap cursor-pointer"
          >
            归档匹配 {archivedFiltered.length} 张
          </button>
        )}

        <div className="flex-1 min-w-[8px]" />

        {/* Search input */}
        <div className="flex items-center gap-1.5 h-[28px] w-[190px] max-w-[210px] rounded-[7px] bg-[var(--bg-surface-subtle)] border border-[var(--hairline)] focus-within:border-[var(--accent)]/65 px-2.5">
          <Search className="h-3 w-3 text-[var(--text-secondary)] shrink-0" />
          <input
            ref={searchRef}
            value={search}
            onChange={(e) => setSearch(e.target.value)}
            placeholder="搜索卡片、客户或品牌…"
            className="w-full bg-transparent text-[12.5px] outline-none placeholder:text-[var(--text-tertiary)]"
          />
          {search && (
            <button
              type="button"
              onClick={() => setSearch("")}
              className="text-[var(--text-secondary)] hover:text-[var(--text-primary)] cursor-pointer"
            >
              <XCircle className="h-3.5 w-3.5" />
            </button>
          )}
        </div>

        <BoardTooltip content="当前看板归档库">
          <BoardButton
            size="sm"
            aria-label="归档库"
            onClick={() => store.setArchiveDialog({ query: "", client: "", brand: "", tag: "" })}
          >
            <Archive className="h-3.5 w-3.5" />
            {!compact && <span>归档库</span>}
            {store.archivedCards.length > 0 && (
              <span className="text-[11px] tabular-nums text-[var(--text-secondary)]">
                <AnimatedNumber value={store.archivedCards.length} />
              </span>
            )}
          </BoardButton>
        </BoardTooltip>

        <BoardButton
          primary
          size="sm"
          disabled={store.stages.length === 0}
          onClick={() => {
            const first = store.stages[0];
            if (first) store.setEditorCard(newEmptyCard(first.boardID, first.id));
          }}
        >
          <Plus className="h-3.5 w-3.5" />
          <span>新建卡片</span>
        </BoardButton>
      </div>

      <DndContext
        sensors={sensors}
        collisionDetection={laneCollision}
        onDragStart={({ active }) => {
          suppressClickRef.current = true;
          const card = filtered.find((c) => c.id === active.id);
          const stage = store.stages.find((st) => st.id === card?.stageID);
          if (card && stage) setDrag({ card, stage });
        }}
        onDragCancel={() => {
          setDrag(null);
          clearSuppressSoon();
        }}
        onDragEnd={finishDrag}
      >
        <div className="flex-1 min-h-0 overflow-x-auto overflow-y-hidden px-5 pt-2.5 pb-5">
          <div className="flex items-stretch gap-[14px] h-full min-w-max">
            {store.stages.map((stage, index) => (
              <StageLane
                key={stage.id}
                stage={stage}
                index={index}
                width={laneWidth}
                cards={cardsByStage.get(stage.id) ?? []}
                historyCount={historyCountByStage.get(stage.id) ?? 0}
                linkedOrdersByCardID={linkedOrdersByCardID}
                boardKind={boardKind}
                searching={search.trim() !== ""}
                now={now}
                shouldIgnoreClick={shouldIgnoreCardClick}
                onOpenHistory={() => openFilteredArchive(stage.id)}
              />
            ))}
          </div>
        </div>

        <DragOverlay zIndex={160} dropAnimation={null}>
          {drag && (
            <div className="pointer-events-none scale-[1.015] rounded-[12px] shadow-xl">
              <CardFace
                card={drag.card}
                stage={drag.stage}
                linkedOrders={linkedOrdersByCardID.get(drag.card.id) ?? EMPTY_ORDERS}
                boardKind={boardKind}
              />
            </div>
          )}
        </DragOverlay>
      </DndContext>
    </div>
  );
}

function FilterDropdown({
  compact,
  title,
  icon,
  values,
  value,
  onChange,
}: {
  compact: boolean;
  title: string;
  icon: React.ReactNode;
  values: string[];
  value: string;
  onChange: (next: string) => void;
}) {
  const items = Array.from(
    new Set([...values, value].filter((v) => v && v !== UNCATEGORIZED))
  ).sort((a, b) => a.localeCompare(b, "zh-CN"));

  const label = !value ? `全部${title}` : value === UNCATEGORIZED ? "未分类" : value;

  return (
    <BoardDropdown
      width={200}
      trigger={
        <div
          className={`flex items-center gap-1 h-[28px] ${compact ? "min-w-[80px] max-w-[116px]" : "min-w-[92px] max-w-[164px]"} rounded-[7px] px-2 text-[12.5px] ${
            value ? "bg-[var(--accent-soft)] text-[var(--accent)] font-medium" : "bg-[var(--bg-surface-subtle)]"
          }`}
        >
          <span className="shrink-0 opacity-75">{icon}</span>
          <span className="truncate flex-1 text-left">{label}</span>
          <DisclosureMark />
        </div>
      }
    >
      {(close) => (
        <PanelList>
          <PanelRow title={`全部${title}`} selected={!value} onClick={() => { onChange(""); close(); }} />
          {items.map((item) => (
            <PanelRow
              key={item}
              title={item}
              selected={value === item}
              onClick={() => { onChange(item); close(); }}
            />
          ))}
          <PanelRow
            title="未分类"
            selected={value === UNCATEGORIZED}
            onClick={() => { onChange(UNCATEGORIZED); close(); }}
          />
        </PanelList>
      )}
    </BoardDropdown>
  );
}

function StageLane({
  stage,
  index,
  width,
  cards,
  historyCount,
  linkedOrdersByCardID,
  boardKind,
  searching,
  now,
  shouldIgnoreClick,
  onOpenHistory,
}: {
  stage: Stage;
  index: number;
  width: number;
  cards: Card[];
  historyCount: number;
  linkedOrdersByCardID: Map<string, ProductionOrder[]>;
  boardKind: string;
  searching: boolean;
  now: Date;
  shouldIgnoreClick: () => boolean;
  onOpenHistory: () => void;
}) {
  const store = useStore();
  const { setNodeRef, isOver, active } = useDroppable({ id: stage.id });
  const targeted = isOver && active?.data.current?.stageID !== stage.id;
  const [earlierExpanded, setEarlierExpanded] = useState(false);
  const tint = stageColor(stage, index);
  const sortKey = (store.preferences.stageSorts?.[stage.id] as CardSortKey | undefined) ?? "created";

  const setSortKey = (next: CardSortKey) => {
    void store.updatePreferences({
      stageSorts: { ...(store.preferences.stageSorts ?? {}), [stage.id]: next },
    });
  };

  const ordered = useMemo(() => sortCards(cards, sortKey, stage.done), [cards, sortKey, stage.done]);
  const group = stage.done && !searching;
  const earlier = useMemo(() => (group ? ordered.filter((c) => isEarlierCompleted(c, now)) : []), [group, ordered, now]);
  const recent = useMemo(() => (group ? ordered.filter((c) => !isEarlierCompleted(c, now)) : ordered), [group, ordered, now]);

  const archiveDays = store.board?.archiveDays ?? 30;
  const hasRestored = cards.some((c) => Boolean(c.restoredAt));
  const firework = store.fireworkStage?.stageID === stage.id ? store.fireworkStage : null;

  return (
    <div
      ref={setNodeRef}
      style={{
        width,
        background: targeted ? `${tint}28` : `${tint}0e`,
        borderColor: targeted ? tint : "var(--hairline)",
      }}
      className="relative flex flex-col gap-3 rounded-[15px] border p-3 h-full transition-colors overflow-hidden"
    >
      {/* Lane Header */}
      <div className="flex items-center gap-2 px-1 shrink-0">
        <span className="h-[9px] w-[9px] rounded-full shrink-0" style={{ background: tint }} />
        <h3 className="text-[14px] font-semibold truncate">{stage.name}</h3>
        <span className="text-[12.5px] tabular-nums text-[var(--text-secondary)]"><AnimatedNumber value={cards.length} /></span>
        <div className="flex-1" />

        {/* Sort menu */}
        <BoardDropdown
          ariaLabel="卡片排序"
          width={208}
          align="right"
          trigger={
            <BoardTooltip content="卡片排序">
              <span
                className="h-6 w-6 flex items-center justify-center text-[var(--text-secondary)] hover:text-[var(--text-primary)]"
              >
                <ArrowUpDown className="h-3.5 w-3.5" />
              </span>
            </BoardTooltip>
          }
        >
          {(close) => (
            <>
              <div className="px-2.5 py-1 text-[11px] text-[var(--text-secondary)]">卡片排序</div>
              {CARD_SORTS.map((opt) => (
                <PanelRow
                  key={opt.value}
                  title={stage.done && opt.doneLabel ? opt.doneLabel : opt.label}
                  selected={sortKey === opt.value}
                  onClick={() => {
                    setSortKey(opt.value);
                    close();
                  }}
                />
              ))}
            </>
          )}
        </BoardDropdown>

        {/* Stage actions menu */}
        <BoardTooltip content="阶段更多操作">
          <BoardDropdown
            ariaLabel="阶段更多操作"
            width={168}
            align="right"
            trigger={
              <span
                className="h-6 w-6 flex items-center justify-center text-[var(--text-secondary)] hover:text-[var(--text-primary)]"
              >
                <MoreHorizontal className="h-3.5 w-3.5" />
              </span>
            }
          >
            {(close) => {
              const protectedDone = store.isOnlyDoneStage(stage);
              return (
                <>
                  <PanelRow
                    title="重命名"
                    icon={<Pencil className="h-3.5 w-3.5" />}
                    onClick={() => {
                      close();
                      store.setNamingDialog({ kind: "stage", boardID: stage.boardID, stage });
                    }}
                  />
                  <PanelRow
                    title="删除阶段"
                    icon={<Trash2 className="h-3.5 w-3.5" />}
                    danger
                    disabled={protectedDone}
                    onClick={() => {
                      close();
                      void store.deleteStage(stage);
                    }}
                  />
                </>
              );
            }}
          </BoardDropdown>
        </BoardTooltip>

        {!stage.done && (
          <BoardTooltip content="在此阶段新建卡片">
            <button
              type="button"
              onClick={() => store.setEditorCard(newEmptyCard(stage.boardID, stage.id))}
              aria-label="在此阶段新建卡片"
              className="h-6 w-6 flex items-center justify-center rounded-[6px] text-[var(--text-secondary)] hover:text-[var(--text-primary)] hover:bg-[var(--bg-surface-hover)] cursor-pointer"
            >
              <Plus className="h-4 w-4" />
            </button>
          </BoardTooltip>
        )}
      </div>

      {/* Done stage archive period header */}
      {stage.done && (
        <div className="flex items-center justify-between px-1 text-[12.5px] font-medium text-[var(--text-secondary)] shrink-0">
          <span>
            {searching ? "搜索结果" : hasRestored ? "近 7 天及已恢复" : "近 7 天"}
          </span>
          <BoardDropdown
            width={176}
            align="right"
            trigger={
              <span className="inline-flex items-center gap-1 px-1.5 py-0.5 text-emerald-600 dark:text-emerald-400 text-[12.5px]">
                <span>{archiveDays} 天后自动归档</span>
                <DisclosureMark />
              </span>
            }
          >
            {(close) => (
              <>
                <div className="px-2 py-1 text-[11px] text-[var(--text-secondary)]">
                  当前看板 · 完成后归档
                </div>
                {ARCHIVE_PERIODS.map((period) => (
                  <PanelRow
                    key={period}
                    title={`${period} 天`}
                    icon={<Archive className="h-3.5 w-3.5" />}
                    selected={period === archiveDays}
                    onClick={() => {
                      close();
                      void store.setArchiveDays(stage.boardID, period);
                    }}
                  />
                ))}
              </>
            )}
          </BoardDropdown>
        </div>
      )}

      {/* Cards Scroll List */}
      <div className="flex-1 min-h-0 overflow-y-auto flex flex-col gap-2.5 pr-0.5">
        {cards.length === 0 && !stage.done && (
          <button
            type="button"
            onClick={() => store.setEditorCard(newEmptyCard(stage.boardID, stage.id))}
            style={{ borderColor: `${tint}55` }}
            className="flex h-[44px] w-full items-center justify-center gap-1.5 rounded-[10px] border border-dashed text-[12.5px] text-[var(--text-secondary)] hover:bg-[var(--bg-surface-hover)] cursor-pointer transition-colors"
          >
            <Plus className="h-3.5 w-3.5" />
            <span>新建卡片</span>
          </button>
        )}

        {recent.map((card) => (
          <DraggableCard
            key={card.id}
            card={card}
            stage={stage}
            linkedOrders={linkedOrdersByCardID.get(card.id) ?? EMPTY_ORDERS}
            boardKind={boardKind}
            shouldIgnoreClick={shouldIgnoreClick}
          />
        ))}

        {stage.done && (
          <>
            <div className="rounded-[11px] bg-[var(--bg-surface)] border border-[var(--hairline)] overflow-hidden shrink-0">
              {earlier.length > 0 && (
                <>
                  <button
                    type="button"
                    onClick={() => setEarlierExpanded((v) => !v)}
                    className="flex w-full items-center gap-2 px-3 py-2.5 text-[12.5px] hover:bg-[var(--bg-surface-hover)] cursor-pointer transition-colors"
                  >
                    <Clock className="h-3.5 w-3.5 text-[var(--text-secondary)]" />
                    <span>更早完成</span>
                    <span className="flex-1" />
                    <span className="text-[var(--text-secondary)] tabular-nums">
                      <AnimatedNumber value={earlier.length} /> 张
                    </span>
                    {earlierExpanded ? (
                      <ChevronUp className="h-3.5 w-3.5 text-[var(--text-secondary)]" />
                    ) : (
                      <ChevronDown className="h-3.5 w-3.5 text-[var(--text-secondary)]" />
                    )}
                  </button>
                  <div className="h-[1px] bg-[var(--hairline)]" />
                </>
              )}
              <button
                type="button"
                onClick={onOpenHistory}
                className="flex w-full items-center gap-2 px-3 py-2.5 text-[12.5px] hover:bg-[var(--bg-surface-hover)] cursor-pointer transition-colors"
              >
                <Archive className="h-3.5 w-3.5 text-[var(--text-secondary)]" />
                <span>历史归档</span>
                <span className="flex-1" />
                <span className="text-[var(--text-secondary)] tabular-nums">
                  <AnimatedNumber value={historyCount} /> 张
                </span>
                <ChevronRight className="h-3.5 w-3.5 text-[var(--text-secondary)]" />
              </button>
            </div>

            {earlierExpanded && !searching && (
              <div className="flex flex-col gap-2.5">
                {earlier.map((card) => (
                  <DraggableCard
                    key={card.id}
                    card={card}
                    stage={stage}
                    linkedOrders={linkedOrdersByCardID.get(card.id) ?? EMPTY_ORDERS}
                    boardKind={boardKind}
                    shouldIgnoreClick={shouldIgnoreClick}
                  />
                ))}
              </div>
            )}
          </>
        )}
      </div>

      {/* GoldenWillow firework when a card lands in this Done lane */}
      {firework && <GoldenWillow start={firework.start} />}
    </div>
  );
}

function DraggableCard({
  card,
  stage,
  linkedOrders,
  boardKind,
  shouldIgnoreClick,
}: {
  card: Card;
  stage: Stage;
  linkedOrders: ProductionOrder[];
  boardKind: string;
  shouldIgnoreClick: () => boolean;
}) {
  const store = useStore();
  const [ctxPoint, setCtxPoint] = useState<{ x: number; y: number } | null>(null);
  const { setNodeRef, listeners, attributes, isDragging } = useDraggable({
    id: card.id, data: { stageID: stage.id },
  });
  const [showMoveSub, setShowMoveSub] = useState(false);

  const projectFolder = card.files.find((f) => f.project);
  const otherStages = store.stages
    .map((st, idx) => ({ st, idx }))
    .filter((x) => x.st.id !== stage.id);

  return (
    <>
      <div
        ref={setNodeRef}
        {...attributes}
        {...listeners}
        onPointerDown={(e) => {
          if (!(e.target as Element).closest("button")) listeners?.onPointerDown?.(e);
        }}
        onKeyDown={(e) => {
          if (e.target !== e.currentTarget) return;
          if (e.key === "Enter" && !isDragging) store.setEditorCard(card);
          else listeners?.onKeyDown?.(e);
        }}
        onClick={() => { if (!isDragging && !shouldIgnoreClick()) store.setEditorCard(card); }}
        onContextMenu={(e) => {
          e.preventDefault();
          setShowMoveSub(false);
          setCtxPoint({ x: e.clientX, y: e.clientY });
        }}
        style={{ opacity: isDragging ? 0 : 1 }}
        className="cursor-pointer select-none"
      >
        <CardFace card={card} stage={stage} linkedOrders={linkedOrders} boardKind={boardKind} />
      </div>

      <FloatingContextMenu point={ctxPoint} width={188} onClose={() => setCtxPoint(null)}>
        {(close) => (
          <>
            <PanelRow
              title="编辑卡片"
              icon={<Pencil className="h-3.5 w-3.5" />}
              onClick={() => {
                close();
                store.setEditorCard(card);
              }}
            />
            {otherStages.length > 0 && (
              <>
                <button
                  type="button"
                  onClick={() => setShowMoveSub((v) => !v)}
                  className={`flex w-full h-[32px] items-center gap-2 rounded-[7px] px-2.5 text-[13px] cursor-pointer ${
                    showMoveSub ? "bg-[var(--accent-soft)]" : "hover:bg-[var(--bg-surface-hover)]"
                  }`}
                >
                  <ArrowRightSquare className="h-3.5 w-3.5 shrink-0" />
                  <span className="flex-1 text-left">移动到</span>
                  <ChevronRight
                    className={`h-3 w-3 text-[var(--text-secondary)] transition-transform ${
                      showMoveSub ? "rotate-90" : ""
                    }`}
                  />
                </button>
                {showMoveSub && (
                  <div className="pl-2.5 flex flex-col gap-0.5">
                    {otherStages.map(({ st, idx }) => (
                      <PanelRow
                        key={st.id}
                        title={st.name}
                        dot={stageColor(st, idx)}
                        onClick={() => {
                          close();
                          void store.moveOrArchiveCard(card, { stageID: st.id }).then((ok) => {
                            if (ok && !stage.done && st.done) store.triggerFirework(st.id);
                          });
                        }}
                      />
                    ))}
                  </div>
                )}
              </>
            )}
            {projectFolder && (
              <PanelRow
                title="打开项目文件夹"
                icon={<FolderOpen className="h-3.5 w-3.5" />}
                onClick={() => {
                  close();
                  desktopAPI.openPath(projectFolder.path).catch((e) => store.setError(e.message));
                }}
              />
            )}
            <div className="h-[1px] bg-[var(--hairline)] my-0.5" />
            <PanelRow
              title="归档"
              icon={<Archive className="h-3.5 w-3.5" />}
              onClick={() => {
                close();
                void store.moveOrArchiveCard(card, { archived: true });
              }}
            />
            <PanelRow
              title="删除"
              icon={<Trash2 className="h-3.5 w-3.5" />}
              danger
              onClick={() => {
                close();
                void store.deleteCard(card);
              }}
            />
          </>
        )}
      </FloatingContextMenu>
    </>
  );
}

function CardFace({
  card,
  stage,
  linkedOrders,
  boardKind,
}: {
  card: Card;
  stage: Stage;
  linkedOrders: ProductionOrder[];
  boardKind: string;
}) {
  const store = useStore();
  const linkedProducts = useMemo(
    () => getCardLinkedProducts(store.data.products ?? [], card.id),
    [store.data.products, card.id]
  );
  const firstShippedID = linkedOrders.find((o) => orderMetrics(o).isFullyShipped)?.id;
  const countdown = stage.done ? undefined : card.due;
  const showChecklistInFooter = linkedOrders.length > 0 && card.items.length > 0;
  const hasFooter =
    card.linkedCardIDs.length > 0 ||
    card.files.length > 0 ||
    showChecklistInFooter ||
    Boolean(countdown) ||
    (stage.done && Boolean(card.completedAt));

  const pInfo = priorityInfo(card.priority);

  return (
    <div
      style={{ boxShadow: "var(--shadow-card)" }}
      className={`relative overflow-hidden rounded-[12px] p-3.5 bg-[var(--bg-surface)] border transition-shadow hover:shadow-md ${
        stage.done
          ? "border-emerald-500/25 bg-emerald-500/[0.035]"
          : "border-[var(--hairline)]"
      }`}
    >
      {/* Urgent left accent bar */}
      {!stage.done && card.priority === "urgent" && (
        <div className="absolute left-0 top-0 bottom-0 w-[3px] bg-red-500" />
      )}

      <div className="flex flex-col gap-2.5">
        {/* Slot 1: Header */}
        <div className="flex items-start gap-1.5">
          <div
            className={`flex-1 min-w-0 text-[14px] font-semibold leading-snug line-clamp-3 ${
              stage.done ? "text-[var(--text-primary)]/65" : "text-[var(--text-primary)]"
            }`}
          >
            {card.title}
          </div>
          {stage.done ? (
            <CheckCircle2 className="h-4 w-4 text-emerald-500 shrink-0 mt-0.5" />
          ) : card.priority !== "medium" ? (
            card.priority === "low" ? (
              <span className="rounded-[6px] bg-[var(--bg-surface-subtle)] px-1.5 py-[2px] text-[11px] text-[var(--text-secondary)] shrink-0">
                {pInfo.label}
              </span>
            ) : (
              <span
                className="inline-flex items-center gap-1 rounded-[6px] px-1.5 py-[2px] text-[11px] font-medium shrink-0"
                style={{ color: pInfo.color, background: `${pInfo.color}1e` }}
              >
                <span className="h-[5.5px] w-[5.5px] rounded-full" style={{ background: pInfo.color }} />
                {pInfo.label}
              </span>
            )
          ) : null}
        </div>

        {/* Slot 2: Client & Brand */}
        {(card.client || card.brand) && (
          <div className="flex items-center gap-1.5 text-[11.5px] min-w-0">
            {card.client && (
              <span
                title={card.client}
                className="truncate max-w-[120px] rounded-[5px] bg-[var(--bg-surface-subtle)] px-1.5 py-[2px] font-medium text-[var(--text-primary)]/80"
              >
                {card.client}
              </span>
            )}
            {card.client && card.brand && <span className="text-[var(--text-tertiary)]">·</span>}
            {card.brand && (
              <span title={card.brand} className="truncate text-[var(--text-secondary)]">
                {card.brand}
              </span>
            )}
          </div>
        )}

        {/* Slot 2.5: Linked Product / Colorway chips */}
        {linkedProducts.length > 0 && (
          <div className="flex flex-col gap-1.5">
            {linkedProducts.slice(0, 2).map(({ product, variant }) => {
              const cover = variant
                ? getVariantCoverImage(product, variant.id) ?? getProductCoverImage(product)
                : getProductCoverImage(product);
              return (
                <button
                  key={`${product.id}-${variant?.id ?? "all"}`}
                  type="button"
                  onClick={(e) => {
                    e.stopPropagation();
                    store.openProduct(product.id, variant?.id, "samples");
                  }}
                  title={`打开产品档案：${product.name}${variant ? ` · ${variant.name}` : ""}`}
                  className="flex items-center gap-2 rounded-[8px] border border-[var(--hairline)] bg-[var(--bg-window)]/75 hover:border-[var(--accent)]/60 p-1.5 text-left cursor-pointer transition-colors"
                >
                  <ProductThumbnail
                    image={cover}
                    colorHex={variant?.colorHex ?? product.variants[0]?.colorHex}
                    name={product.name}
                    className="w-8 h-6 rounded-[5px]"
                  />
                  <div className="min-w-0 flex-1">
                    <div className="text-[11.5px] font-semibold truncate leading-tight">
                      {product.name}
                    </div>
                    <div className="flex items-center gap-1 text-[10.5px] text-[var(--text-secondary)] truncate">
                      {variant ? (
                        <>
                          <span
                            className="h-2 w-2 rounded-full border border-black/20 shrink-0"
                            style={{ background: variant.colorHex }}
                          />
                          <span className="truncate">{variant.name}</span>
                        </>
                      ) : (
                        <span>整系列通用</span>
                      )}
                    </div>
                  </div>
                </button>
              );
            })}
            {linkedProducts.length > 2 && (
              <span className="text-[10.5px] text-[var(--text-secondary)] px-1">
                +{linkedProducts.length - 2} 个关联产品
              </span>
            )}
          </div>
        )}

        {/* Slot 3: Production order progress OR Checklist progress */}
        {linkedOrders.length > 0 ? (
          <div className="flex flex-col gap-2">
            {linkedOrders.map((order) => (
              <CardOrderProgressRow
                key={order.id}
                card={card}
                stage={stage}
                order={order}
                totalOrders={linkedOrders.length}
                showMoveAction={!stage.done && !card.archived && order.id === firstShippedID}
              />
            ))}
          </div>
        ) : card.items.length > 0 ? (
          <ChecklistProgressRow items={card.items} isSample={boardKind === "sample"} />
        ) : null}

        {/* Slot 4: Tags */}
        {card.tags.length > 0 && (
          <div className="text-[11.5px] text-[var(--text-secondary)] line-clamp-2">
            {card.tags.map((t) => `#${t}`).join("  ")}
          </div>
        )}

        {/* Slot 5: Footer */}
        {hasFooter && (
          <div className="pt-0.5 flex flex-col gap-2">
            <div className="h-[1px] bg-[var(--hairline)]" />
            <div className="flex items-center gap-2 text-[11.5px] text-[var(--text-secondary)]">
              <div className="flex items-center gap-2 min-w-0">
                {card.linkedCardIDs.length > 0 && (
                  <BoardTooltip content={`已关联 ${card.linkedCardIDs.length} 张跨看板卡片`}>
                    <span
                      className="inline-flex items-center gap-1 rounded-[6px] bg-[var(--accent-soft)] px-1.5 py-[2px] text-[11px] font-medium text-[var(--accent)] tabular-nums shrink-0"
                    >
                      <Link2 className="h-2.5 w-2.5" />
                      关联 {card.linkedCardIDs.length}
                    </span>
                  </BoardTooltip>
                )}
                {showChecklistInFooter && (
                  <span className="inline-flex items-center gap-1 tabular-nums shrink-0">
                    <ListChecks className="h-3 w-3" />
                    {card.items.filter((i) => i.done).length}/{card.items.length}
                  </span>
                )}
                {card.files.length > 0 && (
                  <span className="inline-flex items-center gap-0.5 tabular-nums shrink-0">
                    <Paperclip className="h-3 w-3" />
                    {card.files.length}
                  </span>
                )}
                {card.files.some((f) => f.project) && (
                  <BoardTooltip content="已绑定项目文件夹">
                    <span>
                      <Folder className="h-3 w-3" />
                    </span>
                  </BoardTooltip>
                )}
              </div>

              <div className="flex-1" />

              {stage.done && card.completedAt ? (
                <span className="text-[11.5px] font-medium text-emerald-600 dark:text-emerald-400 whitespace-nowrap">
                  {(card.restoredAt ? "已恢复 · " : "") + formatCompletedDay(card.completedAt) + "完成"}
                </span>
              ) : countdown ? (
                <CardDueLabel date={countdown} />
              ) : null}
            </div>
          </div>
        )}
      </div>
    </div>
  );
}

function CardOrderProgressRow({
  card,
  stage,
  order,
  totalOrders,
  showMoveAction,
}: {
  card: Card;
  stage: Stage;
  order: ProductionOrder;
  totalOrders: number;
  showMoveAction: boolean;
}) {
  const store = useStore();
  const m = orderMetrics(order);
  const producedRatio = m.isFullyShipped ? 1 : m.total > 0 ? Math.min(1, Math.max(0, m.produced / m.total)) : 0;
  const shippedRatio = m.isFullyShipped ? 1 : m.total > 0 ? Math.min(1, Math.max(0, m.shipped / m.total)) : 0;
  const outerRatio = Math.max(producedRatio, shippedRatio);
  const isIdle = outerRatio === 0;
  const shipBarColor = m.isFullyShipped ? "#22c55e" : m.overdue ? "#ef4444" : "var(--accent)";
  const prodBarColor = m.isFullyShipped
    ? "rgba(34,197,94,0.28)"
    : m.overdue
    ? "rgba(239,68,68,0.24)"
    : "rgba(0,122,255,0.28)";

  const doneStage = store.data.stages.find((s) => s.boardID === card.boardID && s.done);

  return (
    <div
      title={[order.po, `已制作 ${orderPercent(m.produced, m.total)}`, `已出货 ${orderPercent(m.shipped, m.total)}`]
        .filter(Boolean)
        .join(" · ")}
      className="flex flex-col gap-1.5"
    >
      {totalOrders > 1 && order.po && (
        <div className="text-[11px] font-medium text-[var(--text-secondary)] truncate">{order.po}</div>
      )}
      <div className="flex items-center justify-between gap-1 text-[11.5px]">
        {m.isFullyShipped ? (
          <>
            <span className="inline-flex items-center gap-1 text-emerald-600 dark:text-emerald-400 font-medium">
              <span className="h-1.5 w-1.5 rounded-full bg-emerald-500" />
              已出齐
            </span>
            {showMoveAction && doneStage ? (
              <button
                type="button"
                onClick={(e) => {
                  e.stopPropagation();
                  void store.moveOrArchiveCard(card, { stageID: doneStage.id }).then((ok) => {
                    if (ok && !stage.done) store.triggerFirework(doneStage.id);
                  });
                }}
                className="rounded-[6px] bg-emerald-500/14 px-2 py-[2px] text-[11px] font-medium text-emerald-600 dark:text-emerald-400 hover:bg-emerald-500/22 cursor-pointer"
              >
                移入「已完成」
              </button>
            ) : (
              <span className="font-medium tabular-nums text-emerald-600 dark:text-emerald-400">
                100%
              </span>
            )}
          </>
        ) : isIdle ? (
          <>
            <span className="text-[var(--text-secondary)]">待排产</span>
            <span className="tabular-nums text-[var(--text-secondary)]">0%</span>
          </>
        ) : (
          <>
            <span className="inline-flex items-center gap-1">
              <span className="h-1.5 w-1.5 rounded-full" style={{ background: shipBarColor }} />
              <span className="text-[var(--text-secondary)]">出货</span>
              <span
                className={`font-semibold tabular-nums ${m.overdue ? "text-red-500" : "text-[var(--text-primary)]"}`}
              >
                {orderPercent(m.shipped, m.total)}
              </span>
            </span>
            <span className="inline-flex items-center gap-1">
              <span className="h-1.5 w-1.5 rounded-full" style={{ background: prodBarColor }} />
              <span className="text-[var(--text-secondary)]">制作</span>
              <span className="tabular-nums text-[var(--text-secondary)]">
                {orderPercent(m.produced, m.total)}
              </span>
            </span>
          </>
        )}
      </div>
      <div className="relative h-[5px] w-full rounded-full bg-black/[0.08] dark:bg-white/[0.1] overflow-hidden">
        {outerRatio > 0 && (
          <div
            className="absolute inset-y-0 left-0 rounded-full"
            style={{ width: `${Math.max(3, outerRatio * 100)}%`, background: prodBarColor }}
          />
        )}
        {shippedRatio > 0 && (
          <div
            className="absolute inset-y-0 left-0 rounded-full"
            style={{ width: `${Math.max(3, shippedRatio * 100)}%`, background: shipBarColor }}
          />
        )}
      </div>
    </div>
  );
}

function ChecklistProgressRow({
  items,
  isSample,
}: {
  items: { done: boolean }[];
  isSample: boolean;
}) {
  const doneCount = items.filter((i) => i.done).length;
  const total = items.length;
  const ratio = total > 0 ? doneCount / total : 0;
  const allDone = total > 0 && doneCount === total;
  return (
    <div className="flex flex-col gap-1.5">
      <div className="flex items-center justify-between text-[11.5px]">
        <span className="inline-flex items-center gap-1 text-[var(--text-secondary)]">
          <ListChecks className="h-3 w-3" />
          <span>{isSample ? "打样清单" : "子任务"}</span>
        </span>
        <span
          className={`font-medium tabular-nums ${
            allDone ? "text-emerald-600 dark:text-emerald-400" : "text-[var(--text-primary)]"
          }`}
        >
          {doneCount}/{total}
        </span>
      </div>
      <div className="relative h-[5px] w-full rounded-full bg-black/[0.08] dark:bg-white/[0.1] overflow-hidden">
        {ratio > 0 && (
          <div
            className="absolute inset-y-0 left-0 rounded-full transition-all"
            style={{
              width: `${Math.max(3, ratio * 100)}%`,
              background: allDone ? "#22c55e" : "#6366f1",
            }}
          />
        )}
      </div>
    </div>
  );
}

export function ArchiveDialog({
  initialFilters,
  onClose,
}: {
  initialFilters: ArchiveFilters;
  onClose: () => void;
}) {
  const store = useStore();
  const [filters, setFilters] = useState<ArchiveFilters>(initialFilters);

  const summary = [
    ["客户", filters.client],
    ["品牌", filters.brand],
    ["标签", filters.tag],
  ]
    .filter(([, v]) => Boolean(v))
    .map(([l, v]) => `${l} ${v === UNCATEGORIZED ? "未分类" : v}`)
    .join(" · ");

  const rows = useMemo(() => {
    return store.archivedCards
      .filter(
        (c) =>
          cardMatchesQuery(c, filters.query) &&
          (!filters.stageID || c.stageID === filters.stageID) &&
          cardMatchesFilter(c, filters.client, filters.brand, filters.tag)
      )
      .sort(
        (a, b) =>
          new Date(b.completedAt ?? b.updated).getTime() -
          new Date(a.completedAt ?? a.updated).getTime()
      );
  }, [store.archivedCards, filters]);

  return (
    <BoardDialog onClose={onClose} widthClass="w-[640px]">
      <div className="flex items-center gap-3 p-4 border-b border-[var(--hairline)]">
        <h3 className="text-[17px] font-bold shrink-0">
          {filters.stageID ? "历史归档" : "归档库"}
        </h3>
        <DialogInput
          value={filters.query}
          onChange={(e) => setFilters((f) => ({ ...f, query: e.target.value }))}
          placeholder="搜索当前看板"
        />
        <BoardButton primary onClick={onClose}>
          完成
        </BoardButton>
      </div>

      {(summary || filters.query.trim()) && (
        <div className="flex items-center justify-between px-4 py-2 border-b border-[var(--hairline)] text-[12px] text-[var(--text-secondary)]">
          <span className="truncate">{summary || `搜索：${filters.query}`}</span>
          <BoardButton
            size="xs"
            onClick={() => setFilters({ stageID: filters.stageID, query: "", client: "", brand: "", tag: "" })}
          >
            清除筛选
          </BoardButton>
        </div>
      )}

      <div className="max-h-[60vh] min-h-[180px] overflow-y-auto p-3 flex flex-col gap-2">
        {rows.length === 0 ? (
          <div className="flex flex-col items-center justify-center h-full gap-2 text-[var(--text-secondary)]">
            <Archive className="h-8 w-8 opacity-40" />
            <span className="text-[13px]">暂无匹配卡片</span>
          </div>
        ) : (
          rows.map((card) => (
            <div
              key={card.id}
              className="flex items-center gap-2.5 rounded-[9px] bg-[var(--bg-surface-subtle)] px-3.5 py-2.5"
            >
              <div className="min-w-0 flex-1">
                <div className="font-semibold text-[13px] truncate">{card.title}</div>
                <div className="text-[11.5px] text-[var(--text-secondary)] truncate">
                  {[card.client, card.brand].filter(Boolean).join(" · ") || "—"}
                </div>
              </div>
              {card.completedAt && (
                <span className="text-[11.5px] text-[var(--text-secondary)] tabular-nums shrink-0">
                  {formatShortDate(card.completedAt)}
                </span>
              )}
              <BoardButton
                size="sm"
                onClick={() => {
                  void store.moveOrArchiveCard(card, { archived: false }).then((ok) => {
                    if (ok) onClose();
                  });
                }}
              >
                恢复
              </BoardButton>
              <BoardButton size="sm" danger onClick={() => void store.deleteCard(card)}>
                永久删除
              </BoardButton>
            </div>
          ))
        )}
      </div>
    </BoardDialog>
  );
}
