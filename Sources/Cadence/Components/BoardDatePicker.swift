import SwiftUI

struct MonthGrid {
    let calendar: Calendar
    let start: Date
    let days: [Date]

    init(containing date: Date, calendar: Calendar = Calendar(identifier: .gregorian)) {
        self.calendar = calendar
        let first = calendar.dateInterval(of: .month, for: date)!.start
        start = first
        let offset = (calendar.component(.weekday, from: first) + 5) % 7
        days = (0..<42).map { calendar.date(byAdding: .day, value: $0 - offset, to: first)! }
    }

    func shift(_ months: Int) -> Date {
        calendar.date(byAdding: .month, value: months, to: start)!
    }
}

struct BoardDatePicker: View {
    @Binding var selection: Date?

    var body: some View {
        BoardDropdown(width: 296) {
            HStack(spacing: 9) {
                Text(selection?.formatted(.dateTime.year().month().day()) ?? "选择日期")
                    .foregroundStyle(selection == nil ? Color.secondary : .primary)
                DisclosureMark()
            }.padding(.horizontal, 10).frame(height: 29)
                .background(Color.secondary.opacity(0.07), in: RoundedRectangle(cornerRadius: 7))
        } content: { close in
            MonthPanel(selected: selection) { selection = $0; close() }
        }
    }
}

private struct MonthPanel: View {
    let selected: Date?
    let select: (Date?) -> Void
    @ViewState private var page: Date?
    private let weekdays = ["一", "二", "三", "四", "五", "六", "日"]

    var body: some View {
        let month = MonthGrid(containing: page ?? selected ?? .now)
        let calendar = month.calendar
        VStack(spacing: 7) {
            HStack(spacing: 2) {
                Text("\(calendar.component(.year, from: month.start), format: .number.grouping(.never)) 年 \(calendar.component(.month, from: month.start)) 月")
                    .font(.system(size: 15, weight: .semibold)).padding(.leading, 6)
                Spacer()
                ForEach([-1, 1], id: \.self) { step in
                    Button { page = month.shift(step) } label: {
                        Image(systemName: step < 0 ? "chevron.left" : "chevron.right")
                            .font(.system(size: 11, weight: .semibold)).frame(width: 28, height: 28)
                            .contentShape(Rectangle())
                    }.accessibilityLabel(step < 0 ? "上个月" : "下个月")
                }
            }
            Grid(horizontalSpacing: 6, verticalSpacing: 3) {
                GridRow {
                    ForEach(weekdays, id: \.self) { day in
                        Text(day).font(.caption).foregroundStyle(.secondary).frame(width: 32, height: 22)
                    }
                }
                ForEach(0..<6, id: \.self) { week in
                    GridRow {
                        ForEach(0..<7, id: \.self) { column in
                            cell(month.days[week * 7 + column], month)
                        }
                    }
                }
            }
            Divider()
            HStack(spacing: 4) {
                shortcut("今天", .now)
                shortcut("明天", calendar.date(byAdding: .day, value: 1, to: .now))
                shortcut("一周后", calendar.date(byAdding: .day, value: 7, to: .now))
                Spacer()
                if selected != nil { shortcut("清除", nil) }
            }
        }.buttonStyle(PanelButton()).padding(5)
    }

    private func shortcut(_ title: String, _ date: Date?) -> some View {
        Button { select(date) } label: {
            Text(title).font(.system(size: 12, weight: .medium))
                .foregroundStyle(date == nil ? Color.secondary : .accentColor)
                .padding(.horizontal, 8).frame(height: 27).contentShape(Rectangle())
        }
    }

    private func cell(_ date: Date, _ month: MonthGrid) -> some View {
        let calendar = month.calendar
        let chosen = selected.map { calendar.isDate($0, inSameDayAs: date) } ?? false
        let today = calendar.isDateInToday(date)
        let current = calendar.isDate(date, equalTo: month.start, toGranularity: .month)
        return Button { select(date) } label: {
            Text(String(calendar.component(.day, from: date)))
                .monospacedDigit().fontWeight(chosen || today ? .semibold : .regular)
                .foregroundStyle(chosen ? Color.white : today ? .accentColor : current ? .primary : .secondary.opacity(0.55))
                .frame(width: 32, height: 30)
                .background(chosen ? Color.accentColor : .clear, in: RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(today && !chosen ? Color.accentColor : .clear))
                .contentShape(Rectangle())
        }.accessibilityLabel(date.formatted(date: .complete, time: .omitted))
            .accessibilityAddTraits(chosen ? .isSelected : [])
    }
}
