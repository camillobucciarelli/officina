#!/bin/bash
# Prova macos_extra.sh con firma ad hoc e pacchetti veri; finti solo la firma del pacchetto, notarize.sh, xcrun e spctl.
# Uso, su macOS: script/release/macos_extra_test.sh
set -euo pipefail
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/bin" "$tmp/release"
cp "$(dirname "$0")/macos_extra.sh" "$tmp/release/"
printf '#!/bin/bash\necho "notarizza ${1##*/}" >> "$CHIAMATE"\n' > "$tmp/release/notarize.sh"
printf '#!/bin/bash\necho "${0##*/} $1" >> "$CHIAMATE"\n' | tee "$tmp/bin/xcrun" > "$tmp/bin/spctl"
cat > "$tmp/bin/pkgbuild" <<'FINTO'
#!/bin/bash
argomenti=()
while [ $# -gt 0 ]; do
  case $1 in --sign) echo "firma $2" >> "$CHIAMATE"; shift ;; --timestamp) ;; *) argomenti+=("$1") ;; esac
  shift
done
exec /usr/bin/pkgbuild "${argomenti[@]}"
FINTO
chmod +x "$tmp"/bin/* "$tmp"/release/*.sh
printf '<plist version="1.0"><dict><key>com.apple.security.cs.allow-jit</key><true/></dict></plist>' > "$tmp/e.plist"

radice="$tmp/extra/supporto.pkg/test.prova.supporto"
prepara() {
  rm -rf "$tmp/extra" "$tmp/dist" "$tmp/chiamate" "$tmp/aperto"
  mkdir -p "$radice/Library/Prova" "$tmp/dist"
  : > "$tmp/chiamate"
  cp /usr/bin/true "$radice/Library/Prova/host"
  codesign --force --sign - --identifier test.host --entitlements "$tmp/e.plist" "$radice/Library/Prova/host" 2> /dev/null
  printf '#!/bin/sh\n' > "$radice/Library/Prova/avvio"
  chmod 755 "$radice/Library/Prova/avvio"
  echo dmg > "$tmp/dist/Prova-1.2.3-beta.4.dmg"
}
esegui() {
  env PATH="$tmp/bin:$PATH" CHIAMATE="$tmp/chiamate" VERSION=1.2.3 BUILD=4 PUBLIC=1.2.3-beta.4 SIGNING_IDENTITY=- \
    INSTALLER_IDENTITY='Developer ID Installer: Qualcuno (TEAM)' "$tmp/release/macos_extra.sh" "$tmp/extra" "$tmp/dist" 2>&1
}
rifiuta() { # <testo atteso>
  local out
  if out=$(esegui); then echo "accettato: $1"; exit 1; fi
  grep -qF -- "$1" <<< "$out" || { echo "l'errore non contiene «$1»: $out"; exit 1; }
  [ ! -s "$tmp/chiamate" ] || { echo "$1: ha già firmato"; exit 1; }
}

prepara
esegui > "$tmp/log" || { cat "$tmp/log"; exit 1; }
[ "$(cat "$tmp/chiamate")" = 'firma Developer ID Installer: Qualcuno (TEAM)
notarizza supporto.pkg
xcrun stapler
spctl --assess' ] || { echo "chiamate: $(cat "$tmp/chiamate")"; exit 1; }
pkgutil --expand-full "$tmp/dist/supporto.pkg" "$tmp/aperto"
for attributo in identifier=\"test.prova.supporto\" version=\"1.2.3.4\" install-location=\"/\"; do
  grep -qF " $attributo" "$tmp/aperto/PackageInfo" || { echo "$attributo: $(cat "$tmp/aperto/PackageInfo")"; exit 1; }
done
host="$tmp/aperto/Payload/Library/Prova/host"
# Letti prima: grep -q chiude la pipe in anticipo e con pipefail il SIGPIPE di codesign farebbe fallire il test a caso.
info=$(codesign -dv "$host" 2>&1)
diritti=$(codesign -d --entitlements - --xml "$host" 2> /dev/null)
grep -q 'flags=.*runtime' <<< "$info" || { echo "host senza hardened runtime"; exit 1; }
grep -qx 'Identifier=test.host' <<< "$info" || { echo "identificatore dell'host perso"; exit 1; }
grep -q allow-jit <<< "$diritti" || { echo "entitlement dell'host persi"; exit 1; }
[ -x "$tmp/aperto/Payload/Library/Prova/avvio" ] || { echo "permessi persi"; exit 1; }

prepara
rm -r "$tmp/extra/supporto.pkg"
rifiuta 'non ha lasciato extra'
prepara
echo x > "$tmp/extra/note.txt"
rifiuta '«note.txt» non è <nome>.pkg'
prepara
echo x > "$tmp/extra/pronto.pkg"
rifiuta 'pronto.pkg non è una cartella'
# Uguali dopo aver tolto la versione, o tranne le maiuscole: negli alias di R2 uno coprirebbe l'altro.
prepara
cp -R "$tmp/extra/supporto.pkg" "$tmp/extra/supporto-1.2.3-beta.4.pkg"
rifiuta 'si confonde con un altro file'
prepara
echo x > "$tmp/dist/Supporto.PKG"
rifiuta 'si confonde con un altro file'
prepara
mkdir "$tmp/extra/supporto.pkg/altro"
rifiuta 'deve contenere solo la cartella'
prepara
ln -s supporto.pkg "$tmp/extra/link.pkg"
rifiuta 'link.pkg non è una cartella'
echo "macos_extra.sh ok"
