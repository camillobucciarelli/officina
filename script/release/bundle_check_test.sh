#!/bin/bash
# Prova bundle_check.sh con bundle finti di macOS e iOS. Uso, su macOS: script/release/bundle_check_test.sh
set -euo pipefail
script=$(cd "$(dirname "$0")" && pwd)/bundle_check.sh
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
bundle() { # <cartella dell'Info.plist> <identificatore> <versione> <build>
  mkdir -p "$1"
  printf '<plist version="1.0"><dict><key>CFBundleIdentifier</key><string>%s</string><key>CFBundleShortVersionString</key><string>%s</string><key>CFBundleVersion</key><string>%s</string></dict></plist>' \
    "$2" "$3" "$4" > "$1/Info.plist"
}
# prova <dentro> <versione app> <build app> <identificatore est.> <versione est.> <build est.>
prova() {
  rm -rf "$tmp/P.app"
  bundle "$tmp/P.app$1" test.prova "$2" "$3"
  bundle "$tmp/P.app$1/PlugIns/E.appex$1" "$4" "$5" "$6"
  VERSION=1.2.3 BUILD=45 "$script" "$tmp/P.app" 2>&1
}
rifiuta() { # <testo atteso> <argomenti di prova...>
  local out testo=$1
  shift
  if out=$(prova "$@"); then echo "accettato: $testo"; exit 1; fi
  grep -qF -- "$testo" <<< "$out" || { echo "l'errore non contiene «$testo»: $out"; exit 1; }
}
for dentro in '' /Contents; do
  prova "$dentro" 1.2.3 45 test.prova.est 1.2.3 45 || exit 1
  rifiuta 'CFBundleShortVersionString di P.app' "$dentro" 1.2.4 45 test.prova.est 1.2.3 45
  rifiuta 'CFBundleVersion di P.app' "$dentro" 1.2.3 46 test.prova.est 1.2.3 45
  rifiuta 'CFBundleShortVersionString di E.appex' "$dentro" 1.2.3 45 test.prova.est 1.2 45
  rifiuta 'CFBundleVersion di E.appex' "$dentro" 1.2.3 45 test.prova.est 1.2.3 1
  for id in test.altra.est test.provaest test.prova test.prova.; do
    rifiuta 'non comincia con test.prova' "$dentro" 1.2.3 45 "$id" 1.2.3 45
  done
done
if VERSION=1.2.3 BUILD=45 "$script" "$tmp/P.app" "$tmp/P.app" 2> /dev/null; then echo "due app accettate"; exit 1; fi
echo "bundle_check.sh ok"
