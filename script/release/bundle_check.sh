#!/bin/bash
# L'app e le sue estensioni (.appex), macOS o iOS, hanno la versione e il numero di build del tag, e l'identificatore di ogni
# estensione comincia con quello dell'app. Gira dopo la build e di nuovo nei job che firmano, con i valori letti lì dal tag:
# nel job della build gira il codice dell'app, quindi un controllo fatto solo là non basta.
# Uso: VERSION=X.Y.Z BUILD=N bundle_check.sh <app>
set -euo pipefail

errore() {
  echo "::error::$1" >&2
  exit 1
}

app=${1:?uso: bundle_check.sh <app>}
[ $# -eq 1 ] || errore "Serve una sola .app: $*"
: "${VERSION:?}" "${BUILD:?}"
info=Info.plist
[ ! -d "$app/Contents" ] || info=Contents/Info.plist
valore() { /usr/libexec/PlistBuddy -c "Print :$1" "$2/$info" 2> /dev/null || true; }

id=$(valore CFBundleIdentifier "$app")
[ -n "$id" ] || errore "$(basename "$app") non ha un identificatore."
while IFS= read -r bundle; do
  nome=${bundle##*/}
  [ "$(valore CFBundleShortVersionString "$bundle")" = "$VERSION" ] || errore "CFBundleShortVersionString di $nome non è $VERSION."
  [ "$(valore CFBundleVersion "$bundle")" = "$BUILD" ] || errore "CFBundleVersion di $nome non è $BUILD."
  [ "$bundle" = "$app" ] || [[ $(valore CFBundleIdentifier "$bundle") == "$id".?* ]] ||
    errore "L'identificatore di $nome non comincia con $id."
done < <(printf '%s\n' "$app"; find "$app" -name '*.appex')
