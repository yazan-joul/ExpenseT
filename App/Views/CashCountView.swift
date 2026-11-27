import SwiftUI
import SwiftData
import ExpenseCore

/// "Count my cash": compares the wallet with what the app expected and records the difference.
struct CashCountView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var ctx
    @Query(sort: \Account.sortOrder) private var accounts: [Account]
    @State private var text = ""
    @State private var surplus: Store.SurplusChoice = .received
    @FocusState private var focused: Bool

    private var cash: Account? { accounts.first { $0.kind == .cash } }
    private var expected: Decimal? { cash.flatMap(Store.expectedCash) }
    private var counted: Decimal? {
        let clean = text.replacingOccurrences(of: ",", with: "").trimmingCharacters(in: .whitespaces)
        return clean.isEmpty ? nil : Decimal(string: clean, locale: Locale(identifier: "en_US_POSIX"))
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    Card {
                        Text("How much cash is in your wallet?").font(.headline)
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text("₪").font(.system(size: 34, weight: .semibold, design: .rounded)).foregroundStyle(.secondary)
                            TextField("0", text: $text)
                                .keyboardType(.decimalPad)
                                .font(.system(size: 44, weight: .bold, design: .rounded)).monospacedDigit()
                                .focused($focused)
                        }
                        if let expected {
                            HStack {
                                Text("ExpenseT expects").foregroundStyle(.secondary)
                                Spacer()
                                Text(Money.format(expected)).monospacedDigit().fontWeight(.semibold)
                            }
                            .font(.subheadline)
                            if let s = cash?.latestSnapshot {
                                Text("Last count \(Money.format(s.balance)) on \(s.date.formatted(.dateTime.weekday(.wide).day().month(.abbreviated))), plus ATM withdrawals, minus cash you logged since.")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        } else {
                            Text("This is your first count. From now on ExpenseT adds ATM withdrawals and subtracts cash you log, and shows what's missing next time you count.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }

                    if let counted, let expected { outcome(CashLedger.gap(expected: expected, counted: counted)) }
                }
                .padding(.horizontal)
                .padding(.top, 8)
            }
            .screenBackground()
            .navigationTitle("Count cash")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        guard let counted else { return }
                        Store.recordCashCount(counted, surplus: surplus, ctx: ctx)
                        dismiss()
                    }
                    .disabled(counted == nil)
                }
            }
            .onAppear { focused = true }
        }
        .presentationDetents([.large])
    }

    @ViewBuilder private func outcome(_ gap: CashGap) -> some View {
        Card {
            switch gap {
            case .match:
                Label("Matches — nothing missing", systemImage: "checkmark.seal.fill")
                    .font(.headline).foregroundStyle(.green)
            case .shortfall(let x):
                Label("\(Money.format(x)) less than expected", systemImage: "exclamationmark.circle.fill")
                    .font(.headline).foregroundStyle(.orange)
                Text("It will be logged as one expense, “Untracked cash”, so this month's spending includes it. Next time, log cash purchases with + or Siri to see what it went on.")
                    .font(.caption).foregroundStyle(.secondary)
            case .surplus(let x):
                Label("\(Money.format(x)) more than expected", systemImage: "plus.circle.fill")
                    .font(.headline).foregroundStyle(.teal)
                Picker("Where did it come from?", selection: $surplus) {
                    Text("Someone gave me cash").tag(Store.SurplusChoice.received)
                    Text("Just fix the balance").tag(Store.SurplusChoice.justFix)
                }
                .pickerStyle(.segmented)
                Text(surplus == .received ? "Logged as money received." : "No income is logged; only the balance changes.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

/// Overview card: what should be in the wallet, and this month's ATM cash vs logged cash spending.
struct CashCard: View {
    let cash: Account
    let month: MonthKey
    var onCount: () -> Void

    var body: some View {
        let flow = CashLedger.monthFlow(Store.cashEntries(cash), month: month)
        Card {
            HStack {
                SectionLabel(title: "Cash")
                Spacer()
                Button(action: onCount) {
                    Label("Count cash", systemImage: "banknote").font(.caption.weight(.semibold))
                }
                .buttonStyle(.borderedProminent).buttonBorderShape(.capsule).controlSize(.small)
            }
            if let expected = cash.estimatedBalance, let snap = cash.latestSnapshot {
                HStack(alignment: .firstTextBaseline) {
                    Text(Money.format(expected)).font(.title2.weight(.bold)).monospacedDigit()
                    Text("should be in your wallet").font(.subheadline).foregroundStyle(.secondary)
                }
                Text("Last counted \(snap.date.formatted(.relative(presentation: .named)))").font(.caption).foregroundStyle(.secondary)
            }
            HStack(spacing: 10) {
                StatPill(label: "From ATMs", value: Money.format(flow.withdrawn.double), symbol: "arrow.down")
                StatPill(label: "Logged spent", value: Money.format(flow.logged.double), symbol: "cart")
                StatPill(label: "Not logged", value: Money.format(flow.notLogged.double),
                         color: flow.notLogged > 0 ? .orange : .primary, symbol: "questionmark")
            }
            if cash.latestSnapshot == nil {
                Text("Count your wallet once and ExpenseT will track what's left and what wasn't logged.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}
