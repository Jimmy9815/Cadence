import React, { useMemo, useRef, useState } from "react";
import { Package, XCircle } from "lucide-react";
import type { OrderItem, ProductionOrder } from "../api/client";
import { useStore, type OrderDialogState } from "../state/store";
import { BoardDialog } from "../components/BoardDialog";
import { BoardDatePicker } from "../components/BoardDatePicker";
import { NamePicker } from "../components/NamePicker";
import { Badge, BoardButton, BoardCheckbox, DialogInput } from "../components/Controls";
import { ProductPickerDropdown, ProductThumbnail } from "../components/ProductComponents";
import { getProductCoverImage, getVariantCoverImage } from "../utils/productHelpers";
import {
  ClientBrandDirectory,
  formatDateTime,
  formatQty,
  hasPositiveQty,
  inputQty,
  orderQtyError,
  itemPending,
  itemProductionError,
  itemShipped,
  itemTitle,
  newEmptyOrder,
  newEmptyOrderItem,
  orderMetrics,
  orderPercent,
  parseQty,
} from "../utils/format";
import { OrderImportSheet } from "./OrderImportSheet";
import { ShipmentImportSheet } from "./ShipmentImportSheet";

function FieldGroup({
  label,
  required,
  children,
}: {
  label: string;
  required?: boolean;
  children: React.ReactNode;
}) {
  return (
    <div className="flex flex-col gap-1.5 min-w-0">
      <label className="text-[11.5px] font-medium text-[var(--text-secondary)] flex items-center gap-0.5">
        <span>{label}</span>
        {required && <span className="text-red-500 font-semibold">*</span>}
      </label>
      {children}
    </div>
  );
}

export function OrderHeaderFields({
  order,
  onChange,
  disabled = false,
}: {
  order: ProductionOrder;
  onChange: (next: ProductionOrder) => void;
  disabled?: boolean;
}) {
  const store = useStore();
  const directory = useMemo(
    () => new ClientBrandDirectory(store.data.cards, store.data.orders),
    [store.data.cards, store.data.orders]
  );

  const handleClientChange = (name: string) => {
    if (name === order.client) return;
    const keepBrand = name.trim() !== "" && directory.brands(name).includes(order.brand.trim());
    onChange({ ...order, client: name, brand: keepBrand ? order.brand : "" });
  };

  return (
    <div inert={disabled} className={`flex flex-col gap-3 ${disabled ? "opacity-55 pointer-events-none" : ""}`}>
      <div className="grid grid-cols-2 gap-3">
        <FieldGroup label="PO / 订单名称" required>
          <DialogInput
            disabled={disabled}
            value={order.po}
            onChange={(e) => onChange({ ...order, po: e.target.value })}
            placeholder="例如 PO-2026-001"
          />
        </FieldGroup>
        <FieldGroup label="客户">
          <NamePicker
            label="客户"
            value={order.client}
            onChange={handleClientChange}
            names={directory.clients}
          />
        </FieldGroup>
      </div>
      <div className="grid grid-cols-2 gap-3">
        <FieldGroup label="品牌">
          <NamePicker
            label="品牌"
            value={order.brand}
            onChange={(brand) => onChange({ ...order, brand })}
            names={directory.brands(order.client)}
            requiresClient={!order.client.trim()}
          />
        </FieldGroup>
        <FieldGroup label="交期">
          <BoardDatePicker
            disabled={disabled}
            value={order.due}
            onChange={(due) => onChange({ ...order, due })}
          />
        </FieldGroup>
      </div>
    </div>
  );
}

export function OrderDialogsHost({ dialog }: { dialog: OrderDialogState }) {
  const store = useStore();
  const close = () => store.setOrderDialog(null);

  switch (dialog.kind) {
    case "upload":
      return <OrderImportSheet initialFile={dialog.initialFile} onClose={close} />;
    case "shipmentImport":
      return <ShipmentImportSheet order={dialog.order} onClose={close} />;
    case "header":
      return <OrderHeaderEditor original={dialog.order} onClose={close} />;
    case "item":
      return <OrderItemEditor order={dialog.order} original={dialog.item} onClose={close} />;
    case "bulk":
      return <BulkProductionDialog order={dialog.order} onClose={close} />;
    case "logs":
      return <OrderLogsDialog orderID={dialog.orderID} onClose={close} />;
    case "batches":
      return <OrderBatchesDialog orderID={dialog.orderID} onClose={close} />;
    case "archive":
      return <ArchivedOrdersDialog onClose={close} />;
  }
}

function OrderHeaderEditor({
  original,
  onClose,
}: {
  original: ProductionOrder | null;
  onClose: () => void;
}) {
  const store = useStore();
  const [initial] = useState<ProductionOrder>(() =>
    original ? structuredClone(original) : newEmptyOrder()
  );
  const [draft, setDraft] = useState<ProductionOrder>(() => structuredClone(initial));

  const [generateCard, setGenerateCard] = useState(true);
  const valid = draft.po.trim() !== "";
  const changed = JSON.stringify(draft) !== JSON.stringify(initial);

  const save = async () => {
    if (!valid) return;
    if (await store.saveOrder(draft, original === null, original === null && generateCard)) {
      store.selectOrder(draft.id);
      onClose();
    }
  };

  return (
    <BoardDialog
      changed={changed}
      canSave={valid}
      onSave={() => void save()}
      onClose={onClose}
      widthClass="w-[540px]"
    >
      <div className="p-5 flex flex-col gap-4">
        <div>
          <h3 className="text-[15px] font-semibold">
            {original === null ? "手动新建订单" : "编辑订单信息"}
          </h3>
          <p className="text-[12px] text-[var(--text-secondary)] mt-0.5">
            填写 PO、客户、品牌与交期，支持与看板联动追踪
          </p>
        </div>

        <OrderHeaderFields order={draft} onChange={setDraft} />

        {original === null && (
          <label className="inline-flex items-center gap-2 text-[12.5px] cursor-pointer">
            <BoardCheckbox checked={generateCard} onChange={setGenerateCard} label="同时在量产看板生成关联卡片" />
            同时在量产看板生成关联卡片
          </label>
        )}

        <FieldGroup label="订单备注">
          <textarea
            value={draft.notes}
            onChange={(e) => setDraft({ ...draft, notes: e.target.value })}
            rows={4}
            placeholder="交货要求、包装说明或备注…"
            className="w-full rounded-[7px] bg-[var(--bg-surface-subtle)] p-2.5 text-[12.5px] outline-none border border-transparent focus:border-[var(--accent)]/60 resize-none"
          />
        </FieldGroup>

        <div className="flex justify-end gap-2">
          <BoardButton onClick={onClose}>取消</BoardButton>
          <BoardButton primary disabled={!valid} onClick={() => void save()}>
            保存
          </BoardButton>
        </div>
      </div>
    </BoardDialog>
  );
}

function OrderItemEditor({
  order,
  original,
  onClose,
}: {
  order: ProductionOrder;
  original: OrderItem | null;
  onClose: () => void;
}) {
  const store = useStore();
  const [initial] = useState<OrderItem>(() =>
    original ? structuredClone(original) : newEmptyOrderItem()
  );
  const [item, setItem] = useState<OrderItem>(() => structuredClone(initial));
  const [quantity, setQuantity] = useState(() => (original ? inputQty(original.ordered) : ""));

  const parsedQty = parseQty(quantity);
  const qtyError = orderQtyError(parsedQty, item.produced);
  const valid = !qtyError && itemTitle(item) !== "";
  const changed =
    JSON.stringify(item) !== JSON.stringify(initial) ||
    quantity !== (original ? inputQty(original.ordered) : "");

  const save = async () => {
    if (!valid || parsedQty === null) return;
    if (await store.saveOrderItem(order, { ...item, ordered: parsedQty }, false)) {
      onClose();
    }
  };

  const remove = async () => {
    const ans = await store.confirm({
      title: "删除该明细？",
      confirmLabel: "删除",
      destructive: true,
    });
    if (ans !== "confirm") return;
    if (await store.saveOrderItem(order, item, true)) {
      onClose();
    }
  };

  return (
    <BoardDialog
      changed={changed}
      canSave={valid}
      onSave={() => void save()}
      onClose={onClose}
      widthClass="w-[460px]"
    >
      <div className="p-5 flex flex-col gap-3.5">
        <h3 className="text-[15px] font-semibold">{original ? "编辑明细" : "新增明细"}</h3>

        {/* Linked Product / Colorway Picker */}
        <FieldGroup label="关联产品库（自动显示配色图与工艺备注）">
          {(() => {
            const linkedProd = item.productID
              ? (store.data.products ?? []).find((p) => p.id === item.productID)
              : undefined;
            const linkedVar =
              linkedProd && item.variantID
                ? linkedProd.variants.find((v) => v.id === item.variantID)
                : undefined;
            const cover = linkedProd
              ? linkedVar
                ? getVariantCoverImage(linkedProd, linkedVar.id) ??
                  getProductCoverImage(linkedProd)
                : getProductCoverImage(linkedProd)
              : undefined;
            return (
              <div className="flex items-center gap-2">
                <ProductPickerDropdown
                  selectedProductID={item.productID}
                  selectedVariantID={item.variantID}
                  onSelect={(product, variant) => {
                    setItem((prev) => ({
                      ...prev,
                      productID: product.id,
                      variantID: variant?.id,
                      model: prev.model.trim() || product.name,
                      code: prev.code.trim() || variant?.sku || product.modelPrefix,
                      size: prev.size.trim() || variant?.sizeSpec || variant?.name || "",
                      unit: prev.unit.trim() || product.unit,
                    }));
                  }}
                  trigger={
                    <div className="flex h-[34px] flex-1 items-center gap-2 rounded-[7px] bg-[var(--bg-surface-subtle)] hover:bg-[var(--bg-surface-hover)] px-2.5 text-[12.5px] border border-[var(--hairline)] transition-colors">
                      {linkedProd ? (
                        <>
                          <ProductThumbnail
                            image={cover}
                            colorHex={linkedVar?.colorHex ?? linkedProd.variants[0]?.colorHex}
                            name={linkedProd.name}
                            className="w-6 h-5 rounded-[4px]"
                          />
                          <span className="font-medium truncate">{linkedProd.name}</span>
                          {linkedVar && (
                            <span className="inline-flex items-center gap-1 rounded-full bg-[var(--bg-surface)] px-1.5 py-0.5 text-[11px] shrink-0">
                              <span
                                className="h-2 w-2 rounded-full border border-black/20"
                                style={{ background: linkedVar.colorHex }}
                              />
                              {linkedVar.name}
                            </span>
                          )}
                        </>
                      ) : (
                        <>
                          <Package className="h-3.5 w-3.5 text-[var(--text-secondary)] shrink-0" />
                          <span className="text-[var(--text-secondary)]">
                            选择产品系列或具体配色（选填）
                          </span>
                        </>
                      )}
                    </div>
                  }
                />
                {linkedProd && (
                  <button
                    type="button"
                    onClick={() =>
                      setItem((prev) => ({ ...prev, productID: undefined, variantID: undefined }))
                    }
                    title="解除产品关联"
                    className="p-1 text-[var(--text-secondary)] hover:text-red-500 cursor-pointer"
                  >
                    <XCircle className="h-4 w-4" />
                  </button>
                )}
              </div>
            );
          })()}
        </FieldGroup>

        <FieldGroup label="型号 / 品名">
          <DialogInput
            value={item.model}
            onChange={(e) => setItem({ ...item, model: e.target.value })}
            placeholder="例如 FX1 后胸壳"
          />
        </FieldGroup>

        <div className="grid grid-cols-2 gap-3">
          <FieldGroup label="料号">
            <DialogInput
              value={item.code}
              onChange={(e) => setItem({ ...item, code: e.target.value })}
              placeholder="ERP 或客户料号（选填）"
            />
          </FieldGroup>
          <FieldGroup label="尺码 / 码数">
            <DialogInput
              value={item.size}
              onChange={(e) => setItem({ ...item, size: e.target.value })}
              placeholder="例如 SM/MD/LG 或全段共用"
            />
            {item.size.trim() === "" && (
              <div className="flex items-center gap-1.5 text-[11.5px]">
                <span className="text-orange-500">未匹配到尺码：</span>
                <button
                  type="button"
                  onClick={() => setItem({ ...item, size: "全段共用" })}
                  className="text-[var(--accent)] hover:underline cursor-pointer"
                >
                  全段共用
                </button>
              </div>
            )}
          </FieldGroup>
        </div>

        <FieldGroup label="颜色 / 材质说明">
          <DialogInput
            value={item.spec}
            onChange={(e) => setItem({ ...item, spec: e.target.value })}
            placeholder="颜色、厚度或工艺说明（成品可留空）"
          />
        </FieldGroup>

        <div className="grid grid-cols-2 gap-3">
          <FieldGroup label="订购数" required>
            <DialogInput
              value={quantity}
              onChange={(e) => setQuantity(e.target.value)}
              placeholder="0"
            />
            {quantity !== "" && qtyError && (
              <span className="text-[11.5px] text-red-500">
                {qtyError}
              </span>
            )}
          </FieldGroup>
          <FieldGroup label="单位">
            <DialogInput
              value={item.unit}
              onChange={(e) => setItem({ ...item, unit: e.target.value })}
              placeholder="双、件、套、PCS"
            />
          </FieldGroup>
        </div>

        <FieldGroup label="交付日期（选填）">
          <div className="flex items-center gap-2">
            <BoardDatePicker
              value={item.due}
              onChange={(due) => setItem({ ...item, due })}
            />
            {item.due && (
              <button
                type="button"
                onClick={() => setItem({ ...item, due: undefined })}
                title="清除明细交期"
                className="text-[var(--text-secondary)] hover:text-[var(--text-primary)] cursor-pointer"
              >
                <XCircle className="h-4 w-4" />
              </button>
            )}
          </div>
        </FieldGroup>

        <FieldGroup label="备注">
          <DialogInput
            value={item.notes}
            onChange={(e) => setItem({ ...item, notes: e.target.value })}
            placeholder="可选备注"
          />
        </FieldGroup>

        {original && (
          <div className="flex items-center gap-2 rounded-[7px] bg-[var(--bg-surface-subtle)] px-2.5 py-1.5 text-[11.5px] text-[var(--text-secondary)] tabular-nums">
            <span>
              已制作 {formatQty(item.produced)} {item.unit}
            </span>
            <span>·</span>
            <span>
              已出货 {formatQty(itemShipped(item))} {item.unit}
            </span>
          </div>
        )}

        <div className="flex items-center gap-2 pt-1">
          {original && (
            <BoardButton
              danger
              disabled={item.produced > 0}
              title={item.produced > 0 ? "已有制作记录的明细不可删除" : "删除该明细"}
              onClick={() => void remove()}
            >
              删除明细
            </BoardButton>
          )}
          <div className="flex-1" />
          <BoardButton onClick={onClose}>取消</BoardButton>
          <BoardButton primary disabled={!valid} onClick={() => void save()}>
            保存
          </BoardButton>
        </div>
      </div>
    </BoardDialog>
  );
}

function BulkProductionDialog({
  order,
  onClose,
}: {
  order: ProductionOrder;
  onClose: () => void;
}) {
  const store = useStore();
  const [values, setValues] = useState<Record<string, string>>({});
  const submitLock = useRef(false);
  const [submitting, setSubmitting] = useState(false);
  const pending = order.items.filter((it) => hasPositiveQty(itemPending(it)));

  const hasInput = Object.values(values).some((v) => v.trim() !== "");
  const valid = useMemo(() => {
    let hasPositive = false;
    for (const it of order.items) {
      const txt = values[it.id] ?? "";
      if (!txt.trim()) continue;
      if (itemProductionError(it, txt, true) !== null) return false;
      const amt = parseQty(txt);
      if (amt !== null && amt > 0) hasPositive = true;
    }
    return hasPositive;
  }, [order.items, values]);

  const save = async () => {
    if (!valid || submitLock.current) return;
    submitLock.current = true;
    setSubmitting(true);
    try {
      if (await store.recordProduction(order, values)) onClose();
    } finally {
      submitLock.current = false;
      setSubmitting(false);
    }
  };

  return (
    <BoardDialog
      changed={hasInput}
      canSave={valid && !submitting}
      onSave={() => void save()}
      onClose={onClose}
      widthClass="w-[580px]"
    >
      <div className="p-5 flex flex-col gap-3.5">
        <div>
          <h3 className="text-[15px] font-semibold">批量录入产量</h3>
          <p className="text-[12px] text-[var(--text-secondary)] mt-0.5">
            至少填写一项正数，留空或填 0 的条目自动跳过
          </p>
        </div>

        <div className="max-h-[340px] overflow-y-auto flex flex-col gap-2">
          {pending.length === 0 ? (
            <div className="py-10 text-center text-[13px] text-[var(--text-secondary)]">
              本单明细已全部制作完成
            </div>
          ) : (
            pending.map((item) => {
              const left = itemPending(item);
              const err = itemProductionError(item, values[item.id] ?? "", true);
              return (
                <div
                  key={item.id}
                  className="flex items-center gap-2.5 rounded-[8px] bg-[var(--bg-surface-subtle)] px-3 py-2"
                >
                  <div className="min-w-0 flex-1">
                    <div className="text-[12.5px] font-medium truncate">{itemTitle(item)}</div>
                    <div className="text-[11px] text-[var(--text-secondary)] tabular-nums">
                      待产 {formatQty(left)} {item.unit}
                    </div>
                  </div>
                  {err && <span className="text-[11.5px] text-red-500 shrink-0">{err}</span>}
                  <BoardButton
                    size="xs"
                    disabled={submitting}
                    onClick={() => setValues((v) => ({ ...v, [item.id]: inputQty(left) }))}
                  >
                    全部填入
                  </BoardButton>
                  <DialogInput
                    disabled={submitting}
                    value={values[item.id] ?? ""}
                    onChange={(e) => setValues((v) => ({ ...v, [item.id]: e.target.value }))}
                    placeholder="本次产量"
                    className="!w-[104px] tabular-nums"
                  />
                </div>
              );
            })
          )}
        </div>

        <div className="flex justify-end gap-2">
          <BoardButton onClick={onClose}>取消</BoardButton>
          <BoardButton primary disabled={!valid || submitting} onClick={() => void save()}>
            保存产量
          </BoardButton>
        </div>
      </div>
    </BoardDialog>
  );
}

function ListDialogShell({
  title,
  subtitle,
  empty,
  emptyText,
  onClose,
  children,
}: {
  title: string;
  subtitle?: string;
  empty: boolean;
  emptyText: string;
  onClose: () => void;
  children: React.ReactNode;
}) {
  return (
    <BoardDialog onClose={onClose} widthClass="w-[620px]">
      <div className="p-5 flex flex-col gap-3.5">
        <div className="flex items-center justify-between gap-2">
          <div>
            <h3 className="text-[15px] font-semibold">{title}</h3>
            {subtitle && (
              <p className="text-[12px] text-[var(--text-secondary)] mt-0.5">{subtitle}</p>
            )}
          </div>
          <BoardButton size="sm" onClick={onClose}>
            关闭
          </BoardButton>
        </div>
        <div className="max-h-[360px] overflow-y-auto flex flex-col gap-2">
          {empty ? (
            <div className="py-10 text-center text-[13px] text-[var(--text-secondary)]">
              {emptyText}
            </div>
          ) : (
            children
          )}
        </div>
      </div>
    </BoardDialog>
  );
}

function OrderLogsDialog({ orderID, onClose }: { orderID: string; onClose: () => void }) {
  const store = useStore();
  const order = store.data.orders.find((o) => o.id === orderID);
  const logs = (order?.items ?? [])
    .flatMap((item) => item.logs.map((log) => ({ item, log })))
    .sort((a, b) => new Date(b.log.loggedAt).getTime() - new Date(a.log.loggedAt).getTime());

  return (
    <ListDialogShell
      title="产量记录"
      empty={logs.length === 0}
      emptyText="暂无产量记录"
      onClose={onClose}
    >
      {logs.map(({ item, log }) => (
        <div
          key={log.id}
          className="flex items-center gap-2.5 rounded-[6px] bg-[var(--bg-surface-subtle)] px-3 py-2.5"
        >
          <div className="min-w-0 flex-1">
            <div className="text-[13px] font-medium truncate">{itemTitle(item)}</div>
            <div className="text-[11.5px] text-[var(--text-secondary)] tabular-nums">
              {formatDateTime(log.loggedAt)}
              {log.notes ? ` · ${log.notes}` : ""}
            </div>
          </div>
          <Badge tone="blue">
            +{formatQty(log.delta)} {item.unit}
          </Badge>
          <BoardButton size="xs" onClick={() => void store.undoProduction(log.id)}>
            撤销
          </BoardButton>
        </div>
      ))}
    </ListDialogShell>
  );
}

function OrderBatchesDialog({ orderID, onClose }: { orderID: string; onClose: () => void }) {
  const store = useStore();
  const order = store.data.orders.find((o) => o.id === orderID);
  const batchIDs = order ? orderMetrics(order).batchIDs : new Set<string>();
  const batches = store.data.batches.filter((b) => batchIDs.has(b.id));

  return (
    <ListDialogShell
      title="出货批次"
      empty={batches.length === 0}
      emptyText="暂无出货批次记录"
      onClose={onClose}
    >
      {batches.map((batch) => {
        const detail = [batch.sourceName ?? "", batch.notes].filter((s) => s.trim()).join(" · ");
        return (
          <div
            key={batch.id}
            className="rounded-[6px] bg-[var(--bg-surface-subtle)] p-3 flex flex-col gap-2"
          >
            <div className="flex items-center gap-2">
              <Package className="h-3.5 w-3.5 text-[var(--text-secondary)] shrink-0" />
              <span className="text-[13px] font-semibold">{batch.number}</span>
              <span className="flex-1" />
              <span className="text-[11.5px] text-[var(--text-secondary)] tabular-nums">
                {formatDateTime(batch.shippedAt ?? batch.created)}
              </span>
              {order && (
                <BoardButton size="xs" onClick={() => void store.undoShipment(batch.id, order)}>
                  撤销
                </BoardButton>
              )}
            </div>
            {detail && (
              <div className="text-[11.5px] text-[var(--text-secondary)] line-clamp-2">{detail}</div>
            )}
            <div className="flex flex-col gap-1">
              {(order?.items ?? []).flatMap((item) =>
                item.allocations
                  .filter((a) => a.batchID === batch.id)
                  .map((a) => (
                    <div key={a.id} className="flex items-center justify-between text-[12px]">
                      <span className="text-[var(--text-secondary)] truncate">{itemTitle(item)}</span>
                      <span className="font-semibold tabular-nums shrink-0">
                        {formatQty(a.quantity)} {item.unit}
                      </span>
                    </div>
                  ))
              )}
            </div>
          </div>
        );
      })}
    </ListDialogShell>
  );
}

function ArchivedOrdersDialog({ onClose }: { onClose: () => void }) {
  const store = useStore();

  const handlePermanentDelete = async (order: ProductionOrder) => {
    const ans = await store.confirm({
      title: `永久删除「${order.po}」？`,
      message: "明细、产量及出货记录将一并删除，操作不可撤销。" +
        (order.links.length ? `\n关联的 ${order.links.length} 张量产看板卡片将保留（仅解除关联）` : ""),
      confirmLabel: "永久删除",
      destructive: true,
    });
    if (ans !== "confirm") return;
    await store.deleteOrder(order);
  };

  return (
    <ListDialogShell
      title="订单归档库"
      empty={store.archivedOrders.length === 0}
      emptyText="暂无归档订单"
      onClose={onClose}
    >
      {store.archivedOrders.map((order) => {
        const m = orderMetrics(order);
        return (
          <div
            key={order.id}
            className="flex items-center gap-2.5 rounded-[6px] bg-[var(--bg-surface-subtle)] px-3 py-2.5"
          >
            <div className="min-w-0 flex-1">
              <div className="flex items-baseline gap-2 min-w-0">
                <span className="text-[13px] font-semibold truncate">{order.po}</span>
                {order.client && (
                  <span className="text-[11.5px] text-[var(--text-secondary)] truncate">
                    {order.client}
                  </span>
                )}
              </div>
              <div className="text-[11.5px] text-[var(--text-secondary)] tabular-nums mt-0.5">
                共 {order.items.length} 项 · 制作 {orderPercent(m.produced, m.total)} · 出货{" "}
                {orderPercent(m.shipped, m.total)}
              </div>
            </div>
            <BoardButton size="xs" onClick={() => void store.archiveOrder(order, true)}>
              恢复订单
            </BoardButton>
            <BoardButton size="xs" danger onClick={() => void handlePermanentDelete(order)}>
              永久删除
            </BoardButton>
          </div>
        );
      })}
    </ListDialogShell>
  );
}
