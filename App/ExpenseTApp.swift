import SwiftUI
import UserNotifications
import SwiftData
import ExpenseCore

/// Cross-cutting navigation state: quick-entry requests (Control Center, URL scheme) and incoming files.
@MainActor
final class AppRouter: ObservableObject {
    static let shared = AppRouter()

    struct QuickAddRequest: Identifiable, Equatable {
        let id = UUID()
        var accountKind: AccountKind
    }

    @Published var quickAdd: QuickAddRequest?
    @Published var importSession: ImportSession?
    @Published var importError: String?
    @Published var selectedTab: Tab = .overview
    @Published var showSettings = false
    @Published var showImporter = false
    @Published var showCashCount = false

    enum Tab: Hashable { case overview, budgets, transactions, reports, savings }

    func openQuickAdd(_ kind: AccountKind) {
        quickAdd = QuickAddRequest(accountKind: kind)
    }

    func handle(url: URL) {
        if url.scheme == "expenset" {
            let comps = URLComponents(url: url, resolvingAgainstBaseURL: false)
            let account = comps?.queryItems?.first { $0.name == "account" }?.value
            switch url.host {
            case "quickadd", "add":
                openQuickAdd(account == "card" ? .creditCard : account == "bank" ? .bank : .cash)
            case "import":
                showImporter = true
            case "cashcount":
                showCashCount = true
            default:
                break
            }
            return
        }
        if url.isFileURL { importFile(url) }
    }

    func importFile(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            let data = try Data(contentsOf: url)
            let statement = try StatementParser.parse(data: data, fileName: url.lastPathComponent)
            importSession = ImportSession(fileName: url.lastPathComponent, statement: statement)
        } catch {
            importError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }
}

@main
struct ExpenseTApp: App {
    @StateObject private var router = AppRouter.shared

    init() {
        ExpenseTShortcuts.updateAppShortcutParameters()
        UNUserNotificationCenter.current().delegate = NotificationRouter.shared
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(router)
                .onOpenURL { router.handle(url: $0) }
                .task {
                    Store.repairCashMirrors()
                    Store.fixJamiyaDates()
                    await Reminders.setUpOnFirstRun()
                }
                #if DEBUG
                .task { DebugHooks.run(router) }
                #endif
                .tint(Color("AccentColor"))
        }
        .modelContainer(Store.container)
    }
}
