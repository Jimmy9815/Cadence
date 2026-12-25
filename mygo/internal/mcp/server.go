package mcp

import (
	"bufio"
	"context"
	"encoding/json"
	"flag"
	"fmt"
	"io"
	"math"
	"os"
	"sort"
	"strings"
	"time"

	"cadence/internal/domain"
	"cadence/internal/remote"
	"cadence/internal/store"
)

const (
	ServerName      = "cadence"
	ServerVersion   = "2.0.0"
	ProtocolVersion = "2024-11-05"
)

// Backend abstracts local SQLite and remote HTTP cadence-server for MCP tools.
type Backend interface {
	Snapshot(ctx context.Context) (domain.Snapshot, error)
	SaveCard(ctx context.Context, card domain.Card, isNew bool) (domain.Snapshot, error)
	SaveOrder(ctx context.Context, order domain.ProductionOrder, isNew, generate bool) (domain.Snapshot, error)
	SaveOrderItem(ctx context.Context, item domain.OrderItem, order domain.ProductionOrder, deleting bool) (domain.Snapshot, error)
	Produce(ctx context.Context, orderID string, values map[string]float64) (domain.Snapshot, error)
	ImportShipments(ctx context.Context, batch domain.ShipmentBatch, lines []store.ShipmentLineInput, orders []domain.ProductionOrder, autoProduce bool) (domain.Snapshot, error)
	ShipStock(ctx context.Context, order domain.ProductionOrder, itemID string) (domain.Snapshot, error)
	CompleteLinkedCards(ctx context.Context, orderID string) (int, domain.Snapshot, error)
}

type localBackend struct{ db *store.DB }

func (b localBackend) Snapshot(_ context.Context) (domain.Snapshot, error) { return b.db.Snapshot() }
func (b localBackend) SaveCard(_ context.Context, card domain.Card, isNew bool) (domain.Snapshot, error) {
	if err := b.db.ApplyCardDraft(card, isNew, false); err != nil {
		return domain.Snapshot{}, err
	}
	return b.db.Snapshot()
}
func (b localBackend) SaveOrder(_ context.Context, order domain.ProductionOrder, isNew, generate bool) (domain.Snapshot, error) {
	if err := b.db.SaveOrder(order, isNew, generate); err != nil {
		return domain.Snapshot{}, err
	}
	return b.db.Snapshot()
}
func (b localBackend) SaveOrderItem(_ context.Context, item domain.OrderItem, order domain.ProductionOrder, deleting bool) (domain.Snapshot, error) {
	if err := b.db.SaveOrderItem(item, order, deleting); err != nil {
		return domain.Snapshot{}, err
	}
	return b.db.Snapshot()
}
func (b localBackend) Produce(_ context.Context, orderID string, values map[string]float64) (domain.Snapshot, error) {
	if err := b.db.Produce(orderID, values); err != nil {
		return domain.Snapshot{}, err
	}
	return b.db.Snapshot()
}
func (b localBackend) ImportShipments(_ context.Context, batch domain.ShipmentBatch, lines []store.ShipmentLineInput, orders []domain.ProductionOrder, autoProduce bool) (domain.Snapshot, error) {
	if err := b.db.ImportShipments(batch, lines, orders, autoProduce); err != nil {
		return domain.Snapshot{}, err
	}
	return b.db.Snapshot()
}
func (b localBackend) ShipStock(_ context.Context, order domain.ProductionOrder, itemID string) (domain.Snapshot, error) {
	if err := b.db.ShipStock(order, itemID); err != nil {
		return domain.Snapshot{}, err
	}
	return b.db.Snapshot()
}
func (b localBackend) CompleteLinkedCards(_ context.Context, orderID string) (int, domain.Snapshot, error) {
	moved, err := b.db.CompleteLinkedCards(orderID)
	if err != nil {
		return 0, domain.Snapshot{}, err
	}
	snap, err := b.db.Snapshot()
	return moved, snap, err
}

type remoteBackend struct{ client *remote.Client }

func (b remoteBackend) Snapshot(ctx context.Context) (domain.Snapshot, error) {
	return b.client.Snapshot(ctx)
}
func (b remoteBackend) SaveCard(ctx context.Context, card domain.Card, isNew bool) (domain.Snapshot, error) {
	return b.client.ApplyCardDraft(ctx, card, isNew, false)
}
func (b remoteBackend) SaveOrder(ctx context.Context, order domain.ProductionOrder, isNew, generate bool) (domain.Snapshot, error) {
	return b.client.SaveOrder(ctx, order, isNew, generate)
}
func (b remoteBackend) SaveOrderItem(ctx context.Context, item domain.OrderItem, order domain.ProductionOrder, deleting bool) (domain.Snapshot, error) {
	return b.client.SaveOrderItem(ctx, item, order, deleting)
}
func (b remoteBackend) Produce(ctx context.Context, orderID string, values map[string]float64) (domain.Snapshot, error) {
	return b.client.Produce(ctx, orderID, values)
}
func (b remoteBackend) ImportShipments(ctx context.Context, batch domain.ShipmentBatch, lines []store.ShipmentLineInput, orders []domain.ProductionOrder, autoProduce bool) (domain.Snapshot, error) {
	return b.client.ImportShipments(ctx, batch, lines, orders, autoProduce)
}
func (b remoteBackend) ShipStock(ctx context.Context, order domain.ProductionOrder, itemID string) (domain.Snapshot, error) {
	return b.client.ShipStock(ctx, order, itemID)
}
func (b remoteBackend) CompleteLinkedCards(ctx context.Context, orderID string) (int, domain.Snapshot, error) {
	res, err := b.client.CompleteLinkedCards(ctx, orderID)
	return res.Moved, res.Snapshot, err
}

// Options configures the MCP Server.
type Options struct {
	ReadOnly bool
}

// Server serves Cadence over Model Context Protocol (JSON-RPC 2.0 over stdio).
type Server struct {
	backend  Backend
	readOnly bool
}

func NewServer(backend Backend, opts Options) *Server {
	return &Server{backend: backend, readOnly: opts.ReadOnly}
}

func NewLocalServer(db *store.DB, opts Options) *Server {
	return NewServer(localBackend{db: db}, opts)
}

func NewRemoteServer(client *remote.Client, opts Options) *Server {
	return NewServer(remoteBackend{client: client}, opts)
}

// RunCLI parses `cadence mcp` flags and runs the stdio MCP server until EOF or context cancel.
func RunCLI(ctx context.Context, args []string, stdin io.Reader, stdout, stderr io.Writer) int {
	fs := flag.NewFlagSet("mcp", flag.ContinueOnError)
	fs.SetOutput(stderr)
	dbPath := fs.String("db", "", "本机 SQLite 数据库路径")
	serverURL := fs.String("server", "", "远端 cadence-server 地址（默认回退环境变量 CADENCE_SERVER）")
	token := fs.String("token", "", "远端访问令牌（默认回退环境变量 CADENCE_API_TOKEN）")
	readOnly := fs.Bool("read-only", false, "只读模式（仅暴露查询类工具，禁止任何写入操作）")
	if err := fs.Parse(args); err != nil {
		if err == flag.ErrHelp {
			return 0
		}
		return 1
	}

	rawDB := strings.TrimSpace(*dbPath)
	rawServer := strings.TrimSpace(*serverURL)
	rawToken := strings.TrimSpace(*token)
	if rawDB != "" && rawServer != "" {
		_, _ = fmt.Fprintln(stderr, "error: --db 与 --server 不能同时使用")
		return 1
	}
	if rawServer == "" && rawDB == "" {
		rawServer = strings.TrimSpace(os.Getenv("CADENCE_SERVER"))
		if rawServer == "" {
			rawServer = strings.TrimSpace(os.Getenv("CADENCE_SERVER_URL"))
		}
	}

	var srv *Server
	if rawServer != "" {
		if rawToken == "" {
			rawToken = strings.TrimSpace(os.Getenv("CADENCE_API_TOKEN"))
		}
		cl, err := remote.New(rawServer, rawToken)
		if err != nil {
			_, _ = fmt.Fprintf(stderr, "error: %v\n", err)
			return 1
		}
		srv = NewRemoteServer(cl, Options{ReadOnly: *readOnly})
	} else {
		db, err := store.Open(rawDB)
		if err != nil {
			_, _ = fmt.Fprintf(stderr, "error: %v\n", err)
			return 1
		}
		defer db.Close()
		srv = NewLocalServer(db, Options{ReadOnly: *readOnly})
	}

	if err := srv.ServeStdio(ctx, stdin, stdout); err != nil && ctx.Err() == nil {
		_, _ = fmt.Fprintf(stderr, "mcp error: %v\n", err)
		return 1
	}
	return 0
}

type rpcRequest struct {
	JSONRPC string          `json:"jsonrpc"`
	ID      json.RawMessage `json:"id,omitempty"`
	Method  string          `json:"method"`
	Params  json.RawMessage `json:"params,omitempty"`
}

type rpcResponse struct {
	JSONRPC string          `json:"jsonrpc"`
	ID      json.RawMessage `json:"id"`
	Result  any             `json:"result,omitempty"`
	Error   *rpcError       `json:"error,omitempty"`
}

type rpcError struct {
	Code    int    `json:"code"`
	Message string `json:"message"`
}

type toolDefinition struct {
	Name        string         `json:"name"`
	Description string         `json:"description"`
	InputSchema map[string]any `json:"inputSchema"`
	write       bool
}

type toolCallParams struct {
	Name      string          `json:"name"`
	Arguments json.RawMessage `json:"arguments"`
}

type toolCallResult struct {
	Content []toolContent `json:"content"`
	IsError bool          `json:"isError,omitempty"`
}

type toolContent struct {
	Type string `json:"type"`
	Text string `json:"text"`
}

// ServeStdio reads newline-delimited JSON-RPC 2.0 messages from r and writes responses to w.
func (s *Server) ServeStdio(ctx context.Context, r io.Reader, w io.Writer) error {
	scanner := bufio.NewScanner(r)
	scanner.Buffer(make([]byte, 64*1024), 16*1024*1024)
	enc := json.NewEncoder(w)
	enc.SetEscapeHTML(false)

	for scanner.Scan() {
		if ctx.Err() != nil {
			return ctx.Err()
		}
		line := strings.TrimSpace(scanner.Text())
		if line == "" {
			continue
		}
		var req rpcRequest
		if err := json.Unmarshal([]byte(line), &req); err != nil {
			_ = enc.Encode(rpcResponse{
				JSONRPC: "2.0",
				ID:      json.RawMessage("null"),
				Error:   &rpcError{Code: -32700, Message: "invalid JSON: " + err.Error()},
			})
			continue
		}
		// Notifications carry no id and expect no response.
		if len(req.ID) == 0 || string(req.ID) == "null" {
			continue
		}
		resp := s.handleRequest(ctx, req)
		if err := enc.Encode(resp); err != nil {
			return err
		}
	}
	return scanner.Err()
}

func (s *Server) handleRequest(ctx context.Context, req rpcRequest) rpcResponse {
	switch req.Method {
	case "initialize":
		var p struct {
			ProtocolVersion string `json:"protocolVersion"`
		}
		_ = json.Unmarshal(req.Params, &p)
		proto := ProtocolVersion
		if strings.TrimSpace(p.ProtocolVersion) != "" {
			proto = p.ProtocolVersion
		}
		return rpcResponse{
			JSONRPC: "2.0",
			ID:      req.ID,
			Result: map[string]any{
				"protocolVersion": proto,
				"capabilities": map[string]any{
					"tools": map[string]any{},
				},
				"serverInfo": map[string]any{
					"name":    ServerName,
					"version": ServerVersion,
				},
			},
		}
	case "ping":
		return rpcResponse{JSONRPC: "2.0", ID: req.ID, Result: map[string]any{}}
	case "tools/list":
		all := s.toolDefs()
		visible := make([]toolDefinition, 0, len(all))
		for _, td := range all {
			if s.readOnly && td.write {
				continue
			}
			visible = append(visible, td)
		}
		return rpcResponse{
			JSONRPC: "2.0",
			ID:      req.ID,
			Result:  map[string]any{"tools": visible},
		}
	case "tools/call":
		var params toolCallParams
		if err := json.Unmarshal(req.Params, &params); err != nil {
			return rpcResponse{
				JSONRPC: "2.0",
				ID:      req.ID,
				Error:   &rpcError{Code: -32602, Message: "invalid tool call params: " + err.Error()},
			}
		}
		return rpcResponse{
			JSONRPC: "2.0",
			ID:      req.ID,
			Result:  s.callTool(ctx, params.Name, params.Arguments),
		}
	default:
		return rpcResponse{
			JSONRPC: "2.0",
			ID:      req.ID,
			Error:   &rpcError{Code: -32601, Message: "method not found: " + req.Method},
		}
	}
}

func (s *Server) toolDefs() []toolDefinition {
	obj := func(props map[string]any, req ...string) map[string]any {
		schema := map[string]any{
			"type":       "object",
			"properties": props,
		}
		if len(req) > 0 {
			schema["required"] = req
		}
		return schema
	}
	return []toolDefinition{
		{
			Name:        "cadence_overview",
			Description: "获取 Cadence 工作区总览：看板数量、在制订单统计、逾期/临期卡片与订单预警。",
			InputSchema: obj(map[string]any{
				"upcomingDays": map[string]any{"type": "integer", "description": "临期窗口天数（默认 7）"},
			}),
		},
		{
			Name:        "cadence_list_boards",
			Description: "列出所有看板、默认看板 ID 及其阶段（包含 done 完成态标记）。",
			InputSchema: obj(map[string]any{}),
		},
		{
			Name:        "cadence_list_cards",
			Description: "按看板、阶段、客户、品牌、优先级、归档状态或关键词筛选看板卡片。",
			InputSchema: obj(map[string]any{
				"boardId":  map[string]any{"type": "string"},
				"stageId":  map[string]any{"type": "string"},
				"client":   map[string]any{"type": "string"},
				"brand":    map[string]any{"type": "string"},
				"priority": map[string]any{"type": "string", "enum": []string{"low", "medium", "high", "urgent"}},
				"status":   map[string]any{"type": "string", "enum": []string{"active", "archived", "all"}, "description": "默认 active"},
				"search":   map[string]any{"type": "string"},
			}),
		},
		{
			Name:        "cadence_get_card",
			Description: "按卡片 ID 获取完整卡片详情（含清单事项、标签、备注、交期与关联卡片）。",
			InputSchema: obj(map[string]any{
				"cardId": map[string]any{"type": "string"},
			}, "cardId"),
		},
		{
			Name:        "cadence_list_orders",
			Description: "列出量产订单及其订购/制作/出货/现货与逾期统计，支持按客户、品牌、状态或关键词过滤。",
			InputSchema: obj(map[string]any{
				"client": map[string]any{"type": "string"},
				"brand":  map[string]any{"type": "string"},
				"search": map[string]any{"type": "string"},
				"status": map[string]any{"type": "string", "enum": []string{"active", "archived", "all"}, "description": "默认 active"},
			}),
		},
		{
			Name:        "cadence_get_order",
			Description: "按订单 ID 或 PO 名称获取完整量产订单明细、制作流水与出货批次。",
			InputSchema: obj(map[string]any{
				"orderId": map[string]any{"type": "string", "description": "订单 ID"},
				"po":      map[string]any{"type": "string", "description": "订单 PO 名称（未传 orderId 时按精确 PO 查找）"},
			}),
		},
		{
			Name:        "cadence_unshipped_summary",
			Description: "跨订单汇总所有未出齐明细的欠交数量、待产缺口、现有库存与最早交期。",
			InputSchema: obj(map[string]any{
				"groupBy": map[string]any{"type": "string", "enum": []string{"model", "code", "client", "order"}, "description": "汇总维度，默认 model"},
				"client":  map[string]any{"type": "string", "description": "可选：按客户过滤"},
				"search":  map[string]any{"type": "string", "description": "可选：按 PO/型号/料号过滤"},
			}),
		},
		{
			Name:        "cadence_create_card",
			Description: "新建看板卡片（不删除任何数据）。",
			InputSchema: obj(map[string]any{
				"title":    map[string]any{"type": "string", "description": "卡片名称"},
				"boardId":  map[string]any{"type": "string", "description": "看板 ID（省略时使用默认看板）"},
				"stageId":  map[string]any{"type": "string", "description": "阶段 ID（省略时使用该看板第一阶段）"},
				"client":   map[string]any{"type": "string"},
				"brand":    map[string]any{"type": "string"},
				"priority": map[string]any{"type": "string", "enum": []string{"low", "medium", "high", "urgent"}},
				"due":      map[string]any{"type": "string", "description": "YYYY-MM-DD"},
				"tags":     map[string]any{"type": "array", "items": map[string]any{"type": "string"}},
				"notes":    map[string]any{"type": "string"},
				"items":    map[string]any{"type": "array", "items": map[string]any{"type": "string"}, "description": "跟进清单事项标题列表"},
			}, "title"),
			write: true,
		},
		{
			Name:        "cadence_update_card",
			Description: "更新卡片字段、流转阶段、勾选/取消清单事项、归档或恢复卡片。",
			InputSchema: obj(map[string]any{
				"cardId":      map[string]any{"type": "string"},
				"title":       map[string]any{"type": "string"},
				"stageId":     map[string]any{"type": "string", "description": "移动到同看板的目标阶段 ID"},
				"client":      map[string]any{"type": "string"},
				"brand":       map[string]any{"type": "string"},
				"priority":    map[string]any{"type": "string", "enum": []string{"low", "medium", "high", "urgent"}},
				"due":         map[string]any{"type": "string", "description": "YYYY-MM-DD 或 none 表示清除"},
				"tags":        map[string]any{"type": "array", "items": map[string]any{"type": "string"}},
				"notes":       map[string]any{"type": "string"},
				"addItems":    map[string]any{"type": "array", "items": map[string]any{"type": "string"}},
				"doneItemIds": map[string]any{"type": "array", "items": map[string]any{"type": "string"}},
				"undoItemIds": map[string]any{"type": "array", "items": map[string]any{"type": "string"}},
				"archived":    map[string]any{"type": "boolean"},
			}, "cardId"),
			write: true,
		},
		{
			Name:        "cadence_create_order",
			Description: "新建量产订单，可同时附带明细列表并自动生成关联量产看板卡片。",
			InputSchema: obj(map[string]any{
				"po":           map[string]any{"type": "string", "description": "订单名称 / PO 号"},
				"client":       map[string]any{"type": "string"},
				"brand":        map[string]any{"type": "string"},
				"due":          map[string]any{"type": "string", "description": "主交期 YYYY-MM-DD"},
				"notes":        map[string]any{"type": "string"},
				"generateCard": map[string]any{"type": "boolean", "description": "是否同时生成并关联量产看板卡片"},
				"items": map[string]any{
					"type": "array",
					"items": obj(map[string]any{
						"model":   map[string]any{"type": "string"},
						"code":    map[string]any{"type": "string"},
						"size":    map[string]any{"type": "string"},
						"spec":    map[string]any{"type": "string"},
						"ordered": map[string]any{"type": "number"},
						"unit":    map[string]any{"type": "string"},
						"due":     map[string]any{"type": "string"},
						"notes":   map[string]any{"type": "string"},
					}, "ordered"),
				},
			}, "po"),
			write: true,
		},
		{
			Name:        "cadence_add_order_item",
			Description: "向已有量产订单添加一条明细。",
			InputSchema: obj(map[string]any{
				"orderId": map[string]any{"type": "string"},
				"model":   map[string]any{"type": "string"},
				"code":    map[string]any{"type": "string"},
				"size":    map[string]any{"type": "string"},
				"spec":    map[string]any{"type": "string"},
				"ordered": map[string]any{"type": "number"},
				"unit":    map[string]any{"type": "string"},
				"due":     map[string]any{"type": "string"},
				"notes":   map[string]any{"type": "string"},
			}, "orderId", "ordered"),
			write: true,
		},
		{
			Name:        "cadence_record_production",
			Description: "登记一条或多条订单明细的生产完成数量（报产）。",
			InputSchema: obj(map[string]any{
				"orderId": map[string]any{"type": "string"},
				"items": map[string]any{
					"type": "array",
					"items": obj(map[string]any{
						"itemId": map[string]any{"type": "string"},
						"qty":    map[string]any{"type": "number"},
					}, "itemId", "qty"),
				},
			}, "orderId", "items"),
			write: true,
		},
		{
			Name:        "cadence_record_shipment",
			Description: "登记出货批次（支持一次跨多条明细或多个订单入账，可选自动补产）。",
			InputSchema: obj(map[string]any{
				"batchNumber": map[string]any{"type": "string", "description": "批次号，省略时自动生成 SH-xxxx"},
				"shippedAt":   map[string]any{"type": "string", "description": "出货日期 YYYY-MM-DD，默认当天"},
				"notes":       map[string]any{"type": "string"},
				"autoProduce": map[string]any{"type": "boolean", "description": "现货不足时是否自动补齐制作数（默认 true）"},
				"lines": map[string]any{
					"type": "array",
					"items": obj(map[string]any{
						"orderId": map[string]any{"type": "string"},
						"itemId":  map[string]any{"type": "string"},
						"qty":     map[string]any{"type": "number"},
					}, "orderId", "itemId", "qty"),
				},
			}, "lines"),
			write: true,
		},
		{
			Name:        "cadence_ship_stock",
			Description: "发出指定订单明细当前全部现货。",
			InputSchema: obj(map[string]any{
				"orderId": map[string]any{"type": "string"},
				"itemId":  map[string]any{"type": "string"},
			}, "orderId", "itemId"),
			write: true,
		},
		{
			Name:        "cadence_complete_linked_cards",
			Description: "将指定订单关联的未完成量产看板卡片一键移入已完成阶段。",
			InputSchema: obj(map[string]any{
				"orderId": map[string]any{"type": "string"},
			}, "orderId"),
			write: true,
		},
	}
}

func (s *Server) isWriteTool(name string) bool {
	for _, td := range s.toolDefs() {
		if td.Name == name {
			return td.write
		}
	}
	return false
}

func (s *Server) callTool(ctx context.Context, name string, rawArgs json.RawMessage) toolCallResult {
	if s.readOnly && s.isWriteTool(name) {
		return toolError("当前 MCP 服务运行在只读模式（--read-only），禁止写入操作")
	}
	if len(rawArgs) == 0 {
		rawArgs = json.RawMessage("{}")
	}

	var res any
	var err error
	switch name {
	case "cadence_overview":
		res, err = s.toolOverview(ctx, rawArgs)
	case "cadence_list_boards":
		res, err = s.toolListBoards(ctx)
	case "cadence_list_cards":
		res, err = s.toolListCards(ctx, rawArgs)
	case "cadence_get_card":
		res, err = s.toolGetCard(ctx, rawArgs)
	case "cadence_list_orders":
		res, err = s.toolListOrders(ctx, rawArgs)
	case "cadence_get_order":
		res, err = s.toolGetOrder(ctx, rawArgs)
	case "cadence_unshipped_summary":
		res, err = s.toolUnshippedSummary(ctx, rawArgs)
	case "cadence_create_card":
		res, err = s.toolCreateCard(ctx, rawArgs)
	case "cadence_update_card":
		res, err = s.toolUpdateCard(ctx, rawArgs)
	case "cadence_create_order":
		res, err = s.toolCreateOrder(ctx, rawArgs)
	case "cadence_add_order_item":
		res, err = s.toolAddOrderItem(ctx, rawArgs)
	case "cadence_record_production":
		res, err = s.toolRecordProduction(ctx, rawArgs)
	case "cadence_record_shipment":
		res, err = s.toolRecordShipment(ctx, rawArgs)
	case "cadence_ship_stock":
		res, err = s.toolShipStock(ctx, rawArgs)
	case "cadence_complete_linked_cards":
		res, err = s.toolCompleteLinkedCards(ctx, rawArgs)
	default:
		return toolError("未知工具：" + name)
	}
	if err != nil {
		return toolError(err.Error())
	}
	b, err := json.MarshalIndent(res, "", "  ")
	if err != nil {
		return toolError(err.Error())
	}
	return toolCallResult{
		Content: []toolContent{{Type: "text", Text: string(b)}},
	}
}

func toolError(msg string) toolCallResult {
	return toolCallResult{
		Content: []toolContent{{Type: "text", Text: msg}},
		IsError: true,
	}
}

func parseDay(v string) (time.Time, error) {
	t, err := time.ParseInLocation("2006-01-02", strings.TrimSpace(v), time.Local)
	if err != nil || t.Format("2006-01-02") != strings.TrimSpace(v) {
		return time.Time{}, domain.Err("日期格式应为 YYYY-MM-DD")
	}
	return t, nil
}

func formatOptDay(t *time.Time) *string {
	if t == nil {
		return nil
	}
	s := t.In(time.Local).Format("2006-01-02")
	return &s
}

func summarizeCard(c domain.Card) map[string]any {
	doneCount := 0
	for _, it := range c.Items {
		if it.Done {
			doneCount++
		}
	}
	return map[string]any{
		"id":            c.ID,
		"boardId":       c.BoardID,
		"stageId":       c.StageID,
		"title":         c.Title,
		"client":        c.Client,
		"brand":         c.Brand,
		"priority":      c.Priority,
		"due":           formatOptDay(c.Due),
		"tags":          c.Tags,
		"notes":         c.Notes,
		"archived":      c.Archived,
		"items":         c.Items,
		"itemsDone":     doneCount,
		"itemsTotal":    len(c.Items),
		"linkedCardIds": c.LinkedCardIDs,
		"updated":       c.Updated.UTC().Format(time.RFC3339),
	}
}

func summarizeOrder(o domain.ProductionOrder, snap domain.Snapshot, withDetails bool) map[string]any {
	now := time.Now()
	total := o.Total()
	produced := o.Produced()
	shipped := o.Shipped()
	linkedIDs := make([]string, 0, len(o.Links))
	for _, ln := range o.Links {
		linkedIDs = append(linkedIDs, ln.CardID)
	}
	out := map[string]any{
		"id":            o.ID,
		"po":            o.PO,
		"client":        o.Client,
		"brand":         o.Brand,
		"due":           formatOptDay(o.Due),
		"notes":         o.Notes,
		"archived":      o.Archived,
		"overdue":       o.Overdue(now),
		"total":         total,
		"produced":      produced,
		"shipped":       shipped,
		"unshipped":     math.Max(0, total-shipped),
		"stock":         o.Stock(),
		"itemCount":     len(o.Items),
		"linkedCardIds": linkedIDs,
		"updated":       o.Updated.UTC().Format(time.RFC3339),
	}
	if withDetails {
		items := make([]map[string]any, 0, len(o.Items))
		for _, it := range o.Items {
			sh := it.Shipped()
			items = append(items, map[string]any{
				"id":        it.ID,
				"model":     it.Model,
				"code":      it.Code,
				"size":      it.Size,
				"spec":      it.Spec,
				"ordered":   it.Ordered,
				"produced":  it.Produced,
				"shipped":   sh,
				"unshipped": math.Max(0, it.Ordered-sh),
				"stock":     it.Stock(),
				"unit":      it.Unit,
				"due":       formatOptDay(it.Due),
				"notes":     it.Notes,
				"logs":      it.Logs,
			})
		}
		out["items"] = items
		ids := o.BatchIDs()
		batches := make([]domain.ShipmentBatch, 0, len(ids))
		for _, b := range snap.Batches {
			if _, ok := ids[b.ID]; ok {
				batches = append(batches, b)
			}
		}
		out["batches"] = batches
	}
	return out
}

func (s *Server) toolOverview(ctx context.Context, rawArgs json.RawMessage) (any, error) {
	var args struct {
		UpcomingDays int `json:"upcomingDays"`
	}
	_ = json.Unmarshal(rawArgs, &args)
	if args.UpcomingDays <= 0 {
		args.UpcomingDays = 7
	}
	snap, err := s.backend.Snapshot(ctx)
	if err != nil {
		return nil, err
	}
	now := time.Now()
	doneStages := map[string]bool{}
	stageNames := map[string]string{}
	boardNames := map[string]string{}
	for _, b := range snap.Boards {
		boardNames[b.ID] = b.Name
	}
	for _, st := range snap.Stages {
		stageNames[st.ID] = st.Name
		if st.Done {
			doneStages[st.ID] = true
		}
	}

	activeCards := 0
	var overdueCards, upcomingCards []map[string]any
	for _, c := range snap.Cards {
		if c.Archived {
			continue
		}
		activeCards++
		if doneStages[c.StageID] || c.Due == nil {
			continue
		}
		days := domain.DaysLeft(*c.Due, now)
		if days <= args.UpcomingDays {
			entry := map[string]any{
				"id":       c.ID,
				"title":    c.Title,
				"board":    boardNames[c.BoardID],
				"stage":    stageNames[c.StageID],
				"client":   c.Client,
				"priority": c.Priority,
				"due":      formatOptDay(c.Due),
				"daysLeft": days,
			}
			if days < 0 {
				overdueCards = append(overdueCards, entry)
			} else {
				upcomingCards = append(upcomingCards, entry)
			}
		}
	}

	activeOrders := 0
	var totalOrdered, totalProduced, totalShipped float64
	var overdueOrders, upcomingOrders []map[string]any
	for _, o := range snap.Orders {
		if o.Archived {
			continue
		}
		activeOrders++
		totalOrdered += o.Total()
		totalProduced += o.Produced()
		totalShipped += o.Shipped()
		if o.Due != nil && o.Total() > 0 && !o.IsFullyShipped() {
			days := domain.DaysLeft(*o.Due, now)
			if days <= args.UpcomingDays {
				entry := map[string]any{
					"id":        o.ID,
					"po":        o.PO,
					"client":    o.Client,
					"due":       formatOptDay(o.Due),
					"daysLeft":  days,
					"ordered":   o.Total(),
					"produced":  o.Produced(),
					"shipped":   o.Shipped(),
					"unshipped": math.Max(0, o.Total()-o.Shipped()),
				}
				if days < 0 {
					overdueOrders = append(overdueOrders, entry)
				} else {
					upcomingOrders = append(upcomingOrders, entry)
				}
			}
		}
	}

	return map[string]any{
		"asOf":           now.Format("2006-01-02"),
		"upcomingDays":   args.UpcomingDays,
		"boardCount":     len(snap.Boards),
		"activeCards":    activeCards,
		"activeOrders":   activeOrders,
		"totalOrdered":   totalOrdered,
		"totalProduced":  totalProduced,
		"totalShipped":   totalShipped,
		"totalUnshipped": math.Max(0, totalOrdered-totalShipped),
		"overdueCards":   overdueCards,
		"upcomingCards":  upcomingCards,
		"overdueOrders":  overdueOrders,
		"upcomingOrders": upcomingOrders,
	}, nil
}

func (s *Server) toolListBoards(ctx context.Context) (any, error) {
	snap, err := s.backend.Snapshot(ctx)
	if err != nil {
		return nil, err
	}
	return map[string]any{
		"defaultBoardId": snap.DefaultBoardID,
		"boards":         snap.Boards,
		"stages":         snap.Stages,
	}, nil
}

func (s *Server) toolListCards(ctx context.Context, rawArgs json.RawMessage) (any, error) {
	var args struct {
		BoardID  string `json:"boardId"`
		StageID  string `json:"stageId"`
		Client   string `json:"client"`
		Brand    string `json:"brand"`
		Priority string `json:"priority"`
		Status   string `json:"status"`
		Search   string `json:"search"`
	}
	_ = json.Unmarshal(rawArgs, &args)
	if args.Status == "" {
		args.Status = "active"
	}
	snap, err := s.backend.Snapshot(ctx)
	if err != nil {
		return nil, err
	}
	out := make([]map[string]any, 0)
	for _, c := range snap.Cards {
		if args.BoardID != "" && c.BoardID != args.BoardID {
			continue
		}
		if args.StageID != "" && c.StageID != args.StageID {
			continue
		}
		if args.Status != "all" && c.Archived != (args.Status == "archived") {
			continue
		}
		if args.Client != "" && !strings.Contains(strings.ToLower(c.Client), strings.ToLower(args.Client)) {
			continue
		}
		if args.Brand != "" && !strings.Contains(strings.ToLower(c.Brand), strings.ToLower(args.Brand)) {
			continue
		}
		if args.Priority != "" && string(c.Priority) != args.Priority {
			continue
		}
		if args.Search != "" && !c.Matches(args.Search) {
			continue
		}
		out = append(out, summarizeCard(c))
	}
	return map[string]any{"count": len(out), "cards": out}, nil
}

func (s *Server) toolGetCard(ctx context.Context, rawArgs json.RawMessage) (any, error) {
	var args struct {
		CardID string `json:"cardId"`
	}
	if err := json.Unmarshal(rawArgs, &args); err != nil || strings.TrimSpace(args.CardID) == "" {
		return nil, domain.Err("缺少 cardId")
	}
	snap, err := s.backend.Snapshot(ctx)
	if err != nil {
		return nil, err
	}
	for _, c := range snap.Cards {
		if c.ID == args.CardID {
			return summarizeCard(c), nil
		}
	}
	return nil, domain.Err("卡片不存在")
}

func (s *Server) toolListOrders(ctx context.Context, rawArgs json.RawMessage) (any, error) {
	var args struct {
		Client string `json:"client"`
		Brand  string `json:"brand"`
		Search string `json:"search"`
		Status string `json:"status"`
	}
	_ = json.Unmarshal(rawArgs, &args)
	if args.Status == "" {
		args.Status = "active"
	}
	snap, err := s.backend.Snapshot(ctx)
	if err != nil {
		return nil, err
	}
	out := make([]map[string]any, 0)
	for _, o := range snap.Orders {
		if args.Status != "all" && o.Archived != (args.Status == "archived") {
			continue
		}
		if args.Client != "" && !strings.Contains(strings.ToLower(o.Client), strings.ToLower(args.Client)) {
			continue
		}
		if args.Brand != "" && !strings.Contains(strings.ToLower(o.Brand), strings.ToLower(args.Brand)) {
			continue
		}
		if q := strings.ToLower(strings.TrimSpace(args.Search)); q != "" {
			hit := strings.Contains(strings.ToLower(o.PO), q) ||
				strings.Contains(strings.ToLower(o.Client), q) ||
				strings.Contains(strings.ToLower(o.Brand), q) ||
				strings.Contains(strings.ToLower(o.Notes), q)
			if !hit {
				for _, it := range o.Items {
					if strings.Contains(strings.ToLower(it.Model), q) ||
						strings.Contains(strings.ToLower(it.Code), q) ||
						strings.Contains(strings.ToLower(it.Size), q) ||
						strings.Contains(strings.ToLower(it.Spec), q) {
						hit = true
						break
					}
				}
			}
			if !hit {
				continue
			}
		}
		out = append(out, summarizeOrder(o, snap, false))
	}
	return map[string]any{"count": len(out), "orders": out}, nil
}

func (s *Server) toolGetOrder(ctx context.Context, rawArgs json.RawMessage) (any, error) {
	var args struct {
		OrderID string `json:"orderId"`
		PO      string `json:"po"`
	}
	_ = json.Unmarshal(rawArgs, &args)
	if strings.TrimSpace(args.OrderID) == "" && strings.TrimSpace(args.PO) == "" {
		return nil, domain.Err("请提供 orderId 或 po")
	}
	snap, err := s.backend.Snapshot(ctx)
	if err != nil {
		return nil, err
	}
	for _, o := range snap.Orders {
		if args.OrderID != "" && o.ID == args.OrderID {
			return summarizeOrder(o, snap, true), nil
		}
		if args.OrderID == "" && strings.EqualFold(strings.TrimSpace(o.PO), strings.TrimSpace(args.PO)) {
			return summarizeOrder(o, snap, true), nil
		}
	}
	return nil, domain.Err("订单不存在")
}

func (s *Server) toolUnshippedSummary(ctx context.Context, rawArgs json.RawMessage) (any, error) {
	var args struct {
		GroupBy string `json:"groupBy"`
		Client  string `json:"client"`
		Search  string `json:"search"`
	}
	_ = json.Unmarshal(rawArgs, &args)
	groupBy := strings.ToLower(strings.TrimSpace(args.GroupBy))
	if groupBy == "" {
		groupBy = "model"
	}
	snap, err := s.backend.Snapshot(ctx)
	if err != nil {
		return nil, err
	}
	type bucket struct {
		Key         string     `json:"key"`
		Ordered     float64    `json:"ordered"`
		Produced    float64    `json:"produced"`
		Shipped     float64    `json:"shipped"`
		Unshipped   float64    `json:"unshipped"`
		Unproduced  float64    `json:"unproduced"`
		Stock       float64    `json:"stock"`
		OrderCount  int        `json:"orderCount"`
		EarliestDue *string    `json:"earliestDue,omitempty"`
		earliest    *time.Time `json:"-"`
		orderSet    map[string]bool
	}
	groups := map[string]*bucket{}
	q := strings.ToLower(strings.TrimSpace(args.Search))

	for _, o := range snap.Orders {
		if o.Archived {
			continue
		}
		if args.Client != "" && !strings.Contains(strings.ToLower(o.Client), strings.ToLower(args.Client)) {
			continue
		}
		for _, it := range o.Items {
			unshipped := math.Max(0, it.Ordered-it.Shipped())
			if unshipped <= 1e-9 {
				continue
			}
			if q != "" {
				hay := strings.ToLower(o.PO + " " + o.Client + " " + it.Model + " " + it.Code + " " + it.Size + " " + it.Spec)
				if !strings.Contains(hay, q) {
					continue
				}
			}
			var key string
			switch groupBy {
			case "code":
				key = strings.TrimSpace(it.Code)
				if key == "" {
					key = strings.TrimSpace(it.Model)
				}
			case "client":
				key = strings.TrimSpace(o.Client)
				if key == "" {
					key = "未指定客户"
				}
			case "order":
				key = o.PO
			default:
				key = strings.TrimSpace(it.Model)
				if key == "" {
					key = strings.TrimSpace(it.Code)
				}
			}
			if key == "" {
				key = "未命名明细"
			}
			b, ok := groups[key]
			if !ok {
				b = &bucket{Key: key, orderSet: map[string]bool{}}
				groups[key] = b
			}
			b.Ordered += it.Ordered
			b.Produced += it.Produced
			b.Shipped += it.Shipped()
			b.Unshipped += unshipped
			b.Unproduced += math.Max(0, it.Ordered-it.Produced)
			b.Stock += it.Stock()
			b.orderSet[o.ID] = true
			effDue := o.Due
			if it.Due != nil && (effDue == nil || it.Due.Before(*effDue)) {
				effDue = it.Due
			}
			if effDue != nil && (b.earliest == nil || effDue.Before(*b.earliest)) {
				d := *effDue
				b.earliest = &d
				b.EarliestDue = formatOptDay(&d)
			}
		}
	}

	rows := make([]*bucket, 0, len(groups))
	for _, b := range groups {
		b.OrderCount = len(b.orderSet)
		rows = append(rows, b)
	}
	sort.Slice(rows, func(i, j int) bool {
		if rows[i].Unshipped != rows[j].Unshipped {
			return rows[i].Unshipped > rows[j].Unshipped
		}
		return rows[i].Key < rows[j].Key
	})

	return map[string]any{
		"groupBy": groupBy,
		"count":   len(rows),
		"rows":    rows,
	}, nil
}

func (s *Server) toolCreateCard(ctx context.Context, rawArgs json.RawMessage) (any, error) {
	var args struct {
		Title    string   `json:"title"`
		BoardID  string   `json:"boardId"`
		StageID  string   `json:"stageId"`
		Client   string   `json:"client"`
		Brand    string   `json:"brand"`
		Priority string   `json:"priority"`
		Due      string   `json:"due"`
		Tags     []string `json:"tags"`
		Notes    string   `json:"notes"`
		Items    []string `json:"items"`
	}
	if err := json.Unmarshal(rawArgs, &args); err != nil {
		return nil, domain.Err("参数格式无效")
	}
	title := strings.TrimSpace(args.Title)
	if title == "" {
		return nil, domain.Err("缺少 title")
	}
	snap, err := s.backend.Snapshot(ctx)
	if err != nil {
		return nil, err
	}
	var targetStage *domain.Stage
	if args.StageID != "" {
		for i := range snap.Stages {
			if snap.Stages[i].ID == args.StageID {
				st := snap.Stages[i]
				targetStage = &st
				break
			}
		}
		if targetStage == nil {
			return nil, domain.Err("阶段不存在")
		}
	} else {
		wantBoard := args.BoardID
		if wantBoard == "" && snap.DefaultBoardID != nil {
			wantBoard = *snap.DefaultBoardID
		}
		if wantBoard == "" && len(snap.Boards) > 0 {
			wantBoard = snap.Boards[0].ID
		}
		stages := make([]domain.Stage, 0)
		for _, st := range snap.Stages {
			if st.BoardID == wantBoard {
				stages = append(stages, st)
			}
		}
		sort.Slice(stages, func(i, j int) bool { return stages[i].Order < stages[j].Order })
		if len(stages) == 0 {
			return nil, domain.Err("目标看板没有可用阶段")
		}
		st := stages[0]
		targetStage = &st
	}

	card := domain.NewCard(targetStage.BoardID, targetStage.ID, title)
	card.Client = strings.TrimSpace(args.Client)
	card.Brand = strings.TrimSpace(args.Brand)
	card.Notes = args.Notes
	if args.Priority != "" {
		p := domain.Priority(args.Priority)
		if !p.Valid() {
			return nil, domain.Err("优先级无效")
		}
		card.Priority = p
	}
	if strings.TrimSpace(args.Due) != "" {
		d, err := parseDay(args.Due)
		if err != nil {
			return nil, err
		}
		card.Due = &d
	}
	for _, t := range args.Tags {
		if clean := strings.TrimSpace(t); clean != "" {
			card.Tags = append(card.Tags, clean)
		}
	}
	for _, item := range args.Items {
		if clean := strings.TrimSpace(item); clean != "" {
			card.Items = append(card.Items, domain.NewCheckItem(clean, false))
		}
	}

	after, err := s.backend.SaveCard(ctx, card, true)
	if err != nil {
		return nil, err
	}
	for _, c := range after.Cards {
		if c.ID == card.ID {
			return summarizeCard(c), nil
		}
	}
	return nil, domain.Err("无法回读新建卡片")
}

func (s *Server) toolUpdateCard(ctx context.Context, rawArgs json.RawMessage) (any, error) {
	var args struct {
		CardID      string    `json:"cardId"`
		Title       *string   `json:"title"`
		StageID     *string   `json:"stageId"`
		Client      *string   `json:"client"`
		Brand       *string   `json:"brand"`
		Priority    *string   `json:"priority"`
		Due         *string   `json:"due"`
		Tags        *[]string `json:"tags"`
		Notes       *string   `json:"notes"`
		AddItems    []string  `json:"addItems"`
		DoneItemIDs []string  `json:"doneItemIds"`
		UndoItemIDs []string  `json:"undoItemIds"`
		Archived    *bool     `json:"archived"`
	}
	if err := json.Unmarshal(rawArgs, &args); err != nil || strings.TrimSpace(args.CardID) == "" {
		return nil, domain.Err("缺少 cardId")
	}
	snap, err := s.backend.Snapshot(ctx)
	if err != nil {
		return nil, err
	}
	var card domain.Card
	found := false
	for _, c := range snap.Cards {
		if c.ID == args.CardID {
			card = c
			found = true
			break
		}
	}
	if !found {
		return nil, domain.Err("卡片不存在")
	}
	if args.Title != nil {
		card.Title = strings.TrimSpace(*args.Title)
	}
	if args.StageID != nil {
		validStage := false
		for _, st := range snap.Stages {
			if st.ID == *args.StageID && st.BoardID == card.BoardID {
				validStage = true
				break
			}
		}
		if !validStage {
			return nil, domain.Err("目标阶段不存在或不属于同一看板")
		}
		card.StageID = *args.StageID
	}
	if args.Client != nil {
		card.Client = strings.TrimSpace(*args.Client)
	}
	if args.Brand != nil {
		card.Brand = strings.TrimSpace(*args.Brand)
	}
	if args.Priority != nil {
		p := domain.Priority(*args.Priority)
		if !p.Valid() {
			return nil, domain.Err("优先级无效")
		}
		card.Priority = p
	}
	if args.Due != nil {
		if strings.EqualFold(strings.TrimSpace(*args.Due), "none") || strings.TrimSpace(*args.Due) == "" {
			card.Due = nil
		} else {
			d, err := parseDay(*args.Due)
			if err != nil {
				return nil, err
			}
			card.Due = &d
		}
	}
	if args.Tags != nil {
		next := make([]string, 0, len(*args.Tags))
		for _, t := range *args.Tags {
			if clean := strings.TrimSpace(t); clean != "" {
				next = append(next, clean)
			}
		}
		card.Tags = next
	}
	if args.Notes != nil {
		card.Notes = *args.Notes
	}
	for _, title := range args.AddItems {
		if clean := strings.TrimSpace(title); clean != "" {
			card.Items = append(card.Items, domain.NewCheckItem(clean, false))
		}
	}
	doneSet := map[string]bool{}
	for _, id := range args.DoneItemIDs {
		doneSet[id] = true
	}
	undoSet := map[string]bool{}
	for _, id := range args.UndoItemIDs {
		undoSet[id] = true
	}
	for i := range card.Items {
		if doneSet[card.Items[i].ID] {
			card.Items[i].Done = true
		}
		if undoSet[card.Items[i].ID] {
			card.Items[i].Done = false
		}
	}
	if args.Archived != nil {
		if *args.Archived {
			card.Archived = true
			card.AutoArchived = false
		} else if card.Archived {
			card.Restore(time.Now())
		}
	}

	after, err := s.backend.SaveCard(ctx, card, false)
	if err != nil {
		return nil, err
	}
	for _, c := range after.Cards {
		if c.ID == card.ID {
			return summarizeCard(c), nil
		}
	}
	return nil, domain.Err("无法回读卡片")
}

func (s *Server) toolCreateOrder(ctx context.Context, rawArgs json.RawMessage) (any, error) {
	var args struct {
		PO           string `json:"po"`
		Client       string `json:"client"`
		Brand        string `json:"brand"`
		Due          string `json:"due"`
		Notes        string `json:"notes"`
		GenerateCard bool   `json:"generateCard"`
		Items        []struct {
			Model   string  `json:"model"`
			Code    string  `json:"code"`
			Size    string  `json:"size"`
			Spec    string  `json:"spec"`
			Ordered float64 `json:"ordered"`
			Unit    string  `json:"unit"`
			Due     string  `json:"due"`
			Notes   string  `json:"notes"`
		} `json:"items"`
	}
	if err := json.Unmarshal(rawArgs, &args); err != nil || strings.TrimSpace(args.PO) == "" {
		return nil, domain.Err("缺少 po")
	}
	order := domain.NewProductionOrder(strings.TrimSpace(args.PO))
	order.Client = strings.TrimSpace(args.Client)
	order.Brand = strings.TrimSpace(args.Brand)
	order.Notes = args.Notes
	if strings.TrimSpace(args.Due) != "" {
		d, err := parseDay(args.Due)
		if err != nil {
			return nil, err
		}
		order.Due = &d
	}
	for _, raw := range args.Items {
		it := domain.NewOrderItem()
		it.Model = strings.TrimSpace(raw.Model)
		it.Code = strings.TrimSpace(raw.Code)
		it.Size = strings.TrimSpace(raw.Size)
		it.Spec = strings.TrimSpace(raw.Spec)
		it.Ordered = raw.Ordered
		it.Unit = strings.TrimSpace(raw.Unit)
		it.Notes = raw.Notes
		if strings.TrimSpace(raw.Due) != "" {
			d, err := parseDay(raw.Due)
			if err != nil {
				return nil, err
			}
			it.Due = &d
		}
		order.Items = append(order.Items, it)
	}
	after, err := s.backend.SaveOrder(ctx, order, true, args.GenerateCard)
	if err != nil {
		return nil, err
	}
	for _, o := range after.Orders {
		if o.ID == order.ID {
			return summarizeOrder(o, after, true), nil
		}
	}
	return nil, domain.Err("无法回读新建订单")
}

func (s *Server) toolAddOrderItem(ctx context.Context, rawArgs json.RawMessage) (any, error) {
	var args struct {
		OrderID string  `json:"orderId"`
		Model   string  `json:"model"`
		Code    string  `json:"code"`
		Size    string  `json:"size"`
		Spec    string  `json:"spec"`
		Ordered float64 `json:"ordered"`
		Unit    string  `json:"unit"`
		Due     string  `json:"due"`
		Notes   string  `json:"notes"`
	}
	if err := json.Unmarshal(rawArgs, &args); err != nil || strings.TrimSpace(args.OrderID) == "" {
		return nil, domain.Err("缺少 orderId")
	}
	snap, err := s.backend.Snapshot(ctx)
	if err != nil {
		return nil, err
	}
	var order domain.ProductionOrder
	found := false
	for _, o := range snap.Orders {
		if o.ID == args.OrderID {
			order = o
			found = true
			break
		}
	}
	if !found {
		return nil, domain.Err("订单不存在")
	}
	it := domain.NewOrderItem()
	it.Model = strings.TrimSpace(args.Model)
	it.Code = strings.TrimSpace(args.Code)
	it.Size = strings.TrimSpace(args.Size)
	it.Spec = strings.TrimSpace(args.Spec)
	it.Ordered = args.Ordered
	it.Unit = strings.TrimSpace(args.Unit)
	it.Notes = args.Notes
	if strings.TrimSpace(args.Due) != "" {
		d, err := parseDay(args.Due)
		if err != nil {
			return nil, err
		}
		it.Due = &d
	}
	after, err := s.backend.SaveOrderItem(ctx, it, order, false)
	if err != nil {
		return nil, err
	}
	for _, o := range after.Orders {
		if o.ID == order.ID {
			return summarizeOrder(o, after, true), nil
		}
	}
	return nil, domain.Err("无法回读订单")
}

func (s *Server) toolRecordProduction(ctx context.Context, rawArgs json.RawMessage) (any, error) {
	var args struct {
		OrderID string `json:"orderId"`
		Items   []struct {
			ItemID string  `json:"itemId"`
			Qty    float64 `json:"qty"`
		} `json:"items"`
	}
	if err := json.Unmarshal(rawArgs, &args); err != nil || strings.TrimSpace(args.OrderID) == "" || len(args.Items) == 0 {
		return nil, domain.Err("缺少 orderId 或 items")
	}
	values := make(map[string]float64, len(args.Items))
	for _, it := range args.Items {
		if strings.TrimSpace(it.ItemID) == "" || it.Qty <= 0 {
			return nil, domain.Err("每条报产明细都必须包含有效的 itemId 和大于 0 的 qty")
		}
		values[it.ItemID] += it.Qty
	}
	after, err := s.backend.Produce(ctx, args.OrderID, values)
	if err != nil {
		return nil, err
	}
	for _, o := range after.Orders {
		if o.ID == args.OrderID {
			return summarizeOrder(o, after, true), nil
		}
	}
	return nil, domain.Err("无法回读订单")
}

func (s *Server) toolRecordShipment(ctx context.Context, rawArgs json.RawMessage) (any, error) {
	var args struct {
		BatchNumber string `json:"batchNumber"`
		ShippedAt   string `json:"shippedAt"`
		Notes       string `json:"notes"`
		AutoProduce *bool  `json:"autoProduce"`
		Lines       []struct {
			OrderID string  `json:"orderId"`
			ItemID  string  `json:"itemId"`
			Qty     float64 `json:"qty"`
		} `json:"lines"`
	}
	if err := json.Unmarshal(rawArgs, &args); err != nil || len(args.Lines) == 0 {
		return nil, domain.Err("缺少出货明细 lines")
	}
	snap, err := s.backend.Snapshot(ctx)
	if err != nil {
		return nil, err
	}
	orderMap := map[string]domain.ProductionOrder{}
	for _, o := range snap.Orders {
		orderMap[o.ID] = o
	}
	seenOrders := map[string]bool{}
	var orders []domain.ProductionOrder
	lines := make([]store.ShipmentLineInput, 0, len(args.Lines))
	for _, l := range args.Lines {
		o, ok := orderMap[l.OrderID]
		if !ok {
			return nil, domain.Err("订单不存在：" + l.OrderID)
		}
		if !seenOrders[o.ID] {
			seenOrders[o.ID] = true
			orders = append(orders, o)
		}
		lines = append(lines, store.ShipmentLineInput{
			OrderID:  l.OrderID,
			ItemID:   l.ItemID,
			Quantity: l.Qty,
			Mode:     "mcp",
		})
	}
	shipDate := time.Now()
	if strings.TrimSpace(args.ShippedAt) != "" {
		shipDate, err = parseDay(args.ShippedAt)
		if err != nil {
			return nil, err
		}
	}
	num := strings.TrimSpace(args.BatchNumber)
	if num == "" {
		num = "SH-" + domain.NewID()[:8]
	}
	client := ""
	if len(orders) == 1 {
		client = orders[0].Client
	}
	batch := domain.ShipmentBatch{
		ID:        domain.NewID(),
		Number:    num,
		Client:    client,
		ShippedAt: &shipDate,
		Notes:     args.Notes,
		Created:   time.Now(),
	}
	autoProduce := true
	if args.AutoProduce != nil {
		autoProduce = *args.AutoProduce
	}
	after, err := s.backend.ImportShipments(ctx, batch, lines, orders, autoProduce)
	if err != nil {
		return nil, err
	}
	updatedOrders := make([]map[string]any, 0, len(orders))
	for _, o := range after.Orders {
		if seenOrders[o.ID] {
			updatedOrders = append(updatedOrders, summarizeOrder(o, after, true))
		}
	}
	return map[string]any{
		"batchNumber": num,
		"orders":      updatedOrders,
	}, nil
}

func (s *Server) toolShipStock(ctx context.Context, rawArgs json.RawMessage) (any, error) {
	var args struct {
		OrderID string `json:"orderId"`
		ItemID  string `json:"itemId"`
	}
	if err := json.Unmarshal(rawArgs, &args); err != nil || strings.TrimSpace(args.OrderID) == "" || strings.TrimSpace(args.ItemID) == "" {
		return nil, domain.Err("缺少 orderId 或 itemId")
	}
	snap, err := s.backend.Snapshot(ctx)
	if err != nil {
		return nil, err
	}
	var order domain.ProductionOrder
	found := false
	for _, o := range snap.Orders {
		if o.ID == args.OrderID {
			order = o
			found = true
			break
		}
	}
	if !found {
		return nil, domain.Err("订单不存在")
	}
	after, err := s.backend.ShipStock(ctx, order, args.ItemID)
	if err != nil {
		return nil, err
	}
	for _, o := range after.Orders {
		if o.ID == order.ID {
			return summarizeOrder(o, after, true), nil
		}
	}
	return nil, domain.Err("无法回读订单")
}

func (s *Server) toolCompleteLinkedCards(ctx context.Context, rawArgs json.RawMessage) (any, error) {
	var args struct {
		OrderID string `json:"orderId"`
	}
	if err := json.Unmarshal(rawArgs, &args); err != nil || strings.TrimSpace(args.OrderID) == "" {
		return nil, domain.Err("缺少 orderId")
	}
	moved, _, err := s.backend.CompleteLinkedCards(ctx, args.OrderID)
	if err != nil {
		return nil, err
	}
	return map[string]any{
		"orderId":    args.OrderID,
		"movedCards": moved,
	}, nil
}
