import { useState } from "react";
import { ChevronLeft, ChevronRight } from "lucide-react";
import { BoardDropdown, DisclosureMark } from "./BoardDropdown";
import { formatShortDate, localDateFromDay } from "../utils/format";

const WEEKDAYS = ["一", "二", "三", "四", "五", "六", "日"];

function buildMonthGrid(year: number, monthIndex: number): Date[] {
  const first = new Date(year, monthIndex, 1);
  // Monday-first offset (0=Mon .. 6=Sun)
  const offset = (first.getDay() + 6) % 7;
  return Array.from({ length: 42 }, (_, i) => new Date(year, monthIndex, 1 - offset + i));
}

function isSameDay(a: Date, b: Date): boolean {
  return a.getFullYear() === b.getFullYear() && a.getMonth() === b.getMonth() && a.getDate() === b.getDate();
}

export function BoardDatePicker({
  value,
  onChange,
  disabled,
}: {
  value?: string;
  onChange: (next?: string) => void;
  disabled?: boolean;
}) {
  const d = value ? new Date(value) : null;
  const chosenDate = d && !Number.isNaN(d.getTime()) ? d : null;
  return (
    <BoardDropdown
      width={296}
      disabled={disabled}
      trigger={
        <div className="inline-flex h-[29px] items-center gap-2 rounded-[7px] bg-[var(--bg-surface-subtle)] px-2.5 text-[12.5px]">
          <span className={chosenDate ? "text-[var(--text-primary)] tabular-nums" : "text-[var(--text-secondary)]"}>
            {value && chosenDate ? formatShortDate(value) : "选择日期"}
          </span>
          <DisclosureMark />
        </div>
      }
    >
      {(close) => (
        <MonthPanel
          selected={chosenDate}
          onSelect={(next) => {
            onChange(next);
            close();
          }}
        />
      )}
    </BoardDropdown>
  );
}

function MonthPanel({
  selected,
  onSelect,
}: {
  selected: Date | null;
  onSelect: (next?: string) => void;
}) {
  const initial = selected ?? new Date();
  const [page, setPage] = useState({ year: initial.getFullYear(), month: initial.getMonth() });

  const today = new Date();
  const days = buildMonthGrid(page.year, page.month);

  const shift = (delta: number) => {
    const next = new Date(page.year, page.month + delta, 1);
    setPage({ year: next.getFullYear(), month: next.getMonth() });
  };

  const pickOffset = (daysOffset: number) => {
    const d = new Date(today.getFullYear(), today.getMonth(), today.getDate() + daysOffset);
    onSelect(localDateFromDay(d.getFullYear(), d.getMonth(), d.getDate()));
  };

  return (
    <div className="p-1 flex flex-col gap-2">
      <div className="flex items-center justify-between px-1">
        <span className="text-[14.5px] font-semibold tabular-nums">
          {page.year} 年 {page.month + 1} 月
        </span>
        <div className="flex items-center gap-0.5">
          <button
            type="button"
            onClick={() => shift(-1)}
            aria-label="上一月"
            className="h-7 w-7 flex items-center justify-center rounded-[7px] hover:bg-[var(--bg-surface-hover)] cursor-pointer"
          >
            <ChevronLeft className="h-3.5 w-3.5" />
          </button>
          <button
            type="button"
            onClick={() => shift(1)}
            aria-label="下一月"
            className="h-7 w-7 flex items-center justify-center rounded-[7px] hover:bg-[var(--bg-surface-hover)] cursor-pointer"
          >
            <ChevronRight className="h-3.5 w-3.5" />
          </button>
        </div>
      </div>

      <div className="grid grid-cols-7 gap-y-[3px] gap-x-1 text-center">
        {WEEKDAYS.map((w) => (
          <div key={w} className="h-[22px] flex items-center justify-center text-[11px] text-[var(--text-secondary)]">
            {w}
          </div>
        ))}
        {days.map((d, idx) => {
          const isChosen = selected ? isSameDay(d, selected) : false;
          const isToday = isSameDay(d, today);
          const isCurMonth = d.getMonth() === page.month;
          return (
            <button
              key={idx}
              type="button"
              onClick={() => onSelect(localDateFromDay(d.getFullYear(), d.getMonth(), d.getDate()))}
              className={`h-[30px] w-[32px] mx-auto flex items-center justify-center rounded-[8px] text-[12.5px] tabular-nums transition-colors cursor-pointer ${
                isChosen
                  ? "bg-[var(--accent)] text-white font-semibold"
                  : isToday
                  ? "border border-[var(--accent)] text-[var(--accent)] font-semibold hover:bg-[var(--accent-soft)]"
                  : isCurMonth
                  ? "text-[var(--text-primary)] hover:bg-[var(--bg-surface-hover)]"
                  : "text-[var(--text-tertiary)] hover:bg-[var(--bg-surface-hover)]"
              }`}
            >
              {d.getDate()}
            </button>
          );
        })}
      </div>

      <div className="h-[1px] bg-[var(--hairline)]" />

      <div className="flex items-center gap-1">
        <button
          type="button"
          onClick={() => pickOffset(0)}
          className="h-[27px] px-2 rounded-[7px] text-[12px] font-medium text-[var(--accent)] hover:bg-[var(--bg-surface-hover)] cursor-pointer"
        >
          今天
        </button>
        <button
          type="button"
          onClick={() => pickOffset(1)}
          className="h-[27px] px-2 rounded-[7px] text-[12px] font-medium text-[var(--accent)] hover:bg-[var(--bg-surface-hover)] cursor-pointer"
        >
          明天
        </button>
        <button
          type="button"
          onClick={() => pickOffset(7)}
          className="h-[27px] px-2 rounded-[7px] text-[12px] font-medium text-[var(--accent)] hover:bg-[var(--bg-surface-hover)] cursor-pointer"
        >
          7 天后
        </button>
        <div className="flex-1" />
        {selected && (
          <button
            type="button"
            onClick={() => onSelect(undefined)}
            className="h-[27px] px-2 rounded-[7px] text-[12px] font-medium text-[var(--text-secondary)] hover:bg-[var(--bg-surface-hover)] cursor-pointer"
          >
            清除
          </button>
        )}
      </div>
    </div>
  );
}
