#!/bin/bash
# Firma ad hoc un'app Flutter compilata senza firma, ed eventuali estensioni (.appex), con gli entitlement del progetto
# Xcode. Una build senza firma non li contiene, e una firmata da Xcode chiede un profilo appena l'app ha una capability.
# La firma vera (sign_app.sh per macOS, l'export di Xcode per iOS) li legge da qui.
# Gli entitlement sono il CODE_SIGN_ENTITLEMENTS del target che produce ogni bundle, con le variabili di Xcode risolte.
# Il team dei prefissi è APPLE_TEAM_ID o, se manca (Gate PR), il DEVELOPMENT_TEAM del progetto.
# Uso, dalla radice dell'app: [APPLE_TEAM_ID=...] firma_adhoc.sh <macos|ios> <schema> <configurazione> <app>
set -euo pipefail

errore() {
  echo "::error::$1" >&2
  exit 1
}

piattaforma=${1:?uso: firma_adhoc.sh <macos|ios> <schema> <configurazione> <app>}
schema=${2:?uso: firma_adhoc.sh <macos|ios> <schema> <configurazione> <app>}
configurazione=${3:?uso: firma_adhoc.sh <macos|ios> <schema> <configurazione> <app>}
app=${4:?uso: firma_adhoc.sh <macos|ios> <schema> <configurazione> <app>}
case "$piattaforma" in
  macos) sdk=macosx contenuti=$app/Contents info=Contents/Info.plist ;;
  ios) sdk=iphoneos contenuti=$app info=Info.plist ;;
  *) errore "Piattaforma «${piattaforma}» sconosciuta: usa macos o ios." ;;
esac
# Flutter abbina il flavor allo schema senza badare alle maiuscole, xcodebuild no.
file_schema=$(find "$piattaforma/Runner.xcodeproj/xcshareddata/xcschemes" -iname "$schema.xcscheme" -print -quit)
[ -n "$file_schema" ] || errore "Nessuno schema condiviso «${schema}» in $piattaforma/Runner.xcodeproj."

tmp=$(mktemp -d)
finito= # bash 3.2 con un trap EXIT esce con 0 dopo un errore di `set -u`: vale solo una fine dichiarata
trap 'esito=$?; rm -rf "$tmp"; [ -n "$finito" ] || exit $((esito ? esito : 1))' EXIT
impostazioni() { # <file> <argomenti di xcodebuild...>
  local file=$1
  shift
  xcodebuild "$@" -configuration "$configurazione" -sdk "$sdk" ${APPLE_TEAM_ID:+DEVELOPMENT_TEAM="$APPLE_TEAM_ID"} \
    -showBuildSettings -json > "$file" 2> "$tmp/log" || errore "xcodebuild non legge il progetto: $(tail -n 5 "$tmp/log")"
}

firma() { # <bundle> <impostazioni>
  local bundle=$1 id
  id=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$bundle/$info")
  # Per nome e identificatore insieme: anche i test e le altre varianti possono avere lo stesso identificatore.
  jq -e --arg id "$id" --arg nome "${bundle##*/}" '[.[].buildSettings
      | select(.PRODUCT_BUNDLE_IDENTIFIER == $id and .WRAPPER_NAME == $nome)][0] // empty' "$2" > "$tmp/target.json" ||
    errore "Nessun target del progetto produce ${bundle##*/} ($id)."
  local file
  file=$(jq -r '.CODE_SIGN_ENTITLEMENTS // "" | select(. != "")' "$tmp/target.json")
  if [ -z "$file" ]; then
    codesign --force --sign - "$bundle"
    return
  fi
  [[ $file == /* ]] || file=$(jq -r .SRCROOT "$tmp/target.json")/$file
  plutil -convert json -o "$tmp/progetto.json" "$file" || errore "Entitlement illeggibili: $file"
  jq --slurpfile target "$tmp/target.json" '
    $target[0] as $s
    | ($s.DEVELOPMENT_TEAM // "") as $team
    | ($s + {CFBundleIdentifier: $s.PRODUCT_BUNDLE_IDENTIFIER}
      + if $team == "" then {} else {AppIdentifierPrefix: "\($team).", TeamIdentifierPrefix: "\($team)."} end) as $v
    | walk(if type == "string" then
        gsub("\\$[({](?<nome>[^)}]*)[)}]"; $v[.nome] // error("variabile \(.nome) senza valore"))
      else . end)' "$tmp/progetto.json" > "$tmp/risolti.json" || errore "Entitlement non risolti: $file"
  plutil -convert xml1 -o "$tmp/entitlements.plist" "$tmp/risolti.json"
  codesign --force --sign - --entitlements "$tmp/entitlements.plist" "$bundle"
}

# Prima tutto il codice annidato, senza entitlement; poi, dall'interno, le estensioni e l'app con i loro.
codesign --force --deep --sign - "$app"
estensioni=$(find "$contenuti" -name '*.appex' -prune -print)
if [ -n "$estensioni" ]; then
  # Lo schema elenca solo l'app: le estensioni si cercano fra tutti i target.
  impostazioni "$tmp/tutti.json" -project "$piattaforma/Runner.xcodeproj" -alltargets
  while IFS= read -r estensione; do firma "$estensione" "$tmp/tutti.json"; done <<< "$estensioni"
fi
# Dallo schema e non da tutti i target: due varianti dell'app hanno lo stesso nome e lo stesso identificatore.
impostazioni "$tmp/schema.json" -workspace "$piattaforma/Runner.xcworkspace" -scheme "$(basename "$file_schema" .xcscheme)"
firma "$app" "$tmp/schema.json"
codesign --verify --deep --strict "$app"
finito=1
