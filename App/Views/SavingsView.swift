import SwiftUI
import SwiftData
import Charts
import ExpenseCore

struct SavingsView: View {
    @Environment(\.modelContext) private var ctx
    @Query(sort: \Account.sortOrder) private var accounts: [Account]
    @Query private var jamiyas: [Jamiya]
    @State private var editingJamiya: Jamiya?
    @State private var creatingJamiya = false
    @State private var snapshotAccount: Account?
    @EnvironmentObject private var router: AppRouter

    private var funds: [Account] { accounts.filter { $0.kind == .childSavings || $0.kind == .pension } }

    private var netWorth: Double {
        var total = 0.0
        for a in accounts where a.kind == .bank || a.kind == .cash || a.kind == .childSavings || a.kind == .pension {
            total += (a.estimatedBalance ?? a.latestSnapshot?.balance ?? 0).double
        }
        for j in jamiyas where !j.payoutReceived { total += j.paidIn.double }
        return total
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    Card {
                        Text("Net worth (estimate)").font(.subheadline).foregroundStyle(.secondary)
                        Text(Money.format(netWorth)).font(.system(size: 36, weight: .bold, design: .rounded)).monospacedDigit()
                        ForEach(accounts.filter { [.bank, .cash].contains($0.kind) }) { a in
                            HStack {
                                Label(a.name, systemImage: a.kind.symbol)
                                Spacer()
                                if let b = a.estimatedBalance {
                                    Text(Money.format(b)).monospacedDigit()
                                } else if a.kind == .cash {
                                    Button("Count cash") { router.showCashCount = true }
                                        .font(.caption.weight(.semibold)).buttonStyle(.bordered).buttonBorderShape(.capsule).controlSize(.small)
                                } else {
                                    Text("—").foregroundStyle(.secondary)
                                }
                            }
                            .font(.subheadline)
                            .contentShape(Rectangle())
                            .onTapGesture { if a.kind == .cash { router.showCashCount = true } }
                        }
                        Text("Bank balance comes from the latest Discount import. Cash = your last wallet count + ATM withdrawals − cash you logged since. Tap Cash to count.")
                            .font(.caption2).foregroundStyle(.secondary)
                    }

                    jamiyaSection

                    ForEach(funds) { fund in fundCard(fund) }
                }
                .padding(.horizontal)
                .padding(.bottom, 24)
            }
            .screenBackground()
            .navigationTitle("Savings")
            .toolbar {
                Menu {
                    Button("Count cash") { router.showCashCount = true }
                    ForEach(accounts.filter { [.bank, .childSavings, .pension].contains($0.kind) }) { a in
                        Button("Update \(a.name) balance") { snapshotAccount = a }
                    }
                } label: { Image(systemName: "square.and.pencil") }
            }
            .sheet(item: $snapshotAccount) { SnapshotEditor(account: $0) }
            .sheet(item: $editingJamiya) { JamiyaEditor(jamiya: $0) }
            .sheet(isPresented: $creatingJamiya) { JamiyaEditor(jamiya: nil) }
        }
    }

    @ViewBuilder private var jamiyaSection: some View {
        if jamiyas.isEmpty {
            Card {
                Label("Jamiya (جمعية)", systemImage: "person.3").font(.headline)
                Text("Track your monthly contribution and the payout month. Contributions count as savings, not spending.")
                    .font(.footnote).foregroundStyle(.secondary)
                Button("Set up Jamiya") { creatingJamiya = true }.buttonStyle(.borderedProminent)
            }
        }
        ForEach(jamiyas) { j in JamiyaCard(jamiya: j, onEdit: { editingJamiya = j }) }
    }

    private func fundCard(_ fund: Account) -> some View {
        let points = fund.snapshots.sorted { $0.date < $1.date }
        return Card {
            HStack {
                Label(fund.name, systemImage: fund.kind.symbol).font(.headline)
                Spacer()
                Button("Update") { snapshotAccount = fund }.font(.subheadline)
            }
            if let last = points.last {
                Text(Money.format(last.balance)).font(.title2.weight(.bold).monospacedDigit())
                HStack(spacing: 6) {
                    Text("as of \(last.date.formatted(date: .abbreviated, time: .omitted))")
                    if points.count >= 2 {
                        let first = points.first!
                        let change = (last.balance - first.balance).double
                        Text("· \(Money.format(change, signed: true)) since \(first.date.formatted(.dateTime.month(.abbreviated).year()))")
                            .foregroundStyle(change >= 0 ? .green : .red)
                    }
                }
                .font(.caption).foregroundStyle(.secondary)
                if points.count >= 2 {
                    Chart(points) { p in
                        LineMark(x: .value("Date", p.date), y: .value("₪", p.balance.double))
                            .interpolationMethod(.monotone)
                        AreaMark(x: .value("Date", p.date), y: .value("₪", p.balance.double))
                            .foregroundStyle(Color.accentColor.opacity(0.12))
                            .interpolationMethod(.monotone)
                    }
                    .frame(height: 120)
                }
            } else {
                Text("No balance yet. Enter the balance from your fund statement or app.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
    }
}

struct JamiyaCard: View {
    @Environment(\.modelContext) private var ctx
    @Bindable var jamiya: Jamiya
    var onEdit: () -> Void
    @State private var payingMonth: Int?

    var body: some View {
        Card {
            HStack {
                Label(jamiya.name, systemImage: "person.3").font(.headline)
                Spacer()
                Button("Edit", action: onEdit).font(.subheadline)
            }
            HStack(alignment: .firstTextBaseline) {
                Text(Money.format(jamiya.paidIn)).font(.title2.weight(.bold).monospacedDigit())
                Text("paid in · \(jamiya.paidMonths.count)/\(jamiya.months) months").font(.caption).foregroundStyle(.secondary)
            }
            ProgressView(value: Double(jamiya.paidMonths.count), total: Double(max(jamiya.months, 1)))
            HStack {
                Image(systemName: jamiya.payoutReceived ? "checkmark.seal.fill" : "calendar")
                    .foregroundStyle(jamiya.payoutReceived ? .green : .orange)
                Text(jamiya.payoutReceived ? "Payout of \(Money.format(jamiya.payoutAmount)) received"
                     : "Payout \(Money.format(jamiya.payoutAmount)) in \(jamiya.payoutMonth.longName)")
                    .font(.subheadline)
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 6), spacing: 6) {
                ForEach(1...max(jamiya.months, 1), id: \.self) { n in
                    let paid = jamiya.paidMonths.contains(n)
                    let m = jamiya.monthKey(number: n)
                    Button { toggle(n) } label: {
                        VStack(spacing: 1) {
                            Text(m.shortName).font(.caption2.weight(.semibold))
                            Text(String(m.year % 100)).font(.system(size: 9))
                        }
                        .frame(maxWidth: .infinity, minHeight: 36)
                        .background(paid ? Color.green.opacity(0.85) : (n == jamiya.payoutMonthNumber ? Color.orange.opacity(0.2) : Color(.tertiarySystemFill)),
                                    in: RoundedRectangle(cornerRadius: 8))
                        .foregroundStyle(paid ? .white : .primary)
                    }
                    .buttonStyle(.plain)
                }
            }
            if !jamiya.payoutReceived {
                Button("Mark payout received") { receivePayout() }.font(.subheadline)
            }
            Text("Tap a month to mark it paid. It records ₪\(Money.format(jamiya.monthlyAmount).replacingOccurrences(of: "₪", with: "")) moving from Cash to savings (not spending); you'll see it in Transactions as \(jamiya.name).")
                .font(.caption2).foregroundStyle(.secondary)
        }
    }

    private func jamiyaAccount() -> Account {
        if let a = Store.accounts(ctx).first(where: { $0.kind == .jamiya }) { return a }
        let a = Account(name: "Jamiya", kind: .jamiya)
        ctx.insert(a)
        return a
    }

    private func toggle(_ n: Int) {
        let tag = "jamiya:\(jamiya.id.uuidString):\(n)"
        let all = (try? ctx.fetch(FetchDescriptor<Txn>())) ?? []
        if let i = jamiya.paidMonths.firstIndex(of: n) {
            jamiya.paidMonths.remove(at: i)
            for t in all where t.importHash?.hasPrefix(tag) == true { ctx.delete(t) }
        } else {
            jamiya.paidMonths.append(n)
            // The current month is dated today (when the cash actually left); past months on their 1st.
            let month = jamiya.monthKey(number: n)
            let date = month == MonthKey(Date()) ? Date() : month.firstDay.date()
            let out = Txn(account: Store.cashAccount(ctx), date: date, amount: -jamiya.monthlyAmount, rawDescription: "Jamiya contribution \(n)",
                          merchant: jamiya.name, category: "Savings", kind: .savings, source: .manual)
            out.importHash = tag + ":out"
            let into = Txn(account: jamiyaAccount(), date: date, amount: jamiya.monthlyAmount, rawDescription: "Jamiya contribution \(n)",
                           merchant: jamiya.name, category: "Savings", kind: .savings, source: .manual)
            into.importHash = tag + ":in"
            ctx.insert(out)
            ctx.insert(into)
        }
        try? ctx.save()
    }

    private func receivePayout() {
        jamiya.payoutReceived = true
        let date = Date()
        let tag = "jamiya:\(jamiya.id.uuidString):payout"
        let out = Txn(account: jamiyaAccount(), date: date, amount: -jamiya.payoutAmount, rawDescription: "Jamiya payout",
                      merchant: jamiya.name, category: "Savings", kind: .savings, source: .manual)
        out.importHash = tag + ":out"
        let into = Txn(account: Store.cashAccount(ctx), date: date, amount: jamiya.payoutAmount, rawDescription: "Jamiya payout",
                       merchant: jamiya.name, category: "Savings", kind: .savings, source: .manual)
        into.importHash = tag + ":in"
        ctx.insert(out)
        ctx.insert(into)
        try? ctx.save()
    }
}

struct JamiyaEditor: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var ctx
    let jamiya: Jamiya?

    @State private var name = "Jamiya"
    @State private var monthly = "500"
    @State private var start = Date()
    @State private var months = 12
    @State private var payoutNumber = 12
    @State private var payout = "6000"

    var body: some View {
        NavigationStack {
            Form {
                TextField("Name", text: $name)
                HStack { Text("Monthly ₪"); TextField("500", text: $monthly).keyboardType(.decimalPad).multilineTextAlignment(.trailing) }
                DatePicker("First month", selection: $start, displayedComponents: .date)
                Stepper("Months: \(months)", value: $months, in: 2...60)
                Stepper("Your payout: month \(payoutNumber) (\(MonthKey(start).adding(months: payoutNumber - 1).longName))", value: $payoutNumber, in: 1...months)
                HStack { Text("Payout ₪"); TextField("6000", text: $payout).keyboardType(.decimalPad).multilineTextAlignment(.trailing) }
                if let jamiya {
                    Section { Button("Delete Jamiya", role: .destructive) { ctx.delete(jamiya); try? ctx.save(); dismiss() } }
                }
            }
            .navigationTitle(jamiya == nil ? "New Jamiya" : "Edit Jamiya")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save", action: save) }
            }
            .onAppear {
                if let j = jamiya {
                    name = j.name; monthly = "\(j.monthlyAmount)"; start = j.startMonth; months = j.months
                    payoutNumber = j.payoutMonthNumber; payout = "\(j.payoutAmount)"
                } else {
                    payout = "\(500 * months)"
                }
            }
            .onChange(of: months) { _, m in if payoutNumber > m { payoutNumber = m } }
        }
    }

    private func save() {
        let m = Money.parse(monthly) ?? 1000
        let p = Money.parse(payout) ?? m * Decimal(months)
        let startDay = MonthKey(start).firstDay.date()
        if let j = jamiya {
            j.name = name; j.monthlyAmount = m; j.startMonth = startDay; j.months = months
            j.payoutMonthNumber = payoutNumber; j.payoutAmount = p
            j.paidMonths = j.paidMonths.filter { $0 <= months }
        } else {
            ctx.insert(Jamiya(name: name, monthlyAmount: m, startMonth: startDay, months: months, payoutMonthNumber: payoutNumber, payoutAmount: p))
        }
        try? ctx.save()
        dismiss()
    }
}

struct SnapshotEditor: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var ctx
    let account: Account
    @State private var amount = ""
    @State private var date = Date()

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack { Text("Balance ₪"); TextField("0", text: $amount).keyboardType(.decimalPad).multilineTextAlignment(.trailing) }
                    DatePicker("As of", selection: $date, displayedComponents: .date)
                } footer: {
                    Text(account.kind == .cash ? "Count your cash; later cash expenses and ATM withdrawals adjust from here." : "Copy the balance from the statement or the provider's app.")
                }
                if !account.snapshots.isEmpty {
                    Section("History") {
                        ForEach(account.snapshots.sorted { $0.date > $1.date }) { s in
                            HStack {
                                Text(s.date.formatted(date: .abbreviated, time: .omitted))
                                Spacer()
                                Text(Money.format(s.balance)).monospacedDigit()
                            }
                            .swipeActions { Button(role: .destructive) { ctx.delete(s); try? ctx.save() } label: { Label("Delete", systemImage: "trash") } }
                        }
                    }
                }
            }
            .navigationTitle(account.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        let clean = amount.replacingOccurrences(of: ",", with: "")
                        if let v = Decimal(string: clean, locale: Locale(identifier: "en_US_POSIX")) {
                            ctx.insert(BalanceSnapshot(account: account, date: date, balance: v, note: "Manual"))
                            try? ctx.save()
                        }
                        dismiss()
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
