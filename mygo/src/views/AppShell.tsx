import { Toaster } from "sonner";
import { BoardTooltip, TooltipProvider } from "../components/BoardTooltip";
import { CommandPalette } from "../components/CommandPalette";
import React, { useEffect, useState } from "react";
import { Cloud, PanelLeftOpen, Plus } from "lucide-react";
import { activeTransportMode } from "../api/client";
import { useStore, type NamingState } from "../state/store";
import { SidebarView } from "./SidebarView";
import { HomeView } from "./HomeView";
import { ProductsView } from "./ProductsView";
import { ArchiveDialog, BoardView } from "./BoardView";
import { CardEditor } from "./CardEditor";
import { AIQuickAssistant } from "./AIQuickAssistant";
import { OrderWorkspaceView } from "./OrderWorkspaceView";
import { OrderDialogsHost } from "./OrderDialogs";
import { SettingsView } from "./SettingsView";
import { BoardDialog } from "../components/BoardDialog";
import {
  BoardButton,
  ConfirmModal,
  DialogInput,
  LimitWarning,
} from "../components/Controls";
import { exceedsLimit, isMacPlatform, newEmptyCard, newUUID, TEXT_LIMITS } from "../utils/format";

export function AppShell() {
  return <TooltipProvider><Workspace /></TooltipProvider>;
}

function Workspace() {
  const store = useStore();
  const [homeSearchTick, setHomeSearchTick] = useState(0);
  const [productSearchTick, setProductSearchTick] = useState(0);
  const [boardSearchTick, setBoardSearchTick] = useState(0);
  const [orderSearchTick, setOrderSearchTick] = useState(0);

  const otherDialog = Boolean(
    store.editorCard ||
      store.namingDialog ||
      store.archiveDialog ||
      store.orderDialog ||
      store.quickCaptureOpen ||
      store.aiAssistantOpen ||
      store.confirmState ||
      store.error
  );

  const showingDialog = otherDialog || store.commandPaletteOpen;

  useEffect(() => {
    if (store.archiveDialog && (store.showingSettings || store.section !== "boards")) {
      store.setArchiveDialog(null);
    }
  }, [store.archiveDialog, store.showingSettings, store.section, store.setArchiveDialog]);

  // Global keyboard shortcuts matching Swift Cadence
  useEffect(() => {
    const onKeyDown = (e: KeyboardEvent) => {
      const mod = e.metaKey || e.ctrlKey;
      if (!mod) return;
      const key = e.key.toLowerCase();

      if (key === "k" && !e.altKey && !e.shiftKey && !otherDialog &&
          !document.querySelector('[aria-modal="true"]:not([data-command-palette])')) {
        e.preventDefault();
        if (!e.repeat) store.setCommandPaletteOpen(!store.commandPaletteOpen);
        return;
      }

      // Opt+Cmd+S: toggle sidebar
      if (e.altKey && key === "s" && !showingDialog) {
        e.preventDefault();
        store.toggleSidebar();
        return;
      }
      // Cmd+,: open settings
      if (key === "," && !showingDialog) {
        e.preventDefault();
        store.openSettings(null, "general");
        return;
      }
      // Cmd+Shift+A: open AI Quick Assistant
      if (e.shiftKey && !e.altKey && key === "a" && !showingDialog) {
        e.preventDefault();
        store.setAIAssistantOpen(true);
        return;
      }
      // Cmd+F: focus search
      if (key === "f" && !showingDialog && !store.showingSettings) {
        e.preventDefault();
        if (store.section === "home") setHomeSearchTick((t) => t + 1);
        else if (store.section === "products") setProductSearchTick((t) => t + 1);
        else if (store.section === "orders") setOrderSearchTick((t) => t + 1);
        else setBoardSearchTick((t) => t + 1);
        return;
      }
      // Cmd+N: new card in first stage of active board (or default board on Home)
      if (
        key === "n" &&
        !e.shiftKey &&
        !e.altKey &&
        !showingDialog &&
        !store.showingSettings &&
        (store.section === "boards" || store.section === "home")
      ) {
        const targetBoard =
          store.section === "home"
            ? store.boards.find((b) => b.id === store.data.defaultBoardID) ?? store.boards[0]
            : store.board;
        const first = targetBoard
          ? store.data.stages
              .filter((s) => s.boardID === targetBoard.id)
              .sort((a, b) => a.order - b.order)[0]
          : undefined;
        if (first) {
          e.preventDefault();
          store.setEditorCard(newEmptyCard(first.boardID, first.id));
        }
      }
    };
    window.addEventListener("keydown", onKeyDown);
    return () => window.removeEventListener("keydown", onKeyDown);
  }, [showingDialog, otherDialog, store]);

  const workspaceTitle = store.showingSettings
    ? "设置"
    : store.section === "home"
    ? "工作总览"
    : store.section === "products"
    ? "产品档案"
    : store.section === "boards"
    ? store.board?.name ?? "进度管理"
    : store.selectedOrder?.po ?? "订单管理";

  const transport = activeTransportMode();

  return (
    <div className="h-full w-full flex overflow-hidden bg-[var(--bg-window)] text-[var(--text-primary)]">
      <SidebarView visible={store.sidebarVisible} />

      <main className="flex-1 min-w-0 h-full flex flex-col bg-[var(--bg-window)]">
        {/* Top Titlebar strip */}
        <div
          className={`titlebar-drag h-[32px] shrink-0 flex items-center gap-2 pr-3 ${
            store.showingSettings ? "border-b border-[var(--hairline)]" : ""
          }`}
          style={{
            paddingLeft: store.sidebarVisible
              ? 16
              : store.desktopInfo.os === "darwin"
              ? 76
              : 12,
          }}
        >
          {!store.sidebarVisible && (
            <BoardTooltip content={isMacPlatform(store.desktopInfo.os) ? "展开侧边栏 (⌥⌘S)" : "展开侧边栏 (Ctrl+Alt+S)"}>
              <button
                type="button"
                onClick={store.toggleSidebar}
                aria-label={isMacPlatform(store.desktopInfo.os) ? "展开侧边栏 (⌥⌘S)" : "展开侧边栏 (Ctrl+Alt+S)"}
                className="titlebar-no-drag h-6 w-6 flex items-center justify-center rounded-[6px] text-[var(--text-secondary)] hover:text-[var(--text-primary)] hover:bg-[var(--bg-surface-hover)] cursor-pointer"
              >
                <PanelLeftOpen className="h-3.5 w-3.5" />
              </button>
            </BoardTooltip>
          )}
          {(!store.sidebarVisible || store.showingSettings) && (
            <span className="text-[13px] font-semibold truncate">{workspaceTitle}</span>
          )}
          <div className="flex-1" />
          {transport !== "mygo-local" && (
            <span className="titlebar-no-drag inline-flex items-center gap-1 rounded-full bg-emerald-500/12 px-2 py-0.5 text-[11px] font-medium text-emerald-600 dark:text-emerald-400">
              <Cloud className="h-3 w-3" />
              <span>{transport === "http-remote" ? "线上同步" : "网页模式"}</span>
            </span>
          )}
        </div>

        {/* Workspace Body */}
        {store.loading ? (
          <div className="flex-1 flex items-center justify-center text-[13px] text-[var(--text-secondary)]">
            正在加载工作区…
          </div>
        ) : store.showingSettings ? (
          <SettingsView />
        ) : store.section === "home" ? (
          <HomeView showingDialog={showingDialog} searchFocusTick={homeSearchTick} />
        ) : store.section === "products" ? (
          <ProductsView searchFocusTick={productSearchTick} />
        ) : store.section === "orders" ? (
          <OrderWorkspaceView searchFocusTick={orderSearchTick} />
        ) : (
          <BoardView searchFocusTick={boardSearchTick} />
        )}
      </main>

      {/* Modals & Overlays */}
      {/* Archive Library Dialog */}
      {!store.showingSettings && store.section === "boards" && store.archiveDialog && (
        <ArchiveDialog
          initialFilters={store.archiveDialog}
          onClose={() => store.setArchiveDialog(null)}
        />
      )}

      {store.orderDialog && <OrderDialogsHost dialog={store.orderDialog} />}

      {store.editorCard && (
        <CardEditor
          key={store.editorCard.id}
          original={store.editorCard}
          onDismiss={() => {
            store.setEditorCard(null);
            store.returnToOrder();
          }}
        />
      )}

      {store.namingDialog && (
        <NamingDialog
          naming={store.namingDialog}
          onClose={() => store.setNamingDialog(null)}
        />
      )}

      {store.quickCaptureOpen && (
        <QuickCaptureDialog onClose={() => store.setQuickCaptureOpen(false)} />
      )}

      {store.aiAssistantOpen && (
        <AIQuickAssistant onClose={() => store.setAIAssistantOpen(false)} />
      )}

      {store.confirmState && (
        <ConfirmModal
          title={store.confirmState.opts.title}
          message={store.confirmState.opts.message}
          confirmLabel={store.confirmState.opts.confirmLabel}
          destructive={store.confirmState.opts.destructive}
          secondaryLabel={store.confirmState.opts.secondaryLabel}
          cancelLabel={store.confirmState.opts.cancelLabel}
          onResolve={store.resolveConfirm}
        />
      )}

      {/* Error Alert Modal */}
      {store.error && (
        <ConfirmModal
          title="操作失败"
          message={store.error}
          confirmLabel="确定"
          hideCancel={true}
          onResolve={() => store.setError(null)}
        />
      )}

      <CommandPalette />
      <Toaster
        position="bottom-right"
        theme={store.resolvedTheme}
        closeButton
        duration={3000}
        toastOptions={{ className: "cadence-toast", style: { boxShadow: "var(--shadow-dropdown)" } }}
      />
    </div>
  );
}

function NamingDialog({
  naming,
  onClose,
}: {
  naming: NamingState;
  onClose: () => void;
}) {
  const store = useStore();
  const originalName =
    naming.kind === "board" ? naming.board?.name ?? "" : naming.stage?.name ?? "";
  const limit = naming.kind === "board" ? TEXT_LIMITS.board : TEXT_LIMITS.stage;
  const title =
    naming.kind === "board"
      ? naming.board
        ? "重命名看板"
        : "新建看板"
      : naming.stage
      ? "重命名阶段"
      : "新建阶段";

  const [name, setName] = useState(originalName);
  const canSave = name.trim() !== "" && !exceedsLimit(limit, name);

  const save = async () => {
    const val = name.trim();
    if (!val || exceedsLimit(limit, val)) return;
    let ok = false;
    if (naming.kind === "board") {
      if (naming.board) {
        ok = await store.renameBoard(naming.board.id, val);
      } else {
        ok = await store.createBoard(val, "custom");
      }
    } else {
      const stages = store.data.stages.filter((s) => s.boardID === naming.boardID);
      const nextOrder = stages.reduce((max, s) => Math.max(max, s.order), 0) + 1;
      const stage = naming.stage
        ? { ...naming.stage, name: val }
        : { id: newUUID(), boardID: naming.boardID, name: val, order: nextOrder, done: false };
      ok = await store.saveStage(stage);
    }
    if (ok) onClose();
  };

  return (
    <BoardDialog
      changed={name.trim() !== originalName}
      canSave={canSave}
      onSave={() => void save()}
      onClose={onClose}
      widthClass="w-[340px]"
    >
      <div className="p-5 flex flex-col gap-3.5">
        <h3 className="text-[15px] font-semibold">{title}</h3>
        <DialogInput
          autoFocus
          value={name}
          onChange={(e) => setName(e.target.value)}
          onKeyDown={(e) => {
            if (e.key === "Enter" && !e.nativeEvent.isComposing && canSave) {
              e.preventDefault();
              void save();
            }
          }}
          placeholder="名称"
        />
        <LimitWarning limit={limit} text={name} />
        <div className="flex justify-end gap-2">
          <BoardButton onClick={onClose}>取消</BoardButton>
          <BoardButton primary disabled={!canSave} onClick={() => void save()}>
            保存
          </BoardButton>
        </div>
      </div>
    </BoardDialog>
  );
}

function QuickCaptureDialog({ onClose }: { onClose: () => void }) {
  const store = useStore();
  const [title, setTitle] = useState("");
  const firstStage = store.stages[0];
  const canSave = Boolean(firstStage) && title.trim() !== "" && !exceedsLimit(TEXT_LIMITS.order, title);

  const add = async () => {
    if (!firstStage || !canSave) return;
    if (await store.quickCreateCard(firstStage.boardID, firstStage.id, title.trim())) {
      onClose();
    }
  };

  return (
    <BoardDialog
      changed={title.trim() !== ""}
      canSave={canSave}
      onSave={() => void add()}
      onClose={onClose}
      widthClass="w-[390px]"
    >
      <div className="p-5 flex flex-col gap-3">
        <div className="text-[12px] text-[var(--text-secondary)]">
          {store.board?.name ?? "看板"} › {firstStage?.name ?? "—"}
        </div>
        <div className="flex items-center gap-2">
          <DialogInput
            autoFocus
            value={title}
            onChange={(e) => setTitle(e.target.value)}
            onKeyDown={(e) => {
              if (e.key === "Enter" && !e.nativeEvent.isComposing && canSave) {
                e.preventDefault();
                void add();
              }
            }}
            placeholder="新建卡片名称"
          />
          <BoardButton primary disabled={!canSave} onClick={() => void add()}>
            <Plus className="h-4 w-4" />
          </BoardButton>
        </div>
        <LimitWarning limit={TEXT_LIMITS.order} text={title} />
      </div>
    </BoardDialog>
  );
}
