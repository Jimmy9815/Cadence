import { expect, test } from "bun:test";
import {
  MAX_ORDER_QTY, itemPending, itemStock, newEmptyOrder, newEmptyOrderItem,
  orderMetrics, orderPercent, orderQtyError, parseQty,
} from "./format";

test("订购数允许上限，拒绝超限、非法分组和低于已制作数的值", () => {
  expect(orderQtyError(parseQty("1,000,000,000"), 0)).toBeNull();
  expect(orderQtyError(MAX_ORDER_QTY + 1, 0)).toBe("订购数不能超过 10 亿。");
  expect(orderQtyError(parseQty("1,5"), 0)).toBe("须大于 0");
  expect(orderQtyError(3, 4)).toBe("不可低于已制作数");
});

test("小数分批出齐后无库存、无逾期，真实欠货仍保留", () => {
  const item = newEmptyOrderItem();
  item.ordered = item.produced = 0.8;
  item.allocations = [0.7, 0.1].map((quantity, i) => ({
    id: String(i), batchID: String(i), quantity, mode: "manual", notes: "",
  }));
  const order = { ...newEmptyOrder(), due: "2000-01-01", items: [item] };
  const metrics = orderMetrics(order);
  expect(itemStock(item)).toBe(0);
  expect(metrics.stock).toBe(0);
  expect(metrics.overdue).toBe(false);
  expect(metrics.isFullyShipped).toBe(true);
  expect(orderPercent(metrics.shipped, metrics.total)).toBe("100%");
  expect(itemPending({ ...item, produced: 0.7 + 0.1 })).toBe(0);

  item.allocations[1]!.quantity = 0.099999;
  const partial = orderMetrics(order);
  expect(itemStock(item).toFixed(6)).toBe("0.000001");
  expect(partial.overdue).toBe(true);
  expect(partial.isFullyShipped).toBe(false);
  expect(orderPercent(partial.shipped, item.ordered)).toBe("99%");
});
