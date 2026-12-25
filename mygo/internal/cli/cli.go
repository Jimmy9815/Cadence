package cli

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"io"
	"os"
	"strings"
	"time"

	"cadence/internal/domain"
	"cadence/internal/importer"
	"cadence/internal/remote"
	"cadence/internal/store"
)

// Backend abstracts local SQLite and remote HTTP cadence-server execution for the CLI.
type Backend interface {
	Snapshot() (domain.Snapshot, error)
	SaveCard(card domain.Card, isNew bool) error
	SaveOrder(order domain.ProductionOrder, isNew, generate bool) error
	SaveOrderItem(item domain.OrderItem, order domain.ProductionOrder, deleting bool) error
	Produce(orderID string, values map[string]float64) error
	UndoProduction(logID string) error
	ImportShipments(batch domain.ShipmentBatch, lines []store.ShipmentLineInput, orders []domain.ProductionOrder, autoProduce bool) error
	ShipStock(order domain.ProductionOrder, itemID string) error
	UndoShipment(batchID string, order domain.ProductionOrder) error
	LinkCard(cardID, orderID string, remove bool) error
	GenerateCard(order domain.ProductionOrder) error
}

type localBackend struct {
	db *store.DB
}

func (b localBackend) Snapshot() (domain.Snapshot, error) { return b.db.Snapshot() }
func (b localBackend) SaveCard(card domain.Card, _ bool) error {
	return b.db.SaveCard(card)
}
func (b localBackend) SaveOrder(order domain.ProductionOrder, isNew, generate bool) error {
	return b.db.SaveOrder(order, isNew, generate)
}
func (b localBackend) SaveOrderItem(item domain.OrderItem, order domain.ProductionOrder, deleting bool) error {
	return b.db.SaveOrderItem(item, order, deleting)
}
func (b localBackend) Produce(orderID string, values map[string]float64) error {
	return b.db.Produce(orderID, values)
}
func (b localBackend) UndoProduction(logID string) error {
	return b.db.UndoProduction(logID)
}
func (b localBackend) ImportShipments(batch domain.ShipmentBatch, lines []store.ShipmentLineInput, orders []domain.ProductionOrder, autoProduce bool) error {
	return b.db.ImportShipments(batch, lines, orders, autoProduce)
}
func (b localBackend) ShipStock(order domain.ProductionOrder, itemID string) error {
	return b.db.ShipStock(order, itemID)
}
func (b localBackend) UndoShipment(batchID string, order domain.ProductionOrder) error {
	return b.db.UndoShipment(batchID, order)
}
func (b localBackend) LinkCard(cardID, orderID string, remove bool) error {
	return b.db.LinkCard(cardID, orderID, remove)
}
func (b localBackend) GenerateCard(order domain.ProductionOrder) error {
	return b.db.GenerateCard(order)
}

type remoteBackend struct {
	client *remote.Client
}

func (b remoteBackend) Snapshot() (domain.Snapshot, error) {
	return b.client.Snapshot(context.Background())
}
func (b remoteBackend) SaveCard(card domain.Card, isNew bool) error {
	_, err := b.client.ApplyCardDraft(context.Background(), card, isNew, false)
	return err
}
func (b remoteBackend) SaveOrder(order domain.ProductionOrder, isNew, generate bool) error {
	_, err := b.client.SaveOrder(context.Background(), order, isNew, generate)
	return err
}
func (b remoteBackend) SaveOrderItem(item domain.OrderItem, order domain.ProductionOrder, deleting bool) error {
	_, err := b.client.SaveOrderItem(context.Background(), item, order, deleting)
	return err
}
func (b remoteBackend) Produce(orderID string, values map[string]float64) error {
	_, err := b.client.Produce(context.Background(), orderID, values)
	return err
}
func (b remoteBackend) UndoProduction(logID string) error {
	_, err := b.client.UndoProduction(context.Background(), logID)
	return err
}
func (b remoteBackend) ImportShipments(batch domain.ShipmentBatch, lines []store.ShipmentLineInput, orders []domain.ProductionOrder, autoProduce bool) error {
	_, err := b.client.ImportShipments(context.Background(), batch, lines, orders, autoProduce)
	return err
}
func (b remoteBackend) ShipStock(order domain.ProductionOrder, itemID string) error {
	_, err := b.client.ShipStock(context.Background(), order, itemID)
	return err
}
func (b remoteBackend) UndoShipment(batchID string, order domain.ProductionOrder) error {
	_, err := b.client.UndoShipment(context.Background(), batchID, order)
	return err
}
func (b remoteBackend) LinkCard(cardID, orderID string, remove bool) error {
	_, err := b.client.LinkCard(context.Background(), cardID, orderID, remove)
	return err
}
func (b remoteBackend) GenerateCard(order domain.ProductionOrder) error {
	_, err := b.client.GenerateCard(context.Background(), order)
	return err
}

const OrderModuleHelp = `cadence order list [--client TEXT] [--brand TEXT] [--search TEXT] [--status active|archived|all]
cadence order get|archive|restore|generate-card ORDER_ID
cadence order create --name TEXT [订单字段] [--generate-card]
cadence order update ORDER_ID [--name TEXT] [订单字段]
cadence order add-item ORDER_ID --ordered QTY [明细字段]
cadence order update-item ORDER_ID ITEM_ID [--ordered QTY] [明细字段]
cadence order remove-item ORDER_ID ITEM_ID
cadence order produce ORDER_ID --item ITEM_ID --qty QTY
cadence order undo-produce LOG_ID
cadence order ship ORDER_ID --item ITEM_ID --qty QTY [--batch TEXT] [--date YYYY-MM-DD] [--notes TEXT] [--auto-produce]
cadence order ship-stock ORDER_ID --item ITEM_ID
cadence order undo-ship ORDER_ID BATCH_ID
cadence order link|unlink ORDER_ID --card CARD_ID
订单字段支持 --client TEXT --brand TEXT --due YYYY-MM-DD --notes TEXT
明细字段支持 --model TEXT --code TEXT --size TEXT --spec TEXT --unit TEXT --due YYYY-MM-DD --notes TEXT
--po 是 --name 的别名，不能同时使用。更新时可用 --due none 清除日期。list 默认只返回未归档订单。`

const RootHelp = `全局连接选项（放在子命令之前）：
  --db PATH                     指定本机 SQLite 数据库路径
  --server URL [--token TOKEN]  连接远端 cadence-server（也支持环境变量 CADENCE_SERVER / CADENCE_API_TOKEN）

cadence boards
cadence list [--board ID] [--stage ID] [--search TEXT] [--status active|archived|all]
cadence get|archive|restore ID
cadence create --title TEXT [--board ID] [--stage ID] [字段]
cadence update ID [--title TEXT] [字段]
cadence move ID --stage ID
字段支持 --client TEXT --brand TEXT --priority low|medium|high|urgent --due YYYY-MM-DD|none
         --links ID1,ID2|none --tags A,B --notes TEXT --add-item TEXT --done ITEM_ID --undo ITEM_ID
boards 返回看板和阶段 ID。每类仅一个看板时新建使用默认看板，否则需指定看板或阶段。list 默认查询全部看板的未归档订单。

` + OrderModuleHelp

// Run executes the CLI against db (if provided), remote --server/CADENCE_SERVER, or local SQLite.
func Run(args []string, db *store.DB, stdout, stderr io.Writer) int {
	if len(args) == 0 || (len(args) == 1 && (args[0] == "--help" || args[0] == "help" || args[0] == "-h")) {
		_, _ = fmt.Fprintln(stdout, RootHelp)
		return 0
	}

	// Parse optional leading global flags: --db, --server, --token
	var dbPath, serverURL, token string
	var hasDBFlag, hasServerFlag, hasTokenFlag bool
	for len(args) > 0 {
		arg := args[0]
		switch {
		case arg == "--db":
			if len(args) < 2 || strings.HasPrefix(args[1], "--") {
				writeCLIError(stderr, domain.Err("--db 缺少路径"))
				return 1
			}
			dbPath, hasDBFlag = args[1], true
			args = args[2:]
		case strings.HasPrefix(arg, "--db="):
			dbPath, hasDBFlag = strings.TrimPrefix(arg, "--db="), true
			args = args[1:]
		case arg == "--server":
			if len(args) < 2 || strings.HasPrefix(args[1], "--") {
				writeCLIError(stderr, domain.Err("--server 缺少地址"))
				return 1
			}
			serverURL, hasServerFlag = args[1], true
			args = args[2:]
		case strings.HasPrefix(arg, "--server="):
			serverURL, hasServerFlag = strings.TrimPrefix(arg, "--server="), true
			args = args[1:]
		case arg == "--token":
			if len(args) < 2 || strings.HasPrefix(args[1], "--") {
				writeCLIError(stderr, domain.Err("--token 缺少令牌"))
				return 1
			}
			token, hasTokenFlag = args[1], true
			args = args[2:]
		case strings.HasPrefix(arg, "--token="):
			token, hasTokenFlag = strings.TrimPrefix(arg, "--token="), true
			args = args[1:]
		default:
			goto doneGlobalFlags
		}
	}
doneGlobalFlags:
	if len(args) == 0 || (len(args) == 1 && (args[0] == "--help" || args[0] == "help" || args[0] == "-h")) {
		_, _ = fmt.Fprintln(stdout, RootHelp)
		return 0
	}
	if args[0] == "order" && (len(args) == 1 || args[1] == "--help" || args[1] == "help") {
		_, _ = fmt.Fprintln(stdout, OrderModuleHelp)
		return 0
	}

	if hasDBFlag && hasServerFlag {
		writeCLIError(stderr, domain.Err("--db 与 --server 不能同时使用"))
		return 1
	}

	var backend Backend
	if db != nil && !hasServerFlag {
		backend = localBackend{db: db}
	} else {
		if !hasServerFlag && !hasDBFlag {
			serverURL = strings.TrimSpace(os.Getenv("CADENCE_SERVER"))
			if serverURL == "" {
				serverURL = strings.TrimSpace(os.Getenv("CADENCE_SERVER_URL"))
			}
		}
		if strings.TrimSpace(serverURL) != "" {
			if !hasTokenFlag {
				token = strings.TrimSpace(os.Getenv("CADENCE_API_TOKEN"))
			}
			cl, err := remote.New(serverURL, token)
			if err != nil {
				writeCLIError(stderr, err)
				return 1
			}
			backend = remoteBackend{client: cl}
		} else {
			if hasTokenFlag {
				writeCLIError(stderr, domain.Err("--token 需配合 --server 或环境变量 CADENCE_SERVER 使用"))
				return 1
			}
			opened, err := store.Open(dbPath)
			if err != nil {
				writeCLIError(stderr, err)
				return 1
			}
			defer opened.Close()
			backend = localBackend{db: opened}
		}
	}

	out, err := ExecuteWithBackend(args, backend)
	if err != nil {
		writeCLIError(stderr, err)
		return 1
	}
	_, _ = stdout.Write(append(out, '\n'))
	return 0
}

func RunOS(args []string) {
	code := Run(args, nil, os.Stdout, os.Stderr)
	if code != 0 {
		os.Exit(code)
	}
}

func writeCLIError(w io.Writer, err error) {
	b, _ := json.Marshal(map[string]string{"error": err.Error()})
	_, _ = w.Write(append(b, '\n'))
}

func encodeCompactJSON(v any) ([]byte, error) {
	var buf bytes.Buffer
	enc := json.NewEncoder(&buf)
	enc.SetEscapeHTML(false)
	if err := enc.Encode(v); err != nil {
		return nil, domain.Err(err.Error())
	}
	return bytes.TrimRight(buf.Bytes(), "\n"), nil
}

func parseStrictDay(value string) (time.Time, error) {
	t, err := time.ParseInLocation("2006-01-02", value, time.Local)
	if err != nil || t.Format("2006-01-02") != value {
		return time.Time{}, domain.Err("日期应为 YYYY-MM-DD")
	}
	return t, nil
}

type cardOutput struct {
	ID              string             `json:"id"`
	BoardID         string             `json:"boardID"`
	StageID         string             `json:"stageID"`
	Title           string             `json:"title"`
	Client          string             `json:"client"`
	Brand           string             `json:"brand"`
	Notes           string             `json:"notes"`
	Priority        domain.Priority    `json:"priority"`
	Due             *string            `json:"due,omitempty"`
	Archived        bool               `json:"archived"`
	Tags            []string           `json:"tags"`
	LinkedCardIDs   []string           `json:"linkedCardIDs"`
	Items           []domain.CheckItem `json:"items"`
	AttachmentCount int                `json:"attachmentCount"`
	Created         string             `json:"created"`
	Updated         string             `json:"updated"`
}

func toCardOutput(c domain.Card) cardOutput {
	c.EnsureSlices()
	var due *string
	if c.Due != nil {
		s := importer.ISODay(*c.Due)
		due = &s
	}
	return cardOutput{
		ID:              c.ID,
		BoardID:         c.BoardID,
		StageID:         c.StageID,
		Title:           c.Title,
		Client:          c.Client,
		Brand:           c.Brand,
		Notes:           c.Notes,
		Priority:        c.Priority,
		Due:             due,
		Archived:        c.Archived,
		Tags:            c.Tags,
		LinkedCardIDs:   c.LinkedCardIDs,
		Items:           c.Items,
		AttachmentCount: len(c.Files),
		Created:         c.Created.UTC().Format(time.RFC3339),
		Updated:         c.Updated.UTC().Format(time.RFC3339),
	}
}

// Execute parses and executes a CLI command directly against a local SQLite DB.
func Execute(args []string, db *store.DB) ([]byte, error) {
	return ExecuteWithBackend(args, localBackend{db: db})
}

// ExecuteWithBackend parses and executes a CLI command against any Backend (local or remote).
func ExecuteWithBackend(args []string, db Backend) ([]byte, error) {
	if len(args) == 0 {
		return nil, domain.Err("未知命令，请查看 --help")
	}
	cmd := args[0]
	rest := args[1:]
	if cmd == "order" {
		return executeOrderModule(rest, db)
	}

	allowed := map[string]bool{}
	cardFields := []string{"title", "client", "brand", "priority", "tags", "notes", "due", "add-item", "samples", "links"}
	switch cmd {
	case "boards", "get", "archive", "restore":
	case "list":
		for _, f := range []string{"board", "stage", "search", "status"} {
			allowed[f] = true
		}
	case "create":
		for _, f := range append(cardFields, "board", "stage") {
			allowed[f] = true
		}
	case "update":
		for _, f := range append(cardFields, "done", "undo") {
			allowed[f] = true
		}
	case "move":
		allowed["stage"] = true
	default:
		return nil, domain.Err("未知命令，请查看 --help")
	}

	var id string
	if cmd != "boards" && cmd != "list" && cmd != "create" {
		if len(rest) == 0 || strings.HasPrefix(rest[0], "--") {
			return nil, domain.Err("缺少订单 ID")
		}
		id = rest[0]
		rest = rest[1:]
	}

	opts := map[string]string{}
	for len(rest) > 0 {
		flag := rest[0]
		rest = rest[1:]
		if !strings.HasPrefix(flag, "--") {
			return nil, domain.Errf("参数无效、重复或缺值：%s", flag)
		}
		key := strings.TrimPrefix(flag, "--")
		if !allowed[key] {
			return nil, domain.Errf("参数无效、重复或缺值：%s", flag)
		}
		if _, dup := opts[key]; dup {
			return nil, domain.Errf("参数无效、重复或缺值：%s", flag)
		}
		if len(rest) == 0 || strings.HasPrefix(rest[0], "--") {
			return nil, domain.Errf("参数无效、重复或缺值：%s", flag)
		}
		opts[key] = rest[0]
		rest = rest[1:]
	}

	if cmd == "update" && len(opts) == 0 {
		return nil, domain.Err("请提供修改字段")
	}
	if cmd == "create" && opts["title"] == "" {
		if _, ok := opts["title"]; !ok {
			return nil, domain.Err("缺少 --title")
		}
	}
	if cmd == "move" {
		if _, ok := opts["stage"]; !ok {
			return nil, domain.Err("缺少 --stage")
		}
	}
	if _, hasDone := opts["done"]; hasDone {
		if _, hasUndo := opts["undo"]; hasUndo {
			return nil, domain.Err("请分开设置清单状态")
		}
	}
	if _, hasSamples := opts["samples"]; hasSamples {
		if _, hasLinks := opts["links"]; hasLinks {
			return nil, domain.Err("请只指定一个关联参数。")
		}
	}

	snap, err := db.Snapshot()
	if err != nil {
		return nil, err
	}

	boardID, hasBoard := opts["board"]
	if hasBoard {
		found := false
		for _, b := range snap.Boards {
			if b.ID == boardID {
				found = true
				break
			}
		}
		if !found {
			return nil, domain.Err("看板不存在")
		}
	}
	var filteredStages []domain.Stage
	for _, st := range snap.Stages {
		if !hasBoard || st.BoardID == boardID {
			filteredStages = append(filteredStages, st)
		}
	}
	var targetStage *domain.Stage
	if stID, hasStage := opts["stage"]; hasStage {
		for idx := range filteredStages {
			if filteredStages[idx].ID == stID {
				s := filteredStages[idx]
				targetStage = &s
				break
			}
		}
		if targetStage == nil {
			return nil, domain.Err("阶段不存在或不属于该看板")
		}
	}

	switch cmd {
	case "boards":
		return encodeCompactJSON(struct {
			Boards         []domain.Board `json:"boards"`
			DefaultBoardID *string        `json:"defaultBoardID,omitempty"`
			Stages         []domain.Stage `json:"stages"`
		}{
			Boards:         snap.Boards,
			DefaultBoardID: snap.DefaultBoardID,
			Stages:         snap.Stages,
		})
	case "list":
		status := opts["status"]
		if status == "" {
			status = "active"
		}
		if status != "active" && status != "archived" && status != "all" {
			return nil, domain.Err("无效的 --status")
		}
		out := make([]cardOutput, 0)
		for _, c := range snap.Cards {
			if hasBoard && c.BoardID != boardID {
				continue
			}
			if targetStage != nil && c.StageID != targetStage.ID {
				continue
			}
			if status != "all" && c.Archived != (status == "archived") {
				continue
			}
			if !c.Matches(opts["search"]) {
				continue
			}
			out = append(out, toCardOutput(c))
		}
		return encodeCompactJSON(out)
	}

	var card domain.Card
	if cmd == "create" {
		kinds := map[domain.BoardKind]bool{}
		for _, b := range snap.Boards {
			kinds[b.Kind] = true
		}
		if !hasBoard && targetStage == nil && len(kinds) != len(snap.Boards) {
			return nil, domain.Err("存在多个看板，请指定 --board 或 --stage")
		}
		st := targetStage
		if st == nil {
			wantBoard := boardID
			if !hasBoard && snap.DefaultBoardID != nil {
				wantBoard = *snap.DefaultBoardID
			}
			for idx := range filteredStages {
				if filteredStages[idx].BoardID == wantBoard {
					s := filteredStages[idx]
					st = &s
					break
				}
			}
		}
		if st == nil {
			return nil, domain.Err("缺少阶段")
		}
		card = domain.NewCard(st.BoardID, st.ID, "")
	} else {
		found := false
		for _, c := range snap.Cards {
			if c.ID == id {
				card = c
				found = true
				break
			}
		}
		if !found {
			return nil, domain.Err("订单不存在")
		}
		if cmd == "get" {
			return encodeCompactJSON(toCardOutput(card))
		}
		if cmd == "archive" {
			card.Archived = true
			card.AutoArchived = false
		}
		if cmd == "restore" {
			if !card.Archived {
				return encodeCompactJSON(toCardOutput(card))
			}
			card.Restore(time.Now())
		}
		if targetStage != nil {
			if targetStage.BoardID != card.BoardID {
				return nil, domain.Err("不能跨看板移动")
			}
			card.StageID = targetStage.ID
		}
	}

	if v, ok := opts["title"]; ok {
		card.Title = strings.TrimSpace(v)
	}
	if v, ok := opts["client"]; ok {
		card.Client = strings.TrimSpace(v)
	}
	if v, ok := opts["brand"]; ok {
		card.Brand = strings.TrimSpace(v)
	}
	if v, ok := opts["notes"]; ok {
		card.Notes = v
	}
	vLinks, okLinks := opts["links"]
	if !okLinks {
		vLinks, okLinks = opts["samples"]
	}
	if okLinks {
		if strings.TrimSpace(vLinks) == "none" {
			card.LinkedCardIDs = []string{}
		} else {
			parts := strings.Split(vLinks, ",")
			valid := map[string]bool{}
			for _, c := range snap.Cards {
				if c.ID != card.ID {
					valid[c.ID] = true
				}
			}
			seen := map[string]bool{}
			ids := make([]string, 0, len(parts))
			for _, p := range parts {
				lid := strings.TrimSpace(p)
				if !valid[lid] || seen[lid] {
					return nil, domain.Err("关联卡片不存在、重复或指向自身。")
				}
				seen[lid] = true
				ids = append(ids, lid)
			}
			card.LinkedCardIDs = ids
		}
	}
	if v, ok := opts["tags"]; ok {
		card.Tags = domain.ParseTags(v)
	}
	if v, ok := opts["priority"]; ok {
		p := domain.Priority(v)
		if !p.Valid() {
			return nil, domain.Err("优先级无效")
		}
		card.Priority = p
	}
	if v, ok := opts["due"]; ok {
		if v == "none" {
			card.Due = nil
		} else {
			t, err := parseStrictDay(v)
			if err != nil {
				return nil, domain.Err("日期应为 YYYY-MM-DD 或 none")
			}
			card.Due = &t
		}
	}
	if v, ok := opts["add-item"]; ok {
		if strings.TrimSpace(v) == "" {
			return nil, domain.Err("事项不能为空")
		}
		card.Items = append(card.Items, domain.NewCheckItem(strings.TrimSpace(v), false))
	}
	if itemID, hasDone := opts["done"]; hasDone {
		found := false
		for i := range card.Items {
			if card.Items[i].ID == itemID {
				card.Items[i].Done = true
				found = true
				break
			}
		}
		if !found {
			return nil, domain.Err("清单事项不存在")
		}
	}
	if itemID, hasUndo := opts["undo"]; hasUndo {
		found := false
		for i := range card.Items {
			if card.Items[i].ID == itemID {
				card.Items[i].Done = false
				found = true
				break
			}
		}
		if !found {
			return nil, domain.Err("清单事项不存在")
		}
	}

	if err := db.SaveCard(card, cmd == "create"); err != nil {
		return nil, err
	}
	after, err := db.Snapshot()
	if err != nil {
		return nil, err
	}
	for _, c := range after.Cards {
		if c.ID == card.ID {
			return encodeCompactJSON(toCardOutput(c))
		}
	}
	return nil, domain.Err("无法回读订单")
}

// ProductionOrder subcommands (`cadence order ...`)

type orderOutput struct {
	ID            string            `json:"id"`
	PO            string            `json:"po"`
	Client        string            `json:"client"`
	Brand         string            `json:"brand"`
	Notes         string            `json:"notes"`
	Due           *string           `json:"due,omitempty"`
	Archived      bool              `json:"archived"`
	Overdue       bool              `json:"overdue"`
	Total         float64           `json:"total"`
	Produced      float64           `json:"produced"`
	Shipped       float64           `json:"shipped"`
	Stock         float64           `json:"stock"`
	LinkedCardIDs []string          `json:"linkedCardIDs"`
	Items         []orderItemOutput `json:"items"`
	Batches       []batchOutput     `json:"batches"`
	Created       string            `json:"created"`
	Updated       string            `json:"updated"`
}

type orderItemOutput struct {
	ID          string                      `json:"id"`
	Model       string                      `json:"model"`
	Code        string                      `json:"code"`
	Size        string                      `json:"size"`
	Spec        string                      `json:"spec"`
	Unit        string                      `json:"unit"`
	Notes       string                      `json:"notes"`
	Ordered     float64                     `json:"ordered"`
	Produced    float64                     `json:"produced"`
	Shipped     float64                     `json:"shipped"`
	Pending     float64                     `json:"pending"`
	Stock       float64                     `json:"stock"`
	Due         *string                     `json:"due,omitempty"`
	Logs        []domain.ProductionLog      `json:"logs"`
	Allocations []domain.ShipmentAllocation `json:"allocations"`
}

type batchOutput struct {
	ID        string  `json:"id"`
	Number    string  `json:"number"`
	Client    string  `json:"client"`
	Notes     string  `json:"notes"`
	ShippedAt *string `json:"shippedAt,omitempty"`
}

func toOrderOutput(o domain.ProductionOrder, relatedBatches []domain.ShipmentBatch) orderOutput {
	o.EnsureSlices()
	var due *string
	if o.Due != nil {
		s := importer.ISODay(*o.Due)
		due = &s
	}
	linked := make([]string, len(o.Links))
	for i, l := range o.Links {
		linked[i] = l.CardID
	}
	items := make([]orderItemOutput, len(o.Items))
	for i, it := range o.Items {
		var itDue *string
		if it.Due != nil {
			s := importer.ISODay(*it.Due)
			itDue = &s
		}
		items[i] = orderItemOutput{
			ID: it.ID, Model: it.Model, Code: it.Code, Size: it.Size, Spec: it.Spec,
			Unit: it.Unit, Notes: it.Notes, Ordered: it.Ordered, Produced: it.Produced,
			Shipped: it.Shipped(), Pending: it.Pending(), Stock: it.Stock(),
			Due: itDue, Logs: it.Logs, Allocations: it.Allocations,
		}
	}
	batches := make([]batchOutput, len(relatedBatches))
	for i, b := range relatedBatches {
		var sa *string
		if b.ShippedAt != nil {
			s := importer.ISODay(*b.ShippedAt)
			sa = &s
		}
		batches[i] = batchOutput{ID: b.ID, Number: b.Number, Client: b.Client, Notes: b.Notes, ShippedAt: sa}
	}
	return orderOutput{
		ID: o.ID, PO: o.PO, Client: o.Client, Brand: o.Brand, Notes: o.Notes,
		Due: due, Archived: o.Archived, Overdue: o.Overdue(time.Now()),
		Total: o.Total(), Produced: o.Produced(), Shipped: o.Shipped(), Stock: o.Stock(),
		LinkedCardIDs: linked, Items: items, Batches: batches,
		Created: o.Created.UTC().Format(time.RFC3339),
		Updated: o.Updated.UTC().Format(time.RFC3339),
	}
}

func executeOrderModule(args []string, db Backend) ([]byte, error) {
	if len(args) == 0 {
		return nil, domain.Err("未知订单命令，请查看 order --help")
	}
	action := args[0]
	rest := args[1:]
	validActions := map[string]bool{
		"list": true, "get": true, "create": true, "update": true, "archive": true, "restore": true,
		"add-item": true, "update-item": true, "remove-item": true,
		"produce": true, "undo-produce": true, "ship": true, "ship-stock": true, "undo-ship": true,
		"link": true, "unlink": true, "generate-card": true,
	}
	if !validActions[action] {
		return nil, domain.Err("未知订单命令，请查看 order --help")
	}

	nextID := func(label string) (string, error) {
		if len(rest) == 0 || strings.HasPrefix(rest[0], "--") || strings.TrimSpace(rest[0]) == "" {
			return "", domain.Errf("缺少%s ID", label)
		}
		v := rest[0]
		rest = rest[1:]
		return v, nil
	}

	var id, childID string
	var err error
	if action != "list" && action != "create" {
		lbl := "订单"
		if action == "undo-produce" {
			lbl = "制作流水"
		}
		id, err = nextID(lbl)
		if err != nil {
			return nil, err
		}
	}
	switch action {
	case "update-item", "remove-item":
		childID, err = nextID("明细")
		if err != nil {
			return nil, err
		}
	case "undo-ship":
		childID, err = nextID("批次")
		if err != nil {
			return nil, err
		}
	}

	allowed := map[string]bool{}
	header := []string{"name", "po", "client", "brand", "due", "notes"}
	itemFields := []string{"ordered", "model", "code", "size", "spec", "unit", "due", "notes"}
	switch action {
	case "list":
		for _, k := range []string{"client", "brand", "search", "status"} {
			allowed[k] = true
		}
	case "create":
		for _, k := range append(header, "generate-card") {
			allowed[k] = true
		}
	case "update":
		for _, k := range header {
			allowed[k] = true
		}
	case "add-item", "update-item":
		for _, k := range itemFields {
			allowed[k] = true
		}
	case "produce":
		allowed["item"], allowed["qty"] = true, true
	case "ship":
		for _, k := range []string{"item", "qty", "batch", "date", "notes", "auto-produce"} {
			allowed[k] = true
		}
	case "ship-stock":
		allowed["item"] = true
	case "link", "unlink":
		allowed["card"] = true
	}

	opts := map[string]string{}
	for len(rest) > 0 {
		flag := rest[0]
		rest = rest[1:]
		if !strings.HasPrefix(flag, "--") {
			return nil, domain.Errf("参数无效或重复：%s", flag)
		}
		key := strings.TrimPrefix(flag, "--")
		if !allowed[key] {
			return nil, domain.Errf("参数无效或重复：%s", flag)
		}
		if _, dup := opts[key]; dup {
			return nil, domain.Errf("参数无效或重复：%s", flag)
		}
		if key == "generate-card" || key == "auto-produce" {
			opts[key] = "true"
		} else {
			if len(rest) == 0 || strings.HasPrefix(rest[0], "--") {
				return nil, domain.Errf("%s 缺值", flag)
			}
			opts[key] = rest[0]
			rest = rest[1:]
		}
	}

	if po, ok := opts["po"]; ok {
		delete(opts, "po")
		if _, hasName := opts["name"]; hasName {
			return nil, domain.Err("--name 和 --po 不能同时使用")
		}
		opts["name"] = po
	}
	if (action == "update" || action == "update-item") && len(opts) == 0 {
		return nil, domain.Err("请提供修改字段")
	}
	var req []string
	switch action {
	case "create":
		req = []string{"name"}
	case "add-item":
		req = []string{"ordered"}
	case "produce", "ship":
		req = []string{"item", "qty"}
	case "ship-stock":
		req = []string{"item"}
	case "link", "unlink":
		req = []string{"card"}
	}
	for _, k := range req {
		if strings.TrimSpace(opts[k]) == "" {
			return nil, domain.Errf("缺少 --%s", k)
		}
	}

	snap, err := db.Snapshot()
	if err != nil {
		return nil, err
	}

	batchesFor := func(o domain.ProductionOrder, s domain.Snapshot) []domain.ShipmentBatch {
		ids := o.BatchIDs()
		var list []domain.ShipmentBatch
		for _, b := range s.Batches {
			if _, ok := ids[b.ID]; ok {
				list = append(list, b)
			}
		}
		return list
	}

	if action == "list" {
		status := opts["status"]
		if status == "" {
			status = "active"
		}
		if status != "active" && status != "archived" && status != "all" {
			return nil, domain.Err("无效的 --status")
		}
		out := make([]orderOutput, 0)
		for _, o := range snap.Orders {
			if status != "all" && o.Archived != (status == "archived") {
				continue
			}
			if c := opts["client"]; c != "" && !strings.Contains(strings.ToLower(o.Client), strings.ToLower(c)) {
				continue
			}
			if br := opts["brand"]; br != "" && !strings.Contains(strings.ToLower(o.Brand), strings.ToLower(br)) {
				continue
			}
			if q := opts["search"]; q != "" {
				ql := strings.ToLower(q)
				hit := strings.Contains(strings.ToLower(o.PO), ql) ||
					strings.Contains(strings.ToLower(o.Client), ql) ||
					strings.Contains(strings.ToLower(o.Brand), ql) ||
					strings.Contains(strings.ToLower(o.Notes), ql)
				if !hit {
					for _, it := range o.Items {
						if strings.Contains(strings.ToLower(it.Model), ql) ||
							strings.Contains(strings.ToLower(it.Code), ql) ||
							strings.Contains(strings.ToLower(it.Size), ql) ||
							strings.Contains(strings.ToLower(it.Spec), ql) ||
							strings.Contains(strings.ToLower(it.Notes), ql) {
							hit = true
							break
						}
					}
				}
				if !hit {
					continue
				}
			}
			out = append(out, toOrderOutput(o, batchesFor(o, snap)))
		}
		return encodeCompactJSON(out)
	}

	parseQtyOpt := func(key string) (float64, error) {
		v, ok := domain.ParseQty(opts[key])
		if !ok {
			return 0, domain.Errf("--%s 数量无效", key)
		}
		return v, nil
	}

	var order domain.ProductionOrder
	if action == "create" {
		order = domain.NewProductionOrder("")
	} else if action == "undo-produce" {
		found := false
		for _, o := range snap.Orders {
			for _, it := range o.Items {
				for _, l := range it.Logs {
					if l.ID == id {
						order = o
						found = true
						break
					}
				}
				if found {
					break
				}
			}
			if found {
				break
			}
		}
		if !found {
			return nil, domain.Err("制作流水不存在")
		}
	} else {
		found := false
		for _, o := range snap.Orders {
			if o.ID == id {
				order = o
				found = true
				break
			}
		}
		if !found {
			return nil, domain.Err("订单不存在")
		}
	}

	switch action {
	case "get":
		return encodeCompactJSON(toOrderOutput(order, batchesFor(order, snap)))
	case "create", "update":
		if v, ok := opts["name"]; ok {
			order.PO = v
		}
		if v, ok := opts["client"]; ok {
			order.Client = v
		}
		if v, ok := opts["brand"]; ok {
			order.Brand = v
		}
		if v, ok := opts["notes"]; ok {
			order.Notes = v
		}
		if v, ok := opts["due"]; ok {
			if action == "update" && v == "none" {
				order.Due = nil
			} else {
				d, err := parseStrictDay(v)
				if err != nil {
					return nil, err
				}
				order.Due = &d
			}
		}
		if err := db.SaveOrder(order, action == "create", opts["generate-card"] != ""); err != nil {
			return nil, err
		}
	case "archive", "restore":
		order.Archived = action == "archive"
		order.AutoArchived = false
		if action == "restore" && order.CompletedAt != nil {
			now := time.Now()
			order.RestoredAt = &now
		}
		if err := db.SaveOrder(order, false, false); err != nil {
			return nil, err
		}
	case "add-item", "update-item", "remove-item":
		item := domain.NewOrderItem()
		if action != "add-item" {
			found := false
			for _, it := range order.Items {
				if it.ID == childID {
					item = it
					found = true
					break
				}
			}
			if !found {
				return nil, domain.Err("明细不存在")
			}
		}
		if v, ok := opts["model"]; ok {
			item.Model = v
		}
		if v, ok := opts["code"]; ok {
			item.Code = v
		}
		if v, ok := opts["size"]; ok {
			item.Size = v
		}
		if v, ok := opts["spec"]; ok {
			item.Spec = v
		}
		if v, ok := opts["unit"]; ok {
			item.Unit = v
		}
		if v, ok := opts["notes"]; ok {
			item.Notes = v
		}
		if _, ok := opts["ordered"]; ok {
			q, err := parseQtyOpt("ordered")
			if err != nil {
				return nil, err
			}
			item.Ordered = q
		}
		if v, ok := opts["due"]; ok {
			if action == "update-item" && v == "none" {
				item.Due = nil
			} else {
				d, err := parseStrictDay(v)
				if err != nil {
					return nil, err
				}
				item.Due = &d
			}
		}
		if err := db.SaveOrderItem(item, order, action == "remove-item"); err != nil {
			return nil, err
		}
	case "produce":
		q, err := parseQtyOpt("qty")
		if err != nil {
			return nil, err
		}
		if err := db.Produce(order.ID, map[string]float64{opts["item"]: q}); err != nil {
			return nil, err
		}
	case "undo-produce":
		if err := db.UndoProduction(id); err != nil {
			return nil, err
		}
	case "ship":
		q, err := parseQtyOpt("qty")
		if err != nil {
			return nil, err
		}
		shipDate := time.Now()
		if v, ok := opts["date"]; ok {
			shipDate, err = parseStrictDay(v)
			if err != nil {
				return nil, err
			}
		}
		num := opts["batch"]
		if num == "" {
			num = "SH-" + domain.NewID()[:8]
		}
		batch := domain.ShipmentBatch{
			ID:        domain.NewID(),
			Number:    num,
			Client:    order.Client,
			ShippedAt: &shipDate,
			Notes:     opts["notes"],
			Created:   time.Now(),
		}
		err = db.ImportShipments(batch, []store.ShipmentLineInput{{
			OrderID:  order.ID,
			ItemID:   opts["item"],
			Quantity: q,
			Mode:     "manual",
		}}, []domain.ProductionOrder{order}, opts["auto-produce"] != "")
		if err != nil {
			return nil, err
		}
	case "ship-stock":
		if err := db.ShipStock(order, opts["item"]); err != nil {
			return nil, err
		}
	case "undo-ship":
		if err := db.UndoShipment(childID, order); err != nil {
			return nil, err
		}
	case "link", "unlink":
		if err := db.LinkCard(opts["card"], order.ID, action == "unlink"); err != nil {
			return nil, err
		}
	case "generate-card":
		if err := db.GenerateCard(order); err != nil {
			return nil, err
		}
	}

	after, err := db.Snapshot()
	if err != nil {
		return nil, err
	}
	for _, o := range after.Orders {
		if o.ID == order.ID {
			return encodeCompactJSON(toOrderOutput(o, batchesFor(o, after)))
		}
	}
	return nil, domain.Err("无法回读订单")
}
