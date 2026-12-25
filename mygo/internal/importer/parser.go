package importer

import (
	"archive/zip"
	"bytes"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"encoding/xml"
	"fmt"
	"io"
	"math"
	"os"
	"os/exec"
	"path"
	"path/filepath"
	"regexp"
	"runtime"
	"sort"
	"strconv"
	"strings"
	"time"
	"unicode"
	"unicode/utf8"

	"cadence/internal/domain"
	"golang.org/x/text/encoding/simplifiedchinese"
	"golang.org/x/text/transform"
)

type ImportSheet struct {
	Name       string     `json:"name"`
	Rows       [][]string `json:"rows"`
	RowNumbers []int      `json:"rowNumbers,omitempty"`
	Date1904   bool       `json:"date1904"`
}

type OrderMapping struct {
	Header  int               `json:"header"`
	Columns map[string]int    `json:"columns"`
	Labels  map[string]string `json:"labels"`
}

var MappingFields = []string{
	"型号", "品名", "料号", "尺码 / 码数", "规格", "订购数", "单位", "备注", "PO 号", "客户", "品牌", "交付日期",
}

var mappingAliases = [][]string{
	{"型号", "产品型号", "型号品名", "model"},
	{"品名", "名称", "itemname", "productname", "name", "item", "product"},
	{"型号料号", "料号", "货号", "款号", "产品编码", "物料编码", "sku", "code", "itemno", "partnumber", "partno", "style", "itemnumber", "productid"},
	{"尺码", "码数", "尺码码数", "适用段位", "size"},
	{"品名规格尺码", "规格", "颜色", "材质", "描述", "spec", "description"},
	{"订购数", "订单数", "下单数", "订货数", "数量", "qty", "quantity", "ordered", "orderqty"},
	{"单位", "unit", "uom"},
	{"备注", "说明", "remark", "note"},
	{"po", "po号", "ponumber", "pono", "订单号", "采购单号", "订单编号"},
	{"客户", "客人", "client", "customer", "buyer"},
	{"品牌", "brand"},
	{"交付日期", "交货日期", "交期", "交货期", "duedate", "deliverydate", "delivery"},
}

func MatchField(value string) string {
	var b strings.Builder
	for _, r := range strings.ToLower(value) {
		if unicode.IsLetter(r) || unicode.IsNumber(r) {
			b.WriteRune(r)
		}
	}
	key := b.String()
	for i, words := range mappingAliases {
		for _, w := range words {
			if key == w {
				return MappingFields[i]
			}
		}
	}
	for i, words := range mappingAliases {
		for _, w := range words {
			if w != "po" && strings.Contains(key, w) {
				return MappingFields[i]
			}
		}
	}
	return ""
}

func DetectMapping(sheet ImportSheet, template *domain.ImportTemplate) OrderMapping {
	best := OrderMapping{Columns: map[string]int{}, Labels: map[string]string{}}
	bestScore := -1
	limit := len(sheet.Rows)
	if limit > 100 {
		limit = 100
	}
	for idx := 0; idx < limit; idx++ {
		cand := OrderMapping{Header: idx, Columns: map[string]int{}, Labels: map[string]string{}}
		for col, text := range sheet.Rows[idx] {
			if f := MatchField(text); f != "" {
				if _, exists := cand.Columns[f]; !exists {
					cand.Columns[f] = col
				}
			}
		}
		score := len(cand.Columns)
		if _, ok := cand.Columns["订购数"]; ok {
			score += 5
		}
		if _, ok1 := cand.Columns["型号"]; ok1 {
			score += 2
		} else if _, ok2 := cand.Columns["料号"]; ok2 {
			score += 2
		}
		if score > bestScore {
			bestScore = score
			best = cand
		}
	}
	if template != nil {
		var saved OrderMapping
		if json.Unmarshal([]byte(template.MappingJSON), &saved) == nil &&
			saved.Header >= 0 && saved.Header < len(sheet.Rows) {
			if saved.Columns == nil {
				saved.Columns = map[string]int{}
			}
			if saved.Labels == nil {
				saved.Labels = map[string]string{}
			}
			row := sheet.Rows[saved.Header]
			valid := true
			for _, col := range saved.Columns {
				if col < 0 || col >= 16384 {
					valid = false
					break
				}
			}
			if valid {
				for field, title := range saved.Labels {
					if title == "" {
						continue
					}
					found := -1
					for idx, cell := range row {
						if cell == title {
							found = idx
							break
						}
					}
					if found < 0 {
						valid = false
						break
					}
					saved.Columns[field] = found
				}
			}
			if valid {
				return saved
			}
		}
	}
	return best
}

func (m OrderMapping) Upgraded() OrderMapping {
	cp := OrderMapping{
		Header:  m.Header,
		Columns: make(map[string]int, len(m.Columns)),
		Labels:  make(map[string]string, len(m.Labels)),
	}
	for k, v := range m.Columns {
		cp.Columns[k] = v
	}
	for k, v := range m.Labels {
		cp.Labels[k] = v
	}
	for _, pair := range [][2]string{{"型号 / 料号", "料号"}, {"品名 / 规格尺码", "规格"}} {
		if idx, ok := cp.Columns[pair[0]]; ok {
			delete(cp.Columns, pair[0])
			cp.Columns[pair[1]] = idx
		}
		if lbl, ok := cp.Labels[pair[0]]; ok {
			delete(cp.Labels, pair[0])
			cp.Labels[pair[1]] = lbl
		}
	}
	return cp
}

func (m OrderMapping) ToTemplate(client string, sheet ImportSheet) (domain.ImportTemplate, error) {
	if m.Header < 0 || m.Header >= len(sheet.Rows) {
		return domain.ImportTemplate{}, domain.Err("表头行无效。")
	}
	row := sheet.Rows[m.Header]
	cp := OrderMapping{
		Header:  m.Header,
		Columns: m.Columns,
		Labels:  make(map[string]string, len(m.Columns)),
	}
	for k, col := range m.Columns {
		if col >= 0 && col < len(row) {
			cp.Labels[k] = row[col]
		} else {
			cp.Labels[k] = ""
		}
	}
	raw, err := json.Marshal(cp)
	if err != nil {
		return domain.ImportTemplate{}, domain.Err(err.Error())
	}
	return domain.ImportTemplate{
		ID:          domain.NewID(),
		Client:      strings.TrimSpace(client),
		Kind:        "order",
		MappingJSON: string(raw),
		Updated:     time.Now(),
	}, nil
}

// ParseFile parses .xlsx, .csv, or .xls from a file path.
func ParseFile(path string) ([]ImportSheet, error) {
	data, err := os.ReadFile(path)
	if err != nil {
		return nil, domain.Errf("无法读取文件：%v", err)
	}
	return ParseBytes(filepath.Base(path), data, path)
}

// ParseBytes parses .xlsx, .csv, or .xls from in-memory bytes (for both desktop file pickers and web uploads).
func ParseBytes(fileName string, data []byte, diskPath string) ([]ImportSheet, error) {
	ext := strings.ToLower(strings.TrimPrefix(filepath.Ext(fileName), "."))
	var sheets []ImportSheet
	var err error
	switch ext {
	case "csv":
		sheets, err = parseCSVBytes(fileName, data)
	case "xlsx":
		sheets, err = parseXLSXBytes(data)
	case "xls":
		sheets, err = parseXLSBytes(fileName, data, diskPath)
	default:
		return nil, domain.Err("请选择 .xlsx、.csv 或 .xls 文件。")
	}
	if err != nil {
		return nil, err
	}
	valid := make([]ImportSheet, 0, len(sheets))
	for _, s := range sheets {
		if len(s.Rows) > 0 {
			valid = append(valid, s)
		}
	}
	if len(valid) == 0 {
		return nil, domain.Err("没有找到可读取的数据行。")
	}
	return valid, nil
}

func parseCSVBytes(fileName string, data []byte) ([]ImportSheet, error) {
	var raw string
	if utf8.Valid(data) {
		raw = string(data)
	} else {
		decoded, _, err := transform.Bytes(simplifiedchinese.GB18030.NewDecoder(), data)
		if err != nil {
			return nil, domain.Err("无法识别 CSV 编码，请另存为 UTF-8。")
		}
		raw = string(decoded)
	}
	raw = strings.TrimPrefix(raw, "\uFEFF")
	sample := truncateUTF8Bytes(raw, 8192)
	bestDelim := ','
	bestScore := -1
	for _, d := range []rune{',', '\t', ';'} {
		s := delimiterScore(sample, d)
		if s > bestScore {
			bestScore = s
			bestDelim = d
		}
	}
	return []ImportSheet{{Name: fileName, Rows: parseCSVText(raw, bestDelim)}}, nil
}

func delimiterScore(text string, delim rune) int {
	rows := parseCSVText(text, delim)
	counts := make(map[int]int)
	for _, r := range rows {
		if len(r) > 1 {
			counts[len(r)]++
		}
	}
	best := 0
	for width, lines := range counts {
		w := width
		if w > 99 {
			w = 99
		}
		score := lines*100 + w
		if score > best {
			best = score
		}
	}
	return best
}

func parseCSVText(text string, delim rune) [][]string {
	var rows [][]string
	var row []string
	var field strings.Builder
	quoted := false
	runes := []rune(text)
	for i := 0; i < len(runes); i++ {
		c := runes[i]
		if c == '"' {
			if quoted && i+1 < len(runes) && runes[i+1] == '"' {
				field.WriteRune('"')
				i++
			} else {
				quoted = !quoted
			}
		} else if !quoted && (c == delim || c == '\n' || c == '\r') {
			if c == '\r' && i+1 < len(runes) && runes[i+1] == '\n' {
				i++
			}
			row = append(row, strings.TrimSpace(field.String()))
			field.Reset()
			if c == '\n' || c == '\r' {
				nonEmpty := false
				for _, cell := range row {
					if cell != "" {
						nonEmpty = true
						break
					}
				}
				if nonEmpty {
					rows = append(rows, row)
				}
				row = nil
			}
		} else {
			field.WriteRune(c)
		}
	}
	if field.Len() > 0 || len(row) > 0 {
		row = append(row, strings.TrimSpace(field.String()))
		rows = append(rows, row)
	}
	return rows
}

func parseXLSBytes(fileName string, data []byte, diskPath string) ([]ImportSheet, error) {
	if runtime.GOOS != "darwin" {
		return nil, domain.Err("无法读取旧版 XLS 表格，请用 Excel 另存为 .xlsx 或 .csv 后重试。")
	}
	target := diskPath
	if target == "" {
		tmp, err := os.CreateTemp("", "cadence-*.xls")
		if err != nil {
			return nil, domain.Err("无法读取旧版 XLS 表格，请用 Excel 另存为 .xlsx 或 .csv 后重试。")
		}
		target = tmp.Name()
		_, _ = tmp.Write(data)
		_ = tmp.Close()
		defer os.Remove(target)
	}
	out, err := exec.Command("/usr/bin/textutil", "-convert", "html", "-stdout", target).Output()
	if err != nil {
		return nil, domain.Err("无法读取旧版 XLS 表格，请用 Excel 另存为 .xlsx 或 .csv 后重试。")
	}
	rows := extractHTMLTableRows(out)
	if len(rows) == 0 {
		return nil, domain.Err("无法读取旧版 XLS 表格，请用 Excel 另存为 .xlsx 或 .csv 后重试。")
	}
	return []ImportSheet{{Name: fileName, Rows: rows}}, nil
}

func extractHTMLTableRows(htmlBytes []byte) [][]string {
	dec := xml.NewDecoder(bytes.NewReader(htmlBytes))
	dec.Strict = false
	dec.AutoClose = xml.HTMLAutoClose
	dec.Entity = xml.HTMLEntity
	var rows [][]string
	var curRow []string
	var cellBuf strings.Builder
	inTR, inCell := false, false
	for {
		tok, err := dec.Token()
		if err != nil {
			break
		}
		switch t := tok.(type) {
		case xml.StartElement:
			name := strings.ToLower(t.Name.Local)
			if name == "tr" {
				inTR = true
				curRow = nil
			} else if inTR && (name == "td" || name == "th") {
				inCell = true
				cellBuf.Reset()
			}
		case xml.EndElement:
			name := strings.ToLower(t.Name.Local)
			if name == "tr" && inTR {
				inTR = false
				if len(curRow) > 0 {
					rows = append(rows, curRow)
				}
			} else if inCell && (name == "td" || name == "th") {
				inCell = false
				curRow = append(curRow, strings.TrimSpace(cellBuf.String()))
			}
		case xml.CharData:
			if inCell {
				cellBuf.Write(t)
			}
		}
	}
	return rows
}

const maxXLSXEntryBytes = 64 << 20 // 64 MiB uncompressed limit per ZIP entry

func truncateUTF8Bytes(s string, maxBytes int) string {
	if len(s) <= maxBytes {
		return s
	}
	cut := maxBytes
	for cut > 0 && !utf8.RuneStart(s[cut]) {
		cut--
	}
	return s[:cut]
}

// Pure Go XLSX parser (1:1 parity with Swift ExcelXML & ExcelStyles)

func parseXLSXBytes(data []byte) ([]ImportSheet, error) {
	zr, err := zip.NewReader(bytes.NewReader(data), int64(len(data)))
	if err != nil {
		return nil, domain.Err("无法解压工作簿，请确认文件完整且未加密。")
	}
	files := make(map[string]*zip.File, len(zr.File))
	for _, f := range zr.File {
		files[f.Name] = f
	}
	readEntry := func(name string) ([]byte, error) {
		f, ok := files[name]
		if !ok {
			return nil, domain.Errf("工作簿缺少 %s。", name)
		}
		rc, err := f.Open()
		if err != nil {
			return nil, domain.Err("无法读取工作簿。")
		}
		defer rc.Close()
		out, err := io.ReadAll(io.LimitReader(rc, maxXLSXEntryBytes+1))
		if err != nil {
			return nil, domain.Err("无法读取工作簿。")
		}
		if len(out) > maxXLSXEntryBytes {
			return nil, domain.Err("工作表格式错误或数据范围过大。")
		}
		return out, nil
	}

	wbBytes, err := readEntry("xl/workbook.xml")
	if err != nil {
		return nil, err
	}
	relsBytes, err := readEntry("xl/_rels/workbook.xml.rels")
	if err != nil {
		return nil, err
	}

	sheetDefs, date1904, err := parseWorkbookXML(wbBytes)
	if err != nil {
		return nil, err
	}
	rels, err := parseRelsXML(relsBytes)
	if err != nil {
		return nil, err
	}

	var shared []string
	if _, ok := files["xl/sharedStrings.xml"]; ok {
		ssBytes, err := readEntry("xl/sharedStrings.xml")
		if err != nil {
			return nil, err
		}
		shared, err = parseSharedStringsXML(ssBytes)
		if err != nil {
			return nil, err
		}
	}

	dateStyles := map[int]bool{}
	if _, ok := files["xl/styles.xml"]; ok {
		if stBytes, err := readEntry("xl/styles.xml"); err == nil {
			dateStyles = parseStylesXML(stBytes)
		}
	}

	var result []ImportSheet
	for _, def := range sheetDefs {
		target, ok := rels[def.relID]
		if !ok {
			continue
		}
		var wsPath string
		if strings.HasPrefix(target, "/") {
			wsPath = strings.TrimPrefix(path.Clean(target), "/")
		} else {
			wsPath = path.Clean("xl/" + target)
		}
		if !strings.HasPrefix(wsPath, "xl/worksheets/") {
			continue
		}
		wsBytes, err := readEntry(wsPath)
		if err != nil {
			return nil, err
		}
		rows, rowNumbers, err := parseWorksheetXML(wsBytes, shared, dateStyles, date1904)
		if err != nil {
			return nil, err
		}
		result = append(result, ImportSheet{Name: def.name, Rows: rows, RowNumbers: rowNumbers, Date1904: date1904})
	}
	return result, nil
}

type sheetDef struct {
	name  string
	relID string
}

func parseWorkbookXML(data []byte) ([]sheetDef, bool, error) {
	dec := xml.NewDecoder(bytes.NewReader(data))
	var sheets []sheetDef
	date1904 := false
	for {
		tok, err := dec.Token()
		if err == io.EOF {
			break
		}
		if err != nil {
			return nil, false, domain.Err("工作表格式错误或数据范围过大。")
		}
		if se, ok := tok.(xml.StartElement); ok {
			switch se.Name.Local {
			case "workbookPr":
				for _, a := range se.Attr {
					if a.Name.Local == "date1904" && (a.Value == "true" || a.Value == "1") {
						date1904 = true
					}
				}
			case "sheet":
				name := "工作表"
				relID := ""
				for _, a := range se.Attr {
					if a.Name.Local == "name" {
						name = a.Value
					} else if a.Name.Local == "id" {
						relID = a.Value
					}
				}
				sheets = append(sheets, sheetDef{name: name, relID: relID})
			}
		}
	}
	return sheets, date1904, nil
}

func parseRelsXML(data []byte) (map[string]string, error) {
	dec := xml.NewDecoder(bytes.NewReader(data))
	rels := map[string]string{}
	for {
		tok, err := dec.Token()
		if err == io.EOF {
			break
		}
		if err != nil {
			return nil, domain.Err("工作表格式错误或数据范围过大。")
		}
		if se, ok := tok.(xml.StartElement); ok && se.Name.Local == "Relationship" {
			var id, target string
			for _, a := range se.Attr {
				if a.Name.Local == "Id" {
					id = a.Value
				} else if a.Name.Local == "Target" {
					target = a.Value
				}
			}
			rels[id] = target
		}
	}
	return rels, nil
}

func parseSharedStringsXML(data []byte) ([]string, error) {
	dec := xml.NewDecoder(bytes.NewReader(data))
	var stringsOut []string
	var buf strings.Builder
	capturing := false
	inPhonetic := 0
	for {
		tok, err := dec.Token()
		if err == io.EOF {
			break
		}
		if err != nil {
			return nil, domain.Err("工作表格式错误或数据范围过大。")
		}
		switch t := tok.(type) {
		case xml.StartElement:
			switch t.Name.Local {
			case "si":
				buf.Reset()
				inPhonetic = 0
			case "rPh":
				inPhonetic++
			case "t":
				if inPhonetic == 0 {
					capturing = true
				}
			}
		case xml.EndElement:
			switch t.Name.Local {
			case "rPh":
				if inPhonetic > 0 {
					inPhonetic--
				}
			case "t":
				capturing = false
			case "si":
				stringsOut = append(stringsOut, strings.TrimSpace(buf.String()))
			}
		case xml.CharData:
			if capturing && inPhonetic == 0 {
				buf.Write(t)
			}
		}
	}
	return stringsOut, nil
}

func parseStylesXML(data []byte) map[int]bool {
	dec := xml.NewDecoder(bytes.NewReader(data))
	formats := map[int]string{}
	var cellNumFmts []int
	inCellXfs := false
	for {
		tok, err := dec.Token()
		if err != nil {
			break
		}
		switch t := tok.(type) {
		case xml.StartElement:
			switch t.Name.Local {
			case "numFmt":
				var id int
				var hasID bool
				var code string
				for _, a := range t.Attr {
					if a.Name.Local == "numFmtId" {
						if v, err := strconv.Atoi(a.Value); err == nil {
							id = v
							hasID = true
						}
					} else if a.Name.Local == "formatCode" {
						code = a.Value
					}
				}
				if hasID {
					formats[id] = code
				}
			case "cellXfs":
				inCellXfs = true
			case "xf":
				if inCellXfs {
					id := 0
					for _, a := range t.Attr {
						if a.Name.Local == "numFmtId" {
							id, _ = strconv.Atoi(a.Value)
						}
					}
					cellNumFmts = append(cellNumFmts, id)
				}
			}
		case xml.EndElement:
			if t.Name.Local == "cellXfs" {
				inCellXfs = false
			}
		}
	}
	styles := map[int]bool{}
	for idx, id := range cellNumFmts {
		if isDateFormat(id, formats[id]) {
			styles[idx] = true
		}
	}
	return styles
}

func isDateFormat(id int, code string) bool {
	if (id >= 14 && id <= 22) || (id >= 27 && id <= 36) || (id >= 45 && id <= 47) || (id >= 50 && id <= 58) {
		return true
	}
	if code == "" {
		return false
	}
	var stripped strings.Builder
	quoted, bracketed := false, false
	for _, r := range code {
		switch {
		case r == '"':
			quoted = !quoted
		case r == '[' && !quoted:
			bracketed = true
		case r == ']' && !quoted:
			bracketed = false
		case !quoted && !bracketed:
			stripped.WriteRune(r)
		}
	}
	lower := strings.ToLower(stripped.String())
	if strings.ContainsAny(lower, "yd") {
		return true
	}
	if !strings.ContainsRune(lower, 'm') {
		return false
	}
	const allowed = "0123456789#?.,%_-+() /$€¥£"
	for _, r := range lower {
		if !strings.ContainsRune(allowed, r) && !unicode.IsSpace(r) {
			return true
		}
	}
	return false
}

func parseCellRef(addr string) (int, int, bool) {
	i := 0
	for i < len(addr) && ((addr[i] >= 'A' && addr[i] <= 'Z') || (addr[i] >= 'a' && addr[i] <= 'z')) {
		i++
	}
	if i < 1 || i > 3 {
		return 0, 0, false
	}
	rowNum, err := strconv.Atoi(addr[i:])
	if err != nil || rowNum < 1 || rowNum > 1048576 {
		return 0, 0, false
	}
	col := 0
	for _, b := range []byte(strings.ToUpper(addr[:i])) {
		col = col*26 + int(b-'A'+1)
	}
	if col < 1 || col > 16384 {
		return 0, 0, false
	}
	return rowNum - 1, col - 1, true
}

func parseWorksheetXML(data []byte, shared []string, dateStyles map[int]bool, date1904 bool) ([][]string, []int, error) {
	dec := xml.NewDecoder(bytes.NewReader(data))
	cells := map[int]map[int]string{}
	type mergeRange struct{ r1, c1, r2, c2 int }
	var merges []mergeRange
	row, col := -1, -1
	cellType := ""
	styleIdx := -1
	var valBuf strings.Builder
	capturing := false

	for {
		tok, err := dec.Token()
		if err == io.EOF {
			break
		}
		if err != nil {
			return nil, nil, domain.Err("工作表格式错误或数据范围过大。")
		}
		switch t := tok.(type) {
		case xml.StartElement:
			switch t.Name.Local {
			case "row":
				nextRow := row + 2
				for _, a := range t.Attr {
					if a.Name.Local == "r" {
						if n, err := strconv.Atoi(a.Value); err == nil && n >= 1 && n <= 1048576 {
							nextRow = n
						}
					}
				}
				row = nextRow - 1
				col = -1
			case "c":
				valBuf.Reset()
				cellType = ""
				styleIdx = -1
				ref := ""
				for _, a := range t.Attr {
					switch a.Name.Local {
					case "t":
						cellType = a.Value
					case "s":
						if v, err := strconv.Atoi(a.Value); err == nil {
							styleIdx = v
						}
					case "r":
						ref = a.Value
					}
				}
				if r, c, ok := parseCellRef(ref); ok {
					row, col = r, c
				} else {
					col++
				}
			case "v", "t":
				capturing = true
			case "mergeCell":
				for _, a := range t.Attr {
					if a.Name.Local == "ref" {
						parts := strings.Split(a.Value, ":")
						if len(parts) == 2 {
							r1, c1, ok1 := parseCellRef(parts[0])
							r2, c2, ok2 := parseCellRef(parts[1])
							if ok1 && ok2 && r2 >= r1 && c2 >= c1 {
								if (r2-r1+1)*(c2-c1+1) > 500000 {
									return nil, nil, domain.Err("工作表格式错误或数据范围过大。")
								}
								merges = append(merges, mergeRange{r1, c1, r2, c2})
							}
						}
					}
				}
			}
		case xml.CharData:
			if capturing {
				valBuf.Write(t)
			}
		case xml.EndElement:
			switch t.Name.Local {
			case "v", "t":
				capturing = false
			case "c":
				val := valBuf.String()
				if cellType == "s" {
					if idx, err := strconv.Atoi(strings.TrimSpace(val)); err == nil && idx >= 0 && idx < len(shared) {
						val = shared[idx]
					}
				}
				trimmed := strings.TrimSpace(val)
				if (cellType == "" || cellType == "n") && styleIdx >= 0 && dateStyles[styleIdx] {
					if d := ParseDate(trimmed, date1904); d != nil {
						trimmed = ISODay(*d)
					}
				}
				if trimmed != "" && col >= 0 && row >= 0 {
					if cells[row] == nil {
						cells[row] = map[int]string{}
					}
					cells[row][col] = trimmed
				}
			}
		}
	}

	for _, m := range merges {
		text := ""
		if rowMap := cells[m.r1]; rowMap != nil {
			text = rowMap[m.c1]
		}
		if text == "" {
			continue
		}
		for r := m.r1; r <= m.r2; r++ {
			if cells[r] == nil {
				cells[r] = map[int]string{}
			}
			for c := m.c1; c <= m.c2; c++ {
				cells[r][c] = text
			}
		}
	}

	rowKeys := make([]int, 0, len(cells))
	for k := range cells {
		rowKeys = append(rowKeys, k)
	}
	sort.Ints(rowKeys)
	out := make([][]string, 0, len(rowKeys))
	for i, r := range rowKeys {
		rowKeys[i] = r + 1 // Preserve Excel row numbers across omitted blank rows.
		rm := cells[r]
		maxCol := 0
		for c := range rm {
			if c > maxCol {
				maxCol = c
			}
		}
		line := make([]string, maxCol+1)
		for c := 0; c <= maxCol; c++ {
			line[c] = rm[c]
		}
		out = append(out, line)
	}
	return out, rowKeys, nil
}

// Quantity & Date parsers

var groupedQty = regexp.MustCompile(`^[0-9]{1,3}(,[0-9]{3})+(\.[0-9]+)?$`)
var exponentSuffix = regexp.MustCompile(`^[eE][+-]?[0-9]`)

func ParseQuantityWithUnit(value string) (float64, string, bool) {
	text := strings.TrimSpace(value)
	text = strings.ReplaceAll(text, "，", ",")
	if text == "" {
		return 0, "", false
	}
	i := 0
	for i < len(text) && ((text[i] >= '0' && text[i] <= '9') || text[i] == '.' || text[i] == ',') {
		i++
	}
	if i == 0 {
		return 0, "", false
	}
	digits := text[:i]
	if strings.Contains(digits, ",") {
		if !groupedQty.MatchString(digits) {
			return 0, "", false
		}
		digits = strings.ReplaceAll(digits, ",", "")
	}
	num, err := strconv.ParseFloat(digits, 64)
	if err != nil || math.IsNaN(num) || math.IsInf(num, 0) || num <= 0 {
		return 0, "", false
	}
	suffix := strings.TrimSpace(text[i:])
	if suffix != "" {
		r, _ := utf8.DecodeRuneInString(suffix)
		if !unicode.IsLetter(r) || exponentSuffix.MatchString(suffix) {
			return 0, "", false
		}
	}
	return num, suffix, true
}

func ParseDate(text string, date1904 bool) *time.Time {
	s := strings.TrimSpace(text)
	if s == "" {
		return nil
	}
	loc := time.Local
	if len(s) == 8 && allDigits(s) {
		return ParseDate(s[:4]+"-"+s[4:6]+"-"+s[6:8], false)
	}
	if n, err := strconv.ParseFloat(s, 64); err == nil && n >= 0 && n < 2958466 && !strings.ContainsAny(s, "-/") {
		var base time.Time
		if date1904 {
			base = time.Date(1904, 1, 1, 0, 0, 0, 0, loc)
		} else {
			day := 30
			if n < 60 {
				day = 31
			}
			base = time.Date(1899, 12, day, 0, 0, 0, 0, loc)
		}
		d := base.AddDate(0, 0, int(n))
		return &d
	}
	parts := strings.FieldsFunc(s, func(r rune) bool { return !unicode.IsDigit(r) })
	if len(parts) < 3 {
		return nil
	}
	p0, err0 := strconv.Atoi(parts[0])
	p1, err1 := strconv.Atoi(parts[1])
	p2, err2 := strconv.Atoi(parts[2])
	if err0 != nil || err1 != nil || err2 != nil {
		return nil
	}
	year, month, day := p0, p1, p2
	if p0 < 1000 {
		year, month, day = p2, p0, p1
	}
	if year < 1 || year > 9999 || month < 1 || month > 12 || day < 1 || day > 31 {
		return nil
	}
	d := time.Date(year, time.Month(month), day, 0, 0, 0, 0, loc)
	if d.Year() != year || int(d.Month()) != month || d.Day() != day {
		return nil
	}
	return &d
}

func allDigits(s string) bool {
	for _, r := range s {
		if r < '0' || r > '9' {
			return false
		}
	}
	return len(s) > 0
}

func ISODay(t time.Time) string {
	l := t.In(time.Local)
	return fmt.Sprintf("%04d-%02d-%02d", l.Year(), int(l.Month()), l.Day())
}

// Local rule order preview

type PreviewResult struct {
	Orders   []domain.ProductionOrder `json:"orders"`
	Warnings []string                 `json:"warnings"`
}

func PreviewOrders(sheet ImportSheet, mapping OrderMapping) PreviewResult {
	m := mapping.Upgraded()
	info := map[string]string{}
	detectedPOs := map[string]bool{}
	var header []string
	if m.Header >= 0 && m.Header < len(sheet.Rows) {
		header = sheet.Rows[m.Header]
	}
	var poCols []int
	for i, h := range header {
		if MatchField(h) == "PO 号" {
			poCols = append(poCols, i)
		}
	}

	preLimit := m.Header
	if preLimit > len(sheet.Rows) {
		preLimit = len(sheet.Rows)
	}
	for r := 0; r < preLimit; r++ {
		row := sheet.Rows[r]
		for i, cell := range row {
			if cell == "" {
				continue
			}
			var label, val string
			if idx := strings.IndexAny(cell, ":："); idx >= 0 {
				label = cell[:idx]
				sepLen := 1
				if strings.HasPrefix(cell[idx:], "：") {
					sepLen = len("：")
				}
				val = strings.TrimSpace(cell[idx+sepLen:])
			} else {
				label = cell
				for j := i + 1; j < len(row); j++ {
					if row[j] != "" && row[j] != cell {
						val = row[j]
						break
					}
				}
			}
			if key := MatchField(label); key != "" && val != "" {
				info[key] = val
				if key == "PO 号" {
					detectedPOs[val] = true
				}
			}
		}
	}

	warnings := []string{}
	po := info["PO 号"]
	var orders []domain.ProductionOrder
	indices := map[string]int{}
	totalPrefixes := []string{"合计", "总计", "小计", "total", "subtotal", "grandtotal"}

	for r := m.Header + 1; r < len(sheet.Rows); r++ {
		row := sheet.Rows[r]
		valOf := func(field string) string {
			col, ok := m.Columns[field]
			if !ok || col < 0 || col >= len(row) {
				return ""
			}
			return strings.TrimSpace(row[col])
		}
		for _, pc := range poCols {
			if pc >= 0 && pc < len(row) && strings.TrimSpace(row[pc]) != "" {
				detectedPOs[strings.TrimSpace(row[pc])] = true
			}
		}
		if rowPO := valOf("PO 号"); rowPO != "" {
			po = rowPO
			detectedPOs[po] = true
		}
		modelParts := make([]string, 0, 2)
		if v := valOf("型号"); v != "" {
			modelParts = append(modelParts, v)
		}
		if v := valOf("品名"); v != "" {
			modelParts = append(modelParts, v)
		}
		model := strings.Join(modelParts, " ")
		code := valOf("料号")
		size := valOf("尺码 / 码数")
		spec := valOf("规格")
		if model == "" && code == "" && size == "" && spec == "" {
			continue
		}
		firstCell := ""
		if len(row) > 0 {
			firstCell = row[0]
		}
		isSummary := false
		for _, text := range []string{model, code, size, spec, firstCell} {
			var kb strings.Builder
			for _, ch := range strings.ToLower(text) {
				if !unicode.IsSpace(ch) {
					kb.WriteRune(ch)
				}
			}
			k := kb.String()
			for _, pfx := range totalPrefixes {
				if strings.HasPrefix(k, pfx) {
					isSummary = true
					break
				}
			}
			if isSummary {
				break
			}
		}
		if isSummary {
			continue
		}
		raw := valOf("订购数")
		num, suffixUnit, ok := ParseQuantityWithUnit(raw)
		if !ok {
			desc := strings.TrimSpace(strings.Join([]string{model, code, size, spec}, " "))
			rowNumber := r + 1
			if r < len(sheet.RowNumbers) {
				rowNumber = sheet.RowNumbers[r]
			}
			warnings = append(warnings, fmt.Sprintf("Excel 第 %d 行（%s）订购数「%s」无法解析，已跳过。", rowNumber, desc, raw))
			continue
		}
		idx, exists := indices[po]
		if !exists {
			idx = len(orders)
			indices[po] = idx
			orders = append(orders, domain.NewProductionOrder(po))
		}
		if orders[idx].Client == "" {
			orders[idx].Client = valOf("客户")
		}
		if orders[idx].Brand == "" {
			orders[idx].Brand = valOf("品牌")
		}
		if orders[idx].Due == nil {
			orders[idx].Due = ParseDate(valOf("交付日期"), sheet.Date1904)
		}
		unit := valOf("单位")
		if unit == "" {
			unit = suffixUnit
		}
		item := domain.NewOrderItem()
		item.Model = model
		item.Code = code
		item.Size = size
		item.Spec = spec
		item.Ordered = num
		item.Unit = unit
		item.Notes = valOf("备注")
		orders[idx].Items = append(orders[idx].Items, item)
	}

	if len(orders) == 0 {
		orders = append(orders, domain.NewProductionOrder(po))
	}
	for i := range orders {
		if orders[i].Client == "" {
			orders[i].Client = info["客户"]
		}
		if orders[i].Brand == "" {
			orders[i].Brand = info["品牌"]
		}
		if orders[i].Due == nil {
			orders[i].Due = ParseDate(info["交付日期"], sheet.Date1904)
		}
	}

	if len(detectedPOs) > 1 {
		present := make(map[string]bool, len(orders))
		for _, o := range orders {
			present[o.PO] = true
		}
		missing := false
		for p := range detectedPOs {
			if !present[p] {
				missing = true
				break
			}
		}
		if missing {
			warnings = append(warnings, "检测到多个 PO，部分订单无法按当前映射拆分，请核对 PO 号列和明细。")
		}
	}
	if len(orders) > 1 {
		if _, hasEmpty := indices[""]; hasEmpty {
			warnings = append(warnings, "开头的明细缺少可继承的 PO，已单独列出，请补填。")
		}
	}
	return PreviewResult{Orders: orders, Warnings: warnings}
}

// Shipment content hash & duplicate warning

func ContentHashBytes(data []byte) string {
	sum := sha256.Sum256(data)
	return hex.EncodeToString(sum[:])
}

func ContentHashText(text string) string {
	norm := strings.TrimSpace(text)
	norm = strings.ReplaceAll(norm, "\r\n", "\n")
	norm = strings.ReplaceAll(norm, "\r", "\n")
	return ContentHashBytes([]byte(norm))
}

func DuplicateShipmentSummary(hash string, batches []domain.ShipmentBatch) string {
	if hash == "" {
		return ""
	}
	var matches []domain.ShipmentBatch
	for _, b := range batches {
		if b.SourceHash != nil && *b.SourceHash == hash {
			matches = append(matches, b)
		}
	}
	if len(matches) == 0 {
		return ""
	}
	sort.Slice(matches, func(i, j int) bool {
		ti := matches[i].Created
		if matches[i].ShippedAt != nil {
			ti = *matches[i].ShippedAt
		}
		tj := matches[j].Created
		if matches[j].ShippedAt != nil {
			tj = *matches[j].ShippedAt
		}
		return ti.After(tj)
	})
	seen := map[string]bool{}
	var labels []string
	for _, b := range matches {
		t := b.Created
		if b.ShippedAt != nil {
			t = *b.ShippedAt
		}
		lbl := fmt.Sprintf("%s · %s", b.Number, ISODay(t))
		if !seen[lbl] {
			seen[lbl] = true
			labels = append(labels, lbl)
		}
	}
	return fmt.Sprintf("此内容已导入过（批次 %s），请确认是否重复出货。", strings.Join(labels, "、"))
}
