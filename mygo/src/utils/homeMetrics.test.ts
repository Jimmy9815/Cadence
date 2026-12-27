import { describe, expect, test } from "bun:test";
import type { ProductionOrder, Snapshot } from "../api/client";
import { computeHomeData, effectiveOrderDue } from "./homeMetrics";
import { daysLeft, formatISODay, formatShortDate, newEmptyOrderItem, orderMetrics } from "./format";

function makeOrder(partial: Partial<ProductionOrder> = {}): ProductionOrder {
  const now = "2026-12-20T00:00:00.000Z";
  return {
    id: "ORD-1",
    po: "PO-001",
    client: "客户甲",
    brand: "品牌A",
    notes: "",
    archived: false,
    autoArchived: false,
    created: now,
    updated: now,
    items: [],
    links: [],
    ...partial,
  };
}

describe("homeMetrics", () => {
  test("已过交期的小数订单分批出齐后不计入逾期、在库或待产", () => {
    const item = newEmptyOrderItem();
    item.ordered = item.produced = 0.8;
    item.allocations = [0.7, 0.1].map((quantity, i) => ({
      id: String(i), batchID: String(i), quantity, mode: "manual", notes: "",
    }));
    const order = makeOrder({ due: "2026-12-15", items: [item] });
    const now = new Date(2026, 11, 20);
    const snapshot: Snapshot = { boards: [], cards: [], stages: [], templates: [], batches: [], orders: [order], products: [] };
    const data = computeHomeData(snapshot, 7, now);
    expect(effectiveOrderDue(order, now)).toBeNull();
    expect(data.attention.length).toBe(0);
    expect(data.kpis.overdueCount).toBe(0);
    expect(data.kpis.totalStock).toBe(0);
    expect(data.kpis.ordersWithStockCount).toBe(0);
    expect(data.kpis.totalPendingProduction).toBe(0);
    item.produced = 0.7 + 0.1;
    expect(computeHomeData(snapshot, 7, now).kpis.totalPendingProduction).toBe(0);
  });

  test("empty order with past due date is consistent with orderMetrics.overdue", () => {
    const now = new Date(2026, 11, 20, 12, 0, 0);
    const pastDue = new Date(2026, 11, 15, 0, 0, 0).toISOString();
    const emptyOrder = makeOrder({ due: pastDue, items: [] });

    expect(orderMetrics(emptyOrder).overdue).toBe(false);
    expect(effectiveOrderDue(emptyOrder, now)).toBeNull();
  });

  test("mixed-unit shipment batch omits misleading single unit in recent activities", () => {
    const now = new Date(2026, 11, 20, 12, 0, 0);
    const shippedAt = new Date(2026, 11, 20, 9, 0, 0).toISOString();
    const snap: Snapshot = {
      boards: [],
      stages: [],
      cards: [],
      templates: [],
      batches: [
        {
          id: "B-MIX",
          number: "SH-MIX",
          client: "客户甲",
          shippedAt,
          notes: "",
          created: shippedAt,
        },
        {
          id: "B-SAME",
          number: "SH-SAME",
          client: "客户甲",
          shippedAt,
          notes: "",
          created: shippedAt,
        },
      ],
      orders: [
        makeOrder({
          items: [
            {
              id: "I-1",
              model: "FX1",
              code: "C1",
              size: "L",
              spec: "",
              ordered: 100,
              unit: "PCS",
              notes: "",
              produced: 100,
              logs: [],
              allocations: [
                { id: "A-1", batchID: "B-MIX", quantity: 10, mode: "manual", notes: "" },
                { id: "A-3", batchID: "B-SAME", quantity: 20, mode: "manual", notes: "" },
              ],
            },
            {
              id: "I-2",
              model: "FX2",
              code: "C2",
              size: "M",
              spec: "",
              ordered: 100,
              unit: "套",
              notes: "",
              produced: 100,
              logs: [],
              allocations: [
                { id: "A-2", batchID: "B-MIX", quantity: 5, mode: "manual", notes: "" },
              ],
            },
          ],
        }),
      ],
      products: [],
    };

    const data = computeHomeData(snap, 7, now);
    const mixAct = data.activities.find((a) => a.id === "batch:B-MIX");
    const sameAct = data.activities.find((a) => a.id === "batch:B-SAME");

    expect(mixAct?.badge).toBe("出货 15");
    expect(sameAct?.badge).toBe("出货 20 PCS");
  });

  test("bare YYYY-MM-DD dates parse in local calendar time without UTC shift", () => {
    const now = new Date(2026, 11, 20, 23, 30, 0);
    expect(daysLeft("2026-12-20", now)).toBe(0);
    expect(daysLeft("2026-12-21", now)).toBe(1);
    expect(daysLeft("2026-12-19", now)).toBe(-1);
    expect(formatISODay("2026-12-20")).toBe("2026-12-20");
    expect(formatShortDate("2026-12-20")).toBe("2026/12/20");
  });

  test("order due ignores past item due when main order due is in the future", () => {
    const now = new Date(2026, 11, 20, 12, 0, 0);
    const order = makeOrder({
      due: "2027-01-07",
      items: [
        {
          id: "I-1",
          model: "FX1",
          code: "C1",
          size: "L",
          spec: "",
          ordered: 100,
          unit: "PCS",
          due: "2026-10-26",
          notes: "",
          produced: 50,
          logs: [],
          allocations: [],
        },
      ],
    });

    const eff = effectiveOrderDue(order, now);
    expect(eff).toEqual({ due: "2027-01-07", days: 18 });

    const snap: Snapshot = {
      boards: [],
      stages: [],
      cards: [],
      templates: [],
      batches: [],
      orders: [order],
      products: [],
    };
    const data = computeHomeData(snap, 7, now);
    expect(data.kpis.overdueCount).toBe(0);
    expect(data.attentionCounts.overdue).toBe(0);
    expect(
      data.attention.some((a) => a.id === "order:ORD-1" && a.buckets.includes("overdue"))
    ).toBe(false);
  });

  test("order due is null when main order has no due even if item due has passed", () => {
    const now = new Date(2026, 11, 20, 12, 0, 0);
    const order = makeOrder({
      due: undefined,
      items: [
        {
          id: "I-1",
          model: "FX1",
          code: "C1",
          size: "L",
          spec: "",
          ordered: 100,
          unit: "PCS",
          due: "2026-10-26",
          notes: "",
          produced: 50,
          logs: [],
          allocations: [],
        },
      ],
    });

    expect(effectiveOrderDue(order, now)).toBeNull();

    const snap: Snapshot = {
      boards: [],
      stages: [],
      cards: [],
      templates: [],
      batches: [],
      orders: [order],
      products: [],
    };
    const data = computeHomeData(snap, 7, now);
    expect(data.kpis.overdueCount).toBe(0);
    expect(data.kpis.upcomingCount).toBe(0);
    expect(data.attention).toEqual([]);
  });

  test("order with past main due is overdue until fully shipped", () => {
    const now = new Date(2026, 11, 20, 12, 0, 0);
    const pendingOrder = makeOrder({
      due: "2026-12-15",
      items: [
        {
          id: "I-1",
          model: "FX1",
          code: "C1",
          size: "L",
          spec: "",
          ordered: 100,
          unit: "PCS",
          due: "2026-10-26",
          notes: "",
          produced: 50,
          logs: [],
          allocations: [],
        },
      ],
    });

    const pendingSnap: Snapshot = {
      boards: [],
      stages: [],
      cards: [],
      templates: [],
      batches: [],
      orders: [pendingOrder],
      products: [],
    };
    const pendingData = computeHomeData(pendingSnap, 7, now);
    expect(pendingData.kpis.overdueCount).toBe(1);
    const att = pendingData.attention.find((a) => a.id === "order:ORD-1");
    expect(att?.kind).toBe("order");
    expect(att?.days).toBe(-5);
    expect(att?.buckets).toEqual(["overdue"]);

    const shippedOrder = makeOrder({
      due: "2026-12-15",
      items: [
        {
          id: "I-1",
          model: "FX1",
          code: "C1",
          size: "L",
          spec: "",
          ordered: 100,
          unit: "PCS",
          due: "2026-10-26",
          notes: "",
          produced: 100,
          logs: [],
          allocations: [{ id: "A-1", batchID: "B-1", quantity: 100, mode: "manual", notes: "" }],
        },
      ],
    });

    expect(effectiveOrderDue(shippedOrder, now)).toBeNull();

    const shippedSnap: Snapshot = {
      boards: [],
      stages: [],
      cards: [],
      templates: [],
      batches: [],
      orders: [shippedOrder],
      products: [],
    };
    expect(computeHomeData(shippedSnap, 7, now).kpis.overdueCount).toBe(0);
  });
});
