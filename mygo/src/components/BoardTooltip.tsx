import React, { cloneElement, useState } from "react";
import {
  FloatingDelayGroup, FloatingPortal, autoUpdate, flip, offset, shift, useDelayGroup,
  useDismiss, useFloating, useFocus, useHover, useInteractions, useMergeRefs, useRole,
  type Placement,
} from "@floating-ui/react";

export function TooltipProvider({ children }: { children: React.ReactNode }) {
  return <FloatingDelayGroup delay={{ open: 360, close: 100 }}>{children}</FloatingDelayGroup>;
}

interface TooltipProps {
  content?: React.ReactNode;
  placement?: Placement;
  disabled?: boolean;
  children: React.ReactElement;
}

export function BoardTooltip(props: TooltipProps) {
  if (!props.content || props.disabled) return props.children;
  return <ActiveTooltip {...props} />;
}

function ActiveTooltip({ content, placement = "top", children }: TooltipProps) {
  const [open, setOpen] = useState(false);
  const { refs, floatingStyles, context } = useFloating({
    open, onOpenChange: setOpen, placement, strategy: "fixed", whileElementsMounted: autoUpdate,
    middleware: [offset(7), flip({ padding: 8 }), shift({ padding: 8 })],
  });
  const { delay } = useDelayGroup(context);
  const { getReferenceProps, getFloatingProps } = useInteractions([
    useHover(context, { move: false, delay }), useFocus(context), useDismiss(context),
    useRole(context, { role: "tooltip" }),
  ]);
  const child = children as React.ReactElement<React.HTMLAttributes<HTMLElement> & { ref?: React.Ref<HTMLElement>; disabled?: boolean }>;
  const wrap = typeof child.type !== "string" || (child.type === "button" && child.props.disabled);
  const ref = useMergeRefs([refs.setReference, wrap ? null : child.props.ref]);
  const dismissOnPress = (e: React.PointerEvent<HTMLElement>) => {
    setOpen(false);
    child.props.onPointerDown?.(e);
  };
  return (
    <>
      {wrap ? (
        <span className="inline-flex" ref={refs.setReference} {...getReferenceProps({ onPointerDown: () => setOpen(false) })}>{children}</span>
      ) : cloneElement(child, { ...getReferenceProps({ ...child.props, onPointerDown: dismissOnPress }), ref })}
      {open && (
        <FloatingPortal>
          <div
            {...getFloatingProps()}
            ref={refs.setFloating}
            style={floatingStyles}
            className="z-[240] pointer-events-none max-w-[260px] rounded-[8px] bg-[var(--bg-panel)] border border-[var(--hairline-strong)] px-2.5 py-1 text-[11.5px] font-medium leading-snug text-[var(--text-primary)] shadow-[var(--shadow-dropdown)]"
          >
            {content}
          </div>
        </FloatingPortal>
      )}
    </>
  );
}
