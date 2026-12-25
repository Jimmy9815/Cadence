import { expect, test } from "bun:test";
import { shipmentUnitMismatch } from "./shipmentUnits";

test("出货单位比较忽略空白与大小写", () => {
  expect(shipmentUnitMismatch(" P cS\t", "pcs")).toBe(false);
  expect(shipmentUnitMismatch("双", " 双 ")).toBe(false);
  expect(shipmentUnitMismatch("双", "PCS")).toBe(true);
  expect(shipmentUnitMismatch("pairs", "PCS")).toBe(true);
});

test("缺少任一单位时无需核对", () => {
  expect(shipmentUnitMismatch("  ", "pcs")).toBe(false);
  expect(shipmentUnitMismatch("双", "")).toBe(false);
  expect(shipmentUnitMismatch(undefined, "双")).toBe(false);
  expect(shipmentUnitMismatch("双", undefined)).toBe(false);
});
