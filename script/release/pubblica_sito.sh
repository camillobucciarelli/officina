#!/bin/bash
# Carica su R2 il sito compilato dall'app: ogni file ha come chiave il suo percorso nella cartella. Non cancella nulla
# e non tocca le chiavi delle release (<piattaforma>/...).
#
# Segnaposto, sostituiti qui perché solo R2 sa che cosa è pubblicato:
# - __VERSION__ (X.Y.Z.N o X.Y.Z-beta.N, come nelle chiavi), __SHORT_VERSION__ (X.Y.Z) e __BUILD__ (N): la versione più
#   nuova fra i version.json del canale: beta-latest per i file in una cartella `beta`, latest per tutti gli altri;
# - __TESTFLIGHT_URL__, __PLAY_TEST_URL__ e __CHROME_TEST_URL__: le variabili omonime, i link di invito della beta.
#
# I file con una versione escono tutti insieme o per niente, canale per canale: solo se il canale ha una versione e ogni
# file <piattaforma>/__VERSION__/... che nominano è su R2. Altrimenti quelli online restano come sono.
#
# Il job che lo chiama sta nel gruppo di concurrency `officina-pubblica` con `queue: max` (README.md).
# Uso: R2_...=... pubblica_sito.sh <cartella> <tutto|senza-versione>   (senza-versione salta i file con una versione)
set -euo pipefail
qui=$(cd "$(dirname "$0")" && pwd)

errore() {
  echo "::error::$1" >&2
  exit 1
}
# shellcheck source=script/release/r2_scarica.sh
. "$qui/r2_scarica.sh"

cartella=${1:?uso: pubblica_sito.sh <cartella> <tutto|senza-versione>}
modo=${2:?uso: pubblica_sito.sh <cartella> <tutto|senza-versione>}
[[ $modo == tutto || $modo == senza-versione ]] || errore "Modo «${modo}» sconosciuto."
: "${R2_ACCESS_KEY_ID:?}" "${R2_SECRET_ACCESS_KEY:?}" "${R2_ACCOUNT_ID:?}" "${R2_BUCKET:?}"

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
sito=$tmp/sito
cp -R "$cartella" "$sito"
cd "$sito"

tipo() { # <file>
  case "$1" in
    *.html) echo 'text/html; charset=utf-8' ;;
    *.css) echo 'text/css; charset=utf-8' ;;
    *.js) echo 'text/javascript; charset=utf-8' ;;
    *.txt) echo 'text/plain; charset=utf-8' ;;
    *.json) echo application/json ;;
    *.png) echo image/png ;;
    *.jpg | *.jpeg) echo image/jpeg ;;
    *.webp) echo image/webp ;;
    *.svg) echo image/svg+xml ;;
    *.woff2) echo font/woff2 ;;
    *.ttf) echo font/ttf ;;
    *) return 1 ;;
  esac
}
elenco() { find . -type f "$@" | sed 's|^\./||' | LC_ALL=C sort; }

# Tutti i controlli prima del primo caricamento.
elenco > "$tmp/file"
[ -s "$tmp/file" ] || errore "Nessun file in $cartella."
while IFS= read -r f; do
  [[ $f =~ ^[A-Za-z0-9_][A-Za-z0-9._/-]*$ ]] || errore "Nome «${f}» non adatto a un URL."
  case "$f" in
    macos/* | ios/* | android/* | windows/* | linux/* | chrome/*)
      errore "$f: le chiavi ${f%%/*}/ sono delle release, il sito non può scriverle." ;;
  esac
  tipo "$f" > /dev/null || errore "$f: tipo sconosciuto, va aggiunto a pubblica_sito.sh."
done < "$tmp/file"

# Il numero di build più alto del canale in N, con PUBBLICA e XYZ; `discordi` se le piattaforme non hanno tutte lo stesso.
versione_del_canale() { # <latest|beta-latest>
  local p dati forma='^([0-9]+\.[0-9]+\.[0-9]+) ([0-9]+) https://[^/ ]+/([a-z]+)/([^/ ]+)/[^/ ]+$'
  N='' PUBBLICA='' XYZ='' discordi=
  for p in macos android windows linux; do
    scarica "$p/$1/version.json" "$tmp/version.json" || continue
    dati=$(jq -r '"\(.version) \(.build) \(.url)"' "$tmp/version.json") || dati=
    # Postino ha ancora file pubblicati come X.Y.Z, senza il numero di build.
    [[ $dati =~ $forma && ${BASH_REMATCH[3]} == "$p" && ${BASH_REMATCH[4]} =~ ^[0-9]+\.[0-9]+\.[0-9]+(-beta)?(\.[0-9]+)?$ ]] ||
      errore "$p/$1/version.json su R2 non è valido."
    [[ $dati =~ $forma ]]
    [ -z "$N" ] || [ "$N" -eq "${BASH_REMATCH[2]}" ] || discordi=1
    if [ -z "$N" ] || [ "${BASH_REMATCH[2]}" -gt "$N" ]; then
      XYZ=${BASH_REMATCH[1]} N=${BASH_REMATCH[2]} PUBBLICA=${BASH_REMATCH[4]}
    fi
  done
}

sostituisci() { # <file> <espressione sed>
  sed "$2" "$1" > "$tmp/pagina"
  cat "$tmp/pagina" > "$1"
}

grep -rlE '__(VERSION|SHORT_VERSION|BUILD)__' . | sed 's|^\./||' | LC_ALL=C sort > "$tmp/versionati" || true
for alias in latest beta-latest; do
  file=()
  while IFS= read -r f; do
    case "/$f" in */beta/*) canale=beta-latest ;; *) canale=latest ;; esac
    [ "$canale" != "$alias" ] || file+=("$f")
  done < "$tmp/versionati"
  [ "${#file[@]}" -gt 0 ] || continue
  if [ "$modo" = senza-versione ]; then
    echo "Li pubblica la release: ${file[*]}"
    rm "${file[@]}"
    continue
  fi

  versione_del_canale "$alias"
  if [ -z "$N" ]; then
    echo "::warning::Nessuna versione in $alias: ${file[*]} non esce."
    rm "${file[@]}"
    continue
  fi
  grep -ohE '(macos|android|windows|linux)/__VERSION__/[A-Za-z0-9._-]+' "${file[@]}" | sort -u > "$tmp/link" || true
  mancanti=
  while IFS= read -r link; do
    link=${link//__VERSION__/$PUBBLICA}
    scarica "$link" /dev/null --head || mancanti+=" $link"
  done < "$tmp/link"
  if [ -n "$mancanti" ]; then
    # Tutte le piattaforme sono alla stessa versione, eppure un file non c'è: è la pagina a sbagliare link.
    [ -n "$discordi" ] || errore "${file[*]}: link a file che la $PUBBLICA non ha:$mancanti"
    echo "::warning::$alias non è completo per la $PUBBLICA, ${file[*]} resta com'è online. Mancano:$mancanti"
    rm "${file[@]}"
    continue
  fi
  for f in "${file[@]}"; do
    sostituisci "$f" "s/__VERSION__/$PUBBLICA/g; s/__SHORT_VERSION__/$XYZ/g; s/__BUILD__/$N/g"
  done
  echo "$alias: $PUBBLICA in ${file[*]}"
done

for nome in TESTFLIGHT_URL PLAY_TEST_URL CHROME_TEST_URL; do
  grep -rl "__${nome}__" . > "$tmp/inviti" || continue
  # Solo caratteri innocui nell'HTML e in sed.
  [[ ${!nome:-} =~ ^https://[A-Za-z0-9./_?=-]+$ ]] || errore "La variabile $nome manca o non è un URL https, ma il sito la usa."
  while IFS= read -r f; do sostituisci "$f" "s|__${nome}__|${!nome}|g"; done < "$tmp/inviti"
done

# Prima ciò che le pagine usano, poi le pagine; alla fine i .json, con cui un'app annuncia una versione.
{
  elenco ! -name '*.html' ! -name '*.json'
  elenco -name '*.html'
  elenco -name '*.json'
} > "$tmp/file"
while IFS= read -r f; do
  cache='public, max-age=300'
  # Un font non cambia mai con lo stesso nome.
  [[ $f != *.woff2 ]] || cache='public, max-age=31536000, immutable'
  "$qui/r2_upload.sh" "$f" "$f" "$(tipo "$f")" "$cache" < /dev/null
done < "$tmp/file"
