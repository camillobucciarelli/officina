#!/bin/bash
# Prova firma_adhoc.sh con un xcodebuild finto e bundle veri, firmati ad hoc: app ed estensione su macOS e iOS, due
# target con lo stesso identificatore, variabili di Xcode risolte. Uso, su macOS: script/release/firma_adhoc_test.sh
set -euo pipefail
script=$(cd "$(dirname "$0")" && pwd)/firma_adhoc.sh
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/bin"
# Come quello vero: con -scheme elenca solo il target dello schema, con -alltargets tutti.
cat > "$tmp/bin/xcodebuild" <<'FINTO'
#!/bin/bash
team=PROGETTO
for a in "$@"; do case $a in DEVELOPMENT_TEAM=*) team=${a#*=} ;; esac; done
target() { # <nome> <bundle> <identificatore> <entitlement>
  printf '{"target":"%s","buildSettings":{"SRCROOT":"%s","WRAPPER_NAME":"%s","PRODUCT_BUNDLE_IDENTIFIER":"%s","CODE_SIGN_ENTITLEMENTS":"%s","DEVELOPMENT_TEAM":"%s"}}' \
    "$1" "$PWD" "$2" "$3" "$4" "$team"
}
echo "$*" >> chiamate
case "$*" in
  *'-scheme Store'*) echo "[$(target Store Prova.app test.prova Store.entitlements)]" ;;
  *-alltargets*)
    echo "[$(target Runner Prova.app test.prova Runner.entitlements),$(target Est Est.appex test.prova.est Est.entitlements),$(target Store Prova.app test.prova Store.entitlements)]"
    ;;
  *) echo "xcodebuild: error: $*" >&2; exit 65 ;;
esac
FINTO
chmod +x "$tmp/bin/xcodebuild"

plist() { printf '<?xml version="1.0" encoding="UTF-8"?>\n<plist version="1.0"><dict>%s</dict></plist>\n' "$1"; }
bundle() { # <cartella> <identificatore>, con Contents su macOS
  local dentro=$1 eseguibile=$1
  [ "$piattaforma" = ios ] || { dentro=$1/Contents eseguibile=$1/Contents/MacOS; }
  mkdir -p "$eseguibile"
  cp /usr/bin/true "$eseguibile/Prova"
  plist "<key>CFBundleExecutable</key><string>Prova</string><key>CFBundleIdentifier</key><string>$2</string>" > "$dentro/Info.plist"
}
# prepara <macos|ios>: progetto e app nuovi nella cartella corrente.
prepara() {
  piattaforma=$1
  rm -rf "$tmp/app"
  mkdir -p "$tmp/app/$1/Runner.xcodeproj/xcshareddata/xcschemes"
  cd "$tmp/app"
  : > "$1/Runner.xcodeproj/xcshareddata/xcschemes/Store.xcscheme"
  plist '<key>runner</key><true/>' > Runner.entitlements
  plist '<key>com.apple.security.app-sandbox</key><true/>
<key>nomi</key><array><string>$(PRODUCT_BUNDLE_IDENTIFIER)-spks</string><string>${TeamIdentifierPrefix}x</string></array>' > Store.entitlements
  plist '<key>keychain-access-groups</key><array><string>$(AppIdentifierPrefix)test.prova</string></array>' > Est.entitlements
  app=Prova.app
  estensione=$app/PlugIns/Est.appex
  [ "$1" = ios ] || estensione=$app/Contents/PlugIns/Est.appex
  bundle "$app" test.prova
  bundle "$estensione" test.prova.est
}
esegui() { env PATH="$tmp/bin:$PATH" "$@" "$script" "$piattaforma" store Release-store "$app" > log 2>&1; }
entitlement() { codesign -d --entitlements - --xml "$1" 2> /dev/null | plutil -convert json -o - - | jq -cS .; }
uguale() { [ "$2" = "$3" ] || { echo "$1: $2, atteso $3"; cat log; exit 1; }; }
rifiuta() { # <testo atteso>
  if esegui env; then echo "accettato: $1"; exit 1; fi
  grep -qF -- "$1" log || { echo "l'errore non contiene «$1»: $(cat log)"; exit 1; }
}

for p in macos ios; do
  prepara "$p"
  esegui APPLE_TEAM_ID=TEAM || { cat log; exit 1; }
  uguale "$p app" "$(entitlement "$app")" '{"com.apple.security.app-sandbox":true,"nomi":["test.prova-spks","TEAM.x"]}'
  uguale "$p estensione" "$(entitlement "$estensione")" '{"keychain-access-groups":["TEAM.test.prova"]}'
done
grep -q -- '-sdk iphoneos' chiamate || { echo "sdk: $(cat chiamate)"; exit 1; }

prepara macos
esegui env || { cat log; exit 1; }
uguale "team del progetto" "$(entitlement "$estensione")" '{"keychain-access-groups":["PROGETTO.test.prova"]}'

prepara macos
rm -r "$app/Contents/PlugIns"
esegui env || { cat log; exit 1; }
if grep -q alltargets chiamate; then echo "senza estensioni basta lo schema"; exit 1; fi

prepara macos
plist '<key>x</key><string>$(MAI_DEFINITA)</string>' > Est.entitlements
rifiuta 'MAI_DEFINITA'
prepara macos
/usr/libexec/PlistBuddy -c 'Set :CFBundleIdentifier test.altro' "$estensione/Contents/Info.plist"
rifiuta 'Nessun target del progetto produce Est.appex (test.altro)'
prepara macos
rm macos/Runner.xcodeproj/xcshareddata/xcschemes/Store.xcscheme
rifiuta 'Nessuno schema condiviso «store»'
echo "firma_adhoc.sh ok"
