import WidgetKit
import SwiftUI
import AppIntents

@main
struct ExpenseTWidgetBundle: WidgetBundle {
    var body: some Widget {
        LogCashControl()
        LogCardControl()
    }
}

/// Control Center / Lock Screen / Action button: opens the quick-entry sheet with Cash selected.
struct LogCashControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "ExpenseT.LogCash") {
            ControlWidgetButton(action: OpenQuickAddIntent(target: .cash)) {
                Label("Log Cash", systemImage: "banknote")
            }
        }
        .displayName("Log Cash")
        .description("Open ExpenseT quick entry for a cash expense.")
    }
}

struct LogCardControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "ExpenseT.LogCard") {
            ControlWidgetButton(action: OpenQuickAddIntent(target: .card)) {
                Label("Log Card Expense", systemImage: "creditcard")
            }
        }
        .displayName("Log Card Expense")
        .description("Open ExpenseT quick entry with your credit card selected.")
    }
}
