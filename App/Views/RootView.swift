import SwiftUI
import SwiftData
import ExpenseCore

struct RootView: View {
    @EnvironmentObject private var router: AppRouter
    @Query(sort: \Category.sortOrder) private var categories: [Category]

    var body: some View {
        TabView(selection: $router.selectedTab) {
            OverviewView()
                .tabItem { Label("Overview", systemImage: "square.grid.2x2") }
                .tag(AppRouter.Tab.overview)
            BudgetsView()
                .tabItem { Label("Budgets", systemImage: "gauge.with.dots.needle.50percent") }
                .tag(AppRouter.Tab.budgets)
            TransactionsView()
                .tabItem { Label("Transactions", systemImage: "list.bullet.rectangle") }
                .tag(AppRouter.Tab.transactions)
            ReportsView()
                .tabItem { Label("Reports", systemImage: "chart.pie") }
                .tag(AppRouter.Tab.reports)
            SavingsView()
                .tabItem { Label("Savings", systemImage: "banknote") }
                .tag(AppRouter.Tab.savings)
        }
        .sheet(item: $router.quickAdd) { req in
            QuickAddView(preferredKind: req.accountKind)
        }
        .sheet(item: $router.importSession) { session in
            ImportPreviewView(session: session)
        }
        .sheet(isPresented: $router.showSettings) {
            MoreView()
        }
        .sheet(isPresented: $router.showCashCount) {
            CashCountView()
        }
        .fileImporter(isPresented: $router.showImporter, allowedContentTypes: ImportTypes.all, allowsMultipleSelection: false) { result in
            if case .success(let urls) = result, let url = urls.first { router.importFile(url) }
        }
        .environment(\.categoryStyles, Dictionary(categories.map { ($0.name, CategoryStyle(symbol: $0.symbol, color: Color(hex: $0.colorHex))) }, uniquingKeysWith: { a, _ in a }))
        .alert("Can't import this file", isPresented: Binding(get: { router.importError != nil }, set: { if !$0 { router.importError = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(router.importError ?? "")
        }
    }
}

/// "+" and "···" buttons shared by the main screens.
struct MainToolbar: ToolbarContent {
    @EnvironmentObject private var router: AppRouter

    var body: some ToolbarContent {
        ToolbarItem(placement: .primaryAction) {
            Button { router.openQuickAdd(.cash) } label: { Image(systemName: "plus") }
                .accessibilityLabel("Add expense")
        }
        ToolbarItem(placement: .primaryAction) {
            Menu {
                Button { router.showImporter = true } label: { Label("Import statement…", systemImage: "square.and.arrow.down") }
                Button { router.showSettings = true } label: { Label("Settings & data", systemImage: "gearshape") }
            } label: { Image(systemName: "ellipsis") }
            .accessibilityLabel("More")
        }
    }
}

// MARK: - Shared small views

struct CategoryIcon: View {
    let name: String
    var size: CGFloat = 34
    @Environment(\.categoryStyles) private var styles

    var body: some View {
        let style = styles[name] ?? CategoryStyle.lookup(name, in: [])
        Image(systemName: style.symbol)
            .font(.system(size: size * 0.45, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(style.color.gradient, in: RoundedRectangle(cornerRadius: size * 0.28, style: .continuous))
    }
}

struct TxnRow: View {
    let txn: Txn
    var showAccount = true

    var body: some View {
        HStack(spacing: 12) {
            CategoryIcon(name: txn.categoryName)
            VStack(alignment: .leading, spacing: 2) {
                Text(MerchantText.short(txn.merchant.isEmpty ? txn.rawDescription : txn.merchant, max: 26))
                    .font(.body.weight(.medium))
                    .lineLimit(1)
                HStack(spacing: 4) {
                    Text(txn.categoryName)
                    if showAccount, let a = txn.account { Text("· \(a.name)") }
                    if let i = txn.installment, i.contains("/") { Text("· \(i)") }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 2) {
                Text(Money.format(txn.amount, signed: txn.amount > 0))
                    .font(.body.monospacedDigit().weight(.semibold))
                    .foregroundStyle(amountColor)
                if txn.needsReview {
                    Text("Review").font(.caption2.weight(.semibold)).foregroundStyle(.orange)
                } else if txn.kind != .expense {
                    Text(txn.kind.displayName).font(.caption2).foregroundStyle(.secondary)
                } else if let c = txn.originalCurrency, let o = txn.originalAmount {
                    Text("\(c) \(abs(o.double), specifier: "%.2f")").font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
        .padding(.vertical, 2)
    }

    private var amountColor: Color {
        switch txn.kind {
        case .transfer, .savings: return .secondary
        default: return txn.amount > 0 ? .green : .primary
        }
    }
}

struct EmptyStateView: View {
    let title: String
    let message: String
    let symbol: String
    var actionTitle: String?
    var action: (() -> Void)?

    var body: some View {
        ContentUnavailableView {
            Label(title, systemImage: symbol)
        } description: {
            Text(message)
        } actions: {
            if let actionTitle, let action {
                Button(actionTitle, action: action).buttonStyle(.borderedProminent)
            }
        }
    }
}

private struct CategoryStylesKey: EnvironmentKey {
    static let defaultValue: [String: CategoryStyle] = [:]
}

extension EnvironmentValues {
    var categoryStyles: [String: CategoryStyle] {
        get { self[CategoryStylesKey.self] }
        set { self[CategoryStylesKey.self] = newValue }
    }
}
