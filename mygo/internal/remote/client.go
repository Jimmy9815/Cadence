package remote

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"strings"
	"time"

	"cadence/internal/domain"
	"cadence/internal/importer"
	"cadence/internal/prefs"
	"cadence/internal/service"
	"cadence/internal/store"
)

const defaultHTTPTimeout = 15 * time.Second
const aiHTTPTimeout = 120 * time.Second

// HealthStatus represents the payload of GET /api/v1/health.
type HealthStatus struct {
	OK           bool   `json:"ok"`
	Mode         string `json:"mode"`
	AuthRequired bool   `json:"authRequired"`
}

// Client is a typed HTTP client for cadence-server shared by Desktop, CLI, and MCP.
type Client struct {
	baseURL    string
	token      string
	httpClient *http.Client
	aiClient   *http.Client
}

// NormalizeBaseURL validates and normalizes a server base URL.
func NormalizeBaseURL(raw string) (string, error) {
	clean := strings.TrimRight(strings.TrimSpace(raw), "/")
	if clean == "" {
		return "", domain.Err("服务端地址不能为空")
	}
	u, err := url.Parse(clean)
	if err != nil || u.Host == "" {
		return "", domain.Err("服务端地址格式无效，请以 http:// 或 https:// 开头")
	}
	if u.Scheme != "http" && u.Scheme != "https" {
		return "", domain.Err("服务端地址仅支持 http:// 或 https:// 协议")
	}
	return clean, nil
}

// New creates a new remote Cadence API client.
func New(baseURL, token string) (*Client, error) {
	norm, err := NormalizeBaseURL(baseURL)
	if err != nil {
		return nil, err
	}
	return &Client{
		baseURL:    norm,
		token:      strings.TrimSpace(token),
		httpClient: &http.Client{Timeout: defaultHTTPTimeout},
		aiClient:   &http.Client{Timeout: aiHTTPTimeout},
	}, nil
}

func (c *Client) BaseURL() string { return c.baseURL }
func (c *Client) Token() string   { return c.token }

func (c *Client) doJSON(ctx context.Context, client *http.Client, method, path string, reqBody any, out any) error {
	if ctx == nil {
		ctx = context.Background()
	}
	var bodyReader io.Reader
	if reqBody != nil {
		raw, err := json.Marshal(reqBody)
		if err != nil {
			return domain.Errf("请求编码失败：%v", err)
		}
		bodyReader = bytes.NewReader(raw)
	}
	req, err := http.NewRequestWithContext(ctx, method, c.baseURL+path, bodyReader)
	if err != nil {
		return domain.Errf("构造请求失败：%v", err)
	}
	if reqBody != nil {
		req.Header.Set("Content-Type", "application/json")
	}
	if c.token != "" {
		req.Header.Set("Authorization", "Bearer "+c.token)
	}
	resp, err := client.Do(req)
	if err != nil {
		if errors.Is(err, context.Canceled) {
			return err
		}
		return domain.Errf("无法连接服务端（%s）：%v", c.baseURL, err)
	}
	defer resp.Body.Close()

	raw, err := io.ReadAll(io.LimitReader(resp.Body, 64<<20))
	if err != nil {
		return domain.Errf("读取服务端响应失败：%v", err)
	}
	if resp.StatusCode < 200 || resp.StatusCode >= 300 {
		var errObj struct {
			Error string `json:"error"`
		}
		if json.Unmarshal(raw, &errObj) == nil && strings.TrimSpace(errObj.Error) != "" {
			return domain.Err(strings.TrimSpace(errObj.Error))
		}
		if resp.StatusCode == http.StatusUnauthorized {
			return domain.Err("未授权：请配置正确的访问令牌")
		}
		msg := strings.TrimSpace(string(raw))
		if msg == "" {
			msg = fmt.Sprintf("服务端返回错误 (%d)", resp.StatusCode)
		}
		return domain.Err(msg)
	}
	if out == nil || len(bytes.TrimSpace(raw)) == 0 {
		return nil
	}
	if err := json.Unmarshal(raw, out); err != nil {
		return domain.Errf("解析服务端响应失败：%v", err)
	}
	return nil
}

func (c *Client) Health(ctx context.Context) (HealthStatus, error) {
	var out HealthStatus
	err := c.doJSON(ctx, c.httpClient, http.MethodGet, "/api/v1/health", nil, &out)
	return out, err
}

func (c *Client) DataVersion(ctx context.Context) (int, error) {
	var out struct {
		DataVersion int `json:"dataVersion"`
	}
	err := c.doJSON(ctx, c.httpClient, http.MethodGet, "/api/v1/version", nil, &out)
	return out.DataVersion, err
}

func (c *Client) Snapshot(ctx context.Context) (domain.Snapshot, error) {
	var out service.SnapshotResponse
	if err := c.doJSON(ctx, c.httpClient, http.MethodGet, "/api/v1/snapshot", nil, &out); err != nil {
		return domain.Snapshot{}, err
	}
	return out.Snapshot, nil
}

func (c *Client) ApplyCardDraft(ctx context.Context, card domain.Card, isNew, deleting bool) (domain.Snapshot, error) {
	var out domain.Snapshot
	err := c.doJSON(ctx, c.httpClient, http.MethodPost, "/api/v1/cards/draft", service.SaveCardRequest{
		Card:     card,
		IsNew:    isNew,
		Deleting: deleting,
	}, &out)
	return out, err
}

func (c *Client) QuickCreateCard(ctx context.Context, boardID, stageID, title string) (domain.Snapshot, error) {
	var out domain.Snapshot
	err := c.doJSON(ctx, c.httpClient, http.MethodPost, "/api/v1/cards/quick-create", map[string]string{
		"boardID": boardID,
		"stageID": stageID,
		"title":   title,
	}, &out)
	return out, err
}

func (c *Client) SaveOrder(ctx context.Context, order domain.ProductionOrder, isNew, generate bool) (domain.Snapshot, error) {
	var out domain.Snapshot
	err := c.doJSON(ctx, c.httpClient, http.MethodPost, "/api/v1/orders/save", service.SaveOrderRequest{
		Order:    order,
		IsNew:    isNew,
		Generate: generate,
	}, &out)
	return out, err
}

func (c *Client) SaveOrderItem(ctx context.Context, item domain.OrderItem, order domain.ProductionOrder, deleting bool) (domain.Snapshot, error) {
	var out domain.Snapshot
	err := c.doJSON(ctx, c.httpClient, http.MethodPost, "/api/v1/orders/item", service.SaveOrderItemRequest{
		Item:     item,
		Order:    order,
		Deleting: deleting,
	}, &out)
	return out, err
}

func (c *Client) Produce(ctx context.Context, orderID string, values map[string]float64) (domain.Snapshot, error) {
	var out domain.Snapshot
	err := c.doJSON(ctx, c.httpClient, http.MethodPost, "/api/v1/orders/produce", service.ProduceRequest{
		OrderID:    orderID,
		Quantities: values,
	}, &out)
	return out, err
}

func (c *Client) UndoProduction(ctx context.Context, logID string) (domain.Snapshot, error) {
	var out domain.Snapshot
	err := c.doJSON(ctx, c.httpClient, http.MethodPost, "/api/v1/orders/undo-produce", map[string]string{
		"logID": logID,
	}, &out)
	return out, err
}

func (c *Client) ImportShipments(ctx context.Context, batch domain.ShipmentBatch, lines []store.ShipmentLineInput, orders []domain.ProductionOrder, autoProduce bool) (domain.Snapshot, error) {
	var out domain.Snapshot
	err := c.doJSON(ctx, c.httpClient, http.MethodPost, "/api/v1/orders/import-shipments", service.ImportShipmentsRequest{
		Batch:       batch,
		Allocations: lines,
		Orders:      orders,
		AutoProduce: autoProduce,
	}, &out)
	return out, err
}

func (c *Client) ShipStock(ctx context.Context, order domain.ProductionOrder, itemID string) (domain.Snapshot, error) {
	var out domain.Snapshot
	err := c.doJSON(ctx, c.httpClient, http.MethodPost, "/api/v1/orders/ship-stock", service.ShipStockRequest{
		Order:  order,
		ItemID: itemID,
	}, &out)
	return out, err
}

func (c *Client) UndoShipment(ctx context.Context, batchID string, order domain.ProductionOrder) (domain.Snapshot, error) {
	var out domain.Snapshot
	err := c.doJSON(ctx, c.httpClient, http.MethodPost, "/api/v1/orders/undo-ship", service.UndoShipmentRequest{
		BatchID: batchID,
		Order:   order,
	}, &out)
	return out, err
}

func (c *Client) LinkCard(ctx context.Context, cardID, orderID string, remove bool) (domain.Snapshot, error) {
	var out domain.Snapshot
	err := c.doJSON(ctx, c.httpClient, http.MethodPost, "/api/v1/orders/link-card", service.LinkCardRequest{
		CardID:  cardID,
		OrderID: orderID,
		Remove:  remove,
	}, &out)
	return out, err
}

func (c *Client) GenerateCard(ctx context.Context, order domain.ProductionOrder) (domain.Snapshot, error) {
	var out domain.Snapshot
	err := c.doJSON(ctx, c.httpClient, http.MethodPost, "/api/v1/orders/generate-card", order, &out)
	return out, err
}

func (c *Client) CompleteLinkedCards(ctx context.Context, orderID string) (service.CompleteLinkedCardsResponse, error) {
	var out service.CompleteLinkedCardsResponse
	err := c.doJSON(ctx, c.httpClient, http.MethodPost, "/api/v1/orders/complete-linked-cards", map[string]string{
		"orderID": orderID,
	}, &out)
	return out, err
}

func (c *Client) GetPreferences(ctx context.Context) (prefs.Preferences, error) {
	var out prefs.Preferences
	err := c.doJSON(ctx, c.httpClient, http.MethodGet, "/api/v1/preferences", nil, &out)
	return out, err
}

func (c *Client) AIParseOrderText(ctx context.Context, req service.AIParseOrderTextRequest) (importer.PreviewResult, error) {
	var out importer.PreviewResult
	err := c.doJSON(ctx, c.aiClient, http.MethodPost, "/api/v1/ai/parse-order-text", req, &out)
	return out, err
}

func (c *Client) AIParseShipmentText(ctx context.Context, req service.AIParseShipmentTextRequest) (service.AIParseShipmentTextResponse, error) {
	var out service.AIParseShipmentTextResponse
	err := c.doJSON(ctx, c.aiClient, http.MethodPost, "/api/v1/ai/parse-shipment-text", req, &out)
	return out, err
}

func (c *Client) CommitImportedOrders(ctx context.Context, req service.CommitImportedOrdersRequest) (service.CommitImportedOrdersResponse, error) {
	var out service.CommitImportedOrdersResponse
	err := c.doJSON(ctx, c.httpClient, http.MethodPost, "/api/v1/import/commit-orders", req, &out)
	return out, err
}
