import { FileDropzone, IMAGE_ACCEPT } from "../components/FileDropzone";
import { BoardTooltip } from "../components/BoardTooltip";
import React, { useEffect, useMemo, useRef, useState } from "react";
import {
  AlertTriangle,
  CheckCircle2,
  ClipboardPaste,
  ImagePlus,
  Loader2,
  Sparkles,
  X,
} from "lucide-react";
import {
  cadenceAPI,
  desktopAPI,
  fileToBase64,
  type Board,
  type Card,
  type OrderItem,
  type ParsedCardDraft,
  type ParsedProductionLine,
} from "../api/client";
import { useStore } from "../state/store";
import { BoardDialog } from "../components/BoardDialog";
import {
  Badge,
  BoardButton,
  BoardCheckbox,
  BoardSegments,
  DialogInput,
} from "../components/Controls";
import {
  formatISODay,
  formatQty,
  hasPositiveQty,
  itemPending,
  inputQty,
  itemTitle,
  newEmptyCard,
  newUUID,
  parseQty,
  priorityInfo,
} from "../utils/format";

interface DraftProdRow {
  source: ParsedProductionLine;
  included: boolean;
  targetKey: string; // `${orderID}::${itemID}` or ""
  amount: string;
}

export function isSupportedImageFile(file: File): boolean {
  if (file.type.startsWith("image/")) return true;
  return /\.(png|jpe?g|webp|heic|heif|bmp|tiff?|gif)$/i.test(file.name);
}

export function AIQuickAssistant({ onClose }: { onClose: () => void }) {
  const store = useStore();
  // false = 快捷报产, true = 快捷建卡
  const [cardMode, setCardMode] = useState(false);
  const [text, setText] = useState("");
  const [instruction, setInstruction] = useState("");
  const fingerprint = JSON.stringify([cardMode, text, instruction]);
  const [parsedFingerprint, setParsedFingerprint] = useState<string | null>(null);
  const stale = parsedFingerprint !== null && parsedFingerprint !== fingerprint;
  const [busy, setBusy] = useState(false);
  const [progress, setProgress] = useState("");
  const [errorMsg, setErrorMsg] = useState("");
  const [ocrHint, setOcrHint] = useState("");
  const [missingKey, setMissingKey] = useState(false);

  // Parsed production state
  const [prodRows, setProdRows] = useState<DraftProdRow[]>([]);
  const [prodWarnings, setProdWarnings] = useState<string[]>([]);

  // Parsed card state
  const [cardDraft, setCardDraft] = useState<ParsedCardDraft | null>(null);
  const [targetBoardID, setTargetBoardID] = useState("");

  useEffect(() => {
    void cadenceAPI.getDeepSeekKeyStatus().then((st) => setMissingKey(st.source === "none"));
  }, []);

  const activeOrders = useMemo(
    () => store.data.orders.filter((o) => !o.archived && o.items.length > 0),
    [store.data.orders]
  );

  const itemOptions = useMemo(() => {
    const list: { key: string; orderID: string; po: string; item: OrderItem; title: string }[] = [];
    for (const o of activeOrders) {
      for (const item of o.items) {
        list.push({
          key: `${o.id}::${item.id}`,
          orderID: o.id,
          po: o.po,
          item,
          title: `${o.po} · ${itemTitle(item)}`,
        });
      }
    }
    return list;
  }, [activeOrders]);

  const optionMap = useMemo(() => new Map(itemOptions.map((o) => [o.key, o])), [itemOptions]);

  const prodReview = useMemo(() => {
    const selected = prodRows.filter((r) => r.included);
    const totalsByKey = new Map<string, number>();
    let totalQty = 0;
    let valid = selected.length > 0;
    const excessive = new Set<string>();

    for (const row of selected) {
      const qty = parseQty(row.amount) ?? 0;
      const opt = optionMap.get(row.targetKey);
      if (!Number.isFinite(qty) || qty <= 0 || !opt) {
        valid = false;
        continue;
      }
      totalQty += qty;
      totalsByKey.set(row.targetKey, (totalsByKey.get(row.targetKey) ?? 0) + qty);
    }

    for (const [key, qty] of totalsByKey.entries()) {
      const opt = optionMap.get(key);
      if (!opt) continue;
      if (hasPositiveQty(qty - itemPending(opt.item))) {
        excessive.add(opt.item.id);
      }
    }
    valid = valid && excessive.size === 0;
    return { selected, totalsByKey, totalQty, excessive, valid };
  }, [prodRows, optionMap]);

  const extractImage = async (fileName: string, contentBase64: string) => {
    setBusy(true);
    setErrorMsg("");
    setProgress("正在识别图片文字…");
    try {
      const res = await cadenceAPI.extractImageText({ fileName, contentBase64 });
      setText((prev) => (prev.trim() ? `${prev.trim()}\n${res.text}` : res.text));
      setOcrHint(`已通过 ${res.engine} 提取图片文字（${fileName}），可核对后解析`);
    } catch (e) {
      setErrorMsg(e instanceof Error ? e.message : String(e));
    } finally {
      setBusy(false);
      setProgress("");
    }
  };

  const handlePickImage = async () => {
    if (busy) return;
    try {
      const picked = await desktopAPI.pickImage();
      if (!picked) return;
      await extractImage(picked.fileName, picked.contentBase64);
    } catch (e) {
      setErrorMsg(e instanceof Error ? e.message : String(e));
    }
  };

  const handleImageFile = async (file: File) => {
    if (!isSupportedImageFile(file)) {
      setErrorMsg("请拖入 PNG / JPG / WEBP / HEIC 图片文件");
      return;
    }
    const b64 = await fileToBase64(file);
    await extractImage(file.name || "clipboard.png", b64);
  };

  const handlePaste = (e: React.ClipboardEvent) => {
    const items = e.clipboardData?.items;
    if (!items) return;
    for (const item of Array.from(items)) {
      if (item.type.startsWith("image/")) {
        const file = item.getAsFile();
        if (file) {
          e.preventDefault();
          void handleImageFile(file);
          return;
        }
      }
    }
  };

  const pickRecommendedBoard = (kind: string): Board | undefined => {
    return (
      store.boards.find((b) => b.kind === kind) ??
      store.boards.find((b) => b.id === store.data.defaultBoardID) ??
      store.boards[0]
    );
  };

  const runParse = async () => {
    if (busy || !text.trim()) return;
    setProdRows([]);
    setProdWarnings([]);
    setCardDraft(null);
    setParsedFingerprint(null);
    setBusy(true);
    setErrorMsg("");
    setProgress(cardMode ? "正在通过 AI 提取卡片信息…" : "正在通过 AI 解析报产明细…");
    try {
      if (cardMode) {
        const draft = await cadenceAPI.aiParseCardText({
          text,
          instruction,
        });
        setCardDraft(draft);
        const rec = pickRecommendedBoard(draft.boardKind);
        setTargetBoardID(rec?.id ?? "");
      } else {
        const res = await cadenceAPI.aiParseProductionText({
          text,
          defaultOrderID: store.selectedOrder?.id ?? activeOrders[0]?.id ?? "",
          instruction,
        });
        setProdWarnings(res.warnings ?? []);
        setProdRows(
          res.lines.map((line) => ({
            source: line,
            included: line.included,
            targetKey:
              line.matchedOrderID && line.matchedItemID
                ? `${line.matchedOrderID}::${line.matchedItemID}`
                : "",
            amount: inputQty(line.quantity),
          }))
        );
      }
      setParsedFingerprint(fingerprint);
    } catch (e) {
      setErrorMsg(e instanceof Error ? e.message : String(e));
    } finally {
      setBusy(false);
      setProgress("");
    }
  };

  const buildCardFromDraft = (): Card | null => {
    if (stale || !cardDraft) return null;
    const board =
      store.boards.find((b) => b.id === targetBoardID) ??
      pickRecommendedBoard(cardDraft.boardKind);
    if (!board) return null;
    const firstStage = store.data.stages
      .filter((s) => s.boardID === board.id)
      .sort((a, b) => a.order - b.order)[0];
    if (!firstStage) return null;

    const card = newEmptyCard(board.id, firstStage.id);
    card.title = cardDraft.title.trim();
    card.client = cardDraft.client.trim();
    card.brand = cardDraft.brand.trim();
    card.priority = cardDraft.priority || "medium";
    card.due = cardDraft.due;
    card.tags = cardDraft.tags ?? [];
    card.notes = cardDraft.notes ?? "";
    card.items = (cardDraft.items ?? []).map((t) => ({
      id: newUUID(),
      title: t,
      done: false,
    }));
    return card;
  };

  const productionLock = useRef(false);
  const commitProduction = async () => {
    if (stale || !prodReview.valid || busy || productionLock.current) return;
    productionLock.current = true;
    setBusy(true);
    setErrorMsg("");
    try {
      const grouped = new Map<string, Record<string, number>>();
      for (const row of prodReview.selected) {
        const opt = optionMap.get(row.targetKey);
        const qty = parseQty(row.amount) ?? 0;
        if (!opt || qty <= 0) {
          setErrorMsg("报产明细已变化，请重新确认。");
          return;
        }
        const bucket = grouped.get(opt.orderID) ?? {};
        bucket[opt.item.id] = (bucket[opt.item.id] ?? 0) + qty;
        grouped.set(opt.orderID, bucket);
      }
      const entries = Array.from(grouped, ([orderID, quantities]) => ({ orderID, quantities }));
      if (!(await store.recordProductionBatch(entries))) return;
      store.showNotice(`已登记 ${prodReview.selected.length} 笔报产（共 ${formatQty(prodReview.totalQty)}）`);
      onClose();
    } finally {
      productionLock.current = false;
      setBusy(false);
    }
  };

  const commitCardDirect = async () => {
    const card = buildCardFromDraft();
    if (!card || busy) return;
    setBusy(true);
    try {
      const ok = await store.saveCardDraft(card, true);
      if (ok) {
        store.showNotice(`已创建卡片「${card.title}」`);
        onClose();
      }
    } finally {
      setBusy(false);
    }
  };

  const openCardInEditor = async () => {
    const card = buildCardFromDraft();
    if (!card) return;
    if (await store.setEditorCard(card)) onClose();
  };

  const hasResult = cardMode ? Boolean(cardDraft) : prodRows.length > 0;

  return (
    <BoardDialog
      changed={text.trim() !== "" || instruction.trim() !== "" || parsedFingerprint !== null}
      discardOnly
      onClose={onClose}
      widthClass="w-[680px]"
    >
      {({ requestClose }) => (
        <FileDropzone
          accept={IMAGE_ACCEPT}
          noClick
          noPaste
          onDropFiles={(files) => { if (files[0]) void handleImageFile(files[0]); }}
          onReject={(msg) => setErrorMsg(msg)}
        >
          {({ isDragActive, isDragReject }) => (
            <div
              className="flex flex-col max-h-[82vh]"
              onPaste={handlePaste}
            >
              {/* Header */}
              <div className="px-5 py-3.5 border-b border-[var(--hairline)] flex items-center gap-3 shrink-0">
                <div className="h-8 w-8 rounded-[9px] bg-[var(--accent-soft)] text-[var(--accent)] flex items-center justify-center shrink-0">
                  <Sparkles className="h-4 w-4" />
                </div>
                <div className="min-w-0 flex-1">
                  <h3 className="text-[15px] font-semibold leading-tight">AI 快捷助手</h3>
                  <p className="text-[11.5px] text-[var(--text-secondary)] mt-0.5">
                    支持直接粘贴聊天文字、截图（⌘V）或拖入车间/客户单据照片
                  </p>
                </div>
                <div className="w-[188px]">
                  <BoardSegments
                    first="快捷报产"
                    second="快捷建卡"
                    value={cardMode}
                    onChange={(v) => {
                      setCardMode(v);
                      setErrorMsg("");
                    }}
                  />
                </div>
              </div>

              {/* Body */}
              <div className="flex-1 min-h-0 overflow-y-auto px-5 py-4 flex flex-col gap-3.5">
                {missingKey && (
                  <div className="flex items-center justify-between gap-2 rounded-[9px] bg-orange-500/10 border border-orange-500/25 px-3 py-2 text-[12px] text-orange-600 dark:text-orange-400">
                    <span>尚未配置 AI API Key，请前往「设置 → AI 解析」配置。</span>
                    <button
                      type="button"
                      onClick={() => {
                        onClose();
                        store.openSettings(null, "ai");
                      }}
                      className="font-semibold hover:underline cursor-pointer shrink-0"
                    >
                      去配置
                    </button>
                  </div>
                )}

                {/* Input & Image Drop Area */}
                <div
                  className={`rounded-[10px] border p-3 flex flex-col gap-2.5 transition-colors ${
                    isDragReject ? "border-red-500 bg-red-500/10" : isDragActive
                      ? "border-dashed border-[var(--accent)] bg-[var(--accent-soft)]/35"
                      : "border-[var(--hairline)] bg-[var(--bg-surface-subtle)]/60"
                  }`}
                >
                  <textarea
                    value={text}
                    onChange={(e) => setText(e.target.value)}
                    rows={hasResult ? 3 : 5}
                    placeholder={
                      cardMode
                        ? "粘贴客户邮件、微信需求或按 ⌘V 粘贴截图，例如：\n「客户精硕急需 FX1 黑色样品 2 套，下周五前寄顺丰，需核对尺码与外箱贴纸」"
                        : "粘贴车间报产消息、或按 ⌘V 粘贴/拖入报产单照片，例如：\n「PO-2026-01 今天完工 FX1 后胸壳 L码 120件，FA30 护肘 80件」"
                    }
                    className="w-full resize-none bg-transparent text-[13px] leading-relaxed outline-none placeholder:text-[var(--text-tertiary)]"
                  />
                  <div className="flex items-center gap-2 flex-wrap">
                    <BoardTooltip content="选择单据图片进行识别">
                      <BoardButton size="xs" disabled={busy} onClick={() => void handlePickImage()}>
                        <ImagePlus className="h-3.5 w-3.5" />
                        <span>拍照 / 选图识字</span>
                      </BoardButton>
                    </BoardTooltip>
                    <span className="inline-flex items-center gap-1 text-[11.5px] text-[var(--text-tertiary)]">
                      <ClipboardPaste className="h-3 w-3" />
                      <span>支持 ⌘V 直接粘贴截图或拖入图片</span>
                    </span>
                    <div className="flex-1" />
                    <div className="w-[180px]">
                      <DialogInput
                        value={instruction}
                        onChange={(e) => setInstruction(e.target.value)}
                        placeholder="可选整理指令（如双转PCS）"
                        className="h-[26px] text-[12px]"
                      />
                    </div>
                    <BoardButton
                      primary
                      size="xs"
                      disabled={busy || missingKey || !text.trim() || (!cardMode && activeOrders.length === 0)}
                      onClick={() => void runParse()}
                    >
                      {busy ? <Loader2 className="h-3.5 w-3.5 animate-spin" /> : <Sparkles className="h-3.5 w-3.5" />}
                      <span>{busy ? progress || "处理中…" : "AI 解析"}</span>
                    </BoardButton>
                  </div>
                  {ocrHint && (
                    <div className="flex items-center justify-between text-[11.5px] text-emerald-600 dark:text-emerald-400">
                      <span>{ocrHint}</span>
                      <BoardTooltip content="关闭识别提示">
                        <button
                          type="button"
                          aria-label="关闭识别提示"
                          onClick={() => setOcrHint("")}
                          className="text-[var(--text-tertiary)] hover:text-[var(--text-primary)] cursor-pointer"
                        >
                          <X className="h-3 w-3" />
                        </button>
                      </BoardTooltip>
                    </div>
                  )}
                </div>

                {stale && (
                  <p role="alert" className="text-[12px] text-orange-600 dark:text-orange-400">
                    输入已变更，当前预览已过期，请重新点击 AI 解析
                  </p>
                )}
                {errorMsg && (
                  <div className="flex items-start gap-2 rounded-[9px] bg-red-500/10 border border-red-500/25 px-3 py-2 text-[12px] text-red-600 dark:text-red-400">
                    <AlertTriangle className="h-3.5 w-3.5 shrink-0 mt-0.5" />
                    <span>{errorMsg}</span>
                  </div>
                )}

                {/* Mode A: Production Results */}
                {!cardMode && prodWarnings.length > 0 && (
                  <div className="rounded-[9px] bg-orange-500/8 border border-orange-500/20 px-3 py-2 text-[12px] text-orange-600 dark:text-orange-400 flex flex-col gap-1">
                    {prodWarnings.map((w, i) => (
                      <div key={i}>• {w}</div>
                    ))}
                  </div>
                )}

                {!cardMode && prodRows.length > 0 && (
                  <div className="flex flex-col gap-2">
                    <div className="flex items-center justify-between text-[12px] text-[var(--text-secondary)]">
                      <span>识别到 {prodRows.length} 条报产记录（勾选后确认入账）</span>
                      <span className="tabular-nums font-medium text-[var(--text-primary)]">
                        本次合计：{formatQty(prodReview.totalQty)}
                      </span>
                    </div>
                    <div className="rounded-[10px] border border-[var(--hairline)] divide-y divide-[var(--hairline)] overflow-hidden">
                      {prodRows.map((row, idx) => {
                        const opt = optionMap.get(row.targetKey);
                        const qty = parseQty(row.amount) ?? 0;
                        const over = opt ? prodReview.excessive.has(opt.item.id) : false;
                        return (
                          <div
                            key={row.source.id}
                            className={`px-3 py-2.5 flex items-center gap-2.5 text-[12.5px] ${
                              row.included ? "bg-[var(--bg-surface)]" : "bg-[var(--bg-surface-subtle)]/50 opacity-60"
                            }`}
                          >
                            <BoardCheckbox
                              checked={row.included}
                              onChange={(v) =>
                                setProdRows((prev) =>
                                  prev.map((r, i) => (i === idx ? { ...r, included: v } : r))
                                )
                              }
                            />
                            <div className="min-w-0 flex-1 flex flex-col gap-1">
                              <div className="flex items-center gap-1.5 text-[11.5px] text-[var(--text-secondary)]">
                                <span className="truncate">
                                  原文：{row.source.sourcePO ? `[${row.source.sourcePO}] ` : ""}
                                  {row.source.sourceModel}
                                  {row.source.sourceSpec ? ` · ${row.source.sourceSpec}` : ""}
                                </span>
                                {row.source.confidence && (
                                  <Badge tone={row.source.confidence === "high" ? "green" : "orange"}>
                                    {row.source.confidence === "high" ? "高置信" : "需核对"}
                                  </Badge>
                                )}
                              </div>
                              <select
                                value={row.targetKey}
                                onChange={(e) =>
                                  setProdRows((prev) =>
                                    prev.map((r, i) =>
                                      i === idx ? { ...r, targetKey: e.target.value } : r
                                    )
                                  )
                                }
                                className="h-[28px] w-full rounded-[7px] border border-[var(--hairline-strong)] bg-[var(--bg-panel)] px-2 text-[12px] outline-none"
                              >
                                <option value="">请选择匹配的订单明细…</option>
                                {itemOptions.map((o) => (
                                  <option key={o.key} value={o.key}>
                                    {o.title}（待产 {formatQty(itemPending(o.item))}）
                                  </option>
                                ))}
                              </select>
                              {over && opt && (
                                <div className="text-[11px] text-red-500">
                                  超产预警：已产 {formatQty(opt.item.produced)} + 本次 {formatQty(qty)} 超过订购数 {formatQty(opt.item.ordered)}
                                </div>
                              )}
                            </div>
                            <div className="w-[86px] shrink-0 flex items-center gap-1">
                              <DialogInput
                                value={row.amount}
                                onChange={(e) =>
                                  setProdRows((prev) =>
                                    prev.map((r, i) => (i === idx ? { ...r, amount: e.target.value } : r))
                                  )
                                }
                                className="h-[28px] text-right tabular-nums"
                              />
                              <span className="text-[11.5px] text-[var(--text-secondary)] shrink-0">
                                {opt?.item.unit || row.source.unit || "件"}
                              </span>
                            </div>
                          </div>
                        );
                      })}
                    </div>
                  </div>
                )}

                {/* Mode B: Card Draft Preview */}
                {cardMode && cardDraft && (
                  <div className="rounded-[10px] border border-[var(--hairline)] bg-[var(--bg-surface)] p-4 flex flex-col gap-3">
                    <div className="flex items-start justify-between gap-3">
                      <div className="min-w-0 flex-1">
                        <div className="text-[14.5px] font-semibold">{cardDraft.title}</div>
                        <div className="flex items-center gap-1.5 flex-wrap mt-1.5">
                          {cardDraft.client && <Badge tone="blue">客户：{cardDraft.client}</Badge>}
                          {cardDraft.brand && <Badge tone="secondary">品牌：{cardDraft.brand}</Badge>}
                          <Badge tone={cardDraft.priority === "urgent" ? "red" : cardDraft.priority === "high" ? "orange" : "secondary"}>
                            优先级：{priorityInfo(cardDraft.priority).label}
                          </Badge>
                          {cardDraft.due && <Badge tone="orange">交期：{formatISODay(cardDraft.due)}</Badge>}
                          {(cardDraft.tags ?? []).map((t) => (
                            <Badge key={t} tone="secondary">#{t}</Badge>
                          ))}
                        </div>
                      </div>
                      <div className="w-[152px] shrink-0">
                        <select
                          value={targetBoardID}
                          onChange={(e) => setTargetBoardID(e.target.value)}
                          className="h-[28px] w-full rounded-[7px] border border-[var(--hairline-strong)] bg-[var(--bg-panel)] px-2 text-[12px] outline-none"
                        >
                          {store.boards.map((b) => (
                            <option key={b.id} value={b.id}>
                              放入：{b.name}
                            </option>
                          ))}
                        </select>
                      </div>
                    </div>
                    {cardDraft.notes && (
                      <div className="rounded-[8px] bg-[var(--bg-surface-subtle)] px-3 py-2 text-[12px] text-[var(--text-secondary)] whitespace-pre-wrap">
                        {cardDraft.notes}
                      </div>
                    )}
                    {(cardDraft.items ?? []).length > 0 && (
                      <div className="flex flex-col gap-1">
                        <div className="text-[11.5px] font-medium text-[var(--text-secondary)]">跟进清单</div>
                        {cardDraft.items.map((it, idx) => (
                          <div key={idx} className="flex items-center gap-1.5 text-[12.5px]">
                            <CheckCircle2 className="h-3.5 w-3.5 text-[var(--text-tertiary)] shrink-0" />
                            <span>{it}</span>
                          </div>
                        ))}
                      </div>
                    )}
                    {(cardDraft.warnings ?? []).length > 0 && (
                      <div className="text-[11.5px] text-orange-500">
                        {cardDraft.warnings.map((w, i) => (
                          <div key={i}>• {w}</div>
                        ))}
                      </div>
                    )}
                  </div>
                )}
              </div>

              {/* Footer */}
              <div className="px-5 py-3 border-t border-[var(--hairline)] flex items-center justify-end gap-2 shrink-0">
                <BoardButton onClick={requestClose}>关闭</BoardButton>
                {cardMode && cardDraft && (
                  <>
                    <BoardButton disabled={busy || stale} onClick={openCardInEditor}>在编辑器中微调…</BoardButton>
                    <BoardButton primary disabled={busy || stale} onClick={() => void commitCardDirect()}>
                      一键创建卡片
                    </BoardButton>
                  </>
                )}
                {!cardMode && prodRows.length > 0 && (
                  <BoardButton primary disabled={!prodReview.valid || busy || stale} onClick={() => void commitProduction()}>
                    确认登记报产
                  </BoardButton>
                )}
              </div>
            </div>
          )}
        </FileDropzone>
      )}
    </BoardDialog>
  );
}
