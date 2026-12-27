import { toast } from "sonner";
import { hasActiveConfirmModal } from "../utils/overlayStack";
import React, { createContext, useCallback, useContext, useEffect, useMemo, useRef, useState } from "react";
import {
  cadenceAPI,
  configureDesktopTransport,
  desktopAPI,
  hydrateDesktopTransport,
  subscribeDataChanges,
  subscribeDesktopEvents,
  verifyServerConnection,
  type Board,
  type BoardKind,
  type Card,
  type DesktopInfo,
  type OrderItem,
  type Preferences,
  type ProduceBatchRequest,
  type BatchUpdateProductsRequest,
  type Product,
  type ProductVariant,
  type ProductionOrder,
  type Snapshot,
  type Stage,
  type UpdateProductImageRequest,
  type UploadProductImageRequest,
} from "../api/client";
import { newUUID, parseQty } from "../utils/format";

export type AppSection = "home" | "products" | "boards" | "orders";
export type ProductDrawerTab = "overview" | "samples" | "production";
export interface ProductDrawerTarget {
  productID: string;
  variantID?: string;
  tab?: ProductDrawerTab;
}
export type SettingsPage = "general" | "ai" | "boards" | "notifications";

type CardEditorGuard = {
  id: string;
  canLeave: () => Promise<boolean>;
};

export interface ArchiveFilters {
  stageID?: string;
  query: string;
  client: string;
  brand: string;
  tag: string;
}

export type NamingState =
  | { kind: "board"; board: Board | null }
  | { kind: "stage"; boardID: string; stage: Stage | null };

export type OrderDialogState =
  | { kind: "upload"; initialFile?: File }
  | { kind: "header"; order: ProductionOrder | null }
  | { kind: "item"; order: ProductionOrder; item: OrderItem | null }
  | { kind: "bulk"; order: ProductionOrder }
  | { kind: "shipmentImport"; order: ProductionOrder }
  | { kind: "logs"; orderID: string }
  | { kind: "batches"; orderID: string }
  | { kind: "archive"; orderID?: string };

export interface ConfirmOptions {
  title: string;
  message?: string;
  confirmLabel: string;
  destructive?: boolean;
  secondaryLabel?: string;
  cancelLabel?: string;
}

const emptySnapshot: Snapshot = {
  boards: [],
  stages: [],
  cards: [],
  orders: [],
  batches: [],
  templates: [],
  products: [],
};

const defaultPrefs: Preferences = {
  aiImportEnabled: true,
  deepSeekBaseURL: "https://api.deepseek.com",
  deepSeekModel: "deepseek-chat",
  appearance: "system",
  defaultSection: "home",
  globalHotkeyEnabled: true,
  showMenuBarExtra: true,
  notificationsEnabled: true,
  reminderLeadDays: 0,
  menuBarUpcomingDays: 7,
  sidebarVisible: true,
  stageSorts: {},
  serverURL: "",
};

interface StoreContextValue {
  data: Snapshot;
  preferences: Preferences;
  desktopInfo: DesktopInfo;
  setOpenAtLogin: (openAtLogin: boolean) => void;
  loading: boolean;
  error: string | null;
  setError: (msg: string | null) => void;
  resolvedTheme: "light" | "dark";
  commandPaletteOpen: boolean;
  setCommandPaletteOpen: (open: boolean) => void;
  showNotice: (msg: string, tone?: "default" | "success" | "info" | "warning" | "error") => void;

  section: AppSection;
  setSection: (s: AppSection) => void;
  showingSettings: boolean;
  setShowingSettings: (v: boolean) => void;
  settingsPage: SettingsPage;
  setSettingsPage: (p: SettingsPage) => void;
  settingsBoardID: string;
  setSettingsBoardID: (id: string) => void;
  openSettings: (board?: Board | null, page?: SettingsPage) => void;

  sidebarVisible: boolean;
  toggleSidebar: () => void;

  boards: Board[];
  board: Board | undefined;
  selectedBoardID: string;
  selectBoard: (board: Board) => void;
  stages: Stage[];
  activeCards: Card[];
  archivedCards: Card[];
  isLastProductionBoard: (b: Board) => boolean;
  isOnlyDoneStage: (s: Stage) => boolean;

  activeOrders: ProductionOrder[];
  archivedOrders: ProductionOrder[];
  selectedOrder: ProductionOrder | undefined;
  selectedOrderID: string | null;
  selectOrder: (id: string) => void;
  returnOrderID: string | null;
  setReturnOrderID: (id: string | null) => void;
  returnToOrder: () => void;

  activeProducts: Product[];
  archivedProducts: Product[];
  productDrawerTarget: ProductDrawerTarget | null;
  openProduct: (productID: string, variantID?: string, tab?: ProductDrawerTab) => void;
  setProductDrawerTarget: (t: ProductDrawerTarget | null) => void;

  editorCard: Card | null;
  setEditorCard: (c: Card | null) => Promise<boolean>;
  registerCardEditorGuard: (guard: CardEditorGuard) => () => void;
  openCard: (card: Card) => void;
  archiveDialog: ArchiveFilters | null;
  setArchiveDialog: (f: ArchiveFilters | null) => void;
  namingDialog: NamingState | null;
  setNamingDialog: (n: NamingState | null) => void;
  orderDialog: OrderDialogState | null;
  setOrderDialog: (d: OrderDialogState | null) => void;
  quickCaptureOpen: boolean;
  setQuickCaptureOpen: (v: boolean) => void;
  aiAssistantOpen: boolean;
  setAIAssistantOpen: (v: boolean) => void;

  confirm: (opts: ConfirmOptions) => Promise<"confirm" | "secondary" | "cancel">;
  confirmState: { opts: ConfirmOptions; resolve: (r: "confirm" | "secondary" | "cancel") => void } | null;
  resolveConfirm: (r: "confirm" | "secondary" | "cancel") => void;

  fireworkStage: { stageID: string; start: number } | null;
  triggerFirework: (stageID: string) => void;

  // Actions
  refresh: () => Promise<void>;
  updatePreferences: (patch: Partial<Preferences>) => Promise<void>;
  reconnectTransport: (serverURL: string, token?: string) => Promise<boolean>;
  createBoard: (name: string, kind?: BoardKind) => Promise<boolean>;
  renameBoard: (boardID: string, name: string) => Promise<boolean>;
  setDefaultBoard: (boardID: string) => Promise<boolean>;
  deleteBoard: (board: Board) => Promise<boolean>;
  setArchiveDays: (boardID: string, days: number) => Promise<boolean>;
  saveStage: (stage: Stage) => Promise<boolean>;
  reorderStages: (boardID: string, orderedStages: Stage[]) => Promise<boolean>;
  deleteStage: (stage: Stage) => Promise<boolean>;
  saveCardDraft: (card: Card, isNew: boolean, deleting?: boolean) => Promise<boolean>;
  quickCreateCard: (boardID: string, stageID: string, title: string) => Promise<boolean>;
  moveOrArchiveCard: (card: Card, opts: { stageID?: string; archived?: boolean }) => Promise<boolean>;
  deleteCard: (card: Card) => Promise<boolean>;
  removeClient: (name: string) => Promise<boolean>;
  removeBrand: (name: string) => Promise<boolean>;
  removeTag: (name: string) => Promise<boolean>;

  saveOrder: (order: ProductionOrder, isNew: boolean, generate?: boolean) => Promise<boolean>;
  archiveOrder: (order: ProductionOrder, restore?: boolean) => Promise<boolean>;
  deleteOrder: (order: ProductionOrder) => Promise<boolean>;
  saveOrderItem: (order: ProductionOrder, item: OrderItem, deleting?: boolean) => Promise<boolean>;
  recordProductionBatch: (entries: ProduceBatchRequest["entries"]) => Promise<boolean>;
  recordProduction: (order: ProductionOrder, values: Record<string, string>) => Promise<boolean>;
  undoProduction: (logID: string) => Promise<boolean>;
  shipStock: (order: ProductionOrder, itemID: string) => Promise<boolean>;
  undoShipment: (batchID: string, order: ProductionOrder) => Promise<boolean>;
  linkCardToOrder: (cardID: string, orderID: string, remove?: boolean) => Promise<boolean>;
  generateCardForOrder: (order: ProductionOrder) => Promise<boolean>;
  completeLinkedCards: (orderID: string) => Promise<boolean>;

  saveProduct: (product: Product, isNew: boolean) => Promise<Product | null>;
  archiveProduct: (productID: string, archived: boolean) => Promise<boolean>;
  setProductStarred: (productID: string, starred: boolean) => Promise<boolean>;
  batchUpdateProducts: (req: BatchUpdateProductsRequest) => Promise<boolean>;
  deleteProduct: (product: Product) => Promise<boolean>;
  saveProductVariant: (variant: ProductVariant, deleting?: boolean) => Promise<ProductVariant | null>;
  reorderProductVariants: (productID: string, orderedIDs: string[]) => Promise<boolean>;
  uploadProductImage: (req: UploadProductImageRequest) => Promise<boolean>;
  updateProductImage: (req: UpdateProductImageRequest) => Promise<boolean>;
  linkProductCard: (productID: string, variantID: string | undefined, cardID: string, remove?: boolean) => Promise<boolean>;
  bindOrderItemProduct: (orderID: string, itemID: string, productID?: string, variantID?: string) => Promise<boolean>;
  extractProductsFromOrders: () => Promise<boolean>;
  mergeProducts: (sourceID: string, targetID: string) => Promise<boolean>;

  writeSnapshot: <T extends Snapshot | { snapshot: Snapshot }>(write: () => Promise<T>) => Promise<T>;

  exportBackup: () => Promise<void>;
  importBackup: () => Promise<void>;
}

const StoreContext = createContext<StoreContextValue | null>(null);

export function StoreProvider({ children }: { children: React.ReactNode }) {
  const [data, setData] = useState<Snapshot>(emptySnapshot);
  const [preferences, setPreferences] = useState<Preferences>(defaultPrefs);
  const [desktopInfo, setDesktopInfo] = useState<DesktopInfo>({
    os: "web",
    arch: "browser",
    version: "2.0.0",
    isDesktop: false,
    hotkeyAvailable: false,
    openAtLogin: false,
    dbPath: "",
    remoteURL: "",
    secretsSecured: false,
  });
  const setOpenAtLogin = useCallback((openAtLogin: boolean) => {
    setDesktopInfo((info) => ({ ...info, openAtLogin }));
  }, []);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState<string | null>(null);
  const [commandPaletteOpen, setCommandPaletteOpen] = useState(false);
  const [resolvedTheme, setResolvedTheme] = useState<"light" | "dark">("light");

  const [section, setSectionState] = useState<AppSection>("home");
  const [showingSettings, setShowingSettings] = useState(false);
  const [settingsPage, setSettingsPage] = useState<SettingsPage>("general");
  const [settingsBoardID, setSettingsBoardID] = useState("");
  const [selection, setSelection] = useState<string | null>(null);
  const [selectedOrderID, setSelectedOrderID] = useState<string | null>(null);
  const [returnOrderID, setReturnOrderID] = useState<string | null>(null);
  const [productDrawerTarget, setProductDrawerTarget] = useState<ProductDrawerTarget | null>(null);

  const [editorCard, replaceEditorCard] = useState<Card | null>(null);
  const [archiveDialog, setArchiveDialog] = useState<ArchiveFilters | null>(null);
  const [namingDialog, setNamingDialog] = useState<NamingState | null>(null);
  const [orderDialog, setOrderDialog] = useState<OrderDialogState | null>(null);
  const [quickCaptureOpen, setQuickCaptureOpen] = useState(false);
  const [aiAssistantOpen, setAIAssistantOpen] = useState(false);

  const [confirmState, setConfirmState] = useState<{
    opts: ConfirmOptions;
    resolve: (r: "confirm" | "secondary" | "cancel") => void;
  } | null>(null);

  const [fireworkStage, setFireworkStage] = useState<{ stageID: string; start: number } | null>(null);
  const [transportTick, setTransportTick] = useState(0);

  const dataRef = useRef<Snapshot>(emptySnapshot);
  dataRef.current = data;
  const prefsRef = useRef<Preferences>(defaultPrefs);
  prefsRef.current = preferences;
  const prefsSeqRef = useRef(0);
  const snapshotSeqRef = useRef(0);
  const [hydratedTick, setHydratedTick] = useState<number | null>(null);
  const pendingReorders = useRef(0);
  const deferExternalUntilRef = useRef(0);
  const pendingExternalRefreshRef = useRef<number | null>(null);

  const showNotice = useCallback<StoreContextValue["showNotice"]>((msg, tone) => {
    if (!msg.trim()) {
      toast.dismiss();
      return;
    }
    const kind = tone ?? (/^(已|备份已|更新已)/.test(msg.trim()) ? "success" : "default");
    if (kind === "default") toast(msg);
    else toast[kind](msg);
  }, []);

  const confirm = useCallback((opts: ConfirmOptions) => {
    return new Promise<"confirm" | "secondary" | "cancel">((resolve) => {
      setConfirmState((prev) => {
        prev?.resolve("cancel");
        return { opts, resolve };
      });
    });
  }, []);

  const resolveConfirm = useCallback((r: "confirm" | "secondary" | "cancel") => {
    setConfirmState((cur) => {
      cur?.resolve(r);
      return null;
    });
  }, []);

  const triggerFirework = useCallback((stageID: string) => {
    const start = performance.now();
    setFireworkStage({ stageID, start });
    window.setTimeout(() => {
      setFireworkStage((cur) => (cur?.start === start ? null : cur));
    }, 2300);
  }, []);

  const applySnapshotWithSeq = useCallback(
    (snap: Snapshot, seq: number) => {
      if (seq !== snapshotSeqRef.current) return;
      setData(snap);
      setSelection((prev) => {
        if (prev && snap.boards.some((b) => b.id === prev)) return prev;
        if (snap.defaultBoardID && snap.boards.some((b) => b.id === snap.defaultBoardID)) {
          return snap.defaultBoardID;
        }
        return snap.boards[0]?.id ?? null;
      });
      setSelectedOrderID((prev) => {
        const active = snap.orders.filter((o) => !o.archived);
        if (prev && active.some((o) => o.id === prev)) return prev;
        return active[0]?.id ?? null;
      });
    },
    []
  );

  const refresh = useCallback(async () => {
    const seq = ++snapshotSeqRef.current;
    try {
      const res = await cadenceAPI.getSnapshot();
      applySnapshotWithSeq(res.snapshot, seq);
    } catch (e) {
      if (seq === snapshotSeqRef.current) {
        setError(e instanceof Error ? e.message : String(e));
      }
    }
  }, [applySnapshotWithSeq]);

  const writeSnapshot = useCallback(
    async <T extends Snapshot | { snapshot: Snapshot },>(write: () => Promise<T>): Promise<T> => {
      const seq = ++snapshotSeqRef.current;
      const result = await write();
      if (seq !== snapshotSeqRef.current) {
        void refresh();
      } else {
        deferExternalUntilRef.current = Date.now() + 450;
        applySnapshotWithSeq("snapshot" in result ? result.snapshot : result, seq);
      }
      return result;
    },
    [applySnapshotWithSeq, refresh]
  );

  // Initial load
  useEffect(() => {
    let cancelled = false;
    (async () => {
      setLoading(true);
      try {
        await hydrateDesktopTransport();
        if (cancelled) return;
        setHydratedTick(transportTick);
        const seq = ++snapshotSeqRef.current;
        const [snapRes, p, info] = await Promise.all([
          cadenceAPI.getSnapshot(),
          cadenceAPI.getPreferences(),
          desktopAPI.info(),
        ]);
        if (cancelled) return;
        applySnapshotWithSeq(snapRes.snapshot, seq);
        setPreferences(p);
        setDesktopInfo(info);
        setSectionState(
          p.defaultSection === "orders"
            ? "orders"
            : p.defaultSection === "products"
            ? "products"
            : p.defaultSection === "boards"
            ? "boards"
            : "home"
        );
      } catch (e) {
        if (!cancelled) setError(e instanceof Error ? e.message : String(e));
      } finally {
        if (!cancelled) setLoading(false);
      }
    })();
    return () => {
      cancelled = true;
    };
  }, [applySnapshotWithSeq, transportTick]);

  // Live change events (MyGo IPC or SSE)
  useEffect(() => {
    if (hydratedTick !== transportTick) return;
    const onChanged = () => {
      if (pendingExternalRefreshRef.current !== null) return;
      const delay = pendingReorders.current ? 450 : deferExternalUntilRef.current - Date.now();
      if (delay <= 0) {
        void refresh();
        return;
      }
      pendingExternalRefreshRef.current = window.setTimeout(() => {
        pendingExternalRefreshRef.current = null;
        onChanged();
      }, delay);
    };
    const unsubscribe = subscribeDataChanges(onChanged);
    return () => {
      unsubscribe();
      if (pendingExternalRefreshRef.current !== null) {
        window.clearTimeout(pendingExternalRefreshRef.current);
        pendingExternalRefreshRef.current = null;
      }
    };
  }, [refresh, transportTick, hydratedTick]);

  const editorGuard = useRef<CardEditorGuard | null>(null);
  const switchingCard = useRef(false);
  const registerCardEditorGuard = useCallback((guard: CardEditorGuard) => {
    editorGuard.current = guard;
    return () => {
      if (editorGuard.current === guard) editorGuard.current = null;
    };
  }, []);

  const switchCard = useCallback(async (target: Card, navigate?: () => void) => {
    const guard = editorGuard.current;
    if (guard?.id === target.id || switchingCard.current || hasActiveConfirmModal()) return false;
    switchingCard.current = true;
    try {
      if (guard && (!(await guard.canLeave()) || editorGuard.current !== guard)) return false;
      navigate?.();
      replaceEditorCard(target);
      return true;
    } finally {
      switchingCard.current = false;
    }
  }, []);

  const setEditorCard = useCallback(async (target: Card | null) => {
    if (target) return switchCard(target);
    replaceEditorCard(null);
    return true;
  }, [switchCard]);

  // Desktop events (Global hotkey quick capture, ⌘, settings, tray card click)
  useEffect(() => {
    return subscribeDesktopEvents({
      onQuickCapture: () => setQuickCaptureOpen(true),
      onOpenSettings: (page) => {
        setSettingsPage((page as SettingsPage) || "general");
        setShowingSettings(true);
      },
      onOpenCard: (cardID) => {
        const snap = dataRef.current;
        const card = snap.cards.find((c) => c.id === cardID);
        if (!card) return;
        void switchCard(card, () => {
          const b = snap.boards.find((x) => x.id === card.boardID);
          if (b) {
            setSectionState("boards");
            setSelection(b.id);
          }
          setShowingSettings(false);
          setQuickCaptureOpen(false);
          setReturnOrderID(null);
        });
      },
    });
  }, [switchCard]);

  // Apply appearance theme (light / dark / system)
  useEffect(() => {
    const mq = window.matchMedia("(prefers-color-scheme: dark)");
    const apply = () => {
      const dark =
        preferences.appearance === "dark" ||
        (preferences.appearance === "system" && mq.matches);
      setResolvedTheme(dark ? "dark" : "light");
      document.documentElement.classList.toggle("dark", dark);
    };
    apply();
    mq.addEventListener("change", apply);
    return () => mq.removeEventListener("change", apply);
  }, [preferences.appearance]);

  const setSection = useCallback((s: AppSection) => {
    setSectionState(s);
    setShowingSettings(false);
    setReturnOrderID(null);
  }, []);

  const openSettings = useCallback((board?: Board | null, page?: SettingsPage) => {
    setSettingsPage(page ?? (board ? "boards" : "general"));
    setSettingsBoardID(board?.id ?? "");
    setShowingSettings(true);
  }, []);

  const updatePreferences = useCallback(async (patch: Partial<Preferences>) => {
    const prev = prefsRef.current;
    const next: Preferences = { ...prev, ...patch };
    prefsRef.current = next;
    setPreferences(next);
    const seq = ++prefsSeqRef.current;
    const needsDesktopSync =
      patch.globalHotkeyEnabled !== undefined ||
      patch.showMenuBarExtra !== undefined ||
      patch.menuBarUpcomingDays !== undefined ||
      patch.notificationsEnabled !== undefined ||
      patch.reminderLeadDays !== undefined;
    try {
      const saved = await cadenceAPI.savePreferences(next, patch);
      if (seq === prefsSeqRef.current) {
        prefsRef.current = saved;
        setPreferences(saved);
      }
      if (needsDesktopSync) {
        const info = await desktopAPI.applyDesktopSettings(saved);
        if (seq === prefsSeqRef.current) {
          setDesktopInfo(info);
        }
      }
    } catch (e) {
      if (seq === prefsSeqRef.current) {
        prefsRef.current = prev;
        setPreferences(prev);
      }
      setError(e instanceof Error ? e.message : String(e));
    }
  }, []);

  const reconnectTransport = useCallback(
    async (serverURL: string, token = ""): Promise<boolean> => {
      const trimmed = serverURL.trim();
      if (!trimmed) {
        try {
          await configureDesktopTransport("", "");
          setTransportTick((t) => t + 1);
          showNotice("已切回本机模式");
          return true;
        } catch (e) {
          setError(e instanceof Error ? e.message : String(e));
          return false;
        }
      }
      try {
        const verified = await verifyServerConnection(trimmed, token);
        await configureDesktopTransport(verified, token);
        setTransportTick((t) => t + 1);
        showNotice(`已连接线上服务：${verified}`);
        return true;
      } catch (e) {
        setError(e instanceof Error ? e.message : String(e));
        return false;
      }
    },
    [showNotice]
  );

  const toggleSidebar = useCallback(() => {
    void updatePreferences({ sidebarVisible: !prefsRef.current.sidebarVisible });
  }, [updatePreferences]);

  const boards = data.boards;
  const board = useMemo(
    () =>
      boards.find((b) => b.id === selection) ??
      boards.find((b) => b.id === data.defaultBoardID) ??
      boards[0],
    [boards, selection, data.defaultBoardID]
  );
  const selectedBoardID = board?.id ?? "";

  const selectBoard = useCallback((b: Board) => {
    setSectionState("boards");
    setShowingSettings(false);
    setReturnOrderID(null);
    setSelection(b.id);
  }, []);

  const stages = useMemo(
    () =>
      data.stages
        .filter((s) => s.boardID === selectedBoardID)
        .sort((a, b) => a.order - b.order),
    [data.stages, selectedBoardID]
  );
  const activeCards = useMemo(
    () => data.cards.filter((c) => c.boardID === selectedBoardID && !c.archived),
    [data.cards, selectedBoardID]
  );
  const archivedCards = useMemo(
    () => data.cards.filter((c) => c.boardID === selectedBoardID && c.archived),
    [data.cards, selectedBoardID]
  );

  const isLastProductionBoard = useCallback(
    (b: Board) => b.kind === "production" && !boards.some((x) => x.kind === "production" && x.id !== b.id),
    [boards]
  );

  const isOnlyDoneStage = useCallback(
    (st: Stage) => st.done && !data.stages.some((x) => x.boardID === st.boardID && x.done && x.id !== st.id),
    [data.stages]
  );

  const activeOrders = useMemo(() => data.orders.filter((o) => !o.archived), [data.orders]);
  const activeProducts = useMemo(() => (data.products ?? []).filter((p) => !p.archived), [data.products]);
  const archivedProducts = useMemo(() => (data.products ?? []).filter((p) => p.archived), [data.products]);
  const openProduct = useCallback(
    (productID: string, variantID?: string, tab?: ProductDrawerTab) => {
      setShowingSettings(false);
      setSectionState("products");
      setProductDrawerTarget({ productID, variantID, tab: tab ?? "overview" });
    },
    []
  );
  const archiveTarget = orderDialog?.kind === "archive" ? orderDialog.orderID : undefined;
  const archivedOrders = useMemo(() => {
    const archived = data.orders.filter((o) => o.archived);
    if (archiveTarget) archived.sort((a, b) => Number(b.id === archiveTarget) - Number(a.id === archiveTarget));
    return archived;
  }, [data.orders, archiveTarget]);
  const selectedOrder = useMemo(
    () => activeOrders.find((o) => o.id === selectedOrderID) ?? activeOrders[0],
    [activeOrders, selectedOrderID]
  );

  const selectOrder = useCallback((id: string) => {
    setSectionState("orders");
    setShowingSettings(false);
    setReturnOrderID(null);
    setSelectedOrderID(id);
  }, []);

  const returnToOrder = useCallback(() => {
    if (!returnOrderID) return;
    const id = returnOrderID;
    setReturnOrderID(null);
    setSectionState("orders");
    setShowingSettings(false);
    const exists = activeOrders.find((o) => o.id === id);
    setSelectedOrderID(exists?.id ?? activeOrders[0]?.id ?? null);
  }, [returnOrderID, activeOrders]);

  const openCard = useCallback(
    (target: Card) => {
      const current = data.cards.find((c) => c.id === target.id);
      const b = current ? data.boards.find((x) => x.id === current.boardID) : undefined;
      if (!current || !b) {
        setError("卡片已不存在");
        return;
      }
      void switchCard(current, () => {
        setSectionState("boards");
        setShowingSettings(false);
        setSelection(b.id);
        setReturnOrderID(section === "orders" ? selectedOrder?.id ?? null : null);
      });
    },
    [data.cards, data.boards, section, selectedOrder, switchCard]
  );

  // Mutations helper
  const runMutation = useCallback(
    async (fn: () => Promise<Snapshot>): Promise<boolean> => {
      try {
        await writeSnapshot(fn);
        return true;
      } catch (e) {
        setError(e instanceof Error ? e.message : String(e));
        return false;
      }
    },
    [writeSnapshot]
  );

  const createBoard = useCallback(
    async (name: string, kind: BoardKind = "custom") => {
      try {
        const created = await cadenceAPI.createBoard({ name, kind });
        await refresh();
        selectBoard(created);
        return true;
      } catch (e) {
        setError(e instanceof Error ? e.message : String(e));
        return false;
      }
    },
    [refresh, selectBoard]
  );

  const renameBoard = useCallback(
    (boardID: string, name: string) => runMutation(() => cadenceAPI.renameBoard(boardID, name)),
    [runMutation]
  );

  const setDefaultBoard = useCallback(
    (boardID: string) => runMutation(() => cadenceAPI.setDefaultBoard(boardID)),
    [runMutation]
  );

  const deleteBoard = useCallback(
    async (b: Board) => {
      if (isLastProductionBoard(b)) {
        setError("至少保留一个量产看板");
        return false;
      }
      const count = data.cards.filter((c) => c.boardID === b.id).length;
      const ans = await confirm({
        title: `永久删除看板「${b.name}」？`,
        message: `将删除全部阶段及 ${count} 张卡片（含归档），操作不可撤销，关联本地文件将保留。`,
        confirmLabel: "永久删除",
        destructive: true,
      });
      if (ans !== "confirm") return false;
      return runMutation(() => cadenceAPI.removeBoard(b.id));
    },
    [isLastProductionBoard, data.cards, confirm, runMutation]
  );

  const setArchiveDays = useCallback(
    (boardID: string, days: number) => runMutation(() => cadenceAPI.setArchiveDays(boardID, days)),
    [runMutation]
  );

  const saveStage = useCallback(
    (st: Stage) => runMutation(() => cadenceAPI.saveStage(st)),
    [runMutation]
  );

  const reorderStages = useCallback(
    async (boardID: string, orderedStages: Stage[]) => {
      if (orderedStages.some((stage) => stage.boardID !== boardID)) return false;
      const changes = orderedStages.flatMap((stage, order) =>
        stage.order === order ? [] : [{ ...stage, order }]
      );
      const [first, ...rest] = changes;
      if (!first) return true;
      // A save can emit a change event before the remaining stages have been written.
      pendingReorders.current++;
      try {
        const ok = await runMutation(async () => {
          let latest = await cadenceAPI.saveStage(first);
          for (const stage of rest) latest = await cadenceAPI.saveStage(stage);
          return latest;
        });
        if (!ok) await refresh();
        return ok;
      } finally {
        pendingReorders.current--;
      }
    },
    [runMutation, refresh]
  );

  const deleteStage = useCallback(
    async (st: Stage) => {
      const ans = await confirm({
        title: `删除阶段「${st.name}」？`,
        message: "删除后不可撤销。",
        confirmLabel: "删除",
        destructive: true,
      });
      if (ans !== "confirm") return false;
      return runMutation(() => cadenceAPI.removeStage(st));
    },
    [confirm, runMutation]
  );

  const saveCardDraft = useCallback(
    (card: Card, isNew: boolean, deleting = false) =>
      runMutation(() => cadenceAPI.applyCardDraft({ card, isNew, deleting })),
    [runMutation]
  );

  const quickCreateCard = useCallback(
    (boardID: string, stageID: string, title: string) =>
      runMutation(() => cadenceAPI.quickCreateCard(boardID, stageID, title)),
    [runMutation]
  );

  const moveOrArchiveCard = useCallback(
    (card: Card, opts: { stageID?: string; archived?: boolean }) =>
      runMutation(() => cadenceAPI.updateCardQuick({ card, ...opts })),
    [runMutation]
  );

  const deleteCard = useCallback(
    async (card: Card) => {
      const ans = await confirm({
        title: `永久删除卡片「${card.title}」？`,
        message: "删除后不可撤销，关联本地文件将保留。",
        confirmLabel: "永久删除",
        destructive: true,
      });
      if (ans !== "confirm") return false;
      return runMutation(() => cadenceAPI.applyCardDraft({ card, isNew: false, deleting: true }));
    },
    [confirm, runMutation]
  );

  const removeClient = useCallback(
    (name: string) => runMutation(() => cadenceAPI.removeClient(name)),
    [runMutation]
  );
  const removeBrand = useCallback(
    (name: string) => runMutation(() => cadenceAPI.removeBrand(name)),
    [runMutation]
  );
  const removeTag = useCallback(
    (name: string) => runMutation(() => cadenceAPI.removeTag(name)),
    [runMutation]
  );

  const saveOrder = useCallback(
    (order: ProductionOrder, isNew: boolean, generate = false) =>
      runMutation(() => cadenceAPI.saveOrder({ order, isNew, generate })),
    [runMutation]
  );

  const archiveOrder = useCallback(
    async (order: ProductionOrder, restore = false) => {
      const copy: ProductionOrder = {
        ...order,
        archived: !restore,
        autoArchived: false,
        restoredAt: restore ? new Date().toISOString() : undefined,
      };
      const ok = await runMutation(() => cadenceAPI.saveOrder({ order: copy, isNew: false, generate: false }));
      if (ok && restore) {
        selectOrder(order.id);
        setOrderDialog(null);
      }
      return ok;
    },
    [runMutation, selectOrder]
  );

  const deleteOrder = useCallback(
    (order: ProductionOrder) => runMutation(() => cadenceAPI.deleteOrder(order)),
    [runMutation]
  );

  const saveOrderItem = useCallback(
    (order: ProductionOrder, item: OrderItem, deleting = false) =>
      runMutation(() => cadenceAPI.saveOrderItem({ order, item, deleting })),
    [runMutation]
  );

  const recordProduction = useCallback(
    async (order: ProductionOrder, values: Record<string, string>) => {
      const quantities: Record<string, number> = {};
      for (const [id, text] of Object.entries(values)) {
        if (!text.trim()) continue;
        const amount = parseQty(text);
        if (amount === null) {
          setError("请输入有效产量");
          return false;
        }
        if (amount !== 0) quantities[id] = amount;
      }
      return runMutation(() => cadenceAPI.produce({ requestID: newUUID(), orderID: order.id, quantities }));
    },
    [runMutation]
  );

  const recordProductionBatch = useCallback(
    (entries: ProduceBatchRequest["entries"]) =>
      runMutation(() => cadenceAPI.produceBatch({ requestID: newUUID(), entries })),
    [runMutation]
  );

  const undoProduction = useCallback(
    (logID: string) => runMutation(() => cadenceAPI.undoProduction(logID)),
    [runMutation]
  );

  const shipStock = useCallback(
    (order: ProductionOrder, itemID: string) =>
      runMutation(() => cadenceAPI.shipStock({ order, itemID })),
    [runMutation]
  );

  const undoShipment = useCallback(
    (batchID: string, order: ProductionOrder) =>
      runMutation(() => cadenceAPI.undoShipment({ batchID, order })),
    [runMutation]
  );

  const linkCardToOrder = useCallback(
    (cardID: string, orderID: string, remove = false) =>
      runMutation(() => cadenceAPI.linkCard({ cardID, orderID, remove })),
    [runMutation]
  );

  const generateCardForOrder = useCallback(
    (order: ProductionOrder) => runMutation(() => cadenceAPI.generateCard(order)),
    [runMutation]
  );

  const completeLinkedCards = useCallback(
    async (orderID: string) => {
      try {
        const res = await writeSnapshot(() => cadenceAPI.completeLinkedCards(orderID));
        if (res.moved > 0) showNotice(`已将 ${res.moved} 张关联卡片移入「已完成」`);
        return true;
      } catch (e) {
        setError(e instanceof Error ? e.message : String(e));
        return false;
      }
    },
    [writeSnapshot, showNotice]
  );

  const saveProduct = useCallback(
    async (product: Product, isNew: boolean): Promise<Product | null> => {
      try {
        const res = await writeSnapshot(() => cadenceAPI.saveProduct({ product, isNew }));
        return res.product;
      } catch (e) {
        setError(e instanceof Error ? e.message : String(e));
        return null;
      }
    },
    [writeSnapshot]
  );

  const archiveProduct = useCallback(
    (productID: string, archived: boolean) =>
      runMutation(() => cadenceAPI.archiveProduct(productID, archived)),
    [runMutation]
  );

  const setProductStarred = useCallback(
    (productID: string, starred: boolean) =>
      runMutation(() => cadenceAPI.setProductStarred(productID, starred)),
    [runMutation]
  );

  const batchUpdateProducts = useCallback(
    (req: BatchUpdateProductsRequest) =>
      runMutation(() => cadenceAPI.batchUpdateProducts(req)),
    [runMutation]
  );

  const deleteProduct = useCallback(
    async (product: Product) => {
      const ans = await confirm({
        title: `永久删除产品系列「${product.name}」？`,
        message: "删除后该系列下的所有配色与图片将一并移除；历史订单明细将保留并解除关联。操作不可撤销。",
        confirmLabel: "永久删除",
        destructive: true,
      });
      if (ans !== "confirm") return false;
      const ok = await runMutation(() => cadenceAPI.deleteProduct(product.id));
      if (ok) {
        setProductDrawerTarget((cur) => (cur?.productID === product.id ? null : cur));
        showNotice(`已删除产品「${product.name}」`);
      }
      return ok;
    },
    [confirm, runMutation, showNotice]
  );

  const saveProductVariant = useCallback(
    async (variant: ProductVariant, deleting = false): Promise<ProductVariant | null> => {
      try {
        const res = await writeSnapshot(() => cadenceAPI.saveProductVariant({ variant, deleting }));
        return res.variant;
      } catch (e) {
        setError(e instanceof Error ? e.message : String(e));
        return null;
      }
    },
    [writeSnapshot]
  );

  const reorderProductVariants = useCallback(
    (productID: string, orderedIDs: string[]) =>
      runMutation(() => cadenceAPI.reorderProductVariants({ productID, orderedIDs })),
    [runMutation]
  );

  const uploadProductImage = useCallback(
    async (req: UploadProductImageRequest) => {
      try {
        await writeSnapshot(() => cadenceAPI.uploadProductImage(req));
        return true;
      } catch (e) {
        setError(e instanceof Error ? e.message : String(e));
        return false;
      }
    },
    [writeSnapshot]
  );

  const updateProductImage = useCallback(
    (req: UpdateProductImageRequest) =>
      runMutation(() => cadenceAPI.updateProductImage(req)),
    [runMutation]
  );

  const linkProductCard = useCallback(
    (productID: string, variantID: string | undefined, cardID: string, remove = false) =>
      runMutation(() => cadenceAPI.linkProductCard({ productID, variantID, cardID, remove })),
    [runMutation]
  );

  const bindOrderItemProduct = useCallback(
    (orderID: string, itemID: string, productID?: string, variantID?: string) =>
      runMutation(() => cadenceAPI.bindOrderItemProduct({ orderID, itemID, productID, variantID })),
    [runMutation]
  );

  const extractProductsFromOrders = useCallback(async () => {
    try {
      const res = await writeSnapshot(() => cadenceAPI.extractProductsFromOrders());
      if (res.createdProducts === 0 && res.createdVariants === 0 && res.boundItems === 0) {
        showNotice("当前所有订单明细均已关联产品，无需提取", "info");
      } else {
        showNotice(
          `已提取 ${res.createdProducts} 个产品系列、${res.createdVariants} 个子款并自动绑定 ${res.boundItems} 条订单明细`,
          "success"
        );
      }
      return true;
    } catch (e) {
      setError(e instanceof Error ? e.message : String(e));
      return false;
    }
  }, [writeSnapshot, showNotice]);

  const mergeProducts = useCallback(
    async (sourceID: string, targetID: string) => {
      const ok = await runMutation(() => cadenceAPI.mergeProducts({ sourceID, targetID }));
      if (ok) {
        setProductDrawerTarget({ productID: targetID, variantID: undefined, tab: "overview" });
      }
      return ok;
    },
    [runMutation]
  );

  const exportBackup = useCallback(async () => {
    try {
      const path = await desktopAPI.exportBackupDialog();
      if (path) showNotice("备份已导出");
    } catch (e) {
      setError(e instanceof Error ? e.message : String(e));
    }
  }, [showNotice]);

  const importBackup = useCallback(async () => {
    try {
      const rawJSON = await desktopAPI.pickBackupJSON();
      if (!rawJSON) return;
      const ans = await confirm({
        title: "恢复备份并覆盖当前数据？",
        message: "恢复前将自动备份当前数据库至同目录 cadence.sqlite.bak（覆盖旧备份）。",
        confirmLabel: "覆盖并恢复",
        destructive: true,
      });
      if (ans !== "confirm") return;
      await writeSnapshot(() => cadenceAPI.restoreBackupJSON({ rawJSON, keepingBackup: true }));
      showNotice("备份已恢复");
    } catch (e) {
      setError(e instanceof Error ? e.message : String(e));
    }
  }, [confirm, writeSnapshot, showNotice]);

  const value: StoreContextValue = {
    data,
    preferences,
    desktopInfo,
    setOpenAtLogin,
    loading,
    error,
    setError,
    commandPaletteOpen,
    setCommandPaletteOpen,
    resolvedTheme,
    showNotice,
    section,
    setSection,
    showingSettings,
    setShowingSettings,
    settingsPage,
    setSettingsPage,
    settingsBoardID,
    setSettingsBoardID,
    openSettings,
    sidebarVisible: preferences.sidebarVisible,
    toggleSidebar,
    boards,
    board,
    selectedBoardID,
    selectBoard,
    stages,
    activeCards,
    archivedCards,
    isLastProductionBoard,
    isOnlyDoneStage,
    activeOrders,
    archivedOrders,
    selectedOrder,
    selectedOrderID,
    selectOrder,
    returnOrderID,
    setReturnOrderID,
    returnToOrder,
    activeProducts,
    archivedProducts,
    productDrawerTarget,
    openProduct,
    setProductDrawerTarget,
    editorCard,
    setEditorCard,
    registerCardEditorGuard,
    openCard,
    archiveDialog,
    setArchiveDialog,
    namingDialog,
    setNamingDialog,
    orderDialog,
    setOrderDialog,
    quickCaptureOpen,
    setQuickCaptureOpen,
    aiAssistantOpen,
    setAIAssistantOpen,
    confirm,
    confirmState,
    resolveConfirm,
    fireworkStage,
    triggerFirework,
    refresh,
    updatePreferences,
    reconnectTransport,
    createBoard,
    renameBoard,
    setDefaultBoard,
    deleteBoard,
    setArchiveDays,
    saveStage,
    reorderStages,
    deleteStage,
    saveCardDraft,
    quickCreateCard,
    moveOrArchiveCard,
    deleteCard,
    removeClient,
    removeBrand,
    removeTag,
    saveOrder,
    archiveOrder,
    deleteOrder,
    saveOrderItem,
    recordProduction,
    recordProductionBatch,
    undoProduction,
    shipStock,
    undoShipment,
    linkCardToOrder,
    generateCardForOrder,
    completeLinkedCards,
    saveProduct,
    archiveProduct,
    setProductStarred,
    batchUpdateProducts,
    deleteProduct,
    saveProductVariant,
    reorderProductVariants,
    uploadProductImage,
    updateProductImage,
    linkProductCard,
    bindOrderItemProduct,
    extractProductsFromOrders,
    mergeProducts,
    writeSnapshot,
    exportBackup,
    importBackup,
  };

  return <StoreContext.Provider value={value}>{children}</StoreContext.Provider>;
}

export function useStore(): StoreContextValue {
  const ctx = useContext(StoreContext);
  if (!ctx) throw new Error("useStore must be used inside StoreProvider");
  return ctx;
}
