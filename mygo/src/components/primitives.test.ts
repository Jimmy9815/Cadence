import { expect, test } from "bun:test";
import { createElement as h, type ComponentProps, type ReactElement } from "react";
import { renderToStaticMarkup as render } from "react-dom/server";
import { parseDateValue } from "../utils/format";
import { AnimatedNumber, AnimatedPercent, AnimatedQty } from "./AnimatedNumber";
import { BoardDatePicker } from "./BoardDatePicker";
import type { BoardDropdown } from "./BoardDropdown";
import { IMAGE_ACCEPT, SPREADSHEET_ACCEPT, SPREADSHEET_AND_IMAGE_ACCEPT } from "./FileDropzone";
import { NamePicker } from "./NamePicker";
import { TagPicker } from "./TagPicker";

test("数值在 SSR 下保留千位、精度和百分比边界", () => {
  expect(render(h(AnimatedNumber, { value: 12345 })).includes(">12,345<")).toBe(true);
  expect(render(h(AnimatedQty, { value: 1234.5678912 })).includes(">1,234.567891<")).toBe(true);
  expect(render(h(AnimatedQty, { value: NaN })).includes(">0<")).toBe(true);
  for (const [value, total, label] of [
    [0, 0, "0%"], [0, 100, "0%"], [1, 1000, "&lt;1%"], [999, 1000, "99%"], [5, 5, "100%"],
  ] as const) {
    expect(render(h(AnimatedPercent, { value, total })).includes(`>${label}<`)).toBe(true);
  }
});

test("日期选择器按本地午夜展示闰日", () => {
  const value = "2024-02-29";
  const day = parseDateValue(value);
  expect([day.getFullYear(), day.getMonth(), day.getDate(), day.getHours()]).toEqual([2024, 1, 29, 0]);
  expect(render(h(BoardDatePicker, { value, onChange: () => {} })).includes(">2024/2/29<")).toBe(true);
});

test("表格和图片拖放的 MIME 与扩展名映射", () => {
  expect(SPREADSHEET_ACCEPT).toEqual({
    "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet": [".xlsx"],
    "application/vnd.ms-excel": [".xls"],
    "text/csv": [".csv"],
  });
  expect(IMAGE_ACCEPT).toEqual({
    "image/jpeg": [".jpg", ".jpeg"], "image/png": [".png"],
    "image/webp": [".webp"], "image/heic": [".heic"],
  });
  expect(SPREADSHEET_AND_IMAGE_ACCEPT).toEqual({ ...SPREADSHEET_ACCEPT, ...IMAGE_ACCEPT });
});

// SSR leaves portals closed. Render the dropdown's actual menu content separately.
function renderMenu(dropdown: ReactElement<ComponentProps<typeof BoardDropdown>>) {
  return render(dropdown.props.children(() => {}));
}

test("名称和标签选择器均渲染 cmdk 搜索与选项", () => {
  const props = { names: ["测试名称"], onChange: () => {}, onDelete: () => {} };
  for (const menu of [
    NamePicker({ ...props, label: "客户", value: "" }),
    TagPicker({ ...props, selection: [] }),
  ]) {
    const html = renderMenu(menu);
    for (const token of ["cmdk-root", "cmdk-input", "cmdk-list", "cmdk-item", "测试名称", "opacity-50"]) {
      expect(html.includes(token)).toBe(true);
    }
  }
});
