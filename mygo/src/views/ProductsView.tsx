import React, { useEffect, useMemo, useRef, useState } from "react";
import { Command } from "cmdk";
import {
  Archive,
  ArchiveRestore,
  ArrowUpDown,
  ArrowUpRight,
  Building2,
  Check,
  CheckSquare,
  ChevronDown,
  ChevronRight,
  ClipboardList,
  Expand,
  Eye,
  FileText,
  Folder,
  FolderOpen,
  GitMerge,
  ImagePlus,
  Layers,
  LayoutGrid,
  Link2,
  List,
  Loader2,
  MoreHorizontal,
  Package,
  Palette,
  Pencil,
  Plus,
  Search,
  SlidersHorizontal,
  Sparkles,
  Star,
  Tag,
  Trash2,
  X,
  XCircle,
} from "lucide-react";
import {
  desktopAPI,
  type Card,
  type Product,
  type ProductImage,
  type ProductStatus,
  type ProductVariant,
} from "../api/client";
import { useStore, type ProductDrawerTab } from "../state/store";
import { AnimatedNumber, AnimatedQty } from "../components/AnimatedNumber";
import { BoardDialog } from "../components/BoardDialog";
import { BoardDropdown, DisclosureMark, PanelList, PanelRow } from "../components/BoardDropdown";
import { BoardTooltip } from "../components/BoardTooltip";
import { Badge, BoardButton, DialogInput, DueBadge } from "../components/Controls";
import { FileDropzone, IMAGE_ACCEPT } from "../components/FileDropzone";
import { SortableList, SortableRow } from "../components/SortableList";
import { useSortableTable } from "../components/SortableTable";
import {
  MergeProductModal,
  ProductImageLightbox,
  ProductSeriesModal,
  ProductThumbnail,
  ProductVariantModal,
} from "../components/ProductComponents";
import {
  formatQty,
  itemShipped,
  newEmptyCard,
  orderPercent,
  stageColor,
} from "../utils/format";
import {
  PRODUCT_STATUSES,
  PRODUCT_UNCATEGORIZED,
  buildClientCounts,
  filterProducts,
  getProductCoverImage,
  getProductLinkedCards,
  getProductOrderLinks,
  getProductStats,
  getScopedGalleryImages,
  getVariantCoverImage,
  groupProducts,
  prepareProductImageFromBase64,
  prepareProductImageFromFile,
  productStatusInfo,
  seriesStatusSummary,
  sortProducts,
  useProductImageURL,
  type ProductGroupBy,
  type ProductSortBy,
  type ProductStats,
} from "../utils/productHelpers";
import { useOverlayEscape } from "../utils/overlayStack";

const listGrid =
  "grid min-w-[740px] grid-cols-[minmax(200px,1.5fr)_minmax(180px,1.4fr)_minmax(110px,0.9fr)_68px_88px_88px] items-center gap-3 px-4";

const SORT_LABELS: Record<ProductSortBy, string> = {
  starred: "星标优先",
  pending: "待产最多",
  updated: "最近更新",
  ordered: "订购最多",
  name: "名称 A-Z",
};

const GROUP_LABELS: Record<ProductGroupBy, string> = {
  none: "不分组",
  client: "按客户",
  category: "按分类",
};

export function ProductsView({ searchFocusTick }: { searchFocusTick: number }) {
  const store = useStore();
  const [viewMode, setViewMode] = useState<"grid" | "list">("grid");
  const [search, setSearch] = useState("");
  const [statusFilter, setStatusFilter] = useState<string>("");
  const [clientFilter, setClientFilter] = useState<string>("");
  const [clientSearch, setClientSearch] = useState("");
  const [categoryFilter, setCategoryFilter] = useState<string>("");
  const [selectedTags, setSelectedTags] = useState<string[]>([]);
  const [onlyPending, setOnlyPending] = useState(false);
  const [onlyStarred, setOnlyStarred] = useState(false);
  const [onlyUncategorized, setOnlyUncategorized] = useState(false);
  const [groupBy, setGroupBy] = useState<ProductGroupBy>("none");
  const [sortBy, setSortBy] = useState<ProductSortBy>("starred");
  const [collapsedGroups, setCollapsedGroups] = useState<Record<string, boolean>>({});
  const [showArchived, setShowArchived] = useState(false);
  const [previewVariantByProduct, setPreviewVariantByProduct] = useState<Record<string, string>>({});
  const [editingSeries, setEditingSeries] = useState<{ open: boolean; product: Product | null }>({
    open: false,
    product: null,
  });
  const [extracting, setExtracting] = useState(false);
  const [batchMode, setBatchMode] = useState(false);
  const [selectedIDs, setSelectedIDs] = useState<Set<string>>(() => new Set());
  const [batchCategory, setBatchCategory] = useState("");
  const [batchTag, setBatchTag] = useState("");
  const [batchBusy, setBatchBusy] = useState(false);

  const searchRef = useRef<HTMLInputElement>(null);
  const lastSearchTick = useRef(searchFocusTick);
  useEffect(() => {
    if (searchFocusTick > lastSearchTick.current) {
      lastSearchTick.current = searchFocusTick;
      searchRef.current?.focus();
    }
  }, [searchFocusTick]);

  const pool = showArchived ? store.archivedProducts : store.activeProducts;

  const clientCounts = useMemo(() => buildClientCounts(pool), [pool]);
  const visibleClients = useMemo(() => {
    const q = clientSearch.trim().toLowerCase();
    if (!q) return clientCounts;
    return clientCounts.filter((c) => c.name.toLowerCase().includes(q));
  }, [clientCounts, clientSearch]);

  const categories = useMemo(() => {
    const s = new Set<string>();
    for (const p of store.data.products ?? []) {
      if (p.category.trim()) s.add(p.category.trim());
    }
    return Array.from(s).sort((a, b) => a.localeCompare(b, "zh-CN"));
  }, [store.data.products]);

  const allTags = useMemo(() => {
    const counts = new Map<string, number>();
    for (const p of store.data.products ?? []) {
      for (const t of p.tags) {
        const trimmed = t.trim();
        if (trimmed) counts.set(trimmed, (counts.get(trimmed) ?? 0) + 1);
      }
    }
    return Array.from(counts.entries())
      .sort((a, b) => (b[1] !== a[1] ? b[1] - a[1] : a[0].localeCompare(b[0], "zh-CN")))
      .map(([name]) => name);
  }, [store.data.products]);

  const unmatchedOrderItemCount = useMemo(() => {
    let count = 0;
    for (const o of store.data.orders) {
      for (const it of o.items) {
        if (!it.productID) count++;
      }
    }
    return count;
  }, [store.data.orders]);

  const statsMap = useMemo(() => {
    const map = new Map<string, ProductStats>();
    for (const p of pool) {
      map.set(p.id, getProductStats(store.data.orders, store.data.cards, p, "all"));
    }
    return map;
  }, [pool, store.data.orders, store.data.cards]);

  const filtered = useMemo(() => {
    const matched = filterProducts(pool, statsMap, {
      search,
      client: clientFilter,
      status: statusFilter,
      category: categoryFilter,
      tags: selectedTags,
      onlyPending,
      onlyStarred,
      onlyUncategorized,
    });
    return sortProducts(matched, statsMap, sortBy);
  }, [
    pool,
    statsMap,
    search,
    clientFilter,
    statusFilter,
    categoryFilter,
    selectedTags,
    onlyPending,
    onlyStarred,
    onlyUncategorized,
    sortBy,
  ]);

  const groups = useMemo(
    () => groupProducts(filtered, statsMap, groupBy),
    [filtered, statsMap, groupBy]
  );

  const totalVariantsCount = useMemo(
    () => filtered.reduce((sum, p) => sum + p.variants.length, 0),
    [filtered]
  );

  const tableColumns = useMemo(
    () => [
      {
        id: "name",
        header: "总品名 / 系列",
        accessorFn: (p: Product) => `${p.name} ${p.modelPrefix}`,
        sortFn: "alphanumeric" as const,
      },
      {
        id: "variants",
        header: "旗下配色 / 子款",
        accessorFn: (p: Product) => p.variants.length,
        sortFn: "basic" as const,
      },
      {
        id: "client",
        header: "客户 / 品牌",
        accessorFn: (p: Product) => `${p.client} ${p.brand}`,
        sortFn: "alphanumeric" as const,
      },
      {
        id: "cards",
        header: "关联卡片",
        accessorFn: (p: Product) => statsMap.get(p.id)?.cardCount ?? 0,
        sortFn: "basic" as const,
      },
      {
        id: "ordered",
        header: "累计订购",
        accessorFn: (p: Product) => statsMap.get(p.id)?.ordered ?? 0,
        sortFn: "basic" as const,
      },
      {
        id: "pending",
        header: "全系列待产",
        accessorFn: (p: Product) => statsMap.get(p.id)?.pending ?? 0,
        sortFn: "basic" as const,
      },
    ],
    [statsMap]
  );
  const getRowId = useMemo(() => (p: Product) => p.id, []);
  const table = useSortableTable(filtered, tableColumns, getRowId);

  const selectedProduct = useMemo(() => {
    if (!store.productDrawerTarget) return null;
    return (store.data.products ?? []).find((p) => p.id === store.productDrawerTarget?.productID) ?? null;
  }, [store.data.products, store.productDrawerTarget]);

  const popoverFilterCount =
    (onlyPending ? 1 : 0) +
    (onlyStarred ? 1 : 0) +
    (onlyUncategorized ? 1 : 0) +
    (statusFilter ? 1 : 0) +
    (categoryFilter ? 1 : 0) +
    selectedTags.length;

  const clearPopoverFilters = () => {
    setOnlyPending(false);
    setOnlyStarred(false);
    setOnlyUncategorized(false);
    setStatusFilter("");
    setCategoryFilter("");
    setSelectedTags([]);
  };

  const resetAllFilters = () => {
    setSearch("");
    setClientFilter("");
    clearPopoverFilters();
  };

  const toggleTag = (tag: string) => {
    setSelectedTags((prev) =>
      prev.includes(tag) ? prev.filter((t) => t !== tag) : [...prev, tag]
    );
  };

  const toggleStar = async (product: Product) => {
    const next = !product.starred;
    const ok = await store.setProductStarred(product.id, next);
    if (ok) {
      store.showNotice(next ? `已星标置顶「${product.name}」` : `已取消星标「${product.name}」`);
    }
  };

  const toggleBatchSelect = (id: string) => {
    setSelectedIDs((prev) => {
      const next = new Set(prev);
      if (next.has(id)) next.delete(id);
      else next.add(id);
      return next;
    });
  };

  const exitBatchMode = () => {
    setBatchMode(false);
    setSelectedIDs(new Set());
    setBatchCategory("");
    setBatchTag("");
  };

  const runBatchUpdate = async (
    payload: { category?: string; addTag?: string; starred?: boolean; archived?: boolean },
    noticeText: string,
    clearAfter = false
  ) => {
    const ids = Array.from(selectedIDs);
    if (ids.length === 0 || batchBusy) return;
    setBatchBusy(true);
    try {
      const ok = await store.batchUpdateProducts({ productIDs: ids, ...payload });
      if (ok) {
        store.showNotice(noticeText);
        if (clearAfter) setSelectedIDs(new Set());
      }
    } finally {
      setBatchBusy(false);
    }
  };

  const handleExtractFromOrders = async () => {
    if (extracting) return;
    const ans = await store.confirm({
      title: "从历史订单提取产品库？",
      message: `当前有 ${unmatchedOrderItemCount} 条未关联产品的订单明细。系统将按型号与料号自动生成对应产品系列与子款，并回绑订单明细（不影响已有产量和出货数据）。`,
      confirmLabel: "开始提取",
    });
    if (ans !== "confirm") return;
    setExtracting(true);
    try {
      await store.extractProductsFromOrders();
    } finally {
      setExtracting(false);
    }
  };

  const renderListRows = (rows: Product[]) => (
    <div
      style={{ boxShadow: "var(--shadow-panel)" }}
      className="rounded-[12px] bg-[var(--bg-surface)] border border-[var(--hairline)] overflow-x-auto"
    >
      <div
        className={`${listGrid} h-[34px] text-[11.5px] font-medium text-[var(--text-secondary)] bg-black/[0.022] dark:bg-white/[0.025] border-b border-[var(--hairline)]`}
      >
        {groupBy === "none" ? (
          table.headers
        ) : (
          <>
            <span>总品名 / 系列</span>
            <span>旗下配色 / 子款</span>
            <span>客户 / 品牌</span>
            <span>关联卡片</span>
            <span className="text-right">累计订购</span>
            <span className="text-right">全系列待产</span>
          </>
        )}
      </div>
      {rows.map((p, idx) => {
        const cover = getProductCoverImage(p);
        const stats = statsMap.get(p.id)!;
        const isChecked = selectedIDs.has(p.id);
        return (
          <div
            key={p.id}
            onClick={() =>
              batchMode ? toggleBatchSelect(p.id) : store.openProduct(p.id, undefined, "overview")
            }
            className={`${listGrid} py-2.5 hover:bg-black/[0.022] dark:hover:bg-white/[0.025] cursor-pointer transition-colors ${
              idx > 0 ? "border-t border-[var(--hairline)]" : ""
            } ${isChecked ? "bg-[var(--accent-soft)]/50" : ""}`}
          >
            <div className="flex items-center gap-2 min-w-0">
              {batchMode && (
                <input
                  type="checkbox"
                  checked={isChecked}
                  onClick={(e) => e.stopPropagation()}
                  onChange={() => toggleBatchSelect(p.id)}
                  className="h-3.5 w-3.5 accent-[var(--accent)] cursor-pointer shrink-0"
                />
              )}
              <button
                type="button"
                title={p.starred ? "取消星标" : "星标置顶"}
                onClick={(e) => {
                  e.stopPropagation();
                  void toggleStar(p);
                }}
                className={`shrink-0 p-0.5 rounded cursor-pointer transition-colors ${
                  p.starred
                    ? "text-amber-500"
                    : "text-[var(--text-tertiary)] hover:text-amber-500"
                }`}
              >
                <Star className={`h-3.5 w-3.5 ${p.starred ? "fill-current" : ""}`} />
              </button>
              <ProductThumbnail
                image={cover}
                colorHex={p.variants[0]?.colorHex}
                name={p.name}
                className="w-11 h-9 rounded-[7px]"
              />
              <div className="min-w-0">
                <div className="font-semibold text-[13px] truncate">{p.name}</div>
                <div className="text-[11.5px] text-[var(--text-secondary)] truncate font-mono">
                  {[p.modelPrefix, p.category].filter(Boolean).join(" · ") || "—"}
                </div>
              </div>
            </div>

            <div className="flex items-center gap-1 flex-wrap min-w-0">
              {p.variants.slice(0, 5).map((v) => (
                <button
                  key={v.id}
                  type="button"
                  onClick={(e) => {
                    e.stopPropagation();
                    if (batchMode) toggleBatchSelect(p.id);
                    else store.openProduct(p.id, v.id, "overview");
                  }}
                  className="inline-flex items-center gap-1 rounded-full border border-[var(--hairline-strong)] bg-[var(--bg-window)] hover:border-[var(--accent)] px-2 py-0.5 text-[11px] cursor-pointer transition-colors"
                >
                  <span
                    className="h-2 w-2 rounded-full border border-black/20 shrink-0"
                    style={{ background: v.colorHex }}
                  />
                  <span className="truncate max-w-[74px]">{v.name}</span>
                </button>
              ))}
              {p.variants.length > 5 && (
                <span className="text-[11px] text-[var(--text-secondary)]">
                  +{p.variants.length - 5}
                </span>
              )}
            </div>

            <div className="min-w-0">
              <div className="text-[12.5px] truncate">{p.client || "—"}</div>
              {p.brand && (
                <div className="text-[11px] text-[var(--text-secondary)] truncate">
                  {p.brand}
                </div>
              )}
            </div>

            <div className="text-[12.5px] tabular-nums text-[var(--text-secondary)]">
              {stats.cardCount || "—"}
            </div>

            <div className="text-[12.5px] tabular-nums text-right">
              {stats.ordered > 0 ? formatQty(stats.ordered) : "—"}
            </div>

            <div
              className={`text-[12.5px] tabular-nums text-right font-semibold ${
                stats.pending > 0 ? "text-[var(--accent)]" : "text-[var(--text-tertiary)]"
              }`}
            >
              {stats.pending > 0 ? `${formatQty(stats.pending)} ${p.unit}` : "—"}
            </div>
          </div>
        );
      })}
    </div>
  );

  const renderGridCards = (items: Product[]) => (
    <div className="grid grid-cols-1 sm:grid-cols-2 lg:grid-cols-3 xl:grid-cols-4 gap-4">
      {items.map((product) => (
        <ProductSeriesCard
          key={product.id}
          product={product}
          stats={statsMap.get(product.id)!}
          previewVariantID={previewVariantByProduct[product.id]}
          selected={selectedProduct?.id === product.id}
          batchMode={batchMode}
          checked={selectedIDs.has(product.id)}
          onToggleCheck={() => toggleBatchSelect(product.id)}
          onToggleStar={() => void toggleStar(product)}
          onPreviewVariant={(variantID) =>
            setPreviewVariantByProduct((prev) => ({ ...prev, [product.id]: variantID }))
          }
          onOpen={(variantID) => store.openProduct(product.id, variantID, "overview")}
        />
      ))}
    </div>
  );

  const displayLabel =
    groupBy !== "none" ? `${GROUP_LABELS[groupBy]} · ${SORT_LABELS[sortBy]}` : SORT_LABELS[sortBy];

  return (
    <div className="flex-1 flex flex-col min-h-0 min-w-0 bg-[var(--bg-window)] relative">
      {/* Header: Strictly 2 Rows */}
      <div className="shrink-0 px-5 pt-2.5 pb-3 border-b border-[var(--hairline)] flex flex-col gap-2.5 bg-[var(--bg-window)]">
        {/* Row 1: Title + View Switch + More Menu + Primary Action */}
        <div className="flex flex-wrap items-center gap-2.5">
          <div className="flex items-center gap-2 min-w-0">
            <h1 className="text-[18px] font-bold tracking-tight">产品档案</h1>
            <span className="rounded-full bg-[var(--bg-surface-subtle)] px-2 py-0.5 text-[11.5px] font-medium text-[var(--text-secondary)] tabular-nums">
              <AnimatedNumber value={filtered.length} /> 系列 · <AnimatedNumber value={totalVariantsCount} /> 配色
            </span>
            {showArchived && (
              <span className="rounded-full bg-amber-500/15 text-amber-600 dark:text-amber-400 px-2 py-0.5 text-[11px] font-medium">
                已归档
              </span>
            )}
          </div>

          <div className="flex-1" />

          {/* Grid / List switcher */}
          <div className="inline-flex items-center gap-0.5 rounded-[8px] bg-[var(--bg-surface-subtle)] p-0.5 border border-[var(--hairline)]">
            <BoardTooltip content="画廊图库视图">
              <button
                type="button"
                onClick={() => setViewMode("grid")}
                className={`inline-flex items-center gap-1 h-[24px] px-2 rounded-[6px] text-[12px] font-medium cursor-pointer transition-colors ${
                  viewMode === "grid"
                    ? "bg-[var(--bg-surface)] text-[var(--text-primary)] shadow-xs"
                    : "text-[var(--text-secondary)] hover:text-[var(--text-primary)]"
                }`}
              >
                <LayoutGrid className="h-3.5 w-3.5" />
                <span>图库</span>
              </button>
            </BoardTooltip>
            <BoardTooltip content="紧凑列表视图">
              <button
                type="button"
                onClick={() => setViewMode("list")}
                className={`inline-flex items-center gap-1 h-[24px] px-2 rounded-[6px] text-[12px] font-medium cursor-pointer transition-colors ${
                  viewMode === "list"
                    ? "bg-[var(--bg-surface)] text-[var(--text-primary)] shadow-xs"
                    : "text-[var(--text-secondary)] hover:text-[var(--text-primary)]"
                }`}
              >
                <List className="h-3.5 w-3.5" />
                <span>列表</span>
              </button>
            </BoardTooltip>
          </div>

          {batchMode && (
            <BoardButton size="sm" primary onClick={exitBatchMode}>
              <Check className="h-3.5 w-3.5" />
              <span>完成整理</span>
            </BoardButton>
          )}

          {/* More Menu (...) */}
          <BoardDropdown
            width={220}
            align="right"
            trigger={
              <div className="relative inline-flex items-center justify-center h-[28px] w-[28px] rounded-[7px] bg-[var(--bg-surface-subtle)] hover:bg-[var(--bg-surface-hover)] border border-[var(--hairline)] text-[var(--text-secondary)] hover:text-[var(--text-primary)] transition-colors">
                <MoreHorizontal className="h-4 w-4" />
                {unmatchedOrderItemCount > 0 && !showArchived && (
                  <span className="absolute top-1 right-1 h-1.5 w-1.5 rounded-full bg-rose-500" />
                )}
              </div>
            }
          >
            {(close) => (
              <PanelList>
                <PanelRow
                  title={batchMode ? "退出批量整理" : "批量整理产品"}
                  selected={batchMode}
                  onClick={() => {
                    if (batchMode) exitBatchMode();
                    else setBatchMode(true);
                    close();
                  }}
                />
                {unmatchedOrderItemCount > 0 && (
                  <PanelRow
                    title={extracting ? "正在从订单提取…" : `从历史订单提取 (${unmatchedOrderItemCount})`}
                    onClick={() => {
                      close();
                      void handleExtractFromOrders();
                    }}
                  />
                )}
                {(store.archivedProducts.length > 0 || showArchived) && (
                  <PanelRow
                    title={showArchived ? "返回在售产品" : `查看已归档 (${store.archivedProducts.length})`}
                    selected={showArchived}
                    onClick={() => {
                      setShowArchived((v) => !v);
                      setSelectedIDs(new Set());
                      close();
                    }}
                  />
                )}
              </PanelList>
            )}
          </BoardDropdown>

          <BoardButton
            primary
            size="sm"
            onClick={() => setEditingSeries({ open: true, product: null })}
          >
            <Plus className="h-3.5 w-3.5" />
            <span>新建产品</span>
          </BoardButton>
        </div>

        {/* Row 2: Strictly 4 Controls (Search + Client + Filter + Display) */}
        <div className="flex flex-wrap items-center gap-2">
          {/* 1. Multi-keyword Search */}
          <div className="flex items-center gap-1.5 h-[28px] w-[290px] max-w-full rounded-[7px] bg-[var(--bg-surface-subtle)] border border-[var(--hairline)] focus-within:border-[var(--accent)]/65 px-2.5">
            <Search className="h-3 w-3 text-[var(--text-secondary)] shrink-0" />
            <input
              ref={searchRef}
              value={search}
              onChange={(e) => setSearch(e.target.value)}
              placeholder="空格分词搜：型号 配色 SKU 客户 标签…"
              className="w-full bg-transparent text-[12.5px] outline-none placeholder:text-[var(--text-tertiary)]"
            />
            {search && (
              <button
                type="button"
                onClick={() => setSearch("")}
                className="text-[var(--text-secondary)] hover:text-[var(--text-primary)] cursor-pointer"
              >
                <XCircle className="h-3.5 w-3.5" />
              </button>
            )}
          </div>

          {/* 2. Searchable Client Dropdown */}
          <BoardDropdown
            width={220}
            trigger={
              <div
                className={`flex items-center gap-1.5 h-[28px] max-w-[170px] rounded-[7px] px-2.5 text-[12.5px] ${
                  clientFilter
                    ? "bg-[var(--accent-soft)] text-[var(--accent)] font-medium"
                    : "bg-[var(--bg-surface-subtle)]"
                }`}
              >
                <Building2 className="h-3 w-3 opacity-75 shrink-0" />
                <span className="truncate">{clientFilter || "全部客户"}</span>
                <DisclosureMark />
              </div>
            }
          >
            {(close) => (
              <div className="p-1.5 space-y-1.5">
                {clientCounts.length > 8 && (
                  <div className="flex items-center gap-1.5 h-[28px] px-2 rounded-[6px] bg-[var(--bg-surface-subtle)] border border-[var(--hairline)]">
                    <Search className="h-3 w-3 text-[var(--text-tertiary)] shrink-0" />
                    <input
                      value={clientSearch}
                      onChange={(e) => setClientSearch(e.target.value)}
                      onClick={(e) => e.stopPropagation()}
                      placeholder="搜索客户…"
                      className="w-full bg-transparent text-[12px] outline-none placeholder:text-[var(--text-tertiary)]"
                    />
                  </div>
                )}
                <div className="max-h-[240px] overflow-y-auto space-y-0.5">
                  {!clientSearch.trim() && (
                    <button
                      type="button"
                      onClick={() => {
                        setClientFilter("");
                        setClientSearch("");
                        close();
                      }}
                      className={`w-full flex items-center justify-between gap-2 px-2.5 py-1.5 rounded-[6px] text-[12.5px] cursor-pointer transition-colors ${
                        !clientFilter
                          ? "bg-[var(--accent-soft)] text-[var(--accent)] font-medium"
                          : "hover:bg-[var(--bg-surface-hover)]"
                      }`}
                    >
                      <span>全部客户</span>
                      <span className="text-[11px] opacity-70 tabular-nums">{pool.length}</span>
                    </button>
                  )}
                  {visibleClients.map((c) => (
                    <button
                      key={c.name}
                      type="button"
                      onClick={() => {
                        setClientFilter(c.name);
                        setClientSearch("");
                        close();
                      }}
                      className={`w-full flex items-center justify-between gap-2 px-2.5 py-1.5 rounded-[6px] text-[12.5px] cursor-pointer transition-colors ${
                        clientFilter === c.name
                          ? "bg-[var(--accent-soft)] text-[var(--accent)] font-medium"
                          : "hover:bg-[var(--bg-surface-hover)]"
                      }`}
                    >
                      <span className="truncate">{c.name}</span>
                      <span className="text-[11px] opacity-70 tabular-nums">{c.count}</span>
                    </button>
                  ))}
                  {visibleClients.length === 0 && (
                    <div className="py-3 text-center text-[12px] text-[var(--text-tertiary)]">
                      无匹配客户
                    </div>
                  )}
                </div>
              </div>
            )}
          </BoardDropdown>

          {/* 3. Aggregated Filter Dropdown */}
          <BoardDropdown
            width={320}
            trigger={
              <div
                className={`flex items-center gap-1.5 h-[28px] rounded-[7px] px-2.5 text-[12.5px] ${
                  popoverFilterCount > 0
                    ? "bg-[var(--accent-soft)] text-[var(--accent)] font-medium"
                    : "bg-[var(--bg-surface-subtle)]"
                }`}
              >
                <SlidersHorizontal className="h-3 w-3 opacity-75 shrink-0" />
                <span>筛选</span>
                {popoverFilterCount > 0 && (
                  <span className="rounded-full bg-[var(--accent)] text-white px-1.5 text-[10.5px] leading-[16px] tabular-nums">
                    {popoverFilterCount}
                  </span>
                )}
                <DisclosureMark />
              </div>
            }
          >
            {(close) => (
              <div
                onClick={(e) => e.stopPropagation()}
                className="p-3 space-y-3 text-[12px]"
              >
                <div className="space-y-1.5">
                  <div className="text-[11px] font-medium text-[var(--text-secondary)]">常用快捷</div>
                  <div className="flex flex-wrap gap-1.5">
                    <FilterChip
                      active={onlyPending}
                      label="只看有待产"
                      onClick={() => setOnlyPending((v) => !v)}
                    />
                    <FilterChip
                      active={onlyStarred}
                      label="只看星标"
                      onClick={() => setOnlyStarred((v) => !v)}
                    />
                    <FilterChip
                      active={onlyUncategorized}
                      label="待整理 (缺分类/图)"
                      onClick={() => setOnlyUncategorized((v) => !v)}
                    />
                  </div>
                </div>

                <div className="space-y-1.5">
                  <div className="text-[11px] font-medium text-[var(--text-secondary)]">产品状态</div>
                  <div className="flex flex-wrap gap-1.5">
                    {PRODUCT_STATUSES.map((st) => (
                      <FilterChip
                        key={st.value}
                        active={statusFilter === st.value}
                        dot={st.color}
                        label={st.label}
                        onClick={() =>
                          setStatusFilter((cur) => (cur === st.value ? "" : st.value))
                        }
                      />
                    ))}
                  </div>
                </div>

                <div className="space-y-1.5">
                  <div className="text-[11px] font-medium text-[var(--text-secondary)]">产品分类</div>
                  <div className="flex flex-wrap gap-1.5 max-h-[96px] overflow-y-auto">
                    {categories.map((cat) => (
                      <FilterChip
                        key={cat}
                        active={categoryFilter === cat}
                        label={cat}
                        onClick={() =>
                          setCategoryFilter((cur) => (cur === cat ? "" : cat))
                        }
                      />
                    ))}
                    <FilterChip
                      active={categoryFilter === PRODUCT_UNCATEGORIZED}
                      label="未归类"
                      onClick={() =>
                        setCategoryFilter((cur) =>
                          cur === PRODUCT_UNCATEGORIZED ? "" : PRODUCT_UNCATEGORIZED
                        )
                      }
                    />
                  </div>
                </div>

                {allTags.length > 0 && (
                  <div className="space-y-1.5">
                    <div className="text-[11px] font-medium text-[var(--text-secondary)]">
                      标签（可多选）
                    </div>
                    <div className="flex flex-wrap gap-1.5 max-h-[96px] overflow-y-auto">
                      {allTags.map((tag) => (
                        <FilterChip
                          key={tag}
                          active={selectedTags.includes(tag)}
                          label={`#${tag}`}
                          onClick={() => toggleTag(tag)}
                        />
                      ))}
                    </div>
                  </div>
                )}

                <div className="pt-2 border-t border-[var(--hairline)] flex items-center justify-between">
                  <button
                    type="button"
                    onClick={clearPopoverFilters}
                    className="text-[11.5px] text-[var(--text-secondary)] hover:text-[var(--text-primary)] cursor-pointer"
                  >
                    清空筛选
                  </button>
                  <BoardButton size="sm" primary onClick={close}>
                    完成
                  </BoardButton>
                </div>
              </div>
            )}
          </BoardDropdown>

          {/* 4. Unified Display Dropdown (Group By + Sort By) */}
          <BoardDropdown
            width={210}
            trigger={
              <div
                className={`flex items-center gap-1.5 h-[28px] rounded-[7px] px-2.5 text-[12.5px] ${
                  groupBy !== "none" || sortBy !== "starred"
                    ? "bg-[var(--accent-soft)] text-[var(--accent)] font-medium"
                    : "bg-[var(--bg-surface-subtle)]"
                }`}
              >
                <ArrowUpDown className="h-3 w-3 opacity-75 shrink-0" />
                <span>{displayLabel}</span>
                <DisclosureMark />
              </div>
            }
          >
            {(close) => (
              <div className="p-1.5 space-y-2 text-[12.5px]">
                <div className="space-y-0.5">
                  <div className="px-2 py-1 text-[11px] font-medium text-[var(--text-secondary)]">
                    分组方式
                  </div>
                  {(["none", "client", "category"] as ProductGroupBy[]).map((g) => (
                    <PanelRow
                      key={g}
                      title={
                        g === "none" ? "不分组（平铺）" : g === "client" ? "按客户分组" : "按分类分组"
                      }
                      selected={groupBy === g}
                      onClick={() => {
                        setGroupBy(g);
                        setCollapsedGroups({});
                        close();
                      }}
                    />
                  ))}
                </div>
                <div className="border-t border-[var(--hairline)] pt-1.5 space-y-0.5">
                  <div className="px-2 py-1 text-[11px] font-medium text-[var(--text-secondary)]">
                    排序方式
                  </div>
                  {(["starred", "pending", "updated", "ordered", "name"] as ProductSortBy[]).map(
                    (s) => (
                      <PanelRow
                        key={s}
                        title={SORT_LABELS[s]}
                        selected={sortBy === s}
                        onClick={() => {
                          setSortBy(s);
                          close();
                        }}
                      />
                    )
                  )}
                </div>
              </div>
            )}
          </BoardDropdown>

          {(clientFilter || search || popoverFilterCount > 0) && (
            <button
              type="button"
              onClick={resetAllFilters}
              className="text-[12px] text-[var(--accent)] hover:underline cursor-pointer px-1"
            >
              重置
            </button>
          )}
        </div>

        {/* Dynamic Active Filter Pills (ONLY rendered when popover filters are active) */}
        {popoverFilterCount > 0 && (
          <div className="flex flex-wrap items-center gap-1.5">
            {onlyPending && (
              <ActiveFilterPill label="有待产" onRemove={() => setOnlyPending(false)} />
            )}
            {onlyStarred && (
              <ActiveFilterPill label="星标" onRemove={() => setOnlyStarred(false)} />
            )}
            {onlyUncategorized && (
              <ActiveFilterPill label="待整理" onRemove={() => setOnlyUncategorized(false)} />
            )}
            {statusFilter && (
              <ActiveFilterPill
                label={`状态: ${productStatusInfo(statusFilter).label}`}
                onRemove={() => setStatusFilter("")}
              />
            )}
            {categoryFilter && (
              <ActiveFilterPill
                label={`分类: ${categoryFilter === PRODUCT_UNCATEGORIZED ? "未归类" : categoryFilter}`}
                onRemove={() => setCategoryFilter("")}
              />
            )}
            {selectedTags.map((tag) => (
              <ActiveFilterPill
                key={tag}
                label={`#${tag}`}
                onRemove={() => toggleTag(tag)}
              />
            ))}
          </div>
        )}
      </div>

      {/* Main Content */}
      <div className="flex-1 min-h-0 overflow-y-auto p-5 pb-20">
        {filtered.length === 0 ? (
          <div className="h-full min-h-[340px] flex items-center justify-center">
            <div
              style={{ boxShadow: "var(--shadow-panel)" }}
              className="w-full max-w-[440px] rounded-[14px] bg-[var(--bg-surface)] border border-[var(--hairline)] px-8 py-8 flex flex-col items-center text-center gap-3.5"
            >
              <div className="h-14 w-14 rounded-full bg-[var(--accent-soft)] flex items-center justify-center text-[var(--accent)]">
                <Package className="h-6 w-6" />
              </div>
              <div className="space-y-1.5">
                <h2 className="text-[16px] font-semibold">
                  {pool.length === 0
                    ? showArchived
                      ? "暂无已归档产品"
                      : "开始搭建你的产品库"
                    : "没有匹配的产品系列"}
                </h2>
                <p className="text-[12.5px] text-[var(--text-secondary)] leading-relaxed">
                  {pool.length === 0
                    ? "按「总品名/系列 → 多配色/子款」管理实拍图、料号与工艺资料，打通样品打样与量产订单。"
                    : "试试清空搜索词或调整筛选条件。"}
                </p>
              </div>
              <div className="flex flex-wrap items-center justify-center gap-2 pt-1">
                {pool.length > 0 && (
                  <BoardButton onClick={resetAllFilters}>重置全部筛选</BoardButton>
                )}
                <BoardButton
                  primary
                  onClick={() => setEditingSeries({ open: true, product: null })}
                >
                  <Plus className="h-3.5 w-3.5" />
                  <span>新建产品系列</span>
                </BoardButton>
                {unmatchedOrderItemCount > 0 && !showArchived && (
                  <BoardButton disabled={extracting} onClick={() => void handleExtractFromOrders()}>
                    <Sparkles className="h-3.5 w-3.5 text-[var(--accent)]" />
                    <span>从订单一键提取 ({unmatchedOrderItemCount})</span>
                  </BoardButton>
                )}
              </div>
            </div>
          </div>
        ) : groupBy === "none" ? (
          viewMode === "grid" ? (
            renderGridCards(filtered)
          ) : (
            renderListRows(table.rows.map((r) => r.original))
          )
        ) : (
          <div className="space-y-5">
            {groups.map((grp) => {
              const collapsed = !!collapsedGroups[grp.key];
              return (
                <section key={grp.key} className="space-y-2.5">
                  <button
                    type="button"
                    onClick={() =>
                      setCollapsedGroups((prev) => ({ ...prev, [grp.key]: !prev[grp.key] }))
                    }
                    className="w-full flex items-center justify-between gap-2 px-3 py-1.5 rounded-[9px] bg-[var(--bg-surface-subtle)] hover:bg-[var(--bg-surface-hover)] border border-[var(--hairline)] cursor-pointer transition-colors"
                  >
                    <div className="flex items-center gap-2 text-[12.5px] font-semibold">
                      {collapsed ? (
                        <ChevronRight className="h-3.5 w-3.5 text-[var(--text-secondary)]" />
                      ) : (
                        <ChevronDown className="h-3.5 w-3.5 text-[var(--text-secondary)]" />
                      )}
                      <span>{grp.label}</span>
                      <span className="rounded-full bg-[var(--bg-surface)] px-2 py-0.5 text-[11px] font-normal text-[var(--text-secondary)] tabular-nums">
                        {grp.products.length} 系列
                      </span>
                    </div>
                    <div className="text-[11.5px] text-[var(--text-secondary)] tabular-nums">
                      {grp.pendingTotal > 0 ? (
                        <span>
                          待产合计{" "}
                          <strong className="text-[var(--accent)]">
                            {formatQty(grp.pendingTotal)}
                          </strong>
                        </span>
                      ) : (
                        "无待产"
                      )}
                    </div>
                  </button>
                  {!collapsed &&
                    (viewMode === "grid"
                      ? renderGridCards(grp.products)
                      : renderListRows(grp.products))}
                </section>
              );
            })}
          </div>
        )}
      </div>

      {/* Floating Batch Action Bar */}
      {batchMode && selectedIDs.size > 0 && (
        <div className="fixed bottom-5 left-1/2 -translate-x-1/2 z-30 max-w-[92vw]">
          <div
            style={{ boxShadow: "var(--shadow-dialog)" }}
            className="flex flex-wrap items-center gap-2 px-3.5 py-2 rounded-[12px] bg-[var(--bg-surface)] border border-[var(--accent)]/60 text-[12px]"
          >
            <span className="font-semibold flex items-center gap-1.5">
              <CheckSquare className="h-3.5 w-3.5 text-[var(--accent)]" />
              已选 <span className="text-[var(--accent)] tabular-nums">{selectedIDs.size}</span> 项
            </span>
            <button
              type="button"
              onClick={() => setSelectedIDs(new Set(filtered.map((p) => p.id)))}
              className="px-2 py-1 rounded-[6px] bg-[var(--bg-surface-subtle)] hover:bg-[var(--bg-surface-hover)] cursor-pointer"
            >
              全选当前
            </button>
            <span className="text-[var(--hairline-strong)]">|</span>

            <input
              list="batch-cat-datalist"
              value={batchCategory}
              onChange={(e) => setBatchCategory(e.target.value)}
              placeholder="改分类为…"
              className="h-[26px] w-[112px] rounded-[6px] bg-[var(--bg-surface-subtle)] border border-[var(--hairline)] px-2 text-[12px] outline-none"
            />
            <datalist id="batch-cat-datalist">
              {categories.map((c) => (
                <option key={c} value={c} />
              ))}
            </datalist>
            <BoardButton
              size="sm"
              disabled={batchBusy || !batchCategory.trim()}
              onClick={() => {
                const cat = batchCategory.trim();
                void runBatchUpdate(
                  { category: cat },
                  `已将 ${selectedIDs.size} 个产品归类到「${cat}」`
                ).then(() => setBatchCategory(""));
              }}
            >
              改分类
            </BoardButton>

            <input
              list="batch-tag-datalist"
              value={batchTag}
              onChange={(e) => setBatchTag(e.target.value)}
              placeholder="追加标签…"
              className="h-[26px] w-[104px] rounded-[6px] bg-[var(--bg-surface-subtle)] border border-[var(--hairline)] px-2 text-[12px] outline-none"
            />
            <datalist id="batch-tag-datalist">
              {allTags.map((t) => (
                <option key={t} value={t} />
              ))}
            </datalist>
            <BoardButton
              size="sm"
              disabled={batchBusy || !batchTag.trim()}
              onClick={() => {
                const tag = batchTag.trim();
                void runBatchUpdate(
                  { addTag: tag },
                  `已为 ${selectedIDs.size} 个产品追加标签 #${tag}`
                ).then(() => setBatchTag(""));
              }}
            >
              加标签
            </BoardButton>

            <BoardButton
              size="sm"
              disabled={batchBusy}
              onClick={() =>
                void runBatchUpdate({ starred: true }, `已星标置顶 ${selectedIDs.size} 个产品`)
              }
            >
              <Star className="h-3 w-3 text-amber-500 fill-current" />
              <span>置顶</span>
            </BoardButton>

            <BoardButton
              size="sm"
              disabled={batchBusy}
              onClick={() =>
                void runBatchUpdate(
                  { archived: !showArchived },
                  showArchived
                    ? `已恢复 ${selectedIDs.size} 个产品`
                    : `已归档 ${selectedIDs.size} 个产品`,
                  true
                )
              }
            >
              {showArchived ? (
                <>
                  <ArchiveRestore className="h-3 w-3" />
                  <span>恢复</span>
                </>
              ) : (
                <>
                  <Archive className="h-3 w-3" />
                  <span>归档</span>
                </>
              )}
            </BoardButton>

            <button
              type="button"
              onClick={() => setSelectedIDs(new Set())}
              className="px-1.5 py-1 text-[var(--text-secondary)] hover:text-[var(--text-primary)] cursor-pointer"
            >
              取消
            </button>
          </div>
        </div>
      )}

      {/* Right Slide-Over Detail Drawer */}
      {selectedProduct && (
        <ProductDetailDrawer
          product={selectedProduct}
          initialVariantID={store.productDrawerTarget?.variantID}
          initialTab={store.productDrawerTarget?.tab ?? "overview"}
          onEditSeries={() => setEditingSeries({ open: true, product: selectedProduct })}
          onClose={() => store.setProductDrawerTarget(null)}
        />
      )}

      {/* Create / Edit Series Modal */}
      {editingSeries.open && (
        <ProductSeriesModal
          original={editingSeries.product}
          onSaved={(saved) => {
            if (!editingSeries.product) {
              store.openProduct(saved.id, undefined, "overview");
            }
          }}
          onClose={() => setEditingSeries({ open: false, product: null })}
        />
      )}
    </div>
  );
}

function FilterChip({
  active,
  label,
  dot,
  onClick,
}: {
  active: boolean;
  label: string;
  dot?: string;
  onClick: () => void;
}) {
  return (
    <button
      type="button"
      onClick={onClick}
      className={`inline-flex items-center gap-1.5 rounded-full px-2.5 py-1 text-[11.5px] border cursor-pointer transition-colors ${
        active
          ? "bg-[var(--accent)] text-white border-[var(--accent)] font-medium"
          : "bg-[var(--bg-surface-subtle)] text-[var(--text-primary)] border-[var(--hairline)] hover:bg-[var(--bg-surface-hover)]"
      }`}
    >
      {dot && (
        <span
          className="h-1.5 w-1.5 rounded-full shrink-0"
          style={{ background: active ? "#ffffff" : dot }}
        />
      )}
      <span>{label}</span>
    </button>
  );
}

function ActiveFilterPill({ label, onRemove }: { label: string; onRemove: () => void }) {
  return (
    <span className="inline-flex items-center gap-1 rounded-full bg-[var(--accent-soft)] text-[var(--accent)] px-2 py-0.5 text-[11.5px] font-medium">
      <span>{label}</span>
      <button
        type="button"
        onClick={onRemove}
        className="hover:opacity-70 cursor-pointer"
        aria-label={`移除筛选 ${label}`}
      >
        <X className="h-3 w-3" />
      </button>
    </span>
  );
}

// ============================================================================
// Grid Card with Interactive Colorway Swatch Switching
// ============================================================================

function ProductSeriesCard({
  product,
  stats,
  previewVariantID,
  selected,
  batchMode,
  checked,
  onToggleCheck,
  onToggleStar,
  onPreviewVariant,
  onOpen,
}: {
  product: Product;
  stats: ProductStats;
  previewVariantID?: string;
  selected: boolean;
  batchMode: boolean;
  checked: boolean;
  onToggleCheck: () => void;
  onToggleStar: () => void;
  onPreviewVariant: (variantID: string) => void;
  onOpen: (variantID?: string) => void;
}) {
  const activeVarID = previewVariantID ?? product.variants[0]?.id;
  const activeVar = product.variants.find((v) => v.id === activeVarID);
  const cover = getProductCoverImage(product, activeVarID);
  const coverSrc = useProductImageURL(cover, false);
  const summary = seriesStatusSummary(product);

  return (
    <article
      onClick={() => (batchMode ? onToggleCheck() : onOpen(undefined))}
      style={{ boxShadow: "var(--shadow-card)" }}
      className={`group rounded-[13px] bg-[var(--bg-surface)] border overflow-hidden flex flex-col cursor-pointer transition-all hover:shadow-md ${
        checked || selected
          ? "border-[var(--accent)] ring-1 ring-[var(--accent)]"
          : "border-[var(--hairline)]"
      }`}
    >
      {/* 16:11 Cover Image */}
      <div
        className="relative aspect-[16/11] overflow-hidden flex items-center justify-center border-b border-[var(--hairline)]"
        style={{
          background: activeVar
            ? `linear-gradient(135deg, ${activeVar.colorHex}26, ${activeVar.colorHex}0a)`
            : "var(--bg-surface-subtle)",
        }}
      >
        {coverSrc ? (
          <img
            src={coverSrc}
            alt={product.name}
            className="w-full h-full object-cover group-hover:scale-[1.025] transition-transform duration-300"
          />
        ) : (
          <div className="flex flex-col items-center gap-1.5 text-[var(--text-tertiary)] select-none">
            <div className="h-11 w-11 rounded-[12px] flex items-center justify-center border border-[var(--hairline-strong)] bg-[var(--bg-surface)]/80">
              <Package
                className="h-5 w-5"
                style={{ color: activeVar?.colorHex || "var(--text-secondary)" }}
              />
            </div>
            <span className="text-[11px] font-medium">
              {activeVar ? activeVar.name : "暂无产品图"}
            </span>
          </div>
        )}

        {/* Top-left: Checkbox (batch mode) + Status Pill */}
        <div className="absolute top-2.5 left-2.5 flex items-center gap-1.5">
          {batchMode && (
            <input
              type="checkbox"
              checked={checked}
              onClick={(e) => e.stopPropagation()}
              onChange={onToggleCheck}
              className="h-4 w-4 accent-[var(--accent)] cursor-pointer rounded"
            />
          )}
          <span
            className="inline-flex items-center gap-1.5 rounded-full px-2 py-0.5 text-[11px] font-semibold backdrop-blur-md bg-[var(--bg-surface)]/90 border border-[var(--hairline)]"
            style={{ color: summary.color }}
          >
            <span className="h-1.5 w-1.5 rounded-full" style={{ background: summary.color }} />
            {summary.label}
          </span>
        </div>

        {/* Top-right: Star Button */}
        <button
          type="button"
          title={product.starred ? "取消星标" : "星标置顶"}
          onClick={(e) => {
            e.stopPropagation();
            onToggleStar();
          }}
          className={`absolute top-2.5 right-2.5 h-7 w-7 rounded-full flex items-center justify-center cursor-pointer transition-all backdrop-blur-md ${
            product.starred
              ? "bg-amber-400/95 text-amber-950 shadow-sm opacity-100"
              : "bg-black/45 text-white/90 hover:bg-black/65 opacity-0 group-hover:opacity-100"
          }`}
        >
          <Star className={`h-3.5 w-3.5 ${product.starred ? "fill-current" : ""}`} />
        </button>

        {/* Image Count */}
        {product.images.length > 0 && (
          <span className="absolute bottom-2 right-2 rounded-[6px] bg-black/60 text-white px-1.5 py-0.5 text-[11px] font-medium tabular-nums">
            {product.images.length} 图
          </span>
        )}
      </div>

      {/* Card Body */}
      <div className="p-3.5 flex-1 flex flex-col gap-2.5">
        <div className="min-w-0">
          <div className="flex items-start justify-between gap-2">
            <h3 className="text-[14.5px] font-bold leading-snug truncate group-hover:text-[var(--accent)] transition-colors">
              {product.name}
            </h3>
            {product.modelPrefix && (
              <span className="text-[11.5px] font-mono text-[var(--text-secondary)] shrink-0">
                {product.modelPrefix}
              </span>
            )}
          </div>
          <div className="mt-1 flex items-center gap-1.5 text-[11.5px] text-[var(--text-secondary)] truncate">
            {product.client && <span className="font-medium text-[var(--text-primary)]/80">{product.client}</span>}
            {product.client && product.brand && <span>·</span>}
            {product.brand && <span>{product.brand}</span>}
            {(product.client || product.brand) && product.category && <span>·</span>}
            {product.category && <span>{product.category}</span>}
          </div>
        </div>

        {/* Interactive Colorway Swatches */}
        {product.variants.length > 0 && (
          <div
            onClick={(e) => e.stopPropagation()}
            className="rounded-[9px] bg-[var(--bg-surface-subtle)] border border-[var(--hairline)] px-2.5 py-1.5 flex items-center justify-between gap-2"
          >
            <div className="flex items-center gap-1.5 flex-wrap">
              {product.variants.slice(0, 7).map((v) => {
                const isAct = v.id === activeVarID;
                const st = productStatusInfo(v.status);
                return (
                  <BoardTooltip
                    key={v.id}
                    content={`${v.name}${v.sku ? ` (${v.sku})` : ""} · ${st.label}`}
                  >
                    <button
                      type="button"
                      onClick={() => onPreviewVariant(v.id)}
                      aria-label={`预览配色 ${v.name}`}
                      className={`h-[18px] w-[18px] rounded-full border border-black/20 dark:border-white/25 cursor-pointer transition-transform ${
                        isAct
                          ? "scale-110 ring-2 ring-[var(--accent)] ring-offset-1 ring-offset-[var(--bg-surface)]"
                          : "hover:scale-105"
                      }`}
                      style={{ background: v.colorHex }}
                    />
                  </BoardTooltip>
                );
              })}
              {product.variants.length > 7 && (
                <span className="text-[10.5px] text-[var(--text-secondary)]">
                  +{product.variants.length - 7}
                </span>
              )}
            </div>
            {activeVar && (
              <button
                type="button"
                onClick={() => onOpen(activeVar.id)}
                className="inline-flex items-center gap-0.5 text-[11.5px] text-[var(--text-secondary)] hover:text-[var(--accent)] truncate max-w-[110px] cursor-pointer"
              >
                <span className="truncate">{activeVar.name}</span>
                <ArrowUpRight className="h-3 w-3 shrink-0" />
              </button>
            )}
          </div>
        )}

        {/* Linkage Footer */}
        <div className="mt-auto pt-2 border-t border-[var(--hairline)] flex items-center justify-between text-[11.5px] text-[var(--text-secondary)] tabular-nums">
          <div className="flex items-center gap-2.5">
            <span>
              配色 <strong className="text-[var(--text-primary)]">{product.variants.length}</strong>
            </span>
            <span>
              卡片 <strong className="text-[var(--text-primary)]">{stats.cardCount}</strong>
            </span>
            <span>
              订单 <strong className="text-[var(--text-primary)]">{stats.orderCount}</strong>
            </span>
          </div>
          {stats.pending > 0 ? (
            <span className="font-semibold text-[var(--accent)]">
              待产 {formatQty(stats.pending)}
            </span>
          ) : stats.ordered > 0 ? (
            <span className="font-medium text-emerald-600 dark:text-emerald-400">已完工</span>
          ) : (
            <span className="text-[var(--text-tertiary)]">无在制</span>
          )}
        </div>
      </div>
    </article>
  );
}

// ============================================================================
// Right Slide-Over Detail Drawer (Series <-> Specific Colorway)
// ============================================================================

function ProductDetailDrawer({
  product,
  initialVariantID,
  initialTab,
  onEditSeries,
  onClose,
}: {
  product: Product;
  initialVariantID?: string;
  initialTab: ProductDrawerTab;
  onEditSeries: () => void;
  onClose: () => void;
}) {
  const store = useStore();
  const [selectedVariantID, setSelectedVariantID] = useState<string>(initialVariantID ?? "all");
  const [tab, setTab] = useState<ProductDrawerTab>(initialTab);
  const [activeImageIndex, setActiveImageIndex] = useState(0);
  const [uploading, setUploading] = useState(false);
  const [variantModal, setVariantModal] = useState<{ open: boolean; variant: ProductVariant | null }>({
    open: false,
    variant: null,
  });
  const [lightboxIndex, setLightboxIndex] = useState<number | null>(null);
  const [editingCaption, setEditingCaption] = useState<{ id: string; text: string } | null>(null);
  const [newSampleModalOpen, setNewSampleModalOpen] = useState(false);
  const [mergeModalOpen, setMergeModalOpen] = useState(false);

  // Sync drawer state when navigating to a different product/variant via store.openProduct
  useEffect(() => {
    setSelectedVariantID(initialVariantID ?? "all");
    setTab(initialTab);
    setActiveImageIndex(0);
  }, [product.id, initialVariantID, initialTab]);

  // Keep valid variant if a variant was deleted
  const selectedVariant = useMemo(() => {
    if (selectedVariantID === "all") return undefined;
    return product.variants.find((v) => v.id === selectedVariantID);
  }, [product.variants, selectedVariantID]);

  useEffect(() => {
    if (selectedVariantID !== "all" && !selectedVariant) {
      setSelectedVariantID("all");
    }
  }, [selectedVariantID, selectedVariant]);

  const modalBlockingEscape =
    variantModal.open ||
    lightboxIndex !== null ||
    newSampleModalOpen ||
    mergeModalOpen ||
    Boolean(store.editorCard);
  useOverlayEscape(!modalBlockingEscape, onClose);

  const gallery = useMemo(
    () => getScopedGalleryImages(product, selectedVariant ? selectedVariant.id : "all"),
    [product, selectedVariant]
  );

  const safeIdx = Math.min(activeImageIndex, Math.max(0, gallery.length - 1));
  const activeImage = gallery[safeIdx];
  const activeFullSrc = useProductImageURL(activeImage, true);

  const linkedCards = useMemo(
    () => getProductLinkedCards(store.data.cards, product, selectedVariant?.id ?? "all"),
    [store.data.cards, product, selectedVariant]
  );
  const orderLinks = useMemo(
    () => getProductOrderLinks(store.data.orders, product, selectedVariant?.id ?? "all"),
    [store.data.orders, product, selectedVariant]
  );
  const stats = useMemo(
    () => getProductStats(store.data.orders, store.data.cards, product, selectedVariant?.id ?? "all"),
    [store.data.orders, store.data.cards, product, selectedVariant]
  );

  const uploadPreparedFiles = async (files: File[]) => {
    if (!files.length || uploading) return;
    setUploading(true);
    let successCount = 0;
    try {
      for (const file of files) {
        const prepared = await prepareProductImageFromFile(file);
        const ok = await store.uploadProductImage({
          productID: product.id,
          variantID: selectedVariant?.id,
          fileName: prepared.fileName,
          mimeType: prepared.mimeType,
          caption: prepared.fileName.replace(/\.[^.]+$/, ""),
          isCover: false,
          thumbDataURL: prepared.thumbDataURL,
          dataBase64: prepared.dataBase64,
        });
        if (ok) successCount++;
      }
      if (successCount > 0) {
        store.showNotice(
          `已上传 ${successCount} 张图片至${selectedVariant ? `「${selectedVariant.name}」` : `「${product.name} 系列」`}`
        );
      }
    } catch (e) {
      store.setError(e instanceof Error ? e.message : String(e));
    } finally {
      setUploading(false);
    }
  };

  const handleNativePickImages = async () => {
    if (uploading) return;
    setUploading(true);
    let successCount = 0;
    try {
      const picked = await desktopAPI.pickImages();
      for (const item of picked) {
        const prepared = await prepareProductImageFromBase64(item.fileName, item.contentBase64);
        const ok = await store.uploadProductImage({
          productID: product.id,
          variantID: selectedVariant?.id,
          fileName: prepared.fileName,
          mimeType: prepared.mimeType,
          caption: prepared.fileName.replace(/\.[^.]+$/, ""),
          isCover: false,
          thumbDataURL: prepared.thumbDataURL,
          dataBase64: prepared.dataBase64,
        });
        if (ok) successCount++;
      }
      if (successCount > 0) {
        store.showNotice(
          `已上传 ${successCount} 张图片至${selectedVariant ? `「${selectedVariant.name}」` : `「${product.name} 系列」`}`
        );
      }
    } catch (e) {
      store.setError(e instanceof Error ? e.message : String(e));
    } finally {
      setUploading(false);
    }
  };

  const handleDeleteImage = async (img: ProductImage) => {
    const ans = await store.confirm({
      title: "删除这张产品图片？",
      message: "删除后不可撤销；若为当前封面，系统会自动将下一张设为封面。",
      confirmLabel: "删除",
      destructive: true,
    });
    if (ans !== "confirm") return;
    if (await store.updateProductImage({ imageID: img.id, deleting: true })) {
      store.showNotice("已删除产品图片");
    }
  };

  const handleDeleteVariant = async (v: ProductVariant) => {
    const ans = await store.confirm({
      title: `删除配色「${v.name}」？`,
      message: "该配色下的专属图片将被删除；关联的样品卡片与订单明细将自动保留并退回关联到产品系列。",
      confirmLabel: "删除配色",
      destructive: true,
    });
    if (ans !== "confirm") return;
    const ok = await store.saveProductVariant(v, true);
    if (ok !== null) {
      setSelectedVariantID("all");
      store.showNotice(`已删除配色「${v.name}」`);
    }
  };

  const boardNameMap = useMemo(
    () => new Map(store.data.boards.map((b) => [b.id, b])),
    [store.data.boards]
  );
  const stageMap = useMemo(() => {
    const map = new Map<string, { name: string; color: string; done: boolean }>();
    for (const b of store.data.boards) {
      store.data.stages
        .filter((s) => s.boardID === b.id)
        .sort((a, c) => a.order - c.order)
        .forEach((st, idx) => {
          map.set(st.id, { name: st.name, color: stageColor(st, idx), done: st.done });
        });
    }
    return map;
  }, [store.data.boards, store.data.stages]);

  return (
    <>
      <div
        className="fixed inset-0 z-[80] bg-black/20 dark:bg-black/40"
        onMouseDown={onClose}
      />
      <aside
        role="dialog"
        aria-modal="true"
        aria-label={`产品详情 · ${product.name}`}
        style={{ boxShadow: "var(--shadow-dialog)" }}
        className="fixed top-0 right-0 bottom-0 z-[85] w-[620px] max-w-[94vw] bg-[var(--bg-panel)] border-l border-[var(--hairline-strong)] flex flex-col"
      >
        {/* Drawer Header */}
        <div className="px-5 py-3.5 border-b border-[var(--hairline)] flex items-start justify-between gap-3 shrink-0">
          <div className="min-w-0">
            <div className="flex items-center gap-2 flex-wrap">
              <h2 className="text-[16.5px] font-bold truncate">{product.name}</h2>
              {product.modelPrefix && (
                <span className="rounded-[5px] bg-[var(--bg-surface-subtle)] px-1.5 py-0.5 text-[11.5px] font-mono text-[var(--text-secondary)]">
                  {product.modelPrefix}
                </span>
              )}
              {product.archived && <Badge tone="orange">已归档</Badge>}
            </div>
            <div className="mt-0.5 text-[12px] text-[var(--text-secondary)] flex items-center gap-1.5 flex-wrap">
              <span>{product.client || "未指定客户"}</span>
              {product.brand && <span>· {product.brand}</span>}
              {product.category && <span>· {product.category}</span>}
            </div>
          </div>

          <div className="flex items-center gap-1.5 shrink-0">
            <BoardButton size="sm" onClick={onEditSeries}>
              <Pencil className="h-3.5 w-3.5" />
              <span>编辑系列</span>
            </BoardButton>
            <BoardDropdown
              width={160}
              align="right"
              trigger={
                <div className="h-[28px] w-[28px] rounded-[7px] bg-[var(--bg-surface-subtle)] hover:bg-[var(--bg-surface-hover)] flex items-center justify-center text-[var(--text-secondary)]">
                  <MoreHorizontal className="h-4 w-4" />
                </div>
              }
            >
              {(close) => (
                <>
                  {!product.archived && store.activeProducts.length > 1 && (
                    <PanelRow
                      title="合并到其他产品…"
                      icon={<GitMerge className="h-3.5 w-3.5" />}
                      onClick={() => {
                        close();
                        setMergeModalOpen(true);
                      }}
                    />
                  )}
                  <PanelRow
                    title={product.archived ? "取消归档" : "归档产品系列"}
                    icon={
                      product.archived ? (
                        <ArchiveRestore className="h-3.5 w-3.5" />
                      ) : (
                        <Archive className="h-3.5 w-3.5" />
                      )
                    }
                    onClick={() => {
                      close();
                      void store.archiveProduct(product.id, !product.archived).then((ok) => {
                        if (ok) store.showNotice(product.archived ? "已恢复产品系列" : "已归档产品系列");
                      });
                    }}
                  />
                  <PanelRow
                    title="永久删除"
                    icon={<Trash2 className="h-3.5 w-3.5" />}
                    danger
                    onClick={() => {
                      close();
                      void store.deleteProduct(product);
                    }}
                  />
                </>
              )}
            </BoardDropdown>
            <button
              type="button"
              onClick={onClose}
              aria-label="关闭详情"
              className="h-[28px] w-[28px] rounded-[7px] hover:bg-[var(--bg-surface-hover)] flex items-center justify-center text-[var(--text-secondary)] cursor-pointer"
            >
              <X className="h-4 w-4" />
            </button>
          </div>
        </div>

        {/* Colorway Switcher Strip */}
        <div className="px-5 py-2.5 border-b border-[var(--hairline)] bg-[var(--bg-window)]/65 flex items-center gap-1.5 overflow-x-auto no-scrollbar shrink-0">
          <button
            type="button"
            onClick={() => {
              setSelectedVariantID("all");
              setActiveImageIndex(0);
            }}
            className={`px-2.5 py-1 rounded-full text-[12px] whitespace-nowrap cursor-pointer border transition-colors ${
              !selectedVariant
                ? "bg-[var(--accent)] text-white border-[var(--accent)] font-medium"
                : "bg-[var(--bg-surface)] text-[var(--text-secondary)] border-[var(--hairline)] hover:text-[var(--text-primary)]"
            }`}
          >
            全部配色 ({product.variants.length})
          </button>

          {product.variants.map((v) => {
            const active = selectedVariant?.id === v.id;
            return (
              <button
                key={v.id}
                type="button"
                onClick={() => {
                  setSelectedVariantID(v.id);
                  setActiveImageIndex(0);
                }}
                className={`inline-flex items-center gap-1.5 px-2.5 py-1 rounded-full text-[12px] whitespace-nowrap cursor-pointer border transition-colors ${
                  active
                    ? "bg-[var(--accent-soft)] text-[var(--text-primary)] border-[var(--accent)] font-semibold"
                    : "bg-[var(--bg-surface)] text-[var(--text-secondary)] border-[var(--hairline)] hover:text-[var(--text-primary)]"
                }`}
              >
                <span
                  className="h-2.5 w-2.5 rounded-full border border-black/25 shrink-0"
                  style={{ background: v.colorHex }}
                />
                <span>{v.name}</span>
              </button>
            );
          })}

          <button
            type="button"
            onClick={() => setVariantModal({ open: true, variant: null })}
            className="inline-flex items-center gap-1 px-2.5 py-1 rounded-full text-[12px] whitespace-nowrap border border-dashed border-[var(--hairline-strong)] text-[var(--text-secondary)] hover:border-[var(--accent)] hover:text-[var(--accent)] cursor-pointer transition-colors"
          >
            <Plus className="h-3 w-3" />
            <span>新增配色</span>
          </button>
        </div>

        {/* Scrollable Content */}
        <div className="flex-1 min-h-0 overflow-y-auto">
          {/* Gallery Dropzone (react-dropzone) */}
          <FileDropzone
            accept={IMAGE_ACCEPT}
            multiple
            noClick
            onDropFiles={(files) => void uploadPreparedFiles(files)}
            onReject={(msg) => store.showNotice(msg, "warning")}
            className="p-5 pb-3.5 border-b border-[var(--hairline)] bg-[var(--bg-window)]/40 flex flex-col gap-2.5"
          >
            {({ isDragActive, isDragReject }) => (
              <>
                <div
                  className={`relative aspect-[16/9] rounded-[11px] overflow-hidden border flex items-center justify-center transition-colors ${
                    isDragReject
                      ? "border-red-500 bg-red-500/8"
                      : isDragActive
                      ? "border-dashed border-[var(--accent)] bg-[var(--accent-soft)]/50"
                      : "border-[var(--hairline)] bg-[var(--bg-surface-subtle)]"
                  }`}
                >
                  {isDragActive ? (
                    <div className="flex flex-col items-center gap-1.5 text-[var(--accent)] font-medium text-[13px]">
                      <ImagePlus className="h-6 w-6" />
                      <span>
                        {isDragReject
                          ? "请拖入 PNG / JPG / WEBP / HEIC 图片"
                          : `松开上传至${selectedVariant ? `「${selectedVariant.name}」` : "系列总图库"}`}
                      </span>
                    </div>
                  ) : activeImage && activeFullSrc ? (
                    <>
                      <img
                        src={activeFullSrc}
                        alt={activeImage.caption || product.name}
                        onClick={() => setLightboxIndex(safeIdx)}
                        className="w-full h-full object-contain bg-black/[0.03] dark:bg-black/25 cursor-zoom-in"
                      />
                      <div className="absolute bottom-0 inset-x-0 bg-gradient-to-t from-black/80 via-black/40 to-transparent px-3.5 py-2.5 flex items-end justify-between gap-2 text-white">
                        <div className="min-w-0">
                          {editingCaption?.id === activeImage.id ? (
                            <div
                              className="flex items-center gap-1.5"
                              onClick={(e) => e.stopPropagation()}
                            >
                              <input
                                autoFocus
                                value={editingCaption.text}
                                onChange={(e) =>
                                  setEditingCaption({ ...editingCaption, text: e.target.value })
                                }
                                onKeyDown={(e) => {
                                  if (e.key === "Enter") {
                                    void store
                                      .updateProductImage({
                                        imageID: activeImage.id,
                                        caption: editingCaption.text,
                                        deleting: false,
                                      })
                                      .then(() => setEditingCaption(null));
                                  } else if (e.key === "Escape") {
                                    setEditingCaption(null);
                                  }
                                }}
                                className="h-6 rounded bg-black/65 border border-white/30 px-2 text-[12px] text-white outline-none w-[220px]"
                              />
                              <button
                                type="button"
                                onClick={() =>
                                  void store
                                    .updateProductImage({
                                      imageID: activeImage.id,
                                      caption: editingCaption.text,
                                      deleting: false,
                                    })
                                    .then(() => setEditingCaption(null))
                                }
                                className="px-2 py-0.5 rounded bg-[var(--accent)] text-[11px] cursor-pointer"
                              >
                                保存
                              </button>
                            </div>
                          ) : (
                            <button
                              type="button"
                              onClick={() =>
                                setEditingCaption({
                                  id: activeImage.id,
                                  text: activeImage.caption || "",
                                })
                              }
                              title="点击编辑图片说明"
                              className="text-[12px] font-medium truncate hover:underline cursor-pointer text-left block max-w-[280px]"
                            >
                              {activeImage.caption || activeImage.fileName || "点击添加图片备注"}
                            </button>
                          )}
                          <div className="text-[11px] opacity-80 tabular-nums">
                            {activeImage.variantID
                              ? `配色：${product.variants.find((v) => v.id === activeImage.variantID)?.name ?? ""}`
                              : "系列总图"}{" "}
                            · {safeIdx + 1} / {gallery.length}
                            {activeImage.isCover ? " · 当前封面" : ""}
                          </div>
                        </div>

                        <div className="flex items-center gap-1.5 shrink-0">
                          {!activeImage.isCover && (
                            <button
                              type="button"
                              onClick={() =>
                                void store
                                  .updateProductImage({
                                    imageID: activeImage.id,
                                    isCover: true,
                                    deleting: false,
                                  })
                                  .then((ok) => ok && store.showNotice("已设为主图封面"))
                              }
                              className="px-2 py-1 rounded-[6px] bg-white/20 hover:bg-white/30 text-[11px] backdrop-blur-sm cursor-pointer"
                            >
                              设为封面
                            </button>
                          )}
                          <button
                            type="button"
                            onClick={() => setLightboxIndex(safeIdx)}
                            className="inline-flex items-center gap-1 px-2 py-1 rounded-[6px] bg-white/20 hover:bg-white/30 text-[11px] backdrop-blur-sm cursor-pointer"
                          >
                            <Expand className="h-3 w-3" />
                            <span>放大</span>
                          </button>
                          <button
                            type="button"
                            onClick={() => void handleDeleteImage(activeImage)}
                            title="删除此图"
                            className="p-1 rounded-[6px] bg-white/15 hover:bg-red-500/80 text-white backdrop-blur-sm cursor-pointer"
                          >
                            <Trash2 className="h-3.5 w-3.5" />
                          </button>
                        </div>
                      </div>
                    </>
                  ) : (
                    <div className="flex flex-col items-center gap-2 text-center px-4">
                      <ImagePlus className="h-7 w-7 text-[var(--text-tertiary)]" />
                      <div className="text-[12.5px] text-[var(--text-secondary)]">
                        {selectedVariant
                          ? `「${selectedVariant.name}」暂未上传产品图，可直接拖入图片到此`
                          : "暂未上传产品图，可直接拖入图片到此"}
                      </div>
                      <BoardButton
                        size="sm"
                        primary
                        disabled={uploading}
                        onClick={() => void handleNativePickImages()}
                      >
                        {uploading ? (
                          <Loader2 className="h-3.5 w-3.5 animate-spin" />
                        ) : (
                          <ImagePlus className="h-3.5 w-3.5" />
                        )}
                        <span>选择本地图片</span>
                      </BoardButton>
                    </div>
                  )}
                </div>

                {/* Thumbnail Strip + Upload */}
                <div className="flex items-center gap-2 overflow-x-auto no-scrollbar pb-0.5">
                  {gallery.map((img, idx) => (
                    <button
                      key={img.id}
                      type="button"
                      onClick={() => setActiveImageIndex(idx)}
                      className={`relative w-14 h-10 rounded-[7px] overflow-hidden border-2 shrink-0 cursor-pointer transition-all ${
                        idx === safeIdx
                          ? "border-[var(--accent)]"
                          : "border-[var(--hairline)] opacity-80 hover:opacity-100"
                      }`}
                    >
                      <ProductThumbnail
                        image={img}
                        className="w-full h-full rounded-none border-0"
                      />
                      {img.isCover && (
                        <span className="absolute top-0.5 left-0.5 rounded bg-black/65 px-1 text-[9px] text-white">
                          主
                        </span>
                      )}
                    </button>
                  ))}
                  <button
                    type="button"
                    disabled={uploading}
                    onClick={() => void handleNativePickImages()}
                    className="h-10 px-3 rounded-[7px] border border-dashed border-[var(--hairline-strong)] hover:border-[var(--accent)] hover:text-[var(--accent)] text-[12px] text-[var(--text-secondary)] inline-flex items-center gap-1.5 shrink-0 cursor-pointer transition-colors"
                  >
                    {uploading ? (
                      <Loader2 className="h-3.5 w-3.5 animate-spin" />
                    ) : (
                      <ImagePlus className="h-3.5 w-3.5" />
                    )}
                    <span>
                      上传{selectedVariant ? `「${selectedVariant.name}」` : "系列"}图片
                    </span>
                  </button>
                </div>
              </>
            )}
          </FileDropzone>

          {/* Drawer Tabs */}
          <div className="sticky top-0 z-10 bg-[var(--bg-panel)] border-b border-[var(--hairline)] px-5 flex items-center gap-5 text-[12.5px] font-medium">
            {[
              { id: "overview" as const, label: selectedVariant ? "配色详情与共用工艺" : "系列概览与配色" },
              { id: "samples" as const, label: `样品与卡片 (${linkedCards.length})` },
              { id: "production" as const, label: `量产与订单 (${orderLinks.length})` },
            ].map((t) => (
              <button
                key={t.id}
                type="button"
                onClick={() => setTab(t.id)}
                className={`py-2.5 border-b-2 cursor-pointer transition-colors whitespace-nowrap ${
                  tab === t.id
                    ? "border-[var(--accent)] text-[var(--text-primary)] font-semibold"
                    : "border-transparent text-[var(--text-secondary)] hover:text-[var(--text-primary)]"
                }`}
              >
                {t.label}
              </button>
            ))}
          </div>

          {/* Tab Panel */}
          <div className="p-5">
            {tab === "overview" && !selectedVariant && (
              <div className="flex flex-col gap-5">
                {/* Sortable Colorways List (@dnd-kit/sortable) */}
                <div className="flex flex-col gap-2">
                  <div className="flex items-center justify-between">
                    <span className="text-[12.5px] font-semibold">
                      旗下配色 / 子款 ({product.variants.length})
                    </span>
                    <button
                      type="button"
                      onClick={() => setVariantModal({ open: true, variant: null })}
                      className="text-[12px] text-[var(--accent)] hover:underline cursor-pointer"
                    >
                      + 新增配色
                    </button>
                  </div>
                  <SortableList
                    items={product.variants}
                    onReorder={(ordered) =>
                      void store.reorderProductVariants(
                        product.id,
                        ordered.map((v) => v.id)
                      )
                    }
                  >
                    {product.variants.map((v) => {
                      const vCover = getVariantCoverImage(product, v.id);
                      const vStatus = productStatusInfo(v.status);
                      const vStats = getProductStats(
                        store.data.orders,
                        store.data.cards,
                        product,
                        v.id
                      );
                      return (
                        <SortableRow key={v.id} id={v.id} label={v.name}>
                          <div
                            onClick={() => {
                              setSelectedVariantID(v.id);
                              setActiveImageIndex(0);
                            }}
                            className="flex-1 min-w-0 flex items-center gap-2.5 py-1 cursor-pointer"
                          >
                            <ProductThumbnail
                              image={vCover}
                              colorHex={v.colorHex}
                              name={v.name}
                              className="w-11 h-8 rounded-[6px]"
                            />
                            <div className="min-w-0 flex-1">
                              <div className="flex items-center gap-1.5">
                                <span
                                  className="h-2.5 w-2.5 rounded-full border border-black/25 shrink-0"
                                  style={{ background: v.colorHex }}
                                />
                                <span className="font-semibold text-[13px] truncate">{v.name}</span>
                                {v.sku && (
                                  <span className="text-[11px] font-mono text-[var(--text-secondary)] truncate">
                                    {v.sku}
                                  </span>
                                )}
                              </div>
                              <div className="text-[11.5px] text-[var(--text-secondary)] truncate">
                                {[v.colorCode, v.sizeSpec, v.refPrice, v.notes]
                                  .filter(Boolean)
                                  .join(" · ") || "点击查看该配色独立图库与订单"}
                              </div>
                            </div>
                            <div className="flex flex-col items-end gap-0.5 shrink-0">
                              <Badge tone={vStatus.tone}>{vStatus.label}</Badge>
                              <span className="text-[11px] text-[var(--text-secondary)] tabular-nums">
                                {vStats.pending > 0
                                  ? `待产 ${formatQty(vStats.pending)}`
                                  : vStats.ordered > 0
                                  ? "已完工"
                                  : "无订单"}
                              </span>
                            </div>
                          </div>
                        </SortableRow>
                      );
                    })}
                  </SortableList>
                </div>

                {/* Shared Series Specifications */}
                <div className="flex flex-col gap-2.5 text-[12.5px]">
                  <div className="text-[12.5px] font-semibold">系列共用工艺与资料</div>
                  <div className="rounded-[10px] border border-[var(--hairline)] bg-[var(--bg-surface-subtle)]/65 p-3 space-y-2">
                    <div>
                      <span className="text-[var(--text-secondary)]">默认单位：</span>
                      <span className="font-medium">{product.unit}</span>
                    </div>
                    <div>
                      <span className="text-[var(--text-secondary)]">材质工艺：</span>
                      <span>{product.material || "暂未填写"}</span>
                    </div>
                    <div>
                      <span className="text-[var(--text-secondary)]">包装规范：</span>
                      <span>{product.packingInfo || "暂未填写"}</span>
                    </div>
                    {product.notes && (
                      <div>
                        <span className="text-[var(--text-secondary)]">系列备注：</span>
                        <span className="whitespace-pre-wrap">{product.notes}</span>
                      </div>
                    )}
                    {product.tags.length > 0 && (
                      <div className="flex items-center gap-1.5 flex-wrap pt-1">
                        {product.tags.map((t) => (
                          <Badge key={t} tone="secondary">
                            #{t}
                          </Badge>
                        ))}
                      </div>
                    )}
                  </div>

                  {product.files.length > 0 && (
                    <div className="flex flex-col gap-1.5">
                      <div className="text-[12px] font-medium text-[var(--text-secondary)]">
                        关联图纸与项目文件夹
                      </div>
                      {product.files.map((file) => (
                        <div
                          key={file.id}
                          className="flex items-center gap-2 rounded-[8px] bg-[var(--bg-surface-subtle)] px-3 py-1.5 text-[12px]"
                        >
                          {file.directory ? (
                            <Folder className="h-3.5 w-3.5 text-[var(--text-secondary)] shrink-0" />
                          ) : (
                            <FileText className="h-3.5 w-3.5 text-[var(--text-secondary)] shrink-0" />
                          )}
                          <span className="truncate flex-1" title={file.path}>
                            {file.name}
                          </span>
                          {store.desktopInfo.isDesktop && (
                            <>
                              <BoardTooltip content="预览">
                                <button
                                  type="button"
                                  onClick={() => desktopAPI.previewPath(file.path).catch(() => {})}
                                  className="p-1 text-[var(--text-secondary)] hover:text-[var(--text-primary)] cursor-pointer"
                                >
                                  <Eye className="h-3.5 w-3.5" />
                                </button>
                              </BoardTooltip>
                              <BoardTooltip content="在访达中显示">
                                <button
                                  type="button"
                                  onClick={() => desktopAPI.revealPath(file.path).catch(() => {})}
                                  className="p-1 text-[var(--text-secondary)] hover:text-[var(--text-primary)] cursor-pointer"
                                >
                                  <FolderOpen className="h-3.5 w-3.5" />
                                </button>
                              </BoardTooltip>
                              <button
                                type="button"
                                onClick={() => desktopAPI.openPath(file.path).catch(() => {})}
                                className="text-[var(--accent)] hover:underline cursor-pointer"
                              >
                                打开
                              </button>
                            </>
                          )}
                        </div>
                      ))}
                    </div>
                  )}
                </div>
              </div>
            )}

            {tab === "overview" && selectedVariant && (
              <div className="flex flex-col gap-4 text-[12.5px]">
                <div className="rounded-[11px] border border-[var(--hairline-strong)] bg-[var(--bg-surface-subtle)]/65 p-4 flex flex-col gap-3">
                  <div className="flex items-center justify-between gap-2 flex-wrap">
                    <div className="flex items-center gap-2 min-w-0">
                      <span
                        className="h-5 w-5 rounded-full border border-black/25 shrink-0"
                        style={{ background: selectedVariant.colorHex }}
                      />
                      <span className="text-[15px] font-bold truncate">{selectedVariant.name}</span>
                      {selectedVariant.sku && (
                        <span className="text-[12px] font-mono text-[var(--text-secondary)]">
                          {selectedVariant.sku}
                        </span>
                      )}
                    </div>

                    <div className="flex items-center gap-1.5">
                      <BoardDropdown
                        width={150}
                        align="right"
                        trigger={
                          <div
                            className="inline-flex h-[26px] items-center gap-1.5 rounded-full px-2.5 text-[11.5px] font-semibold"
                            style={{
                              background: `${productStatusInfo(selectedVariant.status).color}1e`,
                              color: productStatusInfo(selectedVariant.status).color,
                            }}
                          >
                            <span
                              className="h-1.5 w-1.5 rounded-full"
                              style={{ background: productStatusInfo(selectedVariant.status).color }}
                            />
                            <span>{productStatusInfo(selectedVariant.status).label}</span>
                            <DisclosureMark />
                          </div>
                        }
                      >
                        {(close) => (
                          <PanelList>
                            {PRODUCT_STATUSES.map((st) => (
                              <PanelRow
                                key={st.value}
                                title={st.label}
                                dot={st.color}
                                selected={selectedVariant.status === st.value}
                                onClick={() => {
                                  close();
                                  void store
                                    .saveProductVariant({ ...selectedVariant, status: st.value }, false)
                                    .then((saved) => {
                                      if (saved) store.showNotice(`已更新状态为「${st.label}」`);
                                    });
                                }}
                              />
                            ))}
                          </PanelList>
                        )}
                      </BoardDropdown>

                      <BoardButton
                        size="xs"
                        onClick={() => setVariantModal({ open: true, variant: selectedVariant })}
                      >
                        <Pencil className="h-3 w-3" />
                        <span>编辑</span>
                      </BoardButton>
                      {product.variants.length > 1 && (
                        <BoardButton
                          size="xs"
                          danger
                          onClick={() => void handleDeleteVariant(selectedVariant)}
                        >
                          <Trash2 className="h-3 w-3" />
                        </BoardButton>
                      )}
                    </div>
                  </div>

                  <div className="grid grid-cols-3 gap-2.5">
                    <div className="rounded-[8px] bg-[var(--bg-surface)] border border-[var(--hairline)] p-2.5">
                      <div className="text-[11px] text-[var(--text-secondary)]">色号 / Pantone</div>
                      <div className="mt-0.5 font-medium truncate">
                        {selectedVariant.colorCode || "—"}
                      </div>
                    </div>
                    <div className="rounded-[8px] bg-[var(--bg-surface)] border border-[var(--hairline)] p-2.5">
                      <div className="text-[11px] text-[var(--text-secondary)]">尺码 / 规格</div>
                      <div className="mt-0.5 font-medium truncate">
                        {selectedVariant.sizeSpec || "—"}
                      </div>
                    </div>
                    <div className="rounded-[8px] bg-[var(--bg-surface)] border border-[var(--hairline)] p-2.5">
                      <div className="text-[11px] text-[var(--text-secondary)]">参考单价</div>
                      <div className="mt-0.5 font-semibold tabular-nums truncate">
                        {selectedVariant.refPrice || "—"}
                      </div>
                    </div>
                  </div>

                  {selectedVariant.notes && (
                    <div className="rounded-[8px] bg-[var(--bg-surface)] border border-[var(--hairline)] p-2.5">
                      <div className="text-[11px] text-[var(--text-secondary)] mb-0.5">
                        该配色专属备注
                      </div>
                      <div className="whitespace-pre-wrap leading-relaxed">
                        {selectedVariant.notes}
                      </div>
                    </div>
                  )}
                </div>

                {/* Inherited Series Info */}
                <div className="flex flex-col gap-1.5">
                  <div className="flex items-center justify-between text-[12px]">
                    <span className="font-medium text-[var(--text-secondary)]">
                      继承自「{product.name}」系列共用工艺
                    </span>
                    <button
                      type="button"
                      onClick={() => setSelectedVariantID("all")}
                      className="text-[var(--accent)] hover:underline cursor-pointer"
                    >
                      查看全系列
                    </button>
                  </div>
                  <div className="rounded-[10px] border border-[var(--hairline)] bg-[var(--bg-surface-subtle)]/45 p-3 space-y-1.5">
                    <div>
                      <span className="text-[var(--text-secondary)]">材质工艺：</span>
                      <span>{product.material || "暂未填写"}</span>
                    </div>
                    <div>
                      <span className="text-[var(--text-secondary)]">包装规范：</span>
                      <span>{product.packingInfo || "暂未填写"}</span>
                    </div>
                  </div>
                </div>
              </div>
            )}

            {tab === "samples" && (
              <div className="flex flex-col gap-3.5">
                <div className="flex flex-wrap items-center justify-between gap-2">
                  <span className="text-[12px] text-[var(--text-secondary)]">
                    {selectedVariant
                      ? `展示「${selectedVariant.name}」与整系列关联卡片`
                      : `展示「${product.name}」全系列关联卡片`}
                  </span>
                  <div className="flex items-center gap-2">
                    <LinkExistingCardDropdown
                      product={product}
                      selectedVariant={selectedVariant}
                      linkedCardIDs={new Set(product.cardLinks.map((l) => l.cardID))}
                    />
                    <BoardButton
                      primary
                      size="sm"
                      onClick={() => setNewSampleModalOpen(true)}
                    >
                      <Plus className="h-3.5 w-3.5" />
                      <span>发起新打样</span>
                    </BoardButton>
                  </div>
                </div>

                {linkedCards.length === 0 ? (
                  <div className="rounded-[10px] border border-dashed border-[var(--hairline-strong)] p-6 text-center text-[12.5px] text-[var(--text-secondary)]">
                    暂无关联样品或量产卡片。点击右上角「发起新打样」即可自动带入客户与产品信息创建样品卡片。
                  </div>
                ) : (
                  <div className="flex flex-col gap-2">
                    {linkedCards.map(({ card, variant }) => {
                      const board = boardNameMap.get(card.boardID);
                      const st = stageMap.get(card.stageID);
                      return (
                        <div
                          key={card.id}
                          onClick={() => store.openCard(card)}
                          className="group rounded-[10px] border border-[var(--hairline)] bg-[var(--bg-surface)] hover:border-[var(--accent)]/60 p-3 cursor-pointer transition-colors flex flex-col gap-1.5"
                        >
                          <div className="flex items-center justify-between gap-2">
                            <span className="font-semibold text-[13px] truncate">{card.title}</span>
                            <div className="flex items-center gap-1.5 shrink-0">
                              {st && (
                                <span
                                  className="inline-flex items-center gap-1 rounded-full px-2 py-0.5 text-[11px] font-medium"
                                  style={{ background: `${st.color}1e`, color: st.color }}
                                >
                                  <span
                                    className="h-1.5 w-1.5 rounded-full"
                                    style={{ background: st.color }}
                                  />
                                  {st.name}
                                </span>
                              )}
                              <BoardTooltip content="解除关联">
                                <button
                                  type="button"
                                  onClick={(e) => {
                                    e.stopPropagation();
                                    void store.linkProductCard(product.id, undefined, card.id, true);
                                  }}
                                  className="opacity-0 group-hover:opacity-100 p-1 text-[var(--text-secondary)] hover:text-red-500 cursor-pointer transition-opacity"
                                >
                                  <XCircle className="h-3.5 w-3.5" />
                                </button>
                              </BoardTooltip>
                            </div>
                          </div>
                          <div className="flex items-center gap-2 flex-wrap text-[11.5px] text-[var(--text-secondary)]">
                            {board && <span>{board.name}</span>}
                            {variant ? (
                              <span className="inline-flex items-center gap-1 rounded-full bg-[var(--bg-surface-subtle)] px-2 py-0.5 text-[var(--text-primary)]">
                                <span
                                  className="h-2 w-2 rounded-full border border-black/20"
                                  style={{ background: variant.colorHex }}
                                />
                                {variant.name}
                              </span>
                            ) : (
                              <Badge tone="secondary">整系列通用</Badge>
                            )}
                            {card.due && !st?.done && <DueBadge date={card.due} />}
                            {card.archived && <Badge tone="orange">已归档</Badge>}
                          </div>
                          {card.notes && (
                            <p className="text-[12px] text-[var(--text-secondary)] line-clamp-2">
                              {card.notes}
                            </p>
                          )}
                        </div>
                      );
                    })}
                  </div>
                )}
              </div>
            )}

            {tab === "production" && (
              <div className="flex flex-col gap-4">
                <div className="text-[12px] text-[var(--text-secondary)]">
                  统计范围：
                  <strong className="text-[var(--text-primary)]">
                    {selectedVariant ? `${product.name} · ${selectedVariant.name}` : `${product.name} 全系列汇总`}
                  </strong>
                </div>

                {/* 4 KPI Cards */}
                <div className="grid grid-cols-2 sm:grid-cols-4 gap-2.5">
                  <KPICard label="累计订购" value={stats.ordered} unit={product.unit} />
                  <KPICard
                    label="在制待产"
                    value={stats.pending}
                    unit={product.unit}
                    accent="var(--accent)"
                  />
                  <KPICard
                    label="累计出货"
                    value={stats.shipped}
                    unit={product.unit}
                    accent="#22c55e"
                  />
                  <KPICard
                    label="在库现货"
                    value={stats.stock}
                    unit={product.unit}
                    accent="#f97316"
                  />
                </div>

                {orderLinks.length === 0 ? (
                  <div className="rounded-[10px] border border-dashed border-[var(--hairline-strong)] p-6 text-center text-[12.5px] text-[var(--text-secondary)]">
                    暂无关联的量产订单明细。在订单管理导入采购单时，系统将按 SKU 或型号自动关联到对应配色。
                  </div>
                ) : (
                  <div className="flex flex-col gap-2">
                    {orderLinks.map(({ order, item, variant }) => {
                      const shipped = itemShipped(item);
                      const pct = item.ordered ? Math.min(100, (item.produced / item.ordered) * 100) : 0;
                      return (
                        <div
                          key={item.id}
                          onClick={() => {
                            store.setProductDrawerTarget(null);
                            if (order.archived) {
                              store.setSection("orders");
                              store.setOrderDialog({ kind: "archive", orderID: order.id });
                            } else {
                              store.selectOrder(order.id);
                            }
                          }}
                          className="rounded-[10px] border border-[var(--hairline)] bg-[var(--bg-surface)] hover:border-[var(--accent)]/60 p-3 cursor-pointer transition-colors flex flex-col gap-2"
                        >
                          <div className="flex items-center justify-between gap-2">
                            <div className="flex items-center gap-2 flex-wrap min-w-0">
                              <ClipboardList className="h-3.5 w-3.5 text-[var(--accent)] shrink-0" />
                              <span className="font-bold font-mono text-[13px]">{order.po}</span>
                              {variant && (
                                <span className="inline-flex items-center gap-1 rounded-full bg-[var(--bg-surface-subtle)] px-2 py-0.5 text-[11px]">
                                  <span
                                    className="h-2 w-2 rounded-full border border-black/20"
                                    style={{ background: variant.colorHex }}
                                  />
                                  {variant.name}
                                </span>
                              )}
                              {item.code && (
                                <span className="text-[11.5px] font-mono text-[var(--text-secondary)]">
                                  {item.code}
                                </span>
                              )}
                            </div>
                            <span className="text-[11.5px] text-[var(--accent)] shrink-0">
                              查看订单 →
                            </span>
                          </div>
                          <div className="flex items-center gap-3 text-[12px] tabular-nums">
                            <div className="flex-1 h-[6px] rounded-full bg-black/10 dark:bg-white/12 overflow-hidden">
                              <div
                                className="h-full rounded-full bg-[var(--accent)]"
                                style={{ width: `${Math.max(pct > 0 ? 3 : 0, pct)}%` }}
                              />
                            </div>
                            <span className="text-[var(--text-secondary)]">
                              已产{" "}
                              <strong className="text-[var(--text-primary)]">
                                {formatQty(item.produced)}
                              </strong>{" "}
                              / {formatQty(item.ordered)}
                            </span>
                            <span className="text-[var(--text-secondary)]">
                              出货{" "}
                              <strong className="text-emerald-600 dark:text-emerald-400">
                                {orderPercent(shipped, item.ordered)}
                              </strong>
                            </span>
                          </div>
                        </div>
                      );
                    })}
                  </div>
                )}
              </div>
            )}
          </div>
        </div>
      </aside>

      {/* Modals owned by Drawer */}
      {variantModal.open && (
        <ProductVariantModal
          product={product}
          original={variantModal.variant}
          onSaved={(saved) => {
            setSelectedVariantID(saved.id);
            setActiveImageIndex(0);
          }}
          onClose={() => setVariantModal({ open: false, variant: null })}
        />
      )}

      {lightboxIndex !== null && (
        <ProductImageLightbox
          product={product}
          images={gallery}
          initialIndex={lightboxIndex}
          onSetCover={(img) =>
            void store
              .updateProductImage({ imageID: img.id, isCover: true, deleting: false })
              .then((ok) => ok && store.showNotice("已设为主图封面"))
          }
          onClose={() => setLightboxIndex(null)}
        />
      )}

      {newSampleModalOpen && (
        <LaunchSampleFromProductModal
          product={product}
          defaultVariantID={selectedVariant?.id}
          onClose={() => setNewSampleModalOpen(false)}
        />
      )}

      {mergeModalOpen && (
        <MergeProductModal source={product} onClose={() => setMergeModalOpen(false)} />
      )}
    </>
  );
}

function KPICard({
  label,
  value,
  unit,
  accent,
}: {
  label: string;
  value: number;
  unit: string;
  accent?: string;
}) {
  return (
    <div className="rounded-[10px] border border-[var(--hairline)] bg-[var(--bg-surface)] p-3">
      <div className="text-[11px] text-[var(--text-secondary)]">{label}</div>
      <div
        className="mt-1 text-[16px] font-bold tabular-nums flex items-baseline gap-1"
        style={{ color: accent }}
      >
        <AnimatedQty value={value} />
        <span className="text-[11px] font-normal text-[var(--text-secondary)]">{unit}</span>
      </div>
    </div>
  );
}

function LinkExistingCardDropdown({
  product,
  selectedVariant,
  linkedCardIDs,
}: {
  product: Product;
  selectedVariant?: ProductVariant;
  linkedCardIDs: Set<string>;
}) {
  const store = useStore();
  const [query, setQuery] = useState("");
  const boardMap = useMemo(
    () => new Map(store.data.boards.map((b) => [b.id, b.name])),
    [store.data.boards]
  );

  const candidates = useMemo(() => {
    const q = query.trim().toLowerCase();
    return store.data.cards
      .filter((c) => !c.archived && !linkedCardIDs.has(c.id))
      .filter(
        (c) =>
          !q ||
          [c.title, c.client, c.brand, boardMap.get(c.boardID) ?? ""]
            .join(" ")
            .toLowerCase()
            .includes(q)
      )
      .slice(0, 30);
  }, [store.data.cards, linkedCardIDs, query, boardMap]);

  return (
    <BoardDropdown
      width={300}
      align="right"
      trigger={
        <BoardButton size="sm">
          <Link2 className="h-3.5 w-3.5" />
          <span>关联已有卡片</span>
        </BoardButton>
      }
    >
      {(close) => (
        <Command
          className="cadence-cmdk"
          shouldFilter={false}
          loop
          onKeyDownCapture={(e) => {
            if (e.nativeEvent.isComposing || e.nativeEvent.keyCode === 229) e.stopPropagation();
          }}
        >
          <div className="flex items-center gap-2 px-2 pb-2 mb-1 border-b border-[var(--hairline)]">
            <Search className="h-3.5 w-3.5 text-[var(--text-secondary)] shrink-0" />
            <Command.Input
              value={query}
              onValueChange={setQuery}
              placeholder="搜索样品或量产卡片…"
              className="w-full bg-transparent text-[12.5px] outline-none"
            />
          </div>
          <Command.List className="max-h-[240px] overflow-y-auto">
            {candidates.length === 0 && <Command.Empty>没有可关联的活跃卡片</Command.Empty>}
            {candidates.map((card) => (
              <Command.Item
                key={card.id}
                value={card.id}
                onSelect={() => {
                  void store
                    .linkProductCard(product.id, selectedVariant?.id, card.id, false)
                    .then((ok) => {
                      if (ok) store.showNotice(`已关联卡片「${card.title}」`);
                    });
                  setQuery("");
                  close();
                }}
              >
                <Layers className="h-3.5 w-3.5 text-[var(--text-secondary)] shrink-0" />
                <div className="min-w-0 flex-1">
                  <div className="truncate text-[12.5px]">{card.title}</div>
                  <small>
                    {[boardMap.get(card.boardID), card.client].filter(Boolean).join(" · ")}
                  </small>
                </div>
              </Command.Item>
            ))}
          </Command.List>
        </Command>
      )}
    </BoardDropdown>
  );
}

function LaunchSampleFromProductModal({
  product,
  defaultVariantID,
  onClose,
}: {
  product: Product;
  defaultVariantID?: string;
  onClose: () => void;
}) {
  const store = useStore();
  const targetBoard = useMemo(
    () =>
      store.boards.find((b) => b.kind === "sample") ??
      store.boards.find((b) => b.id === store.data.defaultBoardID) ??
      store.boards[0],
    [store.boards, store.data.defaultBoardID]
  );
  const [boardID, setBoardID] = useState(targetBoard?.id ?? "");
  const boardStages = useMemo(
    () =>
      store.data.stages
        .filter((s) => s.boardID === boardID)
        .sort((a, b) => a.order - b.order),
    [store.data.stages, boardID]
  );
  const [stageID, setStageID] = useState(boardStages[0]?.id ?? "");
  useEffect(() => {
    if (!boardStages.some((s) => s.id === stageID)) {
      setStageID(boardStages[0]?.id ?? "");
    }
  }, [boardStages, stageID]);

  const [variantID, setVariantID] = useState<string>(defaultVariantID ?? "");
  const chosenVariant = product.variants.find((v) => v.id === variantID);
  const [title, setTitle] = useState(
    `${product.name}${chosenVariant ? ` ${chosenVariant.name} 配色样` : " 结构打样"}`
  );
  const [notes, setNotes] = useState(
    [
      product.material ? `材质工艺：${product.material}` : "",
      chosenVariant?.notes ? `配色备注：${chosenVariant.notes}` : "",
    ]
      .filter(Boolean)
      .join("\n")
  );
  const [saving, setSaving] = useState(false);

  const handleVariantChange = (nextID: string) => {
    setVariantID(nextID);
    const v = product.variants.find((x) => x.id === nextID);
    setTitle(`${product.name}${v ? ` ${v.name} 配色样` : " 结构打样"}`);
  };

  const submit = async () => {
    if (!title.trim() || !boardID || !stageID || saving) return;
    setSaving(true);
    try {
      const card: Card = {
        ...newEmptyCard(boardID, stageID),
        title: title.trim(),
        client: product.client,
        brand: product.brand,
        notes: notes.trim(),
      };
      const ok = await store.saveCardDraft(card, true, false);
      if (ok) {
        await store.linkProductCard(product.id, variantID || undefined, card.id, false);
        store.showNotice(`已创建卡片「${card.title}」并关联至产品库`);
        onClose();
      }
    } finally {
      setSaving(false);
    }
  };

  return (
    <BoardDialog
      onClose={onClose}
      canSave={Boolean(title.trim() && boardID && stageID && !saving)}
      onSave={() => void submit()}
      widthClass="w-[460px]"
    >
      <div className="px-5 py-4 border-b border-[var(--hairline)] flex items-center justify-between">
        <h3 className="text-[15px] font-semibold">为「{product.name}」发起新打样 / 进度卡</h3>
      </div>

      <div className="p-5 flex flex-col gap-3.5 text-[12.5px]">
        <div className="flex flex-col gap-1">
          <label className="text-[11.5px] font-medium text-[var(--text-secondary)]">
            关联层级（整系列 或 指定配色）
          </label>
          <select
            value={variantID}
            onChange={(e) => handleVariantChange(e.target.value)}
            className="h-[31px] w-full rounded-[7px] bg-[var(--bg-surface-subtle)] px-2.5 text-[12.5px] outline-none border border-transparent focus:border-[var(--accent)]/60"
          >
            <option value="">整系列通用（如结构验证样）</option>
            {product.variants.map((v) => (
              <option key={v.id} value={v.id}>
                配色：{v.name}
                {v.sku ? ` (${v.sku})` : ""}
              </option>
            ))}
          </select>
        </div>

        <div className="flex flex-col gap-1">
          <label className="text-[11.5px] font-medium text-[var(--text-secondary)]">卡片名称 *</label>
          <DialogInput
            autoFocus
            value={title}
            onChange={(e) => setTitle(e.target.value)}
            placeholder="例如 Link 3.0 沙漠金二版样"
          />
        </div>

        <div className="grid grid-cols-2 gap-3">
          <div className="flex flex-col gap-1">
            <label className="text-[11.5px] font-medium text-[var(--text-secondary)]">目标看板</label>
            <select
              value={boardID}
              onChange={(e) => setBoardID(e.target.value)}
              className="h-[31px] w-full rounded-[7px] bg-[var(--bg-surface-subtle)] px-2.5 text-[12.5px] outline-none"
            >
              {store.boards.map((b) => (
                <option key={b.id} value={b.id}>
                  {b.name}
                </option>
              ))}
            </select>
          </div>
          <div className="flex flex-col gap-1">
            <label className="text-[11.5px] font-medium text-[var(--text-secondary)]">初始阶段</label>
            <select
              value={stageID}
              onChange={(e) => setStageID(e.target.value)}
              className="h-[31px] w-full rounded-[7px] bg-[var(--bg-surface-subtle)] px-2.5 text-[12.5px] outline-none"
            >
              {boardStages.map((s) => (
                <option key={s.id} value={s.id}>
                  {s.name}
                </option>
              ))}
            </select>
          </div>
        </div>

        <div className="flex flex-col gap-1">
          <label className="text-[11.5px] font-medium text-[var(--text-secondary)]">打样要求 / 备注</label>
          <textarea
            value={notes}
            onChange={(e) => setNotes(e.target.value)}
            rows={3}
            className="w-full rounded-[8px] bg-[var(--bg-surface-subtle)] p-2.5 text-[12.5px] outline-none border border-transparent focus:border-[var(--accent)]/60 resize-none"
          />
        </div>
      </div>

      <div className="px-5 py-3 border-t border-[var(--hairline)] flex justify-end gap-2">
        <BoardButton onClick={onClose}>取消</BoardButton>
        <BoardButton
          primary
          disabled={!title.trim() || !boardID || !stageID || saving}
          onClick={() => void submit()}
        >
          创建并关联
        </BoardButton>
      </div>
    </BoardDialog>
  );
}
