#!/bin/bash
# Esporta l'IPA per App Store Connect da un archivio di ios_build.sh. Certificato e profili li gestisce Apple con la chiave
# API (-allowProvisioningUpdates): nei segreti e nel keychain non c'è nulla. Non carica: prima l'IPA va controllato.
# Stampa il percorso dell'IPA.
# Uso: APPLE_TEAM_ID=... APP_STORE_CONNECT_...=... ios_export.sh <xcarchive> <cartella da creare>
set -euo pipefail

errore() {
  echo "::error::$1" >&2
  exit 1
}

archivio=${1:?uso: ios_export.sh <xcarchive> <cartella da creare>}
fuori=${2:?uso: ios_export.sh <xcarchive> <cartella da creare>}
: "${APPLE_TEAM_ID:?}" "${APP_STORE_CONNECT_API_KEY_BASE64:?}" "${APP_STORE_CONNECT_KEY_ID:?}" "${APP_STORE_CONNECT_ISSUER_ID:?}"
[[ $APPLE_TEAM_ID =~ ^[A-Z0-9]{10}$ ]] || errore "APPLE_TEAM_ID non è un Team ID di Apple."

tmp=$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/ios-export.XXXXXX")
# Un job annullato riceve SIGTERM, che salta un trap solo su EXIT: la chiave non deve sopravvivergli.
finito= # bash 3.2 con un trap EXIT esce con 0 dopo un errore di `set -u`: vale solo una fine dichiarata
trap 'esito=$?; rm -rf "$tmp"; [ -n "$finito" ] || exit $((esito ? esito : 1))' EXIT
trap 'exit 1' HUP INT TERM
(umask 077 && printf '%s' "$APP_STORE_CONNECT_API_KEY_BASE64" | base64 -d > "$tmp/AuthKey.p8")
cat > "$tmp/opzioni.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>method</key><string>app-store-connect</string>
<key>destination</key><string>export</string>
<key>signingStyle</key><string>automatic</string>
<key>teamID</key><string>$APPLE_TEAM_ID</string>
<key>manageAppVersionAndBuildNumber</key><false/>
<key>uploadSymbols</key><true/>
</dict></plist>
PLIST
mkdir "$fuori"
xcodebuild -exportArchive -archivePath "$archivio" -exportOptionsPlist "$tmp/opzioni.plist" -exportPath "$fuori" \
  -allowProvisioningUpdates -authenticationKeyPath "$tmp/AuthKey.p8" -authenticationKeyID "$APP_STORE_CONNECT_KEY_ID" \
  -authenticationKeyIssuerID "$APP_STORE_CONNECT_ISSUER_ID" >&2 ||
  errore "Export fallito: se Xcode non ha potuto creare certificato o profili, la chiave API deve avere il ruolo Admin."
ipa=("$fuori"/*.ipa)
[ "${#ipa[@]}" -eq 1 ] && [ -f "${ipa[0]}" ] || errore "Serve un solo IPA: ${ipa[*]}"
printf '%s\n' "${ipa[0]}"
finito=1
