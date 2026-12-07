# ExpenseT

An expense tracker for iPhone that reads Israeli bank and credit card exports (Max, Cal, Discount), sorts the
spending into categories and keeps track of cash. Data is stored on the phone, with no account and no server.

Built with SwiftUI and SwiftData (iOS 18+) with AI coding assistance (Claude Code).

## Features
- **Import statements:** Excel and CSV exports from Max, Cal and Discount, plus generic CSV files.
  Importing overlapping files does not create duplicates.
- **Categories:** merchants are categorized automatically, with your own rules. Optional AI help for unknown ones.
- **Budgets:** a monthly budget per category, suggested from the last 3 months if you like.
- **Reports:** monthly trends, top merchants, recurring charges and unusual purchases.
- **Cash:** count your wallet and see what went unlogged.
- **Savings:** account balances, an estimated net worth and a Jamiya (جمعية, a rotating savings circle).
- **Quick entry:** Siri, Shortcuts, Control Center and the Action button.
- **Your data:** JSON backup and restore, and CSV export.

## How it's built
- `Packages/ExpenseCore`: the logic, with no UI and no third-party libraries. Statement parsers, an Excel (`.xlsx`)
  reader written on Apple's `Compression` and XML parsing, duplicate matching, categorizer, insights and cash ledger.
  Covered by unit tests.
- `App/`: SwiftUI screens, SwiftData models and App Intents (Siri and Shortcuts).
- `Widgets/`: Control Center controls (Log Cash / Log Card Expense).
- `Shared/`: the intent used by both the app and the controls.
- `project.yml`: XcodeGen spec (the `.xcodeproj` is generated, not committed).

## Build & test
```bash
cd Packages/ExpenseCore && swift test        # logic tests
xcodegen generate                             # regenerate ExpenseT.xcodeproj after adding files
open ExpenseT.xcodeproj
```

## Install on your iPhone (free Apple account)
1. Plug in the iPhone, unlock it, tap **Trust** on the phone.
2. iPhone: Settings › Privacy & Security › **Developer Mode** › On (the phone restarts).
3. Open `ExpenseT.xcodeproj`. Xcode › Settings › Accounts › **+** › Apple ID › sign in.
4. Select the **ExpenseT** target › Signing & Capabilities › Team = *Your Name (Personal Team)*.
   Do the same for the **ExpenseTWidgets** target.
   If Xcode says the bundle ID is unavailable, change `com.yazan` in `project.yml`
   (`bundleIdPrefix` and both `PRODUCT_BUNDLE_IDENTIFIER`s), run `xcodegen generate`, and set the team again.
5. Pick your iPhone as the run destination (top bar) and press **Run** (⌘R).
6. First launch only: iPhone Settings › General › VPN & Device Management › your Apple ID › **Trust**.
7. A free account's install expires after 7 days — plug in and press Run again. Your data is kept
   as long as you don't delete the app. Keep a backup anyway: More › Back up everything (JSON) → iCloud Drive.

## Automatic weekly renewal + backup
A launchd job (`~/Library/LaunchAgents/com.yazan.expenset.reinstall.plist`) runs
`~/Library/Application Support/ExpenseT/weekly-reinstall.sh` (a copy of `scripts/weekly-reinstall.sh`) daily at 20:00,
or on wake if the Mac was asleep. When the last install is 5+ days old and the iPhone is reachable (cable or same Wi-Fi), it:
1. copies the app's database from the phone to `~/Library/Application Support/ExpenseT/Backups/<date>/` (3 kept),
2. builds a freshly signed copy and installs it over the old one (data kept),
3. shows a notification. Log: `~/Library/Logs/ExpenseT-reinstall.log`.

```bash
~/Library/Application\ Support/ExpenseT/weekly-reinstall.sh --force
```

```bash
launchctl bootout gui/$(id -u)/com.yazan.expenset.reinstall
```

The first runs a renewal now; the second turns the job off.

**If the app is ever deleted** (or you want an older state back), restore from the Mac — it reinstalls the app if needed,
saves a safety copy of what's on the phone, then puts the backup back:

```bash
scripts/restore-backup.sh --list
```

```bash
scripts/restore-backup.sh
```
 After editing `scripts/weekly-reinstall.sh`, copy it to
Application Support again. The Mac must be on (asleep is fine) and Xcode signed in to your Apple ID.

## Getting your statements in
- **Max**: website/app › transaction details › export to Excel → share the file to ExpenseT (or More › Import statement).
- **Cal**: “פירוט עסקאות וזיכויים” › Excel (CSV also works; you'll be asked which card).
- **Discount**: עובר ושב › Excel.
- Apple Numbers files can't be read — export them to CSV/Excel first.
- Importing the same file twice, or overlapping date ranges, never creates duplicates.

## Quick entry
- Siri: “Log expense in ExpenseT”, “Log cash in ExpenseT”, “How much did I spend in ExpenseT”.
- Control Center: **+** › Add a Control › ExpenseT › Log Cash / Log Card Expense. Also works on the Action button.
- Wallet automation: Shortcuts › Automation › New › Wallet › your Max card › Run Immediately ›
  action **Log Expense** with Amount and Merchant from the Shortcut Input and Account = Max.
  When you import the Max statement, these entries merge with the matching lines (±₪1, ±3 days).

## Cash
- **Count cash** (Overview cash card, Savings › Cash, or Settings): type what's in your wallet. ExpenseT compares
  it with last count + ATM withdrawals − cash you logged. A shortfall is logged as one "Untracked cash" expense;
  a surplus is either "Cash received" or just a balance fix.
- The Overview cash card shows this month's cash in (ATM, Jamiya payout, cash received), what you spent,
  and what was saved or left another way.
- A reminder to count arrives every Friday at 9:00 (Settings › Cash to turn off).
- Import preview also checks bank balances line by line and against your previous statement, and says how much
  money moved in lines the file doesn't list.

## AI categorization (optional)
More › AI categorization › paste an Anthropic API key (console.anthropic.com). Only merchant names
the app doesn't recognize are sent to `claude-haiku-5-5` — never amounts, dates or account details.
Answers are saved as rules, so each merchant is asked about once.

## Debug flags (Debug builds, for the simulator)
`-importDir <folder>`, `-previewFile <file>`, `-tab <overview|budgets|transactions|reports|savings|settings>`, `-quickAdd`, `-demoJamiya`, `-inMemoryStore`.
