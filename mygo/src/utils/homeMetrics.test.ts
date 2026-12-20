import { describe, expect, test } from "bun:test";
import type { ProductionOrder, Snapshot } from "../api/client";
import { computeHomeData, effectiveOrderDue } from "./homeMetrics";
import { daysLeft, formatISODay, formatShortDate, orderMetrics } from "./format";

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
});
