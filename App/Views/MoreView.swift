import SwiftUI
import SwiftData
import UniformTypeIdentifiers
import ExpenseCore

struct MoreView: View {
    @EnvironmentObject private var router: AppRouter
    @Environment(\.modelContext) private var ctx
    @Environment(\.dismiss) private var dismiss
    @State private var importing = false
    @State private var restoring = false
    @State private var shareURL: URL?
    @State private var message: String?
    @State private var confirmWipe = false
    @State private var confirmRestore: URL?
    @AppStorage(Reminders.enabledKey) private var cashReminder = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button {
                        // The import preview opens from the main screen, so close Settings first.
                        dismiss()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { router.showImporter = true }
                    } label: {
                        Label("Import statement…", systemImage: "square.and.arrow.down")
                    }
                } header: {
                    Text("Import")
                } footer: {
                    Text("Max: “Transaction details” Excel export. Cal: “פירוט עסקאות וזיכויים” Excel or CSV. Discount: “עובר ושב” Excel. You can also share a file to ExpenseT from Mail or Files.")
                }

                Section("Setup") {
                    NavigationLink { AccountsView() } label: { Label("Accounts", systemImage: "building.columns") }
                    NavigationLink { CategoriesView() } label: { Label("Categories & budgets", systemImage: "tag") }
                    NavigationLink { RulesView() } label: { Label("Merchant rules", systemImage: "list.bullet.indent") }
                    NavigationLink { APIKeyView() } label: { Label("AI categorization (Claude)", systemImage: "sparkles") }
                }

                Section {
                    Toggle(isOn: Binding(get: { cashReminder }, set: { on in
                        Task { cashReminder = await Reminders.setEnabled(on) }
                    })) {
                        Label("Friday cash reminder", systemImage: "bell.badge")
                    }
                    Button { dismiss(); DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { router.showCashCount = true } } label: {
                        Label("Count cash now", systemImage: "banknote")
                    }
                } header: {
                    Text("Cash")
                } footer: {
                    Text("Every Friday at 9:00 you'll be reminded to count your wallet. If notifications are off for ExpenseT, turn them on in iPhone Settings › Notifications.")
                }

                Section("Quick entry") {
                    NavigationLink { ShortcutsHelpView() } label: { Label("Siri, Shortcuts & Control Center", systemImage: "bolt.circle") }
                }

                Section {
                    Button { exportCSV() } label: { Label("Export transactions (CSV)", systemImage: "tablecells") }
                    Button { exportBackup() } label: { Label("Back up everything (JSON)", systemImage: "externaldrive") }
                    Button { restoring = true } label: { Label("Restore from backup…", systemImage: "clock.arrow.circlepath") }
                } header: {
                    Text("Data")
                } footer: {
                    Text("Everything is stored only on this iPhone. Keep a backup in Files/iCloud Drive — reinstalling with a free Apple account keeps data, but deleting the app erases it.")
                }

                Section {
                    Button("Erase all data", role: .destructive) { confirmWipe = true }
                }
            }
            .navigationTitle("Settings & data")
            .screenBackground()
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .fileImporter(isPresented: $importing, allowedContentTypes: ImportTypes.all, allowsMultipleSelection: false) { result in
                if case .success(let urls) = result, let url = urls.first { router.importFile(url) }
            }
            .fileImporter(isPresented: $restoring, allowedContentTypes: [.json], allowsMultipleSelection: false) { result in
                if case .success(let urls) = result, let url = urls.first { confirmRestore = url }
            }
            .sheet(item: $shareURL) { url in ShareSheet(items: [url]) }
            .alert(message ?? "", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
                Button("OK", role: .cancel) {}
            }
            .confirmationDialog("Erase all transactions, accounts and rules?", isPresented: $confirmWipe, titleVisibility: .visible) {
                Button("Erase everything", role: .destructive) { Store.deleteAllData(ctx: ctx) }
            }
            .confirmationDialog("Replace all current data with this backup?", isPresented: Binding(get: { confirmRestore != nil }, set: { if !$0 { confirmRestore = nil } }), titleVisibility: .visible) {
                Button("Restore", role: .destructive) { restore() }
            }
        }
    }

    private func exportCSV() {
        do {
            let df = DateFormatter(); df.dateFormat = "yyyy-MM-dd"
            shareURL = try Backup.writeTemp(Data(Backup.makeCSV(ctx: ctx).utf8), name: "ExpenseT-\(df.string(from: Date())).csv")
        } catch { message = error.localizedDescription }
    }

    private func exportBackup() {
        do {
            let df = DateFormatter(); df.dateFormat = "yyyy-MM-dd"
            shareURL = try Backup.writeTemp(try Backup.makeJSON(ctx: ctx), name: "ExpenseT-backup-\(df.string(from: Date())).json")
        } catch { message = error.localizedDescription }
    }

    private func restore() {
        guard let url = confirmRestore else { return }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            let n = try Backup.restore(Data(contentsOf: url), ctx: ctx)
            message = "Restored \(n) transactions."
        } catch {
            message = "Restore failed: \(error.localizedDescription)"
        }
    }
}

extension URL: @retroactive Identifiable { public var id: String { absoluteString } }

struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController { UIActivityViewController(activityItems: items, applicationActivities: nil) }
    func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}
}

// MARK: - Accounts

struct AccountsView: View {
    @Environment(\.modelContext) private var ctx
    @Query(sort: \Account.sortOrder) private var accounts: [Account]
    @State private var adding = false

    var body: some View {
        List {
            ForEach(accounts) { a in
                NavigationLink { AccountEditor(account: a) } label: {
                    HStack {
                        Image(systemName: a.kind.symbol).frame(width: 28).foregroundStyle(Color.accentColor)
                        VStack(alignment: .leading) {
                            Text(a.name)
                            Text([a.kind.displayName, a.shortIdentifier.map { "•\($0)" }, a.isClosed ? "closed" : nil].compactMap { $0 }.joined(separator: " · "))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text("\(a.txns.count)").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .onMove { from, to in
                var list = accounts
                list.move(fromOffsets: from, toOffset: to)
                for (i, a) in list.enumerated() { a.sortOrder = i }
                try? ctx.save()
            }
        }
        .navigationTitle("Accounts")
        .toolbar {
            EditButton()
            Button { adding = true } label: { Image(systemName: "plus") }
        }
        .sheet(isPresented: $adding) { NavigationStack { AccountEditor(account: nil) } }
    }
}

struct AccountEditor: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var ctx
    let account: Account?
    @State private var name = ""
    @State private var kind: AccountKind = .creditCard
    @State private var identifier = ""
    @State private var closed = false
    @State private var confirmDelete = false

    var body: some View {
        Form {
            TextField("Name", text: $name)
            Picker("Type", selection: $kind) { ForEach(AccountKind.allCases) { Text($0.displayName).tag($0) } }
            TextField(kind == .bank ? "Account number" : "Last 4 digits", text: $identifier).keyboardType(.numberPad)
            Toggle("Closed (history only)", isOn: $closed)
            if let account {
                Section {
                    Button("Delete account and its \(account.txns.count) transactions", role: .destructive) { confirmDelete = true }
                }
            }
        }
        .navigationTitle(account == nil ? "New account" : "Edit account")
        .toolbar {
            if account == nil { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            ToolbarItem(placement: .confirmationAction) { Button("Save", action: save).disabled(name.isEmpty) }
        }
        .onAppear {
            if let a = account { name = a.name; kind = a.kind; identifier = a.identifier ?? ""; closed = a.isClosed }
        }
        .confirmationDialog("Delete this account?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                if let account { ctx.delete(account); try? ctx.save() }
                dismiss()
            }
        }
    }

    private func save() {
        let ident = identifier.trimmingCharacters(in: .whitespaces)
        if let a = account {
            a.name = name; a.kind = kind; a.identifier = ident.isEmpty ? nil : ident; a.isClosed = closed
        } else {
            ctx.insert(Account(name: name, kind: kind, identifier: ident.isEmpty ? nil : ident, isClosed: closed, sortOrder: Store.accounts(ctx).count))
        }
        try? ctx.save()
        dismiss()
    }
}

// MARK: - Categories

struct CategoriesView: View {
    @Environment(\.modelContext) private var ctx
    @Query(sort: \Category.sortOrder) private var categories: [Category]
    @State private var newName = ""

    var body: some View {
        List {
            Section {
                ForEach(categories) { c in
                    NavigationLink { CategoryEditor(category: c) } label: {
                        HStack(spacing: 12) {
                            CategoryIcon(name: c.name, size: 28)
                            Text(c.name)
                            Spacer()
                            if let b = c.monthlyBudget, b > 0 { Text("\(Money.format(b))/mo").font(.caption).foregroundStyle(.secondary) }
                        }
                    }
                }
            } footer: { Text("Set a monthly budget to see progress bars on Home.") }
            Section("Add category") {
                HStack {
                    TextField("Name", text: $newName)
                    Button("Add") {
                        let n = newName.trimmingCharacters(in: .whitespaces)
                        guard !n.isEmpty, !categories.contains(where: { $0.name == n }) else { return }
                        ctx.insert(Category(name: n, symbol: "tag", colorHex: "#5C6BC0", isIncome: false, sortOrder: categories.count))
                        try? ctx.save()
                        newName = ""
                    }
                }
            }
        }
        .navigationTitle("Categories")
    }
}

struct CategoryEditor: View {
    @Environment(\.modelContext) private var ctx
    @Bindable var category: Category
    @State private var name = ""
    @State private var budget = ""
    @State private var color = Color.blue

    var body: some View {
        Form {
            TextField("Name", text: $name)
            HStack { Text("Monthly budget ₪"); TextField("none", text: $budget).keyboardType(.decimalPad).multilineTextAlignment(.trailing) }
            ColorPicker("Color", selection: $color, supportsOpacity: false)
            TextField("SF Symbol", text: $category.symbol).autocorrectionDisabled().textInputAutocapitalization(.never)
        }
        .navigationTitle(category.name)
        .onAppear {
            name = category.name
            budget = category.monthlyBudget.map { String(Int($0)) } ?? ""
            color = Color(hex: category.colorHex)
        }
        .onDisappear {
            category.monthlyBudget = Double(budget.replacingOccurrences(of: ",", with: ""))
            if let hex = color.hexString { category.colorHex = hex }
            Store.renameCategory(category, to: name.trimmingCharacters(in: .whitespaces), ctx: ctx)
            try? ctx.save()
        }
    }
}

extension Color {
    var hexString: String? {
        let ui = UIColor(self)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard ui.getRed(&r, green: &g, blue: &b, alpha: &a) else { return nil }
        return String(format: "#%02X%02X%02X", Int(max(0, min(1, r)) * 255), Int(max(0, min(1, g)) * 255), Int(max(0, min(1, b)) * 255))
    }
}

// MARK: - Rules

struct RulesView: View {
    @Environment(\.modelContext) private var ctx
    @Query(sort: \MerchantRule.createdAt, order: .reverse) private var rules: [MerchantRule]

    var body: some View {
        List {
            if rules.isEmpty {
                Text("Rules are created when you change a transaction's category, or when Claude categorizes a new merchant.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            ForEach(rules) { r in
                HStack {
                    VStack(alignment: .leading) {
                        Text(r.pattern).font(.subheadline)
                        Text("→ \(r.categoryName)").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text(r.origin == "ai" ? "AI" : "You").font(.caption2.weight(.semibold))
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(r.origin == "ai" ? Color.purple.opacity(0.15) : Color.blue.opacity(0.15), in: Capsule())
                }
            }
            .onDelete { idx in
                for i in idx { ctx.delete(rules[i]) }
                try? ctx.save()
            }
        }
        .navigationTitle("Merchant rules")
    }
}

// MARK: - API key

struct APIKeyView: View {
    @State private var key = ""
    @State private var hasKey = Keychain.apiKey != nil
    @State private var status: String?
    @State private var testing = false

    var body: some View {
        Form {
            Section {
                if hasKey {
                    Label("API key saved in Keychain", systemImage: "checkmark.seal.fill").foregroundStyle(.green)
                    Button("Test with a sample merchant") { test() }.disabled(testing)
                    Button("Remove key", role: .destructive) { Keychain.apiKey = nil; hasKey = false; status = nil }
                } else {
                    SecureField("sk-ant-…", text: $key).textInputAutocapitalization(.never).autocorrectionDisabled()
                    Button("Save key") { Keychain.apiKey = key; key = ""; hasKey = Keychain.apiKey != nil }.disabled(key.count < 20)
                }
                if testing { ProgressView() }
                if let status { Text(status).font(.footnote) }
            } footer: {
                Text("Optional. When an import has merchants that your rules and the built-in list don't recognize, ExpenseT sends only those merchant names (no amounts, dates or account details) to Claude (\(ClaudeCategorizer.model)) and saves the answer as a rule, so each merchant is asked about once. Create a key at console.anthropic.com.")
            }
        }
        .navigationTitle("AI categorization")
    }

    private func test() {
        guard let k = Keychain.apiKey else { return }
        testing = true
        Task {
            do {
                let r = try await ClaudeCategorizer(apiKey: k).categorize(merchants: ["שופרסל דיל", "NETFLIX.COM"], categories: DefaultCategories.expenseNames)
                status = r.map { "\($0.key) → \($0.value)" }.sorted().joined(separator: "\n")
            } catch {
                status = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            }
            testing = false
        }
    }
}

// MARK: - Shortcuts help

struct ShortcutsHelpView: View {
    var body: some View {
        List {
            Section("Siri & Spotlight") {
                Text("Say “Log expense in ExpenseT” or “Log cash in ExpenseT”. Siri asks for the amount and merchant. Nothing to set up.")
            }
            Section("Control Center & Lock Screen") {
                Text("Open Control Center › tap + › Add a Control › search “ExpenseT” › choose “Log Cash” or “Log Card Expense”. One tap opens the quick-entry sheet with the amount ready.")
                Text("Action button (iPhone 15 Pro and later): Settings › Action Button › Controls › ExpenseT.")
            }
            Section("Automatic logging when you tap your card") {
                Text("1. Open Shortcuts › Automation › New Automation › Wallet.")
                Text("2. Choose your Max card, set “Run Immediately”.")
                Text("3. Add action “Log Expense” (ExpenseT). Set Amount = Shortcut Input › Amount, Merchant = Shortcut Input › Merchant, Account = Max.")
                Text("When you import the Max statement later, these entries are matched to the statement lines (same amount ±₪1 within 3 days) instead of being added twice.")
            }
            Section("Shortcuts app") {
                Text("Actions available: Log Expense, Log Cash, Open Quick Add, Show Month Spending.")
            }
        }
        .navigationTitle("Quick entry")
    }
}
