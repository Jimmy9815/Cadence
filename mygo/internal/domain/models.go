package domain

import (
	"bytes"
	"encoding/base64"
	"encoding/json"
	"fmt"
	"math"
	"regexp"
	"sort"
	"strconv"
	"strings"
	"time"
	"unicode"

	"github.com/google/uuid"
)

// BoardError represents a user-facing domain or validation error.
type BoardError struct {
	Message string `json:"message"`
}

func (e BoardError) Error() string { return e.Message }

func Errf(format string, args ...any) error {
	return BoardError{Message: fmt.Sprintf(format, args...)}
}

func Err(msg string) error {
	return BoardError{Message: msg}
}

type BoardKind string

const (
	BoardKindSample     BoardKind = "sample"
	BoardKindProduction BoardKind = "production"
	BoardKindCustom     BoardKind = "custom"
)

func (k BoardKind) Valid() bool {
	return k == BoardKindSample || k == BoardKindProduction || k == BoardKindCustom
}

func (k BoardKind) Label() string {
	switch k {
	case BoardKindSample:
		return "样品看板"
	case BoardKindProduction:
		return "量产看板"
	case BoardKindCustom:
		return "自定义看板"
	default:
		return string(k)
	}
}

var ArchivePeriods = []int{7, 15, 30, 60}

func IsValidArchivePeriod(days int) bool {
	for _, p := range ArchivePeriods {
		if p == days {
			return true
		}
	}
	return false
}

type Priority string

const (
	PriorityLow    Priority = "low"
	PriorityMedium Priority = "medium"
	PriorityHigh   Priority = "high"
	PriorityUrgent Priority = "urgent"
)

func (p Priority) Valid() bool {
	return p == PriorityLow || p == PriorityMedium || p == PriorityHigh || p == PriorityUrgent
}

func (p Priority) Label() string {
	switch p {
	case PriorityLow:
		return "低"
	case PriorityMedium:
		return "普通"
	case PriorityHigh:
		return "高"
	case PriorityUrgent:
		return "紧急"
	default:
		return string(p)
	}
}

func (p Priority) Rank() int {
	switch p {
	case PriorityLow:
		return 0
	case PriorityMedium:
		return 1
	case PriorityHigh:
		return 2
	case PriorityUrgent:
		return 3
	default:
		return 1
	}
}

type Board struct {
	ID          string    `json:"id"`
	Name        string    `json:"name"`
	Order       int       `json:"order"`
	Created     time.Time `json:"created"`
	ArchiveDays int       `json:"archiveDays"`
	Kind        BoardKind `json:"kind"`
}

func NewBoard(name string, order int, kind BoardKind) Board {
	if !kind.Valid() {
		kind = BoardKindSample
	}
	return Board{
		ID:          NewID(),
		Name:        name,
		Order:       order,
		Created:     time.Now(),
		ArchiveDays: 30,
		Kind:        kind,
	}
}

type Stage struct {
	ID      string `json:"id"`
	BoardID string `json:"boardID"`
	Name    string `json:"name"`
	Order   int    `json:"order"`
	Done    bool   `json:"done"`
}

func NewStage(boardID, name string, order int, done bool) Stage {
	return Stage{
		ID:      NewID(),
		BoardID: boardID,
		Name:    name,
		Order:   order,
		Done:    done,
	}
}

type CheckItem struct {
	ID    string `json:"id"`
	Title string `json:"title"`
	Done  bool   `json:"done"`
}

func NewCheckItem(title string, done bool) CheckItem {
	return CheckItem{
		ID:    NewID(),
		Title: title,
		Done:  done,
	}
}

type Attachment struct {
	ID        string    `json:"id"`
	Name      string    `json:"name"`
	Path      string    `json:"path"`
	Bookmark  []byte    `json:"bookmark"`
	Directory bool      `json:"directory"`
	Project   bool      `json:"project"`
	Created   time.Time `json:"created"`
}

type Card struct {
	ID            string       `json:"id"`
	BoardID       string       `json:"boardID"`
	StageID       string       `json:"stageID"`
	Title         string       `json:"title"`
	Client        string       `json:"client"`
	Brand         string       `json:"brand"`
	Due           *time.Time   `json:"due,omitempty"`
	Priority      Priority     `json:"priority"`
	Tags          []string     `json:"tags"`
	Notes         string       `json:"notes"`
	Archived      bool         `json:"archived"`
	Order         int          `json:"order"`
	Created       time.Time    `json:"created"`
	Updated       time.Time    `json:"updated"`
	CompletedAt   *time.Time   `json:"completedAt,omitempty"`
	RestoredAt    *time.Time   `json:"restoredAt,omitempty"`
	AutoArchived  bool         `json:"autoArchived"`
	Items         []CheckItem  `json:"items"`
	Files         []Attachment `json:"files"`
	LinkedCardIDs []string     `json:"linkedCardIDs"`
}

func NewCard(boardID, stageID, title string) Card {
	now := time.Now()
	return Card{
		ID:            NewID(),
		BoardID:       boardID,
		StageID:       stageID,
		Title:         title,
		Priority:      PriorityMedium,
		Tags:          []string{},
		Created:       now,
		Updated:       now,
		Items:         []CheckItem{},
		Files:         []Attachment{},
		LinkedCardIDs: []string{},
	}
}

func (c *Card) EnsureSlices() {
	if c.Tags == nil {
		c.Tags = []string{}
	}
	if c.Items == nil {
		c.Items = []CheckItem{}
	}
	if c.Files == nil {
		c.Files = []Attachment{}
	}
	if c.LinkedCardIDs == nil {
		c.LinkedCardIDs = []string{}
	}
	if c.Priority == "" {
		c.Priority = PriorityMedium
	}
}

func (c *Card) ApplyArchivePolicy(days int, now time.Time) {
	if c.CompletedAt == nil || c.RestoredAt != nil || c.Archived {
		return
	}
	c.AutoArchived = DaysLeft(now, *c.CompletedAt) >= days
	c.Archived = c.AutoArchived
}

func (c *Card) Restore(now time.Time) {
	c.Archived = false
	c.AutoArchived = false
	if c.CompletedAt != nil {
		t := now
		c.RestoredAt = &t
	}
}

func (c Card) Matches(query string) bool {
	q := strings.TrimSpace(query)
	if q == "" {
		return true
	}
	ql := strings.ToLower(q)
	for _, s := range []string{c.Title, c.Client, c.Brand, c.Notes} {
		if strings.Contains(strings.ToLower(s), ql) {
			return true
		}
	}
	for _, tag := range c.Tags {
		if strings.Contains(strings.ToLower(tag), ql) {
			return true
		}
	}
	return false
}

func (c Card) PreparedForSave(pendingItem string) Card {
	draft := c
	draft.EnsureSlices()
	draft.Title = strings.TrimSpace(draft.Title)
	draft.Client = strings.TrimSpace(draft.Client)
	draft.Brand = strings.TrimSpace(draft.Brand)
	items := make([]CheckItem, 0, len(draft.Items)+1)
	for _, item := range draft.Items {
		if strings.TrimSpace(item.Title) != "" {
			items = append(items, item)
		}
	}
	if p := strings.TrimSpace(pendingItem); p != "" {
		items = append(items, NewCheckItem(p, false))
	}
	draft.Items = items
	return draft
}

func ParseTags(text string) []string {
	parts := strings.FieldsFunc(text, func(r rune) bool {
		return r == ',' || r == '，'
	})
	out := make([]string, 0, len(parts))
	for _, p := range parts {
		if t := strings.TrimSpace(p); t != "" {
			out = append(out, t)
		}
	}
	return out
}

// ProductionOrder domain types

type ProductionLog struct {
	ID       string    `json:"id"`
	Delta    float64   `json:"delta"`
	LoggedAt time.Time `json:"loggedAt"`
	Notes    string    `json:"notes"`
}

func NewProductionLog(delta float64, notes string) ProductionLog {
	return ProductionLog{
		ID:       NewID(),
		Delta:    delta,
		LoggedAt: time.Now(),
		Notes:    notes,
	}
}

type ShipmentBatch struct {
	ID         string     `json:"id"`
	Number     string     `json:"number"`
	Client     string     `json:"client"`
	ShippedAt  *time.Time `json:"shippedAt,omitempty"`
	SourceName *string    `json:"sourceName,omitempty"`
	SourceHash *string    `json:"sourceHash,omitempty"`
	Notes      string     `json:"notes"`
	Created    time.Time  `json:"created"`
}

type ShipmentAllocation struct {
	ID       string  `json:"id"`
	BatchID  string  `json:"batchID"`
	Quantity float64 `json:"quantity"`
	Mode     string  `json:"mode"`
	Notes    string  `json:"notes"`
}

type OrderItem struct {
	ID          string               `json:"id"`
	Model       string               `json:"model"`
	Code        string               `json:"code"`
	Size        string               `json:"size"`
	Spec        string               `json:"spec"`
	Ordered     float64              `json:"ordered"`
	Unit        string               `json:"unit"`
	Due         *time.Time           `json:"due,omitempty"`
	Notes       string               `json:"notes"`
	Produced    float64              `json:"produced"`
	ProductID   *string              `json:"productID,omitempty"`
	VariantID   *string              `json:"variantID,omitempty"`
	Logs        []ProductionLog      `json:"logs"`
	Allocations []ShipmentAllocation `json:"allocations"`
}

func NewOrderItem() OrderItem {
	return OrderItem{
		ID:          NewID(),
		Logs:        []ProductionLog{},
		Allocations: []ShipmentAllocation{},
	}
}

func (i *OrderItem) EnsureSlices() {
	if i.Logs == nil {
		i.Logs = []ProductionLog{}
	}
	if i.Allocations == nil {
		i.Allocations = []ShipmentAllocation{}
	}
}

func (i OrderItem) Pending() float64 {
	return math.Max(0, i.Ordered-i.Produced)
}

func (i OrderItem) Shipped() float64 {
	total := 0.0
	for _, a := range i.Allocations {
		total += a.Quantity
	}
	return total
}

func (i OrderItem) Stock() float64 {
	return math.Max(0, i.Produced-i.Shipped())
}

func (i OrderItem) Title() string {
	parts := make([]string, 0, 4)
	for _, v := range []string{i.Model, i.Code, i.Size, i.Spec} {
		if t := strings.TrimSpace(v); t != "" {
			parts = append(parts, t)
		}
	}
	return strings.Join(parts, " · ")
}

func (i OrderItem) DisplayModel() string {
	if t := strings.TrimSpace(i.Model); t != "" {
		return t
	}
	if t := strings.TrimSpace(i.Code); t != "" {
		return t
	}
	return strings.TrimSpace(i.Spec)
}

func (i OrderItem) DisplaySize() string {
	return strings.TrimSpace(i.Size)
}

const MaxOrderQty = 1e9

func (i OrderItem) Validate() error {
	if i.Ordered > MaxOrderQty {
		return Err("订购数不能超过 10 亿。")
	}
	if i.Title() == "" ||
		!isFinite(i.Ordered) || i.Ordered <= 0 ||
		!isFinite(i.Produced) || i.Produced < 0 ||
		i.Produced > i.Ordered+1e-9 ||
		i.Shipped() > i.Produced+1e-9 {
		return Err("请填写型号或规格，订购数须大于零，且已出货 ≤ 已制作 ≤ 订购数。")
	}
	for _, a := range i.Allocations {
		if !isFinite(a.Quantity) || a.Quantity <= 0 {
			return Err("请填写型号或规格，订购数须大于零，且已出货 ≤ 已制作 ≤ 订购数。")
		}
	}
	for _, l := range i.Logs {
		if !isFinite(l.Delta) || l.Delta <= 0 {
			return Err("请填写型号或规格，订购数须大于零，且已出货 ≤ 已制作 ≤ 订购数。")
		}
	}
	return nil
}

type CardOrderLink struct {
	CardID  string    `json:"cardID"`
	Created time.Time `json:"created"`
}

type ProductionOrder struct {
	ID            string          `json:"id"`
	PO            string          `json:"po"`
	Client        string          `json:"client"`
	Brand         string          `json:"brand"`
	Due           *time.Time      `json:"due,omitempty"`
	Notes         string          `json:"notes"`
	Archived      bool            `json:"archived"`
	AutoArchived  bool            `json:"autoArchived"`
	CompletedAt   *time.Time      `json:"completedAt,omitempty"`
	RestoredAt    *time.Time      `json:"restoredAt,omitempty"`
	ImportBatchID *string         `json:"importBatchID,omitempty"`
	Created       time.Time       `json:"created"`
	Updated       time.Time       `json:"updated"`
	Items         []OrderItem     `json:"items"`
	Links         []CardOrderLink `json:"links"`
}

func NewProductionOrder(po string) ProductionOrder {
	now := time.Now()
	return ProductionOrder{
		ID:      NewID(),
		PO:      po,
		Created: now,
		Updated: now,
		Items:   []OrderItem{},
		Links:   []CardOrderLink{},
	}
}

func (o *ProductionOrder) EnsureSlices() {
	if o.Items == nil {
		o.Items = []OrderItem{}
	}
	for idx := range o.Items {
		o.Items[idx].EnsureSlices()
	}
	if o.Links == nil {
		o.Links = []CardOrderLink{}
	}
}

func (o ProductionOrder) Total() float64 {
	s := 0.0
	for _, i := range o.Items {
		s += i.Ordered
	}
	return s
}

func (o ProductionOrder) Produced() float64 {
	s := 0.0
	for _, i := range o.Items {
		s += i.Produced
	}
	return s
}

func (o ProductionOrder) Shipped() float64 {
	s := 0.0
	for _, i := range o.Items {
		s += i.Shipped()
	}
	return s
}

func (o ProductionOrder) Stock() float64 {
	s := 0.0
	for _, i := range o.Items {
		s += i.Stock()
	}
	return s
}

func (o ProductionOrder) Overdue(now time.Time) bool {
	if o.Due == nil {
		return false
	}
	return DaysLeft(*o.Due, now) < 0 && o.Shipped() < o.Total()
}

func (o ProductionOrder) IsFullyShipped() bool {
	if len(o.Items) == 0 {
		return false
	}
	for _, item := range o.Items {
		if item.Ordered > item.Shipped()+1e-9 {
			return false
		}
	}
	return true
}

func (o ProductionOrder) BatchIDs() map[string]struct{} {
	set := make(map[string]struct{})
	for _, item := range o.Items {
		for _, a := range item.Allocations {
			set[a.BatchID] = struct{}{}
		}
	}
	return set
}

type ImportTemplate struct {
	ID          string    `json:"id"`
	Client      string    `json:"client"`
	Kind        string    `json:"kind"`
	MappingJSON string    `json:"mappingJSON"`
	Updated     time.Time `json:"updated"`
}

type Snapshot struct {
	Boards         []Board           `json:"boards"`
	DefaultBoardID *string           `json:"defaultBoardID,omitempty"`
	Stages         []Stage           `json:"stages"`
	Cards          []Card            `json:"cards"`
	Orders         []ProductionOrder `json:"orders"`
	Batches        []ShipmentBatch   `json:"batches"`
	Templates      []ImportTemplate  `json:"templates"`
	Products       []Product         `json:"products"`
}

func (s *Snapshot) EnsureSlices() {
	if s.Boards == nil {
		s.Boards = []Board{}
	}
	if s.Stages == nil {
		s.Stages = []Stage{}
	}
	if s.Cards == nil {
		s.Cards = []Card{}
	}
	for i := range s.Cards {
		s.Cards[i].EnsureSlices()
	}
	if s.Orders == nil {
		s.Orders = []ProductionOrder{}
	}
	for i := range s.Orders {
		s.Orders[i].EnsureSlices()
	}
	if s.Batches == nil {
		s.Batches = []ShipmentBatch{}
	}
	if s.Templates == nil {
		s.Templates = []ImportTemplate{}
	}
	if s.Products == nil {
		s.Products = []Product{}
	}
	for i := range s.Products {
		s.Products[i].EnsureSlices()
	}
}

func (s Snapshot) PendingLinkedCards(order ProductionOrder) []Card {
	linked := make(map[string]struct{}, len(order.Links))
	for _, l := range order.Links {
		linked[l.CardID] = struct{}{}
	}
	activeStages := make(map[string]struct{}, len(s.Stages))
	for _, st := range s.Stages {
		if !st.Done {
			activeStages[st.ID] = struct{}{}
		}
	}
	out := make([]Card, 0)
	for _, c := range s.Cards {
		if _, ok := linked[c.ID]; !ok {
			continue
		}
		if c.Archived {
			continue
		}
		if _, ok := activeStages[c.StageID]; ok {
			out = append(out, c)
		}
	}
	return out
}

func checkUniqueIDs(ids []string) error {
	seen := make(map[string]struct{}, len(ids))
	for _, id := range ids {
		if strings.TrimSpace(id) == "" || strings.ContainsRune(id, 0) {
			return Err("备份中的 ID 为空、无效或重复。")
		}
		if _, dup := seen[id]; dup {
			return Err("备份中的 ID 为空、无效或重复。")
		}
		seen[id] = struct{}{}
	}
	return nil
}

func (s Snapshot) ValidateBackup() error {
	boardIDs := make([]string, len(s.Boards))
	boardSet := make(map[string]struct{}, len(s.Boards))
	for i, b := range s.Boards {
		boardIDs[i] = b.ID
		boardSet[b.ID] = struct{}{}
	}
	if err := checkUniqueIDs(boardIDs); err != nil {
		return err
	}
	stageIDs := make([]string, len(s.Stages))
	owners := make(map[string]string, len(s.Stages))
	stageBoardSet := make(map[string]struct{}, len(s.Boards))
	for i, st := range s.Stages {
		stageIDs[i] = st.ID
		owners[st.ID] = st.BoardID
		stageBoardSet[st.BoardID] = struct{}{}
	}
	if err := checkUniqueIDs(stageIDs); err != nil {
		return err
	}
	cardIDs := make([]string, len(s.Cards))
	cardSet := make(map[string]struct{}, len(s.Cards))
	var itemIDs, fileIDs []string
	for i, c := range s.Cards {
		cardIDs[i] = c.ID
		cardSet[c.ID] = struct{}{}
		for _, it := range c.Items {
			itemIDs = append(itemIDs, it.ID)
		}
		for _, f := range c.Files {
			fileIDs = append(fileIDs, f.ID)
		}
	}
	if err := checkUniqueIDs(cardIDs); err != nil {
		return err
	}
	if err := checkUniqueIDs(itemIDs); err != nil {
		return err
	}
	if err := checkUniqueIDs(fileIDs); err != nil {
		return err
	}

	if len(s.Boards) == 0 {
		return Err("备份中的看板、默认看板或归档周期无效。")
	}
	if s.DefaultBoardID != nil {
		if _, ok := boardSet[*s.DefaultBoardID]; !ok {
			return Err("备份中的看板、默认看板或归档周期无效。")
		}
	}
	for _, b := range s.Boards {
		if !IsValidArchivePeriod(b.ArchiveDays) || !b.Kind.Valid() {
			return Err("备份中的看板、默认看板或归档周期无效。")
		}
	}
	if len(stageBoardSet) != len(boardSet) {
		return Err("看板缺少阶段或阶段归属无效。")
	}
	for bid := range stageBoardSet {
		if _, ok := boardSet[bid]; !ok {
			return Err("看板缺少阶段或阶段归属无效。")
		}
	}

	orderIDs := make([]string, len(s.Orders))
	batchIDs := make([]string, len(s.Batches))
	batchSet := make(map[string]struct{}, len(s.Batches))
	tplIDs := make([]string, len(s.Templates))
	var orderItemIDs, logIDs, allocIDs []string
	for i, o := range s.Orders {
		orderIDs[i] = o.ID
		for _, it := range o.Items {
			orderItemIDs = append(orderItemIDs, it.ID)
			for _, l := range it.Logs {
				logIDs = append(logIDs, l.ID)
			}
			for _, a := range it.Allocations {
				allocIDs = append(allocIDs, a.ID)
			}
		}
	}
	for i, b := range s.Batches {
		batchIDs[i] = b.ID
		batchSet[b.ID] = struct{}{}
	}
	for i, t := range s.Templates {
		tplIDs[i] = t.ID
	}
	for _, list := range [][]string{orderIDs, batchIDs, tplIDs, orderItemIDs, logIDs, allocIDs} {
		if err := checkUniqueIDs(list); err != nil {
			return err
		}
	}

	for _, o := range s.Orders {
		if strings.TrimSpace(o.PO) == "" {
			return Err("订单编号、出货批次或关联卡片无效。")
		}
		for bid := range o.BatchIDs() {
			if _, ok := batchSet[bid]; !ok {
				return Err("订单编号、出货批次或关联卡片无效。")
			}
		}
		for _, link := range o.Links {
			if _, ok := cardSet[link.CardID]; !ok {
				return Err("订单编号、出货批次或关联卡片无效。")
			}
		}
		for _, item := range o.Items {
			if err := item.Validate(); err != nil {
				return err
			}
		}
	}

	for _, c := range s.Cards {
		if owners[c.StageID] != c.BoardID {
			return Err("订单的看板或阶段无效。")
		}
		if !c.Priority.Valid() {
			return Err("备份中的优先级无效。")
		}
		for _, f := range c.Files {
			if len(f.Bookmark) == 0 && strings.TrimSpace(f.Path) == "" {
				return Err("附件书签为空。")
			}
		}
		for _, lid := range c.LinkedCardIDs {
			if lid == c.ID {
				return Err("关联卡片不存在或指向自身。")
			}
			if _, ok := cardSet[lid]; !ok {
				return Err("关联卡片不存在或指向自身。")
			}
		}
	}
	if err := s.validateProductsBackup(cardSet); err != nil {
		return err
	}
	return nil
}

// TextLimit enforces visible character count limits matching Swift's String.count.
type TextLimit struct {
	Label   string
	Maximum int
}

var (
	LimitBoard = TextLimit{Label: "看板名称", Maximum: 15}
	LimitStage = TextLimit{Label: "阶段名称", Maximum: 8}
	LimitTag   = TextLimit{Label: "单个标签", Maximum: 10}
	LimitOrder = TextLimit{Label: "订单名称", Maximum: 50}
	LimitItem  = TextLimit{Label: "跟进事项", Maximum: 50}
)

const OrderNameMaxBytes = 20

func AllowsOrderName(name string) bool {
	return len([]byte(strings.TrimSpace(name))) <= OrderNameMaxBytes
}

func (l TextLimit) Exceeds(text string) bool {
	return VisibleCharCount(strings.TrimSpace(text)) > l.Maximum
}

func (l TextLimit) Validate(text string) error {
	if l.Exceeds(text) {
		return Errf("%s不能超过 %d 字", l.Label, l.Maximum)
	}
	return nil
}

// VisibleCharCount approximates Swift extended grapheme cluster count (handles ZWJ emoji, variation selectors, combining marks).
func VisibleCharCount(s string) int {
	runes := []rune(s)
	count := 0
	for i := 0; i < len(runes); i++ {
		r := runes[i]
		if r == '\u200D' {
			// ZWJ joins next rune to previous cluster
			if i+1 < len(runes) {
				i++
			}
			continue
		}
		if r == '\uFE0F' || r == '\uFE0E' || unicode.Is(unicode.Mn, r) || (r >= 0x1F3FB && r <= 0x1F3FF) {
			continue
		}
		count++
	}
	return count
}

// Date & numeric helpers

func NewID() string {
	return strings.ToUpper(uuid.NewString())
}

func DaysLeft(target, now time.Time) int {
	loc := now.Location()
	t := target.In(loc)
	n := now.In(loc)
	startNow := time.Date(n.Year(), n.Month(), n.Day(), 0, 0, 0, 0, loc)
	startTarget := time.Date(t.Year(), t.Month(), t.Day(), 0, 0, 0, 0, loc)
	return int(math.Round(startTarget.Sub(startNow).Hours() / 24))
}

var groupedNumberRe = regexp.MustCompile(`^[+-]?[0-9]{1,3}(,[0-9]{3})+(\.[0-9]+)?$`)

func ParseQty(text string) (float64, bool) {
	input := strings.TrimSpace(text)
	if input == "" {
		return 0, false
	}
	if strings.Contains(input, ",") && !groupedNumberRe.MatchString(input) {
		return 0, false
	}
	clean := strings.ReplaceAll(input, ",", "")
	v, err := strconv.ParseFloat(clean, 64)
	if err != nil || !isFinite(v) {
		return 0, false
	}
	return v, true
}

func isFinite(v float64) bool {
	return !math.IsNaN(v) && !math.IsInf(v, 0)
}

// DecodeBackupJSON decodes both standard ISO-8601 Snapshot JSON and legacy Swift Apple-Reference-Date JSON backups.
func DecodeBackupJSON(raw []byte) (Snapshot, error) {
	var tree map[string]any
	dec := json.NewDecoder(bytes.NewReader(raw))
	dec.UseNumber()
	if err := dec.Decode(&tree); err != nil {
		return Snapshot{}, Err("备份文件 JSON 格式无效。")
	}
	normalizeSwiftBackupTree(tree)
	normalized, err := json.Marshal(tree)
	if err != nil {
		return Snapshot{}, Err("备份文件解析失败。")
	}
	var snap Snapshot
	if err := json.Unmarshal(normalized, &snap); err != nil {
		return Snapshot{}, Errf("备份文件结构无效：%v", err)
	}
	// Default archiveDays to 7 and kind to sample if absent in older backups (matches Swift Board init(from:))
	if rawBoards, ok := tree["boards"].([]any); ok {
		for i, rb := range rawBoards {
			if m, ok := rb.(map[string]any); ok && i < len(snap.Boards) {
				if _, has := m["archiveDays"]; !has {
					snap.Boards[i].ArchiveDays = 7
				}
				if _, has := m["kind"]; !has {
					snap.Boards[i].Kind = BoardKindSample
				}
			}
		}
	}
	snap.EnsureSlices()
	return snap, nil
}

const appleReferenceEpochUnix = 978307200.0

var dateFieldNames = map[string]bool{
	"created": true, "updated": true, "due": true,
	"completedAt": true, "restoredAt": true,
	"loggedAt": true, "shippedAt": true,
}

func normalizeSwiftBackupTree(v any) {
	switch node := v.(type) {
	case map[string]any:
		// Merge legacy linkedSampleCardIDs into linkedCardIDs
		if oldRaw, ok := node["linkedSampleCardIDs"].([]any); ok {
			seen := make(map[string]struct{})
			merged := make([]any, 0)
			if curRaw, ok := node["linkedCardIDs"].([]any); ok {
				for _, item := range curRaw {
					if s, ok := item.(string); ok {
						if _, dup := seen[s]; !dup {
							seen[s] = struct{}{}
							merged = append(merged, s)
						}
					}
				}
			}
			for _, item := range oldRaw {
				if s, ok := item.(string); ok {
					if _, dup := seen[s]; !dup {
						seen[s] = struct{}{}
						merged = append(merged, s)
					}
				}
			}
			node["linkedCardIDs"] = merged
		}
		for k, val := range node {
			if dateFieldNames[k] {
				if num, ok := val.(json.Number); ok {
					if f, err := num.Float64(); err == nil {
						unixSec := f + appleReferenceEpochUnix
						sec, frac := math.Modf(unixSec)
						t := time.Unix(int64(sec), int64(frac*1e9)).UTC()
						node[k] = t.Format(time.RFC3339Nano)
						continue
					}
				}
			}
			if k == "bookmark" {
				if str, ok := val.(string); ok {
					if _, err := base64.StdEncoding.DecodeString(str); err != nil {
						node[k] = base64.StdEncoding.EncodeToString([]byte(str))
					}
				}
			}
			normalizeSwiftBackupTree(val)
		}
	case []any:
		for _, item := range node {
			normalizeSwiftBackupTree(item)
		}
	}
}

// SortStringsCI sorts strings case-insensitively with stable tie-breaking.
func SortStringsCI(items []string) {
	sort.Slice(items, func(i, j int) bool {
		li, lj := strings.ToLower(items[i]), strings.ToLower(items[j])
		if li != lj {
			return li < lj
		}
		return items[i] < items[j]
	})
}
