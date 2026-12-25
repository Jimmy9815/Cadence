import { expect, test } from "bun:test";
import { acquireConfirmModal, hasActiveConfirmModal } from "./overlayStack";

test("嵌套确认框乱序卸载或重复释放时，最后一层关闭前始终隔离快捷键", () => {
  expect(hasActiveConfirmModal()).toBe(false);
  const releaseFirst = acquireConfirmModal();
  expect(hasActiveConfirmModal()).toBe(true);
  const releaseSecond = acquireConfirmModal();
  releaseFirst();
  releaseFirst();
  expect(hasActiveConfirmModal()).toBe(true);
  releaseSecond();
  expect(hasActiveConfirmModal()).toBe(false);
});
