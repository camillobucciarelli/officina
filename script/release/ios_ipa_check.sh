#!/bin/bash
# Confronta l'IPA firmato con l'archivio da cui viene: stessi bundle (app ed estensioni), stesse versioni e tutti gli
# entitlement del progetto, che ios_build.sh ha messo nella firma ad hoc dell'archivio. Se il profilo non ammette una
# capability l'export può toglierla senza errori, e l'app pubblicata perderebbe portachiavi condiviso o riempimento automatico.
# Uso: ios_ipa_check.sh <xcarchive> <ipa>
set -euo pipefail

errore() {
  echo "::error::$1" >&2
  exit 1
}

archivio=${1:?uso: ios_ipa_check.sh <xcarchive> <ipa>}
ipa=${2:?uso: ios_ipa_check.sh <xcarchive> <ipa>}
tmp=$(mktemp -d)
finito= # bash 3.2 con un trap EXIT esce con 0 dopo un errore di `set -u`: vale solo una fine dichiarata
trap 'esito=$?; rm -rf "$tmp"; [ -n "$finito" ] || exit $((esito ? esito : 1))' EXIT
ditto -x -k "$ipa" "$tmp/ipa"
attesa=("$archivio"/Products/Applications/*.app)
firmata=("$tmp"/ipa/Payload/*.app)
[ "${#attesa[@]}" -eq 1 ] && [ -d "${attesa[0]}" ] || errore "Serve una sola .app nell'archivio."
[ "${#firmata[@]}" -eq 1 ] && [ -d "${firmata[0]}" ] || errore "Serve una sola .app nell'IPA."
codesign --verify --deep --strict "${firmata[0]}" || errore "La firma dell'IPA non è valida."

entitlement() { # <bundle> <file>; un bundle senza entitlement dà {}
  codesign -d --entitlements - --xml "$1" > "$tmp/plist" 2> /dev/null || errore "${1##*/} non è firmato."
  if [ -s "$tmp/plist" ]; then plutil -convert json -o "$2" "$tmp/plist"; else echo '{}' > "$2"; fi
}
valore() { /usr/libexec/PlistBuddy -c "Print :$1" "$2/Info.plist"; }

while IFS= read -r relativo; do
  da=${attesa[0]}$relativo a=${firmata[0]}$relativo nome=$(basename "${attesa[0]}$relativo")
  [ -d "$a" ] || errore "$nome manca nell'IPA."
  for chiave in CFBundleIdentifier CFBundleShortVersionString CFBundleVersion; do
    [ "$(valore "$chiave" "$da")" = "$(valore "$chiave" "$a")" ] || errore "$chiave di $nome è cambiato nell'export."
  done
  entitlement "$da" "$tmp/attesi.json"
  entitlement "$a" "$tmp/firmati.json"
  # Di un elenco devono esserci tutti gli elementi; il profilo ne può aggiungere altri.
  # ponytail: valori uguali e basta. aps-environment, che l'export porta a «production», va aggiunto se un'app lo usa.
  mancano=$(jq -r --slurpfile firmati "$tmp/firmati.json" '$firmati[0] as $f | to_entries[]
    | .key as $k | .value as $v
    | select(if ($v | type) == "array" then ($f[$k] | type) != "array" or ($v - $f[$k]) != [] else $f[$k] != $v end)
    | $k' "$tmp/attesi.json")
  [ -z "$mancano" ] || errore "Entitlement persi o diversi nell'IPA, in $nome: ${mancano//$'\n'/, }"
  # Una firma di sviluppo: App Store Connect la rifiuta.
  jq -e '."get-task-allow" != true' "$tmp/firmati.json" > /dev/null || errore "$nome è firmato per lo sviluppo."
done < <(echo; cd "${attesa[0]}" && find . -name '*.appex' -prune | sed 's/^\.//')
echo "ios_ipa_check.sh ok"
finito=1
