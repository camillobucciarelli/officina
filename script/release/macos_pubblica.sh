#!/bin/bash
# Pubblica su R2 il DMG, version.json e appcast.xml preparati dal job `site`. Si può rilanciare con gli stessi file.
# 1. Il DMG con la versione nel nome è definitivo: se c'è già deve avere gli stessi byte, altrimenti ci si ferma.
# 2. Gli alias del canale (beta-latest; per una release anche latest) avanzano solo se X.Y.Z e numero di build sono
#    entrambi >= di quelli pubblicati: un hotfix di una linea vecchia non arriva a chi ha una versione più nuova.
#    Per ognuno l'appcast è l'ultimo file: Sparkle offre la versione solo quando il resto è al suo posto.
# Uso: VERSION=X.Y.Z BUILD=N CHANNEL=<beta|release> PUBLIC=<versione nei nomi> macos_pubblica.sh <cartella>
#      (R2_ENDPOINT sostituisce l'indirizzo di R2, per il test)
set -euo pipefail
qui=$(cd "$(dirname "$0")" && pwd)

errore() {
  echo "::error::$1" >&2
  exit 1
}

cartella=${1:?uso: macos_pubblica.sh <cartella>}
: "${VERSION:?}" "${BUILD:?}" "${CHANNEL:?}" "${PUBLIC:?}"
: "${R2_ACCESS_KEY_ID:?}" "${R2_SECRET_ACCESS_KEY:?}" "${R2_ACCOUNT_ID:?}" "${R2_BUCKET:?}"

case "$CHANNEL" in
  beta) alias_canale=(beta-latest) ;;
  release) alias_canale=(latest beta-latest) ;;
  *) errore "Canale «${CHANNEL}» sconosciuto." ;;
esac
dmg=("$cartella"/*-"$PUBLIC.dmg")
[ "${#dmg[@]}" -eq 1 ] && [ -s "${dmg[0]}" ] || errore "Serve un solo DMG della $PUBLIC in $cartella."
dmg=${dmg[0]}
nome=$(basename "$dmg" "-$PUBLIC.dmg")
for f in version.json appcast.xml; do [ -s "$cartella/$f" ] || errore "Manca $f in $cartella."; done

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

# Scarica un oggetto dall'API S3 di R2, non dal dominio pubblico che ha una cache. Esce con 1 se non esiste (404);
# ogni altra risposta ferma tutto: uno stato ignoto non vuol dire "mai pubblicato".
# Credenziali su stdin come in r2_upload.sh; lo sha256 è quello del corpo vuoto.
scarica() { # <chiave> <file>
  local stato
  stato=$(printf 'user = "%s:%s"\n' "$R2_ACCESS_KEY_ID" "$R2_SECRET_ACCESS_KEY" |
    curl --config - --silent --show-error --output "$2" --write-out '%{http_code}' \
      --retry 3 --max-time 600 \
      --aws-sigv4 'aws:amz:auto:s3' \
      -H 'x-amz-content-sha256: e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855' \
      "${R2_ENDPOINT:-https://$R2_ACCOUNT_ID.r2.cloudflarestorage.com}/$R2_BUCKET/$1") || errore "Impossibile leggere $1 da R2."
  case "$stato" in
    200) return 0 ;;
    404) return 1 ;;
    *) errore "Impossibile leggere $1 da R2 (HTTP $stato)." ;;
  esac
}

carica() { "$qui/r2_upload.sh" "$1" "$2" "$3" "${4:-public, max-age=300}"; } # <file> <chiave> <tipo> [cache]
tipo_dmg=application/x-apple-diskimage

chiave=macos/$PUBLIC/$nome-$PUBLIC.dmg
if scarica "$chiave" "$tmp/dmg"; then
  cmp -s "$dmg" "$tmp/dmg" || errore "$chiave è già pubblicato con un contenuto diverso: serve un nuovo tag."
  echo "$chiave è già pubblicato, identico."
else
  carica "$dmg" "$chiave" "$tipo_dmg" 'public, max-age=31536000, immutable'
fi

for alias in "${alias_canale[@]}"; do
  if scarica "macos/$alias/version.json" "$tmp/version.json"; then
    pubblicata=$(jq -r '"\(.version) \(.build)"' "$tmp/version.json") || pubblicata=
    [[ $pubblicata =~ ^([0-9]+\.[0-9]+\.[0-9]+)\ ([0-9]+)$ ]] || errore "macos/$alias/version.json su R2 non è valido."
    if ! printf '%s\n' "${BASH_REMATCH[1]}" "$VERSION" | sort -V -C || [ "$BUILD" -lt "${BASH_REMATCH[2]}" ]; then
      echo "::warning::macos/$alias resta alla ${pubblicata/ /+}: la $VERSION+$BUILD non la supera."
      continue
    fi
  fi
  feed=macos/$alias/appcast.xml
  [ "$alias" != latest ] || feed=macos/appcast.xml
  carica "$dmg" "macos/$alias/$nome.dmg" "$tipo_dmg"
  carica "$cartella/version.json" "macos/$alias/version.json" application/json
  carica "$cartella/appcast.xml" "$feed" application/xml
done
