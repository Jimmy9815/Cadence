import { useSortableTable } from "../components/SortableTable";
import { Command } from "cmdk";
import { AnimatedNumber, AnimatedQty, AnimatedPercent } from "../components/AnimatedNumber";
import { FileDropzone, SPREADSHEET_ACCEPT } from "../components/FileDropzone";
import { BoardTooltip } from "../components/BoardTooltip";
import React, { useEffect, useMemo, useRef, useState } from "react";
import {
  AlertCircle,
  Archive,
  ArrowUpRight,
  Calendar,
  CheckCircle2,
  ClipboardList,
  Download,
  Link2,
  MoreHorizontal,
  Package,
  Pencil,
  Plus,
  Search,
  StickyNote,
  X,
  XCircle,
} from "lucide-react";
import type { Card, OrderItem, Product, ProductVariant, ProductionOrder } from "../api/client";
import { useStore } from "../state/store";
import { BoardDropdown, PanelRow } from "../components/BoardDropdown";
import { Badge, BoardButton, DueBadge, OrderRing } from "../components/Controls";
import {
  ProductQuickPreviewModal,
  ProductThumbnail,
  PromoteIntoProductModal,
} from "../components/ProductComponents";
import { getProductCoverImage, getVariantCoverImage } from "../utils/productHelpers";
import {
  formatISODay,
  formatQty,
  hasPositiveQty,
  inputQty,
  isQtyFulfilled,
  itemDisplayCode,
  itemDisplayModel,
  itemDisplaySize,
  itemPending,
  itemProductionError,
  itemShipped,
  itemStock,
  itemTitle,
  orderMetrics,
  orderPercent,
  pendingLinkedCards,
  remainingQty,
} from "../utils/format";

const detailGrid =
  "grid min-w-[740px] grid-cols-[minmax(160px,1.45fr)_minmax(88px,1fr)_116px_64px_minmax(120px,1.15fr)_128px] items-center gap-2.5 px-4";

export function OrderWorkspaceView({ searchFocusTick }: { searchFocusTick: number }) {
  const store = useStore();
  const order = store.selectedOrder;

  const [shipping, setShipping] = useState(false);
  const [search, setSearch] = useState("");
  const [editingItemID, setEditingItemID] = useState<string | null>(null);
  const [drafts, setDrafts] = useState<Record<string, string>>({});
  const submitLock = useRef(false);
  const [submitting, setSubmitting] = useState(false);
  const [submittedID, setSubmittedID] = useState<string | null>(null);
  const [scrolled, setScrolled] = useState(false);
  const [headerPinned, setHeaderPinned] = useState(false);
  const [quickPreview, setQuickPreview] = useState<{
    product: Product;
    variant?: ProductVariant;
  } | null>(null);
  const [bindingItem, setBindingItem] = useState<OrderItem | null>(null);

  const productMap = useMemo(
    () => new Map((store.data.products ?? []).map((p) => [p.id, p])),
    [store.data.products]
  );

  const lastSearchFocusTickRef = useRef(searchFocusTick);
  const searchRef = useRef<HTMLInputElement>(null);
  const columnHeaderRef = useRef<HTMLDivElement>(null);
  const summarySentinelRef = useRef<HTMLDivElement>(null);

  useEffect(() => {
    setEditingItemID(null);
    setShipping(false);
    setSearch("");
    setScrolled(false);
    setHeaderPinned(false);
  }, [order?.id]);

  useEffect(() => {
    if (!order || searchFocusTick <= lastSearchFocusTickRef.current) return;
    lastSearchFocusTickRef.current = searchFocusTick;
    searchRef.current?.focus();
  }, [searchFocusTick, order]);

  const filteredItems = useMemo(() => {
    if (!order) return [];
    const q = search.trim().toLowerCase();
    const rank = (it: OrderItem) => {
      const qty = shipping ? itemShipped(it) : it.produced;
      return isQtyFulfilled(qty, it.ordered) ? 2 : hasPositiveQty(qty) ? 0 : 1;
    };
    return order.items
      .filter(
        (it) =>
          !q ||
          itemTitle(it).toLowerCase().includes(q) ||
          it.notes.toLowerCase().includes(q)
      )
      .slice()
      .sort((a, b) => rank(a) - rank(b));
  }, [order, search, shipping]);

  const tableColumns = useMemo(() => {
    const qtyOf = (item: OrderItem) => (shipping ? itemShipped(item) : item.produced);
    return [
      { id: "model", header: "型号 / 料号", accessorFn: (it: OrderItem) => [itemDisplayModel(it), itemDisplayCode(it)].join(" "), sortFn: "alphanumeric" as const },
      { id: "size", header: "规格", accessorFn: itemDisplaySize, sortFn: "alphanumeric" as const },
      { id: "qty", header: shipping ? "已出货 / 订单" : "已制作 / 订单", accessorFn: qtyOf, sortFn: "basic" as const },
      { id: "pending", header: shipping ? "欠货" : "待产", accessorFn: (it: OrderItem) => remainingQty(it.ordered, qtyOf(it)), sortFn: "basic" as const },
      { id: "progress", header: "进度", accessorFn: (it: OrderItem) => (it.ordered ? qtyOf(it) / it.ordered : 0), sortFn: "basic" as const },
      { id: "actions", header: shipping ? "在库 / 操作" : "操作", enableSorting: false },
    ];
  }, [shipping]);
  const getItemRowId = useMemo(() => (it: OrderItem) => it.id, []);
  const table = useSortableTable(filteredItems, tableColumns, getItemRowId);

  if (!order) {
    return (
      <FileDropzone
        accept={SPREADSHEET_ACCEPT}
        noClick
        onDropFiles={([file]) => { if (file) store.setOrderDialog({ kind: "upload", initialFile: file }); }}
        onReject={(message) => store.showNotice(message, "warning")}
        className="flex-1 flex flex-col items-center justify-center p-6 gap-5 bg-[var(--bg-window)]"
      >
        {({ isDragActive: dropTargeted, isDragReject }) => (<>
          <div
            style={{ boxShadow: "var(--shadow-panel)" }}
            className={`w-full max-w-[440px] rounded-[12px] bg-[var(--bg-surface)] px-9 py-8 flex flex-col items-center text-center gap-3.5 border transition-colors ${
              isDragReject ? "border-red-500" : dropTargeted
                ? "border-dashed border-[var(--accent)] bg-[var(--accent-soft)]/40"
                : "border-[var(--hairline)]"
            }`}
          >
            <div className="h-14 w-14 rounded-full bg-[var(--accent-soft)] flex items-center justify-center text-[var(--accent)]">
              <ClipboardList className="h-6 w-6" />
            </div>
            <div className="flex flex-col gap-1.5">
              <h2 className="text-[16px] font-semibold">
                {isDragReject ? "请拖入表格文件" : dropTargeted ? "松开导入采购单" : "暂无在制订单"}
              </h2>
              <p className="text-[12.5px] text-[var(--text-secondary)] leading-relaxed">
                导入 Excel / CSV 采购单，自动解析明细并追踪制作与出货进度
              </p>
            </div>
            <div className="flex items-center gap-2.5 pt-1">
              <BoardButton primary onClick={() => store.setOrderDialog({ kind: "upload" })}>
                <Download className="h-3.5 w-3.5" />
                <span>导入订单</span>
              </BoardButton>
              <BoardButton onClick={() => store.setOrderDialog({ kind: "header", order: null })}>
                手动新建订单
              </BoardButton>
            </div>
            <p className="text-[11.5px] text-[var(--text-tertiary)]">
              可将 .xlsx / .csv / .xls 文件拖入此处
            </p>
          </div>

          {store.archivedOrders.length > 0 && (
            <button
              type="button"
              onClick={() => store.setOrderDialog({ kind: "archive" })}
              className="inline-flex items-center gap-1.5 text-[12.5px] text-[var(--accent)] hover:underline cursor-pointer"
            >
              <Archive className="h-3.5 w-3.5" />
              <span>查看已归档订单 ({store.archivedOrders.length})</span>
            </button>
          )}
        </>)}
      </FileDropzone>
    );
  }

  const metrics = orderMetrics(order);
  const accentColor = shipping ? (metrics.overdue ? "#ef4444" : "#22c55e") : "#3b82f6";

  const totalLogsCount = order.items.reduce((s, it) => s + it.logs.length, 0);

  const handleShipStock = async (item: OrderItem) => {
    const stock = itemStock(item);
    const ans = await store.confirm({
      title: "确认发出现货？",
      message: `款号：${itemTitle(item)}\n本次出货：${formatQty(stock)} ${item.unit}`,
      confirmLabel: "确认出货",
    });
    if (ans !== "confirm") return;
    await store.shipStock(order, item.id);
  };

  const handleQuickRecord = async (item: OrderItem, valueText: string) => {
    if (submitLock.current) return;
    setSubmittedID(item.id);
    if (itemProductionError(item, valueText) !== null) return;
    submitLock.current = true;
    setSubmitting(true);
    try {
      if (await store.recordProduction(order, { [item.id]: valueText })) {
        setEditingItemID(null);
        setDrafts((d) => {
          const cp = { ...d };
          delete cp[item.id];
          return cp;
        });
        setSubmittedID(null);
      }
    } finally {
      submitLock.current = false;
      setSubmitting(false);
    }
  };

  return (
    <div className="flex-1 flex flex-col min-h-0 min-w-0 bg-[var(--bg-window)]">
      {/* Sticky Top Order Header */}
      <div
        className={`shrink-0 px-5 pt-2.5 pb-3 flex items-center gap-3 border-b border-[var(--hairline)] bg-[var(--bg-window)] transition-shadow z-10 ${
          scrolled && !headerPinned ? "shadow-sm" : ""
        }`}
      >
        <div className="h-11 w-11 rounded-[12px] bg-blue-500/10 text-blue-500 flex items-center justify-center shrink-0">
          <ClipboardList className="h-5 w-5" />
        </div>

        <div className="min-w-0 flex-1 flex flex-col gap-1.5">
          <div className="flex items-center gap-2 min-w-0">
            <h2 className="text-[16px] font-bold truncate tabular-nums" title={order.po}>
              {order.po}
            </h2>
            <BoardTooltip content="编辑订单信息">
              <button
                type="button"
                onClick={() => store.setOrderDialog({ kind: "header", order })}
                className="inline-flex items-center gap-1 rounded-[6px] bg-blue-500/8 hover:bg-blue-500/16 px-2 py-0.5 text-[12px] font-medium text-blue-500 cursor-pointer transition-colors shrink-0"
              >
                <Pencil className="h-3 w-3" />
                <span>编辑</span>
              </button>
            </BoardTooltip>
          </div>

          <div className="flex items-center gap-1.5 flex-wrap text-[12px]">
            {order.client.trim() && <MetadataChip label="客户" value={order.client} />}
            {order.brand.trim() && <MetadataChip label="品牌" value={order.brand} />}
            <MetadataChip label="明细" value={`${order.items.length} 项`} />
          </div>
        </div>

        {headerPinned && (
          <div className="hidden lg:flex items-center gap-2 rounded-full bg-[var(--bg-surface-subtle)] px-3 py-1.5 text-[12px] font-medium shrink-0">
            <span className="inline-flex items-center gap-1.5">
              <span className="h-1.5 w-1.5 rounded-full bg-blue-500" />
              <span className="text-[var(--text-secondary)]">制作</span>
              <span className="font-semibold tabular-nums">
                <AnimatedPercent value={metrics.produced} total={metrics.total} />
              </span>
            </span>
            <span className="text-[var(--text-tertiary)]">·</span>
            <span className="inline-flex items-center gap-1.5">
              <span
                className="h-1.5 w-1.5 rounded-full"
                style={{ background: metrics.overdue ? "#ef4444" : "#22c55e" }}
              />
              <span className="text-[var(--text-secondary)]">出货</span>
              <span className="font-semibold tabular-nums">
                <AnimatedPercent value={metrics.shipped} total={metrics.total} />
              </span>
            </span>
          </div>
        )}

        <div className="inline-flex items-center gap-1.5 rounded-full bg-[var(--bg-surface-subtle)] px-2.5 py-1.5 text-[12px] font-medium shrink-0">
          <Calendar className="h-3.5 w-3.5 text-[var(--text-secondary)]" />
          {order.due ? (
            <>
              <span className="text-[var(--text-secondary)]">交期</span>
              <span className="tabular-nums">{formatISODay(order.due)}</span>
              {metrics.isFullyShipped ? <Badge tone="green">已出齐</Badge> : <DueBadge date={order.due} />}
            </>
          ) : (
            <span className="text-[var(--text-secondary)]">未设交期</span>
          )}
        </div>

        <BoardTooltip content="订单更多操作">
          <BoardDropdown
            ariaLabel="订单更多操作"
            width={184}
            align="right"
            trigger={
              <span className="h-7 w-7 flex items-center justify-center rounded-[7px] bg-[var(--bg-surface-subtle)]">
                <MoreHorizontal className="h-4 w-4" />
              </span>
            }
          >
            {(close) => (
              <>
                <PanelRow
                  title="编辑订单信息"
                  icon={<Pencil className="h-3.5 w-3.5" />}
                  onClick={() => {
                    close();
                    store.setOrderDialog({ kind: "header", order });
                  }}
                />
                <PanelRow
                  title={
                    store.archivedOrders.length === 0
                      ? "订单归档库"
                      : `订单归档库 (${store.archivedOrders.length})`
                  }
                  icon={<Archive className="h-3.5 w-3.5" />}
                  onClick={() => {
                    close();
                    store.setOrderDialog({ kind: "archive" });
                  }}
                />
                <div className="h-[1px] bg-[var(--hairline)] my-0.5" />
                <PanelRow
                  title="归档本单"
                  icon={<Archive className="h-3.5 w-3.5" />}
                  tint="#f97316"
                  onClick={() => {
                    close();
                    void store.archiveOrder(order, false);
                  }}
                />
              </>
            )}
          </BoardDropdown>
        </BoardTooltip>
      </div>

      {/* Main Scroll Area */}
      <div
        className="flex-1 min-h-0 overflow-y-auto"
        onScroll={(e) => {
          const top = e.currentTarget.scrollTop;
          setScrolled(top > 4);
          const sentH = summarySentinelRef.current?.offsetHeight ?? 140;
          setHeaderPinned(top >= sentH);
        }}
      >
        {/* Summary Cards + Links Panel */}
        <div ref={summarySentinelRef} className="px-5 pt-3.5 pb-4">
          <div className="grid grid-cols-1 lg:grid-cols-[1fr_1fr_290px] gap-3">
            <ProgressSummaryCard order={order} shipping={false} />
            <ProgressSummaryCard order={order} shipping={true} />
            <OrderLinksCard order={order} />
          </div>
        </div>

        {/* Sticky Table Container */}
        <div className="px-5 pb-6">
          <div
            style={{ boxShadow: "var(--shadow-panel)" }}
            className="rounded-[12px] bg-[var(--bg-surface)] border border-[var(--hairline)] overflow-clip"
          >
            {/* Sticky toolbar + column headers */}
            <div className="sticky top-0 z-10 bg-[var(--bg-surface)]">
              <div className="flex flex-wrap items-center justify-between gap-2.5 px-3.5 py-2.5 border-b border-[var(--hairline)]">
                <div className="flex items-center gap-2.5">
                  {/* Segmented mode switch */}
                  <div className="inline-flex h-[28px] w-[176px] items-center rounded-[8px] bg-[var(--bg-surface-subtle)] p-[2.5px] border border-[var(--hairline)]">
                    {[
                      { label: "制作明细", v: false },
                      { label: "出货明细", v: true },
                    ].map((t) => {
                      const sel = shipping === t.v;
                      return (
                        <button
                          key={t.label}
                          type="button"
                          onClick={() => {
                            setShipping(t.v);
                            setEditingItemID(null);
                          }}
                          className={`flex-1 h-full rounded-[6px] text-[12.5px] cursor-pointer transition-all ${
                            sel
                              ? "bg-[var(--bg-surface)] text-[var(--text-primary)] font-semibold shadow-xs"
                              : "text-[var(--text-secondary)] hover:text-[var(--text-primary)] font-medium"
                          }`}
                        >
                          {t.label}
                        </button>
                      );
                    })}
                  </div>

                  {/* Search box */}
                  <div className="flex items-center gap-1.5 h-[28px] w-[190px] rounded-[7px] bg-[var(--bg-surface-subtle)] border border-[var(--hairline)] focus-within:border-[var(--accent)]/65 px-2.5">
                    <Search className="h-3 w-3 text-[var(--text-secondary)] shrink-0" />
                    <input
                      ref={searchRef}
                      value={search}
                      onChange={(e) => {
                        setSearch(e.target.value);
                        setEditingItemID(null);
                      }}
                      placeholder="搜索明细、备注…"
                      className="w-full bg-transparent text-[12.5px] outline-none placeholder:text-[var(--text-tertiary)]"
                    />
                    {search && (
                      <button
                        type="button"
                        onClick={() => setSearch("")}
                        className="text-[var(--text-secondary)] cursor-pointer"
                      >
                        <XCircle className="h-3.5 w-3.5" />
                      </button>
                    )}
                  </div>
                </div>

                <div className="flex flex-wrap items-center gap-2">
                  <BoardButton
                    size="sm"
                    primary={order.items.length === 0}
                    onClick={() => store.setOrderDialog({ kind: "item", order, item: null })}
                  >
                    <Plus className="h-3.5 w-3.5" />
                    <span>新增明细</span>
                  </BoardButton>

                  {order.items.length > 0 &&
                    (shipping ? (
                      <>
                        <BoardButton
                          size="sm"
                          onClick={() => store.setOrderDialog({ kind: "batches", orderID: order.id })}
                        >
                          出货批次 ({metrics.batchIDs.size})
                        </BoardButton>
                        <BoardButton
                          size="sm"
                          primary
                          disabled={order.archived}
                          onClick={() => store.setOrderDialog({ kind: "shipmentImport", order })}
                        >
                          导入出货
                        </BoardButton>
                      </>
                    ) : (
                      <>
                        <BoardButton
                          size="sm"
                          onClick={() => store.setOrderDialog({ kind: "logs", orderID: order.id })}
                        >
                          产量记录 ({totalLogsCount})
                        </BoardButton>
                        <BoardButton
                          size="sm"
                          primary
                          onClick={() => store.setOrderDialog({ kind: "bulk", order })}
                        >
                          <Plus className="h-3.5 w-3.5" />
                          <span>批量录入产量</span>
                        </BoardButton>
                      </>
                    ))}
                </div>
              </div>

              {/* Column Header Row */}
              <div ref={columnHeaderRef} className="overflow-hidden">
                <div className={`${detailGrid} h-[32px] text-[11.5px] font-medium text-[var(--text-secondary)] bg-black/[0.022] dark:bg-white/[0.025] border-b border-[var(--hairline)]`}>
                  {table.headers}
                </div>
              </div>
            </div>

            {/* Table Rows */}
            <div
              className="overflow-x-auto"
              onScroll={(event) => {
                if (columnHeaderRef.current) columnHeaderRef.current.scrollLeft = event.currentTarget.scrollLeft;
              }}
            >
              {filteredItems.length === 0 ? (
                <div className="py-10 flex flex-col items-center gap-2 text-[var(--text-secondary)]">
                  <span className="text-[13px] font-medium">
                    {order.items.length === 0 ? "暂无订单明细" : "未找到匹配明细"}
                  </span>
                  {order.items.length > 0 && (
                    <button
                      type="button"
                      onClick={() => setSearch("")}
                      className="text-[12.5px] text-[var(--accent)] hover:underline cursor-pointer"
                    >
                      清除搜索
                    </button>
                  )}
                </div>
              ) : (
                table.rows.map(({ original: item }, idx) => {
                  const qty = shipping ? itemShipped(item) : item.produced;
                  const completed = isQtyFulfilled(qty, item.ordered);
                  const remaining = remainingQty(item.ordered, qty);
                  const stock = itemStock(item);
                  const isEditing = !shipping && editingItemID === item.id;
                  const ratio = completed ? 1 : hasPositiveQty(qty) ? qty / item.ordered : 0;
                  const linkedProduct = item.productID ? productMap.get(item.productID) : undefined;
                  const linkedVariant =
                    linkedProduct && item.variantID
                      ? linkedProduct.variants.find((v) => v.id === item.variantID)
                      : undefined;
                  const itemCover = linkedProduct
                    ? linkedVariant
                      ? getVariantCoverImage(linkedProduct, linkedVariant.id) ??
                        getProductCoverImage(linkedProduct)
                      : getProductCoverImage(linkedProduct)
                    : undefined;

                  return (
                    <div
                      key={item.id}
                      className={`min-w-[740px] ${idx > 0 ? "border-t border-[var(--hairline)]" : ""}`}
                    >
                      <div className={`${detailGrid} h-[56px] hover:bg-black/[0.022] dark:hover:bg-white/[0.025] transition-colors`}>
                        {/* Product Thumbnail + Model / Code */}
                        <div className="flex items-center gap-2.5 min-w-0">
                          {linkedProduct ? (
                            <BoardTooltip
                              content={`查看大图与工艺：${linkedProduct.name}${
                                linkedVariant ? ` · ${linkedVariant.name}` : ""
                              }`}
                            >
                              <button
                                type="button"
                                onClick={() =>
                                  setQuickPreview({
                                    product: linkedProduct,
                                    variant: linkedVariant,
                                  })
                                }
                                className="relative shrink-0 cursor-zoom-in group"
                              >
                                <ProductThumbnail
                                  image={itemCover}
                                  colorHex={
                                    linkedVariant?.colorHex ?? linkedProduct.variants[0]?.colorHex
                                  }
                                  name={linkedProduct.name}
                                  className="w-9 h-7 rounded-[6px] group-hover:ring-2 group-hover:ring-[var(--accent)] transition-all"
                                />
                                {linkedVariant && (
                                  <span
                                    className="absolute -bottom-0.5 -right-0.5 h-2.5 w-2.5 rounded-full border border-[var(--bg-surface)]"
                                    style={{ background: linkedVariant.colorHex }}
                                  />
                                )}
                              </button>
                            </BoardTooltip>
                          ) : (
                            <BoardTooltip content="未关联产品库 · 点击关联或入库">
                              <button
                                type="button"
                                onClick={() => setBindingItem(item)}
                                aria-label="关联产品库"
                                className="w-9 h-7 rounded-[6px] border border-dashed border-[var(--hairline-strong)] hover:border-[var(--accent)] hover:text-[var(--accent)] flex items-center justify-center text-[var(--text-tertiary)] shrink-0 cursor-pointer transition-colors"
                              >
                                <Package className="h-3.5 w-3.5" />
                              </button>
                            </BoardTooltip>
                          )}
                          <button
                            type="button"
                            onClick={() => store.setOrderDialog({ kind: "item", order, item })}
                            title={`点击编辑明细 · ${itemTitle(item)}`}
                            className="min-w-0 flex-1 text-left cursor-pointer"
                          >
                            <OrderModelCell item={item} muted={completed} />
                          </button>
                        </div>

                        {/* Spec / Size */}
                        <div className="min-w-0">
                          <OrderSpecCell
                            item={item}
                            onConfirmMissingSize={() =>
                              store.setOrderDialog({ kind: "item", order, item })
                            }
                          />
                        </div>

                        {/* Qty / Ordered */}
                        <div className="text-[12.5px] tabular-nums truncate">
                          <span
                            className={`font-semibold ${
                              completed ? "text-[var(--text-secondary)]" : "text-[var(--text-primary)]"
                            }`}
                          >
                            {formatQty(qty)}
                          </span>
                          <span className="text-[var(--text-secondary)]">
                            {" "}
                            / {formatQty(item.ordered)}
                          </span>
                        </div>

                        {/* Remaining */}
                        <div
                          className={`text-[12.5px] tabular-nums ${
                            hasPositiveQty(remaining) ? "font-medium text-[var(--text-primary)]" : "text-[var(--text-tertiary)]"
                          }`}
                        >
                          {hasPositiveQty(remaining) ? formatQty(remaining) : "—"}
                        </div>

                        {/* Progress Bar */}
                        <div className="flex items-center gap-2">
                          <div className="flex-1 h-[6px] rounded-full bg-black/[0.1] dark:bg-white/[0.12] overflow-hidden">
                            {ratio > 0 && (
                              <div
                                className="h-full rounded-full transition-all duration-300"
                                style={{
                                  width: `${Math.max(3, ratio * 100)}%`,
                                  background: completed ? "#22c55e" : accentColor,
                                }}
                              />
                            )}
                          </div>
                          <span
                            className={`w-[38px] text-[11.5px] font-medium tabular-nums ${
                              completed ? "text-emerald-600 dark:text-emerald-400" : "text-[var(--text-secondary)]"
                            }`}
                          >
                            {orderPercent(qty, item.ordered)}
                          </span>
                        </div>

                        {/* Action */}
                        <div className="flex justify-end">
                          {completed ? (
                            <Badge tone="green">{shipping ? "已出齐" : "已完成"}</Badge>
                          ) : shipping ? (
                            hasPositiveQty(stock) ? (
                              <BoardButton size="xs" onClick={() => void handleShipStock(item)}>
                                发出现货 ({formatQty(stock)})
                              </BoardButton>
                            ) : (
                              <span className="text-[12px] text-[var(--text-tertiary)]">无现货</span>
                            )
                          ) : (
                            <BoardButton
                              size="xs"
                              onClick={() => {
                                setEditingItemID(isEditing ? null : item.id);
                                setSubmittedID(null);
                              }}
                            >
                              {isEditing ? "收起" : "+ 录产量"}
                            </BoardButton>
                          )}
                        </div>
                      </div>

                      {/* Inline Quick Production Entry */}
                      {isEditing && (
                        <QuickProductionBar
                          item={item}
                          value={drafts[item.id] ?? ""}
                          submitting={submitting}
                          submitted={submittedID === item.id}
                          onChange={(val) => setDrafts((d) => ({ ...d, [item.id]: val }))}
                          onSubmit={(val) => void handleQuickRecord(item, val)}
                          onClose={() => setEditingItemID(null)}
                        />
                      )}
                    </div>
                  );
                })
              )}
            </div>
          </div>
        </div>
      </div>

      {quickPreview && (
        <ProductQuickPreviewModal
          product={quickPreview.product}
          variant={quickPreview.variant}
          onClose={() => setQuickPreview(null)}
        />
      )}

      {bindingItem && (
        <PromoteIntoProductModal
          source={{ kind: "orderItem", order, item: bindingItem }}
          onClose={() => setBindingItem(null)}
        />
      )}
    </div>
  );
}

function MetadataChip({ label, value }: { label: string; value: string }) {
  return (
    <BoardTooltip content={`${label} · ${value}`}>
      <span
        className="inline-flex items-center gap-1 rounded-[6px] bg-[var(--bg-surface-subtle)] px-2 py-0.5 max-w-[180px]"
      >
        <span className="text-[var(--text-secondary)] shrink-0">{label} ·</span>
        <span className="truncate">{value}</span>
      </span>
    </BoardTooltip>
  );
}

function ProgressSummaryCard({
  order,
  shipping,
}: {
  order: ProductionOrder;
  shipping: boolean;
}) {
  const m = orderMetrics(order);
  const value = shipping ? m.shipped : m.produced;
  const total = m.total;
  const stock = shipping ? m.stock : 0;
  const color = shipping ? (m.overdue ? "#ef4444" : "#22c55e") : "#3b82f6";
  const doneCount = order.items.filter(
    (it) => isQtyFulfilled(shipping ? itemShipped(it) : it.produced, it.ordered)
  ).length;

  return (
    <div
      style={{ boxShadow: "var(--shadow-panel)" }}
      className="rounded-[12px] bg-[var(--bg-surface)] border border-[var(--hairline)] p-3 flex items-center gap-3.5"
    >
      <div className="relative h-16 w-16 flex items-center justify-center shrink-0">
        <OrderRing value={value} total={total} color={color} size={64} strokeWidth={7} stock={stock} />
        <span
          className="absolute text-[14px] font-bold tabular-nums"
          style={{ color }}
        >
          <AnimatedPercent value={value} total={total} />
        </span>
      </div>

      <div className="flex-1 min-w-0 flex flex-col gap-1.5">
        <div className="flex items-center gap-2">
          <span className="text-[13.5px] font-semibold">{shipping ? "出货进度" : "制作进度"}</span>
          <span className="text-[11px] tabular-nums text-[var(--text-secondary)]">
            <AnimatedNumber value={doneCount} />/<AnimatedNumber value={order.items.length} /> 项{shipping ? "出齐" : "完成"}
          </span>
        </div>

        <div className="grid grid-cols-[auto_1fr] gap-x-4 gap-y-0.5 text-[12px]">
          <span className="text-[var(--text-secondary)]">{shipping ? "已出货" : "已制作"}</span>
          <span className="text-right font-semibold tabular-nums" style={{ color }}>
            <AnimatedQty value={value} />
          </span>
          <span className="text-[var(--text-secondary)]">{shipping ? "欠货" : "待产"}</span>
          <span className="text-right font-semibold tabular-nums">
            <AnimatedQty value={remainingQty(total, value)} />
          </span>
          {shipping ? (
            <>
              <span className="text-[var(--text-secondary)]">在库</span>
              <span
                className={`text-right font-semibold tabular-nums ${
                  hasPositiveQty(stock) ? "text-orange-500" : "text-[var(--text-secondary)]"
                }`}
              >
                <AnimatedQty value={stock} />
              </span>
            </>
          ) : (
            <>
              <span className="text-[var(--text-secondary)]">订单</span>
              <span className="text-right font-semibold tabular-nums text-[var(--text-secondary)]">
                <AnimatedQty value={total} />
              </span>
            </>
          )}
        </div>
      </div>
    </div>
  );
}

function OrderLinksCard({ order }: { order: ProductionOrder }) {
  const store = useStore();
  const [showAll, setShowAll] = useState(false);
  const [query, setQuery] = useState("");

  const metrics = orderMetrics(order);
  const prodBoardIDs = useMemo(
    () => new Set(store.boards.filter((b) => b.kind === "production").map((b) => b.id)),
    [store.boards]
  );
  const linkedIDs = useMemo(() => new Set(order.links.map((l) => l.cardID)), [order.links]);
  const linkedCards = useMemo(
    () => store.data.cards.filter((c) => linkedIDs.has(c.id)),
    [store.data.cards, linkedIDs]
  );
  const pendingCards = useMemo(
    () => (metrics.isFullyShipped ? pendingLinkedCards(order, store.data.cards, store.data.stages) : []),
    [metrics.isFullyShipped, order, store.data.cards, store.data.stages]
  );
  const available = useMemo(
    () =>
      store.data.cards.filter(
        (c) => prodBoardIDs.has(c.boardID) && !c.archived && !linkedIDs.has(c.id)
      ),
    [store.data.cards, prodBoardIDs, linkedIDs]
  );

  const filteredAvailable = useMemo(() => {
    const q = query.trim().toLowerCase();
    return available.filter(
      (c) => !q || [c.title, c.client, c.brand].some((v) => v.toLowerCase().includes(q))
    );
  }, [available, query]);

  const renderLinkPicker = (compact: boolean) => (
    <BoardDropdown
      width={300}
      align="right"
      fullWidth={!compact}
      className={compact ? "" : "w-full"}
      trigger={
        <div
          className={`inline-flex items-center justify-center gap-1 rounded-[7px] bg-[var(--bg-surface-subtle)] ${
            compact
              ? "h-[22px] px-2 text-[11.5px] text-[var(--text-secondary)]"
              : "h-[28px] px-2.5 text-[12.5px] font-medium w-full"
          }`}
        >
          <Link2 className="h-3 w-3" />
          <span>{compact ? "关联" : "关联已有"}</span>
        </div>
      }
    >
      {(close) => (
        <Command shouldFilter={false} loop label="关联量产卡片" className="flex flex-col gap-2 p-1">
          <Command.Input
            autoFocus
            value={query}
            onValueChange={setQuery}
            placeholder="搜索标题、客户或品牌"
            className="h-[29px] rounded-[7px] bg-[var(--bg-surface-subtle)] px-2.5 text-[12.5px] outline-none"
          />
          <Command.List className="max-h-[210px] overflow-y-auto flex flex-col gap-1">
            {filteredAvailable.length === 0 ? (
              <div className="py-4 text-center text-[12px] text-[var(--text-secondary)]">
                {available.length === 0 ? "暂无可关联卡片" : "未找到匹配卡片"}
              </div>
            ) : (
              filteredAvailable.map((c) => {
                const stName = store.data.stages.find((s) => s.id === c.stageID)?.name ?? "未知阶段";
                return (
                  <Command.Item
                    key={c.id}
                    value={c.id}
                    onSelect={() => {
                      close();
                      setQuery("");
                      void store.linkCardToOrder(c.id, order.id, false);
                    }}
                    className="data-[selected=true]:bg-[var(--accent-soft)] data-[selected=true]:ring-1 data-[selected=true]:ring-inset data-[selected=true]:ring-[var(--accent)]/40 rounded-[7px] px-2.5 py-1.5 text-left hover:bg-[var(--bg-surface-hover)] cursor-pointer"
                  >
                    <div className="text-[12.5px] font-medium truncate">{c.title}</div>
                    <div className="text-[11px] text-[var(--text-secondary)] truncate">
                      {[c.client || "未指定客户", c.brand || "未指定品牌", stName].join(" · ")}
                    </div>
                  </Command.Item>
                );
              })
            )}
          </Command.List>
        </Command>
      )}
    </BoardDropdown>
  );

  return (
    <div
      style={{ boxShadow: "var(--shadow-panel)" }}
      className="rounded-[12px] bg-[var(--bg-surface)] border border-[var(--hairline)] p-3 flex flex-col gap-2"
    >
      <div className="flex items-center justify-between gap-2">
        <span className="text-[13.5px] font-semibold">量产关联</span>
        {linkedCards.length === 0 ? (
          <span className="text-[11px] text-[var(--text-tertiary)]">未关联</span>
        ) : (
          renderLinkPicker(true)
        )}
      </div>

      {linkedCards.length === 0 ? (
        <div className="grid grid-cols-2 gap-2">
          <BoardButton
            size="sm"
            className="w-full"
            onClick={() => void store.generateCardForOrder(order)}
          >
            <Plus className="h-3.5 w-3.5" />
            <span>生成关联卡片</span>
          </BoardButton>
          {renderLinkPicker(false)}
        </div>
      ) : (
        <div className="flex flex-col gap-1.5">
          {linkedCards.slice(0, showAll ? linkedCards.length : 2).map((c: Card) => (
            <div
              key={c.id}
              className="group flex items-center gap-1.5 rounded-[7px] bg-[var(--accent-soft)]/70 hover:bg-[var(--accent-soft)] px-2 py-1 transition-colors"
            >
              <button
                type="button"
                onClick={() => store.openCard(c)}
                className="flex flex-1 min-w-0 items-center gap-1.5 text-left cursor-pointer"
              >
                <ArrowUpRight className="h-3 w-3 text-[var(--accent)] shrink-0" />
                <span className="text-[12px] font-medium truncate">{c.title}</span>
              </button>
              <BoardTooltip content="移除关联">
                <button
                  type="button"
                  onClick={() => void store.linkCardToOrder(c.id, order.id, true)}
                  aria-label="移除关联"
                  className="opacity-45 group-hover:opacity-100 focus-visible:opacity-100 text-[var(--text-secondary)] hover:text-red-500 cursor-pointer transition-opacity"
                >
                  <X className="h-3 w-3" />
                </button>
              </BoardTooltip>
            </div>
          ))}

          {(linkedCards.length > 2 || pendingCards.length > 0) && (
            <div className="flex items-center gap-2 flex-wrap">
              {linkedCards.length > 2 && (
                <button
                  type="button"
                  onClick={() => setShowAll((v) => !v)}
                  className="text-[11px] text-[var(--accent)] hover:underline cursor-pointer"
                >
                  {showAll ? "收起关联卡片" : `另有 ${linkedCards.length - 2} 张关联卡片`}
                </button>
              )}
              {pendingCards.length > 0 && (
                <button
                  type="button"
                  onClick={() => void store.completeLinkedCards(order.id)}
                  className="inline-flex items-center gap-1 rounded-full bg-emerald-500/12 hover:bg-emerald-500/20 px-2 py-0.5 text-[11px] font-medium text-emerald-600 dark:text-emerald-400 cursor-pointer"
                >
                  <CheckCircle2 className="h-3 w-3" />
                  <span>
                    {pendingCards.length === 1
                      ? "移入「已完成」"
                      : `全部移入「已完成」（${pendingCards.length}）`}
                  </span>
                </button>
              )}
            </div>
          )}
        </div>
      )}

      <div className="flex-1" />
      <div className="h-[1px] bg-[var(--hairline)]" />

      <button
        type="button"
        onClick={() => store.setOrderDialog({ kind: "header", order })}
        title={order.notes.trim() || "编辑订单备注"}
        className="group flex items-start gap-1.5 rounded-[6px] px-1.5 py-1 text-left text-[12px] hover:bg-[var(--bg-surface-hover)] cursor-pointer transition-colors"
      >
        <StickyNote className="h-3.5 w-3.5 text-[var(--text-secondary)] shrink-0 mt-0.5" />
        <span
          className={`flex-1 line-clamp-2 ${
            order.notes.trim() ? "text-[var(--text-primary)]" : "text-[var(--text-secondary)]"
          }`}
        >
          {order.notes.trim() || "添加备注…"}
        </span>
        <Pencil className="h-3 w-3 text-[var(--text-secondary)] opacity-0 group-hover:opacity-100 shrink-0 mt-0.5" />
      </button>
    </div>
  );
}

function QuickProductionBar({
  item,
  value,
  submitting,
  submitted,
  onChange,
  onSubmit,
  onClose,
}: {
  item: OrderItem;
  value: string;
  submitting: boolean;
  submitted: boolean;
  onChange: (val: string) => void;
  onSubmit: (val: string) => void;
  onClose: () => void;
}) {
  const left = itemPending(item);
  const error = itemProductionError(item, value);

  return (
    <div className="px-3 pb-2.5 flex flex-col items-end gap-1">
      <div className="w-full flex flex-wrap items-center gap-2 rounded-[9px] bg-[var(--accent-soft)]/60 border border-[var(--accent)]/20 px-3 py-2">
        <span className="text-[12px] font-semibold text-[var(--accent)]">录入产量</span>

        <div className="flex items-center gap-1.5">
          {[50, 100, 200].map((n) =>
            n < left ? (
              <BoardButton key={n} size="xs" disabled={submitting} onClick={() => onSubmit(String(n))}>
                +{n}
              </BoardButton>
            ) : null
          )}
          <BoardButton size="xs" disabled={submitting} onClick={() => onSubmit(inputQty(left))}>
            全部完成 (+{formatQty(left)})
          </BoardButton>
        </div>

        <div className="flex-1" />

        <div className="flex items-center gap-1.5 h-[27px] rounded-[7px] bg-[var(--bg-surface)] border border-[var(--accent)]/45 px-2">
          <input
            autoFocus
            disabled={submitting}
            value={value}
            onChange={(e) => onChange(e.target.value)}
            onKeyDown={(e) => {
              if (e.key === "Enter") {
                e.preventDefault();
                if (!submitting && !e.repeat) onSubmit(value);
              } else if (e.key === "Escape") {
                e.stopPropagation();
                onClose();
              }
            }}
            placeholder="输入数量"
            className="w-[82px] bg-transparent text-[12.5px] tabular-nums outline-none"
          />
          {item.unit && <span className="text-[11.5px] text-[var(--text-secondary)]">{item.unit}</span>}
        </div>

        <BoardButton primary size="xs" disabled={submitting || error !== null} onClick={() => onSubmit(value)}>
          确认
        </BoardButton>

        <BoardTooltip content="收起">
          <button
            type="button"
            onClick={onClose}
            aria-label="收起"
            className="h-6 w-6 flex items-center justify-center rounded-[6px] text-[var(--text-secondary)] hover:bg-[var(--bg-surface-hover)] cursor-pointer"
          >
            <X className="h-3.5 w-3.5" />
          </button>
        </BoardTooltip>
      </div>
      {error && (value !== "" || submitted) && (
        <span className="text-[11.5px] text-red-500 pr-24">{error}</span>
      )}
    </div>
  );
}

export function OrderModelCell({ item, muted = false }: { item: OrderItem; muted?: boolean }) {
  const model = itemDisplayModel(item);
  const code = itemDisplayCode(item);
  return (
    <div className="min-w-0 flex flex-col gap-0.5">
      <div
        className={`text-[13px] font-semibold truncate ${
          muted ? "text-[var(--text-secondary)]" : "text-[var(--text-primary)]"
        }`}
      >
        {model || "—"}
      </div>
      {code && (
        <div className="text-[11.5px] font-mono text-[var(--text-secondary)] truncate">{code}</div>
      )}
    </div>
  );
}

export function OrderSpecCell({
  item,
  onConfirmMissingSize,
}: {
  item: OrderItem;
  onConfirmMissingSize?: () => void;
}) {
  const size = itemDisplaySize(item);
  if (size) {
    return (
      <span
        title={size}
        className="inline-block max-w-full truncate rounded-full bg-blue-500/10 px-2 py-[2px] text-[11.5px] font-medium text-blue-500"
      >
        {size}
      </span>
    );
  }
  const badge = (
    <span className="inline-flex items-center gap-1 rounded-full bg-orange-500/12 px-2 py-[2px] text-[11.5px] font-medium text-orange-500">
      <AlertCircle className="h-3 w-3 shrink-0" />
      <span>待确认尺码</span>
    </span>
  );
  if (onConfirmMissingSize) {
    return (
      <BoardTooltip content="未识别尺码或规格，点击补充或设为全段共用">
        <button
          type="button"
          onClick={onConfirmMissingSize}
          aria-label="未识别尺码或规格，点击补充或设为全段共用"
          className="cursor-pointer hover:brightness-95"
        >
          {badge}
        </button>
      </BoardTooltip>
    );
  }
  return badge;
}
