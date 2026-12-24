#!/bin/bash
# Prova macos_build.sh con un flutter, un firma_adhoc.sh e un tool/ci/release.sh finti. Uso, su macOS: script/release/macos_build_test.sh
set -euo pipefail
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/bin" "$tmp/release"
cp "$(dirname "$0")"/{macos_build,bundle_check}.sh "$tmp/release/"
script=$tmp/release/macos_build.sh
# La firma ad hoc vera ha il suo test: qui basta sapere come viene chiamata.
printf '#!/bin/bash\necho "$*" > firma.args\n' > "$tmp/release/firma_adhoc.sh"
chmod +x "$tmp/release/firma_adhoc.sh"

# Crea la .app che il finto build avrebbe prodotto: <variante>. Versione e feed da FALSA_*.
cat > "$tmp/bin/crea" <<'FINTO'
#!/bin/bash
set -euo pipefail
cartella=build/macos/Build/Products/Release
[ "$1" = site ] || cartella=$cartella-store
mkdir -p "$cartella/Prova.app/Contents/MacOS"
cp /usr/bin/true "$cartella/Prova.app/Contents/MacOS/Prova"
cat > "$cartella/Prova.app/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>Prova</string>
<key>CFBundleIdentifier</key><string>test.prova</string>
<key>CFBundleShortVersionString</key><string>1.2.3</string>
<key>CFBundleVersion</key><string>${FALSA_BUILD:-45}</string>
<key>SUFeedURL</key><string>${FALSO_FEED:-https://prova.test/macos/appcast.xml}</string>
</dict></plist>
EOF
printf '<plist version="1.0"><dict><key>com.apple.security.app-sandbox</key><true/></dict></plist>' > e.plist
codesign --force --sign - --entitlements e.plist "$cartella/Prova.app" 2> /dev/null
if [ -n "${FALSA_ESTENSIONE:-}" ]; then
  mkdir -p "$cartella/Prova.app/Contents/PlugIns/Est.appex/Contents"
  sed "s|<string>45<|<string>$FALSA_ESTENSIONE<|; s|>test.prova<|>test.prova.est<|" "$cartella/Prova.app/Contents/Info.plist" \
    > "$cartella/Prova.app/Contents/PlugIns/Est.appex/Contents/Info.plist"
fi
FINTO
cat > "$tmp/bin/flutter" <<'FINTO'
#!/bin/bash
echo "$*" > flutter.args
echo "$FLUTTER_XCODE_CODE_SIGNING_ALLOWED" > flutter.firma
for a in "$@"; do case $a in --dart-define-from-file=*) cp "${a#*=}" definizioni ;; esac; done
case "$*" in *'--flavor store'*) crea store ;; *) crea site ;; esac
FINTO
chmod +x "$tmp"/bin/*

# compila <variante> <canale> [VAR=valore...], in una cartella nuova; con uno script dell'app se SCRIPT=1.
compila() {
  local variante=$1 canale=$2
  shift 2
  rm -rf "$tmp/app"
  mkdir -p "$tmp/app/tool/ci"
  cd "$tmp/app"
  if [ -n "${SCRIPT:-}" ]; then
    printf '#!/bin/bash\necho "$* $VERSION $BUILD $CHANNEL" > script.args\ncrea "$2"\n' > tool/ci/release.sh
    chmod +x tool/ci/release.sh
  fi
  env PATH="$tmp/bin:$PATH" GITHUB_ENV="$tmp/app/env" VERSION=1.2.3 BUILD=45 CHANNEL="$canale" "$@" "$script" "$variante" > log 2>&1
}
errore() {
  echo "$1"
  cat "$tmp/app/log"
  exit 1
}
contiene() { grep -qF -- "$2" "$tmp/app/$1" || errore "$1 non contiene «${2}»: $(cat "$tmp/app/$1")"; }
feed() { /usr/libexec/PlistBuddy -c 'Print :SUFeedURL' "$tmp/app/build/macos/Build/Products/Release/Prova.app/Contents/Info.plist"; }
rifiuta() { # <testo atteso> <argomenti di compila...>
  local testo=$1
  shift
  if compila "$@"; then errore "accettato: $*"; fi
  contiene log "$testo"
}

compila site release ENV_DART_DEFINE='{"A":"b"}' || errore "site release"
contiene flutter.args 'build macos --release --build-number=45 --dart-define=APP_VERSION=1.2.3 --dart-define=APP_BUILD=45 --dart-define=APP_CHANNEL=release'
contiene definizioni '{"A":"b"}'
contiene flutter.firma NO
contiene firma.args 'macos Runner Release build/macos/Build/Products/Release/Prova.app'
contiene env 'APP=build/macos/Build/Products/Release/Prova.app'
contiene env 'NOME=Prova'
contiene env 'BASE_URL=https://prova.test'
[ "$(feed)" = https://prova.test/macos/appcast.xml ] || errore "feed release: $(feed)"

compila site beta || errore "site beta"
contiene log 'ENV_DART_DEFINE vuoto'
[ "$(feed)" = https://prova.test/macos/beta-latest/appcast.xml ] || errore "feed beta: $(feed)"
# sign_app.sh legge gli entitlement dopo questa modifica dell'Info.plist.
codesign -d --entitlements - --xml build/macos/Build/Products/Release/Prova.app 2> /dev/null | grep -q app-sandbox ||
  errore "entitlement illeggibili dopo il cambio di feed"

compila store beta || errore "store"
contiene flutter.args '--flavor store'
contiene firma.args 'macos store Release-store build/macos/Build/Products/Release-store/Prova.app'
contiene env 'APP=build/macos/Build/Products/Release-store/Prova.app'
SCRIPT=1 compila site beta || errore "script dell'app"
contiene script.args 'macos site 1.2.3 45 beta'
[ ! -e "$tmp/app/firma.args" ] || errore "lo script dell'app firma da solo"
compila site beta FALSA_ESTENSIONE=45 || errore "estensione con la stessa versione"

rifiuta 'Variante' altra beta
rifiuta 'CFBundleVersion' site beta FALSA_BUILD=44
rifiuta 'CFBundleVersion di Est.appex' site beta FALSA_ESTENSIONE=1
rifiuta 'SUFeedURL' site beta FALSO_FEED=https://prova.test/appcast.xml
rifiuta 'SUFeedURL' site beta FALSO_FEED=http://prova.test/macos/appcast.xml
echo "macos_build.sh ok"
