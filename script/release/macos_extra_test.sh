#!/bin/bash
# Prova macos_extra.sh con notarize.sh, pkgutil, xcrun e spctl finti. Uso: script/release/macos_extra_test.sh
set -euo pipefail
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/bin" "$tmp/release"
cp "$(dirname "$0")/macos_extra.sh" "$tmp/release/"
printf '#!/bin/bash\necho "notarizza ${1##*/}" >> "$CHIAMATE"\n' > "$tmp/release/notarize.sh"
printf '#!/bin/bash\necho "${0##*/} $1" >> "$CHIAMATE"\n' | tee "$tmp/bin/xcrun" > "$tmp/bin/spctl"
cat > "$tmp/bin/pkgutil" <<'FINTO'
#!/bin/bash
[ -n "$FIRMA" ] || { echo "Status: no signature"; exit 1; }
printf '   Certificate Chain:\n    1. %s\n    2. Developer ID Certification Authority\n' "$FIRMA"
FINTO
chmod +x "$tmp"/bin/* "$tmp"/release/*.sh

# extra <firma>: una cartella nuova con un pkg e un altro file, accanto a un DMG già pronto.
prepara() {
  rm -rf "$tmp/extra" "$tmp/dist" "$tmp/chiamate"
  mkdir "$tmp/extra" "$tmp/dist"
  : > "$tmp/chiamate"
  echo pkg > "$tmp/extra/supporto.pkg"
  echo txt > "$tmp/extra/note.txt"
  echo dmg > "$tmp/dist/Prova-1.2.3.4.dmg"
}
esegui() {
  env PATH="$tmp/bin:$PATH" CHIAMATE="$tmp/chiamate" FIRMA="$1" APPLE_TEAM_ID=TEAM \
    "$tmp/release/macos_extra.sh" "$tmp/extra" "$tmp/dist" 2>&1
}
rifiuta() { # <testo atteso> <firma>
  local out
  if out=$(esegui "$2"); then echo "accettato: $1"; exit 1; fi
  grep -qF -- "$1" <<< "$out" || { echo "l'errore non contiene «$1»: $out"; exit 1; }
  [ ! -s "$tmp/chiamate" ] || { echo "$1: notarizzato lo stesso"; exit 1; }
}
buona='Developer ID Installer: Qualcuno (TEAM)'

prepara
esegui "$buona" > /dev/null || { echo "extra buoni rifiutati"; exit 1; }
[ "$(cat "$tmp/chiamate")" = 'notarizza supporto.pkg
xcrun stapler
spctl --assess' ] || { echo "chiamate: $(cat "$tmp/chiamate")"; exit 1; }
[ "$(ls "$tmp/dist" | paste -sd ' ' -)" = 'Prova-1.2.3.4.dmg note.txt supporto.pkg' ] || { ls "$tmp/dist"; exit 1; }

prepara
rm -r "$tmp/extra"
esegui "$buona" || { echo "un'app senza extra non passa"; exit 1; }

prepara
rifiuta 'non è firmato' ''
rifiuta 'non da Developer ID Installer' 'Developer ID Installer: Un Altro (ALTRO)'
rifiuta 'non da Developer ID Installer' '3rd Party Mac Developer Installer: Qualcuno (TEAM)'
echo mio > "$tmp/extra/Prova-1.2.3.4.dmg"
rifiuta 'ha il nome di un file della release' "$buona"
prepara
mkdir "$tmp/extra/cartella"
rifiuta 'cartella non è un file' "$buona"
echo "macos_extra.sh ok"
