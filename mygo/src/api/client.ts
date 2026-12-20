import { isMyGo } from "mygo-runtime";
import {
  Cadence as MyGoCadence,
  Desktop as MyGoDesktop,
  events as mygoEvents,
  type AIParseOrderSheetsRequest,
  type AIParseOrderTextRequest,
  type AIParseShipmentSheetsRequest,
  type AIParseShipmentTextRequest,
  type AIParseShipmentTextResponse,
  type Board,
  type CommitImportedOrdersRequest,
  type CommitImportedOrdersResponse,
  type CompleteLinkedCardsResponse,
  type CreateBoardRequest,
  type DesktopInfo,
  type DetectMappingRequest,
  type ImportShipmentsRequest,
  type LinkCardRequest,
  type MoveCardRequest,
  type OrderMapping,
  type OrderParseBatch,
  type ParsedFileResult,
  type PickedAttachment,
  type Preferences,
  type PreviewLocalOrdersRequest,
  type PreviewResult,
  type ProduceRequest,
  type ProductionOrder,
  type ResolvedKey,
  type RestoreBackupRequest,
  type SaveCardRequest,
  type SaveOrderItemRequest,
  type SaveOrderRequest,
  type ShipStockRequest,
  type ShipmentParseBatch,
  type Snapshot,
  type SnapshotResponse,
  type Stage,
  type UndoShipmentRequest,
} from "../mygo";

export type {
  AIParseOrderSheetsRequest,
  AIParseOrderTextRequest,
  AIParseShipmentSheetsRequest,
  AIParseShipmentTextRequest,
  AIParseShipmentTextResponse,
  Attachment,
  Board,
  BoardKind,
  Card,
  CardOrderLink,
  CheckItem,
  ChunkFailure,
  CommitImportedOrdersRequest,
  CommitImportedOrdersResponse,
  CommitOrderEntry,
  CompleteLinkedCardsResponse,
  CreateBoardRequest,
  DesktopInfo,
  DetectMappingRequest,
  ImportSheet,
  ImportShipmentsRequest,
  ImportTemplate,
  LinkCardRequest,
  MoveCardRequest,
  OrderImportMode,
  OrderItem,
  OrderMapping,
  OrderParseBatch,
  ParsedFileResult,
  ParsedShipment,
  ParsedShipmentLine,
  PickedAttachment,
  Preferences,
  PreviewLocalOrdersRequest,
  PreviewResult,
  Priority,
  ProduceRequest,
  ProductionLog,
  ProductionOrder,
  ResolvedKey,
  RestoreBackupRequest,
  SaveCardRequest,
  SaveOrderItemRequest,
  SaveOrderRequest,
  ShipStockRequest,
  ShipmentAllocation,
  ShipmentBatch,
  ShipmentLineInput,
  ShipmentParseBatch,
  Snapshot,
  SnapshotResponse,
  Stage,
  UndoShipmentRequest,
} from "../mygo";

const REMOTE_URL_KEY = "cadence.remoteServerURL";

export function isMyGoRuntime(): boolean {
  return isMyGo();
}

export function getRemoteServerURL(): string {
  try {
    const saved = localStorage.getItem(REMOTE_URL_KEY)?.trim() ?? "";
    if (saved) return saved.replace(/\/+$/, "");
  } catch {
    // ignore
  }
  const envURL = (import.meta.env.VITE_API_BASE as string | undefined)?.trim() ?? "";
  return envURL.replace(/\/+$/, "");
}

export function setRemoteServerURL(url: string): void {
  const clean = url.trim().replace(/\/+$/, "");
  try {
    if (clean) localStorage.setItem(REMOTE_URL_KEY, clean);
    else localStorage.removeItem(REMOTE_URL_KEY);
  } catch {
    // ignore
  }
}

export function activeTransportMode(): "mygo-local" | "http-remote" | "http-web" {
  if (getRemoteServerURL()) return "http-remote";
  if (isMyGoRuntime()) return "mygo-local";
  return "http-web";
}

function useHTTP(): boolean {
  return activeTransportMode() !== "mygo-local";
}

function apiBase(): string {
  return getRemoteServerURL();
}

async function httpReq<T>(method: string, path: string, body?: unknown): Promise<T> {
  const res = await fetch(`${apiBase()}${path}`, {
    method,
    headers: body !== undefined ? { "Content-Type": "application/json" } : undefined,
    body: body !== undefined ? JSON.stringify(body) : undefined,
  });
  const text = await res.text();
  let data: unknown = undefined;
  if (text) {
    try {
      data = JSON.parse(text);
    } catch {
      if (!res.ok) throw new Error(text);
    }
  }
  if (!res.ok) {
    const errMsg =
      (data && typeof data === "object" && "error" in data && typeof (data as { error?: unknown }).error === "string"
        ? (data as { error: string }).error
        : null) || `请求失败 (${res.status})`;
    throw new Error(errMsg);
  }
  return data as T;
}

export async function fileToBase64(file: File): Promise<string> {
  const buf = await file.arrayBuffer();
  const bytes = new Uint8Array(buf);
  let binary = "";
  const chunk = 0x8000;
  for (let i = 0; i < bytes.length; i += chunk) {
    binary += String.fromCharCode(...bytes.subarray(i, i + chunk));
  }
  return btoa(binary);
}

export const cadenceAPI = {
  getSnapshot: (): Promise<SnapshotResponse> =>
    useHTTP() ? httpReq("GET", "/api/v1/snapshot") : MyGoCadence.getSnapshot(),

  getDataVersion: async (): Promise<number> => {
    if (useHTTP()) {
      const r = await httpReq<{ dataVersion: number }>("GET", "/api/v1/version");
      return r.dataVersion;
    }
    return MyGoCadence.getDataVersion();
  },

  createBoard: (req: CreateBoardRequest): Promise<Board> =>
    useHTTP() ? httpReq("POST", "/api/v1/boards", req) : MyGoCadence.createBoard(req),

  renameBoard: (boardID: string, name: string): Promise<Snapshot> =>
    useHTTP() ? httpReq("POST", "/api/v1/boards/rename", { boardID, name }) : MyGoCadence.renameBoard(boardID, name),

  setDefaultBoard: (boardID: string): Promise<Snapshot> =>
    useHTTP() ? httpReq("POST", "/api/v1/boards/default", { boardID }) : MyGoCadence.setDefaultBoard(boardID),

  removeBoard: (boardID: string): Promise<Snapshot> =>
    useHTTP() ? httpReq("POST", "/api/v1/boards/remove", { boardID }) : MyGoCadence.removeBoard(boardID),

  setArchiveDays: (boardID: string, days: number): Promise<Snapshot> =>
    useHTTP()
      ? httpReq("POST", "/api/v1/boards/archive-days", { boardID, days })
      : MyGoCadence.setArchiveDays(boardID, days),

  saveStage: (stage: Stage): Promise<Snapshot> =>
    useHTTP() ? httpReq("POST", "/api/v1/stages/save", stage) : MyGoCadence.saveStage(stage),

  removeStage: (stage: Stage): Promise<Snapshot> =>
    useHTTP() ? httpReq("POST", "/api/v1/stages/remove", stage) : MyGoCadence.removeStage(stage),

  applyCardDraft: (req: SaveCardRequest): Promise<Snapshot> =>
    useHTTP() ? httpReq("POST", "/api/v1/cards/draft", req) : MyGoCadence.applyCardDraft(req),

  quickCreateCard: (boardID: string, stageID: string, title: string): Promise<Snapshot> =>
    useHTTP()
      ? httpReq("POST", "/api/v1/cards/quick-create", { boardID, stageID, title })
      : MyGoCadence.quickCreateCard(boardID, stageID, title),

  updateCardQuick: (req: MoveCardRequest): Promise<Snapshot> =>
    useHTTP() ? httpReq("POST", "/api/v1/cards/quick-update", req) : MyGoCadence.updateCardQuick(req),

  removeClient: (name: string): Promise<Snapshot> =>
    useHTTP() ? httpReq("POST", "/api/v1/library/remove-client", { name }) : MyGoCadence.removeClient(name),

  removeBrand: (name: string): Promise<Snapshot> =>
    useHTTP() ? httpReq("POST", "/api/v1/library/remove-brand", { name }) : MyGoCadence.removeBrand(name),

  removeTag: (name: string): Promise<Snapshot> =>
    useHTTP() ? httpReq("POST", "/api/v1/library/remove-tag", { name }) : MyGoCadence.removeTag(name),

  saveOrder: (req: SaveOrderRequest): Promise<Snapshot> =>
    useHTTP() ? httpReq("POST", "/api/v1/orders/save", req) : MyGoCadence.saveOrder(req),

  deleteOrder: (order: ProductionOrder): Promise<Snapshot> =>
    useHTTP() ? httpReq("POST", "/api/v1/orders/delete", order) : MyGoCadence.deleteOrder(order),

  saveOrderItem: (req: SaveOrderItemRequest): Promise<Snapshot> =>
    useHTTP() ? httpReq("POST", "/api/v1/orders/item", req) : MyGoCadence.saveOrderItem(req),

  produce: (req: ProduceRequest): Promise<Snapshot> =>
    useHTTP() ? httpReq("POST", "/api/v1/orders/produce", req) : MyGoCadence.produce(req),

  undoProduction: (logID: string): Promise<Snapshot> =>
    useHTTP() ? httpReq("POST", "/api/v1/orders/undo-produce", { logID }) : MyGoCadence.undoProduction(logID),

  shipStock: (req: ShipStockRequest): Promise<Snapshot> =>
    useHTTP() ? httpReq("POST", "/api/v1/orders/ship-stock", req) : MyGoCadence.shipStock(req),

  undoShipment: (req: UndoShipmentRequest): Promise<Snapshot> =>
    useHTTP() ? httpReq("POST", "/api/v1/orders/undo-ship", req) : MyGoCadence.undoShipment(req),

  importShipments: (req: ImportShipmentsRequest): Promise<Snapshot> =>
    useHTTP() ? httpReq("POST", "/api/v1/orders/import-shipments", req) : MyGoCadence.importShipments(req),

  linkCard: (req: LinkCardRequest): Promise<Snapshot> =>
    useHTTP() ? httpReq("POST", "/api/v1/orders/link-card", req) : MyGoCadence.linkCard(req),

  generateCard: (order: ProductionOrder): Promise<Snapshot> =>
    useHTTP() ? httpReq("POST", "/api/v1/orders/generate-card", order) : MyGoCadence.generateCard(order),

  completeLinkedCards: (orderID: string): Promise<CompleteLinkedCardsResponse> =>
    useHTTP()
      ? httpReq("POST", "/api/v1/orders/complete-linked-cards", { orderID })
      : MyGoCadence.completeLinkedCards(orderID),

  parseUploadedFile: (fileName: string, contentBase64: string): Promise<ParsedFileResult> =>
    useHTTP()
      ? httpReq("POST", "/api/v1/import/parse-file", { fileName, contentBase64 })
      : MyGoCadence.parseUploadedFile(fileName, contentBase64),

  parseLocalFile: (filePath: string): Promise<ParsedFileResult> => MyGoCadence.parseLocalFile(filePath),

  detectMapping: (req: DetectMappingRequest): Promise<OrderMapping> =>
    useHTTP() ? httpReq("POST", "/api/v1/import/detect-mapping", req) : MyGoCadence.detectMapping(req),

  previewLocalOrders: (req: PreviewLocalOrdersRequest): Promise<PreviewResult> =>
    useHTTP() ? httpReq("POST", "/api/v1/import/preview-local", req) : MyGoCadence.previewLocalOrders(req),

  commitImportedOrders: (req: CommitImportedOrdersRequest): Promise<CommitImportedOrdersResponse> =>
    useHTTP() ? httpReq("POST", "/api/v1/import/commit-orders", req) : MyGoCadence.commitImportedOrders(req),

  aiParseOrderText: (req: AIParseOrderTextRequest): Promise<PreviewResult> =>
    useHTTP() ? httpReq("POST", "/api/v1/ai/parse-order-text", req) : MyGoCadence.aiParseOrderText(req),

  aiParseOrderSheets: (req: AIParseOrderSheetsRequest): Promise<OrderParseBatch> =>
    useHTTP() ? httpReq("POST", "/api/v1/ai/parse-order-sheets", req) : MyGoCadence.aiParseOrderSheets(req),

  aiRetryOrderBatch: (batch: OrderParseBatch): Promise<OrderParseBatch> =>
    useHTTP() ? httpReq("POST", "/api/v1/ai/retry-order-batch", batch) : MyGoCadence.aiRetryOrderBatch(batch),

  aiParseShipmentText: (req: AIParseShipmentTextRequest): Promise<AIParseShipmentTextResponse> =>
    useHTTP() ? httpReq("POST", "/api/v1/ai/parse-shipment-text", req) : MyGoCadence.aiParseShipmentText(req),

  aiParseShipmentSheets: (req: AIParseShipmentSheetsRequest): Promise<ShipmentParseBatch> =>
    useHTTP() ? httpReq("POST", "/api/v1/ai/parse-shipment-sheets", req) : MyGoCadence.aiParseShipmentSheets(req),

  aiRetryShipmentBatch: (batch: ShipmentParseBatch): Promise<ShipmentParseBatch> =>
    useHTTP() ? httpReq("POST", "/api/v1/ai/retry-shipment-batch", batch) : MyGoCadence.aiRetryShipmentBatch(batch),

  checkDuplicateShipment: async (sourceHash: string, pastedText: string): Promise<string> => {
    if (useHTTP()) {
      const r = await httpReq<{ warning: string }>("POST", "/api/v1/import/check-duplicate-shipment", {
        sourceHash,
        pastedText,
      });
      return r.warning;
    }
    return MyGoCadence.checkDuplicateShipment(sourceHash, pastedText);
  },

  computeTextHash: async (text: string): Promise<string> => {
    if (useHTTP()) {
      const r = await httpReq<{ hash: string }>("POST", "/api/v1/import/text-hash", { text });
      return r.hash;
    }
    return MyGoCadence.computeTextHash(text);
  },

  exportBackupJSON: async (): Promise<string> => {
    if (useHTTP()) {
      const r = await httpReq<{ rawJSON: string }>("GET", "/api/v1/backup/export");
      return r.rawJSON;
    }
    return MyGoCadence.exportBackupJSON();
  },

  restoreBackupJSON: (req: RestoreBackupRequest): Promise<Snapshot> =>
    useHTTP() ? httpReq("POST", "/api/v1/backup/restore", req) : MyGoCadence.restoreBackupJSON(req),

  getPreferences: (): Promise<Preferences> =>
    useHTTP() ? httpReq("GET", "/api/v1/preferences") : MyGoCadence.getPreferences(),

  savePreferences: (p: Preferences): Promise<Preferences> =>
    useHTTP() ? httpReq("PUT", "/api/v1/preferences", p) : MyGoCadence.savePreferences(p),

  getDeepSeekKeyStatus: (): Promise<ResolvedKey> =>
    useHTTP() ? httpReq("GET", "/api/v1/deepseek/key-status") : MyGoCadence.getDeepSeekKeyStatus(),

  saveDeepSeekKey: (key: string): Promise<ResolvedKey> =>
    useHTTP() ? httpReq("POST", "/api/v1/deepseek/key", { key }) : MyGoCadence.saveDeepSeekKey(key),

  testDeepSeekConnection: async (): Promise<void> => {
    if (useHTTP()) {
      await httpReq("POST", "/api/v1/deepseek/test");
      return;
    }
    await MyGoCadence.testDeepSeekConnection();
  },
};

export const desktopAPI = {
  info: async (): Promise<DesktopInfo> => {
    if (!isMyGoRuntime()) {
      return {
        os: "web",
        arch: "browser",
        version: "2.0.0",
        isDesktop: false,
        hotkeyAvailable: false,
        openAtLogin: false,
        dbPath: getRemoteServerURL() || window.location.origin,
      };
    }
    return MyGoDesktop.info();
  },

  applyDesktopSettings: async (p: Preferences): Promise<DesktopInfo> => {
    if (!isMyGoRuntime()) return desktopAPI.info();
    return MyGoDesktop.applyDesktopSettings(p);
  },

  setOpenAtLogin: async (enabled: boolean): Promise<boolean> => {
    if (!isMyGoRuntime()) return false;
    return MyGoDesktop.setOpenAtLogin(enabled);
  },

  pickAttachments: async (directories: boolean): Promise<PickedAttachment[]> => {
    if (!isMyGoRuntime()) return [];
    return MyGoDesktop.pickAttachments(directories);
  },

  pickSpreadsheet: async (): Promise<string> => {
    if (!isMyGoRuntime()) return "";
    return MyGoDesktop.pickSpreadsheet();
  },

  exportBackupDialog: async (): Promise<string> => {
    if (isMyGoRuntime() && !useHTTP()) {
      return MyGoDesktop.exportBackupDialog();
    }
    const raw = await cadenceAPI.exportBackupJSON();
    const blob = new Blob([raw], { type: "application/json;charset=utf-8" });
    const url = URL.createObjectURL(blob);
    const a = document.createElement("a");
    const stamp = new Date().toISOString().replace(/[-:T]/g, "").slice(0, 15);
    a.href = url;
    a.download = `Cadence-${stamp}.json`;
    document.body.appendChild(a);
    a.click();
    a.remove();
    URL.revokeObjectURL(url);
    return a.download;
  },

  pickBackupJSON: async (): Promise<string> => {
    if (isMyGoRuntime()) {
      return MyGoDesktop.pickBackupJSON();
    }
    return new Promise((resolve) => {
      const input = document.createElement("input");
      input.type = "file";
      input.accept = ".json,application/json";
      input.onchange = async () => {
        const f = input.files?.[0];
        if (!f) {
          resolve("");
          return;
        }
        resolve(await f.text());
      };
      input.click();
    });
  },

  openPath: async (path: string): Promise<void> => {
    if (!isMyGoRuntime()) throw new Error("网页端暂不支持直接打开本机文件路径，请在桌面端使用。");
    return MyGoDesktop.openPath(path);
  },

  revealPath: async (path: string): Promise<void> => {
    if (!isMyGoRuntime()) throw new Error("网页端暂不支持在访达中显示。");
    return MyGoDesktop.revealPath(path);
  },

  previewPath: async (path: string): Promise<void> => {
    if (!isMyGoRuntime()) throw new Error("网页端暂不支持本机快速预览。");
    return MyGoDesktop.previewPath(path);
  },

  openExternal: async (url: string): Promise<void> => {
    if (isMyGoRuntime()) return MyGoDesktop.openExternal(url);
    window.open(url, "_blank", "noopener,noreferrer");
  },
};

export function subscribeDataChanges(onChanged: () => void): () => void {
  const cleanups: (() => void)[] = [];
  if (isMyGoRuntime() && !useHTTP()) {
    cleanups.push(mygoEvents.dataChanged.on(() => onChanged()));
  } else {
    try {
      const es = new EventSource(`${apiBase()}/api/v1/events`);
      es.addEventListener("changed", () => onChanged());
      cleanups.push(() => es.close());
    } catch {
      const timer = window.setInterval(onChanged, 4000);
      cleanups.push(() => window.clearInterval(timer));
    }
  }
  return () => {
    for (const off of cleanups) off();
  };
}

export function subscribeDesktopEvents(handlers: {
  onQuickCapture?: () => void;
  onOpenSettings?: (page: string) => void;
}): () => void {
  if (!isMyGoRuntime()) return () => {};
  const offs: (() => void)[] = [];
  if (handlers.onQuickCapture) {
    offs.push(mygoEvents.openQuickCapture.on(() => handlers.onQuickCapture?.()));
  }
  if (handlers.onOpenSettings) {
    offs.push(mygoEvents.openSettings.on((page) => handlers.onOpenSettings?.(page)));
  }
  return () => {
    for (const off of offs) off();
  };
}
