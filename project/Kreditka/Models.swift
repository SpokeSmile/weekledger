import Foundation
import SwiftData

@Model
final class WeekPlan {
    @Attribute(.unique) var monday: Date
    var income: Int64
    var limits: [String: Int64]

    init(monday: Date, income: Int64, limits: [String: Int64]) {
        self.monday = monday
        self.income = income
        self.limits = limits
    }
}

@Model
final class RecurringLimits {
    @Attribute(.unique) var startMonday: Date
    var limits: [String: Int64]

    init(startMonday: Date, limits: [String: Int64]) {
        self.startMonday = startMonday
        self.limits = limits
    }
}

@Model
final class Expense {
    var date: Date
    var category: String
    var amount: Int64
    var note: String

    init(date: Date, category: String, amount: Int64, note: String) {
        self.date = date
        self.category = category
        self.amount = amount
        self.note = note
    }
}

@Model
final class CreditCard {
    @Attribute(.unique) var id: UUID
    var name: String
    var balance: Int64
    var firstMonday: Date
    var weeklyAmount: Int64

    init(name: String, balance: Int64, firstMonday: Date, weeklyAmount: Int64) {
        id = UUID()
        self.name = name
        self.balance = balance
        self.firstMonday = firstMonday
        self.weeklyAmount = weeklyAmount
    }
}

@Model
final class PaymentRecord {
    @Attribute(.unique) var key: String
    var cardID: UUID
    var slot: Date
    var plannedDate: Date
    var plannedAmount: Int64
    var paidDate: Date?
    var paidAmount: Int64?

    init(cardID: UUID, slot: Date, plannedDate: Date, plannedAmount: Int64) {
        key = Self.key(cardID: cardID, slot: slot)
        self.cardID = cardID
        self.slot = slot
        self.plannedDate = plannedDate
        self.plannedAmount = plannedAmount
    }

    static func key(cardID: UUID, slot: Date) -> String {
        "\(cardID.uuidString)/\(slot.timeIntervalSinceReferenceDate)"
    }
}

enum Category: String, CaseIterable, Identifiable {
    case food, entertainment, home, health, personal, travel, utilities, other

    var id: String { rawValue }

    var title: String {
        switch self {
        case .food: "Еда"
        case .entertainment: "Развлечения"
        case .home: "Дом"
        case .health: "Медицина"
        case .personal: "Личные вещи"
        case .travel: "Путешествия"
        case .utilities: "Коммунальные"
        case .other: "Прочее"
        }
    }

    var symbol: String {
        switch self {
        case .food: "fork.knife"
        case .entertainment: "ticket"
        case .home: "house"
        case .health: "cross.case"
        case .personal: "bag"
        case .travel: "airplane"
        case .utilities: "bolt"
        case .other: "ellipsis.circle"
        }
    }
}

enum LedgerError: LocalizedError {
    case paymentAlreadyRecorded
    case invalidPayment

    var errorDescription: String? {
        switch self {
        case .paymentAlreadyRecorded: "Этот платёж уже оплачен."
        case .invalidPayment: "Проверь сумму и дату платежа."
        }
    }
}

enum Ledger {
    static func makeContainer(url: URL? = nil, inMemory: Bool = false) throws -> ModelContainer {
        let schema = Schema([WeekPlan.self, RecurringLimits.self, Expense.self, CreditCard.self, PaymentRecord.self])
        let configuration: ModelConfiguration
        if let url {
            configuration = ModelConfiguration("Kreditka", schema: schema, url: url, cloudKitDatabase: .none)
        } else {
            configuration = ModelConfiguration(
                "Kreditka", schema: schema, isStoredInMemoryOnly: inMemory, cloudKitDatabase: .none
            )
        }
        return try ModelContainer(for: schema, configurations: configuration)
    }

    static func save(_ context: ModelContext, _ change: () throws -> Void) throws {
        do {
            try change()
            try context.save()
        } catch {
            context.rollback()
            throw error
        }
    }

    static func saveWeekPlan(
        monday: Date,
        income: Int64,
        limits: [String: Int64],
        repeatsLimits: Bool,
        context: ModelContext
    ) throws {
        try save(context) {
            let plans = FetchDescriptor<WeekPlan>(predicate: #Predicate { $0.monday == monday })
            let plan = try context.fetch(plans).first
            var rules = FetchDescriptor<RecurringLimits>(
                predicate: #Predicate { $0.startMonday <= monday },
                sortBy: [SortDescriptor(\.startMonday, order: .reverse)]
            )
            rules.fetchLimit = 1
            let rule = try context.fetch(rules).first
            let overrides: [String: Int64]

            if repeatsLimits {
                if let rule, rule.startMonday == monday {
                    rule.limits = limits
                } else {
                    context.insert(RecurringLimits(startMonday: monday, limits: limits))
                }
                overrides = [:]
            } else {
                // Saving salary alone should keep inherited limits linked to the rule.
                overrides = limits.filter { category, amount in
                    amount != (rule?.limits[category] ?? 0) || amount == plan?.limits[category]
                }
            }

            if let plan {
                plan.income = income
                plan.limits = overrides
            } else {
                context.insert(WeekPlan(monday: monday, income: income, limits: overrides))
            }
        }
    }

    static func deleteCard(_ card: CreditCard, context: ModelContext) throws {
        try save(context) {
            let records = try context.fetch(FetchDescriptor<PaymentRecord>())
            for record in records where record.cardID == card.id && record.paidDate == nil {
                context.delete(record)
            }
            context.delete(card)
        }
    }

    static func writePayment(
        _ payment: PlannedPayment,
        for card: CreditCard,
        date: Date,
        amount: Int64,
        markPaid: Bool,
        context: ModelContext
    ) throws {
        guard amount > 0 else { throw LedgerError.invalidPayment }
        if markPaid && date > FinanceCalendar.today {
            throw LedgerError.invalidPayment
        }
        try save(context) {
            let existing = try context.fetch(FetchDescriptor<PaymentRecord>()).first { $0.key == payment.id }
            if existing?.paidDate != nil { throw LedgerError.paymentAlreadyRecorded }
            let record = existing ?? PaymentRecord(
                cardID: card.id, slot: payment.slot, plannedDate: payment.date, plannedAmount: payment.amount
            )
            if existing == nil { context.insert(record) }
            if markPaid {
                record.paidDate = date
                record.paidAmount = amount
                card.balance = max(0, card.balance - amount)
            } else {
                record.plannedDate = date
                record.plannedAmount = amount
            }
        }
    }
}
