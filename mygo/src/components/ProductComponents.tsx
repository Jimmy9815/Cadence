import React, { useMemo, useState } from "react";
import { createPortal } from "react-dom";
import { Command } from "cmdk";
import {
  ChevronLeft,
  ChevronRight,
  ExternalLink,
  Eye,
  FileText,
  Folder,
  FolderOpen,
  GitMerge,
  Image as ImageIcon,
  Layers,
  Package,
  Palette,
  Plus,
  Search,
  Star,
  X,
  XCircle,
} from "lucide-react";
import {
  desktopAPI,
  type Attachment,
  type Card,
  type OrderItem,
  type Product,
  type ProductImage,
  type ProductStatus,
  type ProductVariant,
  type ProductionOrder,
} from "../api/client";
import { useStore } from "../state/store";
import { BoardDialog } from "./BoardDialog";
import { BoardDropdown, DisclosureMark, PanelList, PanelRow } from "./BoardDropdown";
import { BoardTooltip } from "./BoardTooltip";
import { Badge, BoardButton, DialogInput } from "./Controls";
import { NamePicker } from "./NamePicker";
import { TagPicker } from "./TagPicker";
import { ClientBrandDirectory, newUUID } from "../utils/format";
import {
  COLOR_SWATCH_PRESETS,
  PRODUCT_STATUSES,
  getProductCoverImage,
  getVariantCoverImage,
  newEmptyProduct,
  newEmptyProductVariant,
  productStatusInfo,
  useProductImageURL,
} from "../utils/productHelpers";
import { acquireDialogDepth, releaseDialogDepth, useOverlayEscape } from "../utils/overlayStack";

// ============================================================================
// 1. Product Thumbnail (Zero-flash thumb + optional lazy HD upgrade)
// ============================================================================

export function ProductThumbnail({
  image,
  colorHex,
  name,
  preferFull = false,
  className = "w-10 h-10 rounded-[8px]",
}: {
  image?: ProductImage;
  colorHex?: string;
  name?: string;
  preferFull?: boolean;
  className?: string;
}) {
  const src = useProductImageURL(image, preferFull);
  if (src) {
    return (
      <img
        src={src}
        alt={name || image?.caption || "产品图片"}
        className={`object-cover bg-[var(--bg-surface-subtle)] border border-[var(--hairline)] shrink-0 ${className}`}
      />
    );
  }
  return (
    <div
      className={`flex items-center justify-center border border-[var(--hairline)] shrink-0 overflow-hidden relative ${className}`}
      style={{
        background: colorHex
          ? `linear-gradient(135deg, ${colorHex}26, ${colorHex}0e)`
          : "var(--bg-surface-subtle)",
      }}
    >
      <Package
        className="h-4 w-4 opacity-55"
        style={{ color: colorHex || "var(--text-secondary)" }}
      />
    </div>
  );
}

// ============================================================================
// 2. Fullscreen Image Lightbox
// ============================================================================

export function ProductImageLightbox({
  product,
  images,
  initialIndex,
  onClose,
  onSetCover,
}: {
  product: Product;
  images: ProductImage[];
  initialIndex: number;
  onClose: () => void;
  onSetCover?: (img: ProductImage) => void;
}) {
  const [index, setIndex] = useState(
    Math.max(0, Math.min(initialIndex, Math.max(0, images.length - 1)))
  );
  const [depth, setDepth] = useState(0);

  React.useLayoutEffect(() => {
    const layer = acquireDialogDepth();
    setDepth(layer.depth);
    return () => releaseDialogDepth(layer.id);
  }, []);

  useOverlayEscape(true, onClose);

  React.useEffect(() => {
    const onKey = (e: KeyboardEvent) => {
      if (images.length <= 1) return;
      if (e.key === "ArrowLeft") {
        e.preventDefault();
        setIndex((i) => (i - 1 + images.length) % images.length);
      } else if (e.key === "ArrowRight") {
        e.preventDefault();
        setIndex((i) => (i + 1) % images.length);
      }
    };
    window.addEventListener("keydown", onKey);
    return () => window.removeEventListener("keydown", onKey);
  }, [images.length]);

  const current = images[index];
  const fullSrc = useProductImageURL(current, true);
  const ownerVariant = current?.variantID
    ? product.variants.find((v) => v.id === current.variantID)
    : undefined;

  if (!current) return null;

  return createPortal(
    <div
      style={{ zIndex: 120 + depth * 10 }}
      className="fixed inset-0 flex items-center justify-center bg-black/75 backdrop-blur-sm p-6"
      onMouseDown={onClose}
    >
      <div
        role="dialog"
        aria-modal="true"
        aria-label="产品图片大图预览"
        onMouseDown={(e) => e.stopPropagation()}
        style={{ boxShadow: "var(--shadow-dialog)" }}
        className="w-[880px] max-w-[94vw] max-h-[90vh] rounded-[14px] overflow-hidden bg-[var(--bg-panel)] border border-[var(--hairline-strong)] flex flex-col"
      >
        <div className="px-4 py-3 border-b border-[var(--hairline)] flex items-center justify-between gap-3">
          <div className="flex items-center gap-2 min-w-0">
            <span className="font-semibold text-[13.5px] truncate">{product.name}</span>
            {ownerVariant ? (
              <span className="inline-flex items-center gap-1.5 rounded-full bg-[var(--bg-surface-subtle)] px-2 py-0.5 text-[11.5px] shrink-0">
                <span
                  className="h-2.5 w-2.5 rounded-full border border-black/20"
                  style={{ background: ownerVariant.colorHex }}
                />
                <span>{ownerVariant.name}</span>
              </span>
            ) : (
              <Badge tone="secondary">系列总图</Badge>
            )}
          </div>
          <div className="flex items-center gap-2 shrink-0">
            {onSetCover && !current.isCover && (
              <BoardButton size="xs" onClick={() => onSetCover(current)}>
                <Star className="h-3 w-3" />
                <span>设为封面</span>
              </BoardButton>
            )}
            <button
              type="button"
              onClick={onClose}
              aria-label="关闭预览"
              className="h-7 w-7 flex items-center justify-center rounded-[7px] text-[var(--text-secondary)] hover:bg-[var(--bg-surface-hover)] cursor-pointer"
            >
              <X className="h-4 w-4" />
            </button>
          </div>
        </div>

        <div className="relative flex-1 min-h-[340px] max-h-[72vh] bg-black/90 flex items-center justify-center overflow-hidden">
          {fullSrc ? (
            <img
              src={fullSrc}
              alt={current.caption || current.fileName}
              className="max-h-[72vh] max-w-full object-contain select-none"
            />
          ) : (
            <div className="text-[12.5px] text-white/60">加载图片中…</div>
          )}
          {images.length > 1 && (
            <>
              <button
                type="button"
                aria-label="上一张"
                onClick={() => setIndex((i) => (i - 1 + images.length) % images.length)}
                className="absolute left-3 top-1/2 -translate-y-1/2 h-9 w-9 rounded-full bg-black/55 hover:bg-black/75 text-white flex items-center justify-center cursor-pointer transition-colors"
              >
                <ChevronLeft className="h-5 w-5" />
              </button>
              <button
                type="button"
                aria-label="下一张"
                onClick={() => setIndex((i) => (i + 1) % images.length)}
                className="absolute right-3 top-1/2 -translate-y-1/2 h-9 w-9 rounded-full bg-black/55 hover:bg-black/75 text-white flex items-center justify-center cursor-pointer transition-colors"
              >
                <ChevronRight className="h-5 w-5" />
              </button>
            </>
          )}
        </div>

        <div className="px-4 py-2.5 border-t border-[var(--hairline)] flex items-center justify-between text-[12px] text-[var(--text-secondary)]">
          <span className="truncate">{current.caption || current.fileName || "未添加说明"}</span>
          <span className="tabular-nums shrink-0">
            {index + 1} / {images.length}
          </span>
        </div>
      </div>
    </div>,
    document.body
  );
}

// ============================================================================
// 3. Quick Colorway Preview Modal (Triggered from Order Row / Board Card)
// ============================================================================

export function ProductQuickPreviewModal({
  product,
  variant,
  onClose,
}: {
  product: Product;
  variant?: ProductVariant;
  onClose: () => void;
}) {
  const store = useStore();
  const cover = variant
    ? getVariantCoverImage(product, variant.id) ?? getProductCoverImage(product)
    : getProductCoverImage(product);
  const fullSrc = useProductImageURL(cover, true);
  const vStatus = variant ? productStatusInfo(variant.status) : null;

  return (
    <BoardDialog onClose={onClose} widthClass="w-[520px]">
      <div className="flex flex-col overflow-hidden">
        <div className="relative aspect-[16/10] bg-[var(--bg-surface-subtle)] flex items-center justify-center overflow-hidden border-b border-[var(--hairline)]">
          {fullSrc ? (
            <img
              src={fullSrc}
              alt={product.name}
              className="w-full h-full object-contain bg-black/5 dark:bg-black/30"
            />
          ) : (
            <div className="flex flex-col items-center gap-2 text-[var(--text-tertiary)]">
              <ImageIcon className="h-8 w-8 opacity-50" />
              <span className="text-[12px]">暂未上传该配色实拍图</span>
            </div>
          )}
          <button
            type="button"
            onClick={onClose}
            aria-label="关闭"
            className="absolute top-3 right-3 h-7 w-7 rounded-full bg-black/55 hover:bg-black/75 text-white flex items-center justify-center cursor-pointer"
          >
            <X className="h-4 w-4" />
          </button>
        </div>

        <div className="p-5 flex flex-col gap-3.5 text-[12.5px]">
          <div className="flex items-start justify-between gap-3">
            <div className="min-w-0">
              <div className="flex items-center gap-2 flex-wrap">
                <h3 className="text-[16px] font-bold truncate">{product.name}</h3>
                {variant && (
                  <span className="inline-flex items-center gap-1.5 rounded-full border border-[var(--hairline-strong)] bg-[var(--bg-surface-subtle)] px-2 py-0.5 text-[11.5px] font-medium">
                    <span
                      className="h-2.5 w-2.5 rounded-full border border-black/20"
                      style={{ background: variant.colorHex }}
                    />
                    <span>{variant.name}</span>
                  </span>
                )}
                {vStatus && <Badge tone={vStatus.tone}>{vStatus.label}</Badge>}
              </div>
              <div className="mt-1 text-[12px] text-[var(--text-secondary)] flex items-center gap-1.5 flex-wrap">
                {variant?.sku && <span className="font-mono">{variant.sku}</span>}
                {variant?.colorCode && <span>· {variant.colorCode}</span>}
                {product.client && <span>· {product.client}</span>}
                {product.brand && <span>/ {product.brand}</span>}
              </div>
            </div>
            <BoardButton
              primary
              size="sm"
              onClick={() => {
                onClose();
                store.openProduct(product.id, variant?.id, "overview");
              }}
            >
              <ExternalLink className="h-3.5 w-3.5" />
              <span>完整档案</span>
            </BoardButton>
          </div>

          {variant?.notes && (
            <div className="rounded-[9px] bg-[var(--bg-surface-subtle)] px-3 py-2.5 border border-[var(--hairline)]">
              <div className="text-[11px] font-medium text-[var(--text-secondary)] mb-0.5">
                配色专属工艺 / 色差备注
              </div>
              <div className="leading-relaxed whitespace-pre-wrap">{variant.notes}</div>
            </div>
          )}

          {(product.material || product.packingInfo || product.notes) && (
            <div className="rounded-[9px] bg-[var(--bg-surface-subtle)] px-3 py-2.5 border border-[var(--hairline)] space-y-1.5">
              <div className="text-[11px] font-medium text-[var(--text-secondary)]">
                系列共用工艺与包装
              </div>
              {product.material && (
                <div>
                  <span className="text-[var(--text-secondary)]">材质工艺：</span>
                  <span>{product.material}</span>
                </div>
              )}
              {product.packingInfo && (
                <div>
                  <span className="text-[var(--text-secondary)]">包装规范：</span>
                  <span>{product.packingInfo}</span>
                </div>
              )}
              {product.notes && (
                <div className="text-[var(--text-secondary)] whitespace-pre-wrap">
                  {product.notes}
                </div>
              )}
            </div>
          )}
        </div>
      </div>
    </BoardDialog>
  );
}

// ============================================================================
// 4. Product Series Create/Edit Dialog (SPU)
// ============================================================================

export function ProductSeriesModal({
  original,
  preset,
  title,
  onSaved,
  onClose,
}: {
  original: Product | null;
  preset?: Partial<Product> & {
    firstColorName?: string;
    firstColorHex?: string;
    firstSKU?: string;
    firstStatus?: ProductStatus;
  };
  title?: string;
  onSaved?: (saved: Product) => void | Promise<void>;
  onClose: () => void;
}) {
  const store = useStore();
  const isNew = original === null;
  const [initial] = useState<Product>(() =>
    original ? structuredClone(original) : newEmptyProduct(preset)
  );
  const [draft, setDraft] = useState<Product>(() => structuredClone(initial));
  const [firstColorName, setFirstColorName] = useState(preset?.firstColorName ?? "标准款");
  const [firstColorHex, setFirstColorHex] = useState(preset?.firstColorHex ?? "#1f2937");
  const [firstSKU, setFirstSKU] = useState(preset?.firstSKU ?? "");
  const [firstStatus, setFirstStatus] = useState<ProductStatus>(preset?.firstStatus ?? "developing");
  const [saving, setSaving] = useState(false);

  const directory = useMemo(() => {
    const virtualCards = (store.data.products ?? []).map((p) => ({
      ...({} as Card),
      client: p.client,
      brand: p.brand,
    }));
    return new ClientBrandDirectory([...store.data.cards, ...virtualCards], store.data.orders);
  }, [store.data.cards, store.data.orders, store.data.products]);

  const allTags = useMemo(
    () => [
      ...store.data.cards.flatMap((c) => c.tags),
      ...(store.data.products ?? []).flatMap((p) => p.tags),
    ],
    [store.data.cards, store.data.products]
  );

  const allCategories = useMemo(() => {
    const set = new Set<string>();
    for (const p of store.data.products ?? []) {
      if (p.category.trim()) set.add(p.category.trim());
    }
    return Array.from(set).sort((a, b) => a.localeCompare(b, "zh-CN"));
  }, [store.data.products]);

  const changed =
    JSON.stringify(draft) !== JSON.stringify(initial) ||
    (isNew && (firstColorName !== (preset?.firstColorName ?? "标准款") || firstSKU.trim() !== ""));
  const valid = draft.name.trim() !== "" && !saving;

  const handleClientChange = (nextClient: string) => {
    setDraft((p) => {
      if (p.client === nextClient) return p;
      const keepBrand = nextClient.trim() !== "" && directory.brands(nextClient).includes(p.brand.trim());
      return { ...p, client: nextClient, brand: keepBrand ? p.brand : "" };
    });
  };

  const pickFiles = async (directories: boolean) => {
    try {
      const picked = await desktopAPI.pickAttachments(directories);
      if (!picked.length) return;
      setDraft((p) => {
        const existing = new Set(p.files.map((f) => f.path));
        const added: Attachment[] = picked
          .filter((x) => !existing.has(x.path))
          .map((x) => ({
            id: x.id,
            name: x.name,
            path: x.path,
            bookmark: btoa(unescape(encodeURIComponent(x.path))),
            directory: x.directory,
            project: x.directory && !p.files.some((f) => f.project),
            created: x.created,
          }));
        return { ...p, files: [...p.files, ...added] };
      });
    } catch (e) {
      store.setError(e instanceof Error ? e.message : String(e));
    }
  };

  const save = async () => {
    if (!valid) return;
    setSaving(true);
    try {
      const payload: Product = {
        ...draft,
        name: draft.name.trim(),
        modelPrefix: draft.modelPrefix.trim(),
        client: draft.client.trim(),
        brand: draft.brand.trim(),
        category: draft.category.trim(),
        unit: draft.unit.trim() || "PCS",
      };
      if (isNew && payload.variants.length === 0) {
        const v = newEmptyProductVariant(payload.id, {
          name: firstColorName.trim() || "标准款",
          colorHex: firstColorHex,
          sku: firstSKU.trim() || payload.modelPrefix,
          status: firstStatus,
        });
        payload.variants = [v];
      }
      const saved = await store.saveProduct(payload, isNew);
      if (saved) {
        await onSaved?.(saved);
        store.showNotice(isNew ? `已新建产品系列「${saved.name}」` : `已更新产品系列「${saved.name}」`);
        onClose();
      }
    } finally {
      setSaving(false);
    }
  };

  return (
    <BoardDialog
      changed={changed}
      canSave={valid}
      onSave={() => void save()}
      onClose={onClose}
      widthClass="w-[580px]"
    >
      <div className="px-5 py-4 border-b border-[var(--hairline)] flex items-center justify-between gap-2">
        <div className="flex items-center gap-2">
          <Package className="h-4 w-4 text-[var(--accent)]" />
          <h3 className="text-[15px] font-semibold">
            {title ?? (isNew ? "新建产品系列（总品名）" : "编辑产品系列")}
          </h3>
        </div>
        <BoardButton primary size="sm" disabled={!valid} onClick={() => void save()}>
          保存
        </BoardButton>
      </div>

      <div className="p-5 overflow-y-auto max-h-[72vh] flex flex-col gap-3.5 text-[12.5px]">
        <div className="grid grid-cols-2 gap-3">
          <FormField label="总品名 / 系列名" required>
            <DialogInput
              autoFocus
              value={draft.name}
              onChange={(e) => setDraft({ ...draft, name: e.target.value })}
              placeholder="例如 Link 3.0"
            />
          </FormField>
          <FormField label="系列型号前缀">
            <DialogInput
              value={draft.modelPrefix}
              onChange={(e) => setDraft({ ...draft, modelPrefix: e.target.value })}
              placeholder="例如 LK3 / FX1（选填）"
            />
          </FormField>
        </div>

        <div className="grid grid-cols-2 gap-3">
          <FormField label="客户">
            <NamePicker
              label="客户"
              value={draft.client}
              onChange={handleClientChange}
              names={directory.clients}
            />
          </FormField>
          <FormField label="品牌">
            <NamePicker
              label="品牌"
              value={draft.brand}
              onChange={(brand) => setDraft({ ...draft, brand })}
              names={directory.brands(draft.client)}
              requiresClient={!draft.client.trim()}
            />
          </FormField>
        </div>

        <div className="grid grid-cols-2 gap-3">
          <FormField label="产品分类">
            <NamePicker
              label="分类"
              value={draft.category}
              onChange={(category) => setDraft({ ...draft, category })}
              names={allCategories}
            />
          </FormField>
          <FormField label="默认计量单位">
            <DialogInput
              value={draft.unit}
              onChange={(e) => setDraft({ ...draft, unit: e.target.value })}
              placeholder="PCS / 套 / 对"
            />
          </FormField>
        </div>

        <FormField label="标签">
          <TagPicker
            selection={draft.tags}
            onChange={(tags) => setDraft({ ...draft, tags })}
            names={allTags}
          />
        </FormField>

        <FormField label="系列共用材质与工艺">
          <DialogInput
            value={draft.material}
            onChange={(e) => setDraft({ ...draft, material: e.target.value })}
            placeholder="全配色共用，例如 CNC 6063 铝合金阳极氧化"
          />
        </FormField>

        <FormField label="系列共用包装规范">
          <DialogInput
            value={draft.packingInfo}
            onChange={(e) => setDraft({ ...draft, packingInfo: e.target.value })}
            placeholder="例如 50 PCS/箱 · PE袋单装"
          />
        </FormField>

        <FormField label="系列备注">
          <textarea
            value={draft.notes}
            onChange={(e) => setDraft({ ...draft, notes: e.target.value })}
            rows={2}
            placeholder="工艺注意事项或通用说明…"
            className="w-full rounded-[8px] bg-[var(--bg-surface-subtle)] p-2.5 text-[12.5px] outline-none border border-transparent focus:border-[var(--accent)]/60 resize-none"
          />
        </FormField>

        {isNew && (
          <div className="rounded-[10px] border border-[var(--hairline-strong)] bg-[var(--bg-surface-subtle)]/60 p-3 flex flex-col gap-2.5">
            <div className="flex items-center justify-between">
              <span className="text-[12px] font-semibold flex items-center gap-1.5">
                <Palette className="h-3.5 w-3.5 text-[var(--accent)]" />
                首个默认配色 / 子款（后续可继续添加多配色）
              </span>
            </div>
            <div className="grid grid-cols-[1fr_76px_1fr] gap-2.5">
              <FormField label="配色名称">
                <DialogInput
                  value={firstColorName}
                  onChange={(e) => setFirstColorName(e.target.value)}
                  placeholder="如：曜石黑 / 标准款"
                />
              </FormField>
              <FormField label="色块">
                <input
                  type="color"
                  value={firstColorHex}
                  onChange={(e) => setFirstColorHex(e.target.value)}
                  className="h-[31px] w-full rounded-[7px] bg-[var(--bg-surface-subtle)] p-0.5 cursor-pointer border border-[var(--hairline)]"
                />
              </FormField>
              <FormField label="初始料号 SKU">
                <DialogInput
                  value={firstSKU}
                  onChange={(e) => setFirstSKU(e.target.value)}
                  placeholder="用于匹配订单（选填）"
                />
              </FormField>
            </div>
            <div className="flex items-center gap-1.5 flex-wrap">
              {COLOR_SWATCH_PRESETS.slice(0, 8).map((c) => (
                <button
                  key={c.name}
                  type="button"
                  onClick={() => {
                    setFirstColorHex(c.hex);
                    if (!firstColorName || firstColorName === "标准款" || COLOR_SWATCH_PRESETS.some((x) => x.name === firstColorName)) {
                      setFirstColorName(c.name);
                    }
                  }}
                  title={c.name}
                  className="inline-flex items-center gap-1 rounded-full border border-[var(--hairline)] bg-[var(--bg-surface)] px-2 py-0.5 text-[11px] hover:border-[var(--accent)] cursor-pointer"
                >
                  <span
                    className="h-2.5 w-2.5 rounded-full border border-black/20"
                    style={{ background: c.hex }}
                  />
                  <span>{c.name}</span>
                </button>
              ))}
            </div>
            <div className="flex items-center gap-2 pt-0.5">
              <span className="text-[11.5px] text-[var(--text-secondary)]">初始状态：</span>
              {PRODUCT_STATUSES.map((st) => (
                <button
                  key={st.value}
                  type="button"
                  onClick={() => setFirstStatus(st.value)}
                  className={`rounded-full px-2.5 py-0.5 text-[11.5px] cursor-pointer transition-colors ${
                    firstStatus === st.value
                      ? "bg-[var(--accent)] text-white font-medium"
                      : "bg-[var(--bg-surface)] text-[var(--text-secondary)] hover:bg-[var(--bg-surface-hover)]"
                  }`}
                >
                  {st.label}
                </button>
              ))}
            </div>
          </div>
        )}

        {/* Linked local files / folders */}
        <div className="flex flex-col gap-2">
          <div className="flex items-center justify-between">
            <span className="text-[12px] font-medium text-[var(--text-secondary)]">
              系列关联图纸 / 工艺文件夹（本地链接）
            </span>
            {store.desktopInfo.isDesktop && (
              <div className="flex items-center gap-3 text-[12px]">
                <button
                  type="button"
                  onClick={() => void pickFiles(false)}
                  className="text-[var(--accent)] hover:underline cursor-pointer"
                >
                  选择文件…
                </button>
                <button
                  type="button"
                  onClick={() => void pickFiles(true)}
                  className="text-[var(--accent)] hover:underline cursor-pointer"
                >
                  选择文件夹…
                </button>
              </div>
            )}
          </div>
          {draft.files.map((file) => (
            <div
              key={file.id}
              className="flex items-center gap-2 rounded-[8px] bg-[var(--bg-surface-subtle)] px-2.5 py-1.5 text-[12px]"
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
                </>
              )}
              <button
                type="button"
                onClick={() =>
                  setDraft((p) => ({ ...p, files: p.files.filter((f) => f.id !== file.id) }))
                }
                className="p-1 text-[var(--text-secondary)] hover:text-red-500 cursor-pointer"
              >
                <XCircle className="h-3.5 w-3.5" />
              </button>
            </div>
          ))}
        </div>
      </div>

      <div className="px-5 py-3 border-t border-[var(--hairline)] flex justify-end gap-2">
        <BoardButton onClick={onClose}>取消</BoardButton>
        <BoardButton primary disabled={!valid} onClick={() => void save()}>
          保存系列
        </BoardButton>
      </div>
    </BoardDialog>
  );
}

// ============================================================================
// 5. Colorway / Variant Create & Edit Modal (SKU)
// ============================================================================

export function ProductVariantModal({
  product,
  original,
  preset,
  onSaved,
  onClose,
}: {
  product: Product;
  original: ProductVariant | null;
  preset?: Partial<ProductVariant>;
  onSaved?: (saved: ProductVariant) => void | Promise<void>;
  onClose: () => void;
}) {
  const store = useStore();
  const isNew = original === null;
  const [initial] = useState<ProductVariant>(() =>
    original
      ? structuredClone(original)
      : newEmptyProductVariant(product.id, {
          sortOrder: product.variants.length,
          sku: product.modelPrefix ? `${product.modelPrefix}-` : "",
          ...preset,
        })
  );
  const [draft, setDraft] = useState<ProductVariant>(() => structuredClone(initial));
  const [saving, setSaving] = useState(false);

  const changed = JSON.stringify(draft) !== JSON.stringify(initial);
  const valid = draft.name.trim() !== "" && !saving;

  const save = async () => {
    if (!valid) return;
    setSaving(true);
    try {
      const saved = await store.saveProductVariant(
        { ...draft, productID: product.id, name: draft.name.trim() },
        false
      );
      if (saved) {
        await onSaved?.(saved);
        store.showNotice(
          isNew ? `已为「${product.name}」新增配色「${saved.name}」` : `已更新配色「${saved.name}」`
        );
        onClose();
      }
    } finally {
      setSaving(false);
    }
  };

  return (
    <BoardDialog
      changed={changed}
      canSave={valid}
      onSave={() => void save()}
      onClose={onClose}
      widthClass="w-[480px]"
    >
      <div className="px-5 py-4 border-b border-[var(--hairline)] flex items-center justify-between">
        <div className="flex items-center gap-2 min-w-0">
          <Palette className="h-4 w-4 text-[var(--accent)] shrink-0" />
          <h3 className="text-[15px] font-semibold truncate">
            {isNew ? `为「${product.name}」新增配色 / 子款` : `编辑配色 · ${original.name}`}
          </h3>
        </div>
      </div>

      <div className="p-5 flex flex-col gap-3.5 text-[12.5px]">
        <div className="grid grid-cols-[1fr_84px] gap-3">
          <FormField label="配色 / 子款名称" required>
            <DialogInput
              autoFocus
              value={draft.name}
              onChange={(e) => setDraft({ ...draft, name: e.target.value })}
              placeholder="如：曜石黑 / 沙漠金 / L码"
            />
          </FormField>
          <FormField label="色块颜色">
            <input
              type="color"
              value={draft.colorHex}
              onChange={(e) => setDraft({ ...draft, colorHex: e.target.value })}
              className="h-[31px] w-full rounded-[7px] bg-[var(--bg-surface-subtle)] p-0.5 cursor-pointer border border-[var(--hairline)]"
            />
          </FormField>
        </div>

        {/* Quick color swatches */}
        <div className="flex items-center gap-1.5 flex-wrap">
          {COLOR_SWATCH_PRESETS.map((c) => (
            <button
              key={c.name}
              type="button"
              onClick={() =>
                setDraft((d) => ({
                  ...d,
                  colorHex: c.hex,
                  name:
                    !d.name.trim() || COLOR_SWATCH_PRESETS.some((x) => x.name === d.name.trim())
                      ? c.name
                      : d.name,
                }))
              }
              className="inline-flex items-center gap-1 rounded-full border border-[var(--hairline)] bg-[var(--bg-surface-subtle)] px-2 py-0.5 text-[11px] hover:border-[var(--accent)] cursor-pointer"
            >
              <span
                className="h-2.5 w-2.5 rounded-full border border-black/20"
                style={{ background: c.hex }}
              />
              <span>{c.name}</span>
            </button>
          ))}
        </div>

        <div className="grid grid-cols-2 gap-3">
          <FormField label="子料号 SKU">
            <DialogInput
              value={draft.sku}
              onChange={(e) => setDraft({ ...draft, sku: e.target.value })}
              placeholder="导入订单时按此料号自动匹配"
            />
          </FormField>
          <FormField label="配色状态">
            <BoardDropdown
              width={180}
              trigger={
                <div className="flex h-[31px] w-full items-center justify-between rounded-[7px] bg-[var(--bg-surface-subtle)] px-2.5 text-[12.5px]">
                  <span className="inline-flex items-center gap-2">
                    <span
                      className="h-2 w-2 rounded-full"
                      style={{ background: productStatusInfo(draft.status).color }}
                    />
                    {productStatusInfo(draft.status).label}
                  </span>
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
                      selected={draft.status === st.value}
                      onClick={() => {
                        setDraft({ ...draft, status: st.value });
                        close();
                      }}
                    />
                  ))}
                </PanelList>
              )}
            </BoardDropdown>
          </FormField>
        </div>

        <div className="grid grid-cols-3 gap-3">
          <FormField label="色号 / Pantone">
            <DialogInput
              value={draft.colorCode}
              onChange={(e) => setDraft({ ...draft, colorCode: e.target.value })}
              placeholder="如 Pantone 466C"
            />
          </FormField>
          <FormField label="尺码 / 规格补充">
            <DialogInput
              value={draft.sizeSpec}
              onChange={(e) => setDraft({ ...draft, sizeSpec: e.target.value })}
              placeholder="选填，如 L/XL"
            />
          </FormField>
          <FormField label="参考单价">
            <DialogInput
              value={draft.refPrice}
              onChange={(e) => setDraft({ ...draft, refPrice: e.target.value })}
              placeholder="如 ¥42.00"
            />
          </FormField>
        </div>

        <FormField label="该配色专属工艺 / 色差备注">
          <textarea
            value={draft.notes}
            onChange={(e) => setDraft({ ...draft, notes: e.target.value })}
            rows={2}
            placeholder="例如：阳极氧化偏暖色，镭雕银灰 Logo…"
            className="w-full rounded-[8px] bg-[var(--bg-surface-subtle)] p-2.5 text-[12.5px] outline-none border border-transparent focus:border-[var(--accent)]/60 resize-none"
          />
        </FormField>
      </div>

      <div className="px-5 py-3 border-t border-[var(--hairline)] flex justify-end gap-2">
        <BoardButton onClick={onClose}>取消</BoardButton>
        <BoardButton primary disabled={!valid} onClick={() => void save()}>
          保存配色
        </BoardButton>
      </div>
    </BoardDialog>
  );
}

// ============================================================================
// 6. cmdk-based Product & Colorway Selector Dropdown
// ============================================================================

export function ProductPickerDropdown({
  trigger,
  allowSeriesOnly = true,
  selectedProductID,
  selectedVariantID,
  onSelect,
}: {
  trigger: React.ReactNode;
  allowSeriesOnly?: boolean;
  selectedProductID?: string;
  selectedVariantID?: string;
  onSelect: (product: Product, variant?: ProductVariant) => void;
}) {
  const store = useStore();
  const [query, setQuery] = useState("");
  const products = store.activeProducts;

  const filtered = useMemo(() => {
    const q = query.trim().toLowerCase();
    if (!q) return products;
    return products.filter((p) => {
      const hay = [
        p.name,
        p.modelPrefix,
        p.client,
        p.brand,
        ...p.variants.map((v) => `${v.name} ${v.sku} ${v.sizeSpec}`),
      ]
        .join(" ")
        .toLowerCase();
      return hay.includes(q);
    });
  }, [products, query]);

  return (
    <BoardDropdown width={320} trigger={trigger}>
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
              placeholder="搜索系列名、配色、料号 SKU…"
              className="w-full bg-transparent text-[12.5px] outline-none placeholder:text-[var(--text-tertiary)]"
            />
          </div>
          <Command.List className="max-h-[280px] overflow-y-auto">
            {filtered.length === 0 && (
              <Command.Empty>没有匹配的产品系列或配色</Command.Empty>
            )}
            {filtered.map((p) => (
              <Command.Group key={p.id} heading={`${p.name}${p.client ? ` · ${p.client}` : ""}`}>
                {allowSeriesOnly && (
                  <Command.Item
                    value={`${p.id}-series`}
                    onSelect={() => {
                      onSelect(p, undefined);
                      setQuery("");
                      close();
                    }}
                  >
                    <Layers className="h-3.5 w-3.5 text-[var(--text-secondary)] shrink-0" />
                    <span className="flex-1 truncate font-medium">
                      {p.name} · 整系列通用
                    </span>
                    {selectedProductID === p.id && !selectedVariantID && (
                      <Badge tone="blue">当前</Badge>
                    )}
                  </Command.Item>
                )}
                {p.variants.map((v) => {
                  const cover = getVariantCoverImage(p, v.id);
                  const isCur = selectedProductID === p.id && selectedVariantID === v.id;
                  return (
                    <Command.Item
                      key={v.id}
                      value={`${p.id}-${v.id}`}
                      onSelect={() => {
                        onSelect(p, v);
                        setQuery("");
                        close();
                      }}
                    >
                      <ProductThumbnail
                        image={cover}
                        colorHex={v.colorHex}
                        name={v.name}
                        className="w-7 h-6 rounded-[5px]"
                      />
                      <span
                        className="h-2.5 w-2.5 rounded-full border border-black/20 shrink-0"
                        style={{ background: v.colorHex }}
                      />
                      <div className="min-w-0 flex-1">
                        <div className="truncate text-[12.5px]">{v.name}</div>
                        {v.sku && <small className="font-mono">{v.sku}</small>}
                      </div>
                      {isCur && <Badge tone="blue">当前</Badge>}
                    </Command.Item>
                  );
                })}
              </Command.Group>
            ))}
          </Command.List>
        </Command>
      )}
    </BoardDropdown>
  );
}

// ============================================================================
// 7. Promote Sample Card / Order Item into Product Library Modal
// ============================================================================

export function PromoteIntoProductModal({
  source,
  onDone,
  onClose,
}: {
  source:
    | { kind: "card"; card: Card }
    | { kind: "orderItem"; order: ProductionOrder; item: OrderItem };
  onDone?: () => void;
  onClose: () => void;
}) {
  const store = useStore();
  const [query, setQuery] = useState("");
  const [creatingVariantFor, setCreatingVariantFor] = useState<Product | null>(null);
  const [creatingNewSeries, setCreatingNewSeries] = useState(false);

  const products = store.activeProducts;
  const filtered = useMemo(() => {
    const q = query.trim().toLowerCase();
    if (!q) return products;
    return products.filter((p) =>
      [p.name, p.modelPrefix, p.client, p.brand].join(" ").toLowerCase().includes(q)
    );
  }, [products, query]);

  const sourceTitle =
    source.kind === "card"
      ? source.card.title
      : [source.item.model, source.item.size, source.item.code].filter(Boolean).join(" · ");

  if (creatingVariantFor) {
    const preset: Partial<ProductVariant> =
      source.kind === "card"
        ? {
            name: source.card.title.replace(creatingVariantFor.name, "").trim() || "新配色",
            status: "developing",
            notes: source.card.notes,
          }
        : {
            name: source.item.size || source.item.spec || "新配色",
            sku: source.item.code,
            sizeSpec: source.item.size,
            status: "production",
            notes: source.item.notes,
          };
    return (
      <ProductVariantModal
        product={creatingVariantFor}
        original={null}
        preset={preset}
        onSaved={async (savedVariant) => {
          if (source.kind === "card") {
            await store.linkProductCard(creatingVariantFor.id, savedVariant.id, source.card.id, false);
          } else {
            await store.bindOrderItemProduct(
              source.order.id,
              source.item.id,
              creatingVariantFor.id,
              savedVariant.id
            );
          }
          onDone?.();
        }}
        onClose={() => {
          setCreatingVariantFor(null);
          onClose();
        }}
      />
    );
  }

  if (creatingNewSeries) {
    const preset =
      source.kind === "card"
        ? {
            name: source.card.title,
            client: source.card.client,
            brand: source.card.brand,
            tags: source.card.tags,
            notes: source.card.notes,
            files: source.card.files.map((f) => ({ ...f, id: newUUID() })),
            firstColorName: "标准款",
            firstStatus: "developing" as ProductStatus,
          }
        : {
            name: source.item.model || source.item.spec || source.item.code,
            modelPrefix: source.item.model,
            client: source.order.client,
            brand: source.order.brand,
            unit: source.item.unit || "PCS",
            notes: source.item.notes,
            firstColorName: source.item.size || "标准款",
            firstSKU: source.item.code,
            firstStatus: "production" as ProductStatus,
          };
    return (
      <ProductSeriesModal
        original={null}
        preset={preset}
        title={source.kind === "card" ? "从样品沉淀为新产品系列" : "从订单明细新建产品系列"}
        onSaved={async (savedProd) => {
          const firstVar = savedProd.variants[0];
          if (source.kind === "card") {
            await store.linkProductCard(savedProd.id, firstVar?.id, source.card.id, false);
          } else {
            await store.bindOrderItemProduct(
              source.order.id,
              source.item.id,
              savedProd.id,
              firstVar?.id
            );
          }
          onDone?.();
        }}
        onClose={() => {
          setCreatingNewSeries(false);
          onClose();
        }}
      />
    );
  }

  return (
    <BoardDialog onClose={onClose} widthClass="w-[480px]">
      <div className="px-5 py-4 border-b border-[var(--hairline)] flex items-center justify-between">
        <div className="flex items-center gap-2">
          <Package className="h-4 w-4 text-[var(--accent)]" />
          <h3 className="text-[15px] font-semibold">归入产品库</h3>
        </div>
        <button
          type="button"
          onClick={onClose}
          className="text-[var(--text-secondary)] hover:text-[var(--text-primary)] cursor-pointer"
        >
          <X className="h-4 w-4" />
        </button>
      </div>

      <div className="p-5 flex flex-col gap-3.5 text-[12.5px]">
        <div className="rounded-[9px] bg-[var(--bg-surface-subtle)] px-3 py-2 text-[12px]">
          <span className="text-[var(--text-secondary)]">当前来源：</span>
          <span className="font-semibold">{sourceTitle}</span>
        </div>

        {products.length > 0 && source.kind === "orderItem" && (
          <div className="flex items-center justify-between gap-2 rounded-[9px] border border-[var(--hairline)] bg-[var(--bg-surface)] px-3 py-2">
            <span className="text-[12px] text-[var(--text-secondary)]">
              产品库里已有对应配色？直接绑定：
            </span>
            <ProductPickerDropdown
              trigger={
                <BoardButton size="xs">
                  <Layers className="h-3 w-3" />
                  <span>绑定已有产品/配色</span>
                </BoardButton>
              }
              onSelect={(product, variant) => {
                void store
                  .bindOrderItemProduct(source.order.id, source.item.id, product.id, variant?.id)
                  .then((ok) => {
                    if (ok) {
                      store.showNotice(
                        `已绑定至「${product.name}${variant ? ` · ${variant.name}` : ""}」`
                      );
                      onDone?.();
                      onClose();
                    }
                  });
              }}
            />
          </div>
        )}

        {products.length > 0 && (
          <div className="flex flex-col gap-2">
            <div className="font-semibold text-[12.5px]">
              方式一：作为新配色归入已有产品系列（或绑定已有配色）
            </div>
            <div className="flex items-center gap-2 h-[30px] rounded-[7px] bg-[var(--bg-surface-subtle)] px-2.5 border border-[var(--hairline)]">
              <Search className="h-3.5 w-3.5 text-[var(--text-secondary)] shrink-0" />
              <input
                value={query}
                onChange={(e) => setQuery(e.target.value)}
                placeholder="筛选已有系列，如 Link 3.0…"
                className="w-full bg-transparent text-[12.5px] outline-none"
              />
            </div>
            <div className="max-h-[210px] overflow-y-auto flex flex-col gap-1.5">
              {filtered.map((p) => {
                const cover = getProductCoverImage(p);
                return (
                  <div
                    key={p.id}
                    className="flex items-center gap-2.5 rounded-[9px] border border-[var(--hairline)] bg-[var(--bg-surface)] px-2.5 py-2"
                  >
                    <ProductThumbnail
                      image={cover}
                      colorHex={p.variants[0]?.colorHex}
                      name={p.name}
                      className="w-10 h-8 rounded-[6px]"
                    />
                    <div className="min-w-0 flex-1">
                      <div className="font-semibold truncate">{p.name}</div>
                      <div className="text-[11.5px] text-[var(--text-secondary)] truncate">
                        {[p.client, `${p.variants.length} 个配色`].filter(Boolean).join(" · ")}
                      </div>
                    </div>
                    <BoardButton size="xs" primary onClick={() => setCreatingVariantFor(p)}>
                      <Plus className="h-3 w-3" />
                      <span>归为新配色</span>
                    </BoardButton>
                  </div>
                );
              })}
            </div>
          </div>
        )}

        <div className="pt-2 border-t border-[var(--hairline)] flex items-center justify-between gap-2">
          <span className="text-[12px] text-[var(--text-secondary)]">
            {products.length > 0 ? "这是一个全新的独立产品系列？" : "产品库尚无系列，直接创建："}
          </span>
          <BoardButton primary={products.length === 0} size="sm" onClick={() => setCreatingNewSeries(true)}>
            <Plus className="h-3.5 w-3.5" />
            <span>新建产品系列</span>
          </BoardButton>
        </div>
      </div>
    </BoardDialog>
  );
}

function FormField({
  label,
  required,
  children,
}: {
  label: string;
  required?: boolean;
  children: React.ReactNode;
}) {
  return (
    <div className="flex flex-col gap-1 min-w-0">
      <label className="text-[11.5px] font-medium text-[var(--text-secondary)] flex items-center gap-0.5">
        <span>{label}</span>
        {required && <span className="text-red-500 font-semibold">*</span>}
      </label>
      {children}
    </div>
  );
}

// ============================================================================
// 8. Merge Product Series Modal (Lossless Merge Source -> Target)
// ============================================================================

export function MergeProductModal({
  source,
  onClose,
}: {
  source: Product;
  onClose: () => void;
}) {
  const store = useStore();
  const [query, setQuery] = useState("");
  const [targetID, setTargetID] = useState<string>("");
  const [busy, setBusy] = useState(false);

  const candidates = useMemo(() => {
    const q = query.trim().toLowerCase();
    return (store.data.products ?? [])
      .filter((p) => p.id !== source.id && !p.archived)
      .filter((p) => {
        if (!q) return true;
        return [
          p.name,
          p.modelPrefix,
          p.client,
          p.brand,
          ...p.variants.map((v) => `${v.name} ${v.sku}`),
        ]
          .join(" ")
          .toLowerCase()
          .includes(q);
      });
  }, [store.data.products, source.id, query]);

  const target = candidates.find((p) => p.id === targetID) ??
    (store.data.products ?? []).find((p) => p.id === targetID);

  const handleConfirm = async () => {
    if (!target || busy) return;
    setBusy(true);
    try {
      const ok = await store.mergeProducts(source.id, target.id);
      if (ok) {
        store.showNotice(`已将「${source.name}」合并至「${target.name}」`, "success");
        onClose();
      }
    } finally {
      setBusy(false);
    }
  };

  return (
    <BoardDialog onClose={onClose} widthClass="w-[500px]">
      <div className="px-5 py-4 border-b border-[var(--hairline)] flex items-center justify-between">
        <div className="flex items-center gap-2 min-w-0">
          <GitMerge className="h-4 w-4 text-[var(--accent)] shrink-0" />
          <h3 className="text-[15px] font-semibold truncate">合并产品系列</h3>
        </div>
        <button
          type="button"
          onClick={onClose}
          className="text-[var(--text-secondary)] hover:text-[var(--text-primary)] cursor-pointer"
        >
          <X className="h-4 w-4" />
        </button>
      </div>

      <div className="p-5 flex flex-col gap-3.5 text-[12.5px]">
        <div className="rounded-[9px] bg-[var(--bg-surface-subtle)] px-3 py-2.5 text-[12px] leading-relaxed">
          将 <strong className="text-[var(--text-primary)]">「{source.name}」</strong>（{source.variants.length} 个配色/子款、{source.images.length} 张图片）无损并入下方选中的目标产品，关联的样品卡片与量产订单明细会自动迁移。
        </div>

        <Command
          className="cadence-cmdk rounded-[10px] border border-[var(--hairline-strong)] bg-[var(--bg-window)]/60 overflow-hidden"
          shouldFilter={false}
          loop
          onKeyDownCapture={(e) => {
            if (e.nativeEvent.isComposing || e.nativeEvent.keyCode === 229) e.stopPropagation();
          }}
        >
          <div className="flex items-center gap-2 px-3 h-[36px] border-b border-[var(--hairline)]">
            <Search className="h-3.5 w-3.5 text-[var(--text-secondary)] shrink-0" />
            <Command.Input
              autoFocus
              value={query}
              onValueChange={setQuery}
              placeholder="搜索要并入的目标产品系列…"
              className="w-full bg-transparent text-[12.5px] outline-none placeholder:text-[var(--text-tertiary)]"
            />
          </div>
          <Command.List className="max-h-[240px] overflow-y-auto p-1.5">
            {candidates.length === 0 && <Command.Empty>没有可选的目标产品系列</Command.Empty>}
            {candidates.map((p) => {
              const cover = getProductCoverImage(p);
              const selected = p.id === targetID;
              return (
                <Command.Item
                  key={p.id}
                  value={p.id}
                  onSelect={() => setTargetID(p.id)}
                  className={selected ? "bg-[var(--accent-soft)]!" : ""}
                >
                  <ProductThumbnail
                    image={cover}
                    colorHex={p.variants[0]?.colorHex}
                    name={p.name}
                    className="w-8 h-6 rounded-[5px]"
                  />
                  <div className="min-w-0 flex-1">
                    <div className="font-medium truncate">{p.name}</div>
                    <small>
                      {[p.client, `${p.variants.length} 子款`, p.variants.map((v) => v.name).slice(0, 3).join(" / ")]
                        .filter(Boolean)
                        .join(" · ")}
                    </small>
                  </div>
                  {selected && <Badge tone="blue">目标</Badge>}
                </Command.Item>
              );
            })}
          </Command.List>
        </Command>
      </div>

      <div className="px-5 py-3 border-t border-[var(--hairline)] flex justify-end gap-2">
        <BoardButton onClick={onClose}>取消</BoardButton>
        <BoardButton primary disabled={!target || busy} onClick={() => void handleConfirm()}>
          <GitMerge className="h-3.5 w-3.5" />
          <span>{target ? `合并进「${target.name}」` : "请先选择目标产品"}</span>
        </BoardButton>
      </div>
    </BoardDialog>
  );
}
