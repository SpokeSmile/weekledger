import Foundation

struct PlannedPayment: Identifiable {
    let cardID: UUID
    let cardName: String
    let slot: Date
    let date: Date
    let amount: Int64
    let remaining: Int64
    let weekNumber: Int

    var id: String { PaymentRecord.key(cardID: cardID, slot: slot) }
}

struct PaymentSchedule {
    fileprivate struct Block {
        let start: Date
        let originalSlot: Date
        let amount: Int64
        let balance: Int64
        let count: Int
        var paid: PaymentRecord?

        var end: Date { FinanceCalendar.addingWeeks(count - 1, to: start) }
    }

    private struct Event {
        let date: Date
        let record: PaymentRecord?
    }

    let card: CreditCard
    private let blocks: [Block]
    let timeline: Timeline
    let paidTotal: Int64
    var lastDate: Date? { blocks.last?.end }

    var progress: Double {
        guard card.balance > 0 else { return 1 }
        return Double(paidTotal) / (Double(paidTotal) + Double(card.balance))
    }

    init(card: CreditCard, records: [PaymentRecord]) {
        self.card = card
        let related = records.filter { $0.cardID == card.id }
        let replacedSlots = Set(related.map(\.slot))
        let events = related.map { Event(date: $0.plannedDate, record: $0) }
            + replacedSlots.map { Event(date: $0, record: nil) }
        let groupedEvents = Dictionary(grouping: events, by: \.date)
        var next = card.firstMonday
        var balance = card.balance
        var result: [Block] = []

        for date in groupedEvents.keys.sorted() {
            let days = FinanceCalendar.days(from: next, to: date)
            if days > 0, balance > 0, card.weeklyAmount > 0 {
                let weeks = (days - 1) / 7 + 1
                let count = min(weeks, Self.payments(balance: balance, amount: card.weeklyAmount))
                result.append(Block(start: next, originalSlot: next, amount: card.weeklyAmount,
                                    balance: balance, count: count))
                let last = min(balance - Int64(count - 1) * card.weeklyAmount, card.weeklyAmount)
                balance -= Int64(count - 1) * card.weeklyAmount + last
                next = FinanceCalendar.addingWeeks(count, to: next)
            }

            let entries = (groupedEvents[date] ?? []).compactMap(\.record).sorted { $0.slot < $1.slot }
            for record in entries {
                if record.paidDate != nil {
                    result.append(Block(start: date, originalSlot: record.slot, amount: record.plannedAmount,
                                        balance: 0, count: 1, paid: record))
                } else if balance > 0 {
                    let amount = min(record.plannedAmount, balance)
                    result.append(Block(start: date, originalSlot: record.slot, amount: amount,
                                        balance: balance, count: 1))
                    balance -= amount
                }
            }
            if next == date && replacedSlots.contains(date) {
                next = FinanceCalendar.addingWeeks(1, to: next)
            }
        }

        if balance > 0, card.weeklyAmount > 0 {
            result.append(Block(start: next, originalSlot: next, amount: card.weeklyAmount,
                                balance: balance, count: Self.payments(balance: balance, amount: card.weeklyAmount)))
        }
        blocks = result.filter { $0.paid == nil }
        timeline = Timeline(card: card, blocks: result)
        paidTotal = WeekSummary.sum(related.filter { $0.paidDate != nil }.compactMap(\.paidAmount))
    }

    func payments(in range: Range<Date>) -> [PlannedPayment] {
        blocks.flatMap { block -> [PlannedPayment] in
            guard block.start < range.upperBound, block.end >= range.lowerBound else { return [] }
            let daysToStart = FinanceCalendar.days(from: block.start, to: range.lowerBound)
            let daysToEnd = FinanceCalendar.days(from: block.start, to: range.upperBound)
            let first = daysToStart <= 0 ? 0 : (daysToStart - 1) / 7 + 1
            let end = min(block.count, (daysToEnd - 1) / 7 + 1)
            guard end > first else { return [] }
            return (first..<end).map { offset in
                Self.payment(in: block, offset: offset, card: card)
            }
        }
    }

    struct Timeline: RandomAccessCollection {
        struct Entry {
            let payment: PlannedPayment
            let paid: PaymentRecord?
        }

        private let card: CreditCard
        private let blocks: [Block]
        private let ends: [Int]

        fileprivate init(card: CreditCard, blocks: [Block]) {
            self.card = card
            self.blocks = blocks
            var count = 0
            ends = blocks.map { block in
                let (sum, overflow) = count.addingReportingOverflow(block.count)
                count = overflow ? .max : sum
                return count
            }
        }

        var startIndex: Int { 0 }
        var endIndex: Int { ends.last ?? 0 }

        subscript(index: Int) -> Entry {
            var lower = 0
            var upper = ends.count
            while lower < upper {
                let middle = lower + (upper - lower) / 2
                if index < ends[middle] {
                    upper = middle
                } else {
                    lower = middle + 1
                }
            }
            let block = blocks[lower]
            let start = lower == 0 ? 0 : ends[lower - 1]
            return Entry(payment: PaymentSchedule.payment(in: block, offset: index - start, card: card),
                         paid: block.paid)
        }
    }

    private static func payment(in block: Block, offset: Int, card: CreditCard) -> PlannedPayment {
        let date = FinanceCalendar.addingWeeks(offset, to: block.start)
        let slot = FinanceCalendar.addingWeeks(offset, to: block.originalSlot)
        let before = block.balance - Int64(offset) * block.amount
        let amount = block.paid?.paidAmount ?? min(before, block.amount)
        let week = max(1, FinanceCalendar.days(from: card.firstMonday, to: slot) / 7 + 1)
        return PlannedPayment(cardID: card.id, cardName: card.name, slot: slot, date: date,
                              amount: amount, remaining: max(0, before - amount), weekNumber: week)
    }

    static func weeksWithPayments(in schedules: [PaymentSchedule]) -> Int {
        let ranges = schedules.flatMap { schedule in
            schedule.blocks.map { (FinanceCalendar.monday($0.start), FinanceCalendar.monday($0.end)) }
        }.sorted { $0.0 < $1.0 }
        var weeks = 0
        var lastEnd: Date?
        for (start, end) in ranges {
            let firstUncounted = lastEnd.map { FinanceCalendar.addingWeeks(1, to: $0) } ?? start
            let first = max(start, firstUncounted)
            if first <= end {
                weeks += FinanceCalendar.days(from: first, to: end) / 7 + 1
                lastEnd = end
            }
        }
        return weeks
    }

    private static func payments(balance: Int64, amount: Int64) -> Int {
        Int((balance - 1) / amount + 1)
    }
}
