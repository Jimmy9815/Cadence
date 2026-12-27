import { isMyGo } from "mygo-runtime";
import {
  Cadence as MyGoCadence,
  Desktop as MyGoDesktop,
  events as mygoEvents,
  type AIParseCardTextRequest,
  type AIParseOrderSheetsRequest,
  type AIParseOrderTextRequest,
  type AIParseProductionTextRequest,
  type AIParseShipmentSheetsRequest,
  type AIParseShipmentTextRequest,
  type AIParseShipmentTextResponse,
  type BatchUpdateProductsRequest,
  type BindOrderItemProductRequest,
  type Board,
  type CommitImportedOrdersRequest,
  type CommitImportedOrdersResponse,
  type CompleteLinkedCardsResponse,
  type CreateBoardRequest,
  type DesktopInfo,
  type DetectMappingRequest,
  type ExtractImageTextRequest,
  type ExtractProductsResponse,
  type ImageOCRResult,
  type ImportShipmentsRequest,
  type LinkCardRequest,
  type LinkProductCardRequest,
  type MergeProductsRequest,
  type MoveCardRequest,
  type OrderMapping,
  type OrderParseBatch,
  type ParsedCardDraft,
  type ParsedFileResult,
  type ParsedProductionLine,
  type ParsedProductionResult,
  type PickedAttachment,
  type PickedImage,
  type Preferences,
  type PreviewLocalOrdersRequest,
  type PreviewResult,
  type ProduceBatchRequest,
  type ProduceRequest,
  type Product,
  type ProductCardLink,
  type ProductImage,
  type ProductImagePayload,
  type ProductStatus,
  type ProductVariant,
  type ProductionOrder,
  type RemoteConfig,
  type ReorderProductVariantsRequest,
  type ResolvedKey,
  type RestoreBackupRequest,
  type SaveCardRequest,
  type SaveOrderItemRequest,
  type SaveOrderRequest,
  type SaveProductRequest,
  type SaveProductResponse,
  type SaveProductVariantRequest,
  type SaveProductVariantResponse,
  type ShipStockRequest,
  type ShipmentParseBatch,
  type Snapshot,
  type SnapshotResponse,
  type Stage,
  type UndoShipmentRequest,
  type UpdateCheckResult,
  type UpdateProductImageRequest,
  type UpdateProgressPayload,
  type UploadProductImageRequest,
  type UploadProductImageResponse,
} from "../mygo";

export type {
  AIParseCardTextRequest,
  AIParseOrderSheetsRequest,
  AIParseOrderTextRequest,
  AIParseProductionTextRequest,
  AIParseShipmentSheetsRequest,
  AIParseShipmentTextRequest,
  AIParseShipmentTextResponse,
  Attachment,
  BatchUpdateProductsRequest,
  BindOrderItemProductRequest,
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
  ExtractImageTextRequest,
  ExtractProductsResponse,
  ImageOCRResult,
  ImportSheet,
  ImportShipmentsRequest,
  ImportTemplate,
  LinkCardRequest,
  LinkProductCardRequest,
  MergeProductsRequest,
  MoveCardRequest,
  OrderImportMode,
  OrderItem,
  OrderMapping,
  OrderParseBatch,
  ParsedCardDraft,
  ParsedFileResult,
  ParsedProductionLine,
  ParsedProductionResult,
  ParsedShipment,
  ParsedShipmentLine,
  PickedAttachment,
  PickedImage,
  Preferences,
  PreviewLocalOrdersRequest,
  PreviewResult,
  Priority,
  ProduceBatchRequest,
  ProduceRequest,
  Product,
  ProductCardLink,
  ProductImage,
  ProductImagePayload,
  ProductStatus,
  ProductVariant,
  ProductionLog,
  ProductionOrder,
  RemoteConfig,
  ReorderProductVariantsRequest,
  ResolvedKey,
  RestoreBackupRequest,
  SaveCardRequest,
  SaveOrderItemRequest,
  SaveOrderRequest,
  SaveProductRequest,
  SaveProductResponse,
  SaveProductVariantRequest,
  SaveProductVariantResponse,
  ShipStockRequest,
  ShipmentAllocation,
  ShipmentBatch,
  ShipmentLineInput,
  ShipmentParseBatch,
  Snapshot,
  SnapshotResponse,
  Stage,
  UndoShipmentRequest,
  UpdateCheckResult,
  UpdateProductImageRequest,
  UpdateProgressPayload,
  UploadProductImageRequest,
  UploadProductImageResponse,
} from "../mygo";

const REMOTE_URL_KEY = "cadence.remoteServerURL";
const REMOTE_TOKEN_KEY = "cadence.remoteServerToken";
const CLIENT_UI_PREFS_KEY = "cadence.clientUIPrefs";

type LocalPrefKey =
  | "appearance"
  | "defaultSection"
  | "sidebarVisible"
  | "stageSorts"
  | "globalHotkeyEnabled"
  | "showMenuBarExtra"
  | "notificationsEnabled"
  | "reminderLeadDays"
  | "menuBarUpcomingDays";

const LOCAL_PREF_KEYS: readonly LocalPrefKey[] = [
  "appearance",
  "defaultSection",
  "sidebarVisible",
  "stageSorts",
  "globalHotkeyEnabled",
  "showMenuBarExtra",
  "notificationsEnabled",
  "reminderLeadDays",
  "menuBarUpcomingDays",
];

function readBrowserLocalPrefs(): Partial<Preferences> {
  try {
    const raw = localStorage.getItem(CLIENT_UI_PREFS_KEY);
    if (!raw) return {};
    const parsed = JSON.parse(raw);
    if (!parsed || typeof parsed !== "object") return {};
    const out: Partial<Preferences> = {};
    for (const k of LOCAL_PREF_KEYS) {
      if (k in parsed && parsed[k] !== undefined) {
        (out as Record<string, unknown>)[k] = parsed[k];
      }
    }
    return out;
  } catch {
    return {};
  }
}

function writeBrowserLocalPrefs(next: Preferences): void {
  const payload: Record<string, unknown> = {};
  for (const k of LOCAL_PREF_KEYS) {
    payload[k] = next[k];
  }
  try {
    localStorage.setItem(CLIENT_UI_PREFS_KEY, JSON.stringify(payload));
  } catch {
    // ignore storage quota / private mode errors
  }
}

function mergeRemoteAndLocalPrefs(remote: Preferences, local: Partial<Preferences>): Preferences {
  const merged: Preferences = { ...remote };
  for (const k of LOCAL_PREF_KEYS) {
    if (local[k] !== undefined) {
      (merged as unknown as Record<string, unknown>)[k] = local[k];
    }
  }
  if (!merged.stageSorts) merged.stageSorts = {};
  return merged;
}

export function isMyGoRuntime(): boolean {
  return isMyGo();
}

// On desktop (MyGo runtime), remote URL & token are persisted securely in Go prefs + OS Keychain,
// kept only in memory on the frontend so plaintext tokens are never left in WebView localStorage.
let desktopHydrated = false;
let desktopRemoteURL = "";
let desktopRemoteToken = "";

function readLegacyStorage(key: string): string {
  try {
    return localStorage.getItem(key)?.trim() ?? "";
  } catch {
    return "";
  }
}

function clearLegacyRemoteStorage(): void {
  try {
    localStorage.removeItem(REMOTE_URL_KEY);
    localStorage.removeItem(REMOTE_TOKEN_KEY);
  } catch {
    // ignore
  }
}

/**
 * Hydrates remote transport state on desktop from Go prefs + OS Keychain,
 * performing a transparent one-time migration from legacy WebView localStorage if present.
 */
export async function hydrateDesktopTransport(): Promise<void> {
  if (!isMyGoRuntime()) return;
  try {
    const cfg = await MyGoDesktop.getRemoteConfig();
    if (cfg.url) {
      desktopRemoteURL = cfg.url.trim().replace(/\/+$/, "");
      desktopRemoteToken = cfg.token?.trim() ?? "";
      desktopHydrated = true;
      clearLegacyRemoteStorage();
      return;
    }
    const legacyURL = readLegacyStorage(REMOTE_URL_KEY);
    const legacyToken = readLegacyStorage(REMOTE_TOKEN_KEY);
    if (legacyURL) {
      try {
        const migrated = await MyGoDesktop.configureRemote(legacyURL, legacyToken);
        desktopRemoteURL = migrated.url.trim().replace(/\/+$/, "");
        desktopRemoteToken = migrated.token?.trim() ?? "";
        clearLegacyRemoteStorage();
      } catch {
        desktopRemoteURL = legacyURL.replace(/\/+$/, "");
        desktopRemoteToken = legacyToken;
      }
    } else {
      desktopRemoteURL = "";
      desktopRemoteToken = "";
    }
    desktopHydrated = true;
  } catch {
    // Keep legacy fallback if desktop IPC is unavailable
  }
}

export async function configureDesktopTransport(url: string, token: string): Promise<void> {
  const cleanURL = url.trim().replace(/\/+$/, "");
  const cleanToken = token.trim();
  if (isMyGoRuntime()) {
    const saved = await MyGoDesktop.configureRemote(cleanURL, cleanToken);
    desktopRemoteURL = saved.url.trim().replace(/\/+$/, "");
    desktopRemoteToken = saved.token?.trim() ?? "";
    desktopHydrated = true;
    clearLegacyRemoteStorage();
    return;
  }
  setRemoteServerURL(cleanURL);
  setRemoteServerToken(cleanToken);
}

export function getRemoteServerURL(): string {
  if (isMyGoRuntime() && desktopHydrated) {
    return desktopRemoteURL;
  }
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
  if (isMyGoRuntime()) {
    desktopRemoteURL = clean;
    desktopHydrated = true;
    clearLegacyRemoteStorage();
    return;
  }
  try {
    if (clean) localStorage.setItem(REMOTE_URL_KEY, clean);
    else localStorage.removeItem(REMOTE_URL_KEY);
  } catch {
    // ignore
  }
}

export function getRemoteServerToken(): string {
  if (isMyGoRuntime() && desktopHydrated) {
    return desktopRemoteToken;
  }
  try {
    return localStorage.getItem(REMOTE_TOKEN_KEY)?.trim() ?? "";
  } catch {
    return "";
  }
}

export function setRemoteServerToken(token: string): void {
  const clean = token.trim();
  if (isMyGoRuntime()) {
    desktopRemoteToken = clean;
    desktopHydrated = true;
    clearLegacyRemoteStorage();
    return;
  }
  try {
    if (clean) localStorage.setItem(REMOTE_TOKEN_KEY, clean);
    else localStorage.removeItem(REMOTE_TOKEN_KEY);
  } catch {
    // ignore
  }
}

export function normalizeServerURL(raw: string): string {
  const clean = raw.trim().replace(/\/+$/, "");
  if (!clean) return "";
  let parsed: URL;
  try {
    parsed = new URL(clean);
  } catch {
    throw new Error("服务端地址格式无效，请以 http:// 或 https:// 开头");
  }
  if (parsed.protocol !== "http:" && parsed.protocol !== "https:") {
    throw new Error("服务端地址仅支持 http:// 或 https:// 协议");
  }
  return clean;
}

export async function verifyServerConnection(rawURL: string, token = ""): Promise<string> {
  const base = normalizeServerURL(rawURL);
  if (!base) return "";
  const headers: Record<string, string> = {};
  const cleanToken = token.trim();
  if (cleanToken) {
    headers["Authorization"] = `Bearer ${cleanToken}`;
  }
  let healthRes: Response;
  try {
    healthRes = await fetch(`${base}/api/v1/health`, { method: "GET" });
  } catch {
    throw new Error(`无法连接服务端：${base}`);
  }
  if (!healthRes.ok) {
    throw new Error(`服务端健康检查失败 (${healthRes.status})`);
  }
  const verRes = await fetch(`${base}/api/v1/version`, { method: "GET", headers });
  if (verRes.status === 401) {
    throw new Error("服务端已启用鉴权，请填写正确的访问令牌");
  }
  if (!verRes.ok) {
    throw new Error(`服务端校验失败 (${verRes.status})`);
  }
  return base;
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
  const headers: Record<string, string> = {};
  if (body !== undefined) {
    headers["Content-Type"] = "application/json";
  }
  const token = getRemoteServerToken();
  if (token) {
    headers["Authorization"] = `Bearer ${token}`;
  }
  const res = await fetch(`${apiBase()}${path}`, {
    method,
    headers: Object.keys(headers).length > 0 ? headers : undefined,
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
  if (method !== "GET" && isMyGoRuntime()) {
    void MyGoDesktop.notifyRemoteChanged().catch(() => {});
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

  produceBatch: (req: ProduceBatchRequest): Promise<Snapshot> =>
    useHTTP() ? httpReq("POST", "/api/v1/orders/produce-batch", req) : MyGoCadence.produceBatch(req),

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

  extractImageText: (req: ExtractImageTextRequest): Promise<ImageOCRResult> =>
    useHTTP() ? httpReq("POST", "/api/v1/ai/extract-image-text", req) : MyGoCadence.extractImageText(req),

  aiParseProductionText: (req: AIParseProductionTextRequest): Promise<ParsedProductionResult> =>
    useHTTP() ? httpReq("POST", "/api/v1/ai/parse-production-text", req) : MyGoCadence.aiParseProductionText(req),

  aiParseCardText: (req: AIParseCardTextRequest): Promise<ParsedCardDraft> =>
    useHTTP() ? httpReq("POST", "/api/v1/ai/parse-card-text", req) : MyGoCadence.aiParseCardText(req),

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

  // Products Library
  saveProduct: (req: SaveProductRequest): Promise<SaveProductResponse> =>
    useHTTP() ? httpReq("POST", "/api/v1/products/save", req) : MyGoCadence.saveProduct(req),

  archiveProduct: (productID: string, archived: boolean): Promise<Snapshot> =>
    useHTTP()
      ? httpReq("POST", "/api/v1/products/archive", { productID, archived })
      : MyGoCadence.archiveProduct(productID, archived),

  setProductStarred: (productID: string, starred: boolean): Promise<Snapshot> =>
    useHTTP()
      ? httpReq("POST", "/api/v1/products/star", { productID, starred })
      : MyGoCadence.setProductStarred(productID, starred),

  batchUpdateProducts: (req: BatchUpdateProductsRequest): Promise<Snapshot> =>
    useHTTP()
      ? httpReq("POST", "/api/v1/products/batch-update", req)
      : MyGoCadence.batchUpdateProducts(req),

  deleteProduct: (productID: string): Promise<Snapshot> =>
    useHTTP()
      ? httpReq("POST", "/api/v1/products/delete", { productID })
      : MyGoCadence.deleteProduct(productID),

  saveProductVariant: (req: SaveProductVariantRequest): Promise<SaveProductVariantResponse> =>
    useHTTP() ? httpReq("POST", "/api/v1/products/variant", req) : MyGoCadence.saveProductVariant(req),

  reorderProductVariants: (req: ReorderProductVariantsRequest): Promise<Snapshot> =>
    useHTTP()
      ? httpReq("POST", "/api/v1/products/variants/reorder", req)
      : MyGoCadence.reorderProductVariants(req),

  uploadProductImage: (req: UploadProductImageRequest): Promise<UploadProductImageResponse> =>
    useHTTP()
      ? httpReq("POST", "/api/v1/products/images/upload", req)
      : MyGoCadence.uploadProductImage(req),

  updateProductImage: (req: UpdateProductImageRequest): Promise<Snapshot> =>
    useHTTP()
      ? httpReq("POST", "/api/v1/products/images/update", req)
      : MyGoCadence.updateProductImage(req),

  getProductImage: (imageID: string): Promise<ProductImagePayload> =>
    useHTTP()
      ? httpReq("GET", `/api/v1/products/images/${encodeURIComponent(imageID)}`)
      : MyGoCadence.getProductImage(imageID),

  linkProductCard: (req: LinkProductCardRequest): Promise<Snapshot> =>
    useHTTP() ? httpReq("POST", "/api/v1/products/link-card", req) : MyGoCadence.linkProductCard(req),

  bindOrderItemProduct: (req: BindOrderItemProductRequest): Promise<Snapshot> =>
    useHTTP()
      ? httpReq("POST", "/api/v1/products/bind-order-item", req)
      : MyGoCadence.bindOrderItemProduct(req),

  extractProductsFromOrders: (): Promise<ExtractProductsResponse> =>
    useHTTP()
      ? httpReq("POST", "/api/v1/products/extract-from-orders")
      : MyGoCadence.extractProductsFromOrders(),

  mergeProducts: (req: MergeProductsRequest): Promise<Snapshot> =>
    useHTTP() ? httpReq("POST", "/api/v1/products/merge", req) : MyGoCadence.mergeProducts(req),

  restoreBackupJSON: (req: RestoreBackupRequest): Promise<Snapshot> =>
    useHTTP() ? httpReq("POST", "/api/v1/backup/restore", req) : MyGoCadence.restoreBackupJSON(req),

  getPreferences: async (): Promise<Preferences> => {
    if (!useHTTP()) {
      return MyGoCadence.getPreferences();
    }
    const remote = await httpReq<Preferences>("GET", "/api/v1/preferences");
    if (isMyGoRuntime()) {
      const local = await MyGoCadence.getPreferences();
      return mergeRemoteAndLocalPrefs(remote, local);
    }
    return mergeRemoteAndLocalPrefs(remote, readBrowserLocalPrefs());
  },

  savePreferences: async (p: Preferences, patch?: Partial<Preferences>): Promise<Preferences> => {
    if (!useHTTP()) {
      return MyGoCadence.savePreferences(p);
    }
    const aiChanged =
      !patch ||
      patch.aiImportEnabled !== undefined ||
      patch.deepSeekBaseURL !== undefined ||
      patch.deepSeekModel !== undefined;
    const localChanged = !patch || LOCAL_PREF_KEYS.some((k) => patch[k] !== undefined);

    let remoteBase: Preferences | null = null;
    if (aiChanged) {
      const curRemote = await httpReq<Preferences>("GET", "/api/v1/preferences");
      remoteBase = await httpReq<Preferences>("PUT", "/api/v1/preferences", {
        ...curRemote,
        aiImportEnabled: p.aiImportEnabled,
        deepSeekBaseURL: p.deepSeekBaseURL,
        deepSeekModel: p.deepSeekModel,
      });
    }

    let localSaved: Partial<Preferences> = p;
    if (localChanged) {
      if (isMyGoRuntime()) {
        const curLocal = await MyGoCadence.getPreferences();
        const nextLocal = mergeRemoteAndLocalPrefs(curLocal, p);
        localSaved = await MyGoCadence.savePreferences(nextLocal);
      } else {
        writeBrowserLocalPrefs(p);
        localSaved = readBrowserLocalPrefs();
      }
    } else if (isMyGoRuntime()) {
      localSaved = await MyGoCadence.getPreferences();
    } else {
      localSaved = readBrowserLocalPrefs();
    }

    return mergeRemoteAndLocalPrefs(remoteBase ?? p, localSaved);
  },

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
        remoteURL: getRemoteServerURL(),
        secretsSecured: false,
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

  pickImage: async (): Promise<PickedImage | null> => {
    if (isMyGoRuntime()) {
      const picked = await MyGoDesktop.pickImage();
      return picked.contentBase64 ? picked : null;
    }
    return new Promise((resolve) => {
      let settled = false;
      const done = (val: PickedImage | null) => {
        if (settled) return;
        settled = true;
        resolve(val);
      };
      const input = document.createElement("input");
      input.type = "file";
      input.accept = "image/png,image/jpeg,image/webp,image/heic,.png,.jpg,.jpeg,.webp,.heic";
      input.oncancel = () => done(null);
      input.onchange = async () => {
        const f = input.files?.[0];
        if (!f) {
          done(null);
          return;
        }
        try {
          done({ fileName: f.name, contentBase64: await fileToBase64(f) });
        } catch {
          done(null);
        }
      };
      input.click();
    });
  },

  pickImages: async (): Promise<PickedImage[]> => {
    if (isMyGoRuntime()) {
      return MyGoDesktop.pickImages();
    }
    return new Promise((resolve) => {
      let settled = false;
      const done = (val: PickedImage[]) => {
        if (settled) return;
        settled = true;
        resolve(val);
      };
      const input = document.createElement("input");
      input.type = "file";
      input.multiple = true;
      input.accept = "image/png,image/jpeg,image/webp,image/heic,.png,.jpg,.jpeg,.webp,.heic";
      input.oncancel = () => done([]);
      input.onchange = async () => {
        const list = Array.from(input.files ?? []);
        if (!list.length) {
          done([]);
          return;
        }
        const out: PickedImage[] = [];
        for (const f of list) {
          try {
            out.push({ fileName: f.name, contentBase64: await fileToBase64(f) });
          } catch {
            // skip unreadable file
          }
        }
        done(out);
      };
      input.click();
    });
  },

  exportBackupDialog: async (): Promise<string> => {
    if (isMyGoRuntime() && !useHTTP()) {
      return MyGoDesktop.exportBackupDialog();
    }
    const raw = await cadenceAPI.exportBackupJSON();
    const blob = new Blob([raw], { type: "application/json;charset=utf-8" });
    const url = URL.createObjectURL(blob);
    const a = document.createElement("a");
    const d = new Date();
    const pad = (n: number) => String(n).padStart(2, "0");
    const stamp = `${d.getFullYear()}${pad(d.getMonth() + 1)}${pad(d.getDate())}-${pad(
      d.getHours()
    )}${pad(d.getMinutes())}${pad(d.getSeconds())}`;
    a.href = url;
    a.download = `Cadence-${stamp}.json`;
    document.body.appendChild(a);
    a.click();
    a.remove();
    window.setTimeout(() => URL.revokeObjectURL(url), 1000);
    return a.download;
  },

  pickBackupJSON: async (): Promise<string> => {
    if (isMyGoRuntime()) {
      return MyGoDesktop.pickBackupJSON();
    }
    return new Promise((resolve) => {
      let settled = false;
      const done = (val: string) => {
        if (settled) return;
        settled = true;
        resolve(val);
      };
      const input = document.createElement("input");
      input.type = "file";
      input.accept = ".json,application/json";
      input.oncancel = () => done("");
      input.onchange = async () => {
        const f = input.files?.[0];
        if (!f) {
          done("");
          return;
        }
        try {
          done(await f.text());
        } catch {
          done("");
        }
      };
      input.click();
    });
  },

  openPath: async (path: string): Promise<void> => {
    if (!isMyGoRuntime()) throw new Error("网页端暂不支持打开本机文件，请在桌面端操作");
    return MyGoDesktop.openPath(path);
  },

  revealPath: async (path: string): Promise<void> => {
    if (!isMyGoRuntime()) throw new Error("网页端暂不支持在访达中显示");
    return MyGoDesktop.revealPath(path);
  },

  previewPath: async (path: string): Promise<void> => {
    if (!isMyGoRuntime()) throw new Error("网页端暂不支持本机预览");
    return MyGoDesktop.previewPath(path);
  },

  openExternal: async (url: string): Promise<void> => {
    if (isMyGoRuntime()) return MyGoDesktop.openExternal(url);
    window.open(url, "_blank", "noopener,noreferrer");
  },

  getUpdateStatus: async (): Promise<UpdateCheckResult> => {
    if (!isMyGoRuntime()) {
      return {
        currentVersion: "2.0.0",
        autoEnabled: false,
        available: false,
        canAutoInstall: false,
        message: "网页版随服务端部署自动更新",
      };
    }
    return MyGoDesktop.getUpdateStatus();
  },

  checkForUpdates: async (): Promise<UpdateCheckResult> => {
    if (!isMyGoRuntime()) {
      return {
        currentVersion: "2.0.0",
        autoEnabled: false,
        available: false,
        canAutoInstall: false,
        message: "网页版随服务端部署自动更新",
      };
    }
    return MyGoDesktop.checkForUpdates();
  },

  installUpdate: async (): Promise<void> => {
    if (!isMyGoRuntime()) return;
    return MyGoDesktop.installUpdate();
  },

  relaunchApp: async (): Promise<void> => {
    if (!isMyGoRuntime()) return;
    return MyGoDesktop.relaunchApp();
  },
};

export function subscribeUpdateProgress(
  onProgress: (p: UpdateProgressPayload) => void
): () => void {
  if (!isMyGoRuntime()) return () => {};
  return mygoEvents.updateProgress.on(onProgress);
}

export function subscribeDataChanges(onChanged: () => void): () => void {
  const cleanups: (() => void)[] = [];
  if (isMyGoRuntime() && !useHTTP()) {
    cleanups.push(mygoEvents.dataChanged.on(() => onChanged()));
  } else {
    let fallbackTimer: number | null = null;
    const ensureFallbackPolling = () => {
      if (fallbackTimer === null) {
        fallbackTimer = window.setInterval(onChanged, 4000);
      }
    };
    const stopFallbackPolling = () => {
      if (fallbackTimer !== null) {
        window.clearInterval(fallbackTimer);
        fallbackTimer = null;
      }
    };
    try {
      const token = getRemoteServerToken();
      const query = token ? `?token=${encodeURIComponent(token)}` : "";
      const es = new EventSource(`${apiBase()}/api/v1/events${query}`);
      let connectedBefore = false;
      es.addEventListener("ready", () => {
        const reconnect = connectedBefore || fallbackTimer !== null;
        connectedBefore = true;
        stopFallbackPolling();
        if (reconnect) onChanged();
      });
      es.addEventListener("changed", () => {
        onChanged();
        if (isMyGoRuntime()) {
          void MyGoDesktop.notifyRemoteChanged().catch(() => {});
        }
      });
      es.onerror = () => ensureFallbackPolling();
      cleanups.push(() => {
        stopFallbackPolling();
        es.close();
      });
    } catch {
      ensureFallbackPolling();
      cleanups.push(() => stopFallbackPolling());
    }
  }
  return () => {
    for (const off of cleanups) off();
  };
}

export function subscribeDesktopEvents(handlers: {
  onQuickCapture?: () => void;
  onOpenSettings?: (page: string) => void;
  onOpenCard?: (cardID: string) => void;
}): () => void {
  if (!isMyGoRuntime()) return () => {};
  const offs: (() => void)[] = [];
  if (handlers.onQuickCapture) {
    offs.push(mygoEvents.openQuickCapture.on(() => handlers.onQuickCapture?.()));
  }
  if (handlers.onOpenSettings) {
    offs.push(mygoEvents.openSettings.on((page) => handlers.onOpenSettings?.(page)));
  }
  if (handlers.onOpenCard) {
    offs.push(mygoEvents.openCard.on((cardID) => handlers.onOpenCard?.(cardID)));
  }
  return () => {
    for (const off of offs) off();
  };
}
