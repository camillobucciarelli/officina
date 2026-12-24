#!/bin/bash
# Compila l'archivio iOS dell'app senza firma, lo controlla e lo firma ad hoc con gli entitlement del progetto: senza, l'export
# di Xcode (ios_export.sh) non saprebbe quali servono. Usa tool/ci/release.sh dell'app se c'è. Contratto: README.md.
# Lascia build/ios/archive/Runner.xcarchive.
# Uso, dalla radice dell'app: VERSION=X.Y.Z BUILD=N CHANNEL=<beta|release> APPLE_TEAM_ID=... [ENV_DART_DEFINE=...] ios_build.sh
set -euo pipefail

errore() {
  echo "::error::$1" >&2
  exit 1
}

: "${VERSION:?}" "${BUILD:?}" "${CHANNEL:?}" "${APPLE_TEAM_ID:?}"
if [ -f tool/ci/release.sh ]; then
  tool/ci/release.sh ios store
else
  opzioni=(--release --no-codesign --build-number="$BUILD" --dart-define=APP_VERSION="$VERSION"
    --dart-define=APP_BUILD="$BUILD" --dart-define=APP_CHANNEL="$CHANNEL")
  if [ -n "${ENV_DART_DEFINE:-}" ]; then
    # Leggibile solo dal proprietario (mktemp); in RUNNER_TEMP, che il runner svuota anche se il job viene ucciso.
    definizioni=$(mktemp "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/dart-define.XXXXXX")
    trap 'rm -f "$definizioni"' EXIT
    printf '%s\n' "$ENV_DART_DEFINE" > "$definizioni"
    opzioni+=(--dart-define-from-file="$definizioni")
  else
    echo "::warning::ENV_DART_DEFINE vuoto: build senza --dart-define-from-file."
  fi
  # Con --no-codesign si ferma all'archivio. Il team del progetto può essere quello personale di chi sviluppa.
  FLUTTER_XCODE_DEVELOPMENT_TEAM="$APPLE_TEAM_ID" flutter build ipa "${opzioni[@]}"
fi

app=(build/ios/archive/Runner.xcarchive/Products/Applications/*.app)
[ "${#app[@]}" -eq 1 ] && [ -d "${app[0]}" ] || errore "Serve una sola .app nell'archivio: ${app[*]}"
app=${app[0]}
[ -f tool/ci/release.sh ] || "$(dirname "$0")/firma_adhoc.sh" ios Runner Release "$app"

valore() { /usr/libexec/PlistBuddy -c "Print :$1" "$2/Info.plist" 2> /dev/null || true; }
# Anche le estensioni: App Store Connect le vuole con la versione dell'app.
while IFS= read -r bundle; do
  [ "$(valore CFBundleShortVersionString "$bundle")" = "$VERSION" ] ||
    errore "CFBundleShortVersionString di ${bundle##*/} non è $VERSION."
  [ "$(valore CFBundleVersion "$bundle")" = "$BUILD" ] || errore "CFBundleVersion di ${bundle##*/} non è $BUILD."
done < <(echo "$app"; find "$app" -name '*.appex' -prune)
# Senza, la build resta ferma su App Store Connect in attesa di una risposta a mano.
[ "$(valore ITSAppUsesNonExemptEncryption "$app")" = false ] || errore "ITSAppUsesNonExemptEncryption non è false."
