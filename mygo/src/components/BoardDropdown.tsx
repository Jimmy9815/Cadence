import React, { useCallback, useEffect, useLayoutEffect, useRef, useState } from "react";
import { createPortal } from "react-dom";
import { Check, ChevronDown, Trash2 } from "lucide-react";
import { useOverlayEscape } from "../utils/overlayStack";

export function DisclosureMark({ rotated = false }: { rotated?: boolean }) {
  return (
    <ChevronDown
      className={`h-[11px] w-[11px] text-[var(--text-secondary)] shrink-0 transition-transform ${
        rotated ? "rotate-180" : ""
      }`}
      strokeWidth={2.5}
    />
  );
}

export function PanelList({
  maxVisible = 7,
  children,
}: {
  maxVisible?: number;
  children: React.ReactNode;
}) {
  return (
    <div className="overflow-y-auto flex flex-col gap-[2px]" style={{ maxHeight: maxVisible * 34 }}>
      {children}
    </div>
  );
}

export function PanelRow({
  title,
  icon,
  dot,
  selected = false,
  danger = false,
  tint,
  disabled = false,
  onDelete,
  onClick,
}: {
  title: string;
  icon?: React.ReactNode;
  dot?: string;
  selected?: boolean;
  danger?: boolean;
  tint?: string;
  disabled?: boolean;
  onDelete?: () => void;
  onClick: () => void;
}) {
  const colorStyle = danger
    ? { color: "#ef4444" }
    : tint
    ? { color: tint }
    : undefined;

  if (onDelete) {
    return (
      <div
        className={`group flex items-center gap-1 rounded-[7px] pr-1 transition-colors ${
          selected ? "bg-[var(--accent-soft)]" : "hover:bg-[var(--bg-surface-hover)]"
        } ${disabled ? "opacity-40 pointer-events-none" : ""}`}
      >
        <button
          type="button"
          disabled={disabled}
          onClick={onClick}
          title={title}
          className="flex flex-1 min-w-0 h-[32px] items-center gap-2 pl-2.5 text-left text-[13px] cursor-pointer"
          style={colorStyle}
        >
          {dot && <span className="h-[9px] w-[9px] rounded-full shrink-0" style={{ background: dot }} />}
          {icon && <span className="w-4 flex items-center justify-center shrink-0">{icon}</span>}
          <span className="truncate flex-1">{title}</span>
          {selected && <Check className="h-3.5 w-3.5 text-[var(--accent)] shrink-0" strokeWidth={2.5} />}
        </button>
        <button
          type="button"
          onClick={(e) => {
            e.stopPropagation();
            onDelete();
          }}
          title={`从库中删除「${title}」`}
          className="h-[26px] w-[26px] flex items-center justify-center rounded-[6px] text-[var(--text-secondary)] opacity-55 group-hover:opacity-100 hover:bg-red-500/12 hover:text-red-500 cursor-pointer transition-all"
        >
          <Trash2 className="h-3.5 w-3.5" />
        </button>
      </div>
    );
  }

  return (
    <button
      type="button"
      disabled={disabled}
      onClick={onClick}
      title={title}
      style={colorStyle}
      className={`flex w-full h-[32px] items-center gap-2 rounded-[7px] px-2.5 text-left text-[13px] transition-colors cursor-pointer disabled:opacity-40 disabled:pointer-events-none ${
        selected ? "bg-[var(--accent-soft)]" : "hover:bg-[var(--bg-surface-hover)]"
      }`}
    >
      {dot && <span className="h-[9px] w-[9px] rounded-full shrink-0" style={{ background: dot }} />}
      {icon && <span className="w-4 flex items-center justify-center shrink-0">{icon}</span>}
      <span className="truncate flex-1">{title}</span>
      {selected && <Check className="h-3.5 w-3.5 text-[var(--accent)] shrink-0" strokeWidth={2.5} />}
    </button>
  );
}

interface BoardDropdownProps {
  width?: number;
  align?: "left" | "right";
  onOpenChange?: (open: boolean) => void;
  ariaLabel?: string;
  title?: string;
  triggerClassName?: string;
  trigger: React.ReactNode;
  children: (close: () => void) => React.ReactNode;
  disabled?: boolean;
  fullWidth?: boolean;
  className?: string;
}

export function BoardDropdown({
  width = 224,
  align = "left",
  onOpenChange,
  ariaLabel,
  title,
  triggerClassName = "",
  trigger,
  children,
  disabled = false,
  fullWidth = false,
  className = "",
}: BoardDropdownProps) {
  const [open, setOpen] = useState(false);
  const triggerRef = useRef<HTMLDivElement>(null);
  const panelRef = useRef<HTMLDivElement>(null);
  const [pos, setPos] = useState<{ top: number; left: number; maxHeight: number } | null>(null);

  const setOpenState = useCallback(
    (next: boolean) => {
      setOpen(next);
      onOpenChange?.(next);
    },
    [onOpenChange]
  );

  const close = useCallback(() => setOpenState(false), [setOpenState]);

  useOverlayEscape(open, close);

  useLayoutEffect(() => {
    if (!open || !triggerRef.current) return;
    const updatePos = () => {
      const rect = triggerRef.current?.getBoundingClientRect();
      if (!rect) return;
      const panelEl = panelRef.current;
      const panelW = panelEl?.offsetWidth || width || 224;
      const panelH = panelEl?.offsetHeight || 260;
      const vw = window.innerWidth;
      const vh = window.innerHeight;
      const spaceBelow = vh - 10 - (rect.bottom + 6);
      const spaceAbove = rect.top - 16;
      const below = panelH <= spaceBelow || spaceBelow >= spaceAbove;
      const maxHeight = Math.max(120, below ? spaceBelow : spaceAbove);
      const actualH = Math.min(panelH, maxHeight);
      const rawX = align === "right" ? rect.right - panelW : rect.left;
      const left = Math.max(10, Math.min(rawX, vw - panelW - 10));
      const top = below ? rect.bottom + 6 : Math.max(10, rect.top - 6 - actualH);
      setPos({ top, left, maxHeight });
    };
    updatePos();
    const raf = requestAnimationFrame(updatePos);
    let ro: ResizeObserver | null = null;
    if (panelRef.current && typeof ResizeObserver !== "undefined") {
      ro = new ResizeObserver(updatePos);
      ro.observe(panelRef.current);
    }
    window.addEventListener("resize", updatePos);
    window.addEventListener("scroll", updatePos, true);
    return () => {
      cancelAnimationFrame(raf);
      ro?.disconnect();
      window.removeEventListener("resize", updatePos);
      window.removeEventListener("scroll", updatePos, true);
    };
  }, [open, align, width]);

  useEffect(() => {
    if (!open) return;
    const onPointerDown = (e: MouseEvent) => {
      const target = e.target as HTMLElement | null;
      if (!target) return;
      if (panelRef.current?.contains(target)) return;
      if (triggerRef.current?.contains(target)) return;
      if (target.closest?.('[data-confirm-modal="true"]')) return;
      e.stopPropagation();
      close();
    };
    window.addEventListener("mousedown", onPointerDown, true);
    return () => {
      window.removeEventListener("mousedown", onPointerDown, true);
    };
  }, [open, close]);

  const stretch = fullWidth || className.includes("w-full");

  return (
    <div ref={triggerRef} className={`${stretch ? "flex w-full" : "inline-flex"} ${className}`}>
      <div
        role="button"
        aria-label={ariaLabel}
        title={title}
        aria-expanded={open}
        aria-disabled={disabled}
        tabIndex={disabled ? -1 : 0}
        onClick={(e) => {
          e.stopPropagation();
          if (disabled) return;
          setOpenState(!open);
        }}
        onKeyDown={(e) => {
          if ((e.key === "Enter" || e.key === " ") && !disabled) {
            e.preventDefault();
            setOpenState(!open);
          }
        }}
        className={`${
          stretch ? "flex w-full" : "inline-flex"
        } items-center rounded-[7px] ${triggerClassName} transition-colors cursor-pointer ${
          open ? "bg-[var(--accent-soft)] ring-1 ring-[var(--accent)]/45" : "hover:bg-[var(--bg-surface-hover)]"
        } ${disabled ? "opacity-40 pointer-events-none" : ""}`}
      >
        {trigger}
      </div>
      {open &&
        createPortal(
          <div
            ref={panelRef}
            onMouseDown={(e) => e.stopPropagation()}
            onClick={(e) => e.stopPropagation()}
            style={{
              position: "fixed",
              top: pos?.top ?? -9999,
              left: pos?.left ?? -9999,
              width: width ? `${width}px` : undefined,
              maxHeight: pos?.maxHeight ?? 420,
              boxShadow: "var(--shadow-dropdown)",
              zIndex: 160,
            }}
            className="overflow-y-auto rounded-[13px] bg-[var(--bg-panel)] p-[7px] border border-[var(--hairline-strong)] flex flex-col gap-[3px]"
          >
            {children(close)}
          </div>,
          document.body
        )}
    </div>
  );
}

export function FloatingContextMenu({
  point,
  width = 188,
  onClose,
  children,
}: {
  point: { x: number; y: number } | null;
  width?: number;
  onClose: () => void;
  children: (close: () => void) => React.ReactNode;
}) {
  const ref = useRef<HTMLDivElement>(null);
  const [pos, setPos] = useState<{ left: number; top: number } | null>(null);

  useOverlayEscape(Boolean(point), onClose);

  useLayoutEffect(() => {
    if (!point) return;
    const clamp = () => {
      const h = ref.current?.offsetHeight || 220;
      const vw = window.innerWidth;
      const vh = window.innerHeight;
      const left = Math.max(10, Math.min(point.x, vw - width - 10));
      const top = Math.max(10, Math.min(point.y, vh - h - 10));
      setPos({ left, top });
    };
    clamp();
    const raf = requestAnimationFrame(clamp);
    let ro: ResizeObserver | null = null;
    if (ref.current && typeof ResizeObserver !== "undefined") {
      ro = new ResizeObserver(clamp);
      ro.observe(ref.current);
    }
    window.addEventListener("resize", clamp);
    return () => {
      cancelAnimationFrame(raf);
      ro?.disconnect();
      window.removeEventListener("resize", clamp);
    };
  }, [point, width]);

  useEffect(() => {
    if (!point) return;
    const onDown = (e: MouseEvent) => {
      const target = e.target as HTMLElement | null;
      if (!target) return;
      if (ref.current?.contains(target)) return;
      if (target.closest?.('[data-confirm-modal="true"]')) return;
      e.stopPropagation();
      onClose();
    };
    window.addEventListener("mousedown", onDown, true);
    return () => {
      window.removeEventListener("mousedown", onDown, true);
    };
  }, [point, onClose]);

  if (!point) return null;

  return createPortal(
    <div
      ref={ref}
      onMouseDown={(e) => e.stopPropagation()}
      style={{
        position: "fixed",
        left: pos?.left ?? point.x,
        top: pos?.top ?? point.y,
        width,
        maxHeight: "calc(100vh - 20px)",
        boxShadow: "var(--shadow-dropdown)",
        zIndex: 180,
      }}
      className="overflow-y-auto rounded-[13px] bg-[var(--bg-panel)] p-[7px] border border-[var(--hairline-strong)] flex flex-col gap-[3px]"
    >
      {children(onClose)}
    </div>,
    document.body
  );
}
