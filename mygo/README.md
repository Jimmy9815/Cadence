# Cadence (MyGo 跨平台双模式版)

基于 [MyGo](https://github.com/egoist/mygo) + React + TypeScript + Tailwind CSS 重写的 Cadence，完整复刻原 macOS Swift 版全部业务功能，并原生支持：

- **跨平台桌面 / 移动**：macOS `.app`、Windows `.exe`、Linux、iOS、Android（纯 Go，零 CGO）。
- **双模式数据层**：
  1. **本地模式（默认）**：桌面端通过 MyGo IPC 直接读写本地 SQLite，100% 兼容原有 `~/Library/Application Support/Cadence/cadence.sqlite` 数据库与 JSON 备份格式。
  2. **网页 / 线上服务端模式**：启动独立 Go HTTP REST + SSE 服务端，浏览器直接访问，或桌面端在「设置 → 同步与数据」中填写服务器地址即切换为多端实时同步。
- **Agent CLI 1:1 兼容**：保留全部 `boards / list / get / create / update / move / archive / restore / order ...` 命令。

## 开发

```bash
cd mygo
bun install
bun run dev            # 桌面端开发（热重载）
bun run dev:ios        # iOS 模拟器/真机
bun run dev:android    # Android 模拟器/真机
```

### 网页 / 线上服务端开发

```bash
# 终端 1：启动 Go HTTP + SSE 服务端（默认 127.0.0.1:8787）
go run ./cmd/cadence-server --addr 127.0.0.1:8787

# 终端 2：启动 Vite 前端（自动代理 /api 到 8787）
bun run dev:web
```

### 生产模式单二进制部署 Web 服务端

```bash
bun run build:web
go build -o build/cadence-server ./cmd/cadence-server
./build/cadence-server --addr 0.0.0.0:8787 --web ./dist --token "your-secret-token"
```

> 监听非本机回环地址（如 `0.0.0.0`）时默认强制要求 `--token`（或环境变量 `CADENCE_API_TOKEN`），客户端在「设置 → 通用 → 数据存储与线上同步」填入相同令牌即可连接。

## 打包发布

```bash
bun run build                                                # macOS .app + .dmg
bunx mygo build -platform darwin/arm64 -skip-dmg             # 仅 macOS .app
bunx mygo build -platform windows/amd64 -skip-installer      # Windows .exe（无需 CGO，可在 macOS 直接交叉编译）
```

## Agent CLI

```bash
# 本地模式
go run ./cmd/cadence-cli boards
go run ./cmd/cadence-cli order list

# 远端服务端模式（或通过环境变量 CADENCE_SERVER / CADENCE_API_TOKEN）
go run ./cmd/cadence-cli --server https://cadence.example.com --token "your-secret-token" boards
go run ./cmd/cadence-cli --server https://cadence.example.com --token "your-secret-token" order list

# 或通过打包后的桌面程序调用
./build/darwin-arm64/Cadence.app/Contents/MacOS/Cadence cli boards
```

## 测试

```bash
go test -v -count=1 ./...
bun run build:web
```
