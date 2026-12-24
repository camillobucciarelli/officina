#!/bin/bash
# Prova ricevi.sh con tar buoni e ostili. Uso: script/release/ricevi_test.sh
set -euo pipefail
script=$(cd "$(dirname "$0")" && pwd)/ricevi.sh
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cd "$tmp"
prepara() { # una cartella nuova con una app buona, da modificare prima di `apri`
  rm -rf da dove
  mkdir -p da/Prova.app/Contents/Frameworks/F.framework/Versions/A
  echo x > da/Prova.app/Contents/Info.plist
  ln -s A da/Prova.app/Contents/Frameworks/F.framework/Versions/Current
  ln -s Versions/Current/F da/Prova.app/Contents/Frameworks/F.framework/F
}
apri() { # [voce]
  (cd da && tar -czf ../app.tar.gz -- *)
  "$script" app.tar.gz dove "${1-Prova.app}" 2>&1
}
rifiuta() { # <testo atteso> [voce]
  local out testo=$1
  shift
  if out=$(apri "$@"); then echo "accettato: $testo"; exit 1; fi
  grep -qF -- "$testo" <<< "$out" || { echo "l'errore non contiene «$testo»: $out"; exit 1; }
}

prepara
[ "$(apri)" = dove/Prova.app ] && [ -f dove/Prova.app/Contents/Info.plist ] || { echo "app buona"; exit 1; }
rifiuta 'esiste già'
for nome in '' .. .nascosta -x a/b $'Prova.app\nAPP=/altro' 'a b'; do
  prepara
  rifiuta 'nome ricevuto dalla build' "$nome"
done
prepara
rifiuta 'deve contenere solo' Altra.app
prepara
echo x > da/release
rifiuta 'deve contenere solo'
prepara
mv da/Prova.app altrove
ln -s "$tmp/altrove" da/Prova.app
rifiuta 'non è una cartella'
rm -rf altrove
for destinazione in /etc/hosts ../../../fuori ..; do
  prepara
  ln -s "$destinazione" da/Prova.app/Contents/embedded.provisionprofile
  rifiuta 'porta fuori'
done

"$script" --url https://prova.test/a || { echo "url buono"; exit 1; }
for url in '' http://prova.test 'https://prova.test/$(x)' $'https://prova.test\nAPP=x' https://; do
  if "$script" --url "$url" 2> /dev/null; then echo "accettato: $url"; exit 1; fi
done
echo "ricevi.sh ok"
