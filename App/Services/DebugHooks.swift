#if DEBUG
import Foundation
import ExpenseCore

/// Simulator-only test hooks (Debug builds only):
///   -importDir <folder>   import every statement file in the folder (auto-commit)
///   -tab <overview|budgets|transactions|reports|savings|settings>
///   -quickAdd             open the quick-entry sheet
///   -previewFile <file>   open the import preview for a file
///   -demoJamiya           create a sample Jamiya and fund balances
@MainActor
enum DebugHooks {
    static func run(_ router: AppRouter) {
        let args = ProcessInfo.processInfo.arguments
        func value(_ flag: String) -> String? {
            guard let i = args.firstIndex(of: flag), i + 1 < args.count else { return nil }
            return args[i + 1]
        }
        if let dir = value("-importDir") {
            let url = URL(fileURLWithPath: dir)
            let files = ((try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)) ?? [])
                .filter { ["xlsx", "csv"].contains($0.pathExtension.lowercased()) }
            // Excel first, then CSV — exercises dedup of the Cal CSV re-export against the Cal Excel file.
            for f in files.sorted(by: { $0.pathExtension.lowercased() == "xlsx" && $1.pathExtension.lowercased() != "xlsx" }) {
                do {
                    let s = try StatementParser.parse(data: Data(contentsOf: f), fileName: f.lastPathComponent)
                    let session = ImportSession(fileName: f.lastPathComponent, statement: s)
                    let r = session.commit()
                    print("DEBUG import \(f.lastPathComponent): +\(r.inserted) merged \(r.merged) dup \(r.duplicates) uncategorized \(r.uncategorizedMerchants)")
                } catch {
                    print("DEBUG import failed \(f.lastPathComponent): \(error)")
                }
            }
        }
        if args.contains("-demoJamiya") {
            let ctx = Store.context
            if ((try? ctx.fetch(.init()) as [Jamiya]) ?? []).isEmpty {
                let start = MonthKey(Date()).adding(months: -5).firstDay.date()
                let j = Jamiya(name: "Jamiya", monthlyAmount: 500, startMonth: start, months: 12, payoutMonthNumber: 9, payoutAmount: 6000)
                j.paidMonths = [1, 2, 3, 4, 5]
                ctx.insert(j)
                for a in Store.accounts(ctx) where a.kind == .childSavings || a.kind == .pension {
                    for (i, v) in (a.kind == .pension ? [20000, 21000, 22000] : [5000, 5500, 6000]).enumerated() {
                        ctx.insert(BalanceSnapshot(account: a, date: MonthKey(Date()).adding(months: -8 + i * 4).firstDay.date(), balance: Decimal(v)))
                    }
                }
                try? ctx.save()
            }
        }
        switch value("-tab") {
        case "budgets": router.selectedTab = .budgets
        case "transactions": router.selectedTab = .transactions
        case "reports", "insights": router.selectedTab = .reports
        case "savings": router.selectedTab = .savings
        case "more", "settings": router.showSettings = true
        default: break
        }
        if args.contains("-quickAdd") { router.openQuickAdd(.cash) }
        if let f = value("-previewFile") { router.importFile(URL(fileURLWithPath: f)) }
    }
}
#endif
