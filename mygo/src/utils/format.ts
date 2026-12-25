import type { Card, OrderItem, Priority, ProductionOrder, Stage } from "../api/client";

export const UNCATEGORIZED = "\u0001uncategorized";
export const ARCHIVE_PERIODS = [7, 15, 30, 60] as const;
export const LEAD_OPTIONS = [0, 1, 3, 7] as const;
export const UPCOMING_OPTIONS = [3, 7, 14] as const;

export const TEXT_LIMITS = {
  board: { label: "看板名称", maximum: 15 },
  stage: { label: "阶段名称", maximum: 8 },
  tag: { label: "单个标签", maximum: 10 },
  order: { label: "卡片名称", maximum: 50 },
  item: { label: "跟进事项", maximum: 50 },
} as const;

export const ORDER_NAME_MAX_BYTES = 20;

export type TextLimitSpec = { label: string; maximum: number };

export function visibleCharCount(text: string): number {
  const s = text.trim();
  if (!s) return 0;
  if (typeof Intl !== "undefined" && "Segmenter" in Intl) {
    const seg = new Intl.Segmenter("zh-CN", { granularity: "grapheme" });
    let count = 0;
    for (const _ of seg.segment(s)) count++;
    return count;
  }
  return Array.from(s).length;
}

export function exceedsLimit(limit: TextLimitSpec, text: string): boolean {
  return visibleCharCount(text) > limit.maximum;
}

export function utf8ByteLength(text: string): number {
  return new TextEncoder().encode(text).length;
}

export function allowsOrderName(name: string): boolean {
  return utf8ByteLength(name.trim()) <= ORDER_NAME_MAX_BYTES;
}

export function newUUID(): string {
  if (typeof crypto !== "undefined" && "randomUUID" in crypto) {
    return crypto.randomUUID().toUpperCase();
  }
  return "xxxxxxxx-xxxx-4xxx-yxxx-xxxxxxxxxxxx"
    .replace(/[xy]/g, (c) => {
      const r = (Math.random() * 16) | 0;
      return (c === "x" ? r : (r & 0x3) | 0x8).toString(16);
    })
    .toUpperCase();
}

const isoDayOnlyRe = /^(\d{4})-(\d{2})-(\d{2})$/;

export function parseDateValue(value: string): Date {
  const m = isoDayOnlyRe.exec(value.trim());
  if (m) {
    return new Date(Number(m[1]), Number(m[2]) - 1, Number(m[3]), 0, 0, 0, 0);
  }
  return new Date(value);
}

export function isMacPlatform(os?: string): boolean {
  if (os === "darwin") return true;
  if (os && os !== "web") return false;
  if (typeof navigator === "undefined") return false;
  return /mac|iphone|ipad|ipod/i.test(navigator.platform || navigator.userAgent);
}

export function daysLeft(dateISO: string, now: Date = new Date()): number {
  const target = parseDateValue(dateISO);
  const startNow = new Date(now.getFullYear(), now.getMonth(), now.getDate()).getTime();
  const startTarget = new Date(target.getFullYear(), target.getMonth(), target.getDate()).getTime();
  return Math.round((startTarget - startNow) / 86400000);
}

export type Urgency = "critical" | "soon" | "later";

export function getUrgency(days: number): Urgency {
  if (days <= 2) return "critical";
  if (days <= 5) return "soon";
  return "later";
}

export function dueLabel(days: number): string {
  if (days < 0) return `逾期 ${-days} 天`;
  if (days === 0) return "今天到期";
  return `剩 ${days} 天`;
}

export function isEarlierCompleted(card: Card, now: Date = new Date()): boolean {
  if (!card.completedAt || card.restoredAt) return false;
  return daysLeft(now.toISOString(), new Date(card.completedAt)) >= 7;
}

export function formatISODay(date: Date | string): string {
  const d = typeof date === "string" ? parseDateValue(date) : date;
  const y = d.getFullYear();
  const m = String(d.getMonth() + 1).padStart(2, "0");
  const day = String(d.getDate()).padStart(2, "0");
  return `${y}-${m}-${day}`;
}

export function formatShortDate(iso: string): string {
  const d = parseDateValue(iso);
  return `${d.getFullYear()}/${d.getMonth() + 1}/${d.getDate()}`;
}

export function formatCompletedDay(iso: string): string {
  const d = parseDateValue(iso);
  const now = new Date();
  const diff = daysLeft(iso, now);
  if (diff === 0) return "今天";
  if (diff === -1) return "昨天";
  return `${d.getMonth() + 1}月${d.getDate()}日`;
}

export function formatDateTime(iso: string): string {
  const d = new Date(iso);
  const y = d.getFullYear();
  const mo = String(d.getMonth() + 1).padStart(2, "0");
  const da = String(d.getDate()).padStart(2, "0");
  const hh = String(d.getHours()).padStart(2, "0");
  const mm = String(d.getMinutes()).padStart(2, "0");
  return `${y}-${mo}-${da} ${hh}:${mm}`;
}

export function localDateFromDay(year: number, monthIndex: number, day: number): string {
  return new Date(year, monthIndex, day, 0, 0, 0, 0).toISOString();
}

// Stage & Priority visuals

export function stageColor(stage: Stage, index: number): string {
  if (stage.done) return "#22c55e";
  const palette = ["#3b82f6", "#f97316", "#a855f7"];
  return palette[index % palette.length] ?? "#3b82f6";
}

export const PRIORITIES: { value: Priority; label: string; color: string; rank: number }[] = [
  { value: "low", label: "低", color: "#8e94a0", rank: 0 },
  { value: "medium", label: "普通", color: "#3b82f6", rank: 1 },
  { value: "high", label: "高", color: "#f97316", rank: 2 },
  { value: "urgent", label: "紧急", color: "#ef4444", rank: 3 },
];

export function priorityInfo(p: Priority) {
  return PRIORITIES.find((x) => x.value === p) ?? PRIORITIES[1]!;
}

// Card filtering & sorting

export type CardSortKey = "created" | "due" | "priority";

export const CARD_SORTS: { value: CardSortKey; label: string; doneLabel?: string }[] = [
  { value: "created", label: "添加时间 · 最新在前", doneLabel: "完成 / 恢复时间 · 最新在前" },
  { value: "due", label: "交付日期 · 从近到远" },
  { value: "priority", label: "紧急程度 · 从高到低" },
];

export function sortCards(cards: Card[], sortKey: CardSortKey, isDoneStage: boolean): Card[] {
  const copy = [...cards];
  if (isDoneStage && sortKey === "created") {
    return copy.sort((a, b) => {
      const ta = new Date(a.restoredAt ?? a.completedAt ?? a.created).getTime();
      const tb = new Date(b.restoredAt ?? b.completedAt ?? b.created).getTime();
      return tb - ta;
    });
  }
  return copy.sort((lhs, rhs) => {
    if (sortKey === "due") {
      if (lhs.due && rhs.due && lhs.due !== rhs.due) {
        return parseDateValue(lhs.due).getTime() - parseDateValue(rhs.due).getTime();
      }
      if (lhs.due && !rhs.due) return -1;
      if (!lhs.due && rhs.due) return 1;
    } else if (sortKey === "priority") {
      const diff = priorityInfo(rhs.priority).rank - priorityInfo(lhs.priority).rank;
      if (diff !== 0) return diff;
    }
    return new Date(rhs.created).getTime() - new Date(lhs.created).getTime();
  });
}

export function cardMatchesQuery(card: Card, query: string): boolean {
  const q = query.trim().toLowerCase();
  if (!q) return true;
  return [card.title, card.client, card.brand, card.notes, ...card.tags].some((v) =>
    v.toLowerCase().includes(q)
  );
}

export function cardMatchesFilter(card: Card, client: string, brand: string, tag: string): boolean {
  const nameOK = (val: string, f: string) =>
    !f || (f === UNCATEGORIZED ? val.trim() === "" : val.trim() === f);
  const tagOK = (tags: string[], f: string) =>
    !f || (f === UNCATEGORIZED ? tags.length === 0 : tags.includes(f));
  return nameOK(card.client, client) && nameOK(card.brand, brand) && tagOK(card.tags, tag);
}

export function parseTags(text: string): string[] {
  return text
    .split(/[,，]/)
    .map((s) => s.trim())
    .filter(Boolean);
}

// Client & Brand directory

export class ClientBrandDirectory {
  private byClient = new Map<string, Set<string>>();

  constructor(cards: Card[], orders: ProductionOrder[] = []) {
    for (const c of cards) {
      const k = c.client.trim();
      if (!this.byClient.has(k)) this.byClient.set(k, new Set());
      this.byClient.get(k)!.add(c.brand.trim());
    }
    for (const o of orders) {
      const k = o.client.trim();
      if (!this.byClient.has(k)) this.byClient.set(k, new Set());
      this.byClient.get(k)!.add(o.brand.trim());
    }
  }

  get clients(): string[] {
    return Array.from(this.byClient.keys())
      .filter(Boolean)
      .sort((a, b) => a.localeCompare(b, "zh-CN"));
  }

  private options(client: string): Set<string> {
    if (!client) {
      const all = new Set<string>();
      for (const s of this.byClient.values()) {
        for (const b of s) all.add(b);
      }
      return all;
    }
    return this.byClient.get(client === UNCATEGORIZED ? "" : client.trim()) ?? new Set();
  }

  brands(client: string): string[] {
    return Array.from(this.options(client))
      .filter(Boolean)
      .sort((a, b) => a.localeCompare(b, "zh-CN"));
  }

  validFilter(brand: string, client: string): string {
    const target = brand === UNCATEGORIZED ? "" : brand;
    return this.options(client).has(target) ? brand : "";
  }
}

// Production Order calculations

const groupedNumRe = /^[+-]?[0-9]{1,3}(,[0-9]{3})+(\.[0-9]+)?$/;

export const MAX_ORDER_QTY = 1_000_000_000;

export const QTY_EPS = 1e-9;

export function hasPositiveQty(qty: number): boolean {
  return qty > QTY_EPS;
}

export function cleanQty(qty: number): number {
  return Math.abs(qty) <= QTY_EPS ? 0 : qty;
}

export function isQtyFulfilled(value: number, total: number): boolean {
  return total - value <= QTY_EPS;
}

export function remainingQty(total: number, value: number): number {
  return Math.max(0, cleanQty(total - value));
}

export function orderQtyError(qty: number | null, produced: number): string | null {
  if (qty === null || !Number.isFinite(qty) || qty <= 0) return "须大于 0";
  if (qty > MAX_ORDER_QTY) return "订购数不能超过 10 亿。";
  return hasPositiveQty(produced - qty) ? "不可低于已制作数" : null;
}

export function parseQty(text: string): number | null {
  const input = text.trim();
  if (!input) return null;
  if (input.includes(",") && !groupedNumRe.test(input)) return null;
  const clean = input.replace(/,/g, "");
  const n = Number(clean);
  return Number.isFinite(n) ? n : null;
}

export function inputQty(n: number): string {
  if (!Number.isFinite(n)) return "";
  return String(Number(n.toFixed(6)));
}

export function formatQty(n: number): string {
  if (!Number.isFinite(n)) return "0";
  return n.toLocaleString("en-US", { maximumFractionDigits: 6 });
}

export function orderPercent(value: number, total: number): string {
  if (!hasPositiveQty(total) || !Number.isFinite(value)) return "0%";
  const pct = Math.round((value / total) * 100);
  if (hasPositiveQty(value) && pct === 0) return "<1%";
  return isQtyFulfilled(value, total) ? "100%" : `${Math.min(99, pct)}%`;
}

export function itemShipped(item: OrderItem): number {
  return item.allocations.reduce((s, a) => s + a.quantity, 0);
}

export function itemPending(item: OrderItem): number {
  return remainingQty(item.ordered, item.produced);
}

export function itemStock(item: OrderItem): number {
  return remainingQty(item.produced, itemShipped(item));
}

export function itemTitle(item: OrderItem): string {
  return [item.model, item.code, item.size, item.spec]
    .map((s) => s.trim())
    .filter(Boolean)
    .join(" · ");
}

export function itemDisplayModel(item: OrderItem): string {
  if (item.model.trim()) return item.model.trim();
  return item.code.trim() || item.spec.trim();
}

export function itemDisplayCode(item: OrderItem): string {
  return item.model.trim() ? item.code.trim() : "";
}

export function itemDisplaySize(item: OrderItem): string {
  return item.size.trim();
}

export function itemProductionError(item: OrderItem, text: string, bulk = false): string | null {
  if (bulk && !text.trim()) return null;
  const amount = parseQty(text);
  if (amount === null) return "请输入有效数字";
  if (amount < 0) return "不能为负数";
  if (!bulk && amount === 0) return "须大于 0";
  const pending = itemPending(item);
  if (amount > pending && (pending === 0 || hasPositiveQty(amount - pending))) {
    return "超过待产数";
  }
  return null;
}

export function orderMetrics(order: ProductionOrder) {
  let total = 0;
  let produced = 0;
  let shipped = 0;
  let stock = 0;
  let pendingProduction = 0;
  let isFullyShipped = order.items.length > 0;
  const batchSet = new Set<string>();
  for (const it of order.items) {
    total += it.ordered;
    produced += it.produced;
    const sh = itemShipped(it);
    shipped += sh;
    stock += remainingQty(it.produced, sh);
    pendingProduction += itemPending(it);
    if (!isQtyFulfilled(sh, it.ordered)) isFullyShipped = false;
    for (const a of it.allocations) batchSet.add(a.batchID);
  }
  const overdue = !!order.due && hasPositiveQty(total) && !isFullyShipped && daysLeft(order.due) < 0;
  return { total, produced, shipped, stock, pendingProduction, overdue, isFullyShipped, batchIDs: batchSet };
}

export function pendingLinkedCards(order: ProductionOrder, cards: Card[], stages: Stage[]): Card[] {
  const linked = new Set(order.links.map((l) => l.cardID));
  const activeStageIDs = new Set(stages.filter((s) => !s.done).map((s) => s.id));
  return cards.filter((c) => linked.has(c.id) && !c.archived && activeStageIDs.has(c.stageID));
}

export function newEmptyCard(boardID: string, stageID: string): Card {
  const now = new Date().toISOString();
  return {
    id: newUUID(),
    boardID,
    stageID,
    title: "",
    client: "",
    brand: "",
    priority: "medium",
    tags: [],
    notes: "",
    archived: false,
    order: 0,
    created: now,
    updated: now,
    autoArchived: false,
    items: [],
    files: [],
    linkedCardIDs: [],
  };
}

export function newEmptyOrder(): ProductionOrder {
  const now = new Date().toISOString();
  return {
    id: newUUID(),
    po: "",
    client: "",
    brand: "",
    notes: "",
    archived: false,
    autoArchived: false,
    created: now,
    updated: now,
    items: [],
    links: [],
  };
}

export function newEmptyOrderItem(): OrderItem {
  return {
    id: newUUID(),
    model: "",
    code: "",
    size: "",
    spec: "",
    ordered: 0,
    unit: "",
    notes: "",
    produced: 0,
    logs: [],
    allocations: [],
  };
}
