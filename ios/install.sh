#!/bin/sh
# Build Rick for iPhone and install him on your phone, signed with your own
# Apple ID. A free Apple ID's installs expire 7 days after they're made, so
# run it again within the week — or let the daily job do it:
#
#   sh ios/install.sh                 build and install now
#   sh ios/install.sh --if-expiring   only when the install has under 3 days left
#   sh ios/install.sh --simulator     build for the iOS Simulator instead
#
# Settings come from ios/local.env (gitignored; copy local.env.example).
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
    osascript -e "display notification \"$*\" with title \"Rick for iPhone\" subtitle \"Reinstall failed\"" 2>/dev/null || true
    exit 1
}

app="$here/build/Build/Products/Release-iphoneos/Rick.app"

# When does the copy we last installed expire? Read from its profile.
expiry() {
    [ -f "$app/embedded.mobileprovision" ] || return 0
    security cms -D -i "$app/embedded.mobileprovision" 2>/dev/null \
        | plutil -extract ExpirationDate raw -o - - 2>/dev/null || true
}

if [ "$mode" = "--if-expiring" ]; then
    until="$(expiry)"
    if [ -n "$until" ]; then
        left=$(( $(date -j -u -f '%Y-%m-%dT%H:%M:%SZ' "$until" +%s) - $(date +%s) ))
        # RICK_RENEW_DAYS: how close to expiry before renewing (3 by default;
        # a bigger number forces a renewal, for testing the daily job).
        if [ "$left" -gt $((${RICK_RENEW_DAYS:-3} * 86400)) ]; then
            say "install good until $until; nothing to do"
            exit 0
        fi
        say "install expires $until; renewing"
    fi
fi

cd "$here"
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
before="$(expiry)"
for dir in "$HOME/Library/Developer/Xcode/UserData/Provisioning Profiles" "$HOME/Library/MobileDevice/Provisioning Profiles"; do
    [ -d "$dir" ] || continue
    for profile in "$dir"/*.mobileprovision; do
        [ -f "$profile" ] || continue
        if security cms -D -i "$profile" 2>/dev/null | grep -q "<string>$RICK_TEAM\.$RICK_BUNDLE_PREFIX\.rick"; then
            rm -f "$profile"
        fi
    done
done

# Building for the phone itself (not "any iOS device") is what registers it
# with your team and puts it in the profile; otherwise the phone refuses it.
xcodebuild -project Rick.xcodeproj -scheme Rick -configuration Release \
    -destination "id=$RICK_DEVICE" -derivedDataPath build \
    -allowProvisioningUpdates -allowProvisioningDeviceRegistration \
    DEVELOPMENT_TEAM="$RICK_TEAM" RICK_BUNDLE_PREFIX="$RICK_BUNDLE_PREFIX" build \
    >> "$log" 2>&1 || fail "build or signing — see ios/build/install.log"

after="$(expiry)"
[ -n "$after" ] || fail "the build carries no provisioning profile"
[ "$after" != "$before" ] || say "warning: the profile's expiry didn't move ($after)"

xcrun devicectl device install app --device "$RICK_DEVICE" "$app" >> "$log" 2>&1 \
    || fail "the phone refused the install or couldn't be reached — see ios/build/install.log"
say "installed; good until $after"
