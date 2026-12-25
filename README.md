<div align="center">
  <img src="Assets/AppIcon.png" width="104" height="104" alt="Cadence Logo" />
  <h1>Cadence</h1>
  <p>跨平台订单与量产协作看板，基于 MyGo + React + 纯 Go SQLite，支持本地单机与线上服务端双模式。</p>
  <p>
    <code>Go 1.27</code> ·
    <code>MyGo</code> ·
    <code>React 19</code> ·
    <code>Tailwind CSS 4</code> ·
    <code>纯 Go SQLite（零 CGO）</code> ·
    <code>HTTP + SSE 双模式</code>
  </p>
</div>

---

## 核心亮点

### 全新首页总览（Home）与多看板管理

- 首页聚合跨看板待处理/逾期预警、量产订单交付进度、待办清单与全局搜索；完整适配浅色/深色模式。
- 样品看板、量产看板、自定义看板并存；看板内自定义阶段与完成态、拖拽或右键流转、自动归档（7/15/30/60 天）与随时恢复。
- 订单卡片支持客户/品牌联想目录、优先级（低/普通/高/紧急）、交期倒计时预警、多标签、跟进清单与附件链接。

![结构化多看板视图（浅色模式）](docs/screenshots/board-kanban.png)

### 量产订单工作区（ProductionOrder）

- 按明细追踪型号/品名、ERP 料号、尺码、规格工艺、订单数、制作数、出货数与交期。
- 环形进度与「制作 / 出货」双视图，支持分批制作与出货流水、一键发出现货、出货自动补产、撤销制作/出货流水。
- 与量产看板卡片双向关联、一键生成卡片；订单全数出齐后可一键完成关联量产卡。

![量产订单工作区](docs/screenshots/order-workspace.png)

### 双模式数据层与系统级安全存储

- **本机模式（默认）**：桌面端直接读写 `~/Library/Application Support/Cadence/cadence.sqlite`，100% 兼容 v1 Swift 版数据库与 JSON 备份。
- **线上同步 / 网页模式**：独立 `cadence-server` 提供 HTTP JSON API、SSE 实时同步与静态 Web 托管；桌面端切换至线上同步后，菜单栏托盘与 09:00 交期通知同步跟随远端数据源，不会串读本地旧数据。
- **凭证安全**：桌面端 DeepSeek API Key 与远端访问令牌均接入系统钥匙串（macOS Keychain / Windows Credential Manager），并自动完成旧明文配置的一次性迁移。

### DeepSeek AI 快捷助手与单据识图

- **AI 快捷助手（`⇧⌘A` / 首页「AI 助手」）**：直接粘贴微信群报产消息、客户需求，或按 `⌘V` 粘贴截图 / 拖入单据照片，一键提取结构化**报产明细**（匹配在制订单并校验超产）或**跟进卡片草稿**（含交期换算与清单项）。
- **单据图片 OCR**：订单导入与出货导入支持直接拖入或粘贴 `.png / .jpg / .webp / .heic` 单据图片（macOS 自动调用系统 Apple Vision 本地精准中英文表格识字，跨平台亦支持配置视觉模型或 `tesseract` 回退）。
- **表格智能解析**：导入 `.xlsx` / `.csv`（UTF-8、GB18030 自动识别）/ `.xls` 表格，大表并发分片调用 DeepSeek，程序侧兜底日期换算、同料号合并与重复出货预警。
- 密钥三级读取：系统钥匙串 / 自定义配置 → `~/.config/codexquota/deepseek.json` → `DEEPSEEK_API_KEY`。

### 原生 MCP Server 与 Agent CLI（本地 + 远端）

- **原生 MCP Server（`cadence mcp`）**：基于 stdio JSON-RPC 2.0，开箱暴露 15 个读写工具（工作区总览、看板/卡片/订单查询、跨订单未交汇总、建卡改卡、报产、登记出货、现货直出、自动完成关联卡），支持 `--db` 本机、`--server`/`--token` 远端以及 `--read-only` 只读模式；可在「设置 → AI 解析」一键复制客户端配置 JSON。
- **Agent CLI**：支持本机 SQLite 直连与 `--server URL --token TOKEN`（或环境变量 `CADENCE_SERVER` / `CADENCE_API_TOKEN`）远端直连，全量紧凑 JSON 输出与规范退出码（`0` / `1`）。

### 桌面端版本检查与自动更新

- 接入 MyGo 原生 `Updater`（支持签名增量更新、进度提示、一键重启及异常启动自动回退），未配置签名公钥的本地/测试构建自动回退检测 GitHub Releases 新版本。

![量产看板与深色模式适配](docs/screenshots/board-dark.png)

---

## 快速开始

### 运行测试

```bash
cd mygo
go test -race -count=1 ./...
bun install
bun run typecheck
bun test
```

### 打包与安装桌面版（macOS）

```bash
# 构建 dist/Cadence.app、dist/cadence、dist/cadence-cli、dist/cadence-server
bash scripts/build_app.sh

# 构建并更新 /Applications/Cadence.app
bash scripts/build_app.sh --install
open /Applications/Cadence.app
```

### 启动独立服务端 / 网页模式

```bash
cd mygo
bun run build:web
go build -o ../dist/cadence-server ./cmd/cadence-server
../dist/cadence-server --addr 0.0.0.0:8787 --web ./dist --token "your-secret-token"
```

> 监听非本机回环地址时默认强制要求 `--token`（或 `CADENCE_API_TOKEN`）。

---

## Agent 命令行

打包后使用 `./dist/cadence --help` 或 `./dist/cadence-cli --help`。全局连接选项放在子命令前：

```bash
# 本机模式
./dist/cadence boards
./dist/cadence list --search 样品 --status all
./dist/cadence create --board "$BOARD_ID" --title 样品 --client 示例客户 --brand 示例品牌 --add-item 核对数量
./dist/cadence order list --client 示例客户 --search FX --status all
./dist/cadence order create --name PO-001 --client 示例客户 --generate-card
./dist/cadence order produce "$ORDER_ID" --item "$ITEM_ID" --qty 40
./dist/cadence order ship "$ORDER_ID" --item "$ITEM_ID" --qty 30 --batch SH-001

# 远端服务端模式
./dist/cadence --server https://cadence.example.com --token "$CADENCE_API_TOKEN" boards
CADENCE_SERVER=https://cadence.example.com CADENCE_API_TOKEN=secret ./dist/cadence order list
```

---

## 迭代路线图（Roadmap）

定位：**小团队多人协作 + 桌面/服务端协同 + AI/Agent 深度集成**（原生 Swift v1 已保留在 `v1-swift` 归档标签）。

- **M0｜v2 底座收口与协作前置纠偏（已完成）**：主干合入（Swift v1 归档至 `v1-swift`）、统一构建/CI 脚本、修复线上模式托盘/通知数据源分裂、接入系统钥匙串保护凭证、补齐 CLI 远端模式。
- **M4｜AI 协同与分发体验（已完成）**：原生 MCP Server（`cadence mcp`，支持本地/远端/只读）、AI 快捷助手（`⇧⌘A` 文字与单据图片 OCR 报产/建卡及导入识图）、MyGo 桌面端自动更新检查与升级入口。
- **M1｜小团队多人协作服务端（下一阶段）**：多账号与角色权限（RBAC）、操作审计流、增量同步与冲突提示、云端附件存储与预览、Docker / 定时备份一键自托管。
- **M2｜日常跟单交付闭环**：单订单制作明细 / 出货明细 PDF 与 Excel 导出（复用 MyGo `PrintToPDF`）、跨订单按料号/客户未交汇总看板、团队级 Webhook / 日历交期预警。
- **M3｜MyGo 原生移动端（搁置待排期）**：iOS / Android 原生宿主适配、窄屏触控交互、现场拍照上传与弱网离线队列。

---

## 数据存储与备份

- macOS 本机数据库：`~/Library/Application Support/Cadence/cadence.sqlite`（首次打开时自动兼容迁移旧版 `OrderBoard` 数据库）。
- JSON 备份包含全部看板、阶段、卡片、清单、量产订单、流水与附件书签，不含外部文件本体。
