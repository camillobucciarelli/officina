#!/bin/bash
# Prova github_release.sh con un gh finto, che rifiuta le modifiche a una release pubblicata come fanno le release
# immutabili. Uso: script/release/github_release_test.sh
set -euo pipefail
script=$(cd "$(dirname "$0")" && pwd)/github_release.sh
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/bin"
export STATO="$tmp/stato" # file `bozza` o `pubblicata`, e gli allegati in `file/`

cat > "$tmp/bin/gh" <<'FINTO'
#!/bin/bash
set -euo pipefail
echo "$*" >> "$STATO/chiamate"
[ -z "${GUASTO:-}" ] || { echo "HTTP 502" >&2; exit 1; }
comando=$2
tag=$3
shift 3
allega() { for a in "$@"; do case $a in --*) return ;; esac; cp "$a" "$STATO/file/"; done; }
case $comando in
  view)
    [ -e "$STATO/bozza" ] || [ -e "$STATO/pubblicata" ] || { echo "release not found" >&2; exit 1; }
    bozza=false
    [ ! -e "$STATO/bozza" ] || bozza=true
    ls "$STATO/file" | jq -Rn --argjson b "$bozza" '{isDraft: $b, assets: [inputs | {name: ., state: (env.STATO_FILE // "uploaded")}]}' ;;
  create)
    allega "$@"
    touch "$STATO/pubblicata" ;;
  upload)
    [ ! -e "$STATO/pubblicata" ] || [ -n "${MUTABILE:-}" ] || { echo "Cannot upload assets to an immutable release." >&2; exit 1; }
    allega "$@" ;;
  edit)
    [[ $* == *--draft=false* ]]
    mv "$STATO/bozza" "$STATO/pubblicata" ;;
  download) cp "$STATO/file/$2" "$4" ;; # --pattern <nome> --output <file>
esac
FINTO
chmod +x "$tmp/bin/gh"
export PATH="$tmp/bin:$PATH"

nuovo() { rm -rf "$STATO"; mkdir -p "$STATO/file"; }
pubblica() { # <canale> <contenuto> [nome]
  : > "$STATO/chiamate"
  echo "$2" > "$tmp/${3:-Prova.dmg}"
  CHANNEL=$1 "$script" v1.0.0+1 "$tmp/${3:-Prova.dmg}" > "$tmp/log" 2>&1
}
fallito() { echo "FALLITO: $1"; cat "$STATO/chiamate" "$tmp/log"; exit 1; }
online() { # <nome del caso> <contenuto> [file]: release pubblicata con quel file
  [ -e "$STATO/pubblicata" ] && [ ! -e "$STATO/bozza" ] && [ "$(cat "$STATO/file/${3:-Prova.dmg}")" = "$2" ] || fallito "$1"
  echo "ok: $1"
}

nuovo
pubblica beta uno || fallito "creazione"
online "nuova release, DMG allegato prima della pubblicazione" uno
grep -q '^release create v1.0.0+1 .*/Prova.dmg --verify-tag .*--prerelease$' "$STATO/chiamate" || fallito "opzioni della beta"
pubblica beta uno || fallito "ripresa"
online "ripresa con lo stesso DMG" uno
! grep -qE '^release (create|upload|edit)' "$STATO/chiamate" || fallito "la ripresa ha modificato la release"
if pubblica beta due; then fallito "DMG diverso accettato"; fi
grep -q 'contenuto diverso' "$tmp/log" || fallito "DMG diverso: errore poco chiaro"
online "DMG diverso: fermo, release intatta" uno
if pubblica beta app Prova.zip; then fallito "file nuovo in una release immutabile"; fi
MUTABILE=1 pubblica beta app Prova.zip || fallito "file nuovo"
online "un altro file si aggiunge se la release non è immutabile" app Prova.zip

echo troncato > "$STATO/file/Prova.zip"
STATO_FILE=starter MUTABILE=1 pubblica beta app Prova.zip || fallito "file a metà"
online "un file rimasto a metà si ricarica" app Prova.zip

nuovo
touch "$STATO/bozza"
echo troncato > "$STATO/file/Prova.dmg"
pubblica release uno || fallito "bozza"
online "bozza interrotta: completata e pubblicata" uno
nuovo
pubblica release uno || fallito "release"
! grep -q -- --prerelease "$STATO/chiamate" || fallito "release segnata come prerelease"
nuovo
if GUASTO=1 pubblica release uno; then fallito "errore di lettura ignorato"; fi
! grep -q '^release create' "$STATO/chiamate" || fallito "release creata dopo un errore di lettura"
echo "github_release.sh ok"
