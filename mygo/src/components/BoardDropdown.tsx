import React, { useCallback, useLayoutEffect, useState } from "react";
import {
  FloatingPortal, autoUpdate, flip, offset, shift, size, useClick,
  useFloating, useInteractions, useRole,
} from "@floating-ui/react";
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

function menuMiddleware(gap: number) {
  return [
    offset(gap), flip({ padding: 10 }), shift({ padding: 10 }),
    size({
      padding: 10,
      apply({ availableHeight, elements }) {
        elements.floating.style.maxHeight = `${Math.max(120, Math.min(440, Math.floor(availableHeight)))}px`;
      },
    }),
  ];
}

function useOutsidePress(
  open: boolean, close: () => void,
  floating: React.RefObject<HTMLElement | null>,
  reference?: React.RefObject<unknown>,
) {
  useLayoutEffect(() => {
    if (!open) return;
    const outside = (event: MouseEvent) => {
      const target = event.target;
      return target instanceof Element && !floating.current?.contains(target)
        && !(reference?.current instanceof Element && reference.current.contains(target))
        && !target.closest('[data-confirm-modal="true"]');
    };
    const blockDrag = (event: PointerEvent) => {
      if (outside(event)) event.stopPropagation();
    };
    const dismiss = (event: MouseEvent) => {
      if (!outside(event)) return;
      event.stopPropagation();
      event.preventDefault();
      // The synthetic click follows mousedown even if the menu has already unmounted.
      const cleanup = () => {
        document.removeEventListener("click", consume, true);
        document.removeEventListener("pointerdown", cleanup, true);
        window.removeEventListener("blur", cleanup);
      };
      const consume = (click: MouseEvent) => {
        cleanup();
        if ((click.detail || click.target === event.target) && outside(click)) {
          click.preventDefault();
          click.stopPropagation();
        }
      };
      if (event.button === 0) {
        document.addEventListener("click", consume, true);
        document.addEventListener("pointerdown", cleanup, true);
        window.addEventListener("blur", cleanup);
      }
      close();
    };
    document.addEventListener("pointerdown", blockDrag, true);
    document.addEventListener("mousedown", dismiss, true);
    return () => {
      document.removeEventListener("pointerdown", blockDrag, true);
      document.removeEventListener("mousedown", dismiss, true);
    };
  }, [open, close, floating, reference]);
}

const panelClass = "overflow-y-auto rounded-[13px] bg-[var(--bg-panel)] p-[7px] border border-[var(--hairline-strong)] flex flex-col gap-[3px]";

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
  const setOpenState = useCallback(
    (next: boolean) => {
      setOpen(next);
      onOpenChange?.(next);
    },
    [onOpenChange]
  );

  const close = useCallback(() => setOpenState(false), [setOpenState]);

  useOverlayEscape(open, close);

  const { refs, floatingStyles, context } = useFloating({
    open, onOpenChange: setOpenState,
    placement: align === "right" ? "bottom-end" : "bottom-start",
    strategy: "fixed", whileElementsMounted: autoUpdate, middleware: menuMiddleware(6),
  });
  const { getReferenceProps, getFloatingProps } = useInteractions([
    useClick(context, { enabled: !disabled }),
    useRole(context, { role: "menu" }),
  ]);

  useOutsidePress(open, close, refs.floating, refs.reference);
  const stretch = fullWidth || className.includes("w-full");

  return (
    <div className={`${stretch ? "flex w-full" : "inline-flex"} ${className}`}>
      <div
        role="button"
        aria-label={ariaLabel}
        title={title}
        aria-expanded={open}
        aria-disabled={disabled}
        tabIndex={disabled ? -1 : 0}
        ref={refs.setReference}
        {...getReferenceProps({ onClick: (e) => e.stopPropagation() })}
        className={`${
          stretch ? "flex w-full" : "inline-flex"
        } items-center rounded-[7px] ${triggerClassName} transition-colors cursor-pointer ${
          open ? "bg-[var(--accent-soft)] ring-1 ring-[var(--accent)]/45" : "hover:bg-[var(--bg-surface-hover)]"
        } ${disabled ? "opacity-40 pointer-events-none" : ""}`}
      >
        {trigger}
      </div>
      {open && (
        <FloatingPortal>
          <div
            ref={refs.setFloating}
            {...getFloatingProps({
              onMouseDown: (e) => e.stopPropagation(),
              onClick: (e) => e.stopPropagation(),
            })}
            style={{ ...floatingStyles, width: width ? `${width}px` : undefined, boxShadow: "var(--shadow-dropdown)", zIndex: 160 }}
            className={panelClass}
          >
            {children(close)}
          </div>
        </FloatingPortal>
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
  useOverlayEscape(Boolean(point), onClose);
  const { refs, context, floatingStyles } = useFloating({
    open: Boolean(point),
    onOpenChange: (open) => { if (!open) onClose(); },
    placement: "bottom-start", strategy: "fixed",
    whileElementsMounted: autoUpdate, middleware: menuMiddleware(2),
  });
  const { getFloatingProps } = useInteractions([
    useRole(context, { role: "menu" }),
  ]);

  useLayoutEffect(() => {
    if (!point) return;
    const { x, y } = point;
    refs.setPositionReference({
      getBoundingClientRect: () => ({ width: 0, height: 0, x, y, top: y, left: x, right: x, bottom: y }),
    });
  }, [point, refs]);

  useOutsidePress(Boolean(point), onClose, refs.floating);
  if (!point) return null;
  return (
    <FloatingPortal>
      <div
        ref={refs.setFloating}
        {...getFloatingProps({
          onMouseDown: (e) => e.stopPropagation(),
          onClick: (e) => e.stopPropagation(),
        })}
        style={{ ...floatingStyles, width, boxShadow: "var(--shadow-dropdown)", zIndex: 180 }}
        className={panelClass}
      >
        {children(onClose)}
      </div>
    </FloatingPortal>
  );
}
