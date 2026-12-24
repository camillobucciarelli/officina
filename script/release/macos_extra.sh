#!/bin/bash
# I file extra di un'app macOS (tool/ci/release_extra.sh, README.md) accanto al DMG da pubblicare: ogni .pkg, che l'app ha
# già firmato con Developer ID Installer, viene prima notarizzato e controllato come farebbe Gatekeeper.
# Uso: APPLE_TEAM_ID=... APP_STORE_CONNECT_...=... macos_extra.sh <cartella degli extra> <cartella da pubblicare>
set -euo pipefail
extra=${1:?uso: macos_extra.sh <extra> <release>}
release=${2:?uso: macos_extra.sh <extra> <release>}
team=${APPLE_TEAM_ID:?}
qui=$(cd "$(dirname "$0")" && pwd)
[ -d "$extra" ] || exit 0 # l'app non ha extra

errore() {
  echo "::error::$1" >&2
  exit 1
}

# Prima tutti i controlli che non costano nulla, poi la notarizzazione.
for f in "$extra"/*; do
  nome=${f##*/}
  [ -f "$f" ] && [ ! -L "$f" ] && [ -s "$f" ] || errore "L'extra $nome non è un file o è vuoto."
  [ ! -e "$release/$nome" ] || errore "L'extra $nome ha il nome di un file della release."
  [[ $nome == *.pkg ]] || continue
  firma=$(pkgutil --check-signature "$f" | sed -n 's/^ *1\. //p') || errore "$nome non è firmato."
  [[ $firma == "Developer ID Installer: "*"($team)" ]] || errore "$nome è firmato da «${firma}», non da Developer ID Installer del team."
done
for f in "$extra"/*; do
  if [[ $f == *.pkg ]]; then
    "$qui/notarize.sh" "$f"
    xcrun stapler validate "$f"
    spctl --assess --type install --verbose=2 "$f"
  fi
  mv "$f" "$release/"
done
