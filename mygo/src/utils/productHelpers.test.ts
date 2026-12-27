import { describe, expect, test } from "bun:test";
import type { Card, Product, ProductionOrder } from "../api/client";
import {
  getCardLinkedProducts,
  getProductCoverImage,
  getProductStats,
  getScopedGalleryImages,
  newEmptyProduct,
  newEmptyProductVariant,
  seriesStatusSummary,
} from "./productHelpers";

describe("productHelpers SPU -> Colorway SKU logic", () => {
  const product: Product = {
    ...newEmptyProduct({ name: "Link 3.0", modelPrefix: "LK3", client: "NovaTech" }),
    id: "P-LINK3",
    variants: [
      {
        ...newEmptyProductVariant("P-LINK3", {
          name: "曜石黑",
          colorHex: "#1f2937",
          sku: "LK3-BLK-01",
          status: "production",
        }),
        id: "V-BLK",
      },
      {
        ...newEmptyProductVariant("P-LINK3", {
          name: "森林绿",
          colorHex: "#2d6a4f",
          sku: "LK3-GRN-04",
          status: "developing",
        }),
        id: "V-GRN",
      },
    ],
    images: [
      {
        id: "IMG-SERIES",
        productID: "P-LINK3",
        fileName: "family.jpg",
        mimeType: "image/jpeg",
        caption: "全家福",
        isCover: true,
        sortOrder: 0,
        thumbDataURL: "data:image/jpeg;base64,s",
        created: "2026-12-27T00:00:00Z",
      },
      {
        id: "IMG-BLK",
        productID: "P-LINK3",
        variantID: "V-BLK",
        fileName: "blk.jpg",
        mimeType: "image/jpeg",
        caption: "曜石黑主图",
        isCover: true,
        sortOrder: 0,
        thumbDataURL: "data:image/jpeg;base64,b",
        created: "2026-12-27T00:00:00Z",
      },
      {
        id: "IMG-GRN",
        productID: "P-LINK3",
        variantID: "V-GRN",
        fileName: "grn.jpg",
        mimeType: "image/jpeg",
        caption: "森林绿主图",
        isCover: true,
        sortOrder: 0,
        thumbDataURL: "data:image/jpeg;base64,g",
        created: "2026-12-27T00:00:00Z",
      },
    ],
    cardLinks: [
      {
        id: "L-1",
        productID: "P-LINK3",
        cardID: "C-STRUCT",
        created: "2026-12-27T00:00:00Z",
      },
      {
        id: "L-2",
        productID: "P-LINK3",
        variantID: "V-GRN",
        cardID: "C-GREEN",
        created: "2026-12-27T00:00:00Z",
      },
    ],
  };

  const cards: Card[] = [
    {
      id: "C-STRUCT",
      boardID: "B-1",
      stageID: "S-1",
      title: "Link 3.0 整机结构样",
      client: "NovaTech",
      brand: "",
      priority: "medium",
      tags: [],
      notes: "",
      archived: false,
      order: 0,
      created: "2026-12-27T00:00:00Z",
      updated: "2026-12-27T00:00:00Z",
      autoArchived: false,
      items: [],
      files: [],
      linkedCardIDs: [],
    },
    {
      id: "C-GREEN",
      boardID: "B-1",
      stageID: "S-1",
      title: "Link 3.0 森林绿调色样",
      client: "NovaTech",
      brand: "",
      priority: "high",
      tags: [],
      notes: "",
      archived: false,
      order: 1,
      created: "2026-12-27T00:00:00Z",
      updated: "2026-12-27T00:00:00Z",
      autoArchived: false,
      items: [],
      files: [],
      linkedCardIDs: [],
    },
  ];

  const orders: ProductionOrder[] = [
    {
      id: "O-1",
      po: "PO-102",
      client: "NovaTech",
      brand: "",
      notes: "",
      archived: false,
      autoArchived: false,
      created: "2026-12-27T00:00:00Z",
      updated: "2026-12-27T00:00:00Z",
      links: [],
      items: [
        {
          id: "I-1",
          model: "Link 3.0",
          code: "LK3-BLK-01",
          size: "曜石黑",
          spec: "",
          ordered: 1000,
          unit: "PCS",
          notes: "",
          produced: 700,
          productID: "P-LINK3",
          variantID: "V-BLK",
          logs: [],
          allocations: [{ id: "A-1", batchID: "BT-1", quantity: 400, mode: "auto", notes: "" }],
        },
        {
          id: "I-2",
          model: "Link 3.0",
          code: "LK3-GRN-04",
          size: "森林绿",
          spec: "",
          ordered: 200,
          unit: "PCS",
          notes: "",
          produced: 50,
          productID: "P-LINK3",
          variantID: "V-GRN",
          logs: [],
          allocations: [],
        },
      ],
    },
  ];

  test("seriesStatusSummary aggregates production + developing colorways", () => {
    const sum = seriesStatusSummary(product);
    expect(sum.primary).toBe("production");
    expect(sum.label).toBe("量产中 · 1 色打样");
  });

  test("cover and scoped gallery respect colorway vs series view", () => {
    expect(getProductCoverImage(product)?.id).toBe("IMG-SERIES");
    expect(getProductCoverImage(product, "V-BLK")?.id).toBe("IMG-BLK");
    expect(getScopedGalleryImages(product, "V-GRN").map((i) => i.id)).toEqual(["IMG-GRN"]);
    expect(getScopedGalleryImages(product, "all").map((i) => i.id)).toEqual([
      "IMG-SERIES",
      "IMG-BLK",
      "IMG-GRN",
    ]);
  });

  test("getProductStats computes series total vs single colorway accurately", () => {
    const allStats = getProductStats(orders, cards, product, "all");
    expect(allStats.cardCount).toBe(2);
    expect(allStats.orderCount).toBe(1);
    expect(allStats.ordered).toBe(1200);
    expect(allStats.pending).toBe(450);
    expect(allStats.shipped).toBe(400);
    expect(allStats.stock).toBe(350);

    const blkStats = getProductStats(orders, cards, product, "V-BLK");
    // Includes series-wide structure sample + only V-BLK order line
    expect(blkStats.cardCount).toBe(1);
    expect(blkStats.ordered).toBe(1000);
    expect(blkStats.pending).toBe(300);
    expect(blkStats.stock).toBe(300);
  });

  test("getCardLinkedProducts resolves exact colorway or series", () => {
    const structLinks = getCardLinkedProducts([product], "C-STRUCT");
    expect(structLinks.length).toBe(1);
    expect(structLinks[0]?.variant).toBe(undefined);

    const greenLinks = getCardLinkedProducts([product], "C-GREEN");
    expect(greenLinks.length).toBe(1);
    expect(greenLinks[0]?.variant?.name).toBe("森林绿");
  });
});
