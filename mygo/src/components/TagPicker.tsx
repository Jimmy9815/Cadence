import { Command } from "cmdk";
import { useState } from "react";
import { Check, Trash2, Plus, Search, X } from "lucide-react";
import { BoardDropdown, DisclosureMark, PanelRow } from "./BoardDropdown";
import { exceedsLimit, parseTags, TEXT_LIMITS } from "../utils/format";

function containsTag(name: string, tags: string[]): boolean {
  const lower = name.toLowerCase();
  return tags.some((t) => t.toLowerCase() === lower);
}

function toggleTag(name: string, tags: string[]): string[] {
  const lower = name.toLowerCase();
  return containsTag(name, tags)
    ? tags.filter((t) => t.toLowerCase() !== lower)
    : [...tags, name];
}

export function TagPicker({
  selection,
  onChange,
  names,
  onDelete,
}: {
  selection: string[];
  onChange: (next: string[]) => void;
  names: string[];
  onDelete?: (name: string) => void;
}) {
  return (
    <BoardDropdown
      width={268}
      trigger={
        <div className="inline-flex h-[30px] items-center gap-1.5 rounded-[7px] bg-[var(--bg-surface-subtle)] px-2 text-[12.5px]">
          {selection.length === 0 ? (
            <span className="text-[var(--text-tertiary)]">添加标签</span>
          ) : (
            <>
              {selection.slice(0, 2).map((tag, i) => (
                <span
                  key={i}
                  className="max-w-[90px] truncate rounded-full bg-[var(--accent-soft)] px-2 py-[2px] text-[11.5px] text-[var(--accent)]"
                >
                  {tag}
                </span>
              ))}
              {selection.length > 2 && (
                <span className="text-[11.5px] text-[var(--text-secondary)]">
                  +{selection.length - 2}
                </span>
              )}
            </>
          )}
          <DisclosureMark />
        </div>
      }
    >
      {(close) => (
        <TagMenu
          selection={selection}
          onChange={onChange}
          names={names}
          onDelete={onDelete}
          close={close}
        />
      )}
    </BoardDropdown>
  );
}

function TagMenu({
  selection,
  onChange,
  names,
  onDelete,
  close,
}: {
  selection: string[];
  onChange: (next: string[]) => void;
  names: string[];
  onDelete?: (name: string) => void;
  close: () => void;
}) {
  const [query, setQuery] = useState("");
  const terms = parseTags(query);
  const invalid = terms.find((t) => exceedsLimit(TEXT_LIMITS.tag, t));

  const existing = Array.from(
    new Set([...names, ...selection].map((s) => s.trim()).filter((s) => s && !exceedsLimit(TEXT_LIMITS.tag, s)))
  ).sort((a, b) => a.localeCompare(b, "zh-CN"));

  let matches: string[] = [];
  let additions: string[] = [];

  if (!invalid) {
    if (terms.length <= 1) {
      const term = terms[0] ?? "";
      matches = existing.filter((n) => !term || n.toLowerCase().includes(term.toLowerCase()));
      const exact =
        matches.find((m) => m === term) ?? matches.find((m) => m.toLowerCase() === term.toLowerCase());
      if (exact) matches.sort((a, b) => Number(b === exact) - Number(a === exact));
      const cand = exact ?? (term || null);
      if (cand && !containsTag(cand, selection)) {
        additions = [cand];
      }
    } else {
      const seen = new Set(selection.map((s) => s.toLowerCase()));
      const known = new Map<string, string>();
      for (const e of existing) {
        if (!known.has(e.toLowerCase())) known.set(e.toLowerCase(), e);
      }
      for (const term of terms) {
        const lk = term.toLowerCase();
        if (!seen.has(lk)) {
          seen.add(lk);
          additions.push(known.get(lk) ?? term);
        }
      }
    }
  }

  const doAdd = () => {
    if (additions.length === 0) return;
    onChange([...selection, ...additions]);
    setQuery("");
  };

  return (
    <Command
      className="cadence-cmdk flex flex-col gap-1"
      label="标签"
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
          placeholder="搜索或新建（逗号分隔批量）"
          className="w-full bg-transparent text-[12.5px] outline-none placeholder:text-[var(--text-tertiary)]"
        />
      </div>

      {selection.length > 0 && (
        <div className="flex flex-wrap gap-1.5 px-1">
          {selection.map((tag, i) => (
            <span
              key={i}
              className="inline-flex items-center gap-1 rounded-full bg-[var(--accent-soft)] px-2 py-[2.5px] text-[11.5px] text-[var(--accent)]"
            >
              <span className="max-w-[140px] truncate">{tag}</span>
              <button
                type="button"
                onClick={() => onChange(toggleTag(tag, selection))}
                className="hover:opacity-70 cursor-pointer"
                title="移除标签"
              >
                <X className="h-2.5 w-2.5" strokeWidth={3} />
              </button>
            </span>
          ))}
        </div>
      )}

      <Command.List className="max-h-[238px] overflow-y-auto">
        <Command.Empty>
          {invalid ? (
            <span className="text-red-500">{TEXT_LIMITS.tag.label}最多 {TEXT_LIMITS.tag.maximum} 字</span>
          ) : query.trim() ? "无可添加的标签" : "输入名称以新建标签"}
        </Command.Empty>
        {additions.length > 0 && !matches.includes(additions[0]!) && (
          <Command.Item value="create" onSelect={doAdd} className="text-[var(--accent)]">
            <Plus size={14} />
            <span className="truncate">{additions.length > 1
              ? `添加 ${additions.length} 个标签`
              : names.includes(additions[0]!)
              ? `添加「${additions[0]}」`
              : `新建「${additions[0]}」`}</span>
          </Command.Item>
        )}
        {matches.map((name) => (
          <Command.Item
            key={name}
            value={`item:${name}`}
            onSelect={() => onChange(toggleTag(name, selection))}
            className="group data-[selected=true]:bg-[var(--bg-surface-hover)]"
          >
            <span title={name} className="flex-1 truncate">{name}</span>
            {containsTag(name, selection) && <Check size={14} className="text-[var(--accent)]" />}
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

      <div className="h-[1px] bg-[var(--hairline)]" />

      <div className="flex items-center justify-between px-2 h-[26px] text-[12px]">
        {selection.length > 0 ? (
          <button
            type="button"
            onClick={() => {
              onChange([]);
              setQuery("");
            }}
            className="text-[var(--text-secondary)] hover:text-[var(--text-primary)] cursor-pointer"
          >
            清除选择
          </button>
        ) : (
          <span />
        )}
        <button
          type="button"
          onClick={close}
          className="font-medium text-[var(--accent)] hover:opacity-80 cursor-pointer"
        >
          完成
        </button>
      </div>
    </Command>
  );
}
