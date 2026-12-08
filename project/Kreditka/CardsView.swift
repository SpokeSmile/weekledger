import SwiftData
import SwiftUI

struct CardsView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \CreditCard.name) private var cards: [CreditCard]
    @Query private var records: [PaymentRecord]
    @State private var editor: CardSheet?
    @State private var cardToDelete: CreditCard?
    @State private var saveError: String?

    var body: some View {
        let schedules = cards.map { PaymentSchedule(card: $0, records: records) }

        ScrollView {
            LazyVStack(alignment: .leading, spacing: 24) {
                HStack {
                    Text("Кредитки")
                        .font(BudgetTheme.title)
                        .accessibilityAddTraits(.isHeader)
                    Spacer()
                    Button("Добавить кредитку", systemImage: "plus") { editor = .card(nil) }
                        .buttonStyle(.bordered)
                        .keyboardShortcut("n", modifiers: .command)
                }
                overview(schedules)
                if cards.isEmpty {
                    DashboardGroup(title: "Мои кредитки") {
                        Text("Добавь первую карту, чтобы увидеть график выплат.")
                            .foregroundStyle(.secondary)
                    }
                }
                ForEach(schedules, id: \.card.id) { schedule in
                    cardSection(schedule.card, schedule: schedule)
                }
            }
            .frame(maxWidth: 1040)
            .padding(26)
            .frame(maxWidth: .infinity)
        }
        .background(BudgetTheme.canvas)
        .navigationTitle("Кредитки")
        .sheet(item: $editor) { editor in
            switch editor {
            case let .card(card):
                CardEditor(card: card)
            case let .payment(payment, card, markPaid):
                PaymentEditor(payment: payment, card: card, markPaid: markPaid,
                              existing: records.first { $0.key == payment.id })
            }
        }
        .alert("Удалить кредитку?", isPresented: Binding(
            get: { cardToDelete != nil }, set: { if !$0 { cardToDelete = nil } }
        ), presenting: cardToDelete) { card in
            Button("Отмена", role: .cancel) {}
            Button("Удалить кредитку", role: .destructive) {
                performChange { try Ledger.deleteCard(card, context: context) }
            }
        } message: { card in
            Text("Карта «\(card.name)» и её запланированные взносы будут удалены. Оплаченные взносы останутся в бюджете.")
        }
        .alert("Не удалось сохранить изменения", isPresented: Binding(
            get: { saveError != nil }, set: { if !$0 { saveError = nil } }
        )) {
            Button("ОК") { saveError = nil }
        } message: {
            Text(saveError ?? "")
        }
    }

    private func overview(_ schedules: [PaymentSchedule]) -> some View {
        let count = PaymentSchedule.weeksWithPayments(in: schedules)
        let lastDate = schedules.compactMap(\.lastDate).max()

        return DashboardGroup(title: "Погашение") {
            HStack(alignment: .top, spacing: 16) {
                MoneyTotal(title: "Общий долг", amount: WeekSummary.sum(cards.map(\.balance)), accent: true)
                forecastValue(title: "Недель с выплатами", value: count.formatted())
                forecastValue(title: "Последний платёж", value: lastDate.map(FinanceCalendar.shortDate) ?? "—")
            }
        }
    }

    private func forecastValue(title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.subheadline).foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 21, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func cardSection(_ card: CreditCard, schedule: PaymentSchedule) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 13) {
                HStack(alignment: .center, spacing: 13) {
                    Image(systemName: "creditcard")
                        .font(.system(size: 19, weight: .medium))
                        .foregroundStyle(BudgetTheme.accent)
                        .frame(width: 40, height: 40)
                        .background(BudgetTheme.accent.opacity(0.12), in: BudgetTheme.panelShape(radius: 11))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(card.name)
                            .font(.system(size: 21, weight: .semibold, design: .rounded))
                            .accessibilityAddTraits(.isHeader)
                        Text("\(Money.format(card.weeklyAmount)) в неделю")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Изменить") { editor = .card(card) }
                        .buttonStyle(.bordered)
                        .accessibilityLabel("Изменить карту \(card.name)")
                    Button("Удалить карту \(card.name)", systemImage: "trash", role: .destructive) {
                        cardToDelete = card
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.bordered)
                    .help("Удалить кредитку")
                }
                payoffProgress(card, schedule: schedule)
            }
            .padding(18)

            if !schedule.timeline.isEmpty {
                Rectangle().fill(BudgetTheme.line).frame(height: 1)
                VStack(alignment: .leading, spacing: 7) {
                    Text("График выплат")
                        .font(.headline)
                        .accessibilityAddTraits(.isHeader)
                        .padding(.bottom, 4)
                    scheduleHeader
                    LazyVStack(spacing: 3) {
                        ForEach(schedule.timeline.indices, id: \.self) { index in
                            paymentRow(schedule.timeline[index], for: card)
                        }
                    }
                }
                .padding(18)
            }
        }
        .background(BudgetTheme.panel, in: BudgetTheme.panelShape())
        .overlay { BudgetTheme.panelShape().strokeBorder(BudgetTheme.line, lineWidth: 1) }
    }

    private func payoffProgress(_ card: CreditCard, schedule: PaymentSchedule) -> some View {
        let percent = card.balance == 0 ? 100 : min(Int((schedule.progress * 100).rounded()), 99)

        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Погашено \(percent) %")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Text("Осталось \(Money.format(card.balance))")
                    .font(.subheadline.weight(.medium))
            }
            .monospacedDigit()
            BudgetProgressBar(value: schedule.progress, direction: .payoff, height: 9)
            Text("Внесено \(Money.format(schedule.paidTotal))")
                .font(.caption)
                .monospacedDigit()
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    private var scheduleHeader: some View {
        HStack(spacing: 10) {
            Text("Неделя и дата")
                .frame(maxWidth: .infinity, alignment: .leading)
            Text("Взнос")
                .frame(width: 77, alignment: .trailing)
            Text("Остаток долга")
                .frame(width: 89, alignment: .trailing)
            Text("Статус")
                .frame(width: 112, alignment: .trailing)
        }
        .font(.caption.weight(.medium))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 10)
        .accessibilityHidden(true)
    }

    private func paymentRow(_ entry: PaymentSchedule.Timeline.Entry, for card: CreditCard) -> some View {
        let payment = entry.payment
        let isPaid = entry.paid != nil

        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Неделя \(payment.weekNumber)")
                    .fontWeight(.semibold)
                Text(FinanceCalendar.shortDate(payment.date))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(Money.format(payment.amount))
                .fontWeight(.medium)
                .lineLimit(1)
                .minimumScaleFactor(0.65)
                .frame(width: 77, alignment: .trailing)
                .accessibilityLabel("Взнос \(Money.format(payment.amount))")
            Text(isPaid ? "—" : Money.format(payment.remaining))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.65)
                .frame(width: 89, alignment: .trailing)
                .accessibilityLabel("Остаток долга \(Money.format(payment.remaining))")
                .accessibilityHidden(isPaid)
            Group {
                if let paidDate = entry.paid?.paidDate {
                    VStack(alignment: .trailing, spacing: 3) {
                        Label("Оплачено", systemImage: "checkmark.circle.fill")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(BudgetTheme.accent)
                        if paidDate != payment.date {
                            Text(FinanceCalendar.shortDate(paidDate))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .accessibilityLabel("Дата оплаты \(FinanceCalendar.shortDate(paidDate))")
                        }
                    }
                } else {
                    paymentActions(payment, for: card)
                }
            }
            .frame(width: 112, alignment: .trailing)
        }
        .font(.subheadline)
        .monospacedDigit()
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(isPaid ? BudgetTheme.green.opacity(0.17) : BudgetTheme.canvas.opacity(0.60),
                    in: BudgetTheme.panelShape(radius: 8))
        .accessibilityElement(children: .contain)
    }

    private func paymentActions(_ payment: PlannedPayment, for card: CreditCard) -> some View {
        HStack(spacing: 5) {
            Button("Оплачено") {
                performChange {
                    try Ledger.writePayment(payment, for: card, date: FinanceCalendar.today,
                                            amount: payment.amount, markPaid: true, context: context)
                }
            }
            .buttonStyle(.bordered)
            .help("Отметить платёж на \(Money.format(payment.amount)) оплаченным сегодня")

            Menu {
                Button("Изменить платёж") { editor = .payment(payment, card, false) }
                Button("Указать дату и сумму оплаты") { editor = .payment(payment, card, true) }
            } label: {
                Label("Действия с платежом", systemImage: "ellipsis.circle")
                    .labelStyle(.iconOnly)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
        }
        .controlSize(.small)
    }

    private func performChange(_ change: () throws -> Void) {
        do {
            try change()
        } catch {
            saveError = error.localizedDescription
        }
    }
}

private enum CardSheet: Identifiable {
    case card(CreditCard?)
    case payment(PlannedPayment, CreditCard, Bool)

    var id: String {
        switch self {
        case let .card(card): card?.id.uuidString ?? "new-card"
        case let .payment(payment, _, markPaid): "\(payment.id)/\(markPaid)"
        }
    }
}

private struct CardEditor: View {
    @Environment(\.modelContext) private var context
    @State private var name: String
    @State private var balance: String
    @State private var contribution: String
    @State private var date: Date
    let card: CreditCard?

    init(card: CreditCard?) {
        self.card = card
        _name = State(initialValue: card?.name ?? "")
        _balance = State(initialValue: card.map { Money.input($0.balance) } ?? "")
        _contribution = State(initialValue: card.map { Money.input($0.weeklyAmount) } ?? "")
        _date = State(initialValue: card?.firstMonday ?? FinanceCalendar.nextMonday(FinanceCalendar.today))
    }

    var body: some View {
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let amount = Money.parse(balance)
        let weekly = Money.parse(contribution) ?? 0
        let first = FinanceCalendar.nextMonday(date)
        EditorSheet(title: card == nil ? "Добавить кредитку" : "Изменить кредитку",
                    canSave: !title.isEmpty && amount != nil && weekly > 0) {
            guard let amount else { return }
            try Ledger.save(context) {
                if let card {
                    card.name = title
                    card.balance = amount
                    card.weeklyAmount = weekly
                    card.firstMonday = first
                } else {
                    context.insert(CreditCard(name: title, balance: amount, firstMonday: first, weeklyAmount: weekly))
                }
            }
        } fields: {
            TextField("Название", text: $name, prompt: Text("Название карты"))
            AmountField(title: "Текущий долг", text: $balance)
            AmountField(title: "Взнос в неделю", text: $contribution)
            DatePicker("Первый платёж", selection: $date, displayedComponents: .date)
            if FinanceCalendar.day(date) != first {
                LabeledContent("Первый понедельник", value: FinanceCalendar.shortDate(first))
            }
        }
    }
}

private struct PaymentEditor: View {
    @Environment(\.modelContext) private var context
    @State private var date: Date
    @State private var amount: String
    let payment: PlannedPayment
    let card: CreditCard
    let markPaid: Bool
    let existing: PaymentRecord?

    init(payment: PlannedPayment, card: CreditCard, markPaid: Bool, existing: PaymentRecord?) {
        self.payment = payment
        self.card = card
        self.markPaid = markPaid
        self.existing = existing
        _date = State(initialValue: markPaid ? FinanceCalendar.today : payment.date)
        let proposedAmount = markPaid ? payment.amount : existing?.plannedAmount ?? payment.amount
        _amount = State(initialValue: Money.input(proposedAmount))
    }

    var body: some View {
        let sum = Money.parse(amount) ?? 0
        let day = FinanceCalendar.day(date)
        EditorSheet(title: markPaid ? "Отметить оплату" : "Изменить платёж",
                    actionTitle: markPaid ? "Подтвердить оплату" : "Сохранить",
                    canSave: sum > 0 && (!markPaid || day <= FinanceCalendar.today)) {
            try Ledger.writePayment(payment, for: card, date: day, amount: sum,
                                    markPaid: markPaid, context: context)
        } fields: {
            LabeledContent("Карта", value: card.name)
            DatePicker(markPaid ? "Дата оплаты" : "Дата платежа", selection: $date, displayedComponents: .date)
            AmountField(title: markPaid ? "Внесено" : "Сумма", text: $amount)
        }
    }
}
