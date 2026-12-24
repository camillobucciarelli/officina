#!/bin/bash
# Compila l'app Flutter per Windows o Linux e prepara la cartella che pubblica.sh pubblica: l'archivio
# <App>-<versione>.zip (Windows) o .tar.gz (Linux), con dentro una cartella <App>-<versione>/, e version.json.
# Se c'è, tool/ci/release_extra.sh dell'app aggiunge file a quella cartella prima dell'archivio. Contratto: README.md.
# Su Windows gira in Git Bash.
# Uso, dalla radice dell'app: VERSION=X.Y.Z BUILD=N CHANNEL=<beta|release> PUBLIC=<X.Y.Z[-beta].N> APP=<App>
#      SITE_URL=https://<sito> [ENV_DART_DEFINE=...] desktop_build.sh <windows|linux> <cartella nuova>
set -euo pipefail
shopt -s nullglob
qui=$(cd "$(dirname "$0")" && pwd)

errore() {
  echo "::error::$1" >&2
  exit 1
}

piattaforma=${1:?uso: desktop_build.sh <windows|linux> <cartella>}
uscita=${2:?uso: desktop_build.sh <windows|linux> <cartella>}
: "${VERSION:?}" "${BUILD:?}" "${CHANNEL:?}" "${PUBLIC:?}" "${APP:?}" "${SITE_URL:?}"
case "$piattaforma" in
  windows) estensione=zip ;;
  linux) estensione=tar.gz ;;
  *) errore "Piattaforma «${piattaforma}» sconosciuta: usa windows o linux." ;;
esac
# Finiscono nelle chiavi R2 e negli URL.
[[ $APP =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]] || errore "Nome dell'app «${APP}» non adatto a un URL."
[[ $SITE_URL =~ ^https://[A-Za-z0-9./_-]*[A-Za-z0-9]$ ]] || errore "SITE_URL «${SITE_URL}» non è https://<sito>, senza / finale."

mkdir -p "$uscita"
uscita=$(cd "$uscita" && pwd)
tmp=$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/desktop.XXXXXX") # il runner lo svuota anche se il job viene ucciso
trap 'rm -rf "$tmp"' EXIT

opzioni=(--release --build-number="$BUILD" --dart-define=APP_VERSION="$VERSION" --dart-define=APP_BUILD="$BUILD"
  --dart-define=APP_CHANNEL="$CHANNEL")
if [ -n "${ENV_DART_DEFINE:-}" ]; then
  (umask 077 && printf '%s\n' "$ENV_DART_DEFINE" > "$tmp/dart-define")
  opzioni+=(--dart-define-from-file="$tmp/dart-define")
else
  echo "::warning::ENV_DART_DEFINE vuoto: build senza --dart-define-from-file."
fi
flutter build "$piattaforma" "${opzioni[@]}"

# x64 sui runner, arm64 su una macchina arm64.
if [ "$piattaforma" = windows ]; then prodotti=(build/windows/*/runner/Release); else prodotti=(build/linux/*/release/bundle); fi
[ "${#prodotti[@]}" -eq 1 ] || errore "Serve una sola build $piattaforma, trovate: ${prodotti[*]}"
# La versione scritta nella build: X.Y.Z viene da pubspec.yaml, che deve essere quello del tag.
if [ "$piattaforma" = windows ]; then
  eseguibile=$(sed -n 's/^set(BINARY_NAME "\(.*\)").*/\1/p' windows/CMakeLists.txt)
  "$qui/windows_version_check.sh" "${prodotti[0]}/$eseguibile.exe"
else
  jq -e --arg v "$VERSION" --arg b "$BUILD" '.version == $v and .build_number == $b' \
    "${prodotti[0]}/data/flutter_assets/version.json" > /dev/null || errore "La build non è la $VERSION+$BUILD."
fi

nome=$APP-$PUBLIC
cp -R "${prodotti[0]}" "$tmp/$nome"
[ ! -f tool/ci/release_extra.sh ] || tool/ci/release_extra.sh "$piattaforma" "$tmp/$nome"
if [ "$piattaforma" = windows ]; then
  # Dopo gli extra: vale anche per i loro .exe e .dll accanto all'app.
  "$qui/windows_runtime_check.sh" "$tmp/$nome"
  (cd "$tmp" && 7z a -tzip "$nome.zip" "$nome" > /dev/null)
else
  tar -czf "$tmp/$nome.tar.gz" -C "$tmp" "$nome"
fi
mv "$tmp/$nome.$estensione" "$uscita/"
printf '{"version":"%s","build":%s,"url":"%s"}\n' "$VERSION" "$BUILD" \
  "$SITE_URL/$piattaforma/$PUBLIC/$nome.$estensione" > "$uscita/version.json"
