import SwiftUI
import SwiftData
import UniformTypeIdentifiers
import ExpenseCore

struct ImportPreviewView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var session: ImportSession
    @Query(sort: \Account.sortOrder) private var accounts: [Account]
    @State private var result: ImportSession.Result?
    @State private var aiStatus: String?
    @State private var runningAI = false

    var body: some View {
        NavigationStack {
            List {
                if let result {
                    doneSection(result)
                } else {
                    summarySection
                    if session.statement.needsAccountSelection { accountPicker }
                    checksSection
                    rowsSection
                }
            }
            .screenBackground()
            .navigationTitle(result == nil ? "Import preview" : "Imported")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if result == nil {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Import \(session.newCount + session.mergeCount)") {
                            withAnimation { result = session.commit() }
                        }
                        .bold()
                        .disabled(session.newCount + session.mergeCount == 0 || (session.statement.needsAccountSelection && session.selectedAccount == nil))
                    }
                } else {
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                }
            }
        }
    }

    private var summarySection: some View {
        Section {
            LabeledContent("File", value: session.fileName)
            LabeledContent("Format", value: session.statement.provider.rawValue)
            if let r = session.dateRange {
                LabeledContent("Dates", value: "\(r.lowerBound.date().formatted(date: .abbreviated, time: .omitted)) – \(r.upperBound.date().formatted(date: .abbreviated, time: .omitted))")
            }
            HStack(spacing: 0) {
                stat("\(session.newCount)", "new", .green)
                stat("\(session.duplicateCount)", "already in", .secondary)
                stat("\(session.mergeCount)", "matched", .blue)
                stat("\(session.transferCount)", "transfers", .purple)
            }
            .padding(.vertical, 4)
            if !session.accountsToCreate.isEmpty {
                Label("New account\(session.accountsToCreate.count > 1 ? "s" : ""): \(session.accountsToCreate.map(\.suggestedName).joined(separator: ", "))",
                      systemImage: "plus.circle").font(.footnote)
            }
            if session.uncategorizedCount > 0 {
                Label("\(session.uncategorizedCount) without a category\(Keychain.apiKey == nil ? "" : " — Claude will suggest some after import")",
                      systemImage: "questionmark.circle").font(.footnote).foregroundStyle(.orange)
            }
        } footer: {
            Text("Matched = entries you logged by hand (or via Shortcuts) that are the same purchase; they're merged, not duplicated. Transfers (card bills, ATM) don't count as spending.")
        }
    }

    private var accountPicker: some View {
        Section {
            Picker("Account", selection: $session.selectedAccount) {
                Text("Choose…").tag(Account?.none)
                ForEach(accounts.filter { $0.kind.isSpendingAccount }) { a in Text(a.name).tag(Account?.some(a)) }
            }
        } header: {
            Text("Which account is this CSV from?")
        } footer: {
            Text("CSV files don't say which card they belong to. Picking the right one lets duplicates be detected.")
        }
    }

    @ViewBuilder private var checksSection: some View {
        if !session.statement.totalChecks.isEmpty || session.statement.latestBalance != nil || session.hasRunningBalance {
            Section("Checks") {
                if session.hasRunningBalance { balanceChainRow }
                if session.continuityKnown {
                    if let g = session.continuityGap {
                        checkRow(ok: false, title: "Gap since your last statement",
                                 detail: "\(Money.format(abs(g.amount))) \(g.amount < 0 ? "left" : "came into") the account between \(g.from.date().formatted(.dateTime.day().month(.abbreviated))) and \(g.to.date().formatted(.dateTime.day().month(.abbreviated))) that no file you imported shows.")
                    } else {
                        checkRow(ok: true, title: "Continues from your last statement", detail: "The balance follows on from what ExpenseT already knew.")
                    }
                }
                ForEach(session.statement.totalChecks, id: \.label) { c in
                    HStack {
                        Image(systemName: c.matches ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                            .foregroundStyle(c.matches ? .green : .orange)
                        VStack(alignment: .leading) {
                            Text(c.matches ? "Total matches the statement" : "Total differs from the statement").font(.subheadline)
                            Text("\(c.label): \(Money.format(c.reported)) reported, \(Money.format(c.computed)) read").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                if let b = session.statement.latestBalance {
                    LabeledContent("Balance on \(b.date.date().formatted(date: .abbreviated, time: .omitted))", value: Money.format(b.balance))
                }
            }
        }
    }

    @ViewBuilder private var balanceChainRow: some View {
        let breaks = session.balanceBreaks
        if breaks.isEmpty {
            checkRow(ok: true, title: "Balances add up line by line", detail: "Every line's balance follows from the one before.")
        } else {
            let out = breaks.map(\.difference).filter { $0 < 0 }.reduce(Decimal(0), +)
            let inn = breaks.map(\.difference).filter { $0 > 0 }.reduce(Decimal(0), +)
            DisclosureGroup {
                ForEach(breaks, id: \.self) { b in
                    HStack {
                        Text(b.date.date().formatted(.dateTime.day().month(.abbreviated).year(.twoDigits))).font(.caption.monospacedDigit())
                        Text("before “\(MerchantText.short(b.description, max: 20))”").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        Spacer()
                        Text(Money.format(b.difference, signed: true)).font(.caption.monospacedDigit())
                    }
                }
            } label: {
                checkRow(ok: false, title: "This file is missing some lines",
                         detail: "\(Money.format(abs(out))) left the account\(inn > 0 ? " and \(Money.format(inn)) came in" : "") in \(breaks.count) places this file doesn't list. Bank \"recent transactions\" exports can skip lines; exporting the full account history for the period fixes it.")
            }
        }
    }

    private func checkRow(ok: Bool, title: String, detail: String) -> some View {
        HStack(alignment: .top) {
            Image(systemName: ok ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(ok ? .green : .orange)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline)
                Text(detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var rowsSection: some View {
        Section("Transactions") {
            ForEach(session.rows.prefix(300)) { row in
                HStack(spacing: 10) {
                    CategoryIcon(name: row.categorization.category, size: 28)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(row.parsed.merchant).font(.subheadline).lineLimit(1)
                        Text("\(row.parsed.date.date().formatted(.dateTime.day().month(.abbreviated).year(.twoDigits))) · \(row.categorization.category)")
                            .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 1) {
                        Text(Money.format(row.parsed.amount, signed: row.parsed.amount > 0)).font(.subheadline.monospacedDigit())
                        statusBadge(row)
                    }
                }
                .opacity(row.status == .duplicate ? 0.45 : 1)
            }
            if session.rows.count > 300 {
                Text("…and \(session.rows.count - 300) more").font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder private func statusBadge(_ row: ImportSession.Row) -> some View {
        switch row.status {
        case .duplicate: Text("already in").font(.caption2).foregroundStyle(.secondary)
        case .merge: Text("matched").font(.caption2).foregroundStyle(.blue)
        case .new:
            if row.parsed.kind == .transfer { Text("transfer").font(.caption2).foregroundStyle(.purple) }
            else { Text("new").font(.caption2).foregroundStyle(.green) }
        }
    }

    private func doneSection(_ r: ImportSession.Result) -> some View {
        Section {
            Label("\(r.inserted) added", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
            if r.merged > 0 { Label("\(r.merged) matched with entries you logged", systemImage: "link") }
            if r.duplicates > 0 { Label("\(r.duplicates) skipped (already imported)", systemImage: "arrow.uturn.left") }
            if !r.uncategorizedMerchants.isEmpty {
                if Keychain.apiKey != nil {
                    if runningAI {
                        HStack { ProgressView(); Text("Asking Claude about \(r.uncategorizedMerchants.count) merchants…") }
                    } else if let aiStatus {
                        Text(aiStatus).font(.footnote)
                    }
                } else {
                    Text("\(r.uncategorizedMerchants.count) merchants need a category. Fix them from Transactions › Needs review, or add a Claude API key in More › AI categorization.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
        .task {
            guard Keychain.apiKey != nil, !r.uncategorizedMerchants.isEmpty, aiStatus == nil else { return }
            runningAI = true
            do {
                let n = try await AICategorization.run(merchants: r.uncategorizedMerchants)
                aiStatus = "Claude categorized \(n) transactions. Rules were saved so these merchants are known next time."
            } catch {
                aiStatus = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
            runningAI = false
        }
    }

    private func stat(_ value: String, _ label: String, _ color: Color) -> some View {
        VStack(spacing: 2) {
            Text(value).font(.title3.weight(.bold).monospacedDigit()).foregroundStyle(color)
            Text(label).font(.caption2).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }
}

/// UTTypes accepted by the Files picker.
enum ImportTypes {
    static var all: [UTType] {
        var t: [UTType] = [.commaSeparatedText, .plainText, .spreadsheet]
        if let x = UTType("org.openxmlformats.spreadsheetml.sheet") { t.append(x) }
        if let x = UTType("com.microsoft.excel.xls") { t.append(x) }
        if let x = UTType("com.apple.iwork.numbers.sheetpro") { t.append(x) }
        return t
    }
}
