#!/bin/bash
# Re-signs the ad-hoc signed app from `flutter build macos` with Developer ID: nested code inside-out,
# then the app with hardened runtime, a secure timestamp and the entitlements Xcode resolved for the
# Release build (Release.entitlements with build settings expanded). The Xcode project keeps ad-hoc
# signing, so dev and App Store builds are unaffected. The Mac App Store variant (postino#325, postino ADR 0021) is signed here too,
# with Apple Distribution and its Mac App Store profile: Store.entitlements, the same added keys.
# The app also gets the Developer ID provisioning profile and the entitlements it authorizes, the app's
# keychain access group: the database key lives in the Data Protection keychain, which needs it (postino#270).
# An app extension (.appex, custode's AutoFill provider) is signed the same way before the app, with a profile of its own
# and its own application identifier, but in the app's keychain access group: the one they share.
# Usage: SIGNING_IDENTITY=<hash> APPLE_TEAM_ID=<team> PROVISION_PROFILE=<file> [EXTENSION_PROVISION_PROFILE=<file>]
#        sign_app.sh <app>
set -euo pipefail
app=${1:?usage: sign_app.sh <app>}
identity=${SIGNING_IDENTITY:?}
team=${APPLE_TEAM_ID:?}
profile=${PROVISION_PROFILE:?the Developer ID provisioning profile (postino#270)}
extension_profile=${EXTENSION_PROVISION_PROFILE:-}
fail() { echo "::error::$1" >&2; exit 1; }
test -s "$profile" || fail "No provisioning profile at $profile"

# ponytail: one extension, since there is one profile secret; add a secret per extension if an app ever has two.
extension=$(find "$app/Contents" -name '*.appex' -prune -print)
[[ $extension != *$'\n'* ]] || fail "More than one app extension: ${extension//$'\n'/, }"
if [ -n "$extension" ]; then
  test -s "$extension_profile" || fail "$(basename "$extension") has no provisioning profile (EXTENSION_PROVISION_PROFILE)"
elif [ -n "$extension_profile" ]; then
  fail "An extension provisioning profile, but no .appex in $app"
fi

tmp=$(mktemp -d)
finito= # bash 3.2 con un trap EXIT esce con 0 dopo un errore di `set -u`: vale solo una fine dichiarata
trap 'esito=$?; rm -rf "$tmp"; [ -n "$finito" ] || exit $((esito ? esito : 1))' EXIT
bundle_id() { /usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$1/Contents/Info.plist"; }
group=$(bundle_id "$app")

# prepare <bundle> <profile> <entitlements out>: the entitlements to sign it with, and its embedded profile.
prepare() {
  local id key value
  id=$(bundle_id "$1")
  codesign -d --entitlements - --xml "$1" > "$3"
  # Any other group would be lost here, and with it the items the app keeps there.
  while IFS= read -r value; do
    [[ -z $value || $value == "$group" || $value == *".$group" ]] || fail "$(basename "$1") asks for the keychain access group $value, not the app's"
  done < <(/usr/libexec/PlistBuddy -c 'Print :keychain-access-groups' "$3" 2> /dev/null | sed -e '1d' -e '$d' -e 's/^ *//')
  # Xcode's ad-hoc "Sign to Run Locally" adds get-task-allow even in Release; notarization rejects it.
  for key in com.apple.security.get-task-allow com.apple.application-identifier com.apple.developer.team-identifier \
    keychain-access-groups; do
    /usr/libexec/PlistBuddy -c "Delete :$key" "$3" 2> /dev/null || true
  done
  /usr/libexec/PlistBuddy \
    -c "Add :com.apple.application-identifier string $team.$id" \
    -c "Add :com.apple.developer.team-identifier string $team" \
    -c 'Add :keychain-access-groups array' \
    -c "Add :keychain-access-groups:0 string $team.$group" \
    "$3"
  # macos.yml writes the profile with umask 077: cp would keep its 600 mode, root-only once the .pkg installs it (postino#340).
  install -m 644 "$2" "$1/Contents/embedded.provisionprofile"
}
prepare "$app" "$profile" "$tmp/app.plist"
[ -z "$extension" ] || prepare "$extension" "$extension_profile" "$tmp/extension.plist"

# -depth lists children before their parents, the order codesign needs. Sparkle (postino#122) adds XPC services, an
# Updater.app and the bare Autoupdate executable. Nested code gets no entitlements: Autoupdate ships with an
# unprefixed application-identifier that Developer ID must not carry, and Downloader.xpc (unused: the app has
# network.client) ships with none.
# ponytail: bare helper executables are listed by name; add the next one here.
find "$app/Contents" -depth \( -name '*.framework' -o -name '*.dylib' -o -name '*.xpc' -o -name '*.app' \
  -o \( -type f -name Autoupdate \) \) -print0 |
  while IFS= read -r -d '' code; do
    codesign --force --options runtime --timestamp --sign "$identity" "$code"
  done
[ -z "$extension" ] ||
  codesign --force --options runtime --timestamp --sign "$identity" --entitlements "$tmp/extension.plist" "$extension"
codesign --force --options runtime --timestamp --sign "$identity" --entitlements "$tmp/app.plist" "$app"
codesign --verify --deep --strict --verbose=2 "$app"
finito=1
