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
}
