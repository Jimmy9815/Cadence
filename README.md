# Cadence

macOS 14+ 本地订单看板。使用 Swift 6.4 Command Line Tools、SwiftUI、AppKit 和系统 SQLite，无需 Xcode 或第三方依赖。

在项目根目录执行：

```bash
source scripts/clt-env.sh
swift test
swift build
bash scripts/build_app.sh
open dist/Cadence.app
```

第一行在 `.build` 内链接当前 SDK，避免旧版残留 SDK 导致 Swift Build 启动失败。打包脚本会生成本机临时签名的应用。

- 点击订单编辑，拖动或右键切换阶段。删除阶段前需要移走所有订单，包括归档订单。
- 菜单栏或 ⌘⇧⌥N 快速录入当前看板的第一阶段。快捷键被占用时仍可使用菜单栏。
- 应用版获通知权限后，在交付日当地时间 09:00 提醒，按先后安排最多 64 条。已完成和归档订单不提醒。
- 数据库位于 `~/Library/Application Support/Cadence/cadence.sqlite`。JSON 备份含全部看板、归档、清单及文件路径和书签，不含文件本体。请妥善保管备份。

升级前请退出旧版。Cadence 首次打开数据库时会自动复制旧数据库和已有的 WAL、SHM 文件，保留原目录。已有新数据库不会被覆盖。应用会一次性导入旧偏好，读取 DeepSeek 密钥时优先使用新钥匙串条目。

## Agent 命令行

打包后使用 `./dist/cadence --help`。移动应用后也可直接运行
`/路径/Cadence.app/Contents/MacOS/Cadence cli --help`。无需打开窗口或授予辅助功能权限。

```bash
./dist/cadence boards
./dist/cadence list --search 样品 --status all
./dist/cadence create --board "$BOARD_ID" --title 样品 --client 示例客户 --brand 示例品牌 --add-item 核对数量
./dist/cadence get "$ORDER_ID"
./dist/cadence update "$ORDER_ID" --priority urgent --due 2027-01-15 --tags 样品,加急
./dist/cadence update "$ORDER_ID" --done "$ITEM_ID"
./dist/cadence move "$ORDER_ID" --stage "$STAGE_ID"
./dist/cadence archive "$ORDER_ID"
./dist/cadence restore "$ORDER_ID"
```

- 先用 `boards` 读取 boards、stages 的 id。多看板新建时指定看板或阶段。省略阶段时使用该看板第一阶段。移动仅限同一看板。
- `list` 默认返回所有看板未归档订单的 JSON 数组，可按 `--board`、`--stage`、`--status active|archived|all` 和 `--search` 组合过滤。用返回的 id 操作订单，清单使用 items 中的 id。
- `get` 和写入命令返回单个订单 JSON。更新仅修改指定字段，标签整组替换。交付日按本地日期处理，未设置时省略 due，使用 `--due none` 清除。附件只返回数量。命令行不提供永久删除。
- 成功退出码 0，失败退出码 1，错误 JSON 写入 stderr。新建和追加清单前请先核对，重复执行会新增记录。
- CLI 和应用共用本机数据库。CLI 写入成功后立即通知主窗口刷新，应用回到前台时也会检查变更，并保留每秒轮询。更新后请同步替换已安装的应用并重新启动。应用退出时通过 CLI 修改的提醒，在下次启动应用时重新安排。

### 量产订单（ProductionOrder）

使用 `./dist/cadence order --help` 查看完整参数。以下 ID 从上一步返回的 JSON 读取，订单和看板卡片各有独立 ID。

```bash
./dist/cadence order list --client 示例客户 --brand 示例品牌 --search FX --status all
./dist/cadence order create --name PO-001 --client 示例客户 --brand 示例品牌 --generate-card
./dist/cadence order update "$ORDER_ID" --due 2027-01-15
./dist/cadence order add-item "$ORDER_ID" --model FX --ordered 100 --unit 件
./dist/cadence order update-item "$ORDER_ID" "$ITEM_ID" --size L
./dist/cadence order produce "$ORDER_ID" --item "$ITEM_ID" --qty 40
./dist/cadence order ship "$ORDER_ID" --item "$ITEM_ID" --qty 30 --batch SH-001
./dist/cadence order ship-stock "$ORDER_ID" --item "$ITEM_ID"
./dist/cadence order get "$ORDER_ID"
```

- `list` 默认返回未归档订单，支持 `active|archived|all`。搜索覆盖订单名称、客户、品牌、备注及明细的型号、编码、尺码、规格和备注。其余命令返回最新的单个订单。
- `--po` 与 `--name` 二选一。更新订单或明细可用 `--due none` 清除交期。`remove-item ORDER_ID ITEM_ID` 仅可移除无流水明细。
- `ship` 默认生成批次号并使用当天日期，加 `--auto-produce` 可补足产量。`ship-stock` 发出该明细全部现货。用 `undo-ship ORDER_ID BATCH_ID` 撤销出货，用 `undo-produce LOG_ID` 撤销制作。ID 分别取自 `batches[].id` 和 `items[].logs[].id`，撤销出货会保留补产流水。
- `link|unlink ORDER_ID --card CARD_ID` 关联或解绑量产卡片，`generate-card ORDER_ID` 新建并关联卡片。`archive|restore ORDER_ID` 归档或恢复订单，不支持永久删除订单。

## 下拉菜单与日期组件

新页面优先复用 `Sources/Cadence/Components/`。在页面或对话框的最外层挂一次 `.dropdownHost()`，放在滚动区和裁剪边界之外。浮层会根据窗口空间调整位置，点击外部或按 Esc 关闭。

```swift
BoardDropdown(width: 224) {
    HStack { Text(status); DisclosureMark() }
} content: { close in
    PanelList(count: statuses.count) {
        ForEach(statuses, id: \.self) { item in
            PanelRow(title: item, selected: item == status) {
                status = item
                close()
            }
        }
    }
}
```

- `PanelRow` 支持图标、色点、选中标记和文字颜色。`PanelList` 超过七行可滚动。统一在 `BoardDropdown.swift` 调整浮层和行样式。
- `NamePicker(label: "客户", value: $card.client, names: names)` 支持搜索、选择和新建。客户和品牌去除首尾空白后各限 20 个 UTF-8 字节，超限时保留输入供修改。候选名称由调用方提供，确认只更新绑定，保存由订单编辑器负责。
- `BoardDatePicker(selection: $card.due)` 接收可选日期。月历按本地时区使用公历，周一开头，固定六行。翻月不改变绑定，点选日期或快捷项才提交。

更新后运行 `swift test`，再检查小窗口浮层边界、中文输入、Esc 关闭和跨月选择。

### 录入字数

看板名称最多 15 字，阶段名称 8 字，单个标签 10 字，订单名称和每条跟进事项各 50 字。按去除首尾空白后的可见字符计数，标签按中英文逗号拆分。备注和搜索不限长。

订单编辑器通过 `TagPicker(selection:names:)` 多选标签。候选来自所有看板的订单（含归档）和当前草稿。点击勾选或取消，输入后回车可新建，也支持用中英文逗号批量添加。点击「完成」收起菜单，保存订单后生效。
