#!/bin/bash
# Restores ExpenseT's data on the iPhone from a Mac backup made by weekly-reinstall.sh.
#
#   scripts/restore-backup.sh              # newest backup
#   scripts/restore-backup.sh <folder>     # a specific backup folder
#   scripts/restore-backup.sh --list       # show available backups
#
# Steps: reinstalls the app if it was deleted, saves a safety copy of whatever is on the phone now,
# closes the app, copies the backup's database files into the app, and records the install for the weekly job.

set -uo pipefail

PROJECT="$(cd "$(dirname "$0")/.." && pwd)"
# Your iPhone's ID (list yours with: xcrun devicectl list devices). Kept outside the repo.
DEVICE="${EXPENSET_DEVICE:-$(cat "$HOME/Library/Application Support/ExpenseT/device-id" 2>/dev/null)}"
BUNDLE_ID="com.yazan.expenset"
SUPPORT="$HOME/Library/Application Support/ExpenseT"
BACKUPS="$SUPPORT/Backups"
BUILD="$HOME/Library/Caches/ExpenseT-build"
FILES=(ExpenseT.store ExpenseT.store-wal ExpenseT.store-shm)
export PATH="/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"

die() { echo "✗ $*" >&2; exit 1; }
retry() { local n=0; until "$@"; do n=$((n + 1)); [ $n -ge 4 ] && return 1; sleep 5; done; }
dc() { xcrun devicectl "$@" >/dev/null 2>&1; }

if [ "${1:-}" = "--list" ]; then
    ls -1d "$BACKUPS"/*/ 2>/dev/null | sort -r | while read -r b; do echo "$(du -sh "$b" | cut -f1)  $b"; done
    exit 0
fi

SRC="${1:-$(ls -1d "$BACKUPS"/*/ 2>/dev/null | sort -r | head -1)}"
SRC="${SRC%/}"
[ -n "$SRC" ] && [ -f "$SRC/ExpenseT.store" ] || die "No backup found (looked in $BACKUPS)."

echo "Backup to restore: $SRC"
echo "This REPLACES the data currently in ExpenseT on the iPhone (a safety copy is saved first)."
read -r -p "Continue? [y/N] " answer
[ "$answer" = "y" ] || [ "$answer" = "Y" ] || die "Cancelled."

echo "• Checking the iPhone…"
retry dc device info details --device "$DEVICE" || die "iPhone not reachable. Plug it in or join the same Wi-Fi, unlock it, and retry."

# Reinstall if the app was deleted.
if ! retry dc device info files --device "$DEVICE" --domain-type appDataContainer --domain-identifier "$BUNDLE_ID"; then
    echo "• ExpenseT isn't installed — building and installing it…"
    cd "$PROJECT" && xcodegen generate -q
    rm -rf "$BUILD"
    xcodebuild -project ExpenseT.xcodeproj -scheme ExpenseT -configuration Release '-destination' 'generic/platform=iOS' \
        -derivedDataPath "$BUILD" -allowProvisioningUpdates build | grep -E "error:|BUILD (SUCCEEDED|FAILED)"
    [ -d "$BUILD/Build/Products/Release-iphoneos/ExpenseT.app" ] || die "Build failed."
    retry dc device install app --device "$DEVICE" "$BUILD/Build/Products/Release-iphoneos/ExpenseT.app" || die "Install failed."
    rm -rf "$BUILD"
    date +%s > "$SUPPORT/last-install"
fi

# Safety copy of what's on the phone right now (kept outside the weekly rotation).
safety="$SUPPORT/Before-restore/$(date '+%Y-%m-%d_%H%M%S')"
mkdir -p "$safety"
for f in "${FILES[@]}"; do
    retry dc device copy from --device "$DEVICE" --domain-type appDataContainer --domain-identifier "$BUNDLE_ID" \
        --source "Library/Application Support/$f" --destination "$safety/$f" || true
done
echo "• Safety copy of the phone's current data: $safety"

# Close the app so the database isn't open while it's replaced.
pid=$(xcrun devicectl device info processes --device "$DEVICE" 2>/dev/null | grep -E "ExpenseT\.app/ExpenseT[[:space:]]*$" | awk '{print $1}' | head -1)
if [ -n "$pid" ]; then
    echo "• Closing ExpenseT on the phone…"
    dc device process terminate --device "$DEVICE" --pid "$pid" || true
    sleep 2
fi

echo "• Restoring…"
for f in "${FILES[@]}"; do
    if [ -f "$SRC/$f" ]; then
        retry dc device copy to --device "$DEVICE" --domain-type appDataContainer --domain-identifier "$BUNDLE_ID" \
            --source "$SRC/$f" --destination "Library/Application Support/$f" || die "Copying $f failed. Your previous data is in $safety."
    fi
done

echo "✓ Restored. Open ExpenseT on the iPhone."
