package api

import (
	"context"
	"crypto/subtle"
	"encoding/json"
	"errors"
	"fmt"
	"io/fs"
	"net"
	"net/http"
	"net/url"
	"strings"
	"sync"
	"time"

	"cadence/internal/domain"
	"cadence/internal/importer"
	"cadence/internal/prefs"
	"cadence/internal/service"
)

const maxJSONBodyBytes = 32 << 20 // 32 MiB

type ServerOptions struct {
	Token          string
	AllowedOrigins []string
}

// Server exposes CadenceService over HTTP JSON + Server-Sent Events (/api/v1/events),
// plus optional embedded/static frontend assets so Cadence works seamlessly as a web app or online sync backend.
type Server struct {
	svc            *service.CadenceService
	staticFS       fs.FS
	token          string
	allowedOrigins []string
	mu             sync.Mutex
	sseClients     map[chan struct{}]struct{}
	mux            *http.ServeMux
}

func NewServer(svc *service.CadenceService, staticFS fs.FS) *Server {
	return NewServerWithOptions(svc, staticFS, ServerOptions{})
}

func NewServerWithOptions(svc *service.CadenceService, staticFS fs.FS, opts ServerOptions) *Server {
	origins := make([]string, 0, len(opts.AllowedOrigins))
	for _, o := range opts.AllowedOrigins {
		if trimmed := strings.TrimRight(strings.TrimSpace(o), "/"); trimmed != "" {
			origins = append(origins, trimmed)
		}
	}
	s := &Server{
		svc:            svc,
		staticFS:       staticFS,
		token:          strings.TrimSpace(opts.Token),
		allowedOrigins: origins,
		sseClients:     map[chan struct{}]struct{}{},
		mux:            http.NewServeMux(),
	}
	service.OnChange(svc, s.BroadcastChange)
	s.registerRoutes()
	return s
}

// ParseOrigins parses a comma-separated list of CORS origins.
func ParseOrigins(raw string) []string {
	if strings.TrimSpace(raw) == "" {
		return nil
	}
	parts := strings.Split(raw, ",")
	out := make([]string, 0, len(parts))
	for _, p := range parts {
		if t := strings.TrimRight(strings.TrimSpace(p), "/"); t != "" {
			out = append(out, t)
		}
	}
	return out
}

// IsLoopbackListenAddr reports whether addr binds solely to a loopback interface.
func IsLoopbackListenAddr(addr string) bool {
	host, _, err := net.SplitHostPort(strings.TrimSpace(addr))
	if err != nil {
		host = strings.TrimSpace(addr)
	}
	return isLoopbackHost(host)
}

func isLoopbackHost(hostport string) bool {
	host := strings.TrimSpace(hostport)
	if h, _, err := net.SplitHostPort(host); err == nil {
		host = h
	}
	host = strings.Trim(host, "[]")
	if strings.EqualFold(host, "localhost") {
		return true
	}
	ip := net.ParseIP(host)
	return ip != nil && ip.IsLoopback()
}

func isLoopbackOrigin(origin string) bool {
	u, err := url.Parse(origin)
	if err != nil || (u.Scheme != "http" && u.Scheme != "https") {
		return false
	}
	return isLoopbackHost(u.Host)
}

func originMatchesHost(origin, reqHost string) bool {
	u, err := url.Parse(origin)
	if err != nil || u.Host == "" {
		return false
	}
	return strings.EqualFold(u.Host, reqHost)
}

func (s *Server) isOriginAllowed(origin, reqHost string) bool {
	if origin == "" {
		return true
	}
	if originMatchesHost(origin, reqHost) {
		return true
	}
	if isLoopbackOrigin(origin) && isLoopbackHost(reqHost) {
		return true
	}
	norm := strings.TrimRight(origin, "/")
	for _, allowed := range s.allowedOrigins {
		if allowed == "*" || strings.EqualFold(allowed, norm) {
			return true
		}
	}
	// When Bearer token auth is enforced, allow browser/desktop cross-origin preflight & requests
	// since unauthenticated callers are still rejected with 401.
	return s.token != ""
}

func (s *Server) isAuthorized(r *http.Request) bool {
	if s.token == "" {
		return true
	}
	got := ""
	auth := strings.TrimSpace(r.Header.Get("Authorization"))
	if len(auth) > 7 && strings.EqualFold(auth[:7], "Bearer ") {
		got = strings.TrimSpace(auth[7:])
	} else if r.Method == http.MethodGet && r.URL.Path == "/api/v1/events" {
		// Browser EventSource cannot set custom Authorization headers.
		got = strings.TrimSpace(r.URL.Query().Get("token"))
	}
	if got == "" {
		return false
	}
	return subtle.ConstantTimeCompare([]byte(got), []byte(s.token)) == 1
}

// StartExternalWatcher polls SQLite data_version so writes from CLI or another process push SSE updates.
func (s *Server) StartExternalWatcher(ctx context.Context) {
	go func() {
		lastVer, _ := s.svc.DB.DataVersion()
		lastDay := time.Now().Format("2006-01-02")
		ticker := time.NewTicker(time.Second)
		defer ticker.Stop()
		for {
			select {
			case <-ctx.Done():
				return
			case <-ticker.C:
				ver, err := s.svc.DB.DataVersion()
				day := time.Now().Format("2006-01-02")
				if err == nil && (ver != lastVer || day != lastDay) {
					lastVer = ver
					lastDay = day
					s.BroadcastChange()
				}
			}
		}
	}()
}

// ListenAndServe runs the HTTP server with safe timeouts and graceful shutdown on ctx cancellation.
func ListenAndServe(ctx context.Context, addr string, handler http.Handler) error {
	httpSrv := &http.Server{
		Addr:              addr,
		Handler:           handler,
		ReadHeaderTimeout: 10 * time.Second,
		IdleTimeout:       120 * time.Second,
	}
	errCh := make(chan error, 1)
	go func() {
		errCh <- httpSrv.ListenAndServe()
	}()
	select {
	case err := <-errCh:
		if errors.Is(err, http.ErrServerClosed) {
			return nil
		}
		return err
	case <-ctx.Done():
		shutCtx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
		defer cancel()
		_ = httpSrv.Shutdown(shutCtx)
		return nil
	}
}

func (s *Server) BroadcastChange() {
	s.mu.Lock()
	defer s.mu.Unlock()
	for ch := range s.sseClients {
		select {
		case ch <- struct{}{}:
		default:
		}
	}
}

func (s *Server) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	origin := strings.TrimSpace(r.Header.Get("Origin"))
	allowed := s.isOriginAllowed(origin, r.Host)
	if origin != "" {
		if !allowed && strings.HasPrefix(r.URL.Path, "/api/") {
			writeJSON(w, http.StatusForbidden, map[string]string{"error": "禁止跨站访问"})
			return
		}
		if allowed {
			w.Header().Set("Access-Control-Allow-Origin", origin)
			w.Header().Add("Vary", "Origin")
			w.Header().Set("Access-Control-Allow-Headers", "Content-Type, Authorization")
			w.Header().Set("Access-Control-Allow-Methods", "GET, POST, PUT, PATCH, DELETE, OPTIONS")
		}
	}
	if r.Method == http.MethodOptions {
		w.WriteHeader(http.StatusNoContent)
		return
	}
	if strings.HasPrefix(r.URL.Path, "/api/") && r.URL.Path != "/api/v1/health" && !s.isAuthorized(r) {
		writeJSON(w, http.StatusUnauthorized, map[string]string{"error": "未授权：请配置正确的访问令牌"})
		return
	}
	s.mux.ServeHTTP(w, r)
}

func (s *Server) registerRoutes() {
	m := s.mux

	m.HandleFunc("GET /api/v1/health", func(w http.ResponseWriter, r *http.Request) {
		writeJSON(w, http.StatusOK, map[string]any{"ok": true, "mode": "http", "authRequired": s.token != ""})
	})
	m.HandleFunc("GET /api/v1/events", s.handleSSE)

	// Snapshot
	m.HandleFunc("GET /api/v1/snapshot", func(w http.ResponseWriter, r *http.Request) {
		res, err := s.svc.GetSnapshot()
		respond(w, res, err)
	})
	m.HandleFunc("GET /api/v1/version", func(w http.ResponseWriter, r *http.Request) {
		v, err := s.svc.GetDataVersion()
		respond(w, map[string]int{"dataVersion": v}, err)
	})

	// Boards & Stages
	m.HandleFunc("POST /api/v1/boards", func(w http.ResponseWriter, r *http.Request) {
		var req service.CreateBoardRequest
		if !decodeJSON(w, r, &req) {
			return
		}
		res, err := s.svc.CreateBoard(req)
		respond(w, res, err)
	})
	m.HandleFunc("POST /api/v1/boards/rename", func(w http.ResponseWriter, r *http.Request) {
		var req struct {
			BoardID string `json:"boardID"`
			Name    string `json:"name"`
		}
		if !decodeJSON(w, r, &req) {
			return
		}
		res, err := s.svc.RenameBoard(req.BoardID, req.Name)
		respond(w, res, err)
	})
	m.HandleFunc("POST /api/v1/boards/default", func(w http.ResponseWriter, r *http.Request) {
		var req struct {
			BoardID string `json:"boardID"`
		}
		if !decodeJSON(w, r, &req) {
			return
		}
		res, err := s.svc.SetDefaultBoard(req.BoardID)
		respond(w, res, err)
	})
	m.HandleFunc("POST /api/v1/boards/remove", func(w http.ResponseWriter, r *http.Request) {
		var req struct {
			BoardID string `json:"boardID"`
		}
		if !decodeJSON(w, r, &req) {
			return
		}
		res, err := s.svc.RemoveBoard(req.BoardID)
		respond(w, res, err)
	})
	m.HandleFunc("POST /api/v1/boards/archive-days", func(w http.ResponseWriter, r *http.Request) {
		var req struct {
			BoardID string `json:"boardID"`
			Days    int    `json:"days"`
		}
		if !decodeJSON(w, r, &req) {
			return
		}
		res, err := s.svc.SetArchiveDays(req.BoardID, req.Days)
		respond(w, res, err)
	})
	m.HandleFunc("POST /api/v1/stages/save", func(w http.ResponseWriter, r *http.Request) {
		var st domain.Stage
		if !decodeJSON(w, r, &st) {
			return
		}
		res, err := s.svc.SaveStage(st)
		respond(w, res, err)
	})
	m.HandleFunc("POST /api/v1/stages/remove", func(w http.ResponseWriter, r *http.Request) {
		var st domain.Stage
		if !decodeJSON(w, r, &st) {
			return
		}
		res, err := s.svc.RemoveStage(st)
		respond(w, res, err)
	})

	// Cards
	m.HandleFunc("POST /api/v1/cards/draft", func(w http.ResponseWriter, r *http.Request) {
		var req service.SaveCardRequest
		if !decodeJSON(w, r, &req) {
			return
		}
		res, err := s.svc.ApplyCardDraft(req)
		respond(w, res, err)
	})
	m.HandleFunc("POST /api/v1/cards/quick-create", func(w http.ResponseWriter, r *http.Request) {
		var req struct {
			BoardID string `json:"boardID"`
			StageID string `json:"stageID"`
			Title   string `json:"title"`
		}
		if !decodeJSON(w, r, &req) {
			return
		}
		res, err := s.svc.QuickCreateCard(req.BoardID, req.StageID, req.Title)
		respond(w, res, err)
	})
	m.HandleFunc("POST /api/v1/cards/quick-update", func(w http.ResponseWriter, r *http.Request) {
		var req service.MoveCardRequest
		if !decodeJSON(w, r, &req) {
			return
		}
		res, err := s.svc.UpdateCardQuick(req)
		respond(w, res, err)
	})

	// Library
	m.HandleFunc("POST /api/v1/library/remove-client", func(w http.ResponseWriter, r *http.Request) {
		var req struct{ Name string `json:"name"` }
		if !decodeJSON(w, r, &req) {
			return
		}
		res, err := s.svc.RemoveClient(req.Name)
		respond(w, res, err)
	})
	m.HandleFunc("POST /api/v1/library/remove-brand", func(w http.ResponseWriter, r *http.Request) {
		var req struct{ Name string `json:"name"` }
		if !decodeJSON(w, r, &req) {
			return
		}
		res, err := s.svc.RemoveBrand(req.Name)
		respond(w, res, err)
	})
	m.HandleFunc("POST /api/v1/library/remove-tag", func(w http.ResponseWriter, r *http.Request) {
		var req struct{ Name string `json:"name"` }
		if !decodeJSON(w, r, &req) {
			return
		}
		res, err := s.svc.RemoveTag(req.Name)
		respond(w, res, err)
	})

	// Production Orders
	m.HandleFunc("POST /api/v1/orders/save", func(w http.ResponseWriter, r *http.Request) {
		var req service.SaveOrderRequest
		if !decodeJSON(w, r, &req) {
			return
		}
		res, err := s.svc.SaveOrder(req)
		respond(w, res, err)
	})
	m.HandleFunc("POST /api/v1/orders/delete", func(w http.ResponseWriter, r *http.Request) {
		var order domain.ProductionOrder
		if !decodeJSON(w, r, &order) {
			return
		}
		res, err := s.svc.DeleteOrder(order)
		respond(w, res, err)
	})
	m.HandleFunc("POST /api/v1/orders/item", func(w http.ResponseWriter, r *http.Request) {
		var req service.SaveOrderItemRequest
		if !decodeJSON(w, r, &req) {
			return
		}
		res, err := s.svc.SaveOrderItem(req)
		respond(w, res, err)
	})
	m.HandleFunc("POST /api/v1/orders/produce", func(w http.ResponseWriter, r *http.Request) {
		var req service.ProduceRequest
		if !decodeJSON(w, r, &req) {
			return
		}
		res, err := s.svc.Produce(req)
		respond(w, res, err)
	})
	m.HandleFunc("POST /api/v1/orders/produce-batch", func(w http.ResponseWriter, r *http.Request) {
		var req service.ProduceBatchRequest
		if !decodeJSON(w, r, &req) {
			return
		}
		res, err := s.svc.ProduceBatch(req)
		respond(w, res, err)
	})
	m.HandleFunc("POST /api/v1/orders/undo-produce", func(w http.ResponseWriter, r *http.Request) {
		var req struct{ LogID string `json:"logID"` }
		if !decodeJSON(w, r, &req) {
			return
		}
		res, err := s.svc.UndoProduction(req.LogID)
		respond(w, res, err)
	})
	m.HandleFunc("POST /api/v1/orders/ship-stock", func(w http.ResponseWriter, r *http.Request) {
		var req service.ShipStockRequest
		if !decodeJSON(w, r, &req) {
			return
		}
		res, err := s.svc.ShipStock(req)
		respond(w, res, err)
	})
	m.HandleFunc("POST /api/v1/orders/undo-ship", func(w http.ResponseWriter, r *http.Request) {
		var req service.UndoShipmentRequest
		if !decodeJSON(w, r, &req) {
			return
		}
		res, err := s.svc.UndoShipment(req)
		respond(w, res, err)
	})
	m.HandleFunc("POST /api/v1/orders/import-shipments", func(w http.ResponseWriter, r *http.Request) {
		var req service.ImportShipmentsRequest
		if !decodeJSON(w, r, &req) {
			return
		}
		res, err := s.svc.ImportShipments(req)
		respond(w, res, err)
	})
	m.HandleFunc("POST /api/v1/orders/link-card", func(w http.ResponseWriter, r *http.Request) {
		var req service.LinkCardRequest
		if !decodeJSON(w, r, &req) {
			return
		}
		res, err := s.svc.LinkCard(req)
		respond(w, res, err)
	})
	m.HandleFunc("POST /api/v1/orders/generate-card", func(w http.ResponseWriter, r *http.Request) {
		var order domain.ProductionOrder
		if !decodeJSON(w, r, &order) {
			return
		}
		res, err := s.svc.GenerateCard(order)
		respond(w, res, err)
	})
	m.HandleFunc("POST /api/v1/orders/complete-linked-cards", func(w http.ResponseWriter, r *http.Request) {
		var req struct{ OrderID string `json:"orderID"` }
		if !decodeJSON(w, r, &req) {
			return
		}
		res, err := s.svc.CompleteLinkedCards(req.OrderID)
		respond(w, res, err)
	})

	// Import & AI
	m.HandleFunc("POST /api/v1/import/parse-file", func(w http.ResponseWriter, r *http.Request) {
		var req struct {
			FileName      string `json:"fileName"`
			ContentBase64 string `json:"contentBase64"`
		}
		if !decodeJSON(w, r, &req) {
			return
		}
		res, err := s.svc.ParseUploadedFile(req.FileName, req.ContentBase64)
		respond(w, res, err)
	})
	m.HandleFunc("POST /api/v1/import/detect-mapping", func(w http.ResponseWriter, r *http.Request) {
		var req service.DetectMappingRequest
		if !decodeJSON(w, r, &req) {
			return
		}
		res, err := s.svc.DetectMapping(req)
		respond(w, res, err)
	})
	m.HandleFunc("POST /api/v1/import/preview-local", func(w http.ResponseWriter, r *http.Request) {
		var req service.PreviewLocalOrdersRequest
		if !decodeJSON(w, r, &req) {
			return
		}
		writeJSON(w, http.StatusOK, s.svc.PreviewLocalOrders(req))
	})
	m.HandleFunc("POST /api/v1/import/commit-orders", func(w http.ResponseWriter, r *http.Request) {
		var req service.CommitImportedOrdersRequest
		if !decodeJSON(w, r, &req) {
			return
		}
		res, err := s.svc.CommitImportedOrders(req)
		respond(w, res, err)
	})
	m.HandleFunc("POST /api/v1/ai/parse-order-text", func(w http.ResponseWriter, r *http.Request) {
		var req service.AIParseOrderTextRequest
		if !decodeJSON(w, r, &req) {
			return
		}
		res, err := s.svc.AIParseOrderText(r.Context(), req)
		respond(w, res, err)
	})
	m.HandleFunc("POST /api/v1/ai/parse-order-sheets", func(w http.ResponseWriter, r *http.Request) {
		var req service.AIParseOrderSheetsRequest
		if !decodeJSON(w, r, &req) {
			return
		}
		res, err := s.svc.AIParseOrderSheets(r.Context(), req)
		respond(w, res, err)
	})
	m.HandleFunc("POST /api/v1/ai/retry-order-batch", func(w http.ResponseWriter, r *http.Request) {
		var req importer.OrderParseBatch
		if !decodeJSON(w, r, &req) {
			return
		}
		res, err := s.svc.AIRetryOrderBatch(r.Context(), req)
		respond(w, res, err)
	})
	m.HandleFunc("POST /api/v1/ai/parse-shipment-text", func(w http.ResponseWriter, r *http.Request) {
		var req service.AIParseShipmentTextRequest
		if !decodeJSON(w, r, &req) {
			return
		}
		res, err := s.svc.AIParseShipmentText(r.Context(), req)
		respond(w, res, err)
	})
	m.HandleFunc("POST /api/v1/ai/parse-shipment-sheets", func(w http.ResponseWriter, r *http.Request) {
		var req service.AIParseShipmentSheetsRequest
		if !decodeJSON(w, r, &req) {
			return
		}
		res, err := s.svc.AIParseShipmentSheets(r.Context(), req)
		respond(w, res, err)
	})
	m.HandleFunc("POST /api/v1/ai/retry-shipment-batch", func(w http.ResponseWriter, r *http.Request) {
		var req importer.ShipmentParseBatch
		if !decodeJSON(w, r, &req) {
			return
		}
		res, err := s.svc.AIRetryShipmentBatch(r.Context(), req)
		respond(w, res, err)
	})
	m.HandleFunc("POST /api/v1/ai/extract-image-text", func(w http.ResponseWriter, r *http.Request) {
		var req service.ExtractImageTextRequest
		if !decodeJSON(w, r, &req) {
			return
		}
		res, err := s.svc.ExtractImageText(r.Context(), req)
		respond(w, res, err)
	})
	m.HandleFunc("POST /api/v1/ai/parse-production-text", func(w http.ResponseWriter, r *http.Request) {
		var req service.AIParseProductionTextRequest
		if !decodeJSON(w, r, &req) {
			return
		}
		res, err := s.svc.AIParseProductionText(r.Context(), req)
		respond(w, res, err)
	})
	m.HandleFunc("POST /api/v1/ai/parse-card-text", func(w http.ResponseWriter, r *http.Request) {
		var req service.AIParseCardTextRequest
		if !decodeJSON(w, r, &req) {
			return
		}
		res, err := s.svc.AIParseCardText(r.Context(), req)
		respond(w, res, err)
	})
	m.HandleFunc("POST /api/v1/import/check-duplicate-shipment", func(w http.ResponseWriter, r *http.Request) {
		var req struct {
			SourceHash string `json:"sourceHash"`
			PastedText string `json:"pastedText"`
		}
		if !decodeJSON(w, r, &req) {
			return
		}
		msg, err := s.svc.CheckDuplicateShipment(req.SourceHash, req.PastedText)
		respond(w, map[string]string{"warning": msg}, err)
	})
	m.HandleFunc("POST /api/v1/import/text-hash", func(w http.ResponseWriter, r *http.Request) {
		var req struct{ Text string `json:"text"` }
		if !decodeJSON(w, r, &req) {
			return
		}
		writeJSON(w, http.StatusOK, map[string]string{"hash": s.svc.ComputeTextHash(req.Text)})
	})

	// Products Library
	m.HandleFunc("POST /api/v1/products/save", func(w http.ResponseWriter, r *http.Request) {
		var req service.SaveProductRequest
		if !decodeJSON(w, r, &req) {
			return
		}
		res, err := s.svc.SaveProduct(req)
		respond(w, res, err)
	})
	m.HandleFunc("POST /api/v1/products/archive", func(w http.ResponseWriter, r *http.Request) {
		var req struct {
			ProductID string `json:"productID"`
			Archived  bool   `json:"archived"`
		}
		if !decodeJSON(w, r, &req) {
			return
		}
		res, err := s.svc.ArchiveProduct(req.ProductID, req.Archived)
		respond(w, res, err)
	})
	m.HandleFunc("POST /api/v1/products/star", func(w http.ResponseWriter, r *http.Request) {
		var req struct {
			ProductID string `json:"productID"`
			Starred   bool   `json:"starred"`
		}
		if !decodeJSON(w, r, &req) {
			return
		}
		res, err := s.svc.SetProductStarred(req.ProductID, req.Starred)
		respond(w, res, err)
	})
	m.HandleFunc("POST /api/v1/products/batch-update", func(w http.ResponseWriter, r *http.Request) {
		var req service.BatchUpdateProductsRequest
		if !decodeJSON(w, r, &req) {
			return
		}
		res, err := s.svc.BatchUpdateProducts(req)
		respond(w, res, err)
	})
	m.HandleFunc("POST /api/v1/products/delete", func(w http.ResponseWriter, r *http.Request) {
		var req struct{ ProductID string `json:"productID"` }
		if !decodeJSON(w, r, &req) {
			return
		}
		res, err := s.svc.DeleteProduct(req.ProductID)
		respond(w, res, err)
	})
	m.HandleFunc("POST /api/v1/products/variant", func(w http.ResponseWriter, r *http.Request) {
		var req service.SaveProductVariantRequest
		if !decodeJSON(w, r, &req) {
			return
		}
		res, err := s.svc.SaveProductVariant(req)
		respond(w, res, err)
	})
	m.HandleFunc("POST /api/v1/products/variants/reorder", func(w http.ResponseWriter, r *http.Request) {
		var req service.ReorderProductVariantsRequest
		if !decodeJSON(w, r, &req) {
			return
		}
		res, err := s.svc.ReorderProductVariants(req)
		respond(w, res, err)
	})
	m.HandleFunc("POST /api/v1/products/images/upload", func(w http.ResponseWriter, r *http.Request) {
		var req service.UploadProductImageRequest
		if !decodeJSON(w, r, &req) {
			return
		}
		res, err := s.svc.UploadProductImage(req)
		respond(w, res, err)
	})
	m.HandleFunc("POST /api/v1/products/images/update", func(w http.ResponseWriter, r *http.Request) {
		var req service.UpdateProductImageRequest
		if !decodeJSON(w, r, &req) {
			return
		}
		res, err := s.svc.UpdateProductImage(req)
		respond(w, res, err)
	})
	m.HandleFunc("GET /api/v1/products/images/{id}", func(w http.ResponseWriter, r *http.Request) {
		res, err := s.svc.GetProductImage(r.PathValue("id"))
		respond(w, res, err)
	})
	m.HandleFunc("POST /api/v1/products/link-card", func(w http.ResponseWriter, r *http.Request) {
		var req service.LinkProductCardRequest
		if !decodeJSON(w, r, &req) {
			return
		}
		res, err := s.svc.LinkProductCard(req)
		respond(w, res, err)
	})
	m.HandleFunc("POST /api/v1/products/bind-order-item", func(w http.ResponseWriter, r *http.Request) {
		var req service.BindOrderItemProductRequest
		if !decodeJSON(w, r, &req) {
			return
		}
		res, err := s.svc.BindOrderItemProduct(req)
		respond(w, res, err)
	})
	m.HandleFunc("POST /api/v1/products/extract-from-orders", func(w http.ResponseWriter, r *http.Request) {
		res, err := s.svc.ExtractProductsFromOrders()
		respond(w, res, err)
	})
	m.HandleFunc("POST /api/v1/products/merge", func(w http.ResponseWriter, r *http.Request) {
		var req service.MergeProductsRequest
		if !decodeJSON(w, r, &req) {
			return
		}
		res, err := s.svc.MergeProducts(req)
		respond(w, res, err)
	})

	// Backup & Restore
	m.HandleFunc("GET /api/v1/backup/export", func(w http.ResponseWriter, r *http.Request) {
		raw, err := s.svc.ExportBackupJSON()
		respond(w, map[string]string{"rawJSON": raw}, err)
	})
	m.HandleFunc("POST /api/v1/backup/restore", func(w http.ResponseWriter, r *http.Request) {
		var req service.RestoreBackupRequest
		if !decodeJSON(w, r, &req) {
			return
		}
		res, err := s.svc.RestoreBackupJSON(req)
		respond(w, res, err)
	})

	// Preferences & DeepSeek Settings
	m.HandleFunc("GET /api/v1/preferences", func(w http.ResponseWriter, r *http.Request) {
		writeJSON(w, http.StatusOK, s.svc.GetPreferences())
	})
	m.HandleFunc("PUT /api/v1/preferences", func(w http.ResponseWriter, r *http.Request) {
		var p prefs.Preferences
		if !decodeJSON(w, r, &p) {
			return
		}
		saved, err := s.svc.SavePreferences(p)
		respond(w, saved, err)
	})
	m.HandleFunc("GET /api/v1/deepseek/key-status", func(w http.ResponseWriter, r *http.Request) {
		writeJSON(w, http.StatusOK, s.svc.GetDeepSeekKeyStatus())
	})
	m.HandleFunc("POST /api/v1/deepseek/key", func(w http.ResponseWriter, r *http.Request) {
		var req struct{ Key string `json:"key"` }
		if !decodeJSON(w, r, &req) {
			return
		}
		st, err := s.svc.SaveDeepSeekKey(req.Key)
		respond(w, st, err)
	})
	m.HandleFunc("POST /api/v1/deepseek/test", func(w http.ResponseWriter, r *http.Request) {
		err := s.svc.TestDeepSeekConnection(r.Context())
		respond(w, map[string]bool{"ok": true}, err)
	})

	// Static SPA fallback
	if s.staticFS != nil {
		fileServer := http.FileServer(http.FS(s.staticFS))
		m.HandleFunc("/", func(w http.ResponseWriter, r *http.Request) {
			if strings.HasPrefix(r.URL.Path, "/api/") {
				writeJSON(w, http.StatusNotFound, map[string]string{"error": "接口不存在"})
				return
			}
			clean := strings.TrimPrefix(r.URL.Path, "/")
			if clean == "" {
				clean = "index.html"
			}
			if _, err := fs.Stat(s.staticFS, clean); err != nil {
				r2 := r.Clone(r.Context())
				r2.URL.Path = "/"
				fileServer.ServeHTTP(w, r2)
				return
			}
			fileServer.ServeHTTP(w, r)
		})
	}
}

func (s *Server) handleSSE(w http.ResponseWriter, r *http.Request) {
	flusher, ok := w.(http.Flusher)
	if !ok {
		http.Error(w, "streaming unsupported", http.StatusInternalServerError)
		return
	}
	w.Header().Set("Content-Type", "text/event-stream")
	w.Header().Set("Cache-Control", "no-cache")
	w.Header().Set("Connection", "keep-alive")

	ch := make(chan struct{}, 1)
	s.mu.Lock()
	s.sseClients[ch] = struct{}{}
	s.mu.Unlock()
	defer func() {
		s.mu.Lock()
		delete(s.sseClients, ch)
		s.mu.Unlock()
	}()

	fmt.Fprint(w, "event: ready\ndata: ok\n\n")
	flusher.Flush()

	heartbeat := time.NewTicker(25 * time.Second)
	defer heartbeat.Stop()

	for {
		select {
		case <-r.Context().Done():
			return
		case <-ch:
			fmt.Fprint(w, "event: changed\ndata: {}\n\n")
			flusher.Flush()
		case <-heartbeat.C:
			fmt.Fprint(w, ": ping\n\n")
			flusher.Flush()
		}
	}
}

func decodeJSON(w http.ResponseWriter, r *http.Request, dst any) bool {
	r.Body = http.MaxBytesReader(w, r.Body, maxJSONBodyBytes)
	if err := json.NewDecoder(r.Body).Decode(dst); err != nil {
		var maxErr *http.MaxBytesError
		if errors.As(err, &maxErr) {
			writeJSON(w, http.StatusRequestEntityTooLarge, map[string]string{"error": "请求体积超出上限（最大 32 MB）"})
			return false
		}
		writeJSON(w, http.StatusBadRequest, map[string]string{"error": "请求 JSON 无效：" + err.Error()})
		return false
	}
	return true
}

func respond(w http.ResponseWriter, data any, err error) {
	if err != nil {
		writeJSON(w, http.StatusBadRequest, map[string]string{"error": err.Error()})
		return
	}
	writeJSON(w, http.StatusOK, data)
}

func writeJSON(w http.ResponseWriter, status int, data any) {
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(data)
}
