#!/bin/bash
# The Mac App Store variant (postino#325, postino ADR 0021) is a bundle the Store accepts and updates by itself: no Sparkle (framework,
# link, SU* keys or the mach-lookup exceptions of its installer, which App Review rejects), the App Sandbox on, the
# category, the encryption answer of postino ADR 0022 and every privacy manifest it ships.
# Runs on any signed build of the variant: macos.yml checks the ad-hoc signed one, verify_store.sh the release.
# Usage: store_bundle_check.sh <app>
set -euo pipefail
app=${1:?usage: store_bundle_check.sh <app>}
fail() { echo "::error::$1 (postino#325)" >&2; exit 1; }
plist="$app/Contents/Info.plist"
[ -f "$plist" ] || fail "No Info.plist in $app"
value() { /usr/libexec/PlistBuddy -c "Print :$1" "$2" 2> /dev/null; }
# plutil's XML puts top-level keys at one tab of indentation.
keys() { plutil -convert xml1 -o - "$1" | sed -n 's/^\t<key>\(.*\)<\/key>$/\1/p'; }

# Sparkle's framework and the helpers inside it; Flutter's own ink_sparkle shader is no Sparkle.
sparkle=$(find "$app" \( -name Sparkle.framework -o -name Autoupdate -o -name Updater.app -o -name Installer.xpc \
  -o -name Downloader.xpc \) -print -quit)
[ -z "$sparkle" ] || fail "Sparkle in the bundle: ${sparkle#"$app"/}"
executable="$app/Contents/MacOS/$(value CFBundleExecutable "$plist")"
# Read first: an otool failure must not pass for "no Sparkle".
links=$(otool -L "$executable") || fail "otool cannot read $executable"
! grep -qi sparkle <<< "$links" || fail "$executable links Sparkle"
su=$(keys "$plist" | grep '^SU' | paste -sd , -) || true
[ -z "$su" ] || fail "Sparkle keys in Info.plist: $su"
[[ $(value LSApplicationCategoryType "$plist") == public.app-category.* ]] ||
  fail "LSApplicationCategoryType is not a public.app-category.*"
# postino ADR 0022: exempt from providing documentation (France excluded), not "no encryption". true needs the code of an
# approved document, which the apps have not: App Store Connect rejects the upload (90592), as it does an empty code.
[ "$(value ITSAppUsesNonExemptEncryption "$plist")" = false ] || fail "ITSAppUsesNonExemptEncryption is not false (postino ADR 0022)"
code=$(keys "$plist" | grep -x ITSEncryptionExportComplianceCode) || true
[ -z "$code" ] || fail "ITSEncryptionExportComplianceCode in Info.plist without an approved document (postino ADR 0022)"
while IFS= read -r manifest; do
  plutil -lint -s "$manifest" > /dev/null 2>&1 || fail "No valid privacy manifest at ${manifest#"$app"/}"
done < <(find "$app" -name PrivacyInfo.xcprivacy)

entitlements=$(mktemp)
finito= # bash 3.2 con un trap EXIT esce con 0 dopo un errore di `set -u`: vale solo una fine dichiarata
trap 'esito=$?; rm -f "$entitlements"; [ -n "$finito" ] || exit $((esito ? esito : 1))' EXIT
codesign -d --entitlements - --xml "$app" > "$entitlements" 2> /dev/null || fail "$app is not signed"
[ "$(value com.apple.security.app-sandbox "$entitlements")" = true ] || fail "The App Sandbox is off"
lookup=$(keys "$entitlements" | grep 'mach-lookup' | paste -sd , -) || true
[ -z "$lookup" ] || fail "Sparkle's mach-lookup exceptions in the entitlements: $lookup"
echo "store_bundle_check.sh ok"
finito=1
