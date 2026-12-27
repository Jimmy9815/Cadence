package service

import (
	"context"
	"encoding/base64"
	"encoding/json"
	"os"
	"path/filepath"
	"sort"
	"strings"
	"sync"
	"time"

	"cadence/internal/domain"
	"cadence/internal/importer"
	"cadence/internal/prefs"
	"cadence/internal/store"
)

// CadenceService is the unified application facade shared by:
// 1. MyGo desktop/mobile bound IPC service
// 2. Standalone HTTP REST + SSE server (web & online sync mode)
// 3. Automated integration tests
type CadenceService struct {
	DB       *store.DB
	Prefs    *prefs.Store
	mu       sync.RWMutex
	localSeq int
	onChange []func()
}

func New(db *store.DB, prefStore *prefs.Store) *CadenceService {
	return &CadenceService{
		DB:    db,
		Prefs: prefStore,
	}
}

// OnChange registers a listener invoked whenever data is mutated through the service.
func OnChange(s *CadenceService, fn func()) {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.onChange = append(s.onChange, fn)
}

func (s *CadenceService) notifyChanged() {
	s.mu.Lock()
	s.localSeq++
	listeners := append([]func(){}, s.onChange...)
	s.mu.Unlock()
	for _, fn := range listeners {
		go fn()
	}
}

// Snapshot & metadata

type SnapshotResponse struct {
	Snapshot    domain.Snapshot `json:"snapshot"`
	DataVersion int             `json:"dataVersion"`
	DBPath      string          `json:"dbPath"`
}

func (s *CadenceService) GetSnapshot() (SnapshotResponse, error) {
	snap, err := s.DB.Snapshot()
	if err != nil {
		return SnapshotResponse{}, err
	}
	ver, _ := s.GetDataVersion()
	return SnapshotResponse{
		Snapshot:    snap,
		DataVersion: ver,
		DBPath:      s.DB.Path(),
	}, nil
}

func (s *CadenceService) GetDataVersion() (int, error) {
	dbVer, err := s.DB.DataVersion()
	if err != nil {
		return 0, err
	}
	s.mu.RLock()
	seq := s.localSeq
	s.mu.RUnlock()
	return dbVer + seq, nil
}

// Boards & Stages

type CreateBoardRequest struct {
	Name string           `json:"name"`
	Kind domain.BoardKind `json:"kind"`
}

func (s *CadenceService) CreateBoard(req CreateBoardRequest) (domain.Board, error) {
	snap, err := s.DB.Snapshot()
	if err != nil {
		return domain.Board{}, err
	}
	nextOrder := 0
	if len(snap.Boards) > 0 {
		nextOrder = snap.Boards[len(snap.Boards)-1].Order + 1
	}
	kind := req.Kind
	if !kind.Valid() {
		kind = domain.BoardKindCustom
	}
	b := domain.NewBoard(strings.TrimSpace(req.Name), nextOrder, kind)
	if err := s.DB.CreateBoard(b); err != nil {
		return domain.Board{}, err
	}
	s.notifyChanged()
	return b, nil
}

func (s *CadenceService) RenameBoard(boardID, name string) (domain.Snapshot, error) {
	if err := s.DB.RenameBoard(boardID, name); err != nil {
		return domain.Snapshot{}, err
	}
	s.notifyChanged()
	return s.DB.Snapshot()
}

func (s *CadenceService) SetDefaultBoard(boardID string) (domain.Snapshot, error) {
	if err := s.DB.SetDefaultBoard(boardID); err != nil {
		return domain.Snapshot{}, err
	}
	s.notifyChanged()
	return s.DB.Snapshot()
}

func (s *CadenceService) RemoveBoard(boardID string) (domain.Snapshot, error) {
	if err := s.DB.RemoveBoard(boardID); err != nil {
		return domain.Snapshot{}, err
	}
	s.notifyChanged()
	return s.DB.Snapshot()
}

func (s *CadenceService) SetArchiveDays(boardID string, days int) (domain.Snapshot, error) {
	if err := s.DB.SetArchiveDays(days, boardID); err != nil {
		return domain.Snapshot{}, err
	}
	s.notifyChanged()
	return s.DB.Snapshot()
}

func (s *CadenceService) SaveStage(stage domain.Stage) (domain.Snapshot, error) {
	if err := s.DB.SaveStage(stage); err != nil {
		return domain.Snapshot{}, err
	}
	s.notifyChanged()
	return s.DB.Snapshot()
}

func (s *CadenceService) RemoveStage(stage domain.Stage) (domain.Snapshot, error) {
	if err := s.DB.RemoveStage(stage); err != nil {
		return domain.Snapshot{}, err
	}
	s.notifyChanged()
	return s.DB.Snapshot()
}

// Cards

type SaveCardRequest struct {
	Card     domain.Card `json:"card"`
	IsNew    bool        `json:"isNew"`
	Deleting bool        `json:"deleting"`
}

func (s *CadenceService) ApplyCardDraft(req SaveCardRequest) (domain.Snapshot, error) {
	if err := s.DB.ApplyCardDraft(req.Card, req.IsNew, req.Deleting); err != nil {
		return domain.Snapshot{}, err
	}
	s.notifyChanged()
	return s.DB.Snapshot()
}

func (s *CadenceService) QuickCreateCard(boardID, stageID, title string) (domain.Snapshot, error) {
	card := domain.NewCard(boardID, stageID, strings.TrimSpace(title))
	if err := s.DB.SaveCard(card); err != nil {
		return domain.Snapshot{}, err
	}
	s.notifyChanged()
	return s.DB.Snapshot()
}

type MoveCardRequest struct {
	Card     domain.Card `json:"card"`
	StageID  *string     `json:"stageID,omitempty"`
	Archived *bool       `json:"archived,omitempty"`
}

func (s *CadenceService) UpdateCardQuick(req MoveCardRequest) (domain.Snapshot, error) {
	card := req.Card
	if req.StageID != nil {
		card.StageID = *req.StageID
	}
	if req.Archived != nil {
		if !*req.Archived {
			card.Restore(time.Now())
		} else {
			card.Archived = true
			card.AutoArchived = false
		}
	}
	if err := s.DB.ApplyCardDraft(card, false, false); err != nil {
		return domain.Snapshot{}, err
	}
	s.notifyChanged()
	return s.DB.Snapshot()
}

// Library maintenance

func (s *CadenceService) RemoveClient(name string) (domain.Snapshot, error) {
	if err := s.DB.RemoveClient(name); err != nil {
		return domain.Snapshot{}, err
	}
	s.notifyChanged()
	return s.DB.Snapshot()
}

func (s *CadenceService) RemoveBrand(name string) (domain.Snapshot, error) {
	if err := s.DB.RemoveBrand(name); err != nil {
		return domain.Snapshot{}, err
	}
	s.notifyChanged()
	return s.DB.Snapshot()
}

func (s *CadenceService) RemoveTag(name string) (domain.Snapshot, error) {
	if err := s.DB.RemoveTag(name); err != nil {
		return domain.Snapshot{}, err
	}
	s.notifyChanged()
	return s.DB.Snapshot()
}

// Production Orders

type SaveOrderRequest struct {
	Order    domain.ProductionOrder `json:"order"`
	IsNew    bool                   `json:"isNew"`
	Generate bool                   `json:"generate"`
}

func (s *CadenceService) SaveOrder(req SaveOrderRequest) (domain.Snapshot, error) {
	if err := s.DB.SaveOrder(req.Order, req.IsNew, req.Generate); err != nil {
		return domain.Snapshot{}, err
	}
	s.notifyChanged()
	return s.DB.Snapshot()
}

func (s *CadenceService) DeleteOrder(order domain.ProductionOrder) (domain.Snapshot, error) {
	if err := s.DB.DeleteOrder(order); err != nil {
		return domain.Snapshot{}, err
	}
	s.notifyChanged()
	return s.DB.Snapshot()
}

type SaveOrderItemRequest struct {
	Order    domain.ProductionOrder `json:"order"`
	Item     domain.OrderItem       `json:"item"`
	Deleting bool                   `json:"deleting"`
}

func (s *CadenceService) SaveOrderItem(req SaveOrderItemRequest) (domain.Snapshot, error) {
	if err := s.DB.SaveOrderItem(req.Item, req.Order, req.Deleting); err != nil {
		return domain.Snapshot{}, err
	}
	s.notifyChanged()
	return s.DB.Snapshot()
}

type ProduceRequest struct {
	RequestID  string             `json:"requestID,omitempty"`
	OrderID    string             `json:"orderID"`
	Quantities map[string]float64 `json:"quantities"`
}

func (s *CadenceService) Produce(req ProduceRequest) (domain.Snapshot, error) {
	return s.ProduceBatch(ProduceBatchRequest{RequestID: req.RequestID, Entries: []store.ProductionEntry{{OrderID: req.OrderID, Quantities: req.Quantities}}})
}

type ProduceBatchRequest struct {
	RequestID string                  `json:"requestID,omitempty"`
	Entries   []store.ProductionEntry `json:"entries"`
}

func (s *CadenceService) ProduceBatch(req ProduceBatchRequest) (domain.Snapshot, error) {
	if err := s.DB.ProduceBatch(req.RequestID, req.Entries); err != nil {
		return domain.Snapshot{}, err
	}
	s.notifyChanged()
	return s.DB.Snapshot()
}

func (s *CadenceService) UndoProduction(logID string) (domain.Snapshot, error) {
	if err := s.DB.UndoProduction(logID); err != nil {
		return domain.Snapshot{}, err
	}
	s.notifyChanged()
	return s.DB.Snapshot()
}

type ShipStockRequest struct {
	Order  domain.ProductionOrder `json:"order"`
	ItemID string                 `json:"itemID"`
}

func (s *CadenceService) ShipStock(req ShipStockRequest) (domain.Snapshot, error) {
	if err := s.DB.ShipStock(req.Order, req.ItemID); err != nil {
		return domain.Snapshot{}, err
	}
	s.notifyChanged()
	return s.DB.Snapshot()
}

type UndoShipmentRequest struct {
	BatchID string                 `json:"batchID"`
	Order   domain.ProductionOrder `json:"order"`
}

func (s *CadenceService) UndoShipment(req UndoShipmentRequest) (domain.Snapshot, error) {
	if err := s.DB.UndoShipment(req.BatchID, req.Order); err != nil {
		return domain.Snapshot{}, err
	}
	s.notifyChanged()
	return s.DB.Snapshot()
}

type ImportShipmentsRequest struct {
	Batch       domain.ShipmentBatch      `json:"batch"`
	Allocations []store.ShipmentLineInput `json:"allocations"`
	Orders      []domain.ProductionOrder  `json:"orders"`
	AutoProduce bool                      `json:"autoProduce"`
}

func (s *CadenceService) ImportShipments(req ImportShipmentsRequest) (domain.Snapshot, error) {
	if err := s.DB.ImportShipments(req.Batch, req.Allocations, req.Orders, req.AutoProduce); err != nil {
		return domain.Snapshot{}, err
	}
	s.notifyChanged()
	return s.DB.Snapshot()
}

type LinkCardRequest struct {
	CardID  string `json:"cardID"`
	OrderID string `json:"orderID"`
	Remove  bool   `json:"remove"`
}

func (s *CadenceService) LinkCard(req LinkCardRequest) (domain.Snapshot, error) {
	if err := s.DB.LinkCard(req.CardID, req.OrderID, req.Remove); err != nil {
		return domain.Snapshot{}, err
	}
	s.notifyChanged()
	return s.DB.Snapshot()
}

func (s *CadenceService) GenerateCard(order domain.ProductionOrder) (domain.Snapshot, error) {
	if err := s.DB.GenerateCard(order); err != nil {
		return domain.Snapshot{}, err
	}
	s.notifyChanged()
	return s.DB.Snapshot()
}

type CompleteLinkedCardsResponse struct {
	Moved    int             `json:"moved"`
	Snapshot domain.Snapshot `json:"snapshot"`
}

func (s *CadenceService) CompleteLinkedCards(orderID string) (CompleteLinkedCardsResponse, error) {
	moved, err := s.DB.CompleteLinkedCards(orderID)
	if err != nil {
		return CompleteLinkedCardsResponse{}, err
	}
	s.notifyChanged()
	snap, err := s.DB.Snapshot()
	if err != nil {
		return CompleteLinkedCardsResponse{}, err
	}
	return CompleteLinkedCardsResponse{Moved: moved, Snapshot: snap}, nil
}

// Import parsing & committing

type ParsedFileResult struct {
	FileName    string                 `json:"fileName"`
	ContentHash string                 `json:"contentHash"`
	Sheets      []importer.ImportSheet `json:"sheets"`
}

func (s *CadenceService) ParseUploadedFile(fileName, contentBase64 string) (ParsedFileResult, error) {
	data, err := base64.StdEncoding.DecodeString(contentBase64)
	if err != nil {
		return ParsedFileResult{}, domain.Err("文件内容编码无效。")
	}
	sheets, err := importer.ParseBytes(fileName, data, "")
	if err != nil {
		return ParsedFileResult{}, err
	}
	return ParsedFileResult{
		FileName:    fileName,
		ContentHash: importer.ContentHashBytes(data),
		Sheets:      sheets,
	}, nil
}

func (s *CadenceService) ParseLocalFile(filePath string) (ParsedFileResult, error) {
	data, err := os.ReadFile(filePath)
	if err != nil {
		return ParsedFileResult{}, domain.Errf("无法读取文件：%v", err)
	}
	name := filepath.Base(filePath)
	sheets, err := importer.ParseBytes(name, data, filePath)
	if err != nil {
		return ParsedFileResult{}, err
	}
	return ParsedFileResult{
		FileName:    name,
		ContentHash: importer.ContentHashBytes(data),
		Sheets:      sheets,
	}, nil
}

type DetectMappingRequest struct {
	Sheet  importer.ImportSheet `json:"sheet"`
	Client string               `json:"client"`
}

func (s *CadenceService) DetectMapping(req DetectMappingRequest) (importer.OrderMapping, error) {
	var tpl *domain.ImportTemplate
	if c := strings.TrimSpace(req.Client); c != "" {
		if snap, err := s.DB.Snapshot(); err == nil {
			for i := range snap.Templates {
				if snap.Templates[i].Client == c && snap.Templates[i].Kind == "order" {
					t := snap.Templates[i]
					tpl = &t
					break
				}
			}
		}
	}
	return importer.DetectMapping(req.Sheet, tpl), nil
}

type PreviewLocalOrdersRequest struct {
	Sheet   importer.ImportSheet  `json:"sheet"`
	Mapping importer.OrderMapping `json:"mapping"`
}

func (s *CadenceService) PreviewLocalOrders(req PreviewLocalOrdersRequest) importer.PreviewResult {
	return importer.PreviewOrders(req.Sheet, req.Mapping)
}

type CommitOrderEntry struct {
	Draft    domain.ProductionOrder  `json:"draft"`
	Existing *domain.ProductionOrder `json:"existing,omitempty"`
	Mode     store.OrderImportMode   `json:"mode"`
	Template *domain.ImportTemplate  `json:"template,omitempty"`
}

type CommitImportedOrdersRequest struct {
	Entries  []CommitOrderEntry `json:"entries"`
	Generate bool               `json:"generate"`
}

type CommitImportedOrdersResponse struct {
	FirstOrderID string          `json:"firstOrderID"`
	Snapshot     domain.Snapshot `json:"snapshot"`
}

func (s *CadenceService) CommitImportedOrders(req CommitImportedOrdersRequest) (CommitImportedOrdersResponse, error) {
	if len(req.Entries) == 0 {
		return CommitImportedOrdersResponse{}, domain.Err("没有可导入的订单。")
	}
	storeEntries := make([]store.OrderImportEntry, len(req.Entries))
	for i, entry := range req.Entries {
		storeEntries[i] = store.OrderImportEntry{
			Draft:    entry.Draft,
			Existing: entry.Existing,
			Mode:     entry.Mode,
			Template: entry.Template,
		}
	}
	firstID, err := s.DB.ImportOrders(storeEntries, req.Generate)
	if err != nil {
		return CommitImportedOrdersResponse{}, err
	}
	s.notifyChanged()
	snap, err := s.DB.Snapshot()
	if err != nil {
		return CommitImportedOrdersResponse{}, err
	}
	return CommitImportedOrdersResponse{FirstOrderID: firstID, Snapshot: snap}, nil
}

// DeepSeek AI parsing

func (s *CadenceService) deepSeekClient() (*importer.DeepSeekService, error) {
	p := s.Prefs.Get()
	k := s.Prefs.ResolveDeepSeekKey()
	if k.Source == prefs.KeySourceNone {
		return nil, domain.Err("请在设置的「AI 解析」中配置 API Key。")
	}
	return importer.NewDeepSeekService(k.Value, p.DeepSeekBaseURL, p.DeepSeekModel), nil
}

func (s *CadenceService) collectClientsAndBrands() ([]string, []string) {
	snap, err := s.DB.Snapshot()
	if err != nil {
		return nil, nil
	}
	cSet, bSet := map[string]bool{}, map[string]bool{}
	for _, c := range snap.Cards {
		if v := strings.TrimSpace(c.Client); v != "" {
			cSet[v] = true
		}
		if v := strings.TrimSpace(c.Brand); v != "" {
			bSet[v] = true
		}
	}
	for _, o := range snap.Orders {
		if v := strings.TrimSpace(o.Client); v != "" {
			cSet[v] = true
		}
		if v := strings.TrimSpace(o.Brand); v != "" {
			bSet[v] = true
		}
	}
	clients := make([]string, 0, len(cSet))
	for k := range cSet {
		clients = append(clients, k)
	}
	brands := make([]string, 0, len(bSet))
	for k := range bSet {
		brands = append(brands, k)
	}
	sort.Strings(clients)
	sort.Strings(brands)
	return clients, brands
}

type AIParseOrderTextRequest struct {
	Text        string `json:"text"`
	FileName    string `json:"fileName"`
	Instruction string `json:"instruction"`
}

func (s *CadenceService) AIParseOrderText(ctx context.Context, req AIParseOrderTextRequest) (importer.PreviewResult, error) {
	ds, err := s.deepSeekClient()
	if err != nil {
		return importer.PreviewResult{}, err
	}
	clients, brands := s.collectClientsAndBrands()
	return ds.ParseOrders(ctx, req.Text, req.FileName, req.Instruction, clients, brands)
}

type AIParseOrderSheetsRequest struct {
	Sheets      []importer.ImportSheet `json:"sheets"`
	FileName    string                 `json:"fileName"`
	Instruction string                 `json:"instruction"`
}

func (s *CadenceService) AIParseOrderSheets(ctx context.Context, req AIParseOrderSheetsRequest) (importer.OrderParseBatch, error) {
	ds, err := s.deepSeekClient()
	if err != nil {
		return importer.OrderParseBatch{}, err
	}
	clients, brands := s.collectClientsAndBrands()
	return ds.ParseOrderSheets(ctx, req.Sheets, req.FileName, req.Instruction, clients, brands, nil)
}

func (s *CadenceService) AIRetryOrderBatch(ctx context.Context, batch importer.OrderParseBatch) (importer.OrderParseBatch, error) {
	ds, err := s.deepSeekClient()
	if err != nil {
		return importer.OrderParseBatch{}, err
	}
	return ds.RetryOrderBatch(ctx, batch, nil)
}

type AIParseShipmentTextRequest struct {
	Text           string                   `json:"text"`
	Orders         []domain.ProductionOrder `json:"orders"`
	DefaultOrderID string                   `json:"defaultOrderID"`
	FileName       string                   `json:"fileName"`
	Instruction    string                   `json:"instruction"`
}

type AIParseShipmentTextResponse struct {
	Shipment importer.ParsedShipment `json:"shipment"`
	Warnings []string                `json:"warnings"`
}

func (s *CadenceService) AIParseShipmentText(ctx context.Context, req AIParseShipmentTextRequest) (AIParseShipmentTextResponse, error) {
	ds, err := s.deepSeekClient()
	if err != nil {
		return AIParseShipmentTextResponse{}, err
	}
	sh, warnings, err := ds.ParseShipmentText(ctx, req.Text, req.Orders, req.DefaultOrderID, req.FileName, req.Instruction)
	if err != nil {
		return AIParseShipmentTextResponse{}, err
	}
	return AIParseShipmentTextResponse{Shipment: sh, Warnings: warnings}, nil
}

type AIParseShipmentSheetsRequest struct {
	Sheets         []importer.ImportSheet   `json:"sheets"`
	Orders         []domain.ProductionOrder `json:"orders"`
	DefaultOrderID string                   `json:"defaultOrderID"`
	FileName       string                   `json:"fileName"`
	Instruction    string                   `json:"instruction"`
}

func (s *CadenceService) AIParseShipmentSheets(ctx context.Context, req AIParseShipmentSheetsRequest) (importer.ShipmentParseBatch, error) {
	ds, err := s.deepSeekClient()
	if err != nil {
		return importer.ShipmentParseBatch{}, err
	}
	return ds.ParseShipmentSheets(ctx, req.Sheets, req.Orders, req.DefaultOrderID, req.FileName, req.Instruction, nil)
}

func (s *CadenceService) AIRetryShipmentBatch(ctx context.Context, batch importer.ShipmentParseBatch) (importer.ShipmentParseBatch, error) {
	ds, err := s.deepSeekClient()
	if err != nil {
		return importer.ShipmentParseBatch{}, err
	}
	return ds.RetryShipmentBatch(ctx, batch, nil)
}

func (s *CadenceService) collectClientsBrandsAndTags() (clients, brands, tags []string) {
	cSet, bSet, tSet := map[string]bool{}, map[string]bool{}, map[string]bool{}
	snap, err := s.DB.Snapshot()
	if err != nil {
		return nil, nil, nil
	}
	for _, c := range snap.Cards {
		if v := strings.TrimSpace(c.Client); v != "" {
			cSet[v] = true
		}
		if v := strings.TrimSpace(c.Brand); v != "" {
			bSet[v] = true
		}
		for _, t := range c.Tags {
			if v := strings.TrimSpace(t); v != "" {
				tSet[v] = true
			}
		}
	}
	for _, o := range snap.Orders {
		if v := strings.TrimSpace(o.Client); v != "" {
			cSet[v] = true
		}
		if v := strings.TrimSpace(o.Brand); v != "" {
			bSet[v] = true
		}
	}
	for v := range cSet {
		clients = append(clients, v)
	}
	for v := range bSet {
		brands = append(brands, v)
	}
	for v := range tSet {
		tags = append(tags, v)
	}
	return clients, brands, tags
}

type ExtractImageTextRequest struct {
	FileName      string `json:"fileName"`
	ContentBase64 string `json:"contentBase64"`
}

func (s *CadenceService) ExtractImageText(ctx context.Context, req ExtractImageTextRequest) (importer.ImageOCRResult, error) {
	raw, err := base64.StdEncoding.DecodeString(strings.TrimSpace(req.ContentBase64))
	if err != nil {
		return importer.ImageOCRResult{}, domain.Err("图片内容编码无效")
	}
	ds, _ := s.deepSeekClient()
	return importer.ExtractImageText(ctx, req.FileName, raw, ds)
}

type AIParseProductionTextRequest struct {
	Text           string `json:"text"`
	DefaultOrderID string `json:"defaultOrderID"`
	Instruction    string `json:"instruction"`
}

func (s *CadenceService) AIParseProductionText(ctx context.Context, req AIParseProductionTextRequest) (importer.ParsedProductionResult, error) {
	ds, err := s.deepSeekClient()
	if err != nil {
		return importer.ParsedProductionResult{}, err
	}
	snap, err := s.DB.Snapshot()
	if err != nil {
		return importer.ParsedProductionResult{}, err
	}
	active := make([]domain.ProductionOrder, 0, len(snap.Orders))
	for _, o := range snap.Orders {
		if !o.Archived && len(o.Items) > 0 {
			active = append(active, o)
		}
	}
	return ds.ParseProductionText(ctx, req.Text, active, req.DefaultOrderID, req.Instruction)
}

type AIParseCardTextRequest struct {
	Text        string `json:"text"`
	Instruction string `json:"instruction"`
}

func (s *CadenceService) AIParseCardText(ctx context.Context, req AIParseCardTextRequest) (importer.ParsedCardDraft, error) {
	ds, err := s.deepSeekClient()
	if err != nil {
		return importer.ParsedCardDraft{}, err
	}
	clients, brands, tags := s.collectClientsBrandsAndTags()
	return ds.ParseCardText(ctx, req.Text, req.Instruction, clients, brands, tags, time.Now())
}

func (s *CadenceService) CheckDuplicateShipment(sourceHash, pastedText string) (string, error) {
	hash := sourceHash
	if hash == "" && strings.TrimSpace(pastedText) != "" {
		hash = importer.ContentHashText(pastedText)
	}
	if hash == "" {
		return "", nil
	}
	snap, err := s.DB.Snapshot()
	if err != nil {
		return "", err
	}
	return importer.DuplicateShipmentSummary(hash, snap.Batches), nil
}

func (s *CadenceService) ComputeTextHash(text string) string {
	if strings.TrimSpace(text) == "" {
		return ""
	}
	return importer.ContentHashText(text)
}

// Backup & Restore

func (s *CadenceService) ExportBackupJSON() (string, error) {
	snap, err := s.DB.BackupSnapshot()
	if err != nil {
		return "", err
	}
	raw, err := json.MarshalIndent(snap, "", "  ")
	if err != nil {
		return "", domain.Err(err.Error())
	}
	return string(raw), nil
}

type RestoreBackupRequest struct {
	RawJSON       string `json:"rawJSON"`
	KeepingBackup bool   `json:"keepingBackup"`
}

func (s *CadenceService) RestoreBackupJSON(req RestoreBackupRequest) (domain.Snapshot, error) {
	snap, err := domain.DecodeBackupJSON([]byte(req.RawJSON))
	if err != nil {
		return domain.Snapshot{}, err
	}
	if err := s.DB.Restore(snap, req.KeepingBackup); err != nil {
		return domain.Snapshot{}, err
	}
	s.notifyChanged()
	return s.DB.Snapshot()
}

// Preferences & DeepSeek configuration

func (s *CadenceService) GetPreferences() prefs.Preferences {
	return s.Prefs.Get()
}

func (s *CadenceService) SavePreferences(p prefs.Preferences) (prefs.Preferences, error) {
	return s.Prefs.Save(p)
}

func (s *CadenceService) GetDeepSeekKeyStatus() prefs.ResolvedKey {
	return s.Prefs.ResolveDeepSeekKey()
}

func (s *CadenceService) SaveDeepSeekKey(key string) (prefs.ResolvedKey, error) {
	if err := s.Prefs.SaveCustomKey(key); err != nil {
		return prefs.ResolvedKey{}, domain.Errf("保存 Key 失败：%v", err)
	}
	return s.Prefs.ResolveDeepSeekKey(), nil
}

func (s *CadenceService) TestDeepSeekConnection(ctx context.Context) error {
	ds, err := s.deepSeekClient()
	if err != nil {
		return err
	}
	return ds.TestConnection(ctx)
}
