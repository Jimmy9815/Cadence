import { useEffect, useState } from "react";
import {
  cadenceAPI,
  type Card,
  type OrderItem,
  type Product,
  type ProductImage,
  type ProductStatus,
  type ProductVariant,
  type ProductionOrder,
} from "../api/client";
import { newUUID } from "./format";
import type { BadgeTone } from "../components/Controls";

export interface ProductStatusSpec {
  value: ProductStatus;
  label: string;
  color: string;
  tone: BadgeTone;
}

export const PRODUCT_STATUSES: ProductStatusSpec[] = [
  { value: "developing", label: "开发中", color: "#a855f7", tone: "blue" },
  { value: "sampled", label: "样品确认", color: "#f97316", tone: "orange" },
  { value: "production", label: "量产中", color: "#22c55e", tone: "green" },
  { value: "discontinued", label: "已停产", color: "#8e94a0", tone: "secondary" },
];

export const COLOR_SWATCH_PRESETS = [
  { name: "曜石黑", hex: "#1f2937" },
  { name: "冰川银", hex: "#cbd5e1" },
  { name: "珍珠白", hex: "#f8fafc" },
  { name: "沙漠金", hex: "#d4a373" },
  { name: "森林绿", hex: "#2d6a4f" },
  { name: "深海蓝", hex: "#1d4ed8" },
  { name: "碳纤灰", hex: "#475569" },
  { name: "救援橙", hex: "#ea580c" },
  { name: "樱花粉", hex: "#f472b6" },
  { name: "勃艮第红", hex: "#9f1239" },
];

export function productStatusInfo(status?: string): ProductStatusSpec {
  return PRODUCT_STATUSES.find((s) => s.value === status) ?? PRODUCT_STATUSES[0]!;
}

export function seriesStatusSummary(product: Product): {
  primary: ProductStatus;
  label: string;
  color: string;
  tone: BadgeTone;
} {
  const counts: Record<string, number> = {};
  for (const v of product.variants) {
    counts[v.status] = (counts[v.status] ?? 0) + 1;
  }
  if ((counts.production ?? 0) > 0) {
    const dev = (counts.developing ?? 0) + (counts.sampled ?? 0);
    return {
      primary: "production",
      label: dev > 0 ? `量产中 · ${dev} 色打样` : "量产中",
      color: "#22c55e",
      tone: "green",
    };
  }
  if ((counts.sampled ?? 0) > 0) {
    return { primary: "sampled", label: "样品确认", color: "#f97316", tone: "orange" };
  }
  if ((counts.developing ?? 0) > 0) {
    return { primary: "developing", label: "开发中", color: "#a855f7", tone: "blue" };
  }
  return { primary: "discontinued", label: "已停产", color: "#8e94a0", tone: "secondary" };
}

export function getVariantCoverImage(product: Product, variantID?: string): ProductImage | undefined {
  if (!variantID) return undefined;
  const imgs = product.images.filter((i) => i.variantID === variantID);
  return imgs.find((i) => i.isCover) ?? imgs[0];
}

export function getSeriesOnlyImages(product: Product): ProductImage[] {
  return product.images.filter((i) => !i.variantID);
}

export function getProductCoverImage(product: Product, previewVariantID?: string): ProductImage | undefined {
  if (previewVariantID) {
    const vImg = getVariantCoverImage(product, previewVariantID);
    if (vImg) return vImg;
  }
  const seriesImgs = getSeriesOnlyImages(product);
  const seriesCover = seriesImgs.find((i) => i.isCover) ?? seriesImgs[0];
  if (seriesCover) return seriesCover;
  for (const v of product.variants) {
    const vc = getVariantCoverImage(product, v.id);
    if (vc) return vc;
  }
  return product.images[0];
}

export function getScopedGalleryImages(product: Product, variantID?: string): ProductImage[] {
  if (variantID && variantID !== "all") {
    return product.images.filter((i) => i.variantID === variantID);
  }
  const result: ProductImage[] = [...getSeriesOnlyImages(product)];
  for (const v of product.variants) {
    const vc = getVariantCoverImage(product, v.id);
    if (vc) result.push(vc);
  }
  if (result.length === 0) return product.images;
  return result;
}

export interface ProductOrderLinkRow {
  order: ProductionOrder;
  item: OrderItem;
  variant?: ProductVariant;
}

export function getProductOrderLinks(
  orders: ProductionOrder[],
  product: Product,
  variantID?: string
): ProductOrderLinkRow[] {
  const variantMap = new Map(product.variants.map((v) => [v.id, v]));
  const rows: ProductOrderLinkRow[] = [];
  for (const order of orders) {
    for (const item of order.items) {
      if (item.productID !== product.id) continue;
      if (variantID && variantID !== "all" && item.variantID !== variantID) continue;
      rows.push({
        order,
        item,
        variant: item.variantID ? variantMap.get(item.variantID) : undefined,
      });
    }
  }
  return rows;
}

export interface ProductLinkedCardRow {
  card: Card;
  variant?: ProductVariant;
}

export function getProductLinkedCards(
  cards: Card[],
  product: Product,
  variantID?: string
): ProductLinkedCardRow[] {
  const cardMap = new Map(cards.map((c) => [c.id, c]));
  const variantMap = new Map(product.variants.map((v) => [v.id, v]));
  const rows: ProductLinkedCardRow[] = [];
  for (const link of product.cardLinks) {
    const card = cardMap.get(link.cardID);
    if (!card) continue;
    if (variantID && variantID !== "all" && link.variantID && link.variantID !== variantID) {
      continue;
    }
    rows.push({
      card,
      variant: link.variantID ? variantMap.get(link.variantID) : undefined,
    });
  }
  return rows;
}

export function getCardLinkedProducts(
  products: Product[],
  cardID: string
): { product: Product; variant?: ProductVariant }[] {
  const out: { product: Product; variant?: ProductVariant }[] = [];
  for (const product of products) {
    for (const link of product.cardLinks) {
      if (link.cardID !== cardID) continue;
      const variant = link.variantID
        ? product.variants.find((v) => v.id === link.variantID)
        : undefined;
      out.push({ product, variant });
    }
  }
  return out;
}

export function getProductStats(
  orders: ProductionOrder[],
  cards: Card[],
  product: Product,
  variantID?: string
) {
  const linkedCards = getProductLinkedCards(cards, product, variantID);
  const orderRows = getProductOrderLinks(orders, product, variantID);
  const orderIDs = new Set(orderRows.map((r) => r.order.id));
  let ordered = 0;
  let produced = 0;
  let shipped = 0;
  for (const { item } of orderRows) {
    ordered += item.ordered;
    produced += item.produced;
    for (const a of item.allocations) {
      shipped += a.quantity;
    }
  }
  return {
    cardCount: linkedCards.length,
    orderCount: orderIDs.size,
    ordered,
    produced,
    pending: Math.max(0, ordered - produced),
    shipped,
    stock: Math.max(0, produced - shipped),
  };
}

export function newEmptyProduct(preset?: Partial<Product>): Product {
  const now = new Date().toISOString();
  const id = newUUID();
  return {
    id,
    name: preset?.name ?? "",
    modelPrefix: preset?.modelPrefix ?? "",
    client: preset?.client ?? "",
    brand: preset?.brand ?? "",
    category: preset?.category ?? "",
    unit: preset?.unit ?? "PCS",
    material: preset?.material ?? "",
    packingInfo: preset?.packingInfo ?? "",
    tags: preset?.tags ?? [],
    notes: preset?.notes ?? "",
    archived: false,
    created: now,
    updated: now,
    variants: preset?.variants ?? [],
    images: [],
    files: preset?.files ?? [],
    cardLinks: [],
  };
}

export function newEmptyProductVariant(
  productID: string,
  preset?: Partial<ProductVariant>
): ProductVariant {
  const now = new Date().toISOString();
  return {
    id: newUUID(),
    productID,
    name: preset?.name ?? "",
    colorHex: preset?.colorHex ?? "#1f2937",
    colorCode: preset?.colorCode ?? "",
    sku: preset?.sku ?? "",
    sizeSpec: preset?.sizeSpec ?? "",
    status: preset?.status ?? "developing",
    refPrice: preset?.refPrice ?? "",
    notes: preset?.notes ?? "",
    sortOrder: preset?.sortOrder ?? 0,
    created: now,
    updated: now,
  };
}

// ============================================================================
// Image Compression + Thumbnail Pipeline + High-Res Lazy Cache
// ============================================================================

const fullImageCache = new Map<string, string>();

export function useProductImageURL(image: ProductImage | undefined, preferFull = false): string {
  const [url, setUrl] = useState<string>(() => {
    if (!image) return "";
    if (preferFull && fullImageCache.has(image.id)) {
      return fullImageCache.get(image.id)!;
    }
    return image.thumbDataURL || "";
  });

  useEffect(() => {
    if (!image) {
      setUrl("");
      return;
    }
    if (!preferFull) {
      setUrl(fullImageCache.get(image.id) || image.thumbDataURL || "");
      return;
    }
    const cached = fullImageCache.get(image.id);
    if (cached) {
      setUrl(cached);
      return;
    }
    setUrl(image.thumbDataURL || "");
    let cancelled = false;
    void cadenceAPI
      .getProductImage(image.id)
      .then((res) => {
        if (res.dataURL) {
          fullImageCache.set(image.id, res.dataURL);
          if (!cancelled) setUrl(res.dataURL);
        }
      })
      .catch(() => {
        // fallback stays on thumbDataURL
      });
    return () => {
      cancelled = true;
    };
  }, [image?.id, image?.thumbDataURL, preferFull]);

  return url;
}

export interface PreparedImagePayload {
  fileName: string;
  mimeType: string;
  thumbDataURL: string;
  dataBase64: string;
}

function guessImageMime(fileName: string, fallback = "image/jpeg"): string {
  const ext = fileName.split(".").pop()?.toLowerCase() ?? "";
  if (ext === "png") return "image/png";
  if (ext === "webp") return "image/webp";
  if (ext === "gif") return "image/gif";
  return fallback;
}

function renderScaledDataURL(img: HTMLImageElement, maxSide: number, mime: string, quality: number): string {
  const w = img.naturalWidth || img.width || 1;
  const h = img.naturalHeight || img.height || 1;
  const scale = Math.min(1, maxSide / Math.max(w, h));
  const outW = Math.max(1, Math.round(w * scale));
  const outH = Math.max(1, Math.round(h * scale));
  const canvas = document.createElement("canvas");
  canvas.width = outW;
  canvas.height = outH;
  const ctx = canvas.getContext("2d");
  if (!ctx) return "";
  if (mime === "image/jpeg") {
    ctx.fillStyle = "#ffffff";
    ctx.fillRect(0, 0, outW, outH);
  }
  ctx.drawImage(img, 0, 0, outW, outH);
  return canvas.toDataURL(mime, quality);
}

function loadHTMLImage(src: string): Promise<HTMLImageElement> {
  return new Promise((resolve, reject) => {
    const img = new Image();
    img.onload = () => resolve(img);
    img.onerror = () => reject(new Error("无法解码该图片格式"));
    img.src = src;
  });
}

export async function prepareProductImageFromDataURL(
  fileName: string,
  sourceDataURL: string
): Promise<PreparedImagePayload> {
  try {
    const img = await loadHTMLImage(sourceDataURL);
    const outMime = "image/jpeg";
    const fullDataURL = renderScaledDataURL(img, 1600, outMime, 0.86);
    const thumbDataURL = renderScaledDataURL(img, 320, outMime, 0.78);
    const comma = fullDataURL.indexOf(",");
    return {
      fileName,
      mimeType: outMime,
      thumbDataURL: thumbDataURL || fullDataURL,
      dataBase64: comma >= 0 ? fullDataURL.slice(comma + 1) : "",
    };
  } catch {
    const mime = guessImageMime(fileName);
    const comma = sourceDataURL.indexOf(",");
    const base64 = comma >= 0 ? sourceDataURL.slice(comma + 1) : sourceDataURL;
    return {
      fileName,
      mimeType: mime,
      thumbDataURL: sourceDataURL.startsWith("data:") ? sourceDataURL : `data:${mime};base64,${base64}`,
      dataBase64: base64,
    };
  }
}

export async function prepareProductImageFromFile(file: File): Promise<PreparedImagePayload> {
  const dataURL = await new Promise<string>((resolve, reject) => {
    const reader = new FileReader();
    reader.onload = () => resolve(String(reader.result ?? ""));
    reader.onerror = () => reject(new Error("读取图片文件失败"));
    reader.readAsDataURL(file);
  });
  return prepareProductImageFromDataURL(file.name, dataURL);
}

export async function prepareProductImageFromBase64(
  fileName: string,
  base64: string
): Promise<PreparedImagePayload> {
  const mime = guessImageMime(fileName);
  const src = base64.startsWith("data:") ? base64 : `data:${mime};base64,${base64}`;
  return prepareProductImageFromDataURL(fileName, src);
}
