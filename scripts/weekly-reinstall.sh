#!/bin/bash
# Keeps ExpenseT running on a free Apple account: the install expires after 7 days, so this
# re-signs and reinstalls it, and first copies the app's data from the iPhone to the Mac.
#
# Runs daily from launchd (~/Library/LaunchAgents/com.yazan.expenset.reinstall.plist) but only
# does work when the last successful install is 5+ days old. Use --force to run now.
#
# Log:      ~/Library/Logs/ExpenseT-reinstall.log
# Backups:  ~/Library/Application Support/ExpenseT/Backups/<date>/ (last 3 kept; restore with scripts/restore-backup.sh)

set -uo pipefail

PROJECT="$HOME/Library/Mobile Documents/com~apple~CloudDocs/My Drive/Career/Projects & Workshops/Projects/ExpenseT"
# Your iPhone's ID (list yours with: xcrun devicectl list devices). Kept outside the repo.
DEVICE="${EXPENSET_DEVICE:-$(cat "$HOME/Library/Application Support/ExpenseT/device-id" 2>/dev/null)}"
BUNDLE_ID="com.yazan.expenset"
SUPPORT="$HOME/Library/Application Support/ExpenseT"
STATE="$SUPPORT/last-install"
BACKUPS="$SUPPORT/Backups"
BUILD="$HOME/Library/Caches/ExpenseT-build"
LOG="$HOME/Library/Logs/ExpenseT-reinstall.log"
DUE_AFTER_DAYS=5

export PATH="/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
mkdir -p "$SUPPORT" "$BACKUPS" "$(dirname "$LOG")"
exec >>"$LOG" 2>&1

log() { echo "$(date '+%Y-%m-%d %H:%M:%S')  $*"; }
notify() { osascript -e "display notification \"$1\" with title \"ExpenseT\"" >/dev/null 2>&1 || true; }

# Retries flaky Wi-Fi device connections.
retry() {
    local n=0
    until "$@"; do
        n=$((n + 1))
        [ $n -ge 4 ] && return 1
        sleep 10
    done
}

FORCE=0
[ "${1:-}" = "--force" ] && FORCE=1

if [ $FORCE -eq 0 ] && [ -f "$STATE" ]; then
    age_days=$(( ($(date +%s) - $(cat "$STATE")) / 86400 ))
    if [ $age_days -lt $DUE_AFTER_DAYS ]; then
        exit 0 # not due yet; stay quiet
    fi
fi

log "---- ExpenseT reinstall starting (force=$FORCE)"

# 1. Is the iPhone reachable (cable or same Wi-Fi)?
if ! retry xcrun devicectl device info details --device "$DEVICE" >/dev/null 2>&1; then
    log "iPhone not reachable — will try again tomorrow."
    if [ -f "$STATE" ] && [ $(( ($(date +%s) - $(cat "$STATE")) / 86400 )) -ge 6 ]; then
        notify "ExpenseT expires soon. Connect your iPhone (cable or same Wi-Fi) so it can be renewed."
    fi
    exit 0
fi

# 2. Back up the app's data from the phone.
stamp=$(date '+%Y-%m-%d_%H%M')
dest="$BACKUPS/$stamp"
mkdir -p "$dest"
ok=1
for f in ExpenseT.store ExpenseT.store-wal ExpenseT.store-shm; do
    if ! retry xcrun devicectl device copy from --device "$DEVICE" \
            --domain-type appDataContainer --domain-identifier "$BUNDLE_ID" \
            --source "Library/Application Support/$f" --destination "$dest/$f" >/dev/null 2>&1; then
        [ "$f" = "ExpenseT.store" ] && ok=0
    fi
done
previous=$(ls -1d "$BACKUPS"/*/ 2>/dev/null | sort -r | grep -v "$stamp" | head -1)
if [ $ok -eq 1 ]; then
    log "Backed up data to $dest"
    new_kb=$(du -sk "$dest" | cut -f1)
    prev_kb=$( [ -n "$previous" ] && du -sk "$previous" | cut -f1 || echo 0 )
    if [ "$prev_kb" -gt 0 ] && [ $((new_kb * 2)) -lt "$prev_kb" ]; then
        # Much smaller than last time — maybe the app was reinstalled empty. Keep every older backup.
        log "WARNING: new backup (${new_kb} KB) is much smaller than the previous one (${prev_kb} KB); not deleting old backups."
        notify "ExpenseT's data looks much smaller than last week. Old backups were kept — see scripts/restore-backup.sh."
    else
        # keep the 3 newest backups
        ls -1d "$BACKUPS"/*/ 2>/dev/null | sort -r | tail -n +4 | while read -r old; do rm -rf "$old"; done
    fi
else
    log "WARNING: could not copy the data file (app deleted, or never opened?) — continuing. Old backups kept."
    rm -rf "$dest"
fi

# 3. Build a freshly signed copy (renews the 7-day free provisioning profile).
cd "$PROJECT" || { log "ERROR: project folder not readable"; notify "Renewal failed: project folder not readable."; exit 1; }
xcodegen generate -q || log "xcodegen failed (using existing project)"
rm -rf "$BUILD"
# Generic iOS destination: building doesn't need Xcode to see the phone (that failed once over Wi-Fi).
build_out=$(xcodebuild -project ExpenseT.xcodeproj -scheme ExpenseT -configuration Release \
        -destination 'generic/platform=iOS' -derivedDataPath "$BUILD" -allowProvisioningUpdates build 2>&1)
echo "$build_out" | grep -E "error:|BUILD (SUCCEEDED|FAILED)" | sort -u
APP="$BUILD/Build/Products/Release-iphoneos/ExpenseT.app"
if [ ! -d "$APP" ]; then
    log "ERROR: build failed — see above."
    if echo "$build_out" | grep -qE "No Accounts|No profiles for"; then
        notify "Renewal failed: Xcode is signed out. Open Xcode › Settings › Accounts and sign in with your Apple ID."
    else
        notify "Renewal failed: the build didn't succeed. Check ~/Library/Logs/ExpenseT-reinstall.log"
    fi
    exit 1
fi

# 4. Install over the existing app (data is kept).
if retry xcrun devicectl device install app --device "$DEVICE" "$APP" >/dev/null 2>&1; then
    date +%s > "$STATE"
    log "Installed. Next renewal in ~$DUE_AFTER_DAYS days."
    notify "ExpenseT renewed for another 7 days. Data backed up to your Mac."
else
    log "ERROR: install failed."
    notify "Renewal failed: couldn't install on the iPhone. Will retry tomorrow."
fi

# 5. Free the disk space used by the build.
rm -rf "$BUILD"
log "---- done"
