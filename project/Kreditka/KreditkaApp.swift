import Combine
import Sparkle
import SwiftData
import SwiftUI

@main
struct KreditkaApp: App {
    private let storage = Result { try Ledger.makeContainer() }
    private let updates: SPUStandardUpdaterController? = {
        guard let key = Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") as? String,
              Data(base64Encoded: key)?.count == 32 else { return nil }
        return SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)
    }()

    var body: some Scene {
        Window("Бюджет", id: "budget") {
            switch storage {
            case let .success(container):
                BudgetWindow()
                    .modelContainer(container)
            case let .failure(error):
                ContentUnavailableView {
                    Label("Не удалось открыть бюджет", systemImage: "exclamationmark.triangle")
                } description: {
                    Text(error.localizedDescription)
                }
                .textSelection(.enabled)
            }
        }
        .defaultSize(width: 1080, height: 780)
        .commands {
            CommandGroup(after: .appInfo) {
                if let updates {
                    CheckForUpdatesButton(updater: updates.updater)
                }
            }
        }
    }
}

private struct CheckForUpdatesButton: View {
    let updater: SPUUpdater
    @State private var canCheck = false

    var body: some View {
        Button("Проверить обновления…") { updater.checkForUpdates() }
            .disabled(!canCheck)
            .onReceive(updater.publisher(for: \.canCheckForUpdates)) { canCheck = $0 }
    }
}

private enum BudgetSection: String, CaseIterable, Identifiable {
    case week = "Неделя"
    case cards = "Кредитки"

    var id: Self { self }
    var symbol: String { self == .week ? "calendar" : "creditcard" }
}

private struct BudgetWindow: View {
    @State private var section: BudgetSection? = .week
    @State private var monday = FinanceCalendar.monday(FinanceCalendar.today)

    var body: some View {
        NavigationSplitView {
            List(BudgetSection.allCases, selection: $section) { item in
                Label(item.rawValue, systemImage: item.symbol)
                    .tag(item)
            }
            .listStyle(.sidebar)
            .navigationTitle("Бюджет")
            .navigationSplitViewColumnWidth(min: 155, ideal: 188, max: 240)
        } detail: {
            switch section ?? .week {
            case .week:
                WeekView(monday: $monday)
            case .cards:
                CardsView()
            }
        }
        .environment(\.locale, Locale(identifier: "ru_RU"))
        .environment(\.calendar, FinanceCalendar.calendar)
        .environment(\.timeZone, FinanceCalendar.timeZone)
        .tint(BudgetTheme.accent)
        .frame(minWidth: 700, minHeight: 540)
    }
}

enum BudgetTheme {
    static let canvas = Color(nsColor: NSColor(name: nil) { appearance in
        let dark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        return dark ? NSColor(srgbRed: 0.075, green: 0.10, blue: 0.11, alpha: 1)
                    : NSColor(srgbRed: 0.93, green: 0.95, blue: 0.95, alpha: 1)
    })
    static let panel = Color(nsColor: .controlBackgroundColor)
    static let line = Color(nsColor: .separatorColor).opacity(0.55)
    static let accent = Color(nsColor: NSColor(name: nil) { appearance in
        let dark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        return dark ? NSColor(srgbRed: 0.42, green: 0.80, blue: 0.72, alpha: 1)
                    : NSColor(srgbRed: 0.09, green: 0.40, blue: 0.36, alpha: 1)
    })
    static let green = Color(red: 0.15, green: 0.68, blue: 0.47)
    static let amber = Color(red: 0.94, green: 0.70, blue: 0.23)
    static let red = Color(red: 0.88, green: 0.32, blue: 0.39)
    static let title = Font.system(size: 36, weight: .semibold, design: .rounded)

    static func panelShape(radius: CGFloat = 16) -> some InsettableShape {
        RoundedRectangle(cornerRadius: radius, style: .continuous)
    }
}

struct BudgetProgressBar: View {
    enum Direction { case spending, payoff }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let value: Double
    let direction: Direction
    var height: CGFloat = 7

    var body: some View {
        let progress = min(1, max(0, value))
        let colors = direction == .spending
            ? [BudgetTheme.green, BudgetTheme.amber, BudgetTheme.red]
            : [BudgetTheme.red, BudgetTheme.amber, BudgetTheme.green]

        GeometryReader { geometry in
            Capsule().fill(colors[0].opacity(0.13))
                .overlay {
                    if progress > 0 {
                        Capsule()
                            .fill(LinearGradient(colors: colors, startPoint: .leading, endPoint: .trailing))
                            .mask(alignment: .leading) {
                                Capsule().frame(width: geometry.size.width * progress)
                            }
                    }
                }
                .animation(reduceMotion ? nil : .easeOut(duration: 0.25), value: progress)
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

struct DashboardGroup<Content: View>: View {
    let title: String
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: 14, content: content)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(18)
                .background(BudgetTheme.panel, in: BudgetTheme.panelShape())
                .overlay { BudgetTheme.panelShape().strokeBorder(BudgetTheme.line, lineWidth: 1) }
        }
    }
}

struct MoneyTotal: View {
    let title: String
    let amount: Int64
    var accent = false

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.subheadline).foregroundStyle(.secondary)
            Text(Money.format(amount))
                .font(.system(size: accent ? 31 : 21, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(amount < 0 ? Color.red : Color.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.65)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

struct DateNavigator: View {
    let range: Range<Date>
    let earlier: () -> Void
    let later: () -> Void
    let today: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            ControlGroup {
                Button(action: earlier) { Image(systemName: "chevron.left") }
                    .accessibilityLabel("Предыдущий период")
                    .help("Предыдущий период")
                Button(action: later) { Image(systemName: "chevron.right") }
                    .accessibilityLabel("Следующий период")
                    .help("Следующий период")
            }
            .fixedSize()
            Text(FinanceCalendar.rangeTitle(range))
                .font(.subheadline.weight(.medium))
                .monospacedDigit()
            Button("Сегодня", action: today)
                .disabled(range.contains(FinanceCalendar.today))
        }
    }
}

struct EditorSheet<Fields: View>: View {
    @Environment(\.dismiss) private var dismiss
    @State private var error: String?
    let title: String
    var actionTitle = "Сохранить"
    let canSave: Bool
    let save: () throws -> Void
    @ViewBuilder let fields: () -> Fields

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(title).font(.title2.weight(.semibold))
            Form(content: fields)
                .formStyle(.columns)
            if let error {
                Label(error, systemImage: "exclamationmark.circle")
                    .foregroundStyle(.red)
            }
            HStack {
                Spacer()
                Button("Отмена") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(actionTitle) {
                    do {
                        try save()
                        dismiss()
                    } catch {
                        self.error = error.localizedDescription
                    }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!canSave)
            }
        }
        .padding(24)
        .frame(minWidth: 450, maxWidth: 540)
    }
}

struct AmountField: View {
    let title: String
    @Binding var text: String

    var body: some View {
        LabeledContent(title) {
            HStack(spacing: 7) {
                TextField("0,00", text: $text)
                    .labelsHidden()
                    .multilineTextAlignment(.trailing)
                    .monospacedDigit()
                    .accessibilityLabel(title)
                Text("₽").foregroundStyle(.secondary)
            }
        }
    }
}
