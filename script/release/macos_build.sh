#!/bin/bash
# Compila una variante dell'app macOS e la controlla prima della firma: una sola .app, con la versione e il numero di
# build del tag. Usa tool/ci/release.sh dell'app se c'è, altrimenti `flutter build macos` senza firma e poi quella ad hoc
# (firma_adhoc.sh): firmata da Xcode, un'app con capability chiederebbe un profilo. Contratto: README.md.
# Per `site` legge la base degli URL da SUFeedURL e nella beta lo sposta sul feed beta.
# Accoda a $GITHUB_ENV: APP (percorso), NOME (senza .app) e, per `site`, BASE_URL.
# Uso, dalla radice dell'app: VERSION=X.Y.Z BUILD=N CHANNEL=<beta|release> [ENV_DART_DEFINE=...] [APPLE_TEAM_ID=...] macos_build.sh <site|store>
set -euo pipefail

errore() {
  echo "::error::$1" >&2
  exit 1
}

variante=${1:-}
: "${VERSION:?}" "${BUILD:?}" "${CHANNEL:?}" "${GITHUB_ENV:?}"
opzioni=(--release --build-number="$BUILD" --dart-define=APP_VERSION="$VERSION" --dart-define=APP_BUILD="$BUILD"
  --dart-define=APP_CHANNEL="$CHANNEL")
prodotti=build/macos/Build/Products/Release
case "$variante" in
  site) schema=Runner configurazione=Release ;;
  store)
    schema=store configurazione=Release-store
    prodotti=$prodotti-store
    opzioni+=(--flavor store)
    ;;
  *) errore "Variante «${variante}» sconosciuta: usa site o store." ;;
esac

if [ -f tool/ci/release.sh ]; then
  tool/ci/release.sh macos "$variante"
else
  if [ -n "${ENV_DART_DEFINE:-}" ]; then
    # Leggibile solo dal proprietario (mktemp); in RUNNER_TEMP, che il runner svuota anche se il job viene ucciso.
    definizioni=$(mktemp "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/dart-define.XXXXXX")
    finito= # bash 3.2 con un trap EXIT esce con 0 dopo un errore di `set -u`: vale solo una fine dichiarata
    trap 'esito=$?; rm -f "$definizioni"; [ -n "$finito" ] || exit $((esito ? esito : 1))' EXIT
    printf '%s\n' "$ENV_DART_DEFINE" > "$definizioni"
    opzioni+=(--dart-define-from-file="$definizioni")
  else
    echo "::warning::ENV_DART_DEFINE vuoto: build senza --dart-define-from-file."
  fi
  # `flutter build macos` non ha --no-codesign: Flutter passa a xcodebuild le variabili FLUTTER_XCODE_*.
  FLUTTER_XCODE_CODE_SIGNING_ALLOWED=NO flutter build macos "${opzioni[@]}"
fi

app=("$prodotti"/*.app)
[ "${#app[@]}" -eq 1 ] && [ -d "${app[0]}" ] || errore "Serve una sola .app in $prodotti: ${app[*]}"
app=${app[0]}
nome=$(basename "$app" .app)
# Il nome finisce nelle chiavi R2 e negli URL.
[[ $nome =~ ^[A-Za-z0-9._-]+$ ]] || errore "Nome dell'app «${nome}» non adatto a un URL."

[ -f tool/ci/release.sh ] || "$(dirname "$0")/firma_adhoc.sh" macos "$schema" "$configurazione" "$app"

plist=$app/Contents/Info.plist
valore() { /usr/libexec/PlistBuddy -c "Print :$1" "${2:-$plist}" 2> /dev/null || true; }
# Anche le estensioni: App Store Connect le vuole con la versione dell'app.
while IFS= read -r bundle; do
  [ "$(valore CFBundleShortVersionString "$bundle/Contents/Info.plist")" = "$VERSION" ] ||
    errore "CFBundleShortVersionString di ${bundle##*/} non è $VERSION."
  [ "$(valore CFBundleVersion "$bundle/Contents/Info.plist")" = "$BUILD" ] ||
    errore "CFBundleVersion di ${bundle##*/} non è $BUILD."
done < <(echo "$app"; find "$app/Contents" -name '*.appex' -prune)

if [ "$variante" = site ]; then
  feed=$(valore SUFeedURL)
  base=${feed%/macos/appcast.xml}
  [[ $base != "$feed" && $base =~ ^https://[A-Za-z0-9./_-]+$ ]] ||
    errore "SUFeedURL «${feed}» non è https://<base>/macos/appcast.xml."
  # Prima della firma: la build beta legge solo il feed beta.
  [ "$CHANNEL" != beta ] || /usr/libexec/PlistBuddy -c "Set :SUFeedURL $base/macos/beta-latest/appcast.xml" "$plist"
  echo "BASE_URL=$base" >> "$GITHUB_ENV"
fi
{
  echo "APP=$app"
  echo "NOME=$nome"
} >> "$GITHUB_ENV"
finito=1
