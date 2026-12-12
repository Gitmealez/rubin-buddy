#!/bin/sh
# Build Otto for iPhone and install him on your phones, signed with your own
# Apple ID. A free Apple ID's installs expire 7 days after they're made, so
# run it again within the week — or let the daily job do it:
#
#   sh ios/install.sh                 build and install on every phone now
#   sh ios/install.sh --if-expiring   only phones whose install has under 3 days left
#   sh ios/install.sh --simulator     build for the iOS Simulator instead
#
# Settings come from ios/local.env (gitignored; copy local.env.example).
# RICK_DEVICE can list more than one phone, separated by spaces. Each gets its
# own build and its own 7-day profile; one that can't be reached is reported
# and the rest still go ahead.
set -eu

here="$(cd "$(dirname "$0")" && pwd)"
log="$here/build/install.log"
mkdir -p "$here/build"

mode="${1:-}"
[ -f "$here/local.env" ] || { echo "Copy ios/local.env.example to ios/local.env and fill it in." >&2; exit 1; }
# shellcheck disable=SC1091
. "$here/local.env"
: "${RICK_BUNDLE_PREFIX:?set RICK_BUNDLE_PREFIX in ios/local.env}"

say() { printf '%s  %s\n' "$(date '+%Y-%m-%d %H:%M')" "$*" | tee -a "$log"; }
fail() {
    say "FAILED: $*"
    # Make it visible: a Mac notification. The app on the phone also shows
    # its install's expiry date, in red once it's close.
    osascript -e "display notification \"$*\" with title \"Otto for iPhone\" subtitle \"Reinstall failed\"" 2>/dev/null || true
    exit 1
}

app="$here/build/Build/Products/Release-iphoneos/Rick.app"

# When does the copy we just built expire? Read from its profile.
expiry() {
    [ -f "$app/embedded.mobileprovision" ] || return 0
    security cms -D -i "$app/embedded.mobileprovision" 2>/dev/null \
        | plutil -extract ExpirationDate raw -o - - 2>/dev/null || true
}

# What each phone has, recorded after each install: build/expires-<n>, where
# n is the phone's place in RICK_DEVICE (so no device ID lands in a file name).
record() { echo "$here/build/expires-$1"; }

# Does phone number $1 need a new install? Yes if we never recorded one, or
# it has under RICK_RENEW_DAYS (3 by default; a bigger number forces a
# renewal, for testing the daily job) left.
due() {
    [ "$mode" = "--if-expiring" ] || return 0
    until="$(cat "$(record "$1")" 2>/dev/null || true)"
    # Before there were records: the one phone there was, from the last build.
    [ -n "$until" ] || [ "$1" != 1 ] || until="$(expiry)"
    [ -n "$until" ] || return 0
    left=$(( $(date -j -u -f '%Y-%m-%dT%H:%M:%SZ' "$until" +%s) - $(date +%s) ))
    [ "$left" -le $((${RICK_RENEW_DAYS:-3} * 86400)) ]
}

cd "$here"
if [ "$mode" = "--if-expiring" ] && [ -n "${RICK_DEVICE:-}" ]; then
    n=0; any=""
    for device in $RICK_DEVICE; do
        n=$((n + 1))
        if due "$n"; then any=1; else say "phone $n good until $(cat "$(record "$n")" 2>/dev/null || expiry); nothing to do"; fi
    done
    [ -n "$any" ] || exit 0
fi

# Your own quotes stay out of git; start the file the first time.
[ -f my-quotes.txt ] || cp my-quotes.example.txt my-quotes.txt
xcodegen --quiet || fail "xcodegen"

if [ "$mode" = "--simulator" ]; then
    xcodebuild -project Rick.xcodeproj -scheme Rick -configuration Debug \
        -destination 'generic/platform=iOS Simulator' -derivedDataPath build \
        RICK_BUNDLE_PREFIX="$RICK_BUNDLE_PREFIX" CODE_SIGNING_ALLOWED=NO build \
        >> "$log" 2>&1 || fail "simulator build — see ios/build/install.log"
    say "built build/Build/Products/Debug-iphonesimulator/Rick.app"
    exit 0
fi

: "${RICK_TEAM:?set RICK_TEAM in ios/local.env}"
: "${RICK_DEVICE:?set RICK_DEVICE in ios/local.env}"

# A new install has to carry a new profile, or it expires when the old one
# did. Xcode reuses a cached profile while it's valid, so drop ours first.
drop_profiles() {
    for dir in "$HOME/Library/Developer/Xcode/UserData/Provisioning Profiles" "$HOME/Library/MobileDevice/Provisioning Profiles"; do
        [ -d "$dir" ] || continue
        for profile in "$dir"/*.mobileprovision; do
            [ -f "$profile" ] || continue
            if security cms -D -i "$profile" 2>/dev/null | grep -q "<string>$RICK_TEAM\.$RICK_BUNDLE_PREFIX\.rick"; then
                rm -f "$profile"
            fi
        done
    done
}

# One phone: a fresh profile, a build for that phone (building for the phone
# itself, not "any iOS device", is what registers it with your team and puts
# it in the profile), the install, and a record of when it runs out.
install_on() {
    n="$1"; device="$2"
    before="$(cat "$(record "$n")" 2>/dev/null || true)"
    drop_profiles
    xcodebuild -project Rick.xcodeproj -scheme Rick -configuration Release \
        -destination "id=$device" -derivedDataPath build \
        -allowProvisioningUpdates -allowProvisioningDeviceRegistration \
        DEVELOPMENT_TEAM="$RICK_TEAM" RICK_BUNDLE_PREFIX="$RICK_BUNDLE_PREFIX" build \
        >> "$log" 2>&1 || { report "phone $n: build or signing failed — see ios/build/install.log"; return 1; }
    after="$(expiry)"
    [ -n "$after" ] || { report "phone $n: the build carries no provisioning profile"; return 1; }
    [ "$after" != "$before" ] || say "warning: phone $n's profile expiry didn't move ($after)"
    xcrun devicectl device install app --device "$device" "$app" >> "$log" 2>&1 \
        || { report "phone $n refused the install or couldn't be reached — see ios/build/install.log"; return 1; }
    echo "$after" > "$(record "$n")"
    say "phone $n installed; good until $after"
}

failed=""
# Failures are gathered and reported once, together, at the end.
report() { failed="${failed:+$failed; }$*"; }

n=0
for device in $RICK_DEVICE; do
    n=$((n + 1))
    due "$n" || continue
    install_on "$n" "$device" || true
done
[ -z "$failed" ] || fail "$failed"
