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
}
