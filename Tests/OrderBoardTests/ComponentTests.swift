import SwiftUI
import Testing
@testable import OrderBoard

@Test func monthGridCoversLeapDayAndYearBoundary() throws {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = try #require(TimeZone(identifier: "Asia/Shanghai"))
    let date = try #require(calendar.date(from: DateComponents(year: 2024, month: 2, day: 29)))
    let grid = MonthGrid(containing: date, calendar: calendar)
    #expect(grid.days.count == 42)
    #expect(calendar.component(.weekday, from: grid.days[0]) == 2)
    #expect(grid.days[3] == grid.start)
    #expect(grid.days[31] == date)
    #expect(grid.days[32] == grid.shift(1))
    let january = MonthGrid(containing: grid.shift(-1), calendar: calendar)
    #expect(january.days.first == january.start)
    #expect(calendar.component(.year, from: january.shift(-1)) == 2023)
    #expect(calendar.component(.month, from: january.shift(-1)) == 12)
}

@Test func panelAvoidsWindowEdges() {
    let window = CGSize(width: 850, height: 490)
    let panel = CGSize(width: 296, height: 320)
    let top = PanelPlacement(trigger: CGRect(x: 20, y: 10, width: 80, height: 30))
    #expect(top.origin(in: window, panel: panel) == CGPoint(x: 20, y: 46))
    let bottom = PanelPlacement(trigger: CGRect(x: 760, y: 430, width: 80, height: 30))
    #expect(bottom.origin(in: window, panel: panel) == CGPoint(x: 544, y: 104))
    let trailing = PanelPlacement(trigger: CGRect(x: 520, y: 340, width: 90, height: 28), alignment: .trailing)
    #expect(trailing.origin(in: CGSize(width: 850, height: 600), panel: CGSize(width: 400, height: 300)) == CGPoint(x: 210, y: 34))
}

@Test func oversizedPanelStaysOnRoomierSideOfTrigger() throws {
    let window = CGSize(width: 480, height: 320)
    let panel = CGSize(width: 200, height: 360)
    for y: CGFloat in [110, 180] {
        let trigger = CGRect(x: 80, y: y, width: 90, height: 30)
        let layout = PanelPlacement(trigger: trigger)
        let height = try #require(layout.placement(in: window, panel: panel).proposal.height)
        let frame = CGRect(origin: layout.origin(in: window, panel: panel),
                           size: CGSize(width: panel.width, height: height))
        #expect(!frame.intersects(trigger))
        #expect(frame.height == 164)
        #expect(y == 110 ? frame.minY == trigger.maxY + 6 : frame.maxY == trigger.minY - 6)
    }
}

@MainActor
@Test func notesKeepMixedScriptFirstLineInsideViewport() throws {
    _ = NSApplication.shared
    let scroll = NotesInput.makeScrollView()
    scroll.frame = NSRect(x: 0, y: 0, width: 602, height: 108)
    let editor = try #require(scroll.documentView as? NSTextView)
    editor.string = "11/11 下单 · 定制区域：护腕面，护腕里\n黑色配白；左手 БОГДАН，右手 ВЛАДИМИР"
    scroll.layoutSubtreeIfNeeded()
    let layout = try #require(editor.layoutManager)
    let container = try #require(editor.textContainer)
    layout.ensureLayout(for: container)
    let bounds = layout.usedRect(for: container).offsetBy(dx: editor.textContainerOrigin.x,
                                                           dy: editor.textContainerOrigin.y)
    #expect(bounds.minY >= 10)
    #expect(bounds.maxY < scroll.contentSize.height)
    #expect(scroll.hasVerticalScroller)
    #expect(scroll.autohidesScrollers)
    #expect(editor.defaultParagraphStyle?.lineSpacing == 4)
    editor.string = String(repeating: "长备注换行测试", count: 100)
    layout.ensureLayout(for: container)
    #expect(layout.usedRect(for: container).height > scroll.contentSize.height)
}

@MainActor
@Test func notesPlaceholderTracksUncommittedPinyin() throws {
    _ = NSApplication.shared
    let scroll = NotesInput.makeScrollView()
    let editor = try #require(scroll.documentView as? NotesTextView)
    let selection = NSRange(location: NSNotFound, length: 0)
    #expect(editor.showsPlaceholder)
    editor.setMarkedText("da", selectedRange: NSRange(location: 2, length: 0), replacementRange: selection)
    #expect(editor.hasMarkedText())
    #expect(!editor.showsPlaceholder)
    editor.insertText("", replacementRange: selection)
    #expect(editor.showsPlaceholder)
    editor.insertText("大", replacementRange: selection)
    #expect(!editor.showsPlaceholder)
}

@MainActor
@Test func notesPlaceholderRedrawsAfterCancellingComposition() throws {
    _ = NSApplication.shared
    let scroll = NotesInput.makeScrollView()
    scroll.frame = NSRect(x: 0, y: 0, width: 602, height: 108)
    let window = NSWindow(contentRect: scroll.frame, styleMask: .borderless, backing: .buffered, defer: false)
    window.contentView = scroll
    defer { window.contentView = nil }
    scroll.layoutSubtreeIfNeeded()
    let editor = try #require(scroll.documentView as? NotesTextView)
    let selection = NSRange(location: NSNotFound, length: 0)
    editor.setMarkedText("da", selectedRange: NSRange(location: 2, length: 0), replacementRange: selection)
    #expect(!editor.showsPlaceholder)
    // Cancelling removes the composing text before ending the input session.
    editor.setMarkedText("", selectedRange: NSRange(location: 0, length: 0), replacementRange: selection)
    editor.needsDisplay = false
    editor.unmarkText()
    #expect(editor.showsPlaceholder)
    #expect(editor.needsDisplay)
}

@Test func completionHidesCountdownAndPreservesDeliveryDate() {
    let active = Stage(boardID: "b", name: "生产中", order: 0)
    let done = Stage(boardID: "b", name: "已交付", order: 1, done: true)
    var card = Card(boardID: "b", stageID: active.id)
    let date = Date.now
    card.due = date
    card.stageID = done.id
    #expect(card.countdownDate(in: done) == nil)
    #expect(card.due == date)
    card.stageID = active.id
    #expect(card.countdownDate(in: active) == date)
}

@Test func boardLaneWidthFillsViewportWithMinDivisorAndClamp() {
    // 3 columns fill normal viewport without trailing gap
    #expect(BoardLaneLayout.laneWidth(containerWidth: 1000, stageCount: 3) == 310)
    // 1 or 2 columns keep the same comfortable width as 3 columns
    #expect(BoardLaneLayout.laneWidth(containerWidth: 1000, stageCount: 2) == 310)
    #expect(BoardLaneLayout.laneWidth(containerWidth: 1000, stageCount: 1) == 310)
    // 4 columns fill wider viewport cleanly
    #expect(BoardLaneLayout.laneWidth(containerWidth: 1200, stageCount: 4) == 279)
    // Narrow viewport or 5+ columns clamp to minWidth for horizontal scrolling
    #expect(BoardLaneLayout.laneWidth(containerWidth: 900, stageCount: 4) == 264)
    #expect(BoardLaneLayout.laneWidth(containerWidth: 1200, stageCount: 5) == 264)
    // Ultra-wide viewport clamps to maxWidth so cards stay well-proportioned
    #expect(BoardLaneLayout.laneWidth(containerWidth: 1800, stageCount: 3) == 420)
}

@MainActor @Test func delayedCreationDismissDoesNotCloseLinkedEditor() {
    let draft = Card(boardID: "board", stageID: "stage")
    let target = Card(boardID: "board", stageID: "stage", title: "关联卡片")
    var editor: Card? = target
    let dismissedDraft = BoardView.dismissEditor(&editor, id: draft.id)
    #expect(!dismissedDraft)
    #expect(editor == target)
    let dismissedTarget = BoardView.dismissEditor(&editor, id: target.id)
    #expect(dismissedTarget)
    #expect(editor == nil)
}

@MainActor @Test func apiKeyFeedbackTakesPriorityOverPendingInput() {
    #expect(SettingsView.keyMessage(feedback: "保存失败", pending: "draft") == "保存失败")
    #expect(SettingsView.keyMessage(feedback: "Key 已保存", pending: "") == "Key 已保存")
    #expect(SettingsView.keyMessage(feedback: "", pending: "draft") == "请先保存 Key")
    #expect(SettingsView.keyMessage(feedback: "", pending: "") == "")
}

@Test func panelDismissesOnlyForOutsideEventsAndLeavesTriggerToButton() {
    let region = PanelHitRegion(panel: CGRect(x: 100, y: 90, width: 180, height: 200),
                                trigger: CGRect(x: 100, y: 54, width: 90, height: 30))
    let trigger = CGPoint(x: 140, y: 70)
    for type in [NSEvent.EventType.leftMouseDown, .rightMouseDown, .scrollWheel] {
        #expect(!region.shouldDismiss(at: CGPoint(x: 145, y: 120), type: type))
        #expect(region.shouldDismiss(at: CGPoint(x: 220, y: 70), type: type))
    }
    #expect(!region.shouldDismiss(at: trigger, type: .leftMouseDown))
    #expect(region.shouldDismiss(at: trigger, type: .leftMouseDown, controlClick: true))
    #expect(region.shouldDismiss(at: trigger, type: .scrollWheel))
    let contextMenu = PanelHitRegion(panel: region.panel, trigger: nil)
    #expect(contextMenu.shouldDismiss(at: trigger, type: .leftMouseDown))
}
