import {
  createSortedRowModel, flexRender, rowSortingFeature, sortFn_alphanumeric, sortFn_basic,
  tableFeatures, useTable, type ColumnDef,
} from "@tanstack/react-table";
import { ArrowDown, ArrowUp, ArrowUpDown } from "lucide-react";

const features = tableFeatures({
  rowSortingFeature, sortedRowModel: createSortedRowModel(),
  sortFns: { alphanumeric: sortFn_alphanumeric, basic: sortFn_basic },
});

export function useSortableTable<T extends object>(
  data: T[], columns: ColumnDef<typeof features, T>[], getRowId: (item: T) => string,
) {
  const table = useTable({
    features, columns, data, getRowId, sortDescFirst: false, enableMultiSort: false,
  });
  const headers = table.getHeaderGroups().flatMap(group => group.headers.map(header => {
    const column = header.column;
    const label = flexRender(column.columnDef.header, header.getContext());
    const sorted = column.getIsSorted();
    const Icon = sorted === "asc" ? ArrowUp : sorted === "desc" ? ArrowDown : ArrowUpDown;
    const align = ["ordered", "actions"].includes(column.id) ? "justify-end"
      : column.id === "status" ? "justify-center" : "justify-start";
    return column.getCanSort() ? (
      <button
        key={header.id}
        type="button"
        aria-pressed={!!sorted}
        aria-label={String(label) + (sorted === "asc" ? "，升序" : sorted ? "，降序" : "，点击排序")}
        onClick={column.getToggleSortingHandler()}
        className={`flex min-w-0 items-center gap-1 whitespace-nowrap cursor-pointer hover:text-[var(--accent)] ${align} ${sorted ? "text-[var(--accent)]" : ""}`}
      >
        {label}
        <Icon className="h-3 w-3 shrink-0" />
      </button>
    ) : <span key={header.id} className={`flex ${align}`}>{label}</span>;
  }));
  // Keep editable grid rows mounted and expose their original indexes after sorting.
  return { headers, rows: table.getRowModel().rows };
}
