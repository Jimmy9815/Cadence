import { SortableList, SortableRow } from "../components/SortableList";
import { Command } from "cmdk";
import { BoardTooltip } from "../components/BoardTooltip";
import { hasActiveConfirmModal } from "../utils/overlayStack";
import React, { useEffect, useLayoutEffect, useMemo, useRef, useState } from "react";
import {
  AlignLeft,
  Building2,
  Calendar,
  Check,
  CheckCircle2,
  Circle,
  Eye,
  FileText,
  Flag,
  Folder,
  FolderOpen,
  Layers,
  Link2,
  ListChecks,
  MinusCircle,
  Package,
  Paperclip,
  Plus,
  Search,
  Tag,
  User,
  X,
  XCircle,
} from "lucide-react";
import { desktopAPI, type Attachment, type Card } from "../api/client";
import { useStore } from "../state/store";
import { BoardDialog } from "../components/BoardDialog";
import { BoardDropdown, DisclosureMark, PanelList, PanelRow } from "../components/BoardDropdown";
import { BoardDatePicker } from "../components/BoardDatePicker";
import { NamePicker } from "../components/NamePicker";
import { TagPicker } from "../components/TagPicker";
import { Badge, BoardButton, BoardCheckbox, DueBadge, LimitWarning } from "../components/Controls";
import {
  ProductPickerDropdown,
  ProductThumbnail,
  PromoteIntoProductModal,
} from "../components/ProductComponents";
import {
  getCardLinkedProducts,
  getProductCoverImage,
  getVariantCoverImage,
} from "../utils/productHelpers";
import {
  cardMatchesQuery,
  ClientBrandDirectory,
  exceedsLimit,
  formatShortDate,
  newUUID,
  PRIORITIES,
  stageColor,
  TEXT_LIMITS,
} from "../utils/format";

function prepareCardForCompare(card: Card): Card {
  return {
    ...card,
    title: card.title.trim(),
    client: card.client.trim(),
    brand: card.brand.trim(),
    items: card.items.filter((i) => i.title.trim() !== ""),
  };
}

export function CardEditor({
  original,
  onDismiss,
}: {
  original: Card;
  onDismiss: () => void;
}) {
  const store = useStore();
  const [isNew] = useState(() => !store.data.cards.some((c) => c.id === original.id));
  const deleted = !isNew && !store.data.cards.some((c) => c.id === original.id);

  const [card, setCard] = useState<Card>(() => structuredClone(original));
  const [nextItem, setNextItem] = useState("");
  const [problem, setProblem] = useState<string | null>(null);
  const [previewCard, setPreviewCard] = useState<Card | null>(null);
  const [saving, setSaving] = useState(false);
  const [promoteOpen, setPromoteOpen] = useState(false);
  const [pendingProductLinks, setPendingProductLinks] = useState<
    { productID: string; variantID?: string }[]
  >([]);

  const persistedProductLinks = useMemo(
    () => getCardLinkedProducts(store.data.products ?? [], card.id),
    [store.data.products, card.id]
  );
  const displayProductLinks = useMemo(() => {
    if (!isNew) return persistedProductLinks;
    const out: { product: NonNullable<typeof store.data.products>[number]; variant?: NonNullable<typeof store.data.products>[number]["variants"][number] }[] = [];
    for (const pl of pendingProductLinks) {
      const prod = (store.data.products ?? []).find((p) => p.id === pl.productID);
      if (!prod) continue;
      const variant = pl.variantID ? prod.variants.find((v) => v.id === pl.variantID) : undefined;
      out.push({ product: prod, variant });
    }
    return out;
  }, [isNew, persistedProductLinks, pendingProductLinks, store.data.products]);

  const boardStages = useMemo(
    () =>
      store.data.stages
        .filter((s) => s.boardID === card.boardID)
        .sort((a, b) => a.order - b.order),
    [store.data.stages, card.boardID]
  );

  const directory = useMemo(
    () => new ClientBrandDirectory(store.data.cards),
    [store.data.cards]
  );

  const allTags = useMemo(
    () => store.data.cards.flatMap((c) => c.tags),
    [store.data.cards]
  );

  const changed = useMemo(() => {
    // AI can open an unsaved draft that already has content before the first edit.
    if (isNew && (card.title.trim() || card.notes.trim() || card.items.length)) return true;
    if (nextItem.trim() !== "") return true;
    return JSON.stringify(prepareCardForCompare(card)) !== JSON.stringify(prepareCardForCompare(original));
  }, [card, original, nextItem, isNew]);

  const validDraft = useMemo(() => {
    const oldItems = new Map(original.items.map((i) => [i.id, i.title]));
    const titleOK =
      card.title.trim() !== "" &&
      (card.title === original.title || !exceedsLimit(TEXT_LIMITS.order, card.title));
    const itemsOK =
      !exceedsLimit(TEXT_LIMITS.item, nextItem) &&
      !card.items.some((it) => oldItems.get(it.id) !== it.title && exceedsLimit(TEXT_LIMITS.item, it.title));
    return titleOK && itemsOK && !saving;
  }, [card, original, nextItem, saving]);

  const canSave = validDraft && !deleted;
  const doSave = async (closeAfter = true, saveAsNew = false): Promise<boolean> => {
    if (saving || (deleted && !saveAsNew)) return false;
    if (!card.title.trim()) {
      setProblem("请填写卡片名称");
      return false;
    }
    if (!validDraft) {
      setProblem("卡片名称或跟进事项超出字数上限");
      return false;
    }
    setSaving(true);
    try {
      const draft: Card = {
        ...card,
        title: card.title.trim(),
        client: card.client.trim(),
        brand: card.brand.trim(),
        items: [
          ...card.items.filter((i) => i.title.trim() !== ""),
          ...(nextItem.trim() ? [{ id: newUUID(), title: nextItem.trim(), done: false }] : []),
        ],
      };
      if (saveAsNew) {
        draft.id = newUUID();
        draft.created = draft.updated = new Date().toISOString();
        draft.archived = draft.autoArchived = false;
        delete draft.completedAt;
        delete draft.restoredAt;
        draft.items = draft.items.map((it) => ({ ...it, id: newUUID() }));
        draft.files = draft.files.map((file) => ({ ...file, id: newUUID() }));
      }
      const ok = await store.saveCardDraft(draft, isNew || saveAsNew, false);
      if (ok && (isNew || saveAsNew) && pendingProductLinks.length > 0) {
        for (const pl of pendingProductLinks) {
          await store.linkProductCard(pl.productID, pl.variantID, draft.id, false);
        }
      }
      if (ok && closeAfter) {
        onDismiss();
      }
      return ok;
    } finally {
      setSaving(false);
    }
  };

  const restoreCard = async () => {
    if (saving || isNew || deleted) return;
    if (!changed) {
      setSaving(true);
      try {
        const ok = await store.moveOrArchiveCard(original, { archived: false });
        if (ok) {
          store.showNotice("已恢复卡片至看板");
          onDismiss();
        }
      } finally {
        setSaving(false);
      }
      return;
    }
    if (!card.title.trim()) {
      setProblem("请填写卡片名称");
      return;
    }
    if (!canSave) {
      setProblem("卡片名称或跟进事项超出字数上限");
      return;
    }
    setSaving(true);
    try {
      const draft: Card = {
        ...card,
        title: card.title.trim(),
        client: card.client.trim(),
        brand: card.brand.trim(),
        archived: false,
        autoArchived: false,
        restoredAt: new Date().toISOString(),
        items: [
          ...card.items.filter((i) => i.title.trim() !== ""),
          ...(nextItem.trim() ? [{ id: newUUID(), title: nextItem.trim(), done: false }] : []),
        ],
      };
      const ok = await store.saveCardDraft(draft, false, false);
      if (ok) {
        store.showNotice("已保存并恢复卡片至看板");
        onDismiss();
      }
    } finally {
      setSaving(false);
    }
  };

  // Cmd/Ctrl+S shortcut inside editor
  const saveActionRef = useRef({ canSave, doSave });
  saveActionRef.current = { canSave, doSave };
  useEffect(() => {
    if (previewCard) return;
    const onKey = (e: KeyboardEvent) => {
      if ((e.metaKey || e.ctrlKey) && e.key.toLowerCase() === "s") {
        e.preventDefault();
        if (hasActiveConfirmModal()) return;
        if (saveActionRef.current.canSave) void saveActionRef.current.doSave(true);
      }
    };
    window.addEventListener("keydown", onKey);
    return () => window.removeEventListener("keydown", onKey);
  }, [previewCard]);

  const addItem = () => {
    const t = nextItem.trim();
    if (!t || exceedsLimit(TEXT_LIMITS.item, t)) return;
    setCard((c) => ({ ...c, items: [...c.items, { id: newUUID(), title: t, done: false }] }));
    setNextItem("");
  };

  const handleClientChange = (nextClient: string) => {
    setCard((c) => {
      if (c.client === nextClient) return c;
      const validBrands = directory.brands(nextClient);
      const keepBrand = nextClient.trim() !== "" && validBrands.includes(c.brand.trim());
      return { ...c, client: nextClient, brand: keepBrand ? c.brand : "" };
    });
  };

  const deleteClientFromLib = async (name: string) => {
    const ans = await store.confirm({
      title: `删除客户「${name}」？`,
      message: "所有关联该客户的卡片（含归档）将清空客户与品牌，其他客户的同名品牌不受影响。操作不可撤销。",
      confirmLabel: "删除",
      destructive: true,
    });
    if (ans !== "confirm") return;
    if (await store.removeClient(name)) {
      if (card.client.trim() === name.trim()) {
        setCard((c) => ({ ...c, client: "", brand: "" }));
      }
    }
  };

  const deleteBrandFromLib = async (name: string) => {
    const ans = await store.confirm({
      title: `删除品牌「${name}」？`,
      message: "将从所有卡片（含归档）中移除该品牌，操作不可撤销。",
      confirmLabel: "删除",
      destructive: true,
    });
    if (ans !== "confirm") return;
    if (await store.removeBrand(name)) {
      if (card.brand.trim() === name.trim()) {
        setCard((c) => ({ ...c, brand: "" }));
      }
    }
  };

  const deleteTagFromLib = async (name: string) => {
    const ans = await store.confirm({
      title: `删除标签「${name}」？`,
      message: "将从所有卡片（含归档）中移除该标签，操作不可撤销。",
      confirmLabel: "删除",
      destructive: true,
    });
    if (ans !== "confirm") return;
    if (await store.removeTag(name)) {
      setCard((c) => ({ ...c, tags: c.tags.filter((t) => t.toLowerCase() !== name.toLowerCase()) }));
    }
  };

  const pickFiles = async (directories: boolean) => {
    try {
      const picked = await desktopAPI.pickAttachments(directories);
      if (picked.length === 0) return;
      setCard((c) => {
        const existingPaths = new Set(c.files.map((f) => f.path));
        const additions: Attachment[] = picked
          .filter((p) => !existingPaths.has(p.path))
          .map((p) => ({
            id: p.id,
            name: p.name,
            path: p.path,
            bookmark: btoa(unescape(encodeURIComponent(p.path))),
            directory: p.directory,
            project: false,
            created: p.created,
          }));
        return { ...c, files: [...c.files, ...additions] };
      });
    } catch (e) {
      setProblem(e instanceof Error ? e.message : String(e));
    }
  };

  const canLeave = useRef<() => Promise<boolean>>(async () => false);
  useLayoutEffect(() => {
    canLeave.current = async () => {
      if (saving) return false;
      if (!changed) return true;
      const answer = await store.confirm({
        title: "保存卡片更改？",
        message: "不保存将丢失本次修改。",
        confirmLabel: deleted ? "另存为新卡片" : "保存",
        secondaryLabel: "不保存",
        cancelLabel: "取消",
      });
      if (answer === "confirm") return doSave(false, deleted);
      return answer === "secondary";
    };
  });
  useLayoutEffect(() => store.registerCardEditorGuard({
    id: original.id,
    canLeave: () => canLeave.current(),
  }), [store.registerCardEditorGuard, original.id]);

  const currentStageIdx = boardStages.findIndex((s) => s.id === card.stageID);
  const currentStage = currentStageIdx >= 0 ? boardStages[currentStageIdx] : undefined;
  const currentStageColor = currentStage ? stageColor(currentStage, currentStageIdx) : "#8e94a0";

  return (
    <>
      <BoardDialog
        changed={changed}
        canSave={canSave}
        onSave={() => void doSave(true)}
        onClose={onDismiss}
        widthClass="w-[660px]"
      >
        {deleted && (
          <div role="alert" className="flex items-center gap-2 bg-red-500/10 px-5 py-3 text-red-500">
            <strong className="flex-1">原卡片已被删除</strong>
            <BoardButton disabled={saving} onClick={onDismiss}>取消</BoardButton>
            <BoardButton primary disabled={!validDraft} onClick={() => void doSave(true, true)}>
              另存为新卡片
            </BoardButton>
          </div>
        )}
        {/* Header */}
        <div className="flex items-center gap-2.5 px-5 py-4 border-b border-[var(--hairline)]">
          <Layers className="h-5 w-5 text-[var(--accent)] shrink-0" />
          <input
            autoFocus={isNew}
            value={card.title}
            onChange={(e) => setCard((c) => ({ ...c, title: e.target.value }))}
            placeholder="卡片名称"
            className="flex-1 min-w-0 bg-transparent text-[20px] font-semibold outline-none placeholder:text-[var(--text-tertiary)]"
          />
          {card.archived && !isNew && <Badge tone="orange">已归档</Badge>}
          <LimitWarning limit={TEXT_LIMITS.order} text={card.title} />
          {card.archived && !isNew && !deleted && (
            <BoardButton disabled={saving} onClick={() => void restoreCard()}>
              恢复卡片
            </BoardButton>
          )}
          <BoardButton primary disabled={!canSave} onClick={() => void doSave(true)}>
            保存
          </BoardButton>
        </div>

        {problem && (
          <div className="mx-6 mt-3 flex items-center justify-between rounded-[8px] bg-red-500/10 px-3 py-2 text-[12px] text-red-500">
            <span>{problem}</span>
            <button type="button" onClick={() => setProblem(null)} className="cursor-pointer">
              <X className="h-3.5 w-3.5" />
            </button>
          </div>
        )}

        {/* Body */}
        <div className="flex-1 overflow-y-auto px-6 py-4 flex flex-col gap-4 max-h-[68vh]">
          {/* Fields */}
          <div className="flex flex-col gap-2">
            <div className="grid grid-cols-2 gap-3.5">
              <FieldRow icon={<User className="h-3.5 w-3.5" />} label="客户">
                <NamePicker
                  label="客户"
                  value={card.client}
                  onChange={handleClientChange}
                  names={directory.clients}
                  onDelete={(n) => void deleteClientFromLib(n)}
                />
              </FieldRow>
              <FieldRow icon={<Building2 className="h-3.5 w-3.5" />} label="品牌">
                <NamePicker
                  label="品牌"
                  value={card.brand}
                  onChange={(brand) => setCard((c) => ({ ...c, brand }))}
                  names={directory.brands(card.client)}
                  requiresClient={!card.client.trim()}
                  onDelete={(n) => void deleteBrandFromLib(n)}
                />
              </FieldRow>
            </div>

            <div className="grid grid-cols-2 gap-3.5">
              <FieldRow icon={<Layers className="h-3.5 w-3.5" />} label="阶段">
                <BoardDropdown
                  width={200}
                  trigger={
                    <div
                      className="inline-flex h-[29px] items-center gap-2 rounded-[7px] px-2.5 text-[12.5px]"
                      style={{ background: `${currentStageColor}18` }}
                    >
                      <span
                        className="h-2 w-2 rounded-full"
                        style={{ background: currentStageColor }}
                      />
                      <span className="truncate">{currentStage?.name ?? "选择阶段"}</span>
                      <DisclosureMark />
                    </div>
                  }
                >
                  {(close) => (
                    <PanelList>
                      {boardStages.map((st, idx) => (
                        <PanelRow
                          key={st.id}
                          title={st.name}
                          dot={stageColor(st, idx)}
                          selected={st.id === card.stageID}
                          onClick={() => {
                            setCard((c) => ({ ...c, stageID: st.id }));
                            close();
                          }}
                        />
                      ))}
                    </PanelList>
                  )}
                </BoardDropdown>
              </FieldRow>

              <FieldRow icon={<Flag className="h-3.5 w-3.5" />} label="优先级">
                <div className="flex items-center gap-1 flex-wrap">
                  {PRIORITIES.map((p) => {
                    const selected = card.priority === p.value;
                    return (
                      <button
                        key={p.value}
                        type="button"
                        onClick={() => setCard((c) => ({ ...c, priority: p.value }))}
                        style={{
                          background: selected ? `${p.color}22` : "var(--bg-surface-subtle)",
                          borderColor: selected ? `${p.color}70` : "transparent",
                        }}
                        className="inline-flex h-[27px] items-center gap-1 rounded-full px-2.5 text-[12px] border cursor-pointer transition-all"
                      >
                        {selected ? (
                          <Check className="h-3 w-3" style={{ color: p.color }} strokeWidth={3} />
                        ) : (
                          <Flag className="h-2.5 w-2.5" style={{ color: p.color }} />
                        )}
                        <span className={selected ? "font-semibold" : ""}>{p.label}</span>
                      </button>
                    );
                  })}
                </div>
              </FieldRow>
            </div>

            <FieldRow icon={<Calendar className="h-3.5 w-3.5" />} label="交付日期">
              <div className="flex items-center gap-2">
                <BoardDatePicker
                  value={card.due}
                  onChange={(due) => setCard((c) => ({ ...c, due }))}
                />
                {!currentStage?.done && card.due && <DueBadge date={card.due} />}
                {card.due && (
                  <BoardTooltip content="清除日期">
                    <button
                      type="button"
                      onClick={() => setCard((c) => ({ ...c, due: undefined }))}
                      aria-label="清除日期"
                      className="text-[var(--text-secondary)] hover:text-[var(--text-primary)] cursor-pointer"
                    >
                      <XCircle className="h-4 w-4" />
                    </button>
                  </BoardTooltip>
                )}
              </div>
            </FieldRow>

            <FieldRow icon={<Tag className="h-3.5 w-3.5" />} label="标签">
              <TagPicker
                selection={card.tags}
                onChange={(tags) => setCard((c) => ({ ...c, tags }))}
                names={allTags}
                onDelete={(n) => void deleteTagFromLib(n)}
              />
            </FieldRow>
          </div>

          <div className="h-[1px] bg-[var(--hairline)]" />

          {/* Linked Products / Colorways */}
          <div className="flex flex-col gap-2">
            <div className="flex items-center justify-between gap-2">
              <div className="flex items-center gap-2">
                <Package className="h-4 w-4 text-[var(--text-secondary)]" />
                <span className="text-[13.5px] font-semibold">关联产品 / 配色</span>
                {displayProductLinks.length > 0 && (
                  <Badge tone="blue">{displayProductLinks.length}</Badge>
                )}
              </div>
              <div className="flex items-center gap-2">
                {!deleted && (
                  <BoardButton
                    size="xs"
                    onClick={async () => {
                      if (isNew) {
                        const ok = await doSave(false);
                        if (!ok) return;
                      }
                      setPromoteOpen(true);
                    }}
                  >
                    <Plus className="h-3 w-3" />
                    <span>归入产品库</span>
                  </BoardButton>
                )}
                <ProductPickerDropdown
                  trigger={
                    <BoardButton size="xs">
                      <Link2 className="h-3 w-3" />
                      <span>关联已有产品</span>
                    </BoardButton>
                  }
                  onSelect={(product, variant) => {
                    if (isNew) {
                      setPendingProductLinks((prev) => [
                        ...prev.filter((x) => x.productID !== product.id),
                        { productID: product.id, variantID: variant?.id },
                      ]);
                    } else {
                      void store
                        .linkProductCard(product.id, variant?.id, card.id, false)
                        .then((ok) => {
                          if (ok) {
                            store.showNotice(
                              `已关联「${product.name}${variant ? ` · ${variant.name}` : ""}」`
                            );
                          }
                        });
                    }
                  }}
                />
              </div>
            </div>

            {displayProductLinks.length > 0 && (
              <div className="flex flex-col gap-1.5">
                {displayProductLinks.map(({ product, variant }) => {
                  const cover = variant
                    ? getVariantCoverImage(product, variant.id) ?? getProductCoverImage(product)
                    : getProductCoverImage(product);
                  return (
                    <div
                      key={`${product.id}-${variant?.id ?? "all"}`}
                      className="flex items-center gap-2.5 rounded-[9px] bg-[var(--bg-surface-subtle)] px-2.5 py-1.5 text-[12.5px]"
                    >
                      <ProductThumbnail
                        image={cover}
                        colorHex={variant?.colorHex ?? product.variants[0]?.colorHex}
                        name={product.name}
                        className="w-9 h-7 rounded-[6px]"
                      />
                      <button
                        type="button"
                        onClick={() => {
                          onDismiss();
                          store.openProduct(product.id, variant?.id, "samples");
                        }}
                        className="min-w-0 flex-1 text-left cursor-pointer hover:text-[var(--accent)] transition-colors"
                      >
                        <div className="font-semibold truncate">{product.name}</div>
                        <div className="flex items-center gap-1.5 text-[11px] text-[var(--text-secondary)]">
                          {variant ? (
                            <>
                              <span
                                className="h-2 w-2 rounded-full border border-black/20 shrink-0"
                                style={{ background: variant.colorHex }}
                              />
                              <span>{variant.name}</span>
                              {variant.sku && <span className="font-mono">· {variant.sku}</span>}
                            </>
                          ) : (
                            <span>整系列通用</span>
                          )}
                        </div>
                      </button>
                      <BoardTooltip content="解除关联">
                        <button
                          type="button"
                          onClick={() => {
                            if (isNew) {
                              setPendingProductLinks((prev) =>
                                prev.filter((x) => x.productID !== product.id)
                              );
                            } else {
                              void store.linkProductCard(product.id, undefined, card.id, true);
                            }
                          }}
                          className="p-1 text-[var(--text-secondary)] hover:text-red-500 cursor-pointer"
                        >
                          <XCircle className="h-3.5 w-3.5" />
                        </button>
                      </BoardTooltip>
                    </div>
                  );
                })}
              </div>
            )}
          </div>

          {/* Cross-board Card Links */}
          <CardLinksSection
            sourceID={card.id}
            ids={card.linkedCardIDs}
            onChange={(linkedCardIDs) => setCard((c) => ({ ...c, linkedCardIDs }))}
            onPreview={(c) => setPreviewCard(c)}
          />

          {/* Checklist */}
          <div className="flex flex-col gap-2">
            <div className="flex items-center gap-2">
              <ListChecks className="h-4 w-4 text-[var(--text-secondary)]" />
              <span className="text-[13.5px] font-semibold">跟进清单</span>
              {card.items.length > 0 && (
                <Badge tone="blue">
                  {card.items.filter((i) => i.done).length}/{card.items.length}
                </Badge>
              )}
            </div>

            <SortableList items={card.items} onReorder={(items) => setCard((c) => ({ ...c, items }))}>
              {card.items.map((item) => (
                <SortableRow key={item.id} id={item.id} label={item.title}>
                  <BoardCheckbox
                    checked={item.done}
                    onChange={(done) =>
                      setCard((c) => ({
                        ...c,
                        items: c.items.map((x) => (x.id === item.id ? { ...x, done } : x)),
                      }))
                    }
                  />
                  <input
                    value={item.title}
                    onChange={(e) =>
                      setCard((c) => ({
                        ...c,
                        items: c.items.map((x) =>
                          x.id === item.id ? { ...x, title: e.target.value } : x
                        ),
                      }))
                    }
                    className={`flex-1 min-w-0 bg-transparent text-[13px] outline-none ${
                      item.done ? "line-through text-[var(--text-secondary)]" : ""
                    }`}
                  />
                  <LimitWarning limit={TEXT_LIMITS.item} text={item.title} />
                  <BoardTooltip content="删除事项">
                    <button
                      type="button"
                      onClick={() =>
                        setCard((c) => ({ ...c, items: c.items.filter((x) => x.id !== item.id) }))
                      }
                      aria-label="删除事项"
                      className="text-[var(--text-secondary)] hover:text-red-500 cursor-pointer"
                    >
                      <MinusCircle className="h-4 w-4" />
                    </button>
                  </BoardTooltip>
                </SortableRow>
              ))}
            </SortableList>

            <div className="flex items-center gap-2 rounded-[9px] bg-[var(--bg-surface-subtle)] px-3 h-[36px]">
              <Plus className="h-3.5 w-3.5 text-[var(--text-secondary)] shrink-0" />
              <input
                value={nextItem}
                onChange={(e) => setNextItem(e.target.value)}
                onKeyDown={(e) => {
                  if (e.key === "Enter" && !e.nativeEvent.isComposing) {
                    e.preventDefault();
                    addItem();
                  }
                }}
                placeholder="新增事项"
                className="flex-1 min-w-0 bg-transparent text-[13px] outline-none placeholder:text-[var(--text-tertiary)]"
              />
              <LimitWarning limit={TEXT_LIMITS.item} text={nextItem} />
              <button
                type="button"
                disabled={!nextItem.trim() || exceedsLimit(TEXT_LIMITS.item, nextItem)}
                onClick={addItem}
                className="text-[12.5px] font-medium text-[var(--accent)] disabled:opacity-40 cursor-pointer"
              >
                添加
              </button>
            </div>
          </div>

          {/* Local Files / Project Folder */}
          <div className="flex flex-col gap-2">
            <div className="flex items-center gap-2">
              <Paperclip className="h-4 w-4 text-[var(--text-secondary)]" />
              <span className="text-[13.5px] font-semibold">本地文件</span>
              <span className="text-[11.5px] text-[var(--text-secondary)]">仅存本地链接</span>
            </div>

            <div className="flex items-center justify-between rounded-[9px] border border-dashed border-[var(--hairline-strong)] px-3 h-[42px] text-[12.5px]">
              <div className="flex items-center gap-2 text-[var(--text-secondary)]">
                <Folder className="h-4 w-4" />
                <span>
                  {store.desktopInfo.isDesktop
                    ? "选择文件或项目文件夹以建立本地链接"
                    : "本地文件链接仅支持桌面端添加与打开"}
                </span>
              </div>
              {store.desktopInfo.isDesktop && (
                <div className="flex items-center gap-3">
                  <button
                    type="button"
                    onClick={() => void pickFiles(false)}
                    className="text-[var(--accent)] font-medium hover:underline cursor-pointer"
                  >
                    选择文件…
                  </button>
                  <button
                    type="button"
                    onClick={() => void pickFiles(true)}
                    className="text-[var(--accent)] font-medium hover:underline cursor-pointer"
                  >
                    选择文件夹…
                  </button>
                </div>
              )}
            </div>

            {card.files.map((file) => (
              <div
                key={file.id}
                className="flex items-center gap-2 rounded-[8px] bg-[var(--bg-surface-subtle)] px-3 py-1.5 text-[12.5px]"
              >
                {file.directory ? (
                  <Folder className="h-3.5 w-3.5 text-[var(--text-secondary)] shrink-0" />
                ) : (
                  <FileText className="h-3.5 w-3.5 text-[var(--text-secondary)] shrink-0" />
                )}
                <span className="truncate flex-1" title={file.path}>
                  {file.name}
                </span>
                {file.directory && (
                  <button
                    type="button"
                    onClick={() =>
                      setCard((c) => ({
                        ...c,
                        files: c.files.map((f) => ({
                          ...f,
                          project: f.id === file.id && !file.project,
                        })),
                      }))
                    }
                    className={`text-[11.5px] px-2 py-0.5 rounded-[6px] cursor-pointer ${
                      file.project
                        ? "bg-[var(--accent-soft)] text-[var(--accent)] font-medium"
                        : "text-[var(--text-secondary)] hover:bg-[var(--bg-surface-hover)]"
                    }`}
                  >
                    {file.project ? "✓ 项目文件夹" : "设为项目文件夹"}
                  </button>
                )}
                <BoardTooltip content="预览">
                  <button
                    type="button"
                    onClick={() => desktopAPI.previewPath(file.path).catch((e) => setProblem(e.message))}
                    aria-label="预览"
                    className="p-1 text-[var(--text-secondary)] hover:text-[var(--text-primary)] cursor-pointer"
                  >
                    <Eye className="h-3.5 w-3.5" />
                  </button>
                </BoardTooltip>
                <BoardTooltip content="在访达中显示">
                  <button
                    type="button"
                    onClick={() => desktopAPI.revealPath(file.path).catch((e) => setProblem(e.message))}
                    aria-label="在访达中显示"
                    className="p-1 text-[var(--text-secondary)] hover:text-[var(--text-primary)] cursor-pointer"
                  >
                    <FolderOpen className="h-3.5 w-3.5" />
                  </button>
                </BoardTooltip>
                <button
                  type="button"
                  onClick={() => desktopAPI.openPath(file.path).catch((e) => setProblem(e.message))}
                  className="text-[12px] text-[var(--accent)] hover:underline cursor-pointer"
                >
                  打开
                </button>
                <BoardTooltip content="移除链接">
                  <button
                    type="button"
                    onClick={() =>
                      setCard((c) => ({ ...c, files: c.files.filter((f) => f.id !== file.id) }))
                    }
                    aria-label="移除链接"
                    className="p-1 text-[var(--text-secondary)] hover:text-red-500 cursor-pointer"
                  >
                    <XCircle className="h-3.5 w-3.5" />
                  </button>
                </BoardTooltip>
              </div>
            ))}
          </div>

          {/* Notes */}
          <div className="flex flex-col gap-2">
            <div className="flex items-center gap-2">
              <AlignLeft className="h-4 w-4 text-[var(--text-secondary)]" />
              <span className="text-[13.5px] font-semibold">备注</span>
            </div>
            <textarea
              value={card.notes}
              onChange={(e) => setCard((c) => ({ ...c, notes: e.target.value }))}
              placeholder="补充说明…"
              rows={4}
              className="w-full rounded-[12px] bg-[var(--bg-surface-subtle)] p-3 text-[13.5px] leading-relaxed outline-none border border-[var(--hairline)] focus:border-[var(--accent)]/55 focus:bg-transparent transition-colors resize-none"
            />
          </div>
        </div>
      </BoardDialog>

      {previewCard && (
        <CardPreviewModal
          card={store.data.cards.find((c) => c.id === previewCard.id) ?? previewCard}
          onClose={() => setPreviewCard(null)}
          onGoToCard={(target) => {
            setPreviewCard(null);
            store.openCard(target);
          }}
        />
      )}

      {promoteOpen && (
        <PromoteIntoProductModal
          source={{ kind: "card", card: store.data.cards.find((c) => c.id === card.id) ?? card }}
          onClose={() => setPromoteOpen(false)}
        />
      )}
    </>
  );
}

function FieldRow({
  icon,
  label,
  children,
}: {
  icon: React.ReactNode;
  label: string;
  children: React.ReactNode;
}) {
  return (
    <div className="flex items-center gap-2 min-h-[34px]">
      <div className="flex items-center gap-1.5 w-[78px] shrink-0 text-[12.5px] text-[var(--text-secondary)]">
        {icon}
        <span>{label}</span>
      </div>
      <div className="flex-1 min-w-0">{children}</div>
    </div>
  );
}

function CardLinksSection({
  sourceID,
  ids,
  onChange,
  onPreview,
}: {
  sourceID: string;
  ids: string[];
  onChange: (next: string[]) => void;
  onPreview: (card: Card) => void;
}) {
  const store = useStore();
  const [query, setQuery] = useState("");
  const [scope, setScope] = useState<"all" | "active" | "archived">("all");
  const [boardFilter, setBoardFilter] = useState("");

  const boardNames = useMemo(
    () => new Map(store.data.boards.map((b) => [b.id, b.name])),
    [store.data.boards]
  );

  const stageInfo = useMemo(() => {
    const map = new Map<string, { name: string; color: string }>();
    const grouped = new Map<string, typeof store.data.stages>();
    for (const s of store.data.stages) {
      const arr = grouped.get(s.boardID) ?? [];
      arr.push(s);
      grouped.set(s.boardID, arr);
    }
    for (const arr of grouped.values()) {
      arr
        .slice()
        .sort((a, b) => a.order - b.order)
        .forEach((st, idx) => map.set(st.id, { name: st.name, color: stageColor(st, idx) }));
    }
    return map;
  }, [store.data.stages]);

  const candidates = useMemo(
    () => store.data.cards.filter((c) => c.id !== sourceID),
    [store.data.cards, sourceID]
  );

  const linkedSet = useMemo(() => new Set(ids), [ids]);
  const linkedCards = useMemo(
    () => candidates.filter((c) => linkedSet.has(c.id)),
    [candidates, linkedSet]
  );

  const filteredCandidates = useMemo(() => {
    return candidates
      .filter((c) => (scope === "all" ? true : scope === "active" ? !c.archived : c.archived))
      .filter((c) => (!boardFilter || c.boardID === boardFilter) && cardMatchesQuery(c, query))
      .sort((a, b) => {
        if (a.archived !== b.archived) return a.archived ? 1 : -1;
        return new Date(b.updated).getTime() - new Date(a.updated).getTime();
      });
  }, [candidates, scope, boardFilter, query]);

  const toggle = (id: string) => {
    onChange(ids.includes(id) ? ids.filter((x) => x !== id) : [...ids, id]);
  };

  return (
    <div className="flex flex-col gap-2">
      <div className="flex items-center gap-2">
        <Link2 className="h-4 w-4 text-[var(--text-secondary)]" />
        <span className="text-[13.5px] font-semibold">关联卡片</span>
        {linkedCards.length > 0 && <Badge tone="blue">{linkedCards.length}</Badge>}
        <div className="flex-1" />
        <BoardDropdown
          width={380}
          align="right"
          trigger={
            <div className="inline-flex h-[28px] items-center gap-1 rounded-[7px] bg-[var(--bg-surface-subtle)] px-2.5 text-[12.5px] font-medium">
              <Plus className="h-3 w-3" />
              <span>选择卡片</span>
            </div>
          }
        >
          {(close) => (
            <Command
              shouldFilter={false}
              loop
              label="关联卡片"
              className="flex flex-col gap-2 p-1"
              onKeyDownCapture={(e) => {
                if ((e.target as Element).closest("select,button") && !e.metaKey && !e.ctrlKey) e.stopPropagation();
              }}
            >
              <div className="flex items-center gap-1.5 rounded-[8px] bg-[var(--bg-surface-subtle)] px-2.5 py-2">
                <Search className="h-3.5 w-3.5 text-[var(--text-secondary)]" />
                <Command.Input
                  autoFocus
                  value={query}
                  onValueChange={setQuery}
                  placeholder="搜索卡片、客户、品牌或备注（含归档）"
                  className="w-full bg-transparent text-[12.5px] outline-none"
                />
                {query && (
                  <button type="button" onClick={() => setQuery("")} className="cursor-pointer">
                    <XCircle className="h-3.5 w-3.5 text-[var(--text-secondary)]" />
                  </button>
                )}
              </div>

              <div className="flex items-center gap-1.5 flex-wrap">
                <select
                  value={boardFilter}
                  onChange={(e) => setBoardFilter(e.target.value)}
                  className="h-[26px] rounded-[7px] bg-[var(--bg-surface-subtle)] px-2 text-[12px] outline-none"
                >
                  <option value="">全部看板</option>
                  {store.data.boards.map((b) => (
                    <option key={b.id} value={b.id}>
                      {b.name}
                    </option>
                  ))}
                </select>
                {(
                  [
                    ["all", "全部"],
                    ["active", "进行中"],
                    ["archived", "已归档"],
                  ] as const
                ).map(([k, lbl]) => (
                  <button
                    key={k}
                    type="button"
                    onClick={() => setScope(k)}
                    className={`rounded-full px-2.5 py-0.5 text-[11.5px] cursor-pointer ${
                      scope === k
                        ? "bg-[var(--accent-soft)] text-[var(--accent)] font-semibold"
                        : "bg-[var(--bg-surface-subtle)] text-[var(--text-secondary)]"
                    }`}
                  >
                    {lbl}
                  </button>
                ))}
                <span className="ml-auto text-[11px] text-[var(--text-tertiary)]">
                  {filteredCandidates.length} 张
                </span>
              </div>

              <Command.List className="max-h-[210px] overflow-y-auto flex flex-col gap-1">
                {filteredCandidates.length === 0 ? (
                  <div className="py-8 text-center text-[12px] text-[var(--text-secondary)]">
                    {query.trim() ? "暂无匹配卡片" : "暂无可关联的卡片"}
                  </div>
                ) : (
                  filteredCandidates.map((cand) => {
                    const st = stageInfo.get(cand.stageID);
                    const sel = linkedSet.has(cand.id);
                    const meta = [
                      boardNames.get(cand.boardID) ?? "",
                      cand.client,
                      cand.brand,
                      cand.due ? formatShortDate(cand.due) : "",
                    ]
                      .filter((v) => v.trim())
                      .join(" · ");
                    return (
                      <Command.Item
                        key={cand.id}
                        value={cand.id}
                        onSelect={() => toggle(cand.id)}
                        className={`flex items-center gap-2.5 data-[selected=true]:bg-[var(--accent-soft)] data-[selected=true]:ring-1 data-[selected=true]:ring-inset data-[selected=true]:ring-[var(--accent)]/40 rounded-[8px] px-2.5 py-2 text-left border cursor-pointer transition-colors ${
                          sel
                            ? "bg-[var(--accent-soft)] border-[var(--accent)]/30"
                            : "border-transparent hover:bg-[var(--bg-surface-hover)]"
                        }`}
                      >
                        {sel ? (
                          <CheckCircle2 className="h-4 w-4 text-[var(--accent)] shrink-0" />
                        ) : (
                          <Circle className="h-4 w-4 text-[var(--text-tertiary)] shrink-0" />
                        )}
                        <div className="flex-1 min-w-0">
                          <div className="flex items-center gap-1.5">
                            <span className="truncate text-[12.5px] font-medium flex-1">
                              {cand.title}
                            </span>
                            {st && (
                              <span
                                className="inline-flex items-center gap-1 rounded-full px-1.5 py-[1px] text-[10.5px] font-medium shrink-0"
                                style={{ color: st.color, background: `${st.color}1c` }}
                              >
                                <span
                                  className="h-1.5 w-1.5 rounded-full"
                                  style={{ background: st.color }}
                                />
                                {st.name}
                              </span>
                            )}
                            {cand.archived && <Badge tone="secondary">已归档</Badge>}
                          </div>
                          {meta && (
                            <div className="truncate text-[11px] text-[var(--text-secondary)] mt-0.5">
                              {meta}
                            </div>
                          )}
                        </div>
                      </Command.Item>
                    );
                  })
                )}
              </Command.List>

              <div className="h-[1px] bg-[var(--hairline)]" />
              <div className="flex items-center justify-between px-1">
                {ids.length > 0 ? (
                  <div className="flex items-center gap-2 text-[12px] text-[var(--text-secondary)]">
                    <span>已选 {ids.length} 张</span>
                    <button
                      type="button"
                      onClick={() => onChange([])}
                      className="hover:text-[var(--text-primary)] cursor-pointer"
                    >
                      清除选择
                    </button>
                  </div>
                ) : (
                  <span className="text-[11.5px] text-[var(--text-tertiary)]">
                    {query.trim() || boardFilter || scope !== "all"
                      ? `匹配 ${filteredCandidates.length} / 共 ${candidates.length} 张`
                      : `共 ${candidates.length} 张卡片`}
                  </span>
                )}
                <BoardButton primary size="xs" onClick={close}>
                  完成
                </BoardButton>
              </div>
            </Command>
          )}
        </BoardDropdown>
      </div>

      {linkedCards.length > 0 && (
        <div className="flex flex-col gap-1.5">
          {linkedCards.map((cand) => {
            const st = stageInfo.get(cand.stageID);
            const bName = boardNames.get(cand.boardID);
            const meta = [cand.client, cand.brand, cand.due ? formatShortDate(cand.due) : ""]
              .filter((v) => v.trim())
              .join(" · ");
            return (
              <div
                key={cand.id}
                className="group flex items-center gap-2 rounded-[9px] bg-[var(--bg-surface-subtle)] px-3 py-2 hover:bg-[var(--bg-surface-hover)] transition-colors"
              >
                <button
                  type="button"
                  onClick={() => onPreview(cand)}
                  className="flex-1 min-w-0 text-left cursor-pointer"
                >
                  <div className="flex items-center gap-1.5 flex-wrap">
                    <span className="text-[13px] font-medium truncate">{cand.title}</span>
                    {bName && <Badge tone="blue">{bName}</Badge>}
                    {st && (
                      <span
                        className="inline-flex items-center gap-1 rounded-full px-1.5 py-[1px] text-[10.5px] font-medium"
                        style={{ color: st.color, background: `${st.color}1c` }}
                      >
                        <span className="h-1.5 w-1.5 rounded-full" style={{ background: st.color }} />
                        {st.name}
                      </span>
                    )}
                    {cand.archived && <Badge tone="secondary">已归档</Badge>}
                  </div>
                  {meta && (
                    <div className="text-[11.5px] text-[var(--text-secondary)] truncate mt-0.5">
                      {meta}
                    </div>
                  )}
                </button>
                <BoardTooltip content="取消关联">
                  <button
                    type="button"
                    onClick={() => toggle(cand.id)}
                    aria-label="取消关联"
                    className="h-6 w-6 flex items-center justify-center rounded-full text-[var(--text-secondary)] opacity-60 group-hover:opacity-100 hover:bg-black/10 dark:hover:bg-white/10 cursor-pointer"
                  >
                    <X className="h-3 w-3" />
                  </button>
                </BoardTooltip>
              </div>
            );
          })}
        </div>
      )}
    </div>
  );
}

function CardPreviewModal({
  card,
  onClose,
  onGoToCard,
}: {
  card: Card;
  onClose: () => void;
  onGoToCard: (c: Card) => void;
}) {
  const store = useStore();
  const stage = store.data.stages.find((s) => s.id === card.stageID)?.name ?? "—";
  return (
    <BoardDialog onClose={onClose} widthClass="w-[500px]">
      <div className="flex items-center justify-between px-5 py-3.5 border-b border-[var(--hairline)]">
        <span className="text-[14.5px] font-semibold">卡片详情</span>
        <div className="flex items-center gap-2">
          <BoardButton size="sm" onClick={() => onGoToCard(card)}>
            前往卡片
          </BoardButton>
          <BoardButton primary size="sm" onClick={onClose}>
            完成
          </BoardButton>
        </div>
      </div>
      <div className="p-5 overflow-y-auto max-h-[60vh] flex flex-col gap-3 selectable text-[13px]">
        <h3 className="text-[18px] font-bold">{card.title}</h3>
        <div className="grid grid-cols-[80px_1fr] gap-y-1.5 text-[12.5px]">
          <span className="text-[var(--text-secondary)]">客户</span>
          <span>{card.client || "—"}</span>
          <span className="text-[var(--text-secondary)]">品牌</span>
          <span>{card.brand || "—"}</span>
          <span className="text-[var(--text-secondary)]">阶段</span>
          <span>
            {stage} · {card.archived ? "已归档" : "未归档"}
          </span>
          <span className="text-[var(--text-secondary)]">交付日期</span>
          <span>{card.due ? formatShortDate(card.due) : "—"}</span>
          <span className="text-[var(--text-secondary)]">优先级</span>
          <span>{PRIORITIES.find((p) => p.value === card.priority)?.label ?? "普通"}</span>
          <span className="text-[var(--text-secondary)]">标签</span>
          <span>{card.tags.length > 0 ? card.tags.join("、") : "—"}</span>
        </div>
        <div className="h-[1px] bg-[var(--hairline)]" />
        <div>
          <div className="font-semibold mb-1">备注</div>
          <div className="text-[var(--text-secondary)] whitespace-pre-wrap">
            {card.notes || "暂无备注"}
          </div>
        </div>
        <div>
          <div className="font-semibold mb-1">跟进事项</div>
          {card.items.length === 0 ? (
            <div className="text-[var(--text-secondary)]">暂无跟进事项</div>
          ) : (
            <div className="flex flex-col gap-1">
              {card.items.map((it) => (
                <div key={it.id} className="flex items-center gap-2">
                  {it.done ? (
                    <CheckCircle2 className="h-3.5 w-3.5 text-emerald-500" />
                  ) : (
                    <Circle className="h-3.5 w-3.5 text-[var(--text-secondary)]" />
                  )}
                  <span className={it.done ? "line-through text-[var(--text-secondary)]" : ""}>
                    {it.title}
                  </span>
                </div>
              ))}
            </div>
          )}
        </div>
        <div>
          <div className="font-semibold mb-1">本地文件与项目文件夹</div>
          {card.files.length === 0 ? (
            <div className="text-[var(--text-secondary)]">暂无本地文件</div>
          ) : (
            <div className="flex flex-col gap-1">
              {card.files.map((f) => (
                <button
                  key={f.id}
                  type="button"
                  onClick={() => desktopAPI.openPath(f.path).catch((e) => store.setError(e.message))}
                  className="inline-flex items-center gap-1.5 text-left text-[var(--accent)] hover:underline cursor-pointer"
                >
                  {f.directory ? <Folder className="h-3.5 w-3.5" /> : <FileText className="h-3.5 w-3.5" />}
                  <span>{(f.project ? "项目文件夹 · " : "") + f.name}</span>
                </button>
              ))}
            </div>
          )}
        </div>
      </div>
    </BoardDialog>
  );
}
