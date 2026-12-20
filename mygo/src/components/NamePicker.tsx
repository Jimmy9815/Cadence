import { useState } from "react";
import { Plus, Search, X, XCircle } from "lucide-react";
import { BoardDropdown, DisclosureMark, PanelList, PanelRow } from "./BoardDropdown";
import { allowsOrderName, ORDER_NAME_MAX_BYTES, utf8ByteLength } from "../utils/format";

export function NamePicker({
  label,
  value,
  onChange,
  names,
  requiresClient = false,
  disabled = false,
  onDelete,
}: {
  label: string;
  value: string;
  onChange: (next: string) => void;
  names: string[];
  requiresClient?: boolean;
  disabled?: boolean;
  onDelete?: (name: string) => void;
}) {
  if (requiresClient) {
    return (
      <div className="flex h-[30px] w-full items-center justify-between px-2 text-[12.5px] rounded-[7px] bg-[var(--bg-surface-subtle)]/60">
        <span className={`truncate ${value ? "text-[var(--text-primary)]" : "text-[var(--text-secondary)]"}`}>
          {value || "请先选择客户"}
        </span>
        {value && !disabled && (
          <button
            type="button"
            onClick={() => onChange("")}
            className="text-[var(--text-secondary)] hover:text-[var(--text-primary)] cursor-pointer"
            title="清除品牌"
          >
            <XCircle className="h-3.5 w-3.5" />
          </button>
        )}
      </div>
    );
  }

  return (
    <BoardDropdown
      width={226}
      disabled={disabled}
      className="w-full"
      trigger={
        <div className="flex h-[30px] w-full items-center justify-between gap-2 px-2 text-[12.5px] rounded-[7px] bg-[var(--bg-surface-subtle)]">
          <span className={`truncate ${value ? "text-[var(--text-primary)]" : "text-[var(--text-tertiary)]"}`}>
            {value || `${label}名称`}
          </span>
          <DisclosureMark />
        </div>
      }
    >
      {(close) => (
        <NameMenu
          label={label}
          value={value}
          names={names}
          onDelete={onDelete}
          onSelect={(next) => {
            onChange(next);
            close();
          }}
        />
      )}
    </BoardDropdown>
  );
}

function NameMenu({
  label,
  value,
  names,
  onDelete,
  onSelect,
}: {
  label: string;
  value: string;
  names: string[];
  onDelete?: (name: string) => void;
  onSelect: (next: string) => void;
}) {
  const [query, setQuery] = useState("");
  const term = query.trim();
  const byteCount = utf8ByteLength(term);
  const overLimit = !allowsOrderName(term);

  const uniqueExisting = Array.from(
    new Set(names.map((n) => n.trim()).filter((n) => n && allowsOrderName(n)))
  ).sort((a, b) => a.localeCompare(b, "zh-CN"));

  const matches = overLimit
    ? []
    : uniqueExisting.filter((n) => !term || n.toLowerCase().includes(term.toLowerCase()));
  const exact =
    matches.find((m) => m === term) ?? matches.find((m) => m.toLowerCase() === term.toLowerCase());
  const creation = !overLimit && term && !exact ? term : null;
  const submitted = exact ?? creation;

  return (
    <div className="flex flex-col gap-1">
      <div className="flex items-center gap-1.5 rounded-[8px] bg-[var(--bg-surface-subtle)] px-2.5 py-2">
        <Search className="h-3.5 w-3.5 text-[var(--text-secondary)] shrink-0" />
        <input
          autoFocus
          value={query}
          onChange={(e) => setQuery(e.target.value)}
          onKeyDown={(e) => {
            if (e.key === "Enter" && !e.nativeEvent.isComposing && submitted) {
              e.preventDefault();
              onSelect(submitted);
            }
          }}
          placeholder={`搜索或新建${label}`}
          className="w-full bg-transparent text-[12.5px] outline-none placeholder:text-[var(--text-tertiary)]"
        />
      </div>

      {overLimit && (
        <div className="px-2 text-[11.5px] text-red-500">
          已用 {byteCount} 字节，最多 {ORDER_NAME_MAX_BYTES} 字节
        </div>
      )}

      {matches.length > 0 ? (
        <PanelList>
          {matches.map((name) => (
            <PanelRow
              key={name}
              title={name}
              selected={name === value}
              onDelete={onDelete ? () => onDelete(name) : undefined}
              onClick={() => onSelect(name)}
            />
          ))}
        </PanelList>
      ) : (
        !creation &&
        !overLimit && (
          <div className="px-2 py-2 text-[12px] text-[var(--text-secondary)]">
            输入名称即可新建{label}
          </div>
        )
      )}

      {creation && (
        <PanelRow
          title={`新建「${creation}」`}
          icon={<Plus className="h-3.5 w-3.5" />}
          tint="var(--accent)"
          onClick={() => onSelect(creation)}
        />
      )}

      {value && (
        <>
          <div className="h-[1px] bg-[var(--hairline)] my-0.5" />
          <PanelRow
            title="清除选择"
            icon={<X className="h-3.5 w-3.5" />}
            tint="var(--text-secondary)"
            onClick={() => onSelect("")}
          />
        </>
      )}
    </div>
  );
}
