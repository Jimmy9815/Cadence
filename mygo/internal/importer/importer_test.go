package importer_test

import (
	"archive/zip"
	"bytes"
	"context"
	"strings"
	"testing"
	"time"

	"cadence/internal/domain"
	"cadence/internal/importer"
	"golang.org/x/text/encoding/simplifiedchinese"
	"golang.org/x/text/transform"
)

func TestCSVEncodingsAndHeaderDetection(t *testing.T) {
	csvText := "\uFEFF客户：甲\r\nSKU,Description,Qty,Notes\r\nA,\"S,蓝\",\"1,200 PCS\",\"a\"\"b\"\r\nTotal,,1200,\r\n"
	sheets, err := importer.ParseBytes("test.csv", []byte(csvText), "")
	if err != nil {
		t.Fatal(err)
	}
	res := importer.PreviewOrders(sheets[0], importer.DetectMapping(sheets[0], nil))
	if len(res.Orders) != 1 || res.Orders[0].Client != "甲" || res.Orders[0].Total() != 1200 {
		t.Fatalf("unexpected CSV preview: %+v", res)
	}
	if res.Orders[0].Items[0].Spec != "S,蓝" || res.Orders[0].Items[0].Notes != `a"b` || res.Orders[0].Items[0].Unit != "PCS" {
		t.Fatalf("unexpected item fields: %+v", res.Orders[0].Items[0])
	}

	// GB18030 CSV with semicolon delimiter
	gbText := "型号;订购数量\nX;800双\n\n合计;800"
	gbBytes, _, err := transform.Bytes(simplifiedchinese.GB18030.NewEncoder(), []byte(gbText))
	if err != nil {
		t.Fatal(err)
	}
	gbSheets, err := importer.ParseBytes("gb.csv", gbBytes, "")
	if err != nil {
		t.Fatal(err)
	}
	gbRes := importer.PreviewOrders(gbSheets[0], importer.DetectMapping(gbSheets[0], nil))
	if gbRes.Orders[0].Total() != 800 || gbRes.Orders[0].Items[0].Unit != "双" {
		t.Fatalf("unexpected GB18030 result: %+v", gbRes.Orders[0])
	}
}

func TestXLSXMergedCellsAndSerialDates(t *testing.T) {
	var buf bytes.Buffer
	zw := zip.NewWriter(&buf)
	addFile := func(name, content string) {
		w, err := zw.Create(name)
		if err != nil {
			t.Fatal(err)
		}
		_, _ = w.Write([]byte(content))
	}
	addFile("xl/workbook.xml", `<workbook xmlns:r="urn:rel"><sheets><sheet name="订单" r:id="r1"/></sheets></workbook>`)
	addFile("xl/_rels/workbook.xml.rels", `<Relationships><Relationship Id="r1" Target="worksheets/sheet1.xml"/></Relationships>`)
	addFile("xl/sharedStrings.xml", `<sst><si><t>型号</t></si><si><r><t>订购</t></r><r><t>数</t></r></si></sst>`)
	addFile("xl/worksheets/sheet1.xml", `<worksheet><sheetData>
		<row r="1"><c r="A1" t="s"><v>0</v></c><c r="B1" t="inlineStr"><is><t>规格</t></is></c>
		<c r="C1" t="s"><v>1</v></c><c r="D1" t="inlineStr"><is><t>交期</t></is></c></row>
		<row r="2"><c r="A2" t="inlineStr"><is><t>ABC</t></is></c><c r="B2"><v>38</v></c>
		<c r="C2"><v>10</v></c><c r="D2"><v>45292</v></c></row>
		<row r="3"><c r="B3"><v>39</v></c><c r="C3"><v>20</v></c></row>
		<row r="4"><c r="A4" t="inlineStr"><is><t>总计</t></is></c><c r="C4"><v>30</v></c></row>
		</sheetData><mergeCells><mergeCell ref="A2:A3"/><mergeCell ref="A4:B4"/></mergeCells></worksheet>`)
	if err := zw.Close(); err != nil {
		t.Fatal(err)
	}

	sheets, err := importer.ParseBytes("sample.xlsx", buf.Bytes(), "")
	if err != nil {
		t.Fatal(err)
	}
	res := importer.PreviewOrders(sheets[0], importer.DetectMapping(sheets[0], nil))
	if res.Orders[0].Total() != 30 || len(res.Orders[0].Items) != 2 {
		t.Fatalf("unexpected xlsx preview: %+v", res.Orders[0])
	}
	if res.Orders[0].Items[0].Model != "ABC" || res.Orders[0].Items[1].Model != "ABC" {
		t.Fatalf("merged cells did not propagate: %+v", res.Orders[0].Items)
	}
	wantDate := time.Date(2024, 1, 1, 0, 0, 0, 0, time.Local)
	if res.Orders[0].Due == nil || !res.Orders[0].Due.Equal(wantDate) {
		t.Fatalf("unexpected serial date: %v (want %v)", res.Orders[0].Due, wantDate)
	}
}

func TestMergeDuplicateItemsAndOrders(t *testing.T) {
	var warnings []string
	items := []domain.OrderItem{
		{ID: "1", Model: "FX1 后胸壳", Code: "Ab-1", Spec: "红", Ordered: 2, Unit: "PCS", Notes: "加急"},
		{ID: "2", Size: "SM/MD", Code: " ab-1 ", Spec: "蓝", Ordered: 3, Unit: "pcs", Notes: "加急"},
		{ID: "3", Code: "AB-1", Spec: "红", Ordered: 4, Unit: "PCS", Notes: "补货"},
		{ID: "4", Code: "", Spec: "X", Ordered: 1},
		{ID: "5", Code: "C-2", Spec: "S", Ordered: 5, Unit: "SET"},
		{ID: "6", Code: " c - 2 ", Spec: "S", Ordered: 1, Unit: "BOX"},
	}
	merged := importer.MergeDuplicateItems(items, &warnings)
	if len(merged) != 3 {
		t.Fatalf("expected 3 merged items, got %d", len(merged))
	}
	if merged[0].Ordered != 9 || merged[0].Spec != "红 / 蓝" || merged[0].Notes != "加急；补货" {
		t.Fatalf("unexpected merged[0]: %+v", merged[0])
	}
	if len(warnings) != 1 {
		t.Fatalf("expected 1 unit conflict warning, got %v", warnings)
	}
}

func TestXLSXExplicitNumericDateAndPhoneticSkip(t *testing.T) {
	var buf bytes.Buffer
	zw := zip.NewWriter(&buf)
	addFile := func(name, content string) {
		w, err := zw.Create(name)
		if err != nil {
			t.Fatal(err)
		}
		_, _ = w.Write([]byte(content))
	}
	addFile("xl/workbook.xml", `<workbook xmlns:r="urn:rel"><sheets><sheet name="Sheet1" r:id="r1"/></sheets></workbook>`)
	addFile("xl/_rels/workbook.xml.rels", `<Relationships><Relationship Id="r1" Target="./worksheets/sheet1.xml"/></Relationships>`)
	addFile("xl/sharedStrings.xml", `<sst><si><t>型号</t><rPh sb="0" eb="2"><t>XINGHAO</t></rPh></si><si><t>订购数</t></si><si><t>交期</t></si></sst>`)
	addFile("xl/styles.xml", `<styleSheet><cellXfs count="2"><xf numFmtId="0"/><xf numFmtId="14"/></cellXfs></styleSheet>`)
	addFile("xl/worksheets/sheet1.xml", `<worksheet><sheetData>
		<row r="1"><c r="A1" t="s"><v>0</v></c><c r="B1" t="s"><v>1</v></c><c r="C1" t="s"><v>2</v></c></row>
		<row r="2"><c r="A2" t="inlineStr"><is><t>FX1</t></is></c><c r="B2" t="n"><v>50</v></c><c r="C2" s="1" t="n"><v>45292</v></c></row>
		<row r="9"><c r="A9" t="inlineStr"><is><t>FX2</t></is></c><c r="B9" t="inlineStr"><is><t>待确认</t></is></c></row>
		</sheetData></worksheet>`)
	if err := zw.Close(); err != nil {
		t.Fatal(err)
	}

	sheets, err := importer.ParseBytes("styled.xlsx", buf.Bytes(), "")
	if err != nil {
		t.Fatal(err)
	}
	preview := importer.PreviewOrders(sheets[0], importer.DetectMapping(sheets[0], nil))
	if len(preview.Warnings) != 1 || !strings.Contains(preview.Warnings[0], "第 9 行") {
		t.Fatalf("wrong Excel row: %v", preview.Warnings)
	}
	if sheets[0].Rows[0][0] != "型号" {
		t.Fatalf("expected phonetic <rPh> skipped, got %q", sheets[0].Rows[0][0])
	}
	if sheets[0].Rows[1][2] != "2024-01-01" {
		t.Fatalf("expected explicit t=n date formatted as 2024-01-01, got %q", sheets[0].Rows[1][2])
	}
}

func TestRetryBatchRejectsLengthMismatchWithoutPanic(t *testing.T) {
	ds := importer.NewDeepSeekService("sk-test", "", "")
	if _, err := ds.RetryOrderBatch(context.Background(), importer.OrderParseBatch{
		Chunks:  []string{"only-one"},
		Results: []importer.OrderChunkResult{{Error: "e1"}, {Error: "e2"}},
	}, nil); err == nil {
		t.Fatalf("expected mismatch error for RetryOrderBatch")
	}
	if _, err := ds.RetryShipmentBatch(context.Background(), importer.ShipmentParseBatch{
		Chunks:  []string{"only-one"},
		Results: []importer.ShipmentChunkResult{{Error: "e1"}, {Error: "e2"}},
	}, nil); err == nil {
		t.Fatalf("expected mismatch error for RetryShipmentBatch")
	}
}

func TestQuantityGroupingAndInvalidRowWarnings(t *testing.T) {
	for _, v := range []string{"1,5", "12,34", "1,23,456", "1234,567", "1e3", "1E+3", "1e-2双"} {
		if _, _, ok := importer.ParseQuantityWithUnit(v); ok {
			t.Errorf("accepted %q", v)
		}
	}
	for v, want := range map[string]float64{"1,000": 1000, "12,345.5 双": 12345.5, "1，234，567": 1234567} {
		if n, _, ok := importer.ParseQuantityWithUnit(v); !ok || n != want {
			t.Errorf("%q: %v", v, n)
		}
	}
	sh := importer.ImportSheet{Rows: [][]string{{"型号", "订购数"}, {"A", "待确认"}, {"B", "1,5"}, {"小计", "-"}, {"C", "10"}}}
	res := importer.PreviewOrders(sh, importer.OrderMapping{Header: 0, Columns: map[string]int{"型号": 0, "订购数": 1}})
	if len(res.Warnings) != 2 || !strings.Contains(res.Warnings[0], "第 2 行（A）订购数「待确认」") || !strings.Contains(res.Warnings[1], "第 3 行（B）订购数「1,5」") || res.Orders[0].Total() != 10 {
		t.Fatalf("preview: %+v", res)
	}
}
