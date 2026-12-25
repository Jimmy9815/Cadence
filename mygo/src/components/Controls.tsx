import React, { useLayoutEffect, useRef } from "react";
import { createPortal } from "react-dom";
import { Check, Clock } from "lucide-react";
import { acquireConfirmModal, useOverlayEscape } from "../utils/overlayStack";
import {
  daysLeft,
  dueLabel,
  exceedsLimit,
  formatShortDate,
  getUrgency,
  type TextLimitSpec,
} from "../utils/format";

export interface BoardButtonProps extends React.ButtonHTMLAttributes<HTMLButtonElement> {
  primary?: boolean;
  subtle?: boolean;
  danger?: boolean;
  size?: "xs" | "sm" | "md";
}

export function BoardButton({
  primary = false,
  subtle = false,
  danger = false,
  size = "md",
  className = "",
  children,
  ...rest
}: BoardButtonProps) {
  const heightCls =
    size === "xs"
      ? "h-[24px] px-2 text-[11.5px]"
      : size === "sm"
      ? "h-[28px] px-2.5 text-[12.5px]"
      : "h-[31px] px-3 text-[12.5px]";

  const colorCls = primary
    ? "bg-[var(--accent)] text-white hover:brightness-105 active:opacity-80"
    : danger
    ? "bg-[var(--bg-surface-subtle)] text-red-500 dark:text-red-400 hover:bg-red-500/12 active:opacity-75"
    : subtle
    ? "bg-transparent text-[var(--text-primary)] hover:bg-[var(--bg-surface-hover)] active:opacity-75"
    : "bg-[var(--bg-surface-subtle)] text-[var(--text-primary)] hover:bg-[var(--bg-surface-hover)] active:opacity-75";

  return (
    <button
      type="button"
      className={`inline-flex items-center justify-center gap-1.5 rounded-[7px] font-medium transition-all cursor-pointer disabled:opacity-50 disabled:pointer-events-none shrink-0 ${heightCls} ${colorCls} ${className}`}
      {...rest}
    >
      {children}
    </button>
  );
}

export function BoardSwitch({
  checked,
  onChange,
  disabled,
  label,
}: {
  checked: boolean;
  onChange: (next: boolean) => void;
  disabled?: boolean;
  label?: string;
}) {
  return (
    <button
      type="button"
      role="switch"
      aria-checked={checked}
      aria-label={label}
      disabled={disabled}
      onClick={() => onChange(!checked)}
      className={`relative inline-flex h-[20px] w-[34px] shrink-0 items-center rounded-full transition-colors cursor-pointer disabled:opacity-40 ${
        checked ? "bg-[var(--accent)]" : "bg-black/20 dark:bg-white/20 hover:bg-black/28 dark:hover:bg-white/28"
      }`}
    >
      <span
        className={`inline-block h-[16px] w-[16px] rounded-full bg-white shadow-sm transition-transform ${
          checked ? "translate-x-[16px]" : "translate-x-[2px]"
        }`}
      />
    </button>
  );
}

export function BoardCheckbox({
  checked,
  onChange,
  disabled,
  label,
}: {
  checked: boolean;
  onChange: (next: boolean) => void;
  disabled?: boolean;
  label?: string;
}) {
  return (
    <button
      type="button"
      role="checkbox"
      aria-checked={checked}
      aria-label={label}
      disabled={disabled}
      onClick={(e) => {
        e.stopPropagation();
        onChange(!checked);
      }}
      className={`inline-flex h-[16px] w-[16px] shrink-0 items-center justify-center rounded-[4.5px] transition-all cursor-pointer disabled:opacity-40 ${
        checked
          ? "bg-[var(--accent)] text-white"
          : "border border-[var(--text-secondary)]/40 bg-[var(--bg-surface-subtle)] hover:border-[var(--text-secondary)]/65"
      }`}
    >
      {checked && <Check className="h-[11px] w-[11px]" strokeWidth={3} />}
    </button>
  );
}

export function BoardSegments({
  first,
  second,
  value,
  onChange,
  className = "",
}: {
  first: string;
  second: string;
  value: boolean;
  onChange: (v: boolean) => void;
  className?: string;
}) {
  return (
    <div
      className={`inline-flex items-center gap-[3px] rounded-[9px] bg-[var(--bg-surface-subtle)] p-[3px] ${className}`}
    >
      {[
        { label: first, v: false },
        { label: second, v: true },
      ].map((opt) => {
        const selected = value === opt.v;
        return (
          <button
            key={opt.label}
            type="button"
            onClick={() => onChange(opt.v)}
            className={`flex-1 min-h-[26px] rounded-[6px] px-3 text-[12.5px] font-medium transition-all cursor-pointer ${
              selected
                ? "bg-[var(--accent-soft)] text-[var(--accent)]"
                : "text-[var(--text-secondary)] hover:bg-[var(--bg-surface-hover)]"
            }`}
          >
            {opt.label}
          </button>
        );
      })}
    </div>
  );
}

export type BadgeTone = "blue" | "green" | "orange" | "red" | "secondary";

export function Badge({
  tone = "blue",
  children,
  title,
  className = "",
}: {
  tone?: BadgeTone;
  children: React.ReactNode;
  title?: string;
  className?: string;
}) {
  const styles: Record<BadgeTone, string> = {
    blue: "text-blue-500 bg-blue-500/12",
    green: "text-emerald-600 dark:text-emerald-400 bg-emerald-500/12",
    orange: "text-orange-500 bg-orange-500/12",
    red: "text-red-500 bg-red-500/12",
    secondary: "text-[var(--text-secondary)] bg-[var(--bg-surface-subtle)]",
  };
  return (
    <span
      title={title}
      className={`inline-flex items-center rounded-full px-2 py-[3px] text-[11px] font-medium leading-none tabular-nums whitespace-nowrap ${styles[tone]} ${className}`}
    >
      {children}
    </span>
  );
}

export function DueBadge({ date }: { date: string }) {
  const n = daysLeft(date);
  const urgency = getUrgency(n);
  const tone: BadgeTone = urgency === "critical" ? "red" : urgency === "soon" ? "orange" : "green";
  return (
    <Badge tone={tone} title={formatShortDate(date)}>
      {dueLabel(n)}
    </Badge>
  );
}

export function CardDueLabel({ date }: { date: string }) {
  const n = daysLeft(date);
  const urgency = getUrgency(n);
  const label = dueLabel(n);
  const base =
    urgency === "critical"
      ? "text-red-500 bg-red-500/12 px-1.5 py-[2.5px] rounded-[6px] font-medium"
      : urgency === "soon"
      ? "text-orange-500 bg-orange-500/12 px-1.5 py-[2.5px] rounded-[6px] font-medium"
      : "text-[var(--text-secondary)]";

  return (
    <span
      title={formatShortDate(date)}
      className={`inline-flex items-center gap-1 text-[11.5px] tabular-nums whitespace-nowrap shrink-0 ${base}`}
    >
      <Clock className="h-[10.5px] w-[10.5px]" />
      <span>{label}</span>
    </span>
  );
}

export function OrderRing({
  value,
  total,
  color,
  size = 20,
  strokeWidth = 3,
  stock = 0,
}: {
  value: number;
  total: number;
  color: string;
  size?: number;
  strokeWidth?: number;
  stock?: number;
}) {
  const radius = (size - strokeWidth) / 2;
  const circumference = 2 * Math.PI * radius;
  const end = total > 0 ? Math.min(1, Math.max(0, value / total)) : 0;
  const available = total > 0 ? Math.min(1, Math.max(0, (value + stock) / total)) : 0;

  return (
    <svg width={size} height={size} viewBox={`0 0 ${size} ${size}`} className="-rotate-90 shrink-0">
      <circle
        cx={size / 2}
        cy={size / 2}
        r={radius}
        fill="none"
        stroke="currentColor"
        strokeWidth={strokeWidth}
        className="text-black/10 dark:text-white/12"
      />
      {available > end && (
        <circle
          cx={size / 2}
          cy={size / 2}
          r={radius}
          fill="none"
          stroke="#f97316"
          strokeOpacity={0.85}
          strokeWidth={strokeWidth}
          strokeDasharray={`${circumference * available} ${circumference}`}
          style={{ transition: "stroke-dasharray 0.45s cubic-bezier(0.16, 1, 0.3, 1)" }}
        />
      )}
      {end > 0 && (
        <circle
          cx={size / 2}
          cy={size / 2}
          r={radius}
          fill="none"
          stroke={color}
          strokeWidth={strokeWidth}
          strokeLinecap="round"
          strokeDasharray={`${circumference * end} ${circumference}`}
          style={{ transition: "stroke-dasharray 0.45s cubic-bezier(0.16, 1, 0.3, 1)" }}
        />
      )}
    </svg>
  );
}

export function LimitWarning({ limit, text }: { limit: TextLimitSpec; text: string }) {
  if (!exceedsLimit(limit, text)) return null;
  return (
    <span className="text-[11.5px] text-red-500 whitespace-nowrap shrink-0">
      {limit.label}最多 {limit.maximum} 字
    </span>
  );
}

export function DialogInput({
  className = "",
  ...props
}: React.InputHTMLAttributes<HTMLInputElement>) {
  return (
    <input
      {...props}
      className={`h-[31px] w-full rounded-[7px] bg-[var(--bg-surface-subtle)] px-2.5 text-[12.5px] text-[var(--text-primary)] placeholder:text-[var(--text-tertiary)] outline-none border border-transparent focus:border-[var(--accent)]/60 transition-colors ${className}`}
    />
  );
}

export function ConfirmModal({
  title,
  message,
  confirmLabel,
  destructive,
  secondaryLabel,
  hideCancel = false,
  cancelLabel = "取消",
  onResolve,
}: {
  title: string;
  message?: string;
  confirmLabel: string;
  destructive?: boolean;
  secondaryLabel?: string;
  hideCancel?: boolean;
  cancelLabel?: string;
  onResolve: (result: "confirm" | "secondary" | "cancel") => void;
}) {
  useLayoutEffect(acquireConfirmModal, []);
  const confirmRef = useRef<HTMLButtonElement>(null);
  useOverlayEscape(true, () => onResolve("cancel"));

  return createPortal(
    <div
      data-confirm-modal="true"
      className="fixed inset-0 z-[210] flex items-center justify-center bg-black/30 dark:bg-black/50 backdrop-blur-[1px]"
      onMouseDown={() => onResolve("cancel")}
    >
      <div
        role="alertdialog"
        aria-modal="true"
        className="w-[380px] max-w-[92vw] rounded-[14px] bg-[var(--bg-panel)] p-5 border border-[var(--hairline-strong)]"
        style={{ boxShadow: "var(--shadow-dialog)" }}
        onMouseDown={(e) => e.stopPropagation()}
      >
        <h3 className="text-[15px] font-semibold text-[var(--text-primary)]">{title}</h3>
        {message && (
          <p className="mt-2 text-[12.5px] leading-relaxed text-[var(--text-secondary)] whitespace-pre-line">
            {message}
          </p>
        )}
        <div className="mt-5 flex items-center justify-end gap-2">
          {!hideCancel && <BoardButton onClick={() => onResolve("cancel")}>{cancelLabel}</BoardButton>}
          {secondaryLabel && (
            <BoardButton danger onClick={() => onResolve("secondary")}>
              {secondaryLabel}
            </BoardButton>
          )}
          <button
            ref={confirmRef}
            type="button"
            onClick={() => onResolve("confirm")}
            className={`inline-flex h-[31px] items-center justify-center rounded-[7px] px-3.5 text-[12.5px] font-medium text-white cursor-pointer transition-all hover:brightness-105 ${
              destructive ? "bg-red-500" : "bg-[var(--accent)]"
            }`}
          >
            {confirmLabel}
          </button>
        </div>
      </div>
    </div>,
    document.body
  );
}
