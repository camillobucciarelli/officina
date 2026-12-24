#!/bin/bash
# Prova ios_build.sh con flutter, firma_adhoc.sh e tool/ci/release.sh finti. Uso, su macOS: script/release/ios_build_test.sh
set -euo pipefail
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/bin" "$tmp/release"
cp "$(dirname "$0")"/{ios_build,bundle_check}.sh "$tmp/release/"
printf '#!/bin/bash\necho "$*" > firma.args\n' > "$tmp/release/firma_adhoc.sh"
cat > "$tmp/bin/crea" <<'FINTO'
#!/bin/bash
bundle() { # <cartella> <build> <identificatore>
  mkdir -p "$1"
  printf '<plist version="1.0"><dict><key>CFBundleIdentifier</key><string>%s</string><key>CFBundleShortVersionString</key><string>1.2.3</string><key>CFBundleVersion</key><string>%s</string>%s</dict></plist>' \
    "$3" "$2" "${CIFRATURA-<key>ITSAppUsesNonExemptEncryption</key><false/>}" > "$1/Info.plist"
}
app=build/ios/archive/Runner.xcarchive/Products/Applications/Runner.app
bundle "$app" "${FALSA_BUILD:-45}" test.prova
bundle "$app/PlugIns/Est.appex" "${FALSA_ESTENSIONE:-45}" test.prova.est
FINTO
cat > "$tmp/bin/flutter" <<'FINTO'
#!/bin/bash
echo "$FLUTTER_XCODE_DEVELOPMENT_TEAM $*" > flutter.args
for a in "$@"; do case $a in --dart-define-from-file=*) cp "${a#*=}" definizioni ;; esac; done
crea
FINTO
chmod +x "$tmp"/bin/* "$tmp"/release/*.sh
compila() { # [VAR=valore...]
  rm -rf "$tmp/app"
  mkdir -p "$tmp/app/tool/ci"
  cd "$tmp/app"
  if [ -n "${SCRIPT:-}" ]; then
    printf '#!/bin/bash\necho "$*" > script.args\ncrea\n' > tool/ci/release.sh
    chmod +x tool/ci/release.sh
  fi
  env PATH="$tmp/bin:$PATH" VERSION=1.2.3 BUILD=45 CHANNEL=beta APPLE_TEAM_ID=TEAM "$@" "$tmp/release/ios_build.sh" > log 2>&1
}
errore() { echo "$1"; cat "$tmp/app/log"; exit 1; }
contiene() { grep -qF -- "$2" "$tmp/app/$1" || errore "$1 non contiene «$2»"; }
rifiuta() { # <testo atteso> [VAR=valore...]
  local testo=$1
  shift
  if compila "$@"; then errore "accettato: $testo"; fi
  contiene log "$testo"
}

compila ENV_DART_DEFINE='{"A":"b"}' || errore "build"
contiene flutter.args 'TEAM build ipa --release --no-codesign --build-number=45 --dart-define=APP_VERSION=1.2.3 --dart-define=APP_BUILD=45 --dart-define=APP_CHANNEL=beta'
contiene definizioni '{"A":"b"}'
contiene firma.args 'ios Runner Release build/ios/archive/Runner.xcarchive/Products/Applications/Runner.app'
SCRIPT=1 compila || errore "script dell'app"
contiene script.args 'ios store'
[ ! -e firma.args ] || errore "lo script dell'app firma da solo"
rifiuta 'CFBundleVersion di Runner.app' FALSA_BUILD=1
rifiuta 'CFBundleVersion di Est.appex' FALSA_ESTENSIONE=1
rifiuta 'ITSAppUsesNonExemptEncryption' CIFRATURA=
echo "ios_build.sh ok"
