import Foundation
import Testing
@testable import OrderBoard

struct DeepSeekImportTests {
    private func service(_ content: String, status: Int = 200,
                         base: String = DeepSeekService.defaultURL,
                         inspect: @escaping @Sendable (URLRequest) throws -> Void = { _ in }) -> DeepSeekService {
        DeepSeekService(apiKey: "mock", baseURL: base) { request in
            try inspect(request)
            let data = try JSONSerialization.data(withJSONObject: ["choices": [["message": ["content": content]]]])
            let url = try #require(request.url)
            let response = try #require(HTTPURLResponse(url: url, statusCode: status,
                                                        httpVersion: nil, headerFields: nil))
            return (data, response)
        }
    }

    @Test func compactSheets() {
        let sheets = [
            ImportSheet(name: "A", rows: [[], [" ", ""], [" A ", "", "3", " ", ""], ["", "B"]]),
            ImportSheet(name: "B", rows: [["C\nD", ""]])
        ]
        let text = DeepSeekService.serializeSheets(sheets)
        #expect(text == "### Sheet: A\nA\t\t3\n\tB\n### Sheet: B\nC D")
        let limited = DeepSeekService.serializeSheets(sheets, maxChars: 24)
        #expect(limited.count <= 24)
        #expect(limited.contains("已截断"))
        #expect(DeepSeekService.serializeSheets(sheets, maxChars: text.count) == text)
    }

    @Test func keyPriority() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("deepseek.json")
        func resolve(_ key: String? = nil, env: String = "env") -> DeepSeekKey {
            .resolve(keychain: key, file: file, environment: ["DEEPSEEK_API_KEY": env])
        }
        #expect(resolve(env: "").source == .none)
        #expect(resolve().source == .environment)
        for field in ["apiKey", "api_key"] {
            try Data("{\"\(field)\":\" sk-local1234 \"}".utf8).write(to: file)
            #expect(resolve(" ").source == .localFile)
            #expect(resolve().maskedKey == "sk-****1234")
            #expect(resolve("custom").source == .keychain)
            #expect(resolve("custom").value == "custom")
        }
    }

    @Test func fencedOrder() async throws {
        let api = service("""
        ```json
        {"orders":[{"po":"","client":"C","brand":"B","due":"2026-12-20","notes":"加急","items":[
        {"code":"FX1","spec":"M","ordered":2.5,"unit":"PCS","due":"2026-12-19","notes":"蓝"},
        {"ordered":0,"code":"X"},{"ordered":-1,"spec":"Z"},{"ordered":5,"code":" "}]}],"warnings":["核对"]}
        ```
        """) { request in
            #expect(request.url?.absoluteString == "https://api.deepseek.com/chat/completions")
            #expect(request.httpMethod == "POST")
            #expect(request.timeoutInterval == 90)
            #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer mock")
            let data = try #require(request.httpBody)
            let json = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
            #expect((json["response_format"] as? [String: String])?["type"] == "json_object")
            let messages = try #require(json["messages"] as? [[String: String]])
            let input = try #require(messages.last?["content"])
            #expect(input.contains("按交期拆单") && input.contains("客户甲") && input.contains("品牌乙"))
        }
        let result = try await api.parseOrders("订单", fileName: "PO1", instruction: "按交期拆单",
                                               clients: ["客户甲"], brands: ["品牌乙"])
        #expect(result.orders.count == 1)
        let order = try #require(result.orders.first)
        #expect(order.po == "PO1" && order.client == "C" && order.brand == "B")
        #expect(order.due == OrderImportParser.date("2026-12-20", date1904: false))
        #expect(order.items.count == 1)
        let item = try #require(order.items.first)
        #expect(item.code == "FX1" && item.ordered == 2.5 && item.unit == "PCS")
        #expect(item.due == OrderImportParser.date("2026-12-19", date1904: false))
        #expect(result.warnings.count == 4 && result.warnings.contains("核对"))
    }

    @Test func splitOrders() async throws {
        let api = service("""
        {"orders":[{"po":"A","items":[{"spec":"L","ordered":1}]},
                   {"po":"B","items":[{"code":"Y","ordered":2}]}]}
        """)
        let result = try await api.parseOrders("A B")
        #expect(result.orders.map(\.po) == ["A", "B"])
        #expect(result.orders.map(\.total) == [1, 2])
        #expect(result.warnings.isEmpty)
    }

    @Test(arguments: ["https://example.org/", "https://example.org/v1", "https://example.org/v1/"])
    func connection(base: String) async throws {
        let api = service("{}", base: base) { request in
            let path = base.contains("/v1") ? "/v1/chat/completions" : "/chat/completions"
            #expect(request.url?.path == path)
        }
        try await api.testConnection()
    }

    @Test func failures() async throws {
        do {
            _ = try await service("", status: 401).parseOrders("test")
            Issue.record("应报告 HTTP 错误")
        } catch {
            #expect(error.localizedDescription.contains("401"))
        }
        await #expect(throws: BoardError.self) {
            try await service(#"{"orders":[{"items":[{"ordered":0}]}]}"#).parseOrders("test")
        }
    }

    @Test func looseTypesAndTruncation() async throws {
        let api = service("""
        结果如下：
        {"po":20260415,"client":"客户A","items":[{"code":1001,"spec":"L","ordered":"1,200 PCS"}],"warnings":"单条提示"}
        """)
        let result = try await api.parseOrders("raw")
        #expect(result.orders.count == 1)
        let order = try #require(result.orders.first)
        #expect(order.po == "20260415" && order.client == "客户A")
        let item = try #require(order.items.first)
        #expect(item.code == "1001" && item.ordered == 1200 && item.unit == "PCS")
        #expect(result.warnings == ["单条提示"])

        let truncated = DeepSeekService(apiKey: "mock") { request in
            let body: [String: Any] = ["choices": [["finish_reason": "length", "message": ["content": "{\"orders\":["]]]]
            let data = try JSONSerialization.data(withJSONObject: body)
            let url = try #require(request.url)
            let response = try #require(HTTPURLResponse(url: url, statusCode: 200,
                                                        httpVersion: nil, headerFields: nil))
            return (data, response)
        }
        do {
            _ = try await truncated.parseOrders("big")
            Issue.record("应报告截断错误")
        } catch {
            #expect(error.localizedDescription.contains("截断"))
        }
    }

    @Test func chunkingAndMergeAcrossSheets() async throws {
        var rows: [[String]] = [["PO: PO-99", "客户: 甲方"], ["型号", "规格", "订购数"]]
        for i in 1...12 {
            rows.append(["SKU-\(i)", "M", "\(i * 10)"])
        }
        let sheet = ImportSheet(name: "订单", rows: rows)
        let chunks = DeepSeekService.chunkSheets([sheet], maxRowsPerChunk: 5, maxCharsPerChunk: 5000)
        #expect(chunks.count == 3)
        #expect(chunks[0].contains("PO: PO-99") && chunks[0].contains("SKU-1") && !chunks[0].contains("SKU-6"))
        #expect(chunks[1].contains("表头参考") && chunks[1].contains("SKU-6") && !chunks[1].contains("SKU-11"))
        #expect(chunks[2].contains("SKU-11") && chunks[2].contains("SKU-12"))

        let merged = DeepSeekService.mergeOrders([
            [ProductionOrder(po: "PO-99", client: "甲方", items: [OrderItem(code: "A", ordered: 10)])],
            [ProductionOrder(po: "po-99", client: "", brand: "B1", items: [OrderItem(code: "B", ordered: 20)])],
            [ProductionOrder(po: "PO-100", client: "乙方", items: [OrderItem(code: "C", ordered: 30)])]
        ])
        #expect(merged.count == 2)
        #expect(merged[0].po == "PO-99" && merged[0].brand == "B1" && merged[0].items.count == 2)
        #expect(merged[1].po == "PO-100" && merged[1].items.count == 1)

        let multiSheetAPI = DeepSeekService(apiKey: "mock") { request in
            let reqBody = try #require(request.httpBody)
            let json = try #require(try JSONSerialization.jsonObject(with: reqBody) as? [String: Any])
            let messages = try #require(json["messages"] as? [[String: String]])
            let content = messages.last?["content"] ?? ""
            let reply: String
            if content.contains("Sheet: 空说明") {
                reply = #"{"orders":[]}"#
            } else if content.contains("SKU-1\t") {
                reply = #"{"orders":[{"po":"PO-99","client":"甲方","items":[{"code":"SKU-1","ordered":10}]}]}"#
            } else {
                reply = #"{"orders":[{"po":"PO-99","items":[{"code":"SKU-2","ordered":20}]}]}"#
            }
            let data = try JSONSerialization.data(withJSONObject: ["choices": [["message": ["content": reply]]]])
            let url = try #require(request.url)
            let response = try #require(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil))
            return (data, response)
        }
        let parsed = try await multiSheetAPI.parseSheets([
            ImportSheet(name: "S1", rows: [["型号", "数量"], ["SKU-1", "10"]]),
            ImportSheet(name: "S2", rows: [["型号", "数量"], ["SKU-2", "20"]]),
            ImportSheet(name: "空说明", rows: [["说明文字"]])
        ])
        #expect(parsed.orders.count == 1)
        #expect(parsed.orders[0].po == "PO-99")
        #expect(parsed.orders[0].items.map(\.code) == ["SKU-1", "SKU-2"])
    }

    @Test func localGroupsAndInheritsPO() {
        let sheet = ImportSheet(name: "订单", rows: [
            ["PO: A"], ["PO", "型号", "数量", "客户"], ["", "X", "2", "甲"],
            ["B", "Y", "3", "乙"], ["", "Z", "5"], ["A", "W", "7"]
        ])
        var mapping = OrderMapping.detect(sheet)
        let result = OrderImportParser.previewOrders(sheet, mapping)
        #expect(result.orders.map(\.po) == ["A", "B"])
        #expect(result.orders.map(\.client) == ["甲", "乙"])
        #expect(result.orders.map(\.total) == [9, 8])
        #expect(result.warnings.isEmpty)
        mapping.columns["PO 号"] = nil
        #expect(!OrderImportParser.previewOrders(sheet, mapping).warnings.isEmpty)
    }

    @Test func conflictingCustomersAndBrandsStaySeparate() {
        var warnings: [String] = []
        let orders = DeepSeekService.mergeOrders([
            [ProductionOrder(po: "A", client: "Alpha", brand: "X")],
            [ProductionOrder(po: "a", client: "Beta", brand: "X")],
            [ProductionOrder(po: "A", client: " ALPHA ", brand: "Y")],
            [ProductionOrder(po: "A", client: " beta ", brand: "x", notes: "第二单")],
            [ProductionOrder(po: "A", client: "Beta", brand: "X", due: Date())]
        ], splitByDue: true, warnings: &warnings)
        #expect(orders.count == 4)
        #expect(orders[1].notes == "第二单")
        #expect(warnings.first?.contains("客户或品牌冲突") == true)
    }

    private func dueVaryingService() -> DeepSeekService {
        DeepSeekService(apiKey: "mock") { request in
            let data = try #require(request.httpBody)
            let body = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
            let messages = try #require(body["messages"] as? [[String: String]])
            let content = messages.last?["content"] ?? ""
            let reply = content.contains("Sheet: A")
                ? #"{"orders":[{"po":"P-1","due":"2026-10-09","items":[{"code":"A","ordered":10}]}]}"#
                : #"{"orders":[{"po":"p-1","due":"2096-11-01","items":[{"code":"B","ordered":20}]}]}"#
            let payload = try JSONSerialization.data(withJSONObject: ["choices": [["message": ["content": reply]]]])
            let url = try #require(request.url)
            let response = try #require(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil))
            return (payload, response)
        }
    }

    @Test func samePOChunksWithDifferentDueMergeByDefault() async throws {
        let sheets = [
            ImportSheet(name: "A", rows: [["型号", "数量"], ["A", "10"]]),
            ImportSheet(name: "B", rows: [["型号", "数量"], ["B", "20"]])
        ]
        let parsed = try await dueVaryingService().parseSheets(sheets)
        #expect(parsed.orders.count == 1)
        let order = try #require(parsed.orders.first)
        #expect(order.items.map(\.code) == ["A", "B"])
        #expect(order.total == 30)
        #expect(order.due == OrderImportParser.date("2026-10-09", date1904: false))
        #expect(parsed.warnings.contains { $0.contains("同 PO") && $0.contains("多个交期") })

        let early = OrderImportParser.date("2026-10-09", date1904: false)
        let late = OrderImportParser.date("2096-11-01", date1904: false)
        var warnings: [String] = []
        let withMissingDue = DeepSeekService.mergeOrders([
            [ProductionOrder(po: "P-9", due: late, items: [OrderItem(code: "A", ordered: 1)])],
            [ProductionOrder(po: "p-9", items: [OrderItem(code: "B", ordered: 2)])],
            [ProductionOrder(po: "P-9", due: early, items: [OrderItem(code: "C", ordered: 3)])]
        ], warnings: &warnings)
        #expect(withMissingDue.count == 1)
        #expect(withMissingDue.first?.due == early)
        #expect(withMissingDue.first?.total == 6)
        #expect(warnings.filter { $0.contains("多个交期") }.count == 1)
    }

    @Test func splitByDueInstructionKeepsSeparateOrders() async throws {
        let sheets = [
            ImportSheet(name: "A", rows: [["型号", "数量"], ["A", "10"]]),
            ImportSheet(name: "B", rows: [["型号", "数量"], ["B", "20"]])
        ]
        let parsed = try await dueVaryingService().parseSheets(sheets, instruction: "请按交期拆单")
        #expect(parsed.orders.count == 2)
        #expect(parsed.orders.map(\.total).sorted() == [10, 20])
        #expect(!parsed.warnings.contains { $0.contains("多个交期") })
    }

    @Test func headerlessChunksKeepEveryRow() {
        let rows = (1...12).map { ["Z-\($0)", "100"] }
        let chunks = DeepSeekService.chunkSheets([ImportSheet(name: "S", rows: rows)], maxRowsPerChunk: 5)
        let lines = chunks.flatMap { $0.components(separatedBy: "\n").dropFirst() }
        #expect(lines == rows.map { $0.joined(separator: "\t") })
    }

    @Test func partialFailureProgressAndRetry() async throws {
        actor Recorder {
            var values: [Int] = []
            func record(_ n: Int) { values.append(n) }
        }
        let recorder = Recorder()
        let api = service(#"{"orders":[{"po":"P","items":[{"code":"A","ordered":1}]}]}"#) { request in
            if String(decoding: request.httpBody ?? Data(), as: UTF8.self).contains("Sheet: bad") {
                throw BoardError("网络异常")
            }
        }
        let result = try await api.parseSheets(["ok", "bad", "last"].map { ImportSheet(name: $0, rows: [["1"]]) }) { n, total in
            #expect(total == 3)
            await recorder.record(n)
        }
        #expect(await recorder.values == [0, 1, 2, 3])
        #expect(result.orders.first?.total == 2)
        #expect(result.failures.map(\.index) == [1])
        #expect(result.failures.first?.message.contains("网络异常") == true)
        let retry = service(#"{"orders":[{"po":"P","items":[{"code":"B","ordered":2}]}]}"#) { request in
            #expect(String(decoding: request.httpBody ?? Data(), as: UTF8.self).contains("Sheet: bad"))
        }
        let recovered = try await retry.retryFailed(result)
        #expect(recovered.failures.isEmpty)
        #expect(recovered.orders.first?.items.map(\.code) == ["A", "B"])
        #expect(recovered.orders.first?.items.map(\.ordered) == [2, 2])
    }

    @Test func uncodedModelAndSizeRemainSeparate() async throws {
        let api = service("""
        {"orders":[{"po":"P1","items":[
          {"model":"FX1","ordered":1},
          {"model":"FX1","size":"L","ordered":2},
          {"size":"42码","ordered":3}
        ]}]}
        """)
        let result = try await api.parseOrders("raw")
        #expect(result.orders.first?.items.map(\.title) == ["FX1", "FX1 · L", "42码"])
    }

    @Test func sameCodeItemsMergeWithinSingleParse() async throws {
        let api = service("""
        {"orders":[{"po":"P1","items":[
          {"model":"FX1 后胸壳","code":"Ab-1","spec":"红","ordered":2,"unit":"PCS","due":"2026-12-20","notes":"加急"},
          {"size":"SM/MD","code":" ab-1 ","spec":"蓝","ordered":3,"unit":"pcs","due":"2026-12-18","notes":"加急"},
          {"code":"AB-1","spec":"红","ordered":4,"unit":"PCS","due":"2026-12-25","notes":"补货"},
          {"code":"","spec":"X","ordered":1},
          {"code":"","spec":"X","ordered":2},
          {"code":"C-2","spec":"S","ordered":5,"unit":"SET","due":"2026-12-22"},
          {"code":" c - 2 ","spec":"S","ordered":1,"unit":"BOX"}
        ]}]}
        """)
        let result = try await api.parseOrders("raw")
        let order = try #require(result.orders.first)
        #expect(order.items.count == 4)

        let merged = try #require(order.items.first)
        #expect(merged.code == "Ab-1")
        #expect(merged.model == "FX1 后胸壳" && merged.size == "SM/MD")
        #expect(merged.ordered == 9)
        #expect(merged.spec == "红 / 蓝")
        #expect(merged.unit == "PCS")
        #expect(merged.due == OrderImportParser.date("2026-12-18", date1904: false))
        #expect(merged.notes == "加急；补货")

        #expect(order.items[1].code.isEmpty && order.items[1].ordered == 1)
        #expect(order.items[2].code.isEmpty && order.items[2].ordered == 2)

        let setItem = try #require(order.items.last)
        #expect(setItem.code == "C-2" && setItem.ordered == 6 && setItem.unit == "SET")
        #expect(result.warnings.contains { $0.contains("料号 C-2 存在不同单位") && $0.contains("SET / BOX") })
    }

    @Test func sameCodeMergedAcrossChunks() async throws {
        let api = DeepSeekService(apiKey: "mock") { request in
            let reqBody = try #require(request.httpBody)
            let json = try #require(try JSONSerialization.jsonObject(with: reqBody) as? [String: Any])
            let messages = try #require(json["messages"] as? [[String: String]])
            let content = messages.last?["content"] ?? ""
            let reply: String
            if content.contains("SKU-1") {
                reply = #"{"orders":[{"po":"PO-9","items":[{"code":"SKU-1","spec":"M","ordered":10,"due":"2026-12-20"}]}]}"#
            } else {
                reply = #"{"orders":[{"po":"PO-9","items":[{"code":" sku-1 ","spec":"L","ordered":5,"due":"2026-12-18"}]}]}"#
            }
            let data = try JSONSerialization.data(withJSONObject: ["choices": [["message": ["content": reply]]]])
            let url = try #require(request.url)
            let response = try #require(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil))
            return (data, response)
        }
        let parsed = try await api.parseSheets([
            ImportSheet(name: "S1", rows: [["型号", "数量"], ["SKU-1", "10"]]),
            ImportSheet(name: "S2", rows: [["型号", "数量"], ["sku-1", "5"]])
        ])
        #expect(parsed.orders.count == 1)
        let order = try #require(parsed.orders.first)
        #expect(order.items.count == 1)
        let item = try #require(order.items.first)
        #expect(item.code == "SKU-1" && item.ordered == 15)
        #expect(item.spec == "M / L")
        #expect(item.due == OrderImportParser.date("2026-12-18", date1904: false))
    }
}

extension DeepSeekImportTests {
    @Test func shipmentMatchingAndFiltering() async throws {
        let order = ProductionOrder(po: "P1", client: "甲", brand: "品牌A", items: [
            OrderItem(id: "first", code: "ABC", spec: "M", ordered: 20, unit: "PCS", produced: 5),
            OrderItem(id: "second", code: "ABC", spec: "L", ordered: 10)
        ])
        let api = service("""
        ```json
        {"batchNumber":123,"shippedAt":"2026-12-14","notes":"加急","warnings":"核对","lines":[
        {"itemID":"first","quantity":"3 PCS","po":"p1","notes":"包装","confidence":"high"},
        {"itemID":"foreign","code":" ＡＢＣ ","spec":"l","quantity":2},
        {"code":"abc","spec":"M","quantity":1},
        {"code":"ABC","quantity":4},{"itemID":"unknown","spec":"XXL","quantity":5},
        {"quantity":0},{"quantity":-1},{"quantity":true},{"quantity":"NaN"},
        {"po":"P2","itemID":"first","quantity":8}]}
        ```
        """) { request in
            let data = try #require(request.httpBody)
            let body = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
            let messages = try #require(body["messages"] as? [[String: String]])
            let input = try #require(messages.last?["content"])
            for token in ["P1", "甲", "品牌A", "first", "second", "remaining", "produced", "shipped",
                          "ordered", "出货.csv", "双转 PCS", "原始明细"] {
                #expect(input.contains(token))
            }
        }
        let result = try await api.parseShipmentText("原始明细", order: order, fileName: "出货.csv", instruction: "双转 PCS")
        let lines = result.shipment.lines
        #expect(result.shipment.batchNumber == "123")
        #expect(result.shipment.shippedAt == OrderImportParser.date("2026-12-14", date1904: false))
        #expect(result.shipment.notes == "加急")
        #expect(lines.map(\.matchedItemID) == ["first", "second", "first", nil, nil])
        #expect(lines.allSatisfy { $0.included })
        #expect(lines.first?.unit == "PCS")
        #expect(lines.first?.notes == "包装")
        #expect(lines.first?.confidence == "high")
        #expect(result.warnings.count == 6)
        #expect(result.warnings.last?.contains("P2") == true)
        var drafts = lines.map(ShipmentDraftLine.init)
        #expect(!ShipmentReview(drafts, order: order).valid)
        drafts[3].included = false
        drafts[4].included = false
        drafts[2].amount = "4"
        let review = ShipmentReview(drafts, order: order)
        #expect(review.valid && review.shortage == 4)
        #expect(review.total == 9)
        drafts[2].amount = "18"
        #expect(ShipmentReview(drafts, order: order).excessive == ["first"])
        drafts[2].amount = "nan"
        #expect(!ShipmentReview(drafts, order: order).valid)
    }

    @Test func shipmentSheetRetryPreservesOrderAndWarnings() async throws {
        let api = service(#"{"batchNumber":"A","lines":[{"code":"X","quantity":1}],"warnings":["核对"]}"#) { request in
            if String(decoding: request.httpBody ?? Data(), as: UTF8.self).contains("Sheet: bad") {
                throw BoardError("网络异常")
            }
        }
        let sheets = ["first", "bad", "last"].map { ImportSheet(name: $0, rows: [["数据"]]) }
        let result = try await api.parseShipmentSheets(sheets, order: ProductionOrder(po: "PO"))
        #expect(result.failures.map(\.index) == [1])
        #expect(result.shipment.lines.count == 2)
        let retry = service("""
        {"batchNumber":"B","shippedAt":"2026-12-12","notes":"补充","lines":[{"quantity":2}],"warnings":["核对","提示"]}
        """) { request in
            #expect(String(decoding: request.httpBody ?? Data(), as: UTF8.self).contains("Sheet: bad"))
        }
        let recovered = try await retry.retryFailedShipment(result) { _, total in #expect(total == 1) }
        #expect(recovered.failures.isEmpty)
        #expect(recovered.shipment.lines.map(\.quantity) == [1, 2, 1])
        #expect(recovered.shipment.lines.first?.id == result.shipment.lines.first?.id)
        #expect(recovered.shipment.batchNumber == "A")
        #expect(recovered.shipment.shippedAt != nil)
        #expect(recovered.shipment.notes == "补充")
        #expect(recovered.warnings == ["核对", "提示"])
    }
}

extension DeepSeekImportTests {
    @Test func shipmentMatchesMultiplePOsAndFiltersUnknownPOs() async throws {
        let first = ProductionOrder(po: "P1", items: [OrderItem(id: "a", code: "X", ordered: 6, produced: 3)])
        let second = ProductionOrder(po: "P2", items: [
            OrderItem(id: "b", code: "X", ordered: 8, produced: 1),
            OrderItem(id: "c", code: "Y", ordered: 4)
        ])
        let orders = [second, first]
        let api = service("""
        {"lines":[
          {"po":"P1","itemID":"a","quantity":2},
          {"po":"ｐ２","orderID":"wrong","itemID":"a","code":" x ","quantity":3},
          {"po":"P3","itemID":"a","code":"X","quantity":1},
          {"code":"X","quantity":4}
        ]}
        """) { request in
            let input = String(decoding: request.httpBody ?? Data(), as: UTF8.self)
            #expect(input.contains(first.id) && input.contains(second.id))
            #expect(input.contains("当前默认订单 PO：P1"))
        }
        let result = try await api.parseShipmentText("多 PO", orders: orders, defaultOrderID: first.id)
        let lines = result.shipment.lines
        #expect(lines.map(\.matchedOrderID) == [first.id, second.id, first.id])
        #expect(lines.map(\.matchedItemID) == ["a", "b", "a"])
        #expect(result.warnings == ["PO P3 未找到对应进行中订单，已过滤"])
        let rows = lines.map(ShipmentDraftLine.init)
        let review = ShipmentReview(rows, orders: orders)
        #expect(review.valid && review.orderIDs.count == 2)
        #expect(review.total == 9 && review.shortage == 5)

        let ambiguous = service(#"{"lines":[{"code":"X","quantity":1},{"code":"Y","quantity":1}]}"#)
        let fallback = try await ambiguous.parseShipmentText("无 PO", orders: orders)
        #expect(fallback.shipment.lines.map(\.matchedItemID) == [nil, "c"])
    }
}
