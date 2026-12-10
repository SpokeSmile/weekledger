import Foundation

extension Int64 {
    func addingMoney(_ amount: Int64) -> Int64 {
        let (sum, overflow) = addingReportingOverflow(amount)
        if overflow { return amount >= 0 ? .max : .min }
        return sum
    }
}

enum Money {
    private static let locale = Locale(identifier: "ru_RU")

    static func format(_ amount: Int64) -> String {
        (Decimal(amount) / 100).formatted(
            .currency(code: "RUB").locale(locale)
                .precision(.fractionLength(amount.isMultiple(of: 100) ? 0 : 2))
        )
    }

    static func input(_ amount: Int64) -> String {
        let rubles = String(amount / 100)
        let kopecks = amount % 100
        if kopecks == 0 { return rubles }
        return rubles + "," + (kopecks < 10 ? "0" : "") + String(kopecks)
    }

    static func parse(_ text: String) -> Int64? {
        let input = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if input.isEmpty { return 0 }
        let rublesOnly = input.filter { $0 != " " && $0 != "\u{00a0}" && $0 != "\u{202f}" }
        let parts = rublesOnly.split(omittingEmptySubsequences: false) { $0 == "," || $0 == "." }
        guard (1...2).contains(parts.count),
              parts.allSatisfy({ part in part.allSatisfy { "0123456789".contains($0) } }),
              let rubles = Int64(parts[0]) else { return nil }
        var kopecks: Int64 = 0
        if parts.count == 2 {
            let fraction = parts[1]
            guard (1...2).contains(fraction.count), let value = Int64(fraction) else { return nil }
            kopecks = fraction.count == 1 ? value * 10 : value
        }
        let (whole, overflow) = rubles.multipliedReportingOverflow(by: 100)
        guard !overflow, whole <= Int64.max - kopecks else { return nil }
        return whole + kopecks
    }
}

enum FinanceCalendar {
    static let timeZone = TimeZone(identifier: "Europe/Moscow") ?? .gmt
    static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        calendar.firstWeekday = 2
        calendar.minimumDaysInFirstWeek = 4
        return calendar
    }()

    static var today: Date { day(Date()) }

    static func day(_ date: Date) -> Date { calendar.startOfDay(for: date) }

    static func monday(_ date: Date) -> Date {
        calendar.dateInterval(of: .weekOfYear, for: date)?.start ?? day(date)
    }

    static func days(from start: Date, to end: Date) -> Int {
        calendar.dateComponents([.day], from: start, to: end).day ?? 0
    }

    static func addingWeeks(_ weeks: Int, to date: Date) -> Date {
        // Weekly dates in the budget use the Moscow calendar.
        calendar.date(byAdding: .weekOfYear, value: weeks, to: date) ?? date
    }

    static func nextMonday(_ date: Date) -> Date {
        let start = monday(date)
        return start == day(date) ? start : addingWeeks(1, to: start)
    }

    static func interval(start: Date, weeks: Int = 1) -> Range<Date> {
        start..<addingWeeks(weeks, to: start)
    }

    static func shortDate(_ date: Date) -> String {
        date.formatted(dateStyle)
    }

    static func rangeTitle(_ range: Range<Date>) -> String {
        let end = calendar.date(byAdding: .day, value: -1, to: range.upperBound) ?? range.lowerBound
        return "\(shortDate(range.lowerBound)) — \(shortDate(end))"
    }

    private static var dateStyle: Date.FormatStyle {
        Date.FormatStyle(date: .abbreviated, time: .omitted, locale: Locale(identifier: "ru_RU"),
                         calendar: calendar, timeZone: timeZone)
    }
}

struct CategorySummary: Identifiable {
    let category: Category
    let limit: Int64
    let spent: Int64
    var id: Category { category }
    var remaining: Int64 { limit - spent }

    var progress: Double {
        if limit == 0 { return spent > 0 ? 1 : 0 }
        return min(1, Double(spent) / Double(limit))
    }
}

struct WeekSummary {
    let income: Int64
    let categories: [CategorySummary]
    let expenses: Int64
    let paid: Int64
    let reserved: Int64
    let balance: Int64
    let unallocated: Int64

    init(
        plan: WeekPlan?,
        recurringLimits: [String: Int64] = [:],
        expenses: [Expense],
        actualPayments: [Int64],
        plannedPayments: [Int64]
    ) {
        income = plan?.income ?? 0
        let limits = recurringLimits.merging(plan?.limits ?? [:]) { _, weeklyLimit in weeklyLimit }
        var spending: [Category: Int64] = [:]
        for expense in expenses {
            let category = Category(rawValue: expense.category) ?? .other
            spending[category, default: 0] = spending[category, default: 0].addingMoney(expense.amount)
        }
        categories = Category.allCases.map { category in
            CategorySummary(category: category, limit: limits[category.rawValue] ?? 0,
                            spent: spending[category, default: 0])
        }
        self.expenses = Self.sum(categories.map(\.spent))
        paid = Self.sum(actualPayments)
        reserved = Self.sum(plannedPayments)
        balance = income.addingMoney(-self.expenses).addingMoney(-paid)
        unallocated = balance.addingMoney(-Self.sum(categories.map { max(0, $0.remaining) }))
            .addingMoney(-reserved)
    }

    static func sum(_ amounts: [Int64]) -> Int64 {
        amounts.reduce(0) { $0.addingMoney($1) }
    }
}
