import type {
  Board,
  Card,
  CheckItem,
  OrderItem,
  ProductionOrder,
  ShipmentBatch,
  Snapshot,
  Stage,
} from "../api/client";
import {
  daysLeft,
  formatQty,
  itemDisplayModel,
  itemShipped,
  itemTitle,
  orderMetrics,
  pendingLinkedCards,
  priorityInfo,
  stageColor,
} from "./format";

export type AttentionBucket = "overdue" | "upcoming" | "urgent";

export interface EffectiveOrderDue {
  due: string;
  days: number;
  isItemDue: boolean;
  itemLabel?: string;
}

export interface AttentionCardItem {
  kind: "card";
  id: string;
  card: Card;
  board: Board;
  stage: Stage;
  stageIndex: number;
  stageTint: string;
  boardStages: Stage[];
  days: number | null;
  buckets: AttentionBucket[];
  sortKey: number;
}

export interface AttentionOrderItem {
  kind: "order";
  id: string;
  order: ProductionOrder;
  metrics: ReturnType<typeof orderMetrics>;
  effectiveDue: EffectiveOrderDue | null;
  days: number | null;
  pendingLinkedCount: number;
  buckets: AttentionBucket[];
  sortKey: number;
}

export type AttentionItem = AttentionCardItem | AttentionOrderItem;

export interface StageDistributionItem {
  stage: Stage;
  index: number;
  color: string;
  count: number;
}

export interface BoardOverviewSummary {
  board: Board;
  stages: StageDistributionItem[];
  activeIncomplete: number;
  activeDone: number;
  totalActive: number;
  overdueCount: number;
  urgentCount: number;
  completedLast7Days: number;
  firstStage?: Stage;
}

export interface HomeOrderSummary {
  order: ProductionOrder;
  metrics: ReturnType<typeof orderMetrics>;
  effectiveDue: EffectiveOrderDue | null;
  pendingLinkedCount: number;
}

export interface RecentActivityItem {
  id: string;
  kind: "produce" | "ship" | "cardDone";
  timestamp: number;
  isoTime: string;
  title: string;
  subtitle: string;
  badge: string;
  orderID?: string;
  cardID?: string;
}

export interface PendingChecklistGroup {
  card: Card;
  board: Board;
  stage: Stage;
  stageTint: string;
  days: number | null;
  unchecked: CheckItem[];
  doneCount: number;
  totalCount: number;
}

export interface HomeKPIs {
  overdueCount: number;
  dueTodayCount: number;
  upcomingCount: number;
  activeIncompleteCards: number;
  urgentOrHighCards: number;
  completedLast7Days: number;
  activeOrdersCount: number;
  totalOrdered: number;
  totalProduced: number;
  totalShipped: number;
  totalStock: number;
  totalPendingProduction: number;
  ordersWithStockCount: number;
}

export interface HomeData {
  kpis: HomeKPIs;
  attention: AttentionItem[];
  attentionCounts: {
    all: number;
    overdue: number;
    upcoming: number;
    urgent: number;
  };
  readyToCompleteOrders: {
    order: ProductionOrder;
    pendingCards: Card[];
  }[];
  boards: BoardOverviewSummary[];
  orders: HomeOrderSummary[];
  activities: RecentActivityItem[];
  checklists: PendingChecklistGroup[];
}

export interface SearchCardHit {
  card: Card;
  board: Board;
  stage: Stage;
  stageTint: string;
}

export interface SearchOrderHit {
  order: ProductionOrder;
  metrics: ReturnType<typeof orderMetrics>;
  matchedItemSnippet?: string;
}

export function effectiveOrderDue(
  order: ProductionOrder,
  now: Date = new Date()
): EffectiveOrderDue | null {
  const candidates: EffectiveOrderDue[] = [];
  const metrics = orderMetrics(order);

  if (order.due && metrics.total > 0 && !metrics.isFullyShipped) {
    candidates.push({
      due: order.due,
      days: daysLeft(order.due, now),
      isItemDue: false,
    });
  }

  for (const it of order.items) {
    if (!it.due) continue;
    const shipped = itemShipped(it);
    if (shipped >= it.ordered - 1e-9) continue;
    candidates.push({
      due: it.due,
      days: daysLeft(it.due, now),
      isItemDue: true,
      itemLabel: itemDisplayModel(it) || itemTitle(it),
    });
  }

  if (candidates.length === 0) return null;
  candidates.sort((a, b) => a.days - b.days);
  return candidates[0]!;
}

function isWithinLastDays(iso: string | undefined, days: number, now: Date): boolean {
  if (!iso) return false;
  const diffMs = now.getTime() - new Date(iso).getTime();
  return diffMs >= -86400000 && diffMs <= days * 86400000;
}

export function computeHomeData(
  snapshot: Snapshot,
  upcomingDays: number,
  now: Date = new Date()
): HomeData {
  const boardMap = new Map<string, Board>();
  for (const b of snapshot.boards) boardMap.set(b.id, b);

  const stagesByBoard = new Map<string, Stage[]>();
  const stageMap = new Map<string, { stage: Stage; index: number; color: string }>();

  for (const st of snapshot.stages) {
    const arr = stagesByBoard.get(st.boardID) ?? [];
    arr.push(st);
    stagesByBoard.set(st.boardID, arr);
  }
  for (const [, list] of stagesByBoard) {
    list.sort((a, b) => a.order - b.order);
    list.forEach((st, idx) => {
      stageMap.set(st.id, { stage: st, index: idx, color: stageColor(st, idx) });
    });
  }

  // Active cards stats & attention candidates
  let overdueCount = 0;
  let dueTodayCount = 0;
  let upcomingCount = 0;
  let activeIncompleteCards = 0;
  let urgentOrHighCards = 0;
  let completedLast7Days = 0;

  const attention: AttentionItem[] = [];
  const checklists: PendingChecklistGroup[] = [];

  for (const card of snapshot.cards) {
    if (card.completedAt && isWithinLastDays(card.completedAt, 7, now)) {
      completedLast7Days++;
    }
    if (card.archived) continue;

    const board = boardMap.get(card.boardID);
    const stInfo = stageMap.get(card.stageID);
    if (!board || !stInfo) continue;
    if (stInfo.stage.done) continue;

    activeIncompleteCards++;
    const isUrgentOrHigh = card.priority === "urgent" || card.priority === "high";
    if (isUrgentOrHigh) urgentOrHighCards++;

    const days = card.due ? daysLeft(card.due, now) : null;
    const buckets: AttentionBucket[] = [];

    if (days !== null && days < 0) {
      buckets.push("overdue");
      overdueCount++;
    } else if (days !== null && days <= upcomingDays) {
      buckets.push("upcoming");
      upcomingCount++;
      if (days === 0) dueTodayCount++;
    }
    if (isUrgentOrHigh) {
      buckets.push("urgent");
    }

    if (buckets.length > 0) {
      const dueRank = days !== null ? days : 9999;
      const prioBoost = card.priority === "urgent" ? -20 : card.priority === "high" ? -10 : 0;
      const sortKey =
        days !== null && days < 0
          ? -100000 + days * 100 + prioBoost
          : days !== null && days === 0
          ? -50000 + prioBoost
          : days !== null && days <= upcomingDays
          ? -10000 + dueRank * 100 + prioBoost
          : 10000 + prioBoost * 100 + dueRank;

      attention.push({
        kind: "card",
        id: `card:${card.id}`,
        card,
        board,
        stage: stInfo.stage,
        stageIndex: stInfo.index,
        stageTint: stInfo.color,
        boardStages: stagesByBoard.get(board.id) ?? [],
        days,
        buckets,
        sortKey,
      });
    }

    const unchecked = card.items.filter((i) => !i.done && i.title.trim() !== "");
    if (unchecked.length > 0) {
      const doneCount = card.items.filter((i) => i.done).length;
      checklists.push({
        card,
        board,
        stage: stInfo.stage,
        stageTint: stInfo.color,
        days,
        unchecked,
        doneCount,
        totalCount: card.items.length,
      });
    }
  }

  // Active production orders
  const activeOrders = snapshot.orders.filter((o) => !o.archived);
  let totalOrdered = 0;
  let totalProduced = 0;
  let totalShipped = 0;
  let totalStock = 0;
  let totalPendingProduction = 0;
  let ordersWithStockCount = 0;

  const readyToCompleteOrders: { order: ProductionOrder; pendingCards: Card[] }[] = [];
  const orderSummaries: HomeOrderSummary[] = [];

  for (const order of activeOrders) {
    const metrics = orderMetrics(order);
    totalOrdered += metrics.total;
    totalProduced += metrics.produced;
    totalShipped += metrics.shipped;
    totalStock += metrics.stock;
    totalPendingProduction += Math.max(0, metrics.total - metrics.produced);
    if (metrics.stock > 0) ordersWithStockCount++;

    const effDue = effectiveOrderDue(order, now);
    const pendingLinked = pendingLinkedCards(order, snapshot.cards, snapshot.stages);
    if (metrics.isFullyShipped && pendingLinked.length > 0) {
      readyToCompleteOrders.push({ order, pendingCards: pendingLinked });
    }

    orderSummaries.push({
      order,
      metrics,
      effectiveDue: effDue,
      pendingLinkedCount: pendingLinked.length,
    });

    if (!metrics.isFullyShipped && effDue) {
      const buckets: AttentionBucket[] = [];
      if (effDue.days < 0) {
        buckets.push("overdue");
        overdueCount++;
      } else if (effDue.days <= upcomingDays) {
        buckets.push("upcoming");
        upcomingCount++;
        if (effDue.days === 0) dueTodayCount++;
      }

      if (buckets.length > 0) {
        const sortKey =
          effDue.days < 0
            ? -100000 + effDue.days * 100 - 5
            : effDue.days === 0
            ? -50000 - 5
            : -10000 + effDue.days * 100 - 5;

        attention.push({
          kind: "order",
          id: `order:${order.id}`,
          order,
          metrics,
          effectiveDue: effDue,
          days: effDue.days,
          pendingLinkedCount: pendingLinked.length,
          buckets,
          sortKey,
        });
      }
    }
  }

  attention.sort((a, b) => a.sortKey - b.sortKey);

  // Sort active orders: overdue -> nearest due -> has stock -> recently updated
  orderSummaries.sort((a, b) => {
    const aOver = a.effectiveDue && a.effectiveDue.days < 0 ? 1 : 0;
    const bOver = b.effectiveDue && b.effectiveDue.days < 0 ? 1 : 0;
    if (aOver !== bOver) return bOver - aOver;

    if (a.effectiveDue && b.effectiveDue && a.effectiveDue.days !== b.effectiveDue.days) {
      return a.effectiveDue.days - b.effectiveDue.days;
    }
    if (a.effectiveDue && !b.effectiveDue) return -1;
    if (!a.effectiveDue && b.effectiveDue) return 1;

    const aStock = a.metrics.stock > 0 ? 1 : 0;
    const bStock = b.metrics.stock > 0 ? 1 : 0;
    if (aStock !== bStock) return bStock - aStock;

    return new Date(b.order.updated).getTime() - new Date(a.order.updated).getTime();
  });

  // Sort checklist groups by card urgency
  checklists.sort((a, b) => {
    const score = (g: PendingChecklistGroup) => {
      if (g.days !== null && g.days < 0) return -10000 + g.days;
      if (g.days !== null && g.days <= upcomingDays) return -1000 + g.days;
      return -priorityInfo(g.card.priority).rank * 100;
    };
    const diff = score(a) - score(b);
    if (diff !== 0) return diff;
    return new Date(b.card.updated).getTime() - new Date(a.card.updated).getTime();
  });

  // Boards overview
  const boards: BoardOverviewSummary[] = snapshot.boards.map((board) => {
    const bStages = stagesByBoard.get(board.id) ?? [];
    const stageCounts = new Map<string, number>();
    let bIncomplete = 0;
    let bDone = 0;
    let bOverdue = 0;
    let bUrgent = 0;
    let bDone7d = 0;

    for (const c of snapshot.cards) {
      if (c.boardID !== board.id) continue;
      if (c.completedAt && isWithinLastDays(c.completedAt, 7, now)) {
        bDone7d++;
      }
      if (c.archived) continue;
      stageCounts.set(c.stageID, (stageCounts.get(c.stageID) ?? 0) + 1);
      const stInfo = stageMap.get(c.stageID);
      if (stInfo?.stage.done) {
        bDone++;
      } else {
        bIncomplete++;
        if (c.due && daysLeft(c.due, now) < 0) bOverdue++;
        if (c.priority === "urgent" || c.priority === "high") bUrgent++;
      }
    }

    const stages: StageDistributionItem[] = bStages.map((st, idx) => ({
      stage: st,
      index: idx,
      color: stageColor(st, idx),
      count: stageCounts.get(st.id) ?? 0,
    }));

    return {
      board,
      stages,
      activeIncomplete: bIncomplete,
      activeDone: bDone,
      totalActive: bIncomplete + bDone,
      overdueCount: bOverdue,
      urgentCount: bUrgent,
      completedLast7Days: bDone7d,
      firstStage: bStages[0],
    };
  });

  // Recent activities (ProductionLog + ShipmentBatch + Card completedAt)
  const activities: RecentActivityItem[] = [];

  for (const order of snapshot.orders) {
    for (const item of order.items) {
      const label = itemDisplayModel(item) || itemTitle(item) || "明细";
      for (const log of item.logs) {
        const ts = new Date(log.loggedAt).getTime();
        if (!Number.isFinite(ts)) continue;
        activities.push({
          id: `log:${log.id}`,
          kind: "produce",
          timestamp: ts,
          isoTime: log.loggedAt,
          title: `${order.po} · ${label}`,
          subtitle: log.notes.trim() || [order.client, order.brand].filter(Boolean).join(" · ") || "录入产量",
          badge: `+${formatQty(log.delta)}${item.unit ? ` ${item.unit}` : ""}`,
          orderID: order.id,
        });
      }
    }
  }

  // Group shipment allocations per batch
  const batchSummary = new Map<
    string,
    { totalQty: number; units: Set<string>; pos: Set<string>; primaryOrderID?: string }
  >();
  for (const order of snapshot.orders) {
    for (const item of order.items) {
      for (const alloc of item.allocations) {
        const cur = batchSummary.get(alloc.batchID) ?? {
          totalQty: 0,
          units: new Set<string>(),
          pos: new Set<string>(),
          primaryOrderID: order.id,
        };
        cur.totalQty += alloc.quantity;
        const unit = item.unit.trim();
        if (unit) cur.units.add(unit);
        cur.pos.add(order.po);
        if (!cur.primaryOrderID) cur.primaryOrderID = order.id;
        batchSummary.set(alloc.batchID, cur);
      }
    }
  }

  for (const batch of snapshot.batches as ShipmentBatch[]) {
    const info = batchSummary.get(batch.id);
    if (!info || info.totalQty <= 0) continue;
    const iso = batch.shippedAt ?? batch.created;
    const ts = new Date(iso).getTime();
    if (!Number.isFinite(ts)) continue;
    const poList = Array.from(info.pos).slice(0, 2).join("、");
    const extra = info.pos.size > 2 ? ` 等 ${info.pos.size} 笔` : "";
    const singleUnit = info.units.size === 1 ? Array.from(info.units)[0] : "";
    activities.push({
      id: `batch:${batch.id}`,
      kind: "ship",
      timestamp: ts,
      isoTime: iso,
      title: `出货批次 ${batch.number}`,
      subtitle: `${poList}${extra}${batch.client ? ` · ${batch.client}` : ""}`,
      badge: `出货 ${formatQty(info.totalQty)}${singleUnit ? ` ${singleUnit}` : ""}`,
      orderID: info.primaryOrderID,
    });
  }

  for (const card of snapshot.cards) {
    if (!card.completedAt) continue;
    const ts = new Date(card.completedAt).getTime();
    if (!Number.isFinite(ts)) continue;
    const board = boardMap.get(card.boardID);
    activities.push({
      id: `done:${card.id}`,
      kind: "cardDone",
      timestamp: ts,
      isoTime: card.completedAt,
      title: card.title,
      subtitle: [board?.name, card.client, card.brand].filter(Boolean).join(" · ") || "看板卡片",
      badge: "已完成",
      cardID: card.id,
    });
  }

  activities.sort((a, b) => b.timestamp - a.timestamp);

  return {
    kpis: {
      overdueCount,
      dueTodayCount,
      upcomingCount,
      activeIncompleteCards,
      urgentOrHighCards,
      completedLast7Days,
      activeOrdersCount: activeOrders.length,
      totalOrdered,
      totalProduced,
      totalShipped,
      totalStock,
      totalPendingProduction,
      ordersWithStockCount,
    },
    attention,
    attentionCounts: {
      all: attention.length,
      overdue: attention.filter((x) => x.buckets.includes("overdue")).length,
      upcoming: attention.filter((x) => x.buckets.includes("upcoming")).length,
      urgent: attention.filter((x) => x.buckets.includes("urgent")).length,
    },
    readyToCompleteOrders,
    boards,
    orders: orderSummaries,
    activities: activities.slice(0, 12),
    checklists,
  };
}

export function searchWorkspace(
  snapshot: Snapshot,
  query: string
): { cards: SearchCardHit[]; orders: SearchOrderHit[] } {
  const q = query.trim().toLowerCase();
  if (!q) return { cards: [], orders: [] };

  const boardMap = new Map(snapshot.boards.map((b) => [b.id, b]));
  const stagesByBoard = new Map<string, Stage[]>();
  for (const st of snapshot.stages) {
    const arr = stagesByBoard.get(st.boardID) ?? [];
    arr.push(st);
    stagesByBoard.set(st.boardID, arr);
  }
  const stageMeta = new Map<string, { stage: Stage; tint: string }>();
  for (const [, list] of stagesByBoard) {
    list.sort((a, b) => a.order - b.order);
    list.forEach((st, idx) => stageMeta.set(st.id, { stage: st, tint: stageColor(st, idx) }));
  }

  const cards: SearchCardHit[] = [];
  for (const card of snapshot.cards) {
    if (card.archived) continue;
    const hit = [card.title, card.client, card.brand, card.notes, ...card.tags].some((v) =>
      v.toLowerCase().includes(q)
    );
    if (!hit) continue;
    const board = boardMap.get(card.boardID);
    const meta = stageMeta.get(card.stageID);
    if (!board || !meta) continue;
    cards.push({ card, board, stage: meta.stage, stageTint: meta.tint });
  }

  const orders: SearchOrderHit[] = [];
  for (const order of snapshot.orders) {
    if (order.archived) continue;
    const headerHit = [order.po, order.client, order.brand, order.notes].some((v) =>
      v.toLowerCase().includes(q)
    );
    let matchedItem: OrderItem | undefined;
    for (const it of order.items) {
      if ([it.model, it.code, it.size, it.spec, it.notes].some((v) => v.toLowerCase().includes(q))) {
        matchedItem = it;
        break;
      }
    }
    if (!headerHit && !matchedItem) continue;
    orders.push({
      order,
      metrics: orderMetrics(order),
      matchedItemSnippet: matchedItem ? itemTitle(matchedItem) : undefined,
    });
  }

  return { cards: cards.slice(0, 8), orders: orders.slice(0, 8) };
}

export function formatGreeting(now: Date = new Date()): { greeting: string; dateLine: string } {
  const h = now.getHours();
  const greeting =
    h < 6 ? "凌晨好" : h < 11 ? "早上好" : h < 14 ? "中午好" : h < 18 ? "下午好" : "晚上好";
  const weekdays = ["周日", "周一", "周二", "周三", "周四", "周五", "周六"];
  const dateLine = `${now.getMonth() + 1}月${now.getDate()}日 · ${weekdays[now.getDay()]}`;
  return { greeting, dateLine };
}

export function formatActivityTime(iso: string, now: Date = new Date()): string {
  const d = new Date(iso);
  const diffDays = daysLeft(iso, now);
  const hh = String(d.getHours()).padStart(2, "0");
  const mm = String(d.getMinutes()).padStart(2, "0");
  if (diffDays === 0) return `今天 ${hh}:${mm}`;
  if (diffDays === -1) return `昨天 ${hh}:${mm}`;
  if (d.getFullYear() === now.getFullYear()) return `${d.getMonth() + 1}月${d.getDate()}日`;
  return `${d.getFullYear()}/${d.getMonth() + 1}/${d.getDate()}`;
}
