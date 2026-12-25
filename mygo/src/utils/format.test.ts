import { expect, test } from "bun:test";
import { MAX_ORDER_QTY, orderQtyError, parseQty } from "./format";

test("订购数允许上限，拒绝超限、非法分组和低于已制作数的值", () => {
  expect(orderQtyError(parseQty("1,000,000,000"), 0)).toBeNull();
  expect(orderQtyError(MAX_ORDER_QTY + 1, 0)).toBe("订购数不能超过 10 亿。");
  expect(orderQtyError(parseQty("1,5"), 0)).toBe("须大于 0");
  expect(orderQtyError(3, 4)).toBe("不可低于已制作数");
});
