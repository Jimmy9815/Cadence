import { useEffect, useRef } from "react";

interface OverlayEntry {
  id: number;
  onEscape: (() => void) | null;
}

let nextOverlayID = 1;
const escapeStack: OverlayEntry[] = [];
let listenerAttached = false;

function handleGlobalKeyDown(e: KeyboardEvent) {
  if (e.key !== "Escape" || e.isComposing) return;
  const top = escapeStack[escapeStack.length - 1];
  if (!top?.onEscape) return;
  e.preventDefault();
  e.stopPropagation();
  e.stopImmediatePropagation();
  top.onEscape();
}

function ensureGlobalListener() {
  if (listenerAttached || typeof window === "undefined") return;
  listenerAttached = true;
  window.addEventListener("keydown", handleGlobalKeyDown, true);
}

/**
 * Registers an active overlay (modal, confirm dialog, dropdown, context menu, search popover)
 * on a LIFO Escape stack so pressing Escape only ever dismisses the topmost layer.
 */
export function useOverlayEscape(active: boolean, onEscape: (() => void) | null) {
  const cbRef = useRef(onEscape);
  cbRef.current = onEscape;

  const passThrough = onEscape === null;
  useEffect(() => {
    if (!active) return;
    ensureGlobalListener();
    const id = nextOverlayID++;
    escapeStack.push({ id, onEscape: passThrough ? null : () => cbRef.current?.() });
    return () => {
      const idx = escapeStack.findIndex((item) => item.id === id);
      if (idx >= 0) escapeStack.splice(idx, 1);
    };
  }, [active, passThrough]);
}

const dialogLayers: number[] = [];

export function acquireDialogDepth(): { id: number; depth: number } {
  const id = nextOverlayID++;
  dialogLayers.push(id);
  return { id, depth: dialogLayers.length - 1 };
}

export function releaseDialogDepth(id: number) {
  const idx = dialogLayers.indexOf(id);
  if (idx >= 0) dialogLayers.splice(idx, 1);
}

let activeConfirmModals = 0;

export function acquireConfirmModal() {
  activeConfirmModals++;
  let released = false;
  return () => {
    if (released) return;
    released = true;
    activeConfirmModals--;
  };
}

export function hasActiveConfirmModal() {
  return activeConfirmModals > 0;
}
