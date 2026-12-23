#!/bin/bash
# Prova tag.sh. Uso: script/release/tag_test.sh
set -euo pipefail
script=$(cd "$(dirname "$0")" && pwd)/tag.sh

stampa() { # <tag> <righe attese, unite da spazi>
  local out
  out=$("$script" "$1" | paste -sd ' ' -)
  [ "$out" = "$2" ] || { echo "$1: «${out}»"; exit 1; }
}
stampa v1.7.0+1007001 'VERSION=1.7.0 BUILD=1007001 CHANNEL=release PUBLIC=1.7.0.1007001'
stampa v1.10.0-beta+48 'VERSION=1.10.0 BUILD=48 CHANNEL=beta PUBLIC=1.10.0-beta.48'

for tag in '' v1.7.0 1.7.0+1 v1.7+1 v01.7.0+1 v1.7.0+0 v1.7.0+01 v1.7.0-rc+1 'v1.7.0+1 x' 'v1.7.0+1;id' $'v1.7.0+1\nA=b' refs/tags/v1.7.0+1; do
  if out=$("$script" "$tag" 2> /dev/null) || [ -n "$out" ]; then echo "accettato: «${tag}»"; exit 1; fi
done
echo "tag.sh ok"
