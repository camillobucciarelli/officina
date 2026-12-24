#!/bin/bash
# Pubblica i file di una piattaforma, preparati dal job che li ha compilati, su R2 e poi nella GitHub Release del tag.
# Si può rilanciare con gli stessi file, da qualunque punto si sia fermato.
#
# La cartella contiene solo:
# - uno o più file da distribuire: <App>-<versione>.<ext>, più eventuali extra dal nome fisso;
# - version.json: {"version":"X.Y.Z","build":N,"url":"https://<base>/<piattaforma>/<versione>/<App>-<versione>.<ext>"};
# - solo per macos, appcast.xml.
#
# 1. <piattaforma>/<versione>/<file> è definitivo: se c'è già deve avere gli stessi byte, altrimenti ci si ferma prima
#    di caricare qualunque cosa.
# 2. Gli alias del canale (beta-latest; per una release anche latest), con la versione tolta dal nome, avanzano solo se
#    X.Y.Z e numero di build sono entrambi >= di quelli pubblicati: un hotfix di una linea vecchia non arriva a chi ha
#    una versione più nuova. version.json e appcast.xml sono gli ultimi: l'app offre la versione quando il resto c'è.
# 3. Tutti i file da distribuire vanno nella GitHub Release (github_release.sh).
#
# Il job che lo chiama sta nel gruppo di concurrency `officina-pubblica` con `queue: max` (README.md).
# Uso: TAG=<vX.Y.Z[-beta]+N> GH_TOKEN=... GH_REPO=<owner/repo> R2_...=... [SOLO_BETA=true] \
#      pubblica.sh <macos|android|windows|linux> <cartella>
#      (R2_ENDPOINT sostituisce l'indirizzo di R2, per il test)
set -euo pipefail
qui=$(cd "$(dirname "$0")" && pwd)

errore() {
  echo "::error::$1" >&2
  exit 1
}

piattaforma=${1:?uso: pubblica.sh <piattaforma> <cartella>}
cartella=${2:?uso: pubblica.sh <piattaforma> <cartella>}
: "${TAG:?}" "${GH_TOKEN:?}" "${GH_REPO:?}"
: "${R2_ACCESS_KEY_ID:?}" "${R2_SECRET_ACCESS_KEY:?}" "${R2_ACCOUNT_ID:?}" "${R2_BUCKET:?}"

case "$piattaforma" in
  macos | android | windows | linux) ;;
  *) errore "Piattaforma «${piattaforma}» sconosciuta." ;;
esac
# In due passi: `eval "$(...)"` ignorerebbe un tag non valido. tag.sh stampa solo cifre, punti, `beta` e `release`.
dati=$("$qui/tag.sh" "$TAG")
eval "$dati" # VERSION, BUILD, CHANNEL, PUBLIC
export CHANNEL
alias_canale=(beta-latest)
# SOLO_BETA=true: piattaforma ancora in prova, anche una release esce solo su beta-latest.
[ "$CHANNEL" = beta ] || [ "${SOLO_BETA:-false}" = true ] || alias_canale=(latest beta-latest)

[ -s "$cartella/version.json" ] || errore "Manca version.json in $cartella."
if [ "$piattaforma" = macos ]; then
  [ -s "$cartella/appcast.xml" ] || errore "Manca appcast.xml in $cartella."
elif [ -e "$cartella/appcast.xml" ]; then
  errore "appcast.xml è solo per macos."
fi
file=()
for f in "$cartella"/*; do
  nome=${f##*/}
  case "$nome" in version.json | appcast.xml) continue ;; esac
  [ -f "$f" ] && [ -s "$f" ] || errore "$nome non è un file o è vuoto."
  # Il nome finisce nelle chiavi R2 e negli URL; GitHub cambierebbe da solo gli altri caratteri.
  [[ $nome =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]] || errore "Nome «${nome}» non adatto a un URL."
  file+=("$f")
done
[ "${#file[@]}" -gt 0 ] || errore "Nessun file da pubblicare in $cartella."
url=$(jq -r --arg v "$VERSION" --argjson b "$BUILD" 'select(.version == $v and .build == $b) | .url' "$cartella/version.json") || url=
principale=${url##*/}
[[ $url == https://*/"$piattaforma/$PUBLIC/$principale" && $principale == *-"$PUBLIC".* && -f $cartella/$principale ]] ||
  errore "version.json non corrisponde al tag $TAG o al file della $PUBLIC."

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
tipo() { # <file>
  case "$1" in
    *.dmg) echo application/x-apple-diskimage ;;
    *.apk) echo application/vnd.android.package-archive ;;
    *.zip) echo application/zip ;;
    *.tar.gz) echo application/gzip ;;
    *) echo application/octet-stream ;;
  esac
}

mancanti=()
for f in "${file[@]}"; do
  chiave=$piattaforma/$PUBLIC/${f##*/}
  if scarica "$chiave" "$tmp/pubblicato"; then
    cmp -s "$f" "$tmp/pubblicato" || errore "$chiave è già pubblicato con un contenuto diverso: serve un nuovo tag."
    echo "$chiave è già pubblicato, identico."
  else
    mancanti+=("$f")
  fi
done
for f in ${mancanti[@]+"${mancanti[@]}"}; do # in bash 3.2 un array vuoto è una variabile non definita
  carica "$f" "$piattaforma/$PUBLIC/${f##*/}" "$(tipo "$f")" 'public, max-age=31536000, immutable'
done

for alias in "${alias_canale[@]}"; do
  base=$piattaforma/$alias
  if scarica "$base/version.json" "$tmp/version.json"; then
    pubblicata=$(jq -r '"\(.version) \(.build)"' "$tmp/version.json") || pubblicata=
    [[ $pubblicata =~ ^([0-9]+\.[0-9]+\.[0-9]+)\ ([0-9]+)$ ]] || errore "$base/version.json su R2 non è valido."
    if ! printf '%s\n' "${BASH_REMATCH[1]}" "$VERSION" | sort -V -C || [ "$BUILD" -lt "${BASH_REMATCH[2]}" ]; then
      echo "::warning::$base resta alla ${pubblicata/ /+}: la $VERSION+$BUILD non la supera."
      continue
    fi
  fi
  for f in "${file[@]}"; do
    nome=${f##*/}
    carica "$f" "$base/${nome/-$PUBLIC./.}" "$(tipo "$f")"
  done
  carica "$cartella/version.json" "$base/version.json" application/json
  if [ "$piattaforma" = macos ]; then
    feed=$base/appcast.xml
    [ "$alias" != latest ] || feed=macos/appcast.xml
    carica "$cartella/appcast.xml" "$feed" application/xml
  fi
done

"$qui/github_release.sh" "$TAG" "${file[@]}"
