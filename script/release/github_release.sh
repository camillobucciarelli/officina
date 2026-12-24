#!/bin/bash
# Pubblica i file nella GitHub Release del tag (la beta come prerelease). Si può rilanciare con gli stessi file.
# - Release assente: `gh release create` con i file crea una bozza, li carica e solo alla fine la pubblica. Con le
#   release immutabili, dopo la pubblicazione non si può più aggiungere nulla.
# - Bozza rimasta da un job interrotto: si ricaricano i file e si pubblica.
# - Release pubblicata, anche da un'altra piattaforma: un file già presente deve avere gli stessi byte, uno assente o
#   rimasto a metà (stato `starter`) viene caricato.
# Due esecuzioni insieme sullo stesso tag si ostacolano: la coda `officina-pubblica` dei workflow le mette in fila.
# Uso: GH_TOKEN=... GH_REPO=<owner/repo> CHANNEL=<beta|release> github_release.sh <tag> <file...>
set -euo pipefail

errore() {
  echo "::error::$1" >&2
  exit 1
}

tag=${1:?uso: github_release.sh <tag> <file...>}
shift
[ $# -gt 0 ] || errore "Nessun file per la GitHub Release $tag."
opzioni=(--verify-tag --title "$tag" --generate-notes)
[ "${CHANNEL:?}" != beta ] || opzioni+=(--prerelease)

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
if ! gh release view "$tag" --json isDraft,assets > "$tmp/release.json" 2> "$tmp/errore"; then
  # Ogni altro errore non vuol dire "release assente": creandola si rischia una seconda bozza.
  grep -qF 'release not found' "$tmp/errore" || errore "Impossibile leggere la GitHub Release $tag: $(cat "$tmp/errore")"
  gh release create "$tag" "$@" "${opzioni[@]}"
  exit
fi

if [ "$(jq .isDraft "$tmp/release.json")" = true ]; then
  gh release upload "$tag" "$@" --clobber
  gh release edit "$tag" --verify-tag --draft=false
  exit
fi

for file in "$@"; do
  nome=$(basename "$file")
  if jq -e --arg nome "$nome" 'any(.assets[]; .name == $nome and .state == "uploaded")' "$tmp/release.json" > /dev/null; then
    gh release download "$tag" --pattern "$nome" --output "$tmp/pubblicato" --clobber
    cmp -s "$file" "$tmp/pubblicato" ||
      errore "$nome è già nella GitHub Release $tag con un contenuto diverso: serve un nuovo tag."
    echo "$nome è già nella GitHub Release, identico."
  else
    gh release upload "$tag" "$file" --clobber
  fi
done
