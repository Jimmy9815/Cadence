package importer_test

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"cadence/internal/domain"
	"cadence/internal/importer"
)

func mockAIJSONServer(t *testing.T, replyJSON string) *httptest.Server {
	t.Helper()
	ts := httptest.NewTLSServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		_ = json.NewEncoder(w).Encode(map[string]any{
			"choices": []map[string]any{
				{
					"message":       map[string]any{"content": replyJSON},
					"finish_reason": "stop",
				},
			},
		})
	}))
	t.Cleanup(ts.Close)
	return ts
}

func TestParseProductionTextMatchesItemsAndFallbacks(t *testing.T) {
	o := domain.NewProductionOrder("PO-2026-01")
	o.Client = "精硕"
	it1 := domain.NewOrderItem()
	it1.Model = "FX1 后胸壳"
	it1.Size = "L"
	it1.Ordered = 200
	it1.Unit = "件"
	it2 := domain.NewOrderItem()
	it2.Model = "FA30 护肘"
	it2.Code = "RRO-FA30"
	it2.Ordered = 100
	it2.Unit = "件"
	o.Items = []domain.OrderItem{it1, it2}

	reply, _ := json.Marshal(map[string]any{
		"lines": []map[string]any{
			{"orderID": o.ID, "itemID": it1.ID, "model": "FX1 后胸壳", "spec": "L", "quantity": 80, "unit": "件", "confidence": "high"},
			{"model": "RRO-FA30", "quantity": 45, "confidence": "medium"},
			{"po": "PO-UNKNOWN", "model": "X", "quantity": 10},
		},
		"warnings": []string{},
	})
	ts := mockAIJSONServer(t, string(reply))
	ds := importer.NewDeepSeekService("sk-test", ts.URL, "deepseek-chat")
	ds.Client = ts.Client()

	res, err := ds.ParseProductionText(context.Background(), "今天完成 FX1 L码 80件，FA30 45件", []domain.ProductionOrder{o}, o.ID, "")
	if err != nil {
		t.Fatal(err)
	}
	if len(res.Lines) != 2 {
		t.Fatalf("expected 2 matched production lines (unknown PO filtered), got %+v", res)
	}
	if res.Lines[0].MatchedItemID == nil || *res.Lines[0].MatchedItemID != it1.ID || res.Lines[0].Quantity != 80 {
		t.Fatalf("unexpected first line: %+v", res.Lines[0])
	}
	if res.Lines[1].MatchedItemID == nil || *res.Lines[1].MatchedItemID != it2.ID || res.Lines[1].Quantity != 45 {
		t.Fatalf("expected fallback code match to it2, got %+v", res.Lines[1])
	}
	if len(res.Warnings) == 0 || !strings.Contains(res.Warnings[0], "PO-UNKNOWN") {
		t.Fatalf("expected unknown PO warning, got %+v", res.Warnings)
	}
}

func TestParseCardTextResolvesFieldsAndChecklist(t *testing.T) {
	reply := `{"title":"FX1 黑色样品寄样","client":"精硕","brand":"FX1","priority":"urgent","due":"2027-01-15","tags":["打样","加急"],"notes":"发顺丰到付","items":["核对尺码","贴外箱标签"],"boardKind":"sample"}`
	ts := mockAIJSONServer(t, reply)
	ds := importer.NewDeepSeekService("sk-test", ts.URL, "deepseek-chat")
	ds.Client = ts.Client()

	draft, err := ds.ParseCardText(context.Background(), "精硕急需 FX1 黑色样品，1/15 前发顺丰", "", []string{"精硕"}, []string{"FX1"}, []string{"打样"}, time.Date(2026, 12, 25, 10, 0, 0, 0, time.Local))
	if err != nil {
		t.Fatal(err)
	}
	if draft.Title != "FX1 黑色样品寄样" || draft.Priority != domain.PriorityUrgent || draft.BoardKind != domain.BoardKindSample {
		t.Fatalf("unexpected card draft: %+v", draft)
	}
	if draft.Due == nil || draft.Due.Format("2006-01-02") != "2027-01-15" || len(draft.Items) != 2 {
		t.Fatalf("unexpected due/items: %+v", draft)
	}
}

func TestExtractImageTextViaVisionModelAndValidation(t *testing.T) {
	// Invalid empty image rejected cleanly
	if _, err := importer.ExtractImageText(context.Background(), "empty.png", nil, nil); err == nil {
		t.Fatal("expected error for empty image")
	}

	// Valid PNG header routed to configured vision model
	pngStub := []byte{0x89, 'P', 'N', 'G', '\r', '\n', 0x1a, '\n', 0, 0, 0, 0}
	ts := mockAIJSONServer(t, "PO-888\tFX1 后胸壳\t120\t件")
	ds := importer.NewDeepSeekService("sk-test", ts.URL, "gpt-4o-mini")
	ds.Client = ts.Client()

	ocr, err := importer.ExtractImageText(context.Background(), "sheet.png", pngStub, ds)
	if err != nil {
		t.Fatal(err)
	}
	if !strings.Contains(ocr.Engine, "vision:") || !strings.Contains(ocr.Text, "PO-888") {
		t.Fatalf("unexpected vision OCR result: %+v", ocr)
	}
}
