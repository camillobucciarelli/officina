#!/bin/bash
# Prova ios_ipa_check.sh con un archivio e un IPA finti ma firmati davvero, ad hoc. Uso, su macOS: script/release/ios_ipa_check_test.sh
set -euo pipefail
script=$(cd "$(dirname "$0")" && pwd)/ios_ipa_check.sh
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cd "$tmp"
plist() { printf '<?xml version="1.0" encoding="UTF-8"?>\n<plist version="1.0"><dict>%s</dict></plist>\n' "$1"; }
bundle() { # <cartella> <identificatore> <build> <entitlement, o vuoto>
  mkdir -p "$1"
  cp /usr/bin/true "$1/Prova"
  plist "<key>CFBundleExecutable</key><string>Prova</string><key>CFBundleIdentifier</key><string>$2</string>
<key>CFBundleShortVersionString</key><string>1.2.3</string><key>CFBundleVersion</key><string>$3</string>" > "$1/Info.plist"
  plist "$4" > e.plist
  if [ -n "$4" ]; then codesign --force --sign - --entitlements e.plist "$1"; else codesign --force --sign - "$1"; fi 2> /dev/null
}
gruppo='<key>keychain-access-groups</key><array><string>TEAM.prova</string></array>'
progetto="$gruppo<key>com.apple.developer.riempimento</key><true/>"
profilo='<key>application-identifier</key><string>TEAM.prova</string><key>get-task-allow</key><false/>'
# prova <app nell'archivio> <app nell'IPA> [estensione nell'IPA] [build dell'estensione nell'IPA]
prova() {
  rm -rf a.xcarchive ipa App.ipa
  local da=a.xcarchive/Products/Applications/Runner.app a=ipa/Payload/Runner.app
  mkdir -p "$da" "$a"
  bundle "$da/PlugIns/Est.appex" prova.est 45 "$gruppo"
  bundle "$da" prova 45 "$1"
  [ "${3-si}" = manca ] || bundle "$a/PlugIns/Est.appex" prova.est "${4:-45}" "${3-$gruppo$profilo}"
  bundle "$a" prova 45 "$2"
  [ -z "${ROVINA:-}" ] || echo x >> "$a/Info.plist"
  ditto -c -k ipa App.ipa
  "$script" a.xcarchive App.ipa 2>&1
}
accetta() { prova "$@" > log || { echo "rifiutato: $(cat log)"; exit 1; }; }
rifiuta() { # <testo atteso> <argomenti di prova...>
  local testo=$1
  shift
  if prova "$@" > log; then echo "accettato: $testo"; exit 1; fi
  grep -qF -- "$testo" log || { echo "l'errore non contiene «$testo»: $(cat log)"; exit 1; }
}

accetta "$progetto" "$progetto$profilo"
accetta '' "$profilo"
accetta "$gruppo" "${gruppo/<array>/<array><string>TEAM.altro</string>}$profilo"
rifiuta 'in Runner.app: com.apple.developer.riempimento, keychain-access-groups' "$progetto" "$profilo"
rifiuta 'in Runner.app: com.apple.developer.riempimento' "$progetto" "$gruppo<key>com.apple.developer.riempimento</key><false/>"
rifiuta 'in Runner.app: keychain-access-groups' "$gruppo" "${gruppo/TEAM.prova/TEAM.altro}"
rifiuta 'in Est.appex: keychain-access-groups' "$progetto" "$progetto" "$profilo"
rifiuta 'in Est.appex: keychain-access-groups' "$progetto" "$progetto" ''
rifiuta 'Est.appex manca' "$progetto" "$progetto" manca
rifiuta 'CFBundleVersion di Est.appex' "$progetto" "$progetto" "$gruppo" 46
rifiuta 'firmato per lo sviluppo' "$gruppo" "$gruppo<key>get-task-allow</key><true/>"
ROVINA=1 rifiuta 'firma' "$gruppo" "$gruppo"
echo "ios_ipa_check.sh ok"
