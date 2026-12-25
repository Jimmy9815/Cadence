import { useState } from "react";
import { ChevronLeft, ChevronRight } from "lucide-react";
import { BoardDropdown, DisclosureMark } from "./BoardDropdown";
import { formatShortDate, localDateFromDay, parseDateValue } from "../utils/format";
import { DayPicker } from "react-day-picker";
import { zhCN } from "react-day-picker/locale";

function Chevron({ orientation }: { orientation?: string }) {
  const Icon = orientation === "left" ? ChevronLeft : ChevronRight;
  return <Icon size={14} />;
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
  const d = value ? parseDateValue(value) : null;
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
  const [month, setMonth] = useState(selected ?? new Date());
  const today = new Date();
  const pickOffset = (daysOffset: number) => {
    const d = new Date(today.getFullYear(), today.getMonth(), today.getDate() + daysOffset);
    onSelect(localDateFromDay(d.getFullYear(), d.getMonth(), d.getDate()));
  };

  return (
    <div className="p-1 flex flex-col gap-2">
      <DayPicker
        mode="single"
        locale={zhCN}
        weekStartsOn={1}
        showOutsideDays
        fixedWeeks
        month={month}
        onMonthChange={setMonth}
        selected={selected ?? undefined}
        onSelect={(day) => {
          if (day) onSelect(localDateFromDay(day.getFullYear(), day.getMonth(), day.getDate()));
        }}
        formatters={{ formatCaption: (date) => `${date.getFullYear()} 年 ${date.getMonth() + 1} 月` }}
        components={{ Chevron }}
        classNames={{
          root: "rdp-cadence relative tabular-nums",
          nav: "absolute right-1 top-0 flex gap-0.5",
          month_caption: "flex h-[28px] items-center px-1 text-[14.5px] font-semibold",
          month_grid: "mt-2 w-full table-fixed text-center",
          weekday: "h-[22px] text-[11px] font-normal text-[var(--text-secondary)]",
          day: "h-[33px]",
          day_button: "mx-auto h-[30px] w-[32px] text-[12.5px]",
          selected: "chosen",
          today: "today",
          outside: "outside",
        }}
      />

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
