#!/bin/bash
# Prova android_firma.sh, android_verifica.sh e android_manifest.sh con gli strumenti veri dell'SDK Android, un APK e un
# AAB minimi e chiavi usa e getta. Uso: ANDROID_HOME=... script/release/android_firma_test.sh
set -euo pipefail
qui=$(cd "$(dirname "$0")" && pwd)
: "${ANDROID_HOME:?}"
tmp=$(mktemp -d)
finito= # bash 3.2 esce con 0 da una trap dopo una variabile non definita
trap 'rm -rf "$tmp"; [ -n "$finito" ] || exit 1' EXIT
cd "$tmp"
mkdir runner
export RUNNER_TEMP=$tmp/runner VERSION=1.2.3 BUILD=1007001
aapt2=$(printf '%s\n' "$ANDROID_HOME"/build-tools/*/aapt2 | sort -V | tail -n 1)
android=$(printf '%s\n' "$ANDROID_HOME"/platforms/*/android.jar | sort -V | tail -n 1)

errore() {
  echo "FALLITO: $1"
  cat log 2> /dev/null || true
  exit 1
}
chiave() { # <nome> <password>
  keytool -genkeypair -keystore "$1.p12" -storetype PKCS12 -alias upload -keyalg RSA -keysize 2048 -validity 1 \
    -dname "CN=$1" -storepass "$2" > /dev/null 2>&1
  keytool -list -v -keystore "$1.p12" -storepass "$2" 2> /dev/null | sed -n 's/^[[:space:]]*SHA256: //p' > "$1.sha256"
}
segreta="con spazio \$$RANDOM$RANDOM" # spazio e $ provano le virgolette degli script
di_debug=debug$RANDOM
chiave upload "$segreta"
chiave debug "$di_debug"
cert=$(cat upload.sha256)
usa() { # <chiave> <password>
  ANDROID_KEYSTORE_BASE64=$(base64 < "$1.p12")
  export ANDROID_KEYSTORE_BASE64 ANDROID_KEYSTORE_PASSWORD=$2 ANDROID_KEY_PASSWORD=$2 ANDROID_KEY_ALIAS=upload
}
# crea <nome> [attributi di <application>]: nome.apk e nome.aab, non firmati, versione 1.2.3+1007001.
crea() {
  echo "<manifest xmlns:android='http://schemas.android.com/apk/res/android' package='test.prova' android:versionCode='1007001'
    android:versionName='1.2.3'><uses-sdk android:minSdkVersion='24' android:targetSdkVersion='35'/><application ${2:-}/></manifest>" > AndroidManifest.xml
  "$aapt2" link -I "$android" --manifest AndroidManifest.xml -o "$1.apk"
  "$aapt2" link --proto-format -I "$android" --manifest AndroidManifest.xml -o proto.zip
  rm -rf aab "$1.aab"
  mkdir -p aab/base/manifest
  unzip -q proto.zip -d aab/base
  mv aab/base/AndroidManifest.xml aab/base/manifest/
  echo config > aab/BundleConfig.pb
  (cd aab && zip -qr "../$1.aab" .)
}
firma() { "$qui/android_firma.sh" "$@" > log 2>&1; }
verifica() { "$qui/android_verifica.sh" "$1" "${2:-$cert}" > log 2>&1; }
rifiuta() { # <testo atteso> <comando...>
  local testo=$1
  shift
  if "$@"; then errore "accettato: $*"; fi
  grep -qF -- "$testo" log || errore "$*: manca «${testo}»"
}

crea app
crea debug "android:debuggable='true'"
for tipo in apk aab; do
  rifiuta 'firma' verifica "app.$tipo"
  # Come esce da Gradle: firmato con la chiave di debug, che va sostituita e non affiancata.
  usa debug "$di_debug"
  firma "app.$tipo" "gradle.$tipo" || errore "firma di debug $tipo"
  rifiuta "è firmato da $(tr -d : < debug.sha256 | tr A-F a-f)" verifica "gradle.$tipo"
  usa upload "$segreta"
  firma "app.$tipo" "nuovo.$tipo" || errore "firma di un $tipo senza firma"
  verifica "nuovo.$tipo" || errore "verifica di un $tipo senza firma precedente"
  firma "gradle.$tipo" "firmato.$tipo" || errore "firma $tipo"
  verifica "firmato.$tipo" || errore "verifica $tipo"
  grep -q '^firmato.*: test.prova 1.2.3+1007001,' log || errore "riga finale $tipo"
  verifica "firmato.$tipo" "$(tr -d : <<< "$cert")" || errore "impronta senza due punti"
  rifiuta 'impronta' verifica "firmato.$tipo" AA:BB
  BUILD=1007002 rifiuta 'versionCode' verifica "firmato.$tipo"
  VERSION=1.2.4 rifiuta 'versionName' verifica "firmato.$tipo"
  # Un file aggiunto dopo la firma.
  cp "firmato.$tipo" "dopo.$tipo"
  zip -q "dopo.$tipo" upload.sha256
  rifiuta 'firma' verifica "dopo.$tipo"
  firma "debug.$tipo" "debug-firmato.$tipo" || errore "firma della build di debug"
  rifiuta 'build di debug' verifica "debug-firmato.$tipo"
  ANDROID_KEY_PASSWORD=sbagliata ANDROID_KEYSTORE_PASSWORD=sbagliata rifiuta '' firma "app.$tipo" "no.$tipo"
  [ ! -e "no.$tipo" ] || errore "resta un $tipo dopo una firma non riuscita"
  ANDROID_KEYSTORE_BASE64='!!!' rifiuta 'non è un keystore' firma "app.$tipo" "no.$tipo"
done
# Un secondo firmatario, come se jarsigner avesse aggiunto la sua firma a quella di Gradle.
cp gradle.aab due.aab
jarsigner -keystore upload.p12 -storepass "$segreta" -sigfile DUE -digestalg SHA-256 due.aab upload > /dev/null 2>&1
rifiuta 'è firmato da' verifica due.aab
echo no > app.zip
rifiuta 'non è un APK' firma app.zip no.zip
[ -z "$(ls -A runner)" ] || errore "restano file temporanei: $(ls -A runner)"
finito=1
echo "android_firma.sh, android_verifica.sh e android_manifest.sh ok"
