import { Command } from "cmdk";
import { useState } from "react";
import { Check, Trash2, Plus, Search, X, XCircle } from "lucide-react";
import { BoardDropdown, DisclosureMark, PanelRow } from "./BoardDropdown";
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
          {value || "先选择客户"}
        </span>
        {value && !disabled && (
          <button
            type="button"
            onClick={() => onChange("")}
            className="text-[var(--text-secondary)] hover:text-[var(--text-primary)] cursor-pointer"
            title="清除选择"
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
  if (exact) matches.sort((a, b) => Number(b === exact) - Number(a === exact));

  return (
    <Command
      className="cadence-cmdk flex flex-col gap-1"
      label={label}
      shouldFilter={false}
      loop
      onKeyDownCapture={(e) => {
        if (e.nativeEvent.isComposing || e.nativeEvent.keyCode === 229 ||
            (e.target as HTMLElement).closest("button")) e.stopPropagation();
      }}
    >
      <div className="flex items-center gap-1.5 rounded-[8px] bg-[var(--bg-surface-subtle)] px-2.5 py-2">
        <Search className="h-3.5 w-3.5 text-[var(--text-secondary)] shrink-0" />
        <Command.Input
          autoFocus
          value={query}
          onValueChange={setQuery}
          placeholder={`搜索或新建${label}`}
          className="w-full bg-transparent text-[12.5px] outline-none placeholder:text-[var(--text-tertiary)]"
        />
      </div>

      <Command.List className="max-h-[238px] overflow-y-auto">
        <Command.Empty>
          {overLimit ? (
            <span className="text-red-500">已用 {byteCount} 字节，最多 {ORDER_NAME_MAX_BYTES} 字节</span>
          ) : `输入名称以新建${label}`}
        </Command.Empty>
        {creation && (
          <Command.Item value="create" onSelect={() => onSelect(creation)} className="text-[var(--accent)]">
            <Plus size={14} />
            <span className="truncate">新建「{creation}」</span>
          </Command.Item>
        )}
        {matches.map((name) => (
          <Command.Item
            key={name}
            value={`item:${name}`}
            onSelect={() => onSelect(name)}
            className="group data-[selected=true]:bg-[var(--bg-surface-hover)]"
          >
            <span title={name} className="flex-1 truncate">{name}</span>
            {name === value && <Check size={14} className="text-[var(--accent)]" />}
            {onDelete && (
              <button
                type="button"
                title={`从库中删除「${name}」`}
                onMouseDown={(e) => e.preventDefault()}
                onClick={(e) => { e.stopPropagation(); onDelete(name); }}
                className="rounded-[6px] p-1 text-[var(--text-secondary)] opacity-50 group-hover:opacity-100 group-data-[selected=true]:opacity-100 focus:opacity-100 hover:bg-red-500/12 hover:text-red-500"
              >
                <Trash2 size={14} />
              </button>
            )}
          </Command.Item>
        ))}
      </Command.List>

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
    </Command>
  );
}
