import { useSortableTable } from "../components/SortableTable";
import { FileDropzone, SPREADSHEET_AND_IMAGE_ACCEPT } from "../components/FileDropzone";
import { BoardTooltip } from "../components/BoardTooltip";
import React, { useEffect, useMemo, useState } from "react";
import { AlertTriangle, Download, ImagePlus, Loader2 } from "lucide-react";
import { isSupportedImageFile } from "./AIQuickAssistant";
import {
  cadenceAPI,
  desktopAPI,
  fileToBase64,
  type ImportSheet,
  type OrderItem,
  type ParsedShipment,
  type ParsedShipmentLine,
  type ProductionOrder,
  type ShipmentLineInput,
  type ShipmentParseBatch,
} from "../api/client";
import { useStore } from "../state/store";
import { BoardDialog } from "../components/BoardDialog";
import { BoardDatePicker } from "../components/BoardDatePicker";
import {
  Badge,
  BoardButton,
  BoardCheckbox,
  BoardSegments,
  DialogInput,
} from "../components/Controls";
import { shipmentUnitMismatch } from "../utils/shipmentUnits";
import { formatQty, hasPositiveQty, inputQty, itemShipped, itemTitle, newUUID, parseQty, remainingQty } from "../utils/format";

interface DraftShipmentRow {
  source: ParsedShipmentLine;
  included: boolean;
  targetKey: string; // `${orderID}::${itemID}` or ""
  amount: string;
}

export function ShipmentImportSheet({
  order,
  onClose,
}: {
  order: ProductionOrder;
  onClose: () => void;
}) {
  const store = useStore();
  const [paste, setPaste] = useState(false);
  const [pasted, setPasted] = useState("");
  const [instruction, setInstruction] = useState("");
  const [sheets, setSheets] = useState<ImportSheet[]>([]);
  const [sheetIndex, setSheetIndex] = useState(0);
  const [allSheets, setAllSheets] = useState(false);
  const [fileName, setFileName] = useState("");
  const [fileHash, setFileHash] = useState("");
  const [duplicateWarning, setDuplicateWarning] = useState("");
  const [missingKey, setMissingKey] = useState(false);
  const [busy, setBusy] = useState(false);
  const [progress, setProgress] = useState("");
  const [message, setMessage] = useState("");
  const [warnings, setWarnings] = useState<string[]>([]);
  const [failed, setFailed] = useState<ShipmentParseBatch | null>(null);

  const [verifiedUnits, setVerifiedUnits] = useState<string | null>(null);
  const [rows, setRows] = useState<DraftShipmentRow[]>([]);
  const [batchNumber, setBatchNumber] = useState("");
  const [shippedAt, setShippedAt] = useState<string | undefined>(undefined);
  const [notes, setNotes] = useState("");
  const [autoProduce, setAutoProduce] = useState(true);

  useEffect(() => {
    void cadenceAPI.getDeepSeekKeyStatus().then((st) => setMissingKey(st.source === "none"));
  }, []);

  // Candidate active orders with current order first
  const candidateOrders = useMemo(() => {
    const active = store.data.orders.filter((o) => !o.archived && o.items.length > 0);
    const idx = active.findIndex((o) => o.id === order.id);
    if (idx > 0) {
      const [cur] = active.splice(idx, 1);
      if (cur) active.unshift(cur);
    }
    return active;
  }, [store.data.orders, order.id]);

  // Duplicate shipment check
  useEffect(() => {
    let cancelled = false;
    const h = paste ? "" : fileHash;
    const txt = paste ? pasted : "";
    if (!h && !txt.trim()) {
      setDuplicateWarning("");
      return;
    }
    const timer = window.setTimeout(() => {
      void cadenceAPI.checkDuplicateShipment(h, txt).then((warn) => {
        if (!cancelled) setDuplicateWarning(warn);
      });
    }, 200);
    return () => {
      cancelled = true;
      window.clearTimeout(timer);
    };
  }, [paste, fileHash, pasted]);

  // Flatten all order item options
  const options = useMemo(() => {
    const list: { key: string; orderID: string; po: string; item: OrderItem; title: string }[] = [];
    for (const o of candidateOrders) {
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
  }, [candidateOrders]);

  const optionMap = useMemo(() => new Map(options.map((o) => [o.key, o])), [options]);

  // Live validation & totals
  const review = useMemo(() => {
    const selected = rows.filter((r) => r.included);
    const totals = new Map<string, number>();
    const orderIDs = new Set<string>();
    const mismatches = new Set<DraftShipmentRow>();
    let total = 0;
    let valid = true;

    for (const row of selected) {
      const qty = Math.max(0, parseQty(row.amount) ?? 0);
      total += qty;
      const opt = optionMap.get(row.targetKey);
      if (shipmentUnitMismatch(row.source.unit, opt?.item.unit)) mismatches.add(row);
      if (!Number.isFinite(qty) || qty <= 0 || !opt) {
        valid = false;
        continue;
      }
      orderIDs.add(opt.orderID);
      totals.set(row.targetKey, (totals.get(row.targetKey) ?? 0) + qty);
    }

    const excessive = new Set<string>();
    const insufficient = new Set<string>();
    let shortage = 0;
    for (const [key, qty] of totals.entries()) {
      const opt = optionMap.get(key);
      if (!opt) continue;
      const nextShipped = itemShipped(opt.item) + qty;
      if (hasPositiveQty(nextShipped - opt.item.ordered)) {
        excessive.add(opt.item.id);
      } else if (hasPositiveQty(nextShipped - opt.item.produced)) {
        insufficient.add(opt.item.id);
        shortage += nextShipped - opt.item.produced;
      }
    }
    valid = valid && selected.length > 0 && excessive.size === 0 && Number.isFinite(total);
    const unitKey = JSON.stringify(rows.flatMap((row, index) => mismatches.has(row) ? [
      [index, row.source.unit, row.targetKey, optionMap.get(row.targetKey)?.item.unit, row.amount],
    ] : []));
    return { selected, orderIDs, total, shortage, excessive, insufficient, valid, mismatches, unitKey };
  }, [rows, optionMap]);

  useEffect(() => setVerifiedUnits(null), [review.unitKey]);

  const canSave =
    !busy &&
    batchNumber.trim() !== "" &&
    Boolean(shippedAt) &&
    review.valid &&
    (!review.mismatches.size || verifiedUnits === review.unitKey) &&
    (autoProduce || review.shortage === 0);

  const loadBrowserFile = async (file: File) => {
    setBusy(true);
    setMessage("");
    setFailed(null);
    setWarnings([]);
    if (isSupportedImageFile(file)) {
      setProgress("正在识别出货单图片文字…");
      try {
        const b64 = await fileToBase64(file);
        const ocr = await cadenceAPI.extractImageText({
          fileName: file.name || "shipment-image.png",
          contentBase64: b64,
        });
        setPaste(true);
        setPasted((prev) => (prev.trim() ? `${prev.trim()}\n${ocr.text}` : ocr.text));
        setFileName(file.name);
        store.showNotice(`已通过 ${ocr.engine} 识别出货单图片`);
      } catch (e) {
        setMessage(e instanceof Error ? e.message : String(e));
      } finally {
        setBusy(false);
        setProgress("");
      }
      return;
    }
    setProgress("正在读取表格…");
    try {
      const b64 = await fileToBase64(file);
      const res = await cadenceAPI.parseUploadedFile(file.name, b64);
      setSheets(res.sheets);
      setFileName(res.fileName);
      setFileHash(res.contentHash);
      setSheetIndex(0);
      setAllSheets(false);
      setBatchNumber("");
      setShippedAt(undefined);
      setNotes("");
    } catch (e) {
      setMessage(e instanceof Error ? e.message : String(e));
    } finally {
      setBusy(false);
      setProgress("");
    }
  };

  const pickImageForOCR = async () => {
    if (busy) return;
    try {
      const picked = await desktopAPI.pickImage();
      if (!picked) return;
      setBusy(true);
      setMessage("");
      setFailed(null);
      setWarnings([]);
      setProgress("正在识别出货单图片文字…");
      const ocr = await cadenceAPI.extractImageText(picked);
      setPaste(true);
      setPasted((prev) => (prev.trim() ? `${prev.trim()}\n${ocr.text}` : ocr.text));
      setFileName(picked.fileName);
      store.showNotice(`已通过 ${ocr.engine} 识别出货单图片`);
    } catch (e) {
      setMessage(e instanceof Error ? e.message : String(e));
    } finally {
      setBusy(false);
      setProgress("");
    }
  };

  const chooseFile = async () => {
    if (store.desktopInfo.isDesktop) {
      try {
        const path = await desktopAPI.pickSpreadsheet();
        if (!path) return;
        setBusy(true);
        setMessage("");
        setFailed(null);
        setWarnings([]);
        setProgress("正在读取表格…");
        const res = await cadenceAPI.parseLocalFile(path);
        setSheets(res.sheets);
        setFileName(res.fileName);
        setFileHash(res.contentHash);
        setSheetIndex(0);
        setAllSheets(false);
        setBatchNumber("");
        setShippedAt(undefined);
        setNotes("");
      } catch (e) {
        setMessage(e instanceof Error ? e.message : String(e));
      } finally {
        setBusy(false);
        setProgress("");
      }
      return;
    }
  };

  const applyParsedShipment = (sh: ParsedShipment, preserveHeader = false) => {
    const dt = sh.shippedAt ?? new Date().toISOString();
    let num = sh.batchNumber.trim();
    if (!num && !paste && fileName) {
      num = fileName.replace(/\.[^.]+$/, "");
    }
    if (!num) {
      const d = new Date(dt);
      const stamp = `${String(d.getFullYear()).slice(-2)}${String(d.getMonth() + 1).padStart(
        2,
        "0"
      )}${String(d.getDate()).padStart(2, "0")}`;
      num = `SH-${stamp}-${newUUID().slice(0, 4)}`;
    }
    if (!preserveHeader || !batchNumber) setBatchNumber(num);
    if (!preserveHeader || !shippedAt) setShippedAt(dt);
    if (!preserveHeader) setNotes(sh.notes || "");
    else if (!notes && sh.notes) setNotes(sh.notes);
    setVerifiedUnits(null);
    setRows(
      sh.lines.map((line) => ({
        source: line,
        included: line.included,
        targetKey:
          line.matchedOrderID && line.matchedItemID
            ? `${line.matchedOrderID}::${line.matchedItemID}`
            : "",
        amount: inputQty(line.quantity),
      }))
    );
  };

  const recognize = async (retry?: ShipmentParseBatch) => {
    if (busy) return;
    const keyStatus = await cadenceAPI.getDeepSeekKeyStatus();
    if (keyStatus.source === "none") {
      setMissingKey(true);
      return;
    }
    setBusy(true);
    setMessage("");
    setProgress(retry ? "正在重试失败分片…" : "正在通过 AI 解析出货…");
    try {
      if (paste) {
        const res = await cadenceAPI.aiParseShipmentText({
          text: pasted,
          orders: candidateOrders,
          defaultOrderID: order.id,
          fileName: "",
          instruction,
        });
        setWarnings(res.warnings ?? []);
        applyParsedShipment(res.shipment);
      } else {
        const res = retry
          ? await cadenceAPI.aiRetryShipmentBatch(retry)
          : await cadenceAPI.aiParseShipmentSheets({
              sheets: allSheets ? sheets : [sheets[sheetIndex]!],
              orders: candidateOrders,
              defaultOrderID: order.id,
              fileName,
              instruction,
            });
        setFailed(res.failures && res.failures.length > 0 ? res : null);
        setWarnings(res.warnings ?? []);
        applyParsedShipment(res.shipment, Boolean(retry));
      }
    } catch (e) {
      setMessage(e instanceof Error ? e.message : String(e));
    } finally {
      setBusy(false);
      setProgress("");
    }
  };

  const save = async () => {
    if (!canSave) return;
    setBusy(true);
    setMessage("");
    try {
      let hash = fileHash;
      if (paste && pasted.trim()) {
        hash = await cadenceAPI.computeTextHash(pasted);
      }
      const allocations: ShipmentLineInput[] = review.selected.map((row) => {
        const opt = optionMap.get(row.targetKey)!;
        const auto =
          opt.orderID === row.source.matchedOrderID && opt.item.id === row.source.matchedItemID;
        return {
          orderID: opt.orderID,
          itemID: opt.item.id,
          quantity: Math.max(0, parseQty(row.amount) ?? 0),
          mode: auto ? "ai" : "manual",
          notes: row.source.notes,
        };
      });
      await store.writeSnapshot(() => cadenceAPI.importShipments({
        batch: {
          id: newUUID(),
          number: batchNumber.trim(),
          client: order.client,
          shippedAt,
          sourceName: paste ? undefined : fileName || undefined,
          sourceHash: hash || undefined,
          notes: notes.trim(),
          created: new Date().toISOString(),
        },
        allocations,
        orders: candidateOrders,
        autoProduce,
      }));
      onClose();
    } catch (e) {
      setMessage(e instanceof Error ? e.message : String(e));
    } finally {
      setBusy(false);
    }
  };
  const statusOf = (row: DraftShipmentRow) => {
    const item = optionMap.get(row.targetKey)?.item;
    if (!row.included) return "未选";
    if ((parseQty(row.amount) ?? 0) <= 0) return "数量无效";
    if (!item) return "未匹配";
    if (review.excessive.has(item.id)) return "超欠货";
    if (review.insufficient.has(item.id)) return "库存不足";
    return review.mismatches.has(row) ? "单位不一致" : "正常";
  };
  const reconciliation = useSortableTable(rows, [
    { id: "included", header: " ", enableSorting: false },
    { id: "source", header: "来源 PO · 型号 / 规格", sortFn: "alphanumeric",
      accessorFn: (r) => [r.source.sourcePO || optionMap.get(r.targetKey)?.po, r.source.sourceCode, r.source.sourceSpec].join(" ") },
    { id: "target", header: "目标订单明细", enableSorting: false },
    { id: "amount", header: "出货数量", accessorFn: (r) => parseQty(r.amount) ?? 0, sortFn: "basic" },
    { id: "unit", header: "入账单位", accessorFn: (r) => optionMap.get(r.targetKey)?.item.unit ?? "", sortFn: "alphanumeric" },
    { id: "status", header: "状态", accessorFn: statusOf, sortFn: "alphanumeric" },
  ], (r) => r.source.id);

  return (
    <BoardDialog
      changed={rows.length > 0 || pasted.trim() !== "" || instruction.trim() !== "" || sheets.length > 0}
      discardOnly
      onClose={onClose}
      widthClass={rows.length === 0 ? "w-[510px]" : "w-[850px]"}
    >
      {({ requestClose }) => (<>
      <div className="p-5 flex flex-col gap-3 max-h-[85vh] overflow-hidden">
        {/* Header */}
        <div className="flex items-center gap-2">
          <h3 className="text-[15px] font-semibold">
            {rows.length === 0 ? "导入出货" : "核对出货明细"}
          </h3>
          <Badge tone="blue">{order.po}</Badge>
          <div className="flex-1" />
          {busy ? (
            <span className="inline-flex items-center gap-1.5 text-[12px] text-[var(--text-secondary)]">
              <Loader2 className="h-3.5 w-3.5 animate-spin" />
              {progress}
            </span>
          ) : (
            rows.length > 0 && (
              <BoardButton
                size="sm"
                onClick={() => {
                  setRows([]);
                  setFailed(null);
                  setWarnings([]);
                  setMessage("");
                  setBatchNumber("");
                  setShippedAt(undefined);
                  setNotes("");
                }}
              >
                返回修改
              </BoardButton>
            )
          )}
          <BoardButton size="sm" onClick={requestClose}>
            取消
          </BoardButton>
        </div>

        {missingKey && (
          <div className="flex items-center gap-2 text-[12px]">
            <span className="text-orange-500">未配置 API Key，出货解析需配置 AI 服务</span>
            <button
              type="button"
              onClick={() => {
                onClose();
                store.openSettings(null, "ai");
              }}
              className="text-[var(--accent)] hover:underline cursor-pointer"
            >
              前往设置
            </button>
          </div>
        )}

        {/* Duplicate shipment warning banner */}
        {duplicateWarning && (
          <div className="flex items-center gap-2 rounded-[8px] bg-orange-500/12 px-3 py-2 text-[12.5px] font-medium text-orange-500">
            <AlertTriangle className="h-4 w-4 shrink-0" />
            <span>{duplicateWarning}</span>
          </div>
        )}

        {message && (
          <div className="rounded-[8px] bg-red-500/10 px-3 py-2 text-[12px] text-red-500">
            {message}
          </div>
        )}

        {(warnings.length > 0 || (failed && failed.failures.length > 0)) && (
          <div className="flex items-center gap-2 rounded-[8px] bg-orange-500/10 px-3 py-2 text-[12px] text-orange-500">
            <div className="flex-1 max-h-14 overflow-y-auto whitespace-pre-line">
              {[
                ...(failed?.failures.map((f) => `分片 ${f.index + 1} 失败 · ${f.message}`) ?? []),
                ...warnings,
              ].join("\n")}
            </div>
            {failed && failed.failures.length > 0 && (
              <BoardButton size="xs" disabled={busy} onClick={() => void recognize(failed)}>
                重试失败分片
              </BoardButton>
            )}
          </div>
        )}

        {rows.length === 0 ? (
          <div className={`flex flex-col gap-3 ${busy ? "opacity-55 pointer-events-none" : ""}`}>
            <p className="text-[12.5px] text-[var(--text-secondary)]">
              支持单笔或多笔 PO 合并导入，自动匹配全部在制订单；未标注 PO 时优先归属当前订单
            </p>
            <BoardSegments
              first="上传表格"
              second="粘贴文本"
              value={paste}
              onChange={(v) => {
                setPaste(v);
                setMessage("");
              }}
            />
            <DialogInput
              value={instruction}
              onChange={(e) => setInstruction(e.target.value)}
              placeholder="整理指令（可选） · 如双转 PCS"
            />

            {paste ? (
              <div className="flex flex-col gap-2">
                <textarea
                  value={pasted}
                  onChange={(e) => setPasted(e.target.value)}
                  onPaste={(e) => {
                    const items = e.clipboardData?.items;
                    if (!items) return;
                    for (const item of Array.from(items)) {
                      if (item.type.startsWith("image/")) {
                        const f = item.getAsFile();
                        if (f) {
                          e.preventDefault();
                          void loadBrowserFile(f);
                          return;
                        }
                      }
                    }
                  }}
                  rows={7}
                  placeholder="粘贴出货明细文本，或按 ⌘V 直接粘贴包装单/出货单照片截图"
                  className="w-full rounded-[9px] bg-[var(--bg-surface-subtle)] p-3 text-[13px] outline-none border border-[var(--hairline)] focus:border-[var(--accent)]/60 resize-none"
                />
                <div className="flex justify-start">
                  <BoardButton size="xs" disabled={busy} onClick={() => void pickImageForOCR()}>
                    <ImagePlus className="h-3.5 w-3.5" />
                    <span>拍照 / 选图识字</span>
                  </BoardButton>
                </div>
              </div>
            ) : (
              <>
                <FileDropzone
                  accept={SPREADSHEET_AND_IMAGE_ACCEPT}
                  onNativeClick={store.desktopInfo.isDesktop ? () => void chooseFile() : undefined}
                  onDropFiles={(files) => { if (files[0]) void loadBrowserFile(files[0]); }}
                  onReject={(msg) => setMessage(msg)}
                  disabled={busy}
                >
                  {({ isDragActive: targeted, isDragReject }) => (
                    <div
                      className={`flex flex-col items-center justify-center gap-2.5 h-[160px] w-full rounded-[11px] border border-dashed cursor-pointer transition-colors ${
                        isDragReject ? "border-red-500 bg-red-500/10" : targeted
                          ? "border-[var(--accent)] bg-[var(--accent-soft)]/50"
                          : "border-[var(--accent)]/35 bg-[var(--bg-surface-subtle)]/40 hover:bg-[var(--bg-surface-subtle)]"
                      }`}
                    >
                      <div className="h-11 w-11 rounded-full bg-[var(--accent-soft)] flex items-center justify-center text-[var(--accent)]">
                        <Download className="h-5 w-5" />
                      </div>
                      <div className="text-[13.5px] font-semibold truncate max-w-[90%]">
                        {isDragReject ? "请拖入表格或图片" : fileName || "拖入出货明细表，或点击选择文件"}
                      </div>
                      <div className="text-[12px] text-[var(--text-secondary)]">
                        {fileName ? "点击或拖入新文件替换" : "XLSX · CSV · XLS · PNG/JPG 识图"}
                      </div>
                    </div>
                  )}
                </FileDropzone>

                {sheets.length > 1 && (
                  <div className="flex flex-col gap-2">
                    <BoardSegments
                      first="当前工作表"
                      second="全部工作表"
                      value={allSheets}
                      onChange={setAllSheets}
                    />
                    {!allSheets && (
                      <select
                        value={sheetIndex}
                        onChange={(e) => setSheetIndex(Number(e.target.value))}
                        className="h-[30px] rounded-[7px] bg-[var(--bg-surface-subtle)] px-2.5 text-[12.5px] outline-none"
                      >
                        {sheets.map((s, i) => (
                          <option key={i} value={i}>
                            {s.name}
                          </option>
                        ))}
                      </select>
                    )}
                  </div>
                )}
              </>
            )}

            <div className="flex justify-center">
              <BoardButton
                primary
                disabled={missingKey || (paste ? !pasted.trim() : sheets.length === 0) || busy}
                onClick={() => void recognize()}
              >
                AI 解析出货
              </BoardButton>
            </div>
            <p className="text-[11.5px] text-[var(--text-secondary)] text-center">
              AI 解析会将原文、文件名、指令及在制订单上下文发送至已配置的 API。
            </p>
          </div>
        ) : (
          <div className={`flex-1 min-h-0 flex flex-col gap-3 ${busy ? "opacity-55 pointer-events-none" : ""}`}>
            {/* Batch Header */}
            <div className="flex items-center gap-2 text-[12px] flex-wrap">
              <span>批次号</span>
              <DialogInput
                value={batchNumber}
                onChange={(e) => setBatchNumber(e.target.value)}
                placeholder="批次号"
                className="!w-[175px]"
              />
              <span>出货日期</span>
              <BoardDatePicker value={shippedAt} onChange={setShippedAt} />
              <DialogInput
                value={notes}
                onChange={(e) => setNotes(e.target.value)}
                placeholder="备注（可选）"
                className="flex-1 min-w-[140px]"
              />
            </div>

            <div className="flex-1 min-h-[220px] max-h-[300px] overflow-auto flex flex-col gap-1.5">
              <div className="sticky top-0 z-10 grid min-w-[720px] grid-cols-[24px_175px_1fr_92px_96px_84px] gap-2 px-2 py-1 bg-[var(--bg-panel)] text-[11.5px] text-[var(--text-secondary)]">
                {reconciliation.headers}
              </div>
              {reconciliation.rows.map(({ original: row, index: idx }) => {
                const selectedOpt = optionMap.get(row.targetKey);
                const item = selectedOpt?.item;
                const poLabel = row.source.sourcePO || selectedOpt?.po || "未标注 PO";
                const srcDesc = [row.source.sourceCode, row.source.sourceSpec]
                  .filter(Boolean)
                  .join(" · ");
                const mismatch = review.mismatches.has(row);
                const status = statusOf(row);
                const tone = status === "未选" ? "secondary" : status === "正常" ? "green"
                  : status === "数量无效" || status === "超欠货" ? "red" : "orange";

                return (
                  <div
                    key={row.source.id}
                    className="grid min-w-[720px] grid-cols-[24px_175px_1fr_92px_96px_84px] items-center gap-2 rounded-[9px] bg-[var(--bg-surface-subtle)] p-2 text-[12px]"
                  >
                    <BoardCheckbox
                      checked={row.included}
                      onChange={(inc) =>
                        setRows((prev) =>
                          prev.map((r, i) => (i === idx ? { ...r, included: inc } : r))
                        )
                      }
                    />
                    <div className="min-w-0 flex flex-col gap-0.5">
                      <Badge tone="blue" className="w-fit max-w-full truncate">
                        {poLabel}
                      </Badge>
                      <BoardTooltip content={srcDesc}>
                        <span className="truncate text-[11.5px]">
                          {srcDesc || "—"}
                        </span>
                      </BoardTooltip>
                    </div>
                    <select
                      value={row.targetKey}
                      onChange={(e) =>
                        setRows((prev) =>
                          prev.map((r, i) => (i === idx ? { ...r, targetKey: e.target.value } : r))
                        )
                      }
                      className="h-[30px] min-w-0 rounded-[6px] bg-[var(--bg-surface)] px-2 text-[12px] outline-none border border-[var(--hairline)]"
                    >
                      <option value="">未匹配（点击选择目标明细）</option>
                      {options.map((opt) => {
                        const rem = remainingQty(opt.item.ordered, itemShipped(opt.item));
                        return (
                          <option key={opt.key} value={opt.key}>
                            {opt.title} · 欠 {formatQty(rem)} {opt.item.unit}
                          </option>
                        );
                      })}
                    </select>
                    <DialogInput
                      value={row.amount}
                      onChange={(e) =>
                        setRows((prev) =>
                          prev.map((r, i) => (i === idx ? { ...r, amount: e.target.value } : r))
                        )
                      }
                      placeholder="数量"
                      className="!h-[30px] tabular-nums"
                    />
                    <span className="break-all text-[var(--text-secondary)]">
                      {item?.unit?.trim() || "—"}
                      {mismatch && <span className="block text-orange-500">来源：{row.source.unit}</span>}
                    </span>
                    <div className="flex flex-col items-center gap-1">
                      <Badge tone={tone}>{status}</Badge>
                      {mismatch && status !== "单位不一致" && <Badge tone="orange">单位不一致</Badge>}
                    </div>
                  </div>
                );
              })}
            </div>

            <div className="h-[1px] bg-[var(--hairline)]" />

            {review.mismatches.size > 0 && (
              <label className="inline-flex items-center gap-2 text-[12px] cursor-pointer">
                <BoardCheckbox
                  label="已按目标明细单位核对数量"
                  checked={verifiedUnits === review.unitKey}
                  onChange={(checked) => setVerifiedUnits(checked ? review.unitKey : null)}
                />
                已按目标明细单位核对数量
              </label>
            )}

            {/* Footer */}
            <div className="flex items-center gap-2.5 flex-wrap text-[12.5px]">
              {review.orderIDs.size > 1 && <span>涉及 {review.orderIDs.size} 个 PO ·</span>}
              <span className="tabular-nums">
                已选 {review.selected.length} 行 · 出货 {formatQty(review.total)}
              </span>
              <div className="flex-1" />
              {review.shortage > 0 && (
                <label className="inline-flex items-center gap-1.5 cursor-pointer text-[12px]">
                  <BoardCheckbox checked={autoProduce} onChange={setAutoProduce} />
                  <span>自动补齐缺失产量 (+{formatQty(review.shortage)})</span>
                </label>
              )}
              <BoardButton primary disabled={!canSave} onClick={() => void save()}>
                确认入账
              </BoardButton>
            </div>
          </div>
        )}
      </div>
      </>)}
    </BoardDialog>
  );
}
