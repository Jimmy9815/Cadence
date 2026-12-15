import Foundation
import CoreFoundation

struct ImportSheet: Sendable {
    var name: String
    var rows: [[String]]
    var date1904 = false
}

struct OrderMapping: Codable, Equatable {
    var header = 0
    var columns: [String: Int] = [:]
    var labels: [String: String] = [:]
    static let fields = ["型号", "品名", "料号", "尺码 / 码数", "规格", "订购数", "单位", "备注", "PO 号", "客户", "品牌", "交付日期"]
    static let aliases = [
        ["型号", "产品型号", "型号品名", "model"],
        ["品名", "名称", "itemname", "productname", "name", "item", "product"],
        ["型号料号", "料号", "货号", "款号", "产品编码", "物料编码", "sku", "code", "itemno", "partnumber", "partno", "style", "itemnumber", "productid"],
        ["尺码", "码数", "尺码码数", "适用段位", "size"],
        ["品名规格尺码", "规格", "颜色", "材质", "描述", "spec", "description"],
        ["订购数", "订单数", "下单数", "订货数", "数量", "qty", "quantity", "ordered", "orderqty"],
        ["单位", "unit", "uom"], ["备注", "说明", "remark", "note"],
        ["po", "po号", "ponumber", "pono", "订单号", "采购单号", "订单编号"], ["客户", "客人", "client", "customer", "buyer"],
        ["品牌", "brand"], ["交付日期", "交货日期", "交期", "交货期", "duedate", "deliverydate", "delivery"]
    ]

    static func field(_ value: String) -> String? {
        let key = value.lowercased().filter { $0.isLetter || $0.isNumber }
        for (i, words) in aliases.enumerated() where words.contains(key) { return fields[i] }
        for (i, words) in aliases.enumerated() where words.contains(where: { $0 != "po" && key.contains($0) }) {
            return fields[i]
        }
        return nil
    }

    static func detect(_ sheet: ImportSheet, template: ImportTemplate? = nil) -> Self {
        var best = Self()
        var bestScore = -1
        for (index, row) in sheet.rows.prefix(100).enumerated() {
            var candidate = Self(header: index)
            for (column, text) in row.enumerated() {
                if let key = field(text), candidate.columns[key] == nil { candidate.columns[key] = column }
            }
            let score = candidate.columns.count + (candidate.columns["订购数"] == nil ? 0 : 5)
                + (candidate.columns["型号"] == nil && candidate.columns["料号"] == nil ? 0 : 2)
            if score > bestScore { bestScore = score; best = candidate }
        }
        if let template, var saved = try? JSONDecoder().decode(Self.self, from: Data(template.mappingJSON.utf8)),
           sheet.rows.indices.contains(saved.header) {
            let row = sheet.rows[saved.header]
            guard saved.columns.values.allSatisfy({ (0..<16384).contains($0) }) else { return best }
            for (field, title) in saved.labels where !title.isEmpty {
                guard let index = row.firstIndex(of: title) else { return best }
                saved.columns[field] = index
            }
            return saved
        }
        return best
    }

    var upgraded: Self {
        var copy = self
        for (old, new) in [("型号 / 料号", "料号"), ("品名 / 规格尺码", "规格")] {
            if let index = copy.columns.removeValue(forKey: old) { copy.columns[new] = index }
            if let label = copy.labels.removeValue(forKey: old) { copy.labels[new] = label }
        }
        return copy
    }

    func template(client: String, sheet: ImportSheet) throws -> ImportTemplate {
        var copy = self
        guard sheet.rows.indices.contains(header) else { throw BoardError("表头行无效。") }
        let row = sheet.rows[header]
        copy.labels = columns.mapValues { row.indices.contains($0) ? row[$0] : "" }
        return ImportTemplate(client: client.trimmed, mappingJSON: String(decoding: try JSONEncoder().encode(copy), as: UTF8.self))
    }
}

enum OrderImportParser {
    static var gbk: String.Encoding {
        String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(
            CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)))
    }

    static func parse(_ url: URL) throws -> [ImportSheet] {
        try Task.checkCancellation()
        let sheets: [ImportSheet]
        switch url.pathExtension.lowercased() {
        case "csv":
            let data = try Data(contentsOf: url)
            try Task.checkCancellation()
            guard let raw = String(data: data, encoding: .utf8) ?? String(data: data, encoding: gbk) else {
                throw BoardError("无法识别 CSV 编码，请另存为 UTF-8。")
            }
            let text = raw.hasPrefix("\u{feff}") ? String(raw.dropFirst()) : raw
            let candidates: [Character] = [",", "\t", ";"]
            let sample = String(text.prefix(8192))
            let delimiter = candidates.max { delimiterScore(sample, $0) < delimiterScore(sample, $1) } ?? ","
            sheets = [ImportSheet(name: url.lastPathComponent, rows: csv(text, delimiter))]
        case "xlsx": sheets = try excel(url)
        case "xls":
            do {
                let html = try run("/usr/bin/textutil", ["-convert", "html", "-stdout", url.path])
                let document = try XMLDocument(data: html, options: [.documentTidyHTML])
                let rows = try document.nodes(forXPath: "//tr").map { row in
                    try Task.checkCancellation()
                    return try row.nodes(forXPath: "./td|./th").map { $0.stringValue?.trimmed ?? "" }
                }
                guard !rows.isEmpty else { throw BoardError("无表格") }
                sheets = [ImportSheet(name: url.lastPathComponent, rows: rows)]
            } catch {
                try Task.checkCancellation()
                throw BoardError("无法读取旧版 XLS 表格，请用 Excel 另存为 .xlsx 或 .csv 后重试。")
            }
        default: throw BoardError("请选择 .xlsx、.csv 或 .xls 文件。")
        }
        try Task.checkCancellation()
        let valid = sheets.filter { !$0.rows.isEmpty }
        guard !valid.isEmpty else { throw BoardError("没有找到可读取的数据行。") }
        return valid
    }

    private static func delimiterScore(_ text: String, _ delimiter: Character) -> Int {
        let rows = csv(text, delimiter)
        let widths = Dictionary(grouping: rows.filter { $0.count > 1 }, by: { $0.count })
        return widths.map { width, lines in lines.count * 100 + min(99, width) }.max() ?? 0
    }

    private static func csv(_ text: String, _ delimiter: Character) -> [[String]] {
        var rows: [[String]] = [], row: [String] = []
        var field = "", quoted = false
        var iterator = text.makeIterator()
        var next = iterator.next()
        while let c = next {
            if Task.isCancelled { return [] }
            next = iterator.next()
            if c == "\"" {
                if quoted && next == "\"" { field.append(c); next = iterator.next() }
                else { quoted.toggle() }
            } else if !quoted && (c == delimiter || c.isNewline) {
                row.append(field.trimmed)
                field = ""
                if c.isNewline {
                    if row.contains(where: { !$0.isEmpty }) { rows.append(row) }
                    row = []
                }
            } else { field.append(c) }
        }
        if !field.isEmpty || !row.isEmpty { rows.append(row + [field.trimmed]) }
        return rows
    }

    static func quantity(_ value: String) -> (Double, String)? {
        let text = value.trimmed.replacingOccurrences(of: ",", with: "").replacingOccurrences(of: "，", with: "")
        let digits = text.prefix { $0.isNumber || $0 == "." }
        guard let number = Double(digits), number.isFinite, number > 0 else { return nil }
        let suffix = String(text.dropFirst(digits.count)).trimmed
        guard suffix.isEmpty || suffix.first?.isLetter == true else { return nil }
        return (number, suffix)
    }

    static func date(_ text: String, date1904: Bool) -> Date? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        if text.count == 8, text.allSatisfy(\.isNumber) {
            return date(String(text.prefix(4)) + "-" + String(text.dropFirst(4).prefix(2)) + "-" + String(text.suffix(2)), date1904: false)
        }
        if let n = Double(text), n >= 0, n < 2958466 {
            let base = date1904 ? DateComponents(year: 1904, month: 1, day: 1)
                : DateComponents(year: 1899, month: 12, day: n < 60 ? 31 : 30)
            return calendar.date(byAdding: .day, value: Int(n), to: calendar.date(from: base)!)
        }
        let parts = text.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }
        guard parts.count >= 3 else { return nil }
        let (year, month, day) = parts[0] >= 1000 ? (parts[0], parts[1], parts[2]) : (parts[2], parts[0], parts[1])
        let components = DateComponents(year: year, month: month, day: day)
        guard (1...9999).contains(year), (1...12).contains(month), (1...31).contains(day),
              components.isValidDate(in: calendar) else { return nil }
        return calendar.date(from: components)
    }

    static func isoDay(_ date: Date) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    static func preview(_ sheet: ImportSheet, _ mapping: OrderMapping) -> ProductionOrder {
        previewOrders(sheet, mapping).orders[0]
    }

    static func previewOrders(_ sheet: ImportSheet, _ mapping: OrderMapping)
        -> (orders: [ProductionOrder], warnings: [String]) {
        let mapping = mapping.upgraded
        var info: [String: String] = [:]
        var detectedPOs = Set<String>()
        let header = sheet.rows.indices.contains(mapping.header) ? sheet.rows[mapping.header] : []
        let poColumns = header.indices.filter { OrderMapping.field(header[$0]) == "PO 号" }
        var orders: [ProductionOrder] = []
        var indices: [String: Int] = [:]
        for row in sheet.rows.prefix(mapping.header) {
            for (i, cell) in row.enumerated() where !cell.isEmpty {
                let parts = cell.split(maxSplits: 1, whereSeparator: { $0 == ":" || $0 == "：" })
                if let label = parts.first, let key = OrderMapping.field(String(label)) {
                    info[key] = parts.count > 1 ? String(parts[1]).trimmed : row.dropFirst(i + 1).first { !$0.isEmpty && $0 != cell }
                    if key == "PO 号", let po = info[key], !po.isEmpty { detectedPOs.insert(po) }
                }
            }
        }
        var po = info["PO 号"] ?? ""
        for row in sheet.rows.dropFirst(mapping.header + 1) {
            func value(_ field: String) -> String {
                guard let i = mapping.columns[field], row.indices.contains(i) else { return "" }
                return row[i].trimmed
            }
            if Task.isCancelled { break }
            for i in poColumns where row.indices.contains(i) && !row[i].trimmed.isEmpty {
                detectedPOs.insert(row[i].trimmed)
            }
            let rowPO = value("PO 号")
            if !rowPO.isEmpty {
                po = rowPO
                detectedPOs.insert(po)
            }
            let model = [value("型号"), value("品名")].filter { !$0.isEmpty }.joined(separator: " ")
            let code = value("料号")
            let size = value("尺码 / 码数")
            let spec = value("规格")
            guard !model.isEmpty || !code.isEmpty || !size.isEmpty || !spec.isEmpty,
                  ![model, code, size, spec, row.first ?? ""].contains(where: { text in
                      let key = text.lowercased().filter { !$0.isWhitespace }
                      return ["合计","总计","小计","total","subtotal","grandtotal"].contains { key.hasPrefix($0) }
                  }), let (number, unit) = quantity(value("订购数")) else { continue }
            if indices[po] == nil {
                indices[po] = orders.count
                orders.append(ProductionOrder(po: po))
            }
            guard let i = indices[po] else { continue }
            if orders[i].client.isEmpty { orders[i].client = value("客户") }
            if orders[i].brand.isEmpty { orders[i].brand = value("品牌") }
            if orders[i].due == nil { orders[i].due = date(value("交付日期"), date1904: sheet.date1904) }
            orders[i].items.append(OrderItem(model: model, code: code, size: size, spec: spec, ordered: number,
                unit: value("单位").isEmpty ? unit : value("单位"), notes: value("备注")))
        }
        if orders.isEmpty { orders.append(ProductionOrder(po: po)) }
        for i in orders.indices {
            if orders[i].client.isEmpty { orders[i].client = info["客户"] ?? "" }
            if orders[i].brand.isEmpty { orders[i].brand = info["品牌"] ?? "" }
            if orders[i].due == nil { orders[i].due = date(info["交付日期"] ?? "", date1904: sheet.date1904) }
        }
        var warnings: [String] = []
        if detectedPOs.count > 1 && !detectedPOs.isSubset(of: Set(orders.map(\.po))) {
            warnings.append("检测到多个 PO，部分订单无法按当前映射拆分，请核对 PO 号列和明细。")
        }
        if orders.count > 1 && indices[""] != nil {
            warnings.append("开头的明细缺少可继承的 PO，已单独列出，请补填。")
        }
        return (orders, warnings)
    }

    private static func run(_ path: String, _ arguments: [String]) throws -> Data {
        try Task.checkCancellation()
        let process = Process(), output = Pipe()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        try process.run()
        var data = Data()
        while true {
            if Task.isCancelled {
                if process.isRunning { process.terminate() }
                output.fileHandleForReading.closeFile()
                throw CancellationError()
            }
            let block = output.fileHandleForReading.availableData
            if block.isEmpty { break }
            data.append(block)
        }
        process.waitUntilExit()
        try Task.checkCancellation()
        guard process.terminationStatus == 0 else { throw BoardError("无法解压工作簿，请确认文件完整且未加密。") }
        return data
    }

    private static func excel(_ url: URL) throws -> [ImportSheet] {
        let temp = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: temp) }
        // Extract only workbook XML to our own paths, never follow archive paths or symlinks.
        let entries = Set(String(decoding: try run("/usr/bin/unzip", ["-Z1", url.path]), as: UTF8.self)
            .split(whereSeparator: \.isNewline).map(String.init))
        func load(_ name: String, shared: [String] = [], dateStyles: Set<Int> = [],
                  date1904: Bool = false) throws -> ExcelXML {
            guard entries.contains(name), !name.contains(where: { "*?[]\\".contains($0) }) else {
                throw BoardError("工作簿缺少 \(name)。")
            }
            let file = temp.appending(path: UUID().uuidString)
            try run("/usr/bin/unzip", ["-p", url.path, name]).write(to: file)
            let reader = ExcelXML()
            reader.shared = shared
            reader.dateStyles = dateStyles
            reader.date1904 = date1904
            guard let parser = XMLParser(contentsOf: file) else { throw BoardError("无法读取工作簿。") }
            parser.delegate = reader
            parser.shouldResolveExternalEntities = false
            let parsed = parser.parse()
            try Task.checkCancellation()
            guard parsed else { throw BoardError("工作表格式错误或数据范围过大。") }
            return reader
        }
        func loadStyles(_ name: String) throws -> Set<Int> {
            guard entries.contains(name), !name.contains(where: { "*?[]\\".contains($0) }) else { return [] }
            let file = temp.appending(path: UUID().uuidString)
            try run("/usr/bin/unzip", ["-p", url.path, name]).write(to: file)
            let reader = ExcelStyles()
            guard let parser = XMLParser(contentsOf: file) else { throw BoardError("无法读取工作簿。") }
            parser.delegate = reader
            parser.shouldResolveExternalEntities = false
            let parsed = parser.parse()
            try Task.checkCancellation()
            guard parsed else { throw BoardError("工作表格式错误或数据范围过大。") }
            return reader.dateStyles
        }
        let book = try load("xl/workbook.xml")
        let rels = try load("xl/_rels/workbook.xml.rels").targets
        let shared = entries.contains("xl/sharedStrings.xml") ? try load("xl/sharedStrings.xml").strings : []
        let dateStyles = try loadStyles("xl/styles.xml")
        return try book.sheets.compactMap { name, id in
            guard let target = rels[id] else { return nil }
            let path = target.hasPrefix("/") ? String(target.dropFirst()) : "xl/" + target
            guard path.hasPrefix("xl/worksheets/") else { return nil }
            let xml = try load(path, shared: shared, dateStyles: dateStyles, date1904: book.date1904)
            return ImportSheet(name: name, rows: try xml.rows(), date1904: book.date1904)
        }
    }
}

private final class ExcelStyles: NSObject, XMLParserDelegate {
    private var formats: [Int: String] = [:]
    private var cellNumFmts: [Int] = []
    private var inCellXfs = false

    var dateStyles: Set<Int> {
        var styles = Set<Int>()
        for (index, id) in cellNumFmts.enumerated() where Self.isDate(id, formats[id]) {
            styles.insert(index)
        }
        return styles
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName: String?, attributes a: [String: String]) {
        switch elementName.split(separator: ":").last {
        case "numFmt":
            if let id = Int(a["numFmtId"] ?? "") { formats[id] = a["formatCode"] ?? "" }
        case "cellXfs": inCellXfs = true
        case "xf":
            if inCellXfs { cellNumFmts.append(Int(a["numFmtId"] ?? "") ?? 0) }
        default: break
        }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?,
                qualifiedName: String?) {
        if elementName.split(separator: ":").last == "cellXfs" { inCellXfs = false }
    }

    private static func isDate(_ id: Int, _ formatCode: String?) -> Bool {
        if (14...22).contains(id) || (27...36).contains(id) || (45...47).contains(id) || (50...58).contains(id) {
            return true
        }
        guard let code = formatCode, !code.isEmpty else { return false }
        var stripped = ""
        var quoted = false, bracketed = false
        for character in code {
            switch character {
            case "\"": quoted.toggle()
            case "[" where !quoted: bracketed = true
            case "]" where !quoted: bracketed = false
            default: if !quoted && !bracketed { stripped.append(character) }
            }
        }
        let lower = stripped.lowercased()
        if lower.contains("y") || lower.contains("d") { return true }
        guard lower.contains("m") else { return false }
        // Month-only formats like "m"/"mmm"; exclude pure numeric/currency codes.
        let allowed = Set("0123456789#?.,%_-+() /$€¥£")
        return !lower.allSatisfy { allowed.contains($0) || $0.isWhitespace }
    }
}

private final class ExcelXML: NSObject, XMLParserDelegate {
    var sheets: [(String, String)] = []
    var targets: [String: String] = [:]
    var shared: [String] = [], strings: [String] = []
    var dateStyles: Set<Int> = []
    var date1904 = false
    private var cells: [Int: [Int: String]] = [:]
    private var row = -1, column = -1
    private var type = "", value = ""
    private var style: Int?
    private var capturing = false
    private var merges: [(Int, Int, Int, Int)] = []

    private func point(_ address: String) -> (Int, Int)? {
        let letters = address.prefix(while: \.isLetter)
        guard (1...3).contains(letters.count), let n = Int(address.dropFirst(letters.count)), (1...1048576).contains(n)
            else { return nil }
        let c = letters.uppercased().utf8.reduce(0) { $0 * 26 + Int($1) - 64 }
        return (1...16384).contains(c) ? (n - 1, c - 1) : nil
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName: String?, attributes a: [String: String]) {
        if Task.isCancelled { parser.abortParsing(); return }
        switch elementName.split(separator: ":").last {
        case "workbookPr": date1904 = ["true","1"].contains(a["date1904"] ?? "")
        case "sheet": sheets.append((a["name"] ?? "工作表", a["r:id"] ?? ""))
        case "Relationship": targets[a["Id"] ?? ""] = a["Target"]
        case "row":
            row = (Int(a["r"] ?? "").flatMap { (1...1048576).contains($0) ? $0 : nil } ?? row + 2) - 1
            column = -1
        case "si": value = ""
        case "c":
            value = ""
            type = a["t"] ?? ""
            style = Int(a["s"] ?? "")
            if let pos = point(a["r"] ?? "") { (row, column) = pos } else { column += 1 }
        case "v","t": capturing = true
        case "mergeCell":
            let parts = (a["ref"] ?? "").split(separator: ":")
            if parts.count == 2, let (r,c) = point(String(parts[0])), let (y,x) = point(String(parts[1])),
               y >= r, x >= c {
                guard (y-r+1)*(x-c+1) <= 500000 else { parser.abortParsing(); return }
                merges.append((r,c,y,x))
            }
        default: break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if capturing { value += string }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName: String?) {
        switch elementName.split(separator: ":").last {
        case "v","t": capturing = false
        case "si": strings.append(value.trimmed)
        case "c":
            if type == "s", let i = Int(value), shared.indices.contains(i) { value = shared[i] }
            if type.isEmpty, let style, dateStyles.contains(style),
               let day = OrderImportParser.date(value.trimmed, date1904: date1904) {
                value = OrderImportParser.isoDay(day)
            }
            if !value.trimmed.isEmpty, column >= 0 { cells[row, default: [:]][column] = value.trimmed }
        default: break
        }
    }

    func rows() throws -> [[String]] {
        for (r,c,y,x) in merges {
            guard let text = cells[r]?[c] else { continue }
            for i in r...y {
                try Task.checkCancellation()
                for j in c...x { cells[i, default: [:]][j] = text }
            }
        }
        return try cells.keys.sorted().map { i in
            try Task.checkCancellation()
            let row = cells[i] ?? [:]
            return (0...(row.keys.max() ?? 0)).map { row[$0] ?? "" }
        }
    }
}
