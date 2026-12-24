#!/bin/bash
# Prova ios_export.sh con un xcodebuild finto: opzioni dell'export, chiave leggibile solo dal proprietario e cancellata alla
# fine, errori. Uso: script/release/ios_export_test.sh
set -euo pipefail
script=$(cd "$(dirname "$0")" && pwd)/ios_export.sh
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/bin" "$tmp/runner"
cat > "$tmp/bin/xcodebuild" <<'FINTO'
#!/bin/bash
echo "$*" > "$PROVE/args"
while [ $# -gt 0 ]; do
  case $1 in
    -exportOptionsPlist) cp "$2" "$PROVE/opzioni.plist" ;;
    -authenticationKeyPath) cp "$2" "$PROVE/chiave"; ls -l "$2" | cut -c1-10 > "$PROVE/modo" ;;
    -exportPath) for n in $IPA; do echo ipa > "$2/$n.ipa"; done ;;
  esac
  shift
done
echo "righe di xcodebuild"
exit "${ESITO:-0}"
FINTO
chmod +x "$tmp/bin/xcodebuild"
esporta() { # [VAR=valore...]
  rm -rf "$tmp/fuori"
  env PATH="$tmp/bin:$PATH" PROVE="$tmp" RUNNER_TEMP="$tmp/runner" IPA=App APPLE_TEAM_ID=ABCDE12345 \
    APP_STORE_CONNECT_API_KEY_BASE64="$(printf chiave | base64)" APP_STORE_CONNECT_KEY_ID=ID APP_STORE_CONNECT_ISSUER_ID=EMITTENTE \
    "$@" "$script" App.xcarchive "$tmp/fuori" 2> "$tmp/log"
}
rifiuta() { # <testo atteso> [VAR=valore...]
  local testo=$1
  shift
  if esporta "$@" > /dev/null; then echo "accettato: $testo"; exit 1; fi
  grep -qF -- "$testo" "$tmp/log" || { echo "l'errore non contiene «$testo»: $(cat "$tmp/log")"; exit 1; }
  [ -z "$(ls "$tmp/runner")" ] || { echo "$testo: resta la chiave"; exit 1; }
}

[ "$(esporta)" = "$tmp/fuori/App.ipa" ] || { cat "$tmp/log"; exit 1; }
[ "$(cat "$tmp/chiave") $(cat "$tmp/modo")" = 'chiave -rw-------' ] || { echo "chiave: $(cat "$tmp/modo")"; exit 1; }
[ -z "$(ls "$tmp/runner")" ] || { echo "resta la chiave"; exit 1; }
opzione() { plutil -extract "$1" raw -o - "$tmp/opzioni.plist"; }
[ "$(opzione method) $(opzione destination) $(opzione signingStyle) $(opzione teamID)" = \
  'app-store-connect export automatic ABCDE12345' ] || { cat "$tmp/opzioni.plist"; exit 1; }
grep -qF -- '-archivePath App.xcarchive' "$tmp/args" && grep -qF -- '-authenticationKeyID ID -authenticationKeyIssuerID EMITTENTE' "$tmp/args" ||
  { cat "$tmp/args"; exit 1; }
rifiuta 'App Manager o Admin' ESITO=70
rifiuta 'un solo IPA' IPA=
rifiuta 'un solo IPA' IPA='A B'
rifiuta 'Team ID' APPLE_TEAM_ID='abc</string>'
echo "ios_export.sh ok"
