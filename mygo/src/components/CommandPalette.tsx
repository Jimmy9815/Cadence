import { useLayoutEffect, useRef, useState } from "react";
import { createPortal } from "react-dom";
import { Command } from "cmdk";
import {
  Columns3, Download, FilePlus, FileUp, House, ListChecks, Moon, Package, Plus,
  Search, Settings, Sparkles, Sun, Truck, type LucideIcon,
} from "lucide-react";
import { useStore } from "../state/store";
import { newEmptyCard, orderMetrics, orderPercent, stageColor } from "../utils/format";
import { getProductCoverImage, getVariantCoverImage } from "../utils/productHelpers";
import { ProductThumbnail } from "./ProductComponents";
import { acquireDialogDepth, releaseDialogDepth, useOverlayEscape } from "../utils/overlayStack";
import { DueBadge, OrderRing } from "./Controls";

export function CommandPalette() {
  const { commandPaletteOpen, setCommandPaletteOpen } = useStore();
  const close = () => setCommandPaletteOpen(false);
  useOverlayEscape(commandPaletteOpen, close);
  return commandPaletteOpen ? createPortal(<PalettePanel close={close} />, document.body) : null;
}

type Action = [string, LucideIcon, () => void, number?];

function PalettePanel({ close }: { close: () => void }) {
  const store = useStore();
  const [depth, setDepth] = useState(0);
  const [query, setQuery] = useState("");
  const input = useRef<HTMLInputElement>(null);
  useLayoutEffect(() => {
    const layer = acquireDialogDepth();
    const previous = document.activeElement;
    setDepth(layer.depth);
    input.current?.focus();
    return () => {
      releaseDialogDepth(layer.id);
      if (previous instanceof HTMLElement) previous.focus();
    };
  }, []);

  const terms = query.trim().toLowerCase().split(/\s+/).filter(Boolean);
  const matches = (...fields: (string | undefined)[]) => {
    if (!terms.length) return true;
    const text = fields.join(" ").toLowerCase();
    return terms.every((term) => text.includes(term));
  };
  const run = (action: () => void) => () => {
    close();
    action();
  };

  const { data, boards, selectedOrder, resolvedTheme } = store;
  const board = store.section === "boards" ? store.board :
    boards.find((b) => b.id === data.defaultBoardID) ?? boards[0];
  const first = data.stages.filter((s) => s.boardID === board?.id).sort((a, b) => a.order - b.order)[0];
  const dark = resolvedTheme === "dark";
  const actions: Action[] = [
    ["新建卡片", Plus, () => {
      if (first) void store.setEditorCard(newEmptyCard(first.boardID, first.id));
      else store.showNotice("请先创建看板和阶段", "info");
    }],
    ["打开 AI 快捷助手", Sparkles, () => store.setAIAssistantOpen(true)],
    ["导入采购单", FileUp, () => store.setOrderDialog({ kind: "upload" })],
    ["导入出货明细", Truck, () => {
      if (selectedOrder) store.setOrderDialog({ kind: "shipmentImport", order: selectedOrder });
      else store.showNotice("请先创建订单", "info");
    }],
    ["手动新建订单", FilePlus, () => store.setOrderDialog({ kind: "header", order: null })],
    ["打开设置", Settings, () => store.openSettings()],
    [dark ? "切换浅色外观" : "切换深色外观", dark ? Sun : Moon,
      () => void store.updatePreferences({ appearance: dark ? "light" : "dark" })],
    ["导出备份", Download, () => void store.exportBackup()],
  ];
  const counts = new Map<string, number>();
  for (const card of data.cards) {
    if (!card.archived) counts.set(card.boardID, (counts.get(card.boardID) ?? 0) + 1);
  }
  const spaces: Action[] = [
    ["工作总览", House, () => store.setSection("home")],
    ["产品档案", Package, () => store.setSection("products"), store.activeProducts.length],
    ["订单管理", ListChecks, () => store.setSection("orders")],
    ...boards.map<Action>((b) => [b.name, Columns3, () => store.selectBoard(b), counts.get(b.id) ?? 0]),
  ];
  const group = (heading: string, items: Action[]) => {
    const visible = items.filter(([title]) => matches(title));
    if (!visible.length) return null;
    return (
      <Command.Group heading={heading}>
        {visible.map(([title, Icon, action, count], index) => (
          <Command.Item key={index} value={`${heading}-${index}-${title}`} onSelect={run(action)}>
            <Icon size={16} className="text-[var(--text-secondary)]" />
            <span className="truncate flex-1">{title}</span>
            {count !== undefined && <span className="text-[var(--text-tertiary)] tabular-nums">{count}</span>}
          </Command.Item>
        ))}
      </Command.Group>
    );
  };
  const names = new Map(boards.map((b) => [b.id, b.name]));
  const colors = new Map<string, string>();
  for (const board of data.boards) {
    data.stages.filter((s) => s.boardID === board.id).sort((a, b) => a.order - b.order)
      .forEach((stage, index) => colors.set(stage.id, stageColor(stage, index)));
  }
  const stages = new Map(data.stages.map((s) => [s.id, s]));
  const cards = data.cards.filter((c) =>
    (!c.archived || terms.length) &&
    matches(c.title, c.client, c.brand, c.notes, ...c.tags, names.get(c.boardID), stages.get(c.stageID)?.name)
  ).sort((a, b) => b.updated.localeCompare(a.updated));
  const visibleCards = [
    ...cards.filter((c) => !c.archived).slice(0, 12),
    ...cards.filter((c) => c.archived),
  ];
  const orders = data.orders.filter((o) =>
    (!o.archived || terms.length) && matches(o.po, o.client, o.brand, o.notes)
  );
  const matchedProducts = (data.products ?? [])
    .filter(
      (p) =>
        (!p.archived || terms.length) &&
        matches(
          p.name,
          p.modelPrefix,
          p.client,
          p.brand,
          p.category,
          p.material,
          ...p.tags,
          ...p.variants.map((v) => `${v.name} ${v.sku} ${v.colorCode}`)
        )
    )
    .slice(0, 12);

  return (
    <div
      className="fixed inset-0 flex items-start justify-center bg-black/20 dark:bg-black/40 pt-[14vh]"
      style={{ zIndex: 100 + depth * 10 }}
      onMouseDown={(e) => { if (e.target === e.currentTarget) close(); }}
    >
      <div data-command-palette role="dialog" aria-modal="true" aria-label="全局命令面板"
        className="w-[560px] max-w-[92vw] overflow-hidden rounded-[16px] border border-[var(--hairline-strong)] bg-[var(--bg-panel)] shadow-[var(--shadow-dialog)]">
        <Command
          label="全局命令面板"
          className="cadence-cmdk"
          vimBindings={false}
          shouldFilter={false}
          loop
          onKeyDownCapture={(e) => {
            if (e.nativeEvent.isComposing || e.nativeEvent.keyCode === 229) e.stopPropagation();
            if (e.key === "Tab") e.preventDefault();
          }}
        >
          <div className="flex items-center gap-3 px-5 h-[54px] border-b border-[var(--hairline)] text-[var(--text-secondary)]">
            <Search size={19} />
            <Command.Input ref={input} value={query} onValueChange={setQuery}
              className="flex-1 min-w-0 text-[16px] text-[var(--text-primary)] bg-transparent outline-none"
              placeholder="搜索命令、产品、看板、卡片或订单…" />
            <kbd className="rounded-[5px] border border-[var(--hairline-strong)] px-1.5 text-[10px]">ESC</kbd>
          </div>
          <Command.List className="max-h-[380px] overflow-y-auto p-2" style={{ maxHeight: "min(380px, calc(80vh - 90px))" }}>
            <Command.Empty>没有匹配的结果</Command.Empty>
            {group("快捷操作", actions)}
            {group("工作区与看板", spaces)}
            {matchedProducts.length > 0 && (
              <Command.Group heading="产品档案">
                {matchedProducts.map((product) => {
                  const matchedVar = terms.length
                    ? product.variants.find((v) => matches(v.name, v.sku, v.colorCode))
                    : undefined;
                  const cover = matchedVar
                    ? getVariantCoverImage(product, matchedVar.id) ?? getProductCoverImage(product)
                    : getProductCoverImage(product);
                  return (
                    <Command.Item
                      key={product.id}
                      value={`product-${product.id}`}
                      onSelect={run(() => store.openProduct(product.id, matchedVar?.id, "overview"))}
                    >
                      <ProductThumbnail
                        image={cover}
                        colorHex={matchedVar?.colorHex ?? product.variants[0]?.colorHex}
                        name={product.name}
                        className="w-7 h-6 rounded-[5px]"
                      />
                      <div className="min-w-0 flex-1">
                        <div className="truncate flex items-center gap-1.5">
                          <span>{product.name}</span>
                          {matchedVar && (
                            <span className="inline-flex items-center gap-1 text-[11px] text-[var(--text-secondary)]">
                              <span
                                className="h-2 w-2 rounded-full border border-black/20"
                                style={{ background: matchedVar.colorHex }}
                              />
                              {matchedVar.name}
                            </span>
                          )}
                        </div>
                        <small>
                          {[product.client, product.brand, `${product.variants.length} 配色`, matchedVar?.sku]
                            .filter(Boolean)
                            .join(" · ")}
                        </small>
                      </div>
                      {product.archived && <span>已归档</span>}
                    </Command.Item>
                  );
                })}
              </Command.Group>
            )}
            {visibleCards.length > 0 && (
              <Command.Group heading="看板卡片">
                {visibleCards.map((card) => {
                  return (
                    <Command.Item key={card.id} value={`card-${card.id}`} onSelect={run(() => store.openCard(card))}>
                      <span className="mx-1 h-2 w-2 rounded-full" style={{ background: colors.get(card.stageID) ?? "var(--text-tertiary)" }} />
                      <div className="min-w-0 flex-1">
                        <div className="truncate">{card.title}</div>
                        <small>{[names.get(card.boardID), stages.get(card.stageID)?.name, card.client, card.brand].filter(Boolean).join(" · ")}</small>
                      </div>
                      {card.archived && <span>已归档</span>}
                      {card.due && <DueBadge date={card.due} />}
                    </Command.Item>
                  );
                })}
              </Command.Group>
            )}
            {orders.length > 0 && (
              <Command.Group heading="量产订单">
                {orders.map((order) => {
                  const { shipped, total } = orderMetrics(order);
                  return (
                    <Command.Item key={order.id} value={`order-${order.id}`} onSelect={run(() => {
                      if (order.archived) store.setOrderDialog({ kind: "archive", orderID: order.id });
                      else store.selectOrder(order.id);
                    })}>
                      <OrderRing value={shipped} total={total} size={20} strokeWidth={2.5} color="var(--accent)" />
                      <div className="min-w-0 flex-1">
                        <div className="truncate">{order.po}</div>
                        <small>{[order.client, order.brand].filter(Boolean).join(" · ")}</small>
                      </div>
                      {order.archived && <span>已归档</span>}
                      <span className="tabular-nums">出货 {orderPercent(shipped, total)}</span>
                    </Command.Item>
                  );
                })}
              </Command.Group>
            )}
          </Command.List>
          <footer className="border-t border-[var(--hairline)] py-2 px-4 text-right text-[11px] text-[var(--text-secondary)]">
            ↑↓ 选择 · ↵ 确认 · ESC 关闭
          </footer>
        </Command>
      </div>
    </div>
  );
}
