import { expect, test } from "bun:test";
import { subscribeDataChanges } from "./client";

test("SSE 首次就绪不重复刷新，断线后就绪立即补拉", () => {
  const original = { window: globalThis.window, EventSource: globalThis.EventSource };
  let stream!: TestStream;
  class TestStream extends EventTarget {
    onerror?: () => void;
    constructor() {
      super();
      stream = this;
    }
    close() {}
  }
  Object.assign(globalThis, { window: globalThis, EventSource: TestStream });
  let changes = 0;
  const stop = subscribeDataChanges(() => changes++);
  try {
    stream.dispatchEvent(new Event("ready"));
    expect(changes).toBe(0);
    stream.onerror?.();
    stream.dispatchEvent(new Event("ready"));
    expect(changes).toBe(1);
    stream.dispatchEvent(new Event("changed"));
    expect(changes).toBe(2);
  } finally {
    stop();
    Object.assign(globalThis, original);
  }
});
