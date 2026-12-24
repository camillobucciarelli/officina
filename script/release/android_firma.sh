#!/bin/bash
# Firma con la chiave di upload un APK (zipalign e apksigner) o un AAB (jarsigner) già compilato, al posto di qualunque
# firma abbia. Le password arrivano agli strumenti dall'ambiente e il keystore da un file temporaneo, mai dagli argomenti.
# Uso: ANDROID_HOME=... ANDROID_KEYSTORE_BASE64=... ANDROID_KEYSTORE_PASSWORD=... ANDROID_KEY_ALIAS=... ANDROID_KEY_PASSWORD=...
#      android_firma.sh <da firmare.apk|.aab> <firmato>
set -euo pipefail

errore() {
  echo "::error::$1" >&2
  exit 1
}

origine=${1:?uso: android_firma.sh <da firmare> <firmato>}
firmato=${2:?uso: android_firma.sh <da firmare> <firmato>}
: "${ANDROID_HOME:?}" "${ANDROID_KEYSTORE_BASE64:?}" "${ANDROID_KEY_ALIAS:?}"
export ANDROID_KEYSTORE_PASSWORD="${ANDROID_KEYSTORE_PASSWORD:?}" ANDROID_KEY_PASSWORD="${ANDROID_KEY_PASSWORD:?}"
[ -s "$origine" ] || errore "Niente da firmare in $origine."

tmp=$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/firma.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
trap 'exit 1' HUP INT TERM # un job annullato riceve SIGTERM: il keystore non deve restare
umask 077
{ printf '%s' "$ANDROID_KEYSTORE_BASE64" | base64 -d > "$tmp/keystore"; } 2> /dev/null && [ -s "$tmp/keystore" ] ||
  errore "ANDROID_KEYSTORE_BASE64 non è un keystore in base64."
unset ANDROID_KEYSTORE_BASE64

case "$origine" in
  *.apk)
    strumenti=$(printf '%s\n' "$ANDROID_HOME"/build-tools/*/apksigner | sort -V | tail -n 1)
    strumenti=${strumenti%/*}
    [ -x "$strumenti/apksigner" ] && [ -x "$strumenti/zipalign" ] ||
      errore "Mancano apksigner o zipalign in $ANDROID_HOME/build-tools."
    "$strumenti/zipalign" -P 16 -f 4 "$origine" "$tmp/app.apk" # -P 16: librerie native per pagine da 16 KB
    "$strumenti/apksigner" sign --ks "$tmp/keystore" --ks-key-alias "$ANDROID_KEY_ALIAS" \
      --ks-pass env:ANDROID_KEYSTORE_PASSWORD --key-pass env:ANDROID_KEY_PASSWORD \
      --v4-signing-enabled false "$tmp/app.apk"
    mv "$tmp/app.apk" "$firmato"
    ;;
  *.aab)
    cp "$origine" "$tmp/app.aab"
    # jarsigner aggiungerebbe la sua firma a quella di debug: Play vuole un solo firmatario. 12 = nessuna firma da togliere.
    esito=0
    zip -q -d "$tmp/app.aab" META-INF/MANIFEST.MF 'META-INF/*.SF' 'META-INF/*.RSA' 'META-INF/*.DSA' 'META-INF/*.EC' \
      > "$tmp/zip.log" 2>&1 || esito=$?
    [ "$esito" -eq 0 ] || [ "$esito" -eq 12 ] || { cat "$tmp/zip.log" >&2; errore "$origine non è un AAB."; }
    jarsigner -keystore "$tmp/keystore" -storepass:env ANDROID_KEYSTORE_PASSWORD -keypass:env ANDROID_KEY_PASSWORD \
      -digestalg SHA-256 "$tmp/app.aab" "$ANDROID_KEY_ALIAS" > "$tmp/jarsigner.log" 2>&1 ||
      { cat "$tmp/jarsigner.log" >&2; errore "Firma dell'AAB non riuscita."; }
    mv "$tmp/app.aab" "$firmato"
    ;;
  *) errore "$origine non è un APK né un AAB." ;;
esac
