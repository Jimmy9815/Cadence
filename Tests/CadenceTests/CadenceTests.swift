import AppKit
import Foundation
import SQLite3
import Testing
@testable import Cadence

private struct Path: DatabasePathProvider {
    let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    func databaseURL() -> URL { root.appending(path: "test.sqlite") }
}

private func fixture(_ body: (Path, Database, Card) throws -> Void) throws {
    let path = Path()
    defer { try? FileManager.default.removeItem(at: path.root) }
    let db = try Database(path)
    let stage = try #require(db.snapshot().stages.first)
    try body(path, db, Card(boardID: stage.boardID, stageID: stage.id, title: "样品 'A'"))
}

@Test func seedAndReopen() throws {
    try fixture { path, db, card in
        let original = try db.snapshot()
        #expect(original.boards.map(\.name) == ["主看板", "量产看板"])
        #expect(original.stages.filter { $0.boardID == card.boardID }.map(\.name) == ["询价/打样", "生产中", "待出货", "已完成"])
        #expect(original.stages.filter(\.done).map(\.order) == [3, 3])
        var edited = card
        edited.client = "客户"
        edited.notes = "第一行\n第二行"
        edited.tags = ["金属", "蓝色"]
        edited.priority = .urgent
        edited.due = Date(timeIntervalSince1970: 1800000000)
        try db.save(edited)
        let data = try Database(path).snapshot()
        #expect(data.boards.count == 2)
        #expect(data.stages.count == 8)
        let saved = try #require(data.cards.first)
        #expect(saved.id == edited.id)
        #expect(saved.title == edited.title)
        #expect(saved.client == edited.client)
        #expect(saved.tags == edited.tags)
        #expect(saved.priority == .urgent)
        #expect(saved.notes == edited.notes)
        #expect(saved.due == edited.due)
    }
}

@Test func boardsAndStages() throws {
    try fixture { _, db, card in
        let board = Board(name: "新看板", order: 1)
        try db.create(board)
        try db.rename(board, to: "其他")
        var stage = Stage(boardID: board.id, name: "运输中", order: 4)
        try db.save(stage)
        stage.name = "发货"
        try db.save(stage)
        let data = try db.snapshot()
        #expect(data.boards.last?.name == "其他")
        #expect(data.stages.last?.name == "发货")
        var invalid = card
        invalid.stageID = stage.id
        #expect(throws: BoardError.self) { try db.save(invalid) }
        try db.remove(stage)
        #expect(try db.snapshot().stages.count == 12)
    }
}

@Test func stageRemovalReportsOrderCountsAndProtectsLastStage() throws {
    try fixture { _, db, card in
        let stages = try db.snapshot().stages.filter { $0.boardID == card.boardID }
        let stage = try #require(stages.first)
        func expectFailure(_ message: String) throws {
            do {
                try db.remove(stage)
                Issue.record("不应删除阶段")
            } catch let error as BoardError {
                #expect(error.message == message)
            }
        }

        try db.save(card)
        try expectFailure("该阶段仍有 1 单进行中订单，请先移出。")
        for title in ["归档一", "归档二"] {
            try db.save(Card(boardID: card.boardID, stageID: stage.id, title: title, archived: true))
        }
        try expectFailure("该阶段仍有 1 单进行中及 2 单归档订单，请先移出。")
        try db.delete(card)
        try expectFailure("该阶段仍有 2 单归档订单，请先移出。")
        // A legacy board without a completion column still needs one ordinary stage.
        var legacy = try db.snapshot()
        legacy.stages.removeAll { $0.boardID == card.boardID && $0.done }
        try db.restore(from: legacy)
        for other in stages.dropFirst() where !other.done { try db.remove(other) }
        try expectFailure("请至少保留一个阶段。")
        #expect(try db.snapshot().cards.count == 2)
    }
}

@Test func stageRemovalCountsAutomaticallyArchivedOrders() throws {
    try fixture { _, db, original in
        let done = try #require(db.snapshot().stages.first { $0.boardID == original.boardID && $0.done })
        var card = original
        try db.save(Stage(boardID: original.boardID, name: "其他完成", order: 4, done: true))
        card.stageID = done.id
        try db.save(card, now: Date(timeIntervalSince1970: 0))
        do {
            try db.remove(done)
            Issue.record("不应删除含自动归档订单的阶段")
        } catch let error as BoardError {
            #expect(error.message == "该阶段仍有 1 单归档订单，请先移出。")
        }
    }
}

@Test func sampleSubtitleSkipsMissingFields() {
    var card = Card(boardID: "sample", stageID: "stage", title: "款式")
    #expect(CardLinks.subtitle(card, stage: nil).isEmpty)
    card.client = "客户"
    card.brand = "  "
    #expect(CardLinks.subtitle(card, stage: "打样") == "客户 · 打样")
    card.brand = "品牌"
    let due = Date(timeIntervalSince1970: 1800000000)
    card.due = due
    #expect(CardLinks.subtitle(card, stage: "打样") == "客户 · 品牌 · 打样 · " + due.formatted(date: .numeric, time: .omitted))
}

@Test func moveArchiveRestoreDelete() throws {
    try fixture { _, db, original in
        var card = original
        try db.save(card)
        let stage = try db.snapshot().stages[1]
        card.stageID = stage.id
        try db.save(card)
        #expect(try db.snapshot().cards.first?.stageID == stage.id)
        card.archived = true
        try db.save(card)
        #expect(try db.snapshot().cards.first?.archived == true)
        #expect(throws: BoardError.self) { try db.remove(stage) }
        card.archived = false
        try db.save(card)
        #expect(try db.snapshot().cards.first?.archived == false)
        try db.delete(card)
        try db.remove(stage)
        #expect(try db.snapshot().cards.isEmpty)
    }
}

@Test func checklistAndRollback() throws {
    try fixture { _, db, original in
        var card = original
        card.items = [CheckItem(title: "确认"), CheckItem(title: "复查")]
        try db.save(card)
        #expect(try db.snapshot().cards.first?.items.map(\.title) == ["确认", "复查"])
        card.items[1].done = true
        card.items[1].title = "复核"
        card.items.removeFirst()
        try db.save(card)
        let item = try #require(db.snapshot().cards.first?.items.first)
        #expect(item.done && item.title == "复核")
        card.items.append(item)
        card.title = "无法提交"
        #expect(throws: BoardError.self) { try db.save(card) }
        let saved = try #require(db.snapshot().cards.first)
        #expect(saved.title == original.title)
        #expect(saved.items.map(\.id) == [item.id])
        try db.delete(card)
        #expect(try db.snapshot().cards.isEmpty)
    }
}

@Test func urgency() throws {
    for n in [-20, -1, 0, 1, 2] { #expect(Urgency(days: n) == .critical) }
    for n in 3...5 { #expect(Urgency(days: n) == .soon) }
    #expect(Urgency(days: 6) == .later)
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .gmt
    let now = Date(timeIntervalSince1970: 86399)
    #expect(now.addingTimeInterval(2).daysLeft(from: now, calendar: calendar) == 1)
    #expect(now.daysLeft(from: now.addingTimeInterval(2), calendar: calendar) == -1)
}

@Test func bookmarksAndBackup() throws {
    try fixture { path, db, original in
        let url = path.root.appending(path: "跟进.txt")
        try Data("记录".utf8).write(to: url)
        var folder = try Attachment(url: path.root)
        folder.project = true
        var card = original
        card.files = [try Attachment(url: url), folder]
        card.archived = true
        card.items = [CheckItem(title: "交货", done: true)]
        try db.save(card)
        let data = try Database(path).snapshot()
        let files = try #require(data.cards.first?.files)
        #expect(files.count == 2)
        let file = try #require(files.first { !$0.directory })
        #expect(file.bookmark == card.files[0].bookmark)
        #expect(try file.resolve().resolvingSymlinksInPath().path == url.resolvingSymlinksInPath().path)
        #expect(files.contains { $0.project && $0.directory })
        let backup = path.root.appending(path: "backup.json")
        try data.export(to: backup)
        let copy = try JSONDecoder().decode(Snapshot.self, from: Data(contentsOf: backup))
        #expect(copy.boards.first?.id == card.boardID)
        #expect(copy.stages.count == 8)
        let decoded = try #require(copy.cards.first)
        #expect(decoded.archived)
        #expect(decoded.items.first?.done == true)
        #expect(decoded.files.map(\.bookmark) == files.map(\.bookmark))
        try db.delete(card)
        #expect(FileManager.default.fileExists(atPath: url.path))
    }
}

@Test func attachmentResolvesPathFallbackForCrossPlatformBookmark() throws {
    try fixture { path, _, _ in
        let url = path.root.appending(path: "跨端附件.txt")
        try Data("ok".utf8).write(to: url)
        let crossPlatform = Attachment(
            name: url.lastPathComponent,
            path: url.path,
            bookmark: Data(url.path.utf8),
            directory: false
        )
        #expect(try crossPlatform.resolve().resolvingSymlinksInPath().path == url.resolvingSymlinksInPath().path)
    }
}

@Test func agentOrderLifecycle() throws {
    try fixture { _, db, original in
        func run(_ args: String...) throws -> Data {
            try OrderCLI.Request(args).execute(db)
        }
        let boards = try JSONSerialization.jsonObject(with: run("boards")) as? [String: Any]
        #expect((boards?["stages"] as? [Any])?.count == 8)
        let output = try run("create", "--title", original.title, "--client", "李", "--brand", " Kempa ", "--priority", "urgent",
                             "--tags", "红，蓝", "--due", "2028-02-29", "--add-item", "验收")
        let card = try #require(db.snapshot().cards.first)
        let json = try JSONSerialization.jsonObject(with: output) as? [String: Any]
        #expect(json?["id"] as? String == card.id)
        #expect(json?["due"] as? String == "2028-02-29")
        #expect(json?["brand"] as? String == "Kempa")
        #expect(card.tags == ["红", "蓝"])
        let item = try #require(card.items.first)
        _ = try run("update", card.id, "--done", item.id, "--due", "none")
        let next = try db.snapshot().stages[1]
        _ = try run("move", card.id, "--stage", next.id)
        let saved = try #require(db.snapshot().cards.first)
        #expect(saved.stageID == next.id)
        #expect(saved.items.first?.done == true)
        #expect(saved.brand == "Kempa")
        #expect(saved.client == "李" && saved.priority == .urgent && saved.due == nil)
        _ = try run("archive", card.id)
        #expect(try run("list") == Data("[]".utf8))
        let result = try run("list", "--search", "kempa", "--status", "archived")
        #expect(String(decoding: result, as: UTF8.self).contains(card.id))
        _ = try run("restore", card.id)
        #expect(try db.snapshot().cards.first?.archived == false)
    }
}

@Test func agentRejectsAmbiguousAndInvalidWrites() throws {
    try fixture { _, db, card in
        try db.save(card)
        let other = Board(name: "其他", order: 1)
        try db.create(other)
        let stage = try #require(db.snapshot().stages.first { $0.boardID == other.id })
        for args in [
            ["create","--title","未指定看板"],
            ["move",card.id,"--stage",stage.id],
            ["update",card.id,"--client","修改","--due","2026-02-29"],
            ["update",card.id,"--title","   "],
            ["update",card.id,"--client","A","--client","B"],
            ["archive","unknown"], ["delete",card.id], ["list","--unknown","x"]
        ] {
            #expect(throws: BoardError.self) { _ = try OrderCLI.Request(args).execute(db) }
        }
        let data = try db.snapshot()
        #expect(data.cards.count == 1)
        #expect(data.cards.first?.client == "")
        #expect(data.cards.first?.stageID == card.stageID)
    }
}

@Test func agentAndEditorConflict() throws {
    try fixture { path, db, original in
        var card = original
        card.files = [try Attachment(url: path.root)]
        try db.applyDraft(card, isNew: true)
        let draft = try #require(db.snapshot().cards.first)
        let version = try db.dataVersion()
        let external = try Database(path)
        let data = try OrderCLI.Request(["update", card.id, "--client", "新客户"]).execute(external)
        #expect(!String(decoding: data, as: UTF8.self).contains("bookmark"))
        #expect(try db.dataVersion() != version)
        #expect(throws: BoardError.self) { try db.applyDraft(draft) }
        #expect(throws: BoardError.self) { try db.applyDraft(draft, deleting: true) }
        let current = try #require(db.snapshot().cards.first)
        #expect(current.client == "新客户")
        #expect(current.files.first?.bookmark == card.files.first?.bookmark)
        try db.applyDraft(current)
    }
}

@MainActor @Test func externalCardRefresh() throws {
    try fixture { path, db, _ in
        let store = Store(path)
        #expect(store.active.isEmpty)
        _ = try OrderCLI.Request(["create", "--title", "样鞋", "--brand", "Kempa"]).execute(db)
        store.refreshIfChanged()
        let card = try #require(store.active.first)
        #expect(card.brand == "Kempa")
        _ = try OrderCLI.Request(["update", card.id, "--brand", "新品牌"]).execute(db)
        store.refreshIfChanged()
        #expect(store.active.first?.brand == "新品牌")
    }
}

@Test func editorDraftChanges() {
    var original = Card(boardID: "board", stageID: "stage", title: "订单")
    original.tags = ["设计", "打样"]
    var draft = original
    draft.title += " "
    draft.tags = Card.parseTags("设计, 打样，")
    #expect(draft.preparedForSave(pendingItem: " ") == original)
    draft.tags.removeLast()
    #expect(draft.preparedForSave() != original)
    draft.tags = original.tags
    let saved = draft.preparedForSave(pendingItem: " 跟进 ")
    #expect(saved.items.map(\.title) == ["跟进"])
    #expect(draft.items.isEmpty)
    draft.notes = "备注"
    #expect(draft != original)
    draft.notes = ""
    #expect(draft.preparedForSave() == original)
    draft.items = saved.items
    draft.items[0].done = true
    #expect(draft.preparedForSave() != saved)
}

@Test @MainActor func dragTargetsOnlyVisibleLaneAreas() {
    let drag = CardDrag()
    drag.size = CGSize(width: 500, height: 400)
    drag.lanes = ["first": CGRect(x: -50, y: 20, width: 260, height: 360),
                  "second": CGRect(x: 224, y: 20, width: 300, height: 360)]
    #expect(drag.destination(at: CGPoint(x: 100, y: 100)) == "first")
    #expect(drag.destination(at: CGPoint(x: 225, y: 100)) == "second")
    #expect(drag.destination(at: CGPoint(x: 218, y: 100)) == nil)
    #expect(drag.destination(at: CGPoint(x: -5, y: 100)) == nil)
    #expect(drag.destination(at: CGPoint(x: 510, y: 100)) == nil)
    #expect(drag.destination(at: CGPoint(x: 300, y: 10)) == nil)
}

@Test func orderNameOptions() {
    let names = ["  星辰 ", "星辰", " ", "Blue Sky", "Sky"]
    let all = NameOptions(names, query: " ")
    #expect(Set(all.matches) == ["星辰", "Blue Sky", "Sky"])
    #expect(all.matches.count == 3)
    #expect(all.submitted == nil)
    let found = NameOptions(names, query: " sky ")
    #expect(found.matches == ["Blue Sky", "Sky"])
    #expect(found.creation == nil)
    #expect(found.submitted == "Sky")
    let new = NameOptions(names, query: " 星 ")
    #expect(new.matches == ["星辰"])
    #expect(new.creation == "星")
    #expect(new.submitted == "星")
    #expect(NameOptions([], query: "首个品牌").submitted == "首个品牌")
}

@Test func nameByteLimit() throws {
    let full = "一二三四五六AB"
    #expect(NameOptions([], query: "  " + full + " ").submitted == full)
    #expect(NameOptions([], query: String(repeating: "a", count: 20)).creation != nil)
    #expect(NameOptions([], query: String(repeating: "😀", count: 5)).byteCount == 20)
    for long in ["一二三四五六七", full + "A", String(repeating: "😀", count: 6)] {
        let options = NameOptions([long], query: long)
        #expect(options.overLimit)
        #expect(options.creation == nil && options.submitted == nil && options.matches.isEmpty)
    }
    try fixture { _, db, original in
        var card = original
        card.client = full
        card.brand = full
        try db.save(card)
        for key in ["--client", "--brand"] {
            let request = try OrderCLI.Request(["update", card.id, key, full + "a"])
            #expect(throws: BoardError.self) { try request.execute(db) }
        }
        let saved = try #require(db.snapshot().cards.first)
        #expect(saved.client == full && saved.brand == full)
    }
}

@Test func boardAndStageCharacterLimits() throws {
    try fixture { _, db, card in
        let name = String(repeating: "板", count: 15)
        let board = Board(name: name, order: 1)
        try db.create(board)
        #expect(throws: BoardError.self) { try db.rename(board, to: name + "A") }
        #expect(throws: BoardError.self) { try db.create(Board(name: name + "A", order: 2)) }
        var stage = Stage(boardID: card.boardID, name: "一二三四五六七八", order: 5)
        try db.save(stage)
        stage.name += "九"
        #expect(throws: BoardError.self) { try db.save(stage) }
        let data = try db.snapshot()
        #expect(data.boards.count == 3)
        #expect(data.boards.last?.name == name)
        #expect(data.stages.first { $0.id == stage.id }?.name == "一二三四五六七八")
    }
}

@Test func orderCharacterLimitsAcrossInputs() throws {
    try fixture { _, db, original in
        let full = String(repeating: "字", count: 49) + "👩‍💻"
        let tag = String(repeating: "签", count: 10)
        var card = original
        card.title = full
        card.notes = String(repeating: full, count: 20)
        card.tags = Card.parseTags(" \(tag)，小样,\(tag)")
        card = card.preparedForSave(pendingItem: full)
        try db.save(card)
        for (flag, value) in [("--title", full + "X"), ("--tags", "小样，" + tag + "X"), ("--add-item", full + "X")] {
            let request = try OrderCLI.Request(["update", card.id, flag, value])
            #expect(throws: BoardError.self) { try request.execute(db) }
        }
        let saved = try #require(db.snapshot().cards.first)
        #expect(saved.tags == [tag, "小样", tag])
        #expect(saved.notes == card.notes)
        #expect(saved.title == full && saved.items.count == 1)
        var edited = saved
        edited.items[0].title += "X"
        #expect(throws: BoardError.self) { try db.applyDraft(edited) }
        #expect(throws: BoardError.self) {
            try db.applyDraft(saved.preparedForSave(pendingItem: full + "X"))
        }
    }
}

@Test func tagPickerSearchCreationAndLimits() {
    let names = ["打样", "打样", "VIP", "已打样"]
    let search = TagOptions(names: names, selected: ["新标签"], query: "打样")
    #expect(Set(search.matches) == ["打样", "已打样"])
    #expect(search.matches.count == 2)
    #expect(search.additions == ["打样"])
    let tags = TagOptions(names: names, selected: ["新标签"], query: "")
    #expect(tags.matches.contains("新标签"))
    #expect(tags.additions.isEmpty)
    let batch = TagOptions(names: names, selected: ["打样"], query: "vip，打样, 紧急，紧急")
    #expect(batch.additions == ["VIP", "紧急"])
    #expect(TagOptions(names: names, selected: ["VIP"], query: "vip").additions.isEmpty)
    #expect(TagOptions(names: names, selected: ["vip"], query: "VIP").additions.isEmpty)
    #expect(TagOptions.contains("VIP", in: ["vip"]))
    #expect(TagOptions.toggling("VIP", in: ["打样", "vip"]) == ["打样"])
    let full = String(repeating: "签", count: 10)
    #expect(TagOptions(names: [], selected: [], query: full).additions == [full])
    let invalid = TagOptions(names: [], selected: [], query: "打样，" + full + "签")
    #expect(invalid.invalid != nil && invalid.additions.isEmpty)
}

@Test func tagMultiSelectionRoundTrip() throws {
    try fixture { _, db, original in
        var draft = original
        for tag in ["打样", "复核", "加急", "复核"] {
            draft.tags = TagOptions.toggling(tag, in: draft.tags)
        }
        #expect(draft.preparedForSave() != original)
        try db.applyDraft(draft.preparedForSave(), isNew: true)
        var saved = try #require(db.snapshot().cards.first)
        #expect(saved.tags == ["打样", "加急"])
        saved.tags = []
        try db.applyDraft(saved.preparedForSave())
        #expect(try db.snapshot().cards.first?.tags == [])
    }
}

@Test func removeTagFromLibraryAcrossBoardsAndArchive() throws {
    try fixture { _, db, original in
        let other = Board(name: "其他看板", order: 1)
        try db.create(other)
        let otherStage = try #require(db.snapshot().stages.first { $0.boardID == other.id })

        var first = original
        first.tags = ["蓝色", "VIP", "金属"]
        try db.save(first)
        var archived = original
        archived.id = UUID().uuidString
        archived.tags = ["vip", "红色"]
        archived.archived = true
        try db.save(archived)
        var elsewhere = original
        elsewhere.id = UUID().uuidString
        elsewhere.boardID = other.id
        elsewhere.stageID = otherStage.id
        elsewhere.tags = ["Vip"]
        try db.save(elsewhere)
        var untouched = original
        untouched.id = UUID().uuidString
        untouched.tags = ["金属"]
        try db.save(untouched)

        let before = try db.snapshot()
        let stamps = Dictionary(uniqueKeysWithValues: before.cards.map { ($0.id, $0.updated) })
        try db.removeTag("vIp")
        let after = try db.snapshot()
        func tags(_ id: String) -> [String]? { after.cards.first { $0.id == id }?.tags }
        #expect(tags(first.id) == ["蓝色", "金属"])
        #expect(tags(archived.id) == ["红色"])
        #expect(tags(elsewhere.id) == [])
        #expect(tags(untouched.id) == ["金属"])
        for card in after.cards { #expect(card.updated == stamps[card.id]) }
    }
}

@Test func removeClientAndBrandFromLibrary() throws {
    try fixture { _, db, original in
        var first = original
        first.client = "星辰"
        first.brand = "Kempa"
        try db.save(first)
        var second = original
        second.id = UUID().uuidString
        second.client = "其他"
        second.brand = "Kempa"
        second.archived = true
        try db.save(second)
        var padded = original
        padded.id = UUID().uuidString
        padded.client = " 星辰 "
        padded.brand = "其他"
        padded.archived = true
        try db.save(padded)
        var similar = original
        similar.id = UUID().uuidString
        similar.client = "星辰二"
        similar.brand = "Kempa二"
        try db.save(similar)

        let before = try db.snapshot()
        let stamps = Dictionary(uniqueKeysWithValues: before.cards.map { ($0.id, $0.updated) })

        try db.removeClient("星辰 ")
        var after = try db.snapshot()
        func card(_ id: String) -> Card? { after.cards.first { $0.id == id } }
        #expect(card(first.id)?.client == "")
        #expect(card(padded.id)?.client == "")
        #expect(card(second.id)?.client == "其他")
        #expect(card(similar.id)?.client == "星辰二")

        #expect(card(first.id)?.brand == "")
        #expect(card(padded.id)?.brand == "")
        #expect(card(second.id)?.brand == "Kempa")
        #expect(card(similar.id)?.brand == "Kempa二")

        try db.removeBrand("Kempa")
        after = try db.snapshot()
        #expect(card(first.id)?.brand == "")
        #expect(card(second.id)?.brand == "")
        #expect(card(padded.id)?.brand == "")
        #expect(card(similar.id)?.brand == "Kempa二")
        for entry in after.cards { #expect(entry.updated == stamps[entry.id]) }
    }
}

@Test func uncategorizedFilterMatchesEmptyFieldsOnly() {
    var card = Card(boardID: "board", stageID: "stage", title: "未分类")
    #expect(BoardFilter.matches(card, client: BoardFilter.uncategorized))
    #expect(BoardFilter.matches(card, brand: BoardFilter.uncategorized))
    #expect(BoardFilter.matches(card, tag: BoardFilter.uncategorized))
    #expect(BoardFilter.matches(card))

    card.client = "客户"
    card.brand = "品牌"
    card.tags = ["标签"]
    #expect(!BoardFilter.matches(card, client: BoardFilter.uncategorized))
    #expect(!BoardFilter.matches(card, brand: BoardFilter.uncategorized))
    #expect(!BoardFilter.matches(card, tag: BoardFilter.uncategorized))
    #expect(BoardFilter.matches(card, client: "客户", brand: "品牌", tag: "标签"))
    #expect(!BoardFilter.matches(card, tag: "其他"))
    #expect(BoardFilter.matches(card, client: "", brand: "", tag: ""))

    var whitespace = Card(boardID: "board", stageID: "stage", title: "空白")
    whitespace.client = "  "
    #expect(BoardFilter.matches(whitespace, client: BoardFilter.uncategorized))
}

@Test func legacyOversizedCardRemainsMovableAndArchivable() throws {
    try fixture { path, db, original in
        let longTitle = String(repeating: "旧", count: 60)
        let longClient = "LegacyClientExceeding20Bytes"
        let longBrand = "LegacyBrandExceeding20Bytes"
        let longTag = String(repeating: "标", count: 15)
        let longItem = String(repeating: "事", count: 60)
        var handle: OpaquePointer?
        #expect(sqlite3_open(path.databaseURL().path, &handle) == SQLITE_OK)
        defer { sqlite3_close(handle) }
        let cardSQL = """
        INSERT INTO cards (id,board_id,column_id,title,client_name,due_date,priority,tags_json,
            notes,is_archived,sort_order,created_at,updated_at,brand)
        VALUES('\(original.id)','\(original.boardID)','\(original.stageID)','\(longTitle)','\(longClient)',
            NULL,'medium','["\(longTag)"]','',0,0,1000,1000,'\(longBrand)');
        INSERT INTO checklist_items VALUES('item-legacy','\(original.id)','\(longItem)',0,0);
        """
        #expect(sqlite3_exec(handle, cardSQL, nil, nil, nil) == SQLITE_OK)

        let stages = try db.snapshot().stages
        var legacy = try #require(db.snapshot().cards.first)
        legacy.stageID = stages[1].id
        legacy.archived = true
        legacy.notes = "补记"
        try db.applyDraft(legacy)

        var updated = try #require(db.snapshot().cards.first)
        #expect(updated.stageID == stages[1].id && updated.archived && updated.notes == "补记")

        var badTitle = updated
        badTitle.title += "X"
        #expect(throws: BoardError.self) { try db.applyDraft(badTitle) }

        var badTag = updated
        badTag.tags.append(String(repeating: "新", count: 11))
        #expect(throws: BoardError.self) { try db.applyDraft(badTag) }

        var badClient = updated
        badClient.client += "1"
        #expect(throws: BoardError.self) { try db.applyDraft(badClient) }

        var badItem = updated
        badItem.items[0].title += "X"
        #expect(throws: BoardError.self) { try db.applyDraft(badItem) }

        updated.archived = false
        updated.title = "已修正标题"
        try db.applyDraft(updated)
        #expect(try db.snapshot().cards.first?.title == "已修正标题")
    }
}

@Test func stageCardsSortByNewestNearestOrMostUrgent() {
    let start = Date(timeIntervalSince1970: 1000)
    func card(_ title: String, _ created: Double, _ due: Double?, _ priority: Priority) -> Card {
        Card(boardID: "board", stageID: "stage", title: title, due: due.map { start.addingTimeInterval($0) },
             priority: priority, created: start.addingTimeInterval(created))
    }
    let cards = [card("A", 2, 10, .urgent), card("B", 4, nil, .low), card("C", 1, 20, .high),
                 card("D", 3, 10, .medium), card("E", 5, nil, .urgent)]
    #expect(CardSort.created.ordered(cards).map(\.title) == ["E", "B", "D", "A", "C"])
    #expect(CardSort.due.ordered(cards).map(\.title) == ["D", "A", "C", "E", "B"])
    #expect(CardSort.priority.ordered(cards).map(\.title) == ["E", "A", "C", "D", "B"])
}

@Test @MainActor func onlySuccessfulDropIntoDoneLaunchesFirework() throws {
    try fixture { path, db, card in
        try db.save(card)
        let store = Store(path)
        let drag = CardDrag()
        let done = try #require(store.stages.first { $0.done })
        let other = store.stages[1]
        let initial = try #require(store.active.first)
        drag.drop(initial, into: other.id, store: store)
        #expect(drag.launch == nil)
        drag.drop(initial, into: done.id, store: store)
        #expect(store.error != nil)
        #expect(drag.launch == nil)
        let moved = try #require(store.active.first)
        drag.drop(moved, into: done.id, store: store)
        drag.reset()
        #expect(drag.launch?.stageID == done.id)
        let completed = try #require(store.active.first)
        #expect(completed.stageID == done.id)
        drag.launch = nil
        drag.drop(completed, into: done.id, store: store)
        drag.drop(completed, into: other.id, store: store)
        #expect(drag.launch == nil)
    }
}

@MainActor @Test func defaultBoardProtectionAndRemoval() throws {
    try fixture { path, db, card in
        let first = try #require(db.snapshot().boards.first)
        #expect(try db.snapshot().defaultBoardID == first.id)
        try db.save(card)
        var archived = Card(boardID: first.id, stageID: card.stageID, title: "归档")
        archived.archived = true
        try db.save(archived)
        let second = Board(name: "新默认", order: 1)
        try db.create(second)
        #expect(throws: BoardError.self) { try db.remove(first) }
        #expect(try db.snapshot().cards.count == 2)
        try db.setDefault(second)
        let store = Store(path)
        #expect(store.selected == second.id)
        store.selected = first.id
        #expect(store.change { try $0.remove(first) })
        #expect(store.selected == second.id)
        #expect(store.data.cards.isEmpty)
        #expect(store.stages.map(\.boardID) == Array(repeating: second.id, count: 4))
        #expect(try db.snapshot().boards.filter { $0.kind == .sample }.map(\.id) == [second.id])
        #expect(throws: BoardError.self) { try db.remove(second) }
    }
}

@Test func migrationDatesOnlyUnarchivedCompletedCards() throws {
    try fixture { path, db, original in
        let stages = try db.snapshot().stages
        let done = try #require(stages.first { $0.done })
        var active = original
        active.stageID = done.id
        try db.save(active)
        var manual = Card(boardID: done.boardID, stageID: done.id, title: "历史归档")
        manual.archived = true
        try db.save(manual)

        var handle: OpaquePointer?
        try #require(sqlite3_open(path.databaseURL().path, &handle) == SQLITE_OK)
        defer { sqlite3_close(handle) }
        let downgrade = """
        ALTER TABLE cards DROP COLUMN restored_at;
        ALTER TABLE cards DROP COLUMN completed_at;
        """
        try #require(sqlite3_exec(handle, downgrade, nil, nil, nil) == SQLITE_OK)

        let cards = try Database(path).snapshot().cards
        let migrated = try #require(cards.first { $0.id == active.id })
        let archived = try #require(cards.first { $0.id == manual.id })
        #expect(!migrated.archived && migrated.completedAt != nil)
        #expect(archived.archived && archived.completedAt == nil)
    }
}

@MainActor
@Test func storePersistsManualArchiveOfAutoArchivedCard() throws {
    try fixture { path, db, original in
        var card = original
        let stages = try db.snapshot().stages
        card.stageID = try #require(stages.first { $0.done }).id
        let completed = try #require(Calendar.current.date(byAdding: .day, value: -40, to: Date()))
        try db.save(card, now: completed)
        let store = Store(path)
        let automatic = try #require(store.data.cards.first)
        try #require(automatic.autoArchived)
        try #require(store.update(automatic, archived: true))
        for days in [15, 60] {
            try db.setArchiveDays(days, boardID: card.boardID)
            let saved = try #require(Database(path).snapshot().cards.first)
            #expect(saved.archived && !saved.autoArchived)
        }
    }
}

@Test func completionAgingAndRestore() throws {
    try fixture { path, db, original in
        let stages = try db.snapshot().stages
        let done = try #require(stages.first { $0.done })
        let start = Calendar.current.startOfDay(for: Date())
        func day(_ n: Int) -> Date { Calendar.current.date(byAdding: .day, value: n, to: start)! }
        var card = original
        card.stageID = done.id
        try db.save(card, now: start)
        card = try #require(db.snapshot().cards.first)
        #expect(card.completedAt == start)
        #expect(!card.isEarlier(at: day(6)))
        #expect(card.isEarlier(at: day(7)))
        card.notes = "补记"
        try db.save(card, now: day(11))
        #expect(try !db.snapshot(now: day(29)).cards[0].archived)
        card = try #require(db.snapshot(now: day(30)).cards.first)
        #expect(card.archived && card.autoArchived)
        #expect(card.completedAt == start)
        #expect(card.matches("补记"))
        card.restore()
        try db.save(card, now: day(31))
        card = try #require(Database(path).snapshot(now: day(90)).cards.first)
        #expect(!card.archived && !card.isEarlier(at: day(90)))
        #expect(card.completedAt == start)
        card.stageID = original.stageID
        try db.save(card, now: day(91))
        card = try #require(db.snapshot().cards.first)
        #expect(card.completedAt == nil && card.restoredAt == nil)
        card.stageID = done.id
        try db.save(card, now: day(92))
        #expect(try db.snapshot().cards[0].completedAt == day(92))
    }
}

@Test func archivePeriodIsPerBoardAndPreservesManualArchive() throws {
    try fixture { path, db, original in
        let other = Board(name: "其他", order: 1)
        try db.create(other)
        var card = original
        let stages = try db.snapshot().stages
        card.stageID = try #require(stages.first { $0.done && $0.boardID == card.boardID }).id
        try db.save(card, now: Calendar.current.date(byAdding: .day, value: -16, to: Date())!)
        try db.setArchiveDays(15, boardID: card.boardID)
        let snapshot = try Database(path).snapshot()
        #expect(snapshot.boards.map(\.archiveDays) == [15, 30, 30])
        #expect(snapshot.cards[0].autoArchived)
        #expect(throws: BoardError.self) { try db.setArchiveDays(0, boardID: card.boardID) }
        try db.setArchiveDays(60, boardID: card.boardID)
        #expect(try !db.snapshot().cards[0].archived)
        card.archived = true
        try db.save(card)
        let manual = try #require(db.snapshot().cards.first)
        #expect(manual.archived && !manual.autoArchived)
    }
}

@Test func legacyBoardMigrationIsIdempotent() throws {
    let path = Path()
    defer { try? FileManager.default.removeItem(at: path.root) }
    try FileManager.default.createDirectory(at: path.root, withIntermediateDirectories: true)
    var handle: OpaquePointer?
    try #require(sqlite3_open(path.databaseURL().path, &handle) == SQLITE_OK)
    defer { sqlite3_close(handle) }
    let sql = """
    CREATE TABLE boards(id TEXT PRIMARY KEY,name TEXT NOT NULL,sort_order INTEGER,created_at REAL);
    CREATE TABLE columns(id TEXT PRIMARY KEY,board_id TEXT REFERENCES boards(id),name TEXT NOT NULL,
        sort_order INTEGER,is_done_column INTEGER,UNIQUE(board_id,id));
    CREATE TABLE cards(id TEXT PRIMARY KEY,board_id TEXT NOT NULL,column_id TEXT NOT NULL,title TEXT NOT NULL,
        client_name TEXT,due_date REAL,priority TEXT,tags_json TEXT,notes TEXT,is_archived INTEGER,
        sort_order INTEGER,created_at REAL,updated_at REAL,FOREIGN KEY(board_id,column_id) REFERENCES columns(board_id,id));
    INSERT INTO boards VALUES('old','原看板',7,100);
    INSERT INTO columns VALUES('stage','old','打样',0,0);
    INSERT INTO cards VALUES('card','old','stage','旧样品','客户',NULL,'medium','[]','资料',1,0,100,200);
    """
    try #require(sqlite3_exec(handle, sql, nil, nil, nil) == SQLITE_OK)
    let first = try Database(path).snapshot()
    let reopened = try Database(path).snapshot()
    #expect(first.boards.map(\.id) == reopened.boards.map(\.id))
    #expect(reopened.boards.map(\.kind) == [.sample, .production])
    #expect(reopened.defaultBoardID == "old")
    #expect(reopened.cards.count == 1)
    let card = try #require(reopened.cards.first)
    #expect(card.id == "card" && card.boardID == "old" && card.stageID == "stage")
    #expect(card.archived && card.notes == "资料" && card.updated.timeIntervalSince1970 == 200)
    let production = try #require(reopened.boards.first { $0.kind == .production })
    let stages = reopened.stages.filter { $0.boardID == production.id }
    #expect(stages.map(\.name) == ["待排产", "生产中", "待出货", "已完成"])
    #expect(stages.filter(\.done).map(\.name) == ["已完成"])
}

@Test func sampleLinksPersistAndCascade() throws {
    try fixture { path, db, sample in
        try db.save(sample)
        let second = Board(name: "其他样品", order: 2)
        try db.create(second)
        let data = try db.snapshot()
        let stage = try #require(data.stages.first { $0.boardID == second.id })
        let archived = Card(boardID: second.id, stageID: stage.id, title: "历史样品", archived: true)
        try db.save(archived)
        let production = try #require(data.boards.first { $0.kind == .production })
        let target = try #require(data.stages.first { $0.boardID == production.id })
        var draft = Card(boardID: production.id, stageID: target.id, title: "量产")
        draft.linkedCardIDs = [archived.id, sample.id, sample.id]
        try db.applyDraft(draft, isNew: true)
        func reload() throws -> Card {
            try #require(Database(path).snapshot().cards.first { $0.id == draft.id })
        }
        draft = try reload()
        #expect(draft.linkedCardIDs == [archived.id, sample.id])
        let url = path.root.appending(path: "backup.json")
        try db.snapshot().export(to: url)
        let backup = try JSONDecoder().decode(Snapshot.self, from: Data(contentsOf: url))
        #expect(backup.cards.first { $0.id == draft.id }?.linkedCardIDs == [archived.id, sample.id])
        #expect(backup.boards.first { $0.id == production.id }?.kind == .production)
        draft.linkedCardIDs.removeLast()
        try db.applyDraft(draft)
        draft = try reload()
        #expect(draft.linkedCardIDs == [archived.id])
        try db.delete(archived)
        #expect(try reload().linkedCardIDs.isEmpty)
        draft.notes = "删除样品前已打开"
        try db.applyDraft(draft)
        #expect(try reload().linkedCardIDs.isEmpty)
    }
}

@Test func legacyJSONDefaults() throws {
    func legacy<T: Codable>(_ value: T, removing keys: String...) throws -> T {
        let encoded = try JSONEncoder().encode(value)
        var object = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        for key in keys { object.removeValue(forKey: key) }
        return try JSONDecoder().decode(T.self, from: JSONSerialization.data(withJSONObject: object))
    }
    let board = try legacy(Board(name: "旧", order: 0), removing: "kind", "archiveDays")
    let card = try legacy(Card(boardID: board.id, stageID: "s"), removing: "linkedCardIDs", "brand", "autoArchived")
    #expect(board.archiveDays == 7 && card.brand.isEmpty && !card.autoArchived)
    #expect(board.kind == .sample && card.linkedCardIDs.isEmpty)
}

@MainActor @Test func boardNavigationKeepsSelectionsAndArchivesSeparate() throws {
    try fixture { path, _, _ in
        let store = Store(path)
        @MainActor func archiveCard() throws -> String {
            let stage = try #require(store.stages.first)
            let card = Card(boardID: store.selected, stageID: stage.id, title: "归档", archived: true)
            try #require(store.change { try $0.applyDraft(card, isNew: true) })
            return card.id
        }
        try #require(store.createBoard(name: "样品二"))
        let sample = store.selected
        let a = try archiveCard()
        store.selectBoard(store.boards[1])
        #expect(store.archived.isEmpty)
        try #require(store.createBoard(name: "量产二"))
        let production = store.selected
        let b = try archiveCard()
        #expect(store.boards.map(\.kind) == [.sample, .production, .custom, .custom])
        store.section = .orders
        store.selectBoard(store.boards[2])
        #expect(store.section == .boards)
        #expect(store.selected == sample && store.archived.map(\.id) == [a])
        store.selectBoard(store.boards[3])
        #expect(store.selected == production && store.archived.map(\.id) == [b])
    }
}

@MainActor
private func withPreferences(_ test: (UserDefaults, AppPreferences) throws -> Void) throws {
    let suite = "Cadence.Tests." + UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    try test(defaults, AppPreferences(defaults: defaults))
}

@Test @MainActor func preferenceDefaultsAndPersistence() throws {
    try withPreferences { defaults, p in
        #expect(p.appearance == .system)
        #expect(p.appearance.colorScheme == nil)
        #expect(p.defaultSection == .boards)
        #expect(p.globalHotkeyEnabled && p.showMenuBarExtra && p.notificationsEnabled)
        #expect(p.reminderLeadDays == 0 && p.menuBarUpcomingDays == 7)
        p.appearance = .dark
        p.defaultSection = .orders
        p.globalHotkeyEnabled = false
        p.showMenuBarExtra = false
        p.notificationsEnabled = false
        p.reminderLeadDays = 3
        p.menuBarUpcomingDays = 14
        let restored = AppPreferences(defaults: defaults)
        #expect(restored.appearance.colorScheme == .dark)
        #expect(restored.defaultSection == .orders)
        defaults.set("production", forKey: "defaultSection")
        #expect(AppPreferences(defaults: defaults).defaultSection == .boards)
        #expect(!restored.globalHotkeyEnabled && !restored.showMenuBarExtra && !restored.notificationsEnabled)
        #expect(restored.reminderLeadDays == 3 && restored.menuBarUpcomingDays == 14)
    }
}

@Test @MainActor func invalidPreferencesFallBack() throws {
    try withPreferences { defaults, p in
        p.reminderLeadDays = -1
        p.menuBarUpcomingDays = 20
        #expect(p.reminderLeadDays == 0 && p.menuBarUpcomingDays == 7)
        defaults.set("settings", forKey: "defaultSection")
        defaults.set("auto", forKey: "appearance")
        defaults.set(2, forKey: "reminderLeadDays")
        defaults.set(1, forKey: "menuBarUpcomingDays")
        let restored = AppPreferences(defaults: defaults)
        #expect(restored.appearance == .system && restored.defaultSection == .boards)
        #expect(restored.reminderLeadDays == 0 && restored.menuBarUpcomingDays == 7)
    }
}

@Test func reminderMorningAndFallback() throws {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = try #require(TimeZone(identifier: "America/New_York"))
    func date(_ day: Int, _ hour: Int) throws -> Date {
        try #require(calendar.date(from: DateComponents(year: 2026, month: 3, day: day, hour: hour)))
    }
    let due = try date(10, 18)
    let morning = try date(10, 9)
    for days in [0, 1, 3, 7] {
        let target = try date(10 - days, 9)
        let plan = ReminderSchedule.plan(for: due, leadDays: days, now: try date(1, 8), calendar: calendar)
        #expect(plan?.date == target)
        #expect(plan?.title == (days == 0 ? "订单今日到期" : "订单还有 \(days) 天到期"))
        #expect(ReminderSchedule.plan(for: due, leadDays: days, now: morning, calendar: calendar) == nil)
        if days > 0 {
            let fallback = ReminderSchedule.plan(for: due, leadDays: days, now: target, calendar: calendar)
            #expect(fallback?.date == morning && fallback?.title == "订单今日到期")
        }
    }
}

@Test @MainActor func draftGuardControlsWindowCloseAndApplicationQuit() throws {
    try fixture { path, _, _ in
        let app = NSApplication.shared
        let store = Store(path)
        let delegate = AppDelegate()
        delegate.store = store
        let window = NSWindow(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: true)
        let view = BoardWindowGuard.GuardView()
        view.proxy.store = store
        window.contentView = view
        #expect(window.delegate === view.proxy)
        #expect(window.delegate?.windowShouldClose?(window) == true)
        #expect(delegate.applicationShouldTerminate(app) == .terminateNow)
        for allowed in [false, true] {
            store.unsavedDraftGuard = { allowed }
            #expect(window.delegate?.windowShouldClose?(window) == allowed)
            #expect(delegate.applicationShouldTerminate(app) == (allowed ? .terminateNow : .terminateCancel))
        }
        window.contentView = nil
        #expect(window.delegate !== view.proxy)
    }
}

@Test @MainActor func startupWorkspaceAndSettingsNavigation() throws {
    try withPreferences { _, p in
        try fixture { path, db, _ in
            p.defaultSection = .orders
            let store = Store(path, preferences: p)
            let production = try #require(store.boards.last)
            #expect(store.section == .orders && production.kind == .production)
            store.showingSettings = true
            store.selectBoard(production)
            #expect(!store.showingSettings && store.selected == production.id)
            store.showingSettings = true
            store.section = .orders
            #expect(!store.showingSettings)
            p.defaultSection = .boards
            try db.setDefault(production)
            let reopened = Store(path, preferences: p)
            #expect(reopened.section == .boards && reopened.selected == production.id)
        }
    }
}

@Test @MainActor func menuBarRangeIncludesOverdueAndBoundary() throws {
    try withPreferences { _, p in
        try fixture { path, db, card in
            for days in [-1, 3, 4, 7, 14, 15] {
                var item = card
                item.id = UUID().uuidString
                item.title = String(days)
                item.due = Calendar.current.date(byAdding: .day, value: days, to: .now)
                try db.save(item)
            }
            let store = Store(path, preferences: p)
            for days in [3, 7, 14] {
                p.menuBarUpcomingDays = days
                let expected = [-1, 3, 4, 7, 14, 15].filter { $0 <= days }.map(String.init)
                #expect(store.menuBarUpcoming.map(\.title) == expected)
            }
        }
    }
}

@Test func protectsOnlyCompletionStagePerBoard() throws {
    try fixture { _, db, card in
        let done = try #require(db.snapshot().stages.first { $0.boardID == card.boardID && $0.done })
        do {
            try db.remove(done)
            Issue.record("唯一完成阶段不应被删除")
        } catch let error as BoardError {
            #expect(error.message == "请至少保留一个完成阶段。")
        }
        let extra = Stage(boardID: card.boardID, name: "已结案", order: 4, done: true)
        try db.save(extra)
        try db.remove(done)
        #expect(throws: BoardError.self) { try db.remove(extra) }
    }
}

@Test func deletedDraftCannotRecreateOrder() throws {
    try fixture { path, db, card in
        try db.applyDraft(card, isNew: true)
        let draft = try #require(db.snapshot().cards.first)
        #expect(throws: BoardError.self) { try db.applyDraft(draft, isNew: true) }
        try Database(path).delete(draft)
        do {
            try db.applyDraft(draft, isNew: false)
            Issue.record("不应恢复已删除订单")
        } catch let error as BoardError {
            #expect(error.message == "原订单已被删除，无法保存修改。")
        }
        #expect(try db.snapshot().cards.isEmpty)
    }
}

@Test func backupRestoresAllFieldsAndRollsBackFailures() throws {
    try fixture { path, db, sample in
        let initial = try db.snapshot()
        let board = try #require(initial.boards.first { $0.kind == .production })
        let done = try #require(initial.stages.first { $0.boardID == board.id && $0.done })
        try db.setDefault(board)
        try db.setArchiveDays(15, boardID: board.id)
        try db.save(sample)
        let old = Date(timeIntervalSince1970: 1600000000)
        let order = Card(boardID: board.id, stageID: done.id, title: "量产", client: "客户", brand: "品牌",
                         due: old, priority: .urgent, tags: ["标签"], notes: "备注", order: -1,
                         items: [CheckItem(title: "已确认", done: true)], files: [try Attachment(url: path.root)],
                         linkedCardIDs: [sample.id])
        try db.save(order, now: old)
        var restored = Card(boardID: board.id, stageID: done.id, title: "已恢复")
        try db.save(restored, now: old)
        restored = try #require(db.snapshot().cards.first { $0.id == restored.id })
        restored.restore()
        try db.save(restored)
        let json = path.root.appending(path: "backup.json")
        try db.snapshot().export(to: json)
        let bytes = try Data(contentsOf: json)
        let backup = try JSONDecoder().decode(Snapshot.self, from: bytes)
        #expect(backup.cards.first?.autoArchived == true)
        try fixture { destination, target, _ in
            let previous = try target.snapshot()
            try target.restore(from: backup, keepingBackup: true)
            let copy = destination.databaseURL().appendingPathExtension("bak")
            var handle: OpaquePointer?
            defer { sqlite3_close(handle) }
            try #require(sqlite3_open_v2(copy.path, &handle, SQLITE_OPEN_READONLY, nil) == SQLITE_OK)
            var statement: OpaquePointer?
            defer { sqlite3_finalize(statement) }
            try #require(sqlite3_prepare_v2(handle, "SELECT board_id FROM default_board", -1, &statement, nil) == SQLITE_OK)
            try #require(sqlite3_step(statement) == SQLITE_ROW)
            #expect(String(cString: sqlite3_column_text(statement, 0)) == previous.defaultBoardID)

            let reopened = try Database(destination)
            let output = destination.root.appending(path: "restored.json")
            func checkUnchanged() throws {
                try reopened.snapshot().export(to: output)
                #expect(try Data(contentsOf: output) == bytes)
            }
            try checkUnchanged()
            var invalid = backup
            invalid.cards[0].linkedCardIDs = [order.id]
            #expect(throws: BoardError.self) { try reopened.restore(from: invalid) }
            invalid.cards[0].linkedCardIDs = ["missing"]
            #expect(throws: BoardError.self) { try reopened.restore(from: invalid) }
            invalid = backup
            invalid.cards[0].stageID = sample.stageID
            #expect(throws: BoardError.self) { try reopened.restore(from: invalid) }
            try checkUnchanged()

            // Force a failure after the deletes and inserts to exercise actual SQLite rollback.
            var writer: OpaquePointer?
            defer { sqlite3_close(writer) }
            try #require(sqlite3_open(destination.databaseURL().path, &writer) == SQLITE_OK)
            let sql = "CREATE TRIGGER fail_link BEFORE INSERT ON card_links BEGIN SELECT RAISE(ABORT,'test'); END"
            try #require(sqlite3_exec(writer, sql, nil, nil, nil) == SQLITE_OK)
            var changed = backup
            changed.boards[0].name = "不应保留"
            #expect(throws: BoardError.self) { try reopened.restore(from: changed) }
            try checkUnchanged()
        }
    }
}

@Test func cliSampleLinksRoundTrip() throws {
    struct Output: Decodable {
        let id: String
        let linkedCardIDs: [String]
    }
    try fixture { _, db, sample in
        let board = try #require(db.snapshot().boards.first { $0.kind == .production })
        let second = Card(boardID: sample.boardID, stageID: sample.stageID, title: "样品二")
        try db.save(sample)
        try db.save(second)
        func run(_ args: [String]) throws -> Output {
            try JSONDecoder().decode(Output.self, from: OrderCLI.Request(args).execute(db))
        }
        let created = try run(["create", "--board", board.id, "--title", "量产", "--samples", sample.id])
        #expect(created.linkedCardIDs == [sample.id])
        let ids = [sample.id, second.id]
        let update = ["update", created.id, "--samples"]
        #expect(try run(update + [ids.joined(separator: ",")]).linkedCardIDs == ids)
        #expect(try run(["get", created.id]).linkedCardIDs == ids)
        let list = try OrderCLI.Request(["list", "--board", board.id]).execute(db)
        #expect(try JSONDecoder().decode([Output].self, from: list).first?.linkedCardIDs == ids)
        #expect(throws: BoardError.self) { try run(update + ["missing"]) }
        #expect(throws: BoardError.self) { try run(update + [created.id]) }
        #expect(try run(["update", sample.id, "--links", [created.id, second.id].joined(separator: ",")]).linkedCardIDs.contains(second.id))
        #expect(try run(["get", created.id]).linkedCardIDs == ids)
        #expect(try run(update + ["none"]).linkedCardIDs.isEmpty)
    }
}

@Test @MainActor func customBoardLifecycle() throws {
    try fixture { path, db, _ in
        let store = Store(path)
        store.section = .orders
        try #require(store.createBoard(name: "刀模"))
        let board = try #require(store.board)
        #expect(board.kind == .custom && store.section == .boards)
        #expect(store.stages.map(\.name) == ["准备中", "生产中", "待出货", "已完成"])
        #expect(store.stages.map(\.done) == [false, false, false, true])
        for stage in store.stages.dropLast() { try db.remove(stage) }
        let done = try #require(store.stages.last)
        #expect(throws: BoardError.self) { try db.remove(done) }
        try db.setDefault(board)
        #expect(throws: BoardError.self) { try db.remove(board) }
        for other in store.boards where other.id != board.id {
            if other.kind == .production {
                #expect(throws: BoardError.self) { try db.remove(other) }
            } else {
                try db.remove(other)
            }
        }
        let reopened = try Database(path).snapshot()
        #expect(Set(reopened.boards.map(\.id)) == Set(store.boards.filter { $0.id == board.id || $0.kind == .production }.map(\.id)))
        #expect(reopened.stages.filter { $0.boardID == board.id }.map(\.id) == [done.id])
        #expect(throws: BoardError.self) { try db.remove(board) }
    }
}

@Test func genericLinksAcrossBoards() throws {
    try fixture { _, db, first in
        let board = Board(name: "网版", order: 2, kind: .custom)
        try db.create(board)
        let stages = try db.snapshot().stages
        let stage = try #require(stages.first { $0.boardID == board.id })
        let other = try #require(stages.first { $0.boardID != board.id && $0.boardID != first.boardID })
        let archived = Card(boardID: other.boardID, stageID: other.id, title: "归档", archived: true)
        var source = Card(boardID: board.id, stageID: stage.id, title: "网版")
        source.linkedCardIDs = [first.id, archived.id, source.id, first.id]
        try db.save(first)
        try db.save(archived)
        try db.applyDraft(source, isNew: true)
        func reload(_ card: Card) throws -> Card {
            try #require(db.snapshot().cards.first { $0.id == card.id })
        }
        #expect(try reload(source).linkedCardIDs == [first.id, archived.id])
        #expect(try reload(first).linkedCardIDs == [source.id])
        var reverse = try reload(archived)
        #expect(reverse.linkedCardIDs == [source.id])
        #expect(reverse.archived && reverse.stageID == archived.stageID)
        reverse.linkedCardIDs = [first.id]
        try db.applyDraft(reverse)
        #expect(try reload(source).linkedCardIDs == [first.id])
        #expect(try reload(first).linkedCardIDs.count == 2)
        try db.delete(first)
        #expect(try reload(source).linkedCardIDs.isEmpty)
        #expect(try reload(archived).linkedCardIDs.isEmpty)
    }
}

@Test func legacyLinkMigrationAndBackupMerge() throws {
    try fixture { path, db, first in
        let second = Card(boardID: first.boardID, stageID: first.stageID, title: "二")
        let third = Card(boardID: first.boardID, stageID: first.stageID, title: "三")
        for card in [first, second, third] { try db.save(card) }
        var handle: OpaquePointer?
        try #require(sqlite3_open(path.databaseURL().path, &handle) == SQLITE_OK)
        defer { sqlite3_close(handle) }
        let sql = """
        INSERT INTO card_sample_links VALUES('\(first.id)','\(second.id)',1),
            ('\(second.id)','\(first.id)',2),('\(first.id)','\(first.id)',3);
        """
        try #require(sqlite3_exec(handle, sql, nil, nil, nil) == SQLITE_OK)
        let migrated = try Database(path)
        var snapshot = try migrated.snapshot()
        let index = try #require(snapshot.cards.firstIndex { $0.id == first.id })
        #expect(snapshot.cards[index].linkedCardIDs == [second.id])
        #expect(snapshot.cards.first { $0.id == second.id }?.linkedCardIDs == [first.id])
        snapshot.cards[index].linkedCardIDs = []
        try migrated.applyDraft(snapshot.cards[index])
        #expect(try Database(path).snapshot().cards.allSatisfy { $0.linkedCardIDs.isEmpty })

        snapshot = try migrated.snapshot()
        let encoded = try JSONEncoder().encode(snapshot)
        var json = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        var cards = try #require(json["cards"] as? [[String: Any]])
        for i in cards.indices { cards[i].removeValue(forKey: "linkedCardIDs") }
        let row = try #require(cards.firstIndex { $0["id"] as? String == first.id })
        cards[row]["linkedSampleCardIDs"] = [second.id]
        json["cards"] = cards
        func decode() throws -> Snapshot {
            try JSONDecoder().decode(Snapshot.self, from: JSONSerialization.data(withJSONObject: json))
        }
        try migrated.restore(from: decode())
        #expect(try migrated.snapshot().cards.first { $0.id == second.id }?.linkedCardIDs == [first.id])
        cards[row]["linkedCardIDs"] = [third.id, second.id]
        json["cards"] = cards
        try migrated.restore(from: decode())
        #expect(try migrated.snapshot().cards.first { $0.id == first.id }?.linkedCardIDs.count == 2)
    }
}

@Test func clientBrandDirectoryAcrossBoards() {
    var legacy = Card(boardID: "a", stageID: "1", brand: "旧品牌")
    var card = Card(boardID: "a", stageID: "1", client: "甲", brand: "共享")
    let directory = ClientBrandDirectory([
        card, legacy,
        Card(boardID: "b", stageID: "2", client: "甲", brand: "专属", archived: true),
        Card(boardID: "c", stageID: "3", client: "乙", brand: "共享")
    ])
    #expect(Set(directory.clients) == ["甲", "乙"])
    #expect(Set(directory.brands(for: "甲")) == ["共享", "专属"])
    #expect(directory.brands(for: "乙") == ["共享"])
    #expect(directory.validFilter("专属", for: "乙").isEmpty)
    #expect(directory.validFilter("专属", for: "") == "专属")
    #expect(directory.brands(for: BoardFilter.uncategorized) == ["旧品牌"])
    directory.changeClient("", on: &legacy)
    #expect(legacy.brand == "旧品牌")
    directory.changeClient("乙", on: &card)
    #expect(card.brand == "共享")
    directory.changeClient("", on: &card)
    #expect(card.brand.isEmpty)
    directory.changeClient("甲", on: &legacy)
    #expect(legacy.brand.isEmpty)
}
