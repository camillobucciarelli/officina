#!/bin/bash
# Prova pubblica_sito.sh contro un server HTTP locale al posto di R2. Uso: script/release/pubblica_sito_test.sh
# shellcheck disable=SC2086 # $base è un elenco di chiavi senza spazi
set -euo pipefail
script=$(cd "$(dirname "$0")" && pwd)/pubblica_sito.sh
tmp=$(mktemp -d)
server=
trap '[ -z "$server" ] || kill "$server" 2> /dev/null || true; rm -rf "$tmp"' EXIT

python3 -I "${script%/*}/r2_finto.py" "$tmp" 2> /dev/null &
server=$!
for _ in $(seq 100); do [ -f "$tmp/porta" ] && break; sleep 0.1; done
export R2_ACCESS_KEY_ID=test R2_SECRET_ACCESS_KEY=test R2_ACCOUNT_ID=test R2_BUCKET=bucket
R2_ENDPOINT=http://127.0.0.1:$(cat "$tmp/porta")
export R2_ENDPOINT
unset TESTFLIGHT_URL PLAY_TEST_URL CHROME_TEST_URL

r2=$tmp/r2/bucket
sito=$tmp/sito
errore() {
  echo "FALLITO: $1"
  cat "$tmp/log"
  exit 1
}
nuovo() { # sito di prova e bucket vuoto
  rm -rf "$sito" "$r2" "$tmp/rotte"
  mkdir -p "$sito/beta" "$sito/en/beta" "$sito/fonts" "$r2"
  echo css > "$sito/stile.css"
  echo font > "$sito/fonts/a.woff2"
  echo home > "$sito/index.html"
  echo '<a href="macos/__VERSION__/Prova-__VERSION__.dmg">__VERSION__ (__BUILD__)</a>' > "$sito/download.html"
  echo '{"version":"__SHORT_VERSION__","build":__BUILD__}' > "$sito/latest.json"
  echo '<a href="../macos/__VERSION__/Prova-__VERSION__.dmg"></a><a href="../linux/__VERSION__/Prova-__VERSION__.tar.gz">__VERSION__</a>' \
    > "$sito/beta/download.html"
  echo 'beta __VERSION__' > "$sito/en/beta/download.html"
}
rilascia() { # <piattaforma> <alias> <X.Y.Z> <N> <versione pubblica> <estensione>
  mkdir -p "$r2/$1/$2" "$r2/$1/$5"
  echo app > "$r2/$1/$5/Prova-$5.$6"
  echo "{\"version\":\"$3\",\"build\":$4,\"url\":\"https://prova.test/$1/$5/Prova-$5.$6\"}" > "$r2/$1/$2/version.json"
}
esegui() { # [modo]
  : > "$tmp/put"
  "$script" "$sito" "${1:-tutto}" > "$tmp/log" 2>&1
}
caricati() { # <nome> [chiavi attese, in ordine...]
  local nome=$1
  shift
  [ "$(paste -sd ' ' "$tmp/put")" = "$*" ] || errore "$nome: caricati «$(paste -sd ' ' "$tmp/put")»"
  echo "ok: $nome"
}
contiene() { # <chiave> <contenuto>
  [ "$(cat "$r2/$1")" = "$2" ] || errore "$1 contiene «$(cat "$r2/$1")»"
}
rifiuta() { # <nome> <testo atteso>
  if esegui; then errore "$1: doveva fermarsi"; fi
  grep -qF "$2" "$tmp/log" || errore "$1: manca «$2»"
  caricati "$1"
}
base="fonts/a.woff2 stile.css"

nuovo
esegui || errore "nessuna versione"
caricati "nessuna versione: escono solo le pagine senza versione" $base index.html
grep -qF 'Nessuna versione in latest' "$tmp/log" || errore "manca l'avviso"

rilascia macos beta-latest 1.0.0 5 1.0.0-beta.5 dmg
rilascia linux beta-latest 1.0.0 5 1.0.0-beta.5 tar.gz
esegui || errore "prima beta"
caricati "prima beta: esce solo la pagina beta" $base beta/download.html en/beta/download.html index.html
contiene en/beta/download.html 'beta 1.0.0-beta.5'

for alias in latest beta-latest; do
  rilascia macos $alias 1.0.0 6 1.0.0.6 dmg
  rilascia linux $alias 1.0.0 6 1.0.0.6 tar.gz
done
esegui || errore "release"
caricati "release: entrambe le pagine, .json per ultimo" \
  $base beta/download.html download.html en/beta/download.html index.html latest.json
contiene download.html '<a href="macos/1.0.0.6/Prova-1.0.0.6.dmg">1.0.0.6 (6)</a>'
contiene en/beta/download.html 'beta 1.0.0.6'
contiene latest.json '{"version":"1.0.0","build":6}'
[ -f "$r2/macos/latest/version.json" ] && [ -f "$r2/macos/1.0.0.6/Prova-1.0.0.6.dmg" ] || errore "file della release spariti"
grep -q __VERSION__ "$sito/download.html" || errore "la cartella di partenza è cambiata"

esegui senza-versione || errore "push"
caricati "push: le pagine download restano alla release" $base index.html

# Una release a metà: macos è già alla 10, linux ancora alla 6.
rilascia macos beta-latest 1.1.0 10 1.1.0-beta.10 dmg
esegui || errore "release a metà"
caricati "release a metà: la pagina di quel canale resta com'è" $base download.html index.html latest.json
grep -qF 'Mancano: linux/1.1.0-beta.10/Prova-1.1.0-beta.10.tar.gz' "$tmp/log" || errore "manca l'elenco dei file assenti"
contiene en/beta/download.html 'beta 1.0.0.6'

rilascia linux beta-latest 1.1.0 10 1.1.0-beta.10 tar.gz
sed -i.bak 's/tar\.gz/zip/' "$sito/beta/download.html" && rm "$sito/beta/download.html.bak"
rifiuta "link sbagliato con le piattaforme alla stessa versione" "link a file che la 1.1.0-beta.10 non ha"

# Come postino oggi: solo android ha version.json, con la versione senza numero di build.
nuovo
rilascia android latest 1.7.0 1007000 1.7.0 apk
mkdir -p "$r2/macos/1.7.0"
echo app > "$r2/macos/1.7.0/Prova-1.7.0.dmg"
esegui || errore "versione senza numero di build"
contiene download.html '<a href="macos/1.7.0/Prova-1.7.0.dmg">1.7.0 (1007000)</a>'
echo "ok: versione senza numero di build"

nuovo
echo '<a href="__TESTFLIGHT_URL__">' > "$sito/index.html"
rifiuta "invito senza variabile" "La variabile TESTFLIGHT_URL manca"
TESTFLIGHT_URL='https://x.test/"><script>' rifiuta "invito non valido" "TESTFLIGHT_URL"
TESTFLIGHT_URL=https://testflight.apple.com/join/abc esegui senza-versione || errore "invito"
contiene index.html '<a href="https://testflight.apple.com/join/abc">'
echo "ok: link di invito"

nuovo
for p in macos ios android windows linux chrome; do
  mkdir -p "$sito/$p/latest"
  echo '{}' > "$sito/$p/latest/version.json"
  rifiuta "il sito non scrive in $p/" "sono delle release"
  rm -r "${sito:?}/$p"
done
echo x > "$sito/con spazi.html"
rifiuta "nome non adatto a un URL" "non adatto"
rm "$sito/con spazi.html"
echo x > "$sito/video.mp4"
rifiuta "tipo sconosciuto" "tipo sconosciuto"
rm "$sito/video.mp4"
echo 'GET /bucket/linux/latest/version.json' > "$tmp/rotte"
rifiuta "stato ignoto" "HTTP 403"
rm "$tmp/rotte"
mkdir -p "$r2/linux/latest"
echo '{"version":"1.0.0","build":1,"url":"https://prova.test/linux/|e/a.zip"}' > "$r2/linux/latest/version.json"
rifiuta "version.json non valido" "non è valido"
nuovo
echo 'PUT /bucket/index.html' > "$tmp/rotte"
if esegui; then errore "upload rifiutato: doveva fallire"; fi
echo "ok: upload rifiutato"
rm -rf "$sito"
mkdir "$sito"
rifiuta "sito vuoto" "Nessun file"
echo "pubblica_sito.sh ok"
