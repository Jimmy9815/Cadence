import { useSortableTable } from "../components/SortableTable";
import { FileDropzone, SPREADSHEET_AND_IMAGE_ACCEPT } from "../components/FileDropzone";
import { BoardTooltip } from "../components/BoardTooltip";
import React, { useEffect, useMemo, useRef, useState } from "react";
import { AlertCircle, AlertTriangle, Download, ImagePlus, Loader2 } from "lucide-react";
import { isSupportedImageFile } from "./AIQuickAssistant";
import {
  cadenceAPI,
  desktopAPI,
  fileToBase64,
  type CommitOrderEntry,
  type ImportSheet,
  type ImportTemplate,
  type OrderImportMode,
  type OrderMapping,
  type OrderParseBatch,
  type ProductionOrder,
} from "../api/client";
import { useStore } from "../state/store";
import { BoardDialog } from "../components/BoardDialog";
import { BoardDropdown, DisclosureMark, PanelRow } from "../components/BoardDropdown";
import {
  Badge,
  BoardButton,
  BoardCheckbox,
  BoardSegments,
  DialogInput,
} from "../components/Controls";
import { OrderHeaderFields } from "./OrderDialogs";
import { OrderModelCell, OrderSpecCell } from "./OrderWorkspaceView";
import { formatDateTime, formatQty, itemDisplaySize, itemDisplayModel, itemDisplayCode, newUUID, orderMetrics } from "../utils/format";

const MAPPING_FIELDS = [
  "型号",
  "品名",
  "料号",
  "尺码 / 码数",
  "规格",
  "订购数",
  "单位",
  "备注",
  "PO 号",
  "客户",
  "品牌",
  "交付日期",
];

const IMPORT_MODES: { value: OrderImportMode; label: string }[] = [
  { value: "replace", label: "覆盖更新" },
  { value: "append", label: "追加明细" },
  { value: "create", label: "新建订单" },
];

interface SavedAIState {
  drafts: ProductionOrder[];
  active: number;
  excluded: string[];
  modes: Record<string, OrderImportMode>;
  targets: Record<string, string>;
  warnings: string[];
  batch: OrderParseBatch | null;
  index: number;
  allSheets: boolean;
  instruction: string;
}

export function OrderImportSheet({
  initialFile,
  onClose,
}: {
  initialFile?: File;
  onClose: () => void;
}) {
  const store = useStore();
  const [sheets, setSheets] = useState<ImportSheet[]>([]);
  const [sheetIndex, setSheetIndex] = useState(0);
  const [allSheets, setAllSheets] = useState(false);
  const [mapping, setMapping] = useState<OrderMapping>({ header: 0, columns: {}, labels: {} });
  const [drafts, setDrafts] = useState<ProductionOrder[]>([]);
  const [active, setActive] = useState(0);
  const [excluded, setExcluded] = useState<Set<string>>(new Set());
  const [modes, setModes] = useState<Record<string, OrderImportMode>>({});
  const [targets, setTargets] = useState<Record<string, string>>({});
  const [expandedMapping, setExpandedMapping] = useState(false);

  const [paste, setPaste] = useState(false);
  const [pasted, setPasted] = useState("");
  const [instruction, setInstruction] = useState("");
  const [usedAI, setUsedAI] = useState(false);
  const [warnings, setWarnings] = useState<string[]>([]);
  const [generate, setGenerate] = useState(true);
  const [busy, setBusy] = useState(false);
  const [progressText, setProgressText] = useState("");
  const [fileName, setFileName] = useState("");
  const [message, setMessage] = useState("");
  const [missingKey, setMissingKey] = useState(false);
  const [failedBatch, setFailedBatch] = useState<OrderParseBatch | null>(null);
  const [savedAI, setSavedAI] = useState<SavedAIState | null>(null);
  const [editingSizeIDs, setEditingSizeIDs] = useState<Set<string>>(new Set());
  const fileInputRef = useRef<HTMLInputElement>(null);
  const previewSeqRef = useRef(0);
  const [previewing, setPreviewing] = useState(false);
  const [previewError, setPreviewError] = useState("");
  const appliedClientRef = useRef("");

  useEffect(() => {
    void cadenceAPI.getDeepSeekKeyStatus().then((st) => {
      setMissingKey(store.preferences.aiImportEnabled && st.source === "none");
    });
  }, [store.preferences.aiImportEnabled]);

  useEffect(() => {
    if (initialFile) {
      void loadBrowserFile(initialFile);
    }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [initialFile]);

  const currentDraft = drafts[active];
  const selectedDrafts = drafts.filter((d) => !excluded.has(d.id));
  const getMatches = (order: ProductionOrder) =>
    store.data.orders.filter(
      (o) => o.po.trim().toLowerCase() === order.po.trim().toLowerCase()
    );

  const getExisting = (order: ProductionOrder): ProductionOrder | undefined => {
    const ms = getMatches(order);
    const existingOrderID = targets[order.id];
    return existingOrderID === undefined ? ms[0] : ms.find((m) => m.id === existingOrderID);
  };

  // An empty ID requires an explicit choice even if another order shares the PO.
  useEffect(() => {
    const missing = drafts.filter((d) => targets[d.id] && !getExisting(d));
    if (missing.length) {
      setTargets((prev) => ({ ...prev, ...Object.fromEntries(missing.map((d) => [d.id, ""])) }));
    }
  }, [drafts, targets, store.data.orders]);

  const invalidTarget = selectedDrafts.find((d) => targets[d.id] !== undefined && !getExisting(d));
  const valid =
    !busy && !previewing && !previewError && !invalidTarget &&
    selectedDrafts.length > 0 &&
    selectedDrafts.every((d) => d.po.trim() !== "" && d.items.length > 0);

  const submitTitle = useMemo(() => {
    if (selectedDrafts.length === 1) {
      const m = modes[selectedDrafts[0]!.id] ?? "create";
      if (m === "replace") return "覆盖更新";
      if (m === "append") return "追加明细";
      return "新建订单";
    }
    return `导入 ${selectedDrafts.length} 笔订单`;
  }, [selectedDrafts, modes]);

  const resetDrafts = (nextOrders: ProductionOrder[], ai: boolean) => {
    setActive(0);
    setDrafts(nextOrders);
    setPreviewError("");
    setUsedAI(ai);
    setWarnings([]);
    setExcluded(new Set());
    setTargets({});
    setModes({});
    setFailedBatch(null);
  };

  // Only the latest request may publish drafts, report failure or unlock submission.
  const runPreview = async (load: () => Promise<() => void>) => {
    const seq = ++previewSeqRef.current;
    setPreviewing(true);
    try {
      const publish = await load();
      if (seq === previewSeqRef.current) publish();
    } catch (e) {
      if (seq === previewSeqRef.current) {
        setPreviewError("预览失败，请重新预览：" + (e instanceof Error ? e.message : String(e)));
      }
    } finally {
      if (seq === previewSeqRef.current) setPreviewing(false);
    }
  };

  const applyLocalSheet = async (parsedSheets: ImportSheet[], idx: number, baseName: string) => {
    const sh = parsedSheets[idx];
    if (!sh) return;
    setSheetIndex(idx);
    appliedClientRef.current = "";
    await runPreview(async () => {
      let appliedClient = "";
      let det = await cadenceAPI.detectMapping({ sheet: sh, client: "" });
      let prev = await cadenceAPI.previewLocalOrders({ sheet: sh, mapping: det });
      const detectedClient = prev.orders[0]?.client.trim() ?? "";
      if (
        detectedClient &&
        store.data.templates.some((t) => t.client === detectedClient && t.kind === "order")
      ) {
        const tplMap = await cadenceAPI.detectMapping({ sheet: sh, client: detectedClient });
        if (JSON.stringify(tplMap) !== JSON.stringify(det)) {
          det = tplMap;
          prev = await cadenceAPI.previewLocalOrders({ sheet: sh, mapping: det });
        }
        appliedClient = detectedClient;
      }
      return () => {
        appliedClientRef.current = appliedClient;
        setMapping(det);
        const orders = prev.orders.map((o) =>
          prev.orders.length === 1 && !o.po.trim() ? { ...o, po: baseName } : o
        );
        resetDrafts(orders, false);
        setWarnings(prev.warnings ?? []);
      };
    });
  };

  const applyClientTemplate = async (nextClient: string, currentBrand: string) => {
    if (usedAI) return;
    const sh = sheets[sheetIndex];
    if (!sh) return;
    const trimmed = nextClient.trim();
    if (trimmed === appliedClientRef.current) return;
    const hasSaved =
      trimmed !== "" &&
      store.data.templates.some((t) => t.client === trimmed && t.kind === "order");
    const hadTemplate = appliedClientRef.current !== "";
    appliedClientRef.current = hasSaved ? trimmed : "";
    if (!hasSaved && !hadTemplate) return;
    await runPreview(async () => {
      const nextMap = await cadenceAPI.detectMapping({ sheet: sh, client: hasSaved ? trimmed : "" });
      if (!previewError && JSON.stringify(nextMap) === JSON.stringify(mapping)) return () => {};
      const prev = await cadenceAPI.previewLocalOrders({ sheet: sh, mapping: nextMap });
      const orders = prev.orders.map((o, idx) => ({
        ...o,
        po: prev.orders.length === 1 && !o.po.trim() ? fileName : o.po,
        client: idx === 0 && !o.client.trim() ? nextClient : o.client,
        brand: idx === 0 && !o.brand.trim() ? currentBrand : o.brand,
      }));
      return () => {
        setMapping(nextMap);
        resetDrafts(orders, false);
        setEditingSizeIDs(new Set());
        setWarnings(prev.warnings ?? []);
      };
    });
  };

  const refreshWithMapping = async (nextMap: OrderMapping, idx = sheetIndex) => {
    const sh = sheets[idx];
    if (!sh) return;
    setMapping(nextMap);
    await runPreview(async () => {
      const prev = await cadenceAPI.previewLocalOrders({ sheet: sh, mapping: nextMap });
      const orders = prev.orders.map((o) =>
        prev.orders.length === 1 && !o.po.trim() ? { ...o, po: fileName } : o
      );
      return () => {
        resetDrafts(orders, false);
        setEditingSizeIDs(new Set());
        setWarnings(prev.warnings ?? []);
      };
    });
  };

  const afterParsedSheets = async (parsedSheets: ImportSheet[], baseName: string) => {
    setSheets(parsedSheets);
    setFileName(baseName);
    setSheetIndex(0);
    setAllSheets(false);
    setSavedAI(null);
    setExpandedMapping(false);
    const keyStatus = await cadenceAPI.getDeepSeekKeyStatus();
    const noKey = keyStatus.source === "none";
    setMissingKey(store.preferences.aiImportEnabled && noKey);

    if (store.preferences.aiImportEnabled && !noKey && parsedSheets.length === 1) {
      setProgressText("正在通过 AI 解析订单…");
      try {
        const res = await cadenceAPI.aiParseOrderSheets({
          sheets: parsedSheets,
          fileName: baseName,
          instruction,
        });
        if (res.orders.length > 0) {
          resetDrafts(res.orders, true);
          setWarnings(res.warnings ?? []);
          setFailedBatch(res.failures && res.failures.length > 0 ? res : null);
          return;
        }
      } catch (e) {
        setMessage(
          `AI 解析失败（${e instanceof Error ? e.message : String(e)}），已切至本地规则`
        );
      }
    }
    await applyLocalSheet(parsedSheets, 0, baseName);
  };

  const loadBrowserFile = async (file: File) => {
    setBusy(true);
    setMessage("");
    if (isSupportedImageFile(file)) {
      setProgressText("正在识别单据图片文字…");
      try {
        const b64 = await fileToBase64(file);
        const ocr = await cadenceAPI.extractImageText({
          fileName: file.name || "order-image.png",
          contentBase64: b64,
        });
        setPaste(true);
        setPasted((prev) => (prev.trim() ? `${prev.trim()}\n${ocr.text}` : ocr.text));
        setFileName(file.name);
        store.showNotice(`已通过 ${ocr.engine} 识别图片，可直接点「AI 识别订单」`);
      } catch (e) {
        setMessage(e instanceof Error ? e.message : String(e));
      } finally {
        setBusy(false);
        setProgressText("");
      }
      return;
    }
    setProgressText("正在读取表格…");
    try {
      const b64 = await fileToBase64(file);
      const parsed = await cadenceAPI.parseUploadedFile(file.name, b64);
      const baseName = file.name.replace(/\.[^.]+$/, "");
      await afterParsedSheets(parsed.sheets, baseName);
    } catch (e) {
      setMessage(e instanceof Error ? e.message : String(e));
    } finally {
      setBusy(false);
      setProgressText("");
    }
  };

  const pickImageForOCR = async () => {
    if (busy) return;
    try {
      const picked = await desktopAPI.pickImage();
      if (!picked) return;
      setBusy(true);
      setMessage("");
      setProgressText("正在识别单据图片文字…");
      const ocr = await cadenceAPI.extractImageText(picked);
      setPaste(true);
      setPasted((prev) => (prev.trim() ? `${prev.trim()}\n${ocr.text}` : ocr.text));
      setFileName(picked.fileName);
      store.showNotice(`已通过 ${ocr.engine} 识别图片，可直接点「AI 识别订单」`);
    } catch (e) {
      setMessage(e instanceof Error ? e.message : String(e));
    } finally {
      setBusy(false);
      setProgressText("");
    }
  };

  const chooseFile = async () => {
    if (store.desktopInfo.isDesktop) {
      try {
        const path = await desktopAPI.pickSpreadsheet();
        if (!path) return;
        setBusy(true);
        setMessage("");
        setProgressText("正在读取表格…");
        const parsed = await cadenceAPI.parseLocalFile(path);
        const baseName = parsed.fileName.replace(/\.[^.]+$/, "");
        await afterParsedSheets(parsed.sheets, baseName);
      } catch (e) {
        setMessage(e instanceof Error ? e.message : String(e));
      } finally {
        setBusy(false);
        setProgressText("");
      }
      return;
    }
    fileInputRef.current?.click();
  };

  const runAI = async (retry?: OrderParseBatch) => {
    if (busy || previewing) return;
    setBusy(true);
    setMessage("");
    setProgressText(retry ? "正在重试失败分片…" : "正在通过 AI 解析…");
    try {
      const keyStatus = await cadenceAPI.getDeepSeekKeyStatus();
      if (keyStatus.source === "none") {
        setMissingKey(true);
        return;
      }
      if (paste) {
        const res = await cadenceAPI.aiParseOrderText({
          text: pasted,
          fileName: "",
          instruction,
        });
        resetDrafts(res.orders, true);
        setWarnings(res.warnings ?? []);
      } else {
        const res = retry
          ? await cadenceAPI.aiRetryOrderBatch(retry)
          : await cadenceAPI.aiParseOrderSheets({
              sheets: allSheets ? sheets : [sheets[sheetIndex]!],
              fileName,
              instruction,
            });
        if (res.orders.length === 0) {
          setMessage("未解析出有效订单，已保留原预览");
        } else {
          resetDrafts(res.orders, true);
          setSavedAI(null);
          setWarnings(res.warnings ?? []);
          setExpandedMapping(false);
        }
        setFailedBatch(res.failures && res.failures.length > 0 ? res : null);
      }
    } catch (e) {
      setMessage(`AI 解析失败 · ${e instanceof Error ? e.message : String(e)}`);
    } finally {
      setBusy(false);
      setProgressText("");
    }
  };

  const switchToLocal = async () => {
    setSavedAI({
      drafts,
      active,
      excluded: Array.from(excluded),
      modes,
      targets,
      warnings,
      batch: failedBatch,
      index: sheetIndex,
      allSheets,
      instruction,
    });
    setMessage("");
    await applyLocalSheet(sheets, sheetIndex, fileName);
  };

  const restoreAI = () => {
    if (!savedAI) return;
    setPreviewError("");
    setDrafts(savedAI.drafts);
    setActive(savedAI.active);
    setExcluded(new Set(savedAI.excluded));
    setModes(savedAI.modes);
    setTargets(savedAI.targets);
    setWarnings(savedAI.warnings);
    setFailedBatch(savedAI.batch);
    setSheetIndex(savedAI.index);
    setAllSheets(savedAI.allSheets);
    setInstruction(savedAI.instruction);
    setUsedAI(true);
    setExpandedMapping(false);
    setMessage("");
    setSavedAI(null);
  };

  const setItemSize = (orderID: string, itemID: string, value: string) => {
    setDrafts((prev) =>
      prev.map((o) =>
        o.id === orderID
          ? { ...o, items: o.items.map((it) => (it.id === itemID ? { ...it, size: value } : it)) }
          : o
      )
    );
  };

  const fillMissingSizes = (orderID: string, value: string) => {
    setDrafts((prev) =>
      prev.map((o) =>
        o.id === orderID
          ? {
              ...o,
              items: o.items.map((it) => (itemDisplaySize(it) === "" ? { ...it, size: value } : it)),
            }
          : o
      )
    );
    setEditingSizeIDs(new Set());
  };

  const save = async () => {
    if (!valid) return;
    setBusy(true);
    setMessage("");
    try {
      const sh = sheets[sheetIndex];
      const entries: CommitOrderEntry[] = selectedDrafts.map((order) => {
        let tpl: ImportTemplate | undefined;
        if (!usedAI && order.client.trim() && sh && sh.rows[mapping.header]) {
          const headerRow = sh.rows[mapping.header]!;
          const labels: Record<string, string> = {};
          for (const [k, col] of Object.entries(mapping.columns)) {
            labels[k] = headerRow[col] ?? "";
          }
          tpl = {
            id: newUUID(),
            client: order.client.trim(),
            kind: "order",
            mappingJSON: JSON.stringify({ header: mapping.header, columns: mapping.columns, labels }),
            updated: new Date().toISOString(),
          };
        }
        return {
          draft: order,
          existing: getExisting(order),
          mode: modes[order.id] ?? "create",
          template: tpl,
        };
      });
      const res = await store.writeSnapshot(() => cadenceAPI.commitImportedOrders({ entries, generate }));
      if (res.firstOrderID) store.selectOrder(res.firstOrderID);
      onClose();
    } catch (e) {
      setMessage(e instanceof Error ? e.message : String(e));
    } finally {
      setBusy(false);
    }
  };

  const currentMode = currentDraft ? modes[currentDraft.id] ?? "create" : "create";
  const currentExisting = currentDraft ? getExisting(currentDraft) : undefined;
  const currentMatches = currentDraft ? getMatches(currentDraft) : [];
  const missingSizeCount = currentDraft
    ? currentDraft.items.filter((it) => itemDisplaySize(it) === "").length
    : 0;

  const previewItems = useMemo(() => currentDraft?.items ?? [], [currentDraft?.items]);
  const previewColumns = useMemo(() => [
    { id: "model", header: "型号 / 料号", accessorFn: (it: ProductionOrder["items"][number]) => [itemDisplayModel(it), itemDisplayCode(it)].join(" "), sortFn: "alphanumeric" as const },
    { id: "size", header: "规格", accessorFn: itemDisplaySize, sortFn: "alphanumeric" as const },
    { id: "ordered", header: "订购数", accessorFn: (it: ProductionOrder["items"][number]) => it.ordered, sortFn: "basic" as const },
    { id: "unit", header: "单位", accessorFn: (it: ProductionOrder["items"][number]) => it.unit, sortFn: "alphanumeric" as const },
    { id: "notes", header: "备注", accessorFn: (it: ProductionOrder["items"][number]) => it.notes, sortFn: "alphanumeric" as const },
  ], []);
  const getPreviewRowId = useMemo(() => (it: ProductionOrder["items"][number]) => it.id, []);
  const preview = useSortableTable(previewItems, previewColumns, getPreviewRowId);

  return (
    <BoardDialog
      changed={drafts.length > 0 || pasted.trim() !== "" || instruction.trim() !== "" || sheets.length > 0}
      discardOnly
      onClose={onClose}
      widthClass={drafts.length === 0 ? "w-[510px]" : "w-[840px]"}
    >
      {({ requestClose }) => (<>
      <input
        ref={fileInputRef}
        type="file"
        accept=".xlsx,.csv,.xls,.png,.jpg,.jpeg,.webp,.heic"
        className="hidden"
        onChange={(e) => {
          const f = e.target.files?.[0];
          if (f) void loadBrowserFile(f);
          e.target.value = "";
        }}
      />

      <div className="p-5 flex flex-col gap-3 max-h-[85vh] overflow-hidden">
        {/* Header */}
        <div className="flex items-center gap-2.5">
          <h3 className="text-[15px] font-semibold">
            {drafts.length === 0 ? "导入订单" : "自动整理预览"}
          </h3>
          {(busy || previewing) && (
            <span className="inline-flex items-center gap-1.5 text-[12px] text-[var(--text-secondary)]">
              <Loader2 className="h-3.5 w-3.5 animate-spin" />
              {previewing ? "正在更新预览…" : progressText || "处理中…"}
            </span>
          )}
          <div className="flex-1" />
          {(drafts.length > 0 || (busy && !paste)) && (
            <BoardButton
              size="sm"
              disabled={busy || previewing}
              onClick={() => {
                if (paste) {
                  resetDrafts([], false);
                  setMessage("");
                } else {
                  void chooseFile();
                }
              }}
            >
              {paste ? "修改文本" : "重新选择文件"}
            </BoardButton>
          )}
          <BoardButton size="sm" onClick={requestClose}>
            取消
          </BoardButton>
        </div>

        {missingKey && (
          <div className="flex items-center gap-2 text-[12px]">
            <span className="text-orange-500">
              {paste
                ? "未配置 API Key，粘贴文本需启用 AI 解析"
                : "未配置 API Key，当前采用本地列映射"}
            </span>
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

        {failedBatch && failedBatch.failures.length > 0 && (
          <div className="flex items-center gap-2 rounded-[8px] bg-orange-500/10 px-3 py-2 text-[12px] text-orange-500">
            <div className="flex-1 max-h-12 overflow-y-auto whitespace-pre-line">
              {failedBatch.failures.map((f) => `分片 ${f.index + 1} 失败 · ${f.message}`).join("\n")}
            </div>
            <BoardButton size="xs" disabled={busy || previewing} onClick={() => void runAI(failedBatch)}>
              重试失败分片
            </BoardButton>
          </div>
        )}

        {(previewError || message) && (
          <div className="flex items-center gap-2 rounded-[8px] bg-red-500/10 px-3 py-2 text-[12px] text-red-500">
            <AlertTriangle className="h-3.5 w-3.5 shrink-0" />
            <span>{previewError || message}</span>
          </div>
        )}

        {/* Input Mode vs Preview Mode */}
        {drafts.length === 0 ? (
          <div className={`flex flex-col gap-3 ${busy ? "opacity-55 pointer-events-none" : ""}`}>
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
              placeholder="拆分 / 整理指令（可选） · 按交期拆单 / 双转 PCS / 只保留 FX1"
            />

            {paste ? (
              <>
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
                  placeholder="粘贴微信、邮件、表格文本，或按 ⌘V 直接粘贴单据截图"
                  className="w-full rounded-[9px] bg-[var(--bg-surface-subtle)] p-3 text-[13px] outline-none border border-[var(--hairline)] focus:border-[var(--accent)]/60 resize-none"
                />
                <div className="flex items-center justify-center gap-2">
                  <BoardButton disabled={busy || previewing} onClick={() => void pickImageForOCR()}>
                    <ImagePlus className="h-3.5 w-3.5" />
                    <span>选图识字</span>
                  </BoardButton>
                  <BoardButton
                    primary
                    disabled={!pasted.trim() || missingKey || busy}
                    onClick={() => void runAI()}
                  >
                    AI 识别订单
                  </BoardButton>
                </div>
              </>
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
                      className={`flex flex-col items-center justify-center gap-3 h-[184px] w-full rounded-[11px] border border-dashed transition-colors cursor-pointer ${
                        isDragReject ? "border-red-500 bg-red-500/10" : targeted
                          ? "border-[var(--accent)] bg-[var(--accent-soft)]/50"
                          : "border-[var(--accent)]/35 bg-[var(--bg-surface-subtle)]/50 hover:bg-[var(--bg-surface-subtle)]"
                      }`}
                    >
                      <div className="h-12 w-12 rounded-full bg-[var(--accent-soft)] flex items-center justify-center text-[var(--accent)]">
                        <Download className="h-5 w-5" />
                      </div>
                      <div className="text-center">
                        <div className="text-[13.5px] font-semibold">
                          {isDragReject ? "请拖入表格或图片" : targeted ? "松开立即解析文件" : "拖入订单表格，或点击选择文件"}
                        </div>
                        <div className="text-[12px] text-[var(--text-secondary)] mt-0.5">
                          自动识别表头、型号、规格与订购数量
                        </div>
                      </div>
                      <div className="flex items-center gap-1.5">
                        {["XLSX", "CSV", "XLS", "PNG/JPG 识图"].map((ext) => (
                          <span
                            key={ext}
                            className="rounded-full bg-[var(--bg-surface-subtle)] px-2 py-0.5 text-[10.5px] font-medium text-[var(--text-secondary)]"
                          >
                            {ext}
                          </span>
                        ))}
                      </div>
                    </div>
                  )}
                </FileDropzone>

                <div className="flex items-center justify-center gap-1.5 text-[12px] text-[var(--text-secondary)]">
                  <span>暂无表格？</span>
                  <button
                    type="button"
                    onClick={() => store.setOrderDialog({ kind: "header", order: null })}
                    className="text-[var(--accent)] font-medium hover:underline cursor-pointer"
                  >
                    手动新建订单 →
                  </button>
                </div>
              </>
            )}

            <p className="text-[11.5px] text-[var(--text-secondary)] text-center">
              {paste || store.preferences.aiImportEnabled
                ? "AI 解析会将原文、指令及客户与品牌名录发送至已配置的 API。"
                : "当前使用本地列映射，整理指令仅在 AI 解析时生效。"}
            </p>
          </div>
        ) : (
          currentDraft && (
            <div className={`flex-1 min-h-0 flex flex-col gap-3 ${busy ? "opacity-55 pointer-events-none" : ""}`}>
              {/* Top status strip */}
              <div className="flex items-center gap-2 flex-wrap">
                <Badge tone={usedAI ? "green" : "blue"}>
                  {usedAI
                    ? `AI 解析 · ${drafts.length} 笔订单 · 共 ${drafts.reduce(
                        (s, d) => s + d.items.length,
                        0
                      )} 项`
                    : "本地规则"}
                </Badge>
                <span className="text-[12px] text-[var(--text-secondary)] truncate">
                  {fileName ? `${fileName} · ` : ""}
                  {currentDraft.items.length} 项 · 共 {formatQty(orderMetrics(currentDraft).total)}
                </span>
                <div className="flex-1" />
                {sheets.length > 0 && (
                  <BoardButton
                    size="xs"
                    disabled={busy || (usedAI && previewing)}
                    onClick={() => {
                      if (usedAI) void switchToLocal();
                      setExpandedMapping((v) => !v);
                    }}
                  >
                    {expandedMapping ? "收起列映射" : "调整列映射（本地规则）"}
                  </BoardButton>
                )}
              </div>

              {/* Multi-sheet AI selector */}
              {sheets.length > 1 && (
                <div className="flex items-center gap-2.5 flex-wrap text-[12px]">
                  <span className="text-[var(--text-secondary)]">AI 解析范围</span>
                  <BoardSegments
                    first="当前工作表"
                    second="全部工作表"
                    value={allSheets}
                    onChange={setAllSheets}
                    className="w-[215px]"
                  />
                  {!allSheets && (
                    <select
                      disabled={busy}
                      value={sheetIndex}
                      onChange={(e) => {
                        const i = Number(e.target.value);
                        if (usedAI) setSheetIndex(i);
                        else void applyLocalSheet(sheets, i, fileName);
                      }}
                      className="h-[28px] rounded-[7px] bg-[var(--bg-surface-subtle)] px-2 text-[12px] outline-none"
                    >
                      {sheets.map((sh, i) => (
                        <option key={i} value={i}>
                          {sh.name}
                        </option>
                      ))}
                    </select>
                  )}
                </div>
              )}

              {/* Reorganize instruction bar */}
              <div className="flex items-center gap-2">
                {savedAI && (
                  <BoardButton size="sm" disabled={busy || previewing} onClick={restoreAI}>
                    切回 AI 拆单结果
                  </BoardButton>
                )}
                <DialogInput
                  value={instruction}
                  onChange={(e) => setInstruction(e.target.value)}
                  placeholder="拆分 / 整理指令（可选） · 按交期拆单 / 双转 PCS / 只保留 FX1"
                />
                <BoardButton size="sm" disabled={busy || previewing || missingKey} onClick={() => void runAI()}>
                  {sheets.length > 1
                    ? allSheets
                      ? "AI 解析全部工作表"
                      : "AI 解析当前工作表"
                    : "AI 重新整理"}
                </BoardButton>
              </div>

              {/* Multi-PO tabs */}
              {drafts.length > 1 && (
                <div className="flex items-center gap-2 overflow-x-auto pb-1">
                  {drafts.map((o, idx) => (
                    <div
                      key={o.id}
                      className={`inline-flex items-center gap-1.5 rounded-[8px] px-2.5 py-1.5 text-[12px] shrink-0 ${
                        active === idx
                          ? "bg-[var(--accent-soft)] text-[var(--accent)] font-semibold"
                          : "bg-[var(--bg-surface-subtle)] text-[var(--text-primary)]"
                      }`}
                    >
                      <BoardCheckbox
                        checked={!excluded.has(o.id)}
                        onChange={(inc) =>
                          setExcluded((prev) => {
                            const next = new Set(prev);
                            if (inc) next.delete(o.id);
                            else next.add(o.id);
                            return next;
                          })
                        }
                      />
                      <button
                        type="button"
                        onClick={() => setActive(idx)}
                        className="cursor-pointer"
                      >
                        {o.po.trim() || "待填 PO"} · {o.items.length} 项
                      </button>
                    </div>
                  ))}
                </div>
              )}

              {/* Scrollable preview content */}
              <div className="flex-1 min-h-0 overflow-y-auto flex flex-col gap-3 pr-1">
                {warnings.length > 0 && (
                  <div className="rounded-[8px] bg-orange-500/10 px-3 py-2 text-[12px] text-orange-500 whitespace-pre-line">
                    {warnings.join("\n")}
                  </div>
                )}

                {expandedMapping && !busy && sheets[sheetIndex] && (
                  <LocalMappingPanel
                    sheets={sheets}
                    sheetIndex={sheetIndex}
                    mapping={mapping}
                    onSelectSheet={(i) => void applyLocalSheet(sheets, i, fileName)}
                    onChangeMapping={(m) => void refreshWithMapping(m)}
                  />
                )}

                <OrderHeaderFields
                  order={currentDraft}
                  disabled={currentMode === "append" || previewing || busy}
                  onChange={(updated) => {
                    setDrafts((prev) =>
                      prev.map((d) => (d.id === updated.id ? updated : d))
                    );
                    if (updated.po !== currentDraft.po) {
                      setModes((m) => {
                        const cp = { ...m };
                        delete cp[updated.id];
                        return cp;
                      });
                      setTargets((t) => {
                        const cp = { ...t };
                        delete cp[updated.id];
                        return cp;
                      });
                    }
                    if (!usedAI && updated.client !== currentDraft.client) {
                      void applyClientTemplate(updated.client, updated.brand);
                    }
                  }}
                />

                {/* Duplicate PO Handling */}
                {invalidTarget && (
                  <div role="alert" className="text-[13px] text-red-500">
                    {invalidTarget.po} 的目标订单已变化或删除，请重新选择目标或确认新建。
                  </div>
                )}
                {(currentExisting || targets[currentDraft.id] !== undefined) && (
                  <div className="flex flex-col gap-1">
                    <div className="flex flex-wrap items-center gap-2 rounded-[8px] bg-orange-500/10 px-3 py-2 text-[12px]">
                      <span className="inline-flex items-center gap-1 font-semibold text-orange-500">
                        <AlertCircle className="h-3.5 w-3.5" />
                        {currentMatches.length ? "PO 已存在" : "目标已失效"}
                      </span>

                      <BoardDropdown
                        width={260}
                        trigger={
                          <span className="inline-flex items-center gap-1 rounded-[6px] bg-[var(--bg-surface-subtle)] px-2 py-1 text-[12px]">
                            <span>
                              {currentExisting ? currentExisting.client || "未指定客户" : "重新选择目标"}
                              {currentExisting && (currentExisting.archived ? " · 归档" : " · 进行中")}
                            </span>
                            <DisclosureMark />
                          </span>
                        }
                      >
                        {(close) => (
                          <>
                            {currentMatches.map((m) => (
                              <PanelRow
                                key={m.id}
                                title={`${m.client || "未指定客户"} · ${formatDateTime(m.created)} · ${m.items.length} 项`}
                                selected={m.id === currentExisting?.id}
                                onClick={() => {
                                  setTargets((t) => ({ ...t, [currentDraft.id]: m.id }));
                                  close();
                                }}
                              />
                            ))}
                          </>
                        )}
                      </BoardDropdown>

                      <BoardDropdown
                        width={160}
                        trigger={
                          <span className="inline-flex items-center gap-1 rounded-[6px] bg-[var(--bg-surface-subtle)] px-2 py-1 text-[12px]">
                            <span>
                              {IMPORT_MODES.find((x) => x.value === currentMode)?.label ?? "新建订单"}
                            </span>
                            <DisclosureMark />
                          </span>
                        }
                      >
                        {(close) => (
                          <>
                            {IMPORT_MODES.map((opt) => (
                              <PanelRow
                                key={opt.value}
                                title={opt.label}
                                selected={currentMode === opt.value}
                                onClick={() => {
                                  if (opt.value !== "create" && !currentExisting) return;
                                  setTargets((prev) => {
                                    const next = { ...prev };
                                    if (opt.value === "create") delete next[currentDraft.id];
                                    else next[currentDraft.id] = currentExisting!.id;
                                    return next;
                                  });
                                  setModes((m) => ({ ...m, [currentDraft.id]: opt.value }));
                                  close();
                                }}
                              />
                            ))}
                          </>
                        )}
                      </BoardDropdown>

                      {currentExisting?.archived && currentMode !== "create" && (
                        <span className="text-[11.5px] text-[var(--text-secondary)]">
                          将恢复至工作区
                        </span>
                      )}
                    </div>
                    {currentMode === "append" && (
                      <span className="text-[11.5px] text-[var(--text-secondary)]">
                        仅追加明细，保留原订单的客户、品牌、交期和备注。
                      </span>
                    )}
                    {currentMode === "replace" && (
                      <span className="text-[11.5px] text-[var(--text-secondary)]">
                        覆盖订单信息与匹配明细，保留原备注，清理未匹配且无流水的明细。
                      </span>
                    )}
                  </div>
                )}

                {/* Missing size quick action banner */}
                {missingSizeCount > 0 && (
                  <div className="flex items-center gap-2 rounded-[8px] bg-orange-500/10 px-3 py-2 text-[12px]">
                    <AlertCircle className="h-3.5 w-3.5 text-orange-500 shrink-0" />
                    <span className="text-orange-500 font-medium flex-1">
                      {missingSizeCount} 项未识别到尺码或规格，请手动补充或设为全段共用
                    </span>
                    <BoardButton
                      size="xs"
                      onClick={() => fillMissingSizes(currentDraft.id, "全段共用")}
                    >
                      全部设为全段共用
                    </BoardButton>
                  </div>
                )}

                {/* Items Preview Table */}
                <div className="rounded-[9px] border border-[var(--hairline)] overflow-x-auto">
                  <div className="grid min-w-[680px] grid-cols-[1.2fr_1.1fr_96px_60px_150px] gap-2 px-3 h-[30px] items-center bg-[var(--bg-surface-subtle)] text-[11.5px] font-medium text-[var(--text-secondary)]">
                    {preview.headers}
                  </div>
                  {currentDraft.items.length === 0 ? (
                    <div className="py-6 text-center text-[12.5px] text-orange-500">
                      未识别到有效明细，请通过「调整列映射」核对表头与列
                    </div>
                  ) : (
                    preview.rows.map(({ original: item }, idx) => {
                      const isEditingSize = editingSizeIDs.has(item.id);
                      const hasSize = itemDisplaySize(item) !== "";
                      return (
                        <div
                          key={item.id}
                          className={`grid min-w-[680px] grid-cols-[1.2fr_1.1fr_96px_60px_150px] gap-2 px-3 py-2 items-center text-[12.5px] ${
                            idx > 0 ? "border-t border-[var(--hairline)]" : ""
                          }`}
                        >
                          <OrderModelCell item={item} />
                          <div>
                            {hasSize && !isEditingSize ? (
                              <BoardTooltip content="点击修改尺码/规格">
                                <button
                                  type="button"
                                  onClick={() =>
                                    setEditingSizeIDs((s) => new Set(s).add(item.id))
                                  }
                                  aria-label="点击修改尺码/规格"
                                  className="cursor-pointer"
                                >
                                  <OrderSpecCell item={item} />
                                </button>
                              </BoardTooltip>
                            ) : (
                              <div className="flex items-center gap-1">
                                <input
                                  value={item.size}
                                  onChange={(e) => {
                                    setEditingSizeIDs((s) => new Set(s).add(item.id));
                                    setItemSize(currentDraft.id, item.id, e.target.value);
                                  }}
                                  onKeyDown={(e) => {
                                    if (e.key === "Enter" && !e.nativeEvent.isComposing && item.size.trim()) {
                                      e.preventDefault();
                                      setEditingSizeIDs((s) => {
                                        const next = new Set(s);
                                        next.delete(item.id);
                                        return next;
                                      });
                                    }
                                  }}
                                  placeholder="待填尺码"
                                  className={`h-[24px] w-full min-w-0 rounded-[6px] px-2 text-[11.5px] bg-[var(--bg-surface)] border outline-none ${
                                    hasSize ? "border-[var(--accent)]/50" : "border-orange-500/60"
                                  }`}
                                />
                                {!hasSize ? (
                                  <BoardButton
                                    size="xs"
                                    onClick={() => {
                                      setItemSize(currentDraft.id, item.id, "全段共用");
                                      setEditingSizeIDs((s) => {
                                        const next = new Set(s);
                                        next.delete(item.id);
                                        return next;
                                      });
                                    }}
                                  >
                                    全段共用
                                  </BoardButton>
                                ) : (
                                  <BoardButton
                                    size="xs"
                                    onClick={() =>
                                      setEditingSizeIDs((s) => {
                                        const next = new Set(s);
                                        next.delete(item.id);
                                        return next;
                                      })
                                    }
                                  >
                                    完成
                                  </BoardButton>
                                )}
                              </div>
                            )}
                          </div>
                          <div className="text-right tabular-nums">{formatQty(item.ordered)}</div>
                          <div className="truncate">{item.unit}</div>
                          <div className="truncate text-[var(--text-secondary)]" title={item.notes}>
                            {item.notes}
                          </div>
                        </div>
                      );
                    })
                  )}
                </div>
              </div>

              {/* Footer submit */}
              <div className="flex items-center gap-2 pt-2 border-t border-[var(--hairline)]">
                <BoardCheckbox checked={generate} onChange={setGenerate} />
                <button
                  type="button"
                  onClick={() => setGenerate((g) => !g)}
                  className="text-[12.5px] text-[var(--text-secondary)] cursor-pointer"
                >
                  同时在量产看板生成关联卡片
                </button>
                <div className="flex-1" />
                <BoardButton primary disabled={!valid} onClick={() => void save()}>
                  {submitTitle}
                </BoardButton>
              </div>
            </div>
          )
        )}
      </div>
      </>)}
    </BoardDialog>
  );
}

function LocalMappingPanel({
  sheets,
  sheetIndex,
  mapping,
  onSelectSheet,
  onChangeMapping,
}: {
  sheets: ImportSheet[];
  sheetIndex: number;
  mapping: OrderMapping;
  onSelectSheet: (idx: number) => void;
  onChangeMapping: (next: OrderMapping) => void;
}) {
  const sheet = sheets[sheetIndex]!;
  const headerRow = sheet.rows[mapping.header] ?? [];
  const colCount = sheet.rows.reduce((max, r) => Math.max(max, r.length), 0);
  const colOptions = Array.from({ length: colCount }, (_, i) => `${i + 1} · ${headerRow[i] ?? ""}`);

  return (
    <div className="rounded-[9px] bg-[var(--bg-surface-subtle)] p-3 flex flex-col gap-2.5 text-[12px]">
      <div className="flex items-center gap-3 flex-wrap">
        <div className="flex items-center gap-1.5">
          <span className="text-[var(--text-secondary)]">工作表</span>
          <select
            value={sheetIndex}
            onChange={(e) => onSelectSheet(Number(e.target.value))}
            className="h-[26px] rounded-[6px] bg-[var(--bg-surface)] px-2 outline-none border border-[var(--hairline)]"
          >
            {sheets.map((s, i) => (
              <option key={i} value={i}>
                {s.name}
              </option>
            ))}
          </select>
        </div>

        <div className="flex items-center gap-1.5">
          <span className="text-[var(--text-secondary)]">表头行</span>
          <select
            value={mapping.header}
            onChange={(e) => {
              const h = Number(e.target.value);
              onChangeMapping({ ...mapping, header: h });
            }}
            className="h-[26px] rounded-[6px] bg-[var(--bg-surface)] px-2 outline-none border border-[var(--hairline)] max-w-[240px]"
          >
            {sheet.rows.slice(0, 100).map((row, idx) => (
              <option key={idx} value={idx}>
                第 {idx + 1} 行 · {row.slice(0, 4).join(" ")}
              </option>
            ))}
          </select>
        </div>
      </div>

      <div className="grid grid-cols-3 gap-2">
        {MAPPING_FIELDS.map((field) => {
          const cur = mapping.columns[field];
          return (
            <div key={field} className="flex items-center gap-1.5">
              <span className="w-[74px] text-[11.5px] text-[var(--text-secondary)] truncate">
                {field}
              </span>
              <select
                value={cur === undefined ? -1 : cur}
                onChange={(e) => {
                  const val = Number(e.target.value);
                  const nextCols = { ...mapping.columns };
                  if (val < 0) delete nextCols[field];
                  else nextCols[field] = val;
                  onChangeMapping({ ...mapping, columns: nextCols });
                }}
                className="flex-1 min-w-0 h-[25px] rounded-[6px] bg-[var(--bg-surface)] px-1.5 text-[11.5px] outline-none border border-[var(--hairline)]"
              >
                <option value={-1}>忽略</option>
                {colOptions.map((lbl, i) => (
                  <option key={i} value={i}>
                    {lbl}
                  </option>
                ))}
              </select>
            </div>
          );
        })}
      </div>

      <div className="text-[11px] text-[var(--text-tertiary)]">
        导入后自动记住该客户的列映射规则
      </div>
    </div>
  );
}
