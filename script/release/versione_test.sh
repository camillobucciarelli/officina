#!/bin/bash
# Prova versione.sh contro un origin temporaneo. Uso: script/release/versione_test.sh
set -euo pipefail

script=$(cd "$(dirname "$0")" && pwd)/versione.sh
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null
export GIT_AUTHOR_NAME=test GIT_AUTHOR_EMAIL=test@example.com GIT_COMMITTER_NAME=test GIT_COMMITTER_EMAIL=test@example.com
falliti=0

# Crea in $tmp/app un'app con la versione data e un origin con i tag dati.
app() { # <versione> [tag...]
  rm -rf "$tmp/app" "$tmp/origin.git"
  git init -q --bare "$tmp/origin.git"
  git init -q "$tmp/app"
  cd "$tmp/app"
  git remote add origin "$tmp/origin.git"
  git commit -q --allow-empty -m app
  printf 'name: app\nversion: %s\n' "$1" > pubspec.yaml
  shift
  for t in "$@"; do git push -q origin "HEAD:refs/tags/$t"; done
}

plist() { # <CFBundleShortVersionString> <CFBundleVersion>
  rm -f pubspec.yaml
  cat > Info.plist <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleShortVersionString</key><string>$1</string>
<key>CFBundleVersion</key><string>$2</string>
</dict></plist>
EOF
}

esito() { # <nome> <ok|FALLITO> <ottenuto>
  echo "$2: $1"
  [ "$2" = ok ] || { echo "  ottenuto: $3"; falliti=$((falliti + 1)); }
}

stampa() { # <nome> <canale> <tag atteso>
  local out
  out=$("$script" "$2" 2>&1) || true
  if [ "$out" = "$3" ]; then esito "$1" ok; else esito "$1" FALLITO "$out"; fi
}

rifiuta() { # <nome> <canale> <testo atteso su stderr>
  local out rc=0
  out=$("$script" "$2" 2> "$tmp/err") || rc=$?
  if [ "$rc" -ne 0 ] && [ -z "$out" ] && grep -qF "$3" "$tmp/err"; then
    esito "$1" ok
  else
    esito "$1" FALLITO "exit $rc, stdout «${out}», stderr «$(cat "$tmp/err")»"
  fi
}

app 1.7.0+1007000
stampa "nessun tag" release v1.7.0+1007001
app 1.1.0+20 v1.0.0+5
stampa "file più alto dei tag" release v1.1.0+21
app 1.1.0+5 v1.0.0+20
stampa "tag più alti del file" release v1.1.0+21
app 1.1.0+1 v1.0.0+20 v1.1.0-beta+21
stampa "le beta contano nel massimo" release v1.1.0+22
app 1.1.0+1 v1.0.0+9 v1.0.1+10
stampa "+9 contro +10" release v1.1.0+11
app 1.7.0+1 v1.7.0
rifiuta "beta con v1.7.0 già rilasciata" beta "già rilasciata"
app 1.7.0+1 v1.7.0+5
rifiuta "beta con v1.7.0+5 già rilasciata" beta "già rilasciata"
stampa "ripresa di una release" release v1.7.0+6
app 1.7.0+1 v1.7.0-beta+5 v1.7.01 v11.7.0+2
stampa "beta dopo una sola beta" beta v1.7.0-beta+6
app 1.7.0+010 v1.6.0+008
stampa "zeri iniziali nel file" release v1.7.0+11
app 1.7.0+1 v1.6.0+019
stampa "zeri iniziali nei tag" release v1.7.0+20
app 1.7.0
rifiuta "+N assente" release "non valida"
app 1.7.0+abc
rifiuta "+N non numerico" release "non valida"
app 1.7+3
rifiuta "versione malformata" release "non valida"
app 1.7.0+1
rifiuta "canale sconosciuto" prod "sconosciuto"
rm -rf "$tmp/origin.git"
rifiuta "origin illeggibile" release "Impossibile leggere i tag"
app 0 v1.2.0+30
plist 1.2.1 47
stampa "Info.plist" beta v1.2.1-beta+48
plist 1.2.1 ''
rifiuta "Info.plist senza CFBundleVersion" release "non valida"
rm Info.plist
rifiuta "nessun file di versione" release "Né pubspec.yaml né Info.plist"

[ "$falliti" -eq 0 ] || { echo "$falliti falliti"; exit 1; }
echo "versione.sh ok"
