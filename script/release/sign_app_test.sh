#!/bin/bash
# Self-check of sign_app.sh, run by test.yml, on a fake app with an extension, with the ad-hoc identity: what each bundle is
# signed with, its embedded profile and mode; then profile_check.sh on the result, with fake profiles and certificate.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
app="$tmp/Custode.app"
extension="$app/Contents/PlugIns/AutoFill.appex"
plist() { printf '<?xml version="1.0" encoding="UTF-8"?>\n<plist version="1.0"><dict>%s</dict></plist>\n' "$1"; }
bundle() { # <bundle> <identifier>
  mkdir -p "$1/Contents/MacOS"
  cp /usr/bin/true "$1/Contents/MacOS/x"
  plist "<key>CFBundleExecutable</key><string>x</string><key>CFBundleIdentifier</key><string>$2</string>" > "$1/Contents/Info.plist"
}
sandbox='<key>com.apple.security.app-sandbox</key><true/>'
group() { printf '<key>keychain-access-groups</key><array><string>%s</string></array>' "$1"; }
adhoc() { plist "$2" > "$tmp/e.plist"; codesign --force --sign - --entitlements "$tmp/e.plist" "$1" 2> /dev/null; }
# fresh [extension entitlements]: an ad-hoc signed app and its extension.
fresh() {
  rm -rf "$app"
  bundle "$app" app.custode
  bundle "$extension" app.custode.autofill
  adhoc "$extension" "${1:-$sandbox$(group OLD.app.custode)}"
  adhoc "$app" "$sandbox$(group app.custode)<key>com.apple.security.get-task-allow</key><true/>"
}
# profile <identifier>: a decoded profile; the fake `security` below hands it back as it is.
profile() {
  plist "<key>TeamIdentifier</key><array><string>TEAM</string></array><key>ProvisionsAllDevices</key><true/>
<key>ExpirationDate</key><date>$(date -u -v+1y +%Y-%m-%dT%H:%M:%SZ)</date>
<key>DeveloperCertificates</key><array><data>$(printf cert | base64)</data></array>
<key>Entitlements</key><dict><key>com.apple.application-identifier</key><string>TEAM.$1</string>
<key>com.apple.developer.team-identifier</key><string>TEAM</string>$(group 'TEAM.*')</dict>"
}
(umask 077 && profile app.custode > "$tmp/app.profile" && profile app.custode.autofill > "$tmp/extension.profile")
sign() { # [VAR=value...]
  env SIGNING_IDENTITY=- APPLE_TEAM_ID=TEAM PROVISION_PROFILE="$tmp/app.profile" "$@" "$here/sign_app.sh" "$app" 2>&1
}
both=(EXTENSION_PROVISION_PROFILE="$tmp/extension.profile")
fails() { # <what the error must name> [VAR=value...]
  local out want=$1
  shift
  if out=$(sign "$@"); then echo "should fail: $want"; exit 1; fi
  grep -qF -- "$want" <<< "$out" || { echo "the error does not name $want: $out"; exit 1; }
}
entitlements() { codesign -d --entitlements - --xml "$1" 2> /dev/null | plutil -convert json -o - - | jq -cS .; }
equal() { [ "$2" = "$3" ] || { echo "$1: $2, want $3"; exit 1; }; }

fresh
sign "${both[@]}" > /dev/null || { sign "${both[@]}"; exit 1; }
signed='"com.apple.developer.team-identifier":"TEAM","com.apple.security.app-sandbox":true,"keychain-access-groups":["TEAM.app.custode"]}'
equal "app" "$(entitlements "$app")" "{\"com.apple.application-identifier\":\"TEAM.app.custode\",$signed"
equal "extension" "$(entitlements "$extension")" "{\"com.apple.application-identifier\":\"TEAM.app.custode.autofill\",$signed"
cmp "$tmp/extension.profile" "$extension/Contents/embedded.provisionprofile"
"$here/readable_check.sh" "$app"
# Read first: grep -q closes the pipe early, and with pipefail codesign's SIGPIPE would fail the test at random.
info=$(codesign -dv "$extension" 2>&1)
grep -q 'flags=.*runtime' <<< "$info" || { echo "extension without hardened runtime"; exit 1; }

# profile_check.sh follows the extension: right as signed, wrong with the app's own profile in it.
mkdir "$tmp/bin"
printf '#!/bin/bash\ncat "${@: -1}"\n' > "$tmp/bin/security"
cat > "$tmp/bin/codesign" <<'FAKE'
#!/bin/bash
case "$*" in *--extract-certificates=*) printf cert > "${2#*=}0" ;; *) exec /usr/bin/codesign "$@" ;; esac
FAKE
chmod +x "$tmp"/bin/*
check() { env PATH="$tmp/bin:$PATH" APPLE_TEAM_ID=TEAM "$here/profile_check.sh" "$app" developer-id 2>&1; }
check > /dev/null || { check; exit 1; }
cp "$tmp/app.profile" "$extension/Contents/embedded.provisionprofile"
if out=$(check); then echo "the extension's wrong profile should fail"; exit 1; fi
grep -qF 'is not TEAM.app.custode.autofill' <<< "$out" || { echo "wrong profile: $out"; exit 1; }

fresh
fails 'AutoFill.appex has no provisioning profile'
fresh "$sandbox$(group TEAM.app.other)"
fails 'keychain access group TEAM.app.other' "${both[@]}"
fresh
cp -R "$extension" "$app/Contents/PlugIns/Two.appex"
fails 'More than one app extension' "${both[@]}"
fresh
rm -r "$app/Contents/PlugIns"
fails 'no .appex' "${both[@]}"
sign > /dev/null || { sign; exit 1; }
echo "sign_app.sh ok"
