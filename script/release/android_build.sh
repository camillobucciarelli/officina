#!/bin/bash
# Compila una variante dell'app Android, senza chiave di upload: la firma la mette android_firma.sh in un altro job.
# Usa tool/ci/release.sh dell'app se c'è, altrimenti `flutter build` con il flavor della variante. Contratto: README.md.
# Copia il risultato in <cartella>/site.apk o <cartella>/store.aab.
# Uso, dalla radice dell'app: VERSION=X.Y.Z BUILD=N CHANNEL=<beta|release> [ENV_DART_DEFINE=...] android_build.sh <site|store> <cartella>
set -euo pipefail

errore() {
  echo "::error::$1" >&2
  exit 1
}

variante=${1:-}
cartella=${2:?uso: android_build.sh <site|store> <cartella>}
: "${VERSION:?}" "${BUILD:?}" "${CHANNEL:?}"
case "$variante" in
  site) tipo=apk prodotto=build/app/outputs/flutter-apk/app-site-release.apk ;;
  store) tipo=appbundle prodotto=build/app/outputs/bundle/storeRelease/app-store-release.aab ;;
  *) errore "Variante «${variante}» sconosciuta: usa site o store." ;;
esac

if [ -f tool/ci/release.sh ]; then
  tool/ci/release.sh android "$variante"
else
  opzioni=(--release --flavor "$variante" --build-number="$BUILD" --dart-define=APP_VERSION="$VERSION"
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
  flutter build "$tipo" "${opzioni[@]}"
fi

[ -s "$prodotto" ] || errore "La build della variante $variante non ha prodotto $prodotto."
mkdir -p "$cartella"
cp "$prodotto" "$cartella/$variante.${prodotto##*.}"
