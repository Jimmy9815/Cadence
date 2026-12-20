package cli_test

import (
	"encoding/json"
	"path/filepath"
	"testing"

	"cadence/internal/cli"
	"cadence/internal/store"
)

func TestCardAndOrderCLILifecycle(t *testing.T) {
	db, err := store.Open(filepath.Join(t.TempDir(), "cli.sqlite"))
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()

	// Boards
	out, err := cli.Execute([]string{"boards"}, db)
	if err != nil {
		t.Fatal(err)
	}
	var boardsResp map[string]any
	if err := json.Unmarshal(out, &boardsResp); err != nil {
		t.Fatal(err)
	}

	// Create card
	out, err = cli.Execute([]string{
		"create", "--title", "样品A", "--client", "李", "--brand", " Kempa ",
		"--priority", "urgent", "--tags", "红，蓝", "--due", "2028-02-29", "--add-item", "验收",
	}, db)
	if err != nil {
		t.Fatal(err)
	}
	var card map[string]any
	_ = json.Unmarshal(out, &card)
	cardID := card["id"].(string)
	if card["due"] != "2028-02-29" || card["brand"] != "Kempa" {
		t.Fatalf("unexpected card output: %+v", card)
	}

	// Production order CLI
	out, err = cli.Execute([]string{"order", "create", "--name", "PO-001", "--client", "甲", "--generate-card"}, db)
	if err != nil {
		t.Fatal(err)
	}
	var order map[string]any
	_ = json.Unmarshal(out, &order)
	orderID := order["id"].(string)

	out, err = cli.Execute([]string{"order", "add-item", orderID, "--model", "FX1", "--ordered", "100", "--unit", "件"}, db)
	if err != nil {
		t.Fatal(err)
	}
	_ = json.Unmarshal(out, &order)
	items := order["items"].([]any)
	itemID := items[0].(map[string]any)["id"].(string)

	if _, err := cli.Execute([]string{"order", "produce", orderID, "--item", itemID, "--qty", "40"}, db); err != nil {
		t.Fatal(err)
	}
	out, err = cli.Execute([]string{"order", "ship", orderID, "--item", itemID, "--qty", "30", "--batch", "SH-001"}, db)
	if err != nil {
		t.Fatal(err)
	}
	_ = json.Unmarshal(out, &order)
	if order["shipped"].(float64) != 30 || order["stock"].(float64) != 10 {
		t.Fatalf("unexpected order metrics: %+v", order)
	}

	// Archive card
	if _, err := cli.Execute([]string{"archive", cardID}, db); err != nil {
		t.Fatal(err)
	}
	out, err = cli.Execute([]string{"list"}, db)
	if err != nil {
		t.Fatal(err)
	}
	var activeCards []any
	_ = json.Unmarshal(out, &activeCards)
	// 1 auto-generated production card remains active
	if len(activeCards) != 1 {
		t.Fatalf("expected 1 active card (generated), got %d", len(activeCards))
	}
}
