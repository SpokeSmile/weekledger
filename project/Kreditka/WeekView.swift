import SwiftData
import SwiftUI

struct WeekView: View {
    @Environment(\.modelContext) private var context
    @Query private var plans: [WeekPlan]
    @Query(sort: \RecurringLimits.startMonday, order: .reverse) private var recurringRules: [RecurringLimits]
    @Query(sort: \Expense.date, order: .reverse) private var expenses: [Expense]
    @Query private var cards: [CreditCard]
    @Query private var payments: [PaymentRecord]
    @Binding var monday: Date
    @State private var editor: WeekEditor?
    @State private var expenseToDelete: Expense?
    @State private var saveError: String?

    var body: some View {
        let range = FinanceCalendar.interval(start: monday)
        let plan = plans.first { $0.monday == monday }
        let recurringLimits = recurringRules.first { $0.startMonday <= monday }?.limits ?? [:]
        let weekExpenses = expenses.filter { range.contains($0.date) }
        let actual = payments.compactMap { payment -> Int64? in
            guard let date = payment.paidDate, range.contains(date) else { return nil }
            return payment.paidAmount
        }
        let planned = cards.flatMap { card in
            PaymentSchedule(card: card, records: payments).payments(in: range).map(\.amount)
        }
        let totals = WeekSummary(plan: plan, recurringLimits: recurringLimits, expenses: weekExpenses,
                                 actualPayments: actual, plannedPayments: planned)

        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text("Неделя").font(BudgetTheme.title)
                        .accessibilityAddTraits(.isHeader)
                    Spacer()
                    DateNavigator(range: range) {
                        monday = FinanceCalendar.addingWeeks(-1, to: monday)
                    } later: {
                        monday = FinanceCalendar.addingWeeks(1, to: monday)
                    } today: {
                        monday = FinanceCalendar.monday(FinanceCalendar.today)
                    }
                }
                summary(totals, hasPlan: plan != nil)
                categories(totals)
                operations(weekExpenses)
            }
            .frame(maxWidth: 1040)
            .padding(26)
            .frame(maxWidth: .infinity)
        }
        .background(BudgetTheme.canvas)
        .navigationTitle("Неделя")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { editor = .expense(nil) } label: {
                    Label("Добавить расход", systemImage: "plus")
                }
                .keyboardShortcut("n", modifiers: .command)
            }
        }
        .sheet(item: $editor) { editor in
            switch editor {
            case .plan:
                PlanEditor(monday: monday, plan: plan, categories: totals.categories)
            case let .expense(expense):
                ExpenseEditor(range: range, expense: expense)
            }
        }
        .confirmationDialog("Удалить расход?", isPresented: Binding(
            get: { expenseToDelete != nil }, set: { if !$0 { expenseToDelete = nil } }
        ), titleVisibility: .visible) {
            Button("Удалить расход", role: .destructive) {
                guard let expense = expenseToDelete else { return }
                do {
                    try Ledger.save(context) { context.delete(expense) }
                } catch {
                    saveError = error.localizedDescription
                }
                expenseToDelete = nil
            }
        }
        .alert("Не удалось сохранить изменения", isPresented: Binding(
            get: { saveError != nil }, set: { if !$0 { saveError = nil } }
        )) {
            Button("ОК") { saveError = nil }
        } message: {
            Text(saveError ?? "")
        }
    }

    private func summary(_ totals: WeekSummary, hasPlan: Bool) -> some View {
        DashboardGroup(title: "Итоги недели") {
            HStack(alignment: .top, spacing: 16) {
                MoneyTotal(title: "Свободно по плану", amount: totals.unallocated, accent: true)
                MoneyTotal(title: "Остаток по операциям", amount: totals.balance)
                VStack(alignment: .trailing, spacing: 5) {
                    Text("Зарплата").font(.subheadline).foregroundStyle(.secondary)
                    Text(Money.format(totals.income))
                        .font(.system(size: 21, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                    Button(hasPlan ? "Изменить план" : "Заполнить план") { editor = .plan }
                        .buttonStyle(.bordered)
                }
            }
            Divider()
            HStack(alignment: .top, spacing: 16) {
                MoneyTotal(title: "Расходы", amount: totals.expenses)
                MoneyTotal(title: "Оплачено по кредиткам", amount: totals.paid)
                MoneyTotal(title: "Отложить на кредитки", amount: totals.reserved)
            }
        }
    }

    private func categories(_ totals: WeekSummary) -> some View {
        DashboardGroup(title: "Категории расходов") {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 194), spacing: 24)], spacing: 20) {
                ForEach(totals.categories) { row in
                    VStack(alignment: .leading, spacing: 7) {
                        Label(row.category.title, systemImage: row.category.symbol)
                            .font(.subheadline.weight(.semibold))
                        BudgetProgressBar(value: row.progress, direction: .spending)
                        VStack(alignment: .leading, spacing: 3) {
                            Text("\(Money.format(row.spent)) из \(Money.format(row.limit))")
                                .font(.subheadline.weight(.medium)).monospacedDigit()
                            Text(row.remaining < 0
                                 ? "Перерасход \(Money.format(-row.remaining))"
                                 : "Осталось \(Money.format(row.remaining))")
                                .font(.caption)
                                .foregroundStyle(row.remaining < 0 ? Color.red : Color.secondary)
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    private func operations(_ expenses: [Expense]) -> some View {
        DashboardGroup(title: "Денежные операции") {
            if expenses.isEmpty {
                Text("Расходов за эту неделю пока нет.")
                    .foregroundStyle(.secondary)
                Button("Добавить расход") { editor = .expense(nil) }
            }
            ForEach(expenses) { expense in
                let category = Category(rawValue: expense.category) ?? .other
                HStack(spacing: 12) {
                    Label(category.title, systemImage: category.symbol)
                        .frame(minWidth: 113, alignment: .leading)
                    Text(FinanceCalendar.shortDate(expense.date))
                        .font(.subheadline).foregroundStyle(.secondary)
                    Text(expense.note)
                        .lineLimit(1).foregroundStyle(.secondary)
                    Spacer()
                    Text(Money.format(expense.amount))
                        .monospacedDigit().fontWeight(.medium)
                    Menu {
                        Button("Изменить") { editor = .expense(expense) }
                        Button("Удалить", role: .destructive) { expenseToDelete = expense }
                    } label: {
                        Label("Действия с расходом", systemImage: "ellipsis.circle").labelStyle(.iconOnly)
                    }
                    .fixedSize()
                }
                if expense != expenses.last { Divider() }
            }
        }
    }
}

private enum WeekEditor: Identifiable {
    case plan
    case expense(Expense?)

    var id: String {
        switch self {
        case .plan: "plan"
        case let .expense(expense): expense.map { String(describing: $0.persistentModelID) } ?? "new-expense"
        }
    }
}

private struct PlanEditor: View {
    @Environment(\.modelContext) private var context
    @State private var income: String
    @State private var limits: [Category: String]
    @State private var repeatsLimits = false
    let monday: Date

    init(monday: Date, plan: WeekPlan?, categories: [CategorySummary]) {
        self.monday = monday
        _income = State(initialValue: plan.map { Money.input($0.income) } ?? "")
        _limits = State(initialValue: Dictionary(uniqueKeysWithValues: categories.map { row in
            (row.category, row.limit == 0 ? "" : Money.input(row.limit))
        }))
    }

    var body: some View {
        let salary = Money.parse(income)
        let values = limits.compactMap { category, text in Money.parse(text).map { (category.rawValue, $0) } }
        EditorSheet(title: "План недели", canSave: salary != nil && values.count == limits.count) {
            guard let salary else { return }
            let newLimits = Dictionary(uniqueKeysWithValues: values)
            try Ledger.saveWeekPlan(monday: monday, income: salary, limits: newLimits,
                                    repeatsLimits: repeatsLimits, context: context)
        } fields: {
            AmountField(title: "Зарплата", text: $income)
            Divider().padding(.vertical, 4)
            ForEach(Category.allCases) { category in
                AmountField(title: category.title, text: Binding(
                    get: { limits[category] ?? "" }, set: { limits[category] = $0 }
                ))
            }
            Divider().padding(.vertical, 4)
            Picker("Применить лимиты", selection: $repeatsLimits) {
                Text("Только на эту неделю").tag(false)
                Text("На эту и следующие недели").tag(true)
            }
        }
    }
}

private struct ExpenseEditor: View {
    @Environment(\.modelContext) private var context
    @State private var amount: String
    @State private var category: Category
    @State private var date: Date
    @State private var note: String
    let expense: Expense?

    init(range: Range<Date>, expense: Expense?) {
        self.expense = expense
        let today = FinanceCalendar.today
        _date = State(initialValue: expense?.date ?? (range.contains(today) ? today : range.lowerBound))
        _category = State(initialValue: Category(rawValue: expense?.category ?? "") ?? .food)
        _amount = State(initialValue: expense.map { Money.input($0.amount) } ?? "")
        _note = State(initialValue: expense?.note ?? "")
    }

    var body: some View {
        let value = Money.parse(amount) ?? 0
        EditorSheet(title: expense == nil ? "Добавить расход" : "Изменить расход", canSave: value > 0) {
            try Ledger.save(context) {
                let day = FinanceCalendar.day(date)
                let comment = note.trimmingCharacters(in: .whitespacesAndNewlines)
                if let expense {
                    expense.date = day
                    expense.category = category.rawValue
                    expense.amount = value
                    expense.note = comment
                } else {
                    context.insert(Expense(date: day, category: category.rawValue, amount: value, note: comment))
                }
            }
        } fields: {
            AmountField(title: "Сумма", text: $amount)
            Picker("Категория", selection: $category) {
                ForEach(Category.allCases) { Text($0.title).tag($0) }
            }
            DatePicker("Дата", selection: $date, displayedComponents: .date)
            TextField("Комментарий", text: $note, prompt: Text("Необязательно"))
        }
    }
}
