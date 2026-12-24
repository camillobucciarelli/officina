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
    finito= # bash 3.2 con un trap EXIT esce con 0 dopo un errore di `set -u`: vale solo una fine dichiarata
    trap 'esito=$?; rm -f "$definizioni"; [ -n "$finito" ] || exit $((esito ? esito : 1))' EXIT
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

"$(dirname "$0")/bundle_check.sh" "$app"
# Senza, la build resta ferma su App Store Connect in attesa di una risposta a mano.
[ "$(/usr/libexec/PlistBuddy -c 'Print :ITSAppUsesNonExemptEncryption' "$app/Info.plist" 2> /dev/null)" = false ] || errore "ITSAppUsesNonExemptEncryption non è false."
finito=1
