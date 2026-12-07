import AppIntents

/// Compiled into both the app and the widget extension so Control Center controls can trigger it.
/// `openAppWhenRun` makes the system run `perform()` inside the app process.
enum QuickAddTarget: String, AppEnum {
    case cash, card

    static var typeDisplayRepresentation: TypeDisplayRepresentation { "Account" }
    static var caseDisplayRepresentations: [QuickAddTarget: DisplayRepresentation] {
        [.cash: "Cash", .card: "Card"]
    }
}

struct OpenQuickAddIntent: AppIntent {
    static var title: LocalizedStringResource { "Open Quick Add" }
    static var description: IntentDescription { IntentDescription("Opens ExpenseT's quick-entry sheet.") }
    static var openAppWhenRun: Bool { true }

    @Parameter(title: "Account", default: .cash)
    var target: QuickAddTarget

    init() {}
    init(target: QuickAddTarget) { self.target = target }

    @MainActor
    func perform() async throws -> some IntentResult {
        #if !WIDGET_EXTENSION
        AppRouter.shared.openQuickAdd(target == .card ? .creditCard : .cash)
        #endif
        return .result()
    }
}
